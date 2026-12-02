import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/text_utils.dart';
import '../db/app_database.dart';
import '../models/customer.dart';
import '../models/invoice.dart';
import '../models/sale_return.dart';
import '../sync/local_changes.dart';

class CustomerRepository {
  CustomerRepository(this._appDb);
  final AppDatabase _appDb;

  /// جستجوی مشتریان همراه با مانده حساب. بدهکارترین‌ها اول می‌آیند.
  /// credit_total = جمع فاکتورهای نسیه − جمع برگشتی‌ها
  /// فاکتورهای باطل‌شده (و برگشتی‌های آن‌ها) در حساب نمی‌آیند.
  Future<List<CustomerWithBalance>> search(String query) async {
    final db = await _appDb.database;
    final q = normalizeText(query);
    final like = '%$q%';
    final rows = await db.rawQuery('''
      SELECT * FROM (
        SELECT c.*,
          (COALESCE((SELECT SUM(i.total) FROM invoices i
                     WHERE i.customer_id = c.id AND i.payment_type = 'credit'
                       AND NOT EXISTS (SELECT 1 FROM invoice_voids v
                                       WHERE v.invoice_id = i.id)), 0)
           - COALESCE((SELECT SUM(r.total) FROM returns r
                       WHERE r.customer_id = c.id
                         AND NOT EXISTS (SELECT 1 FROM invoice_voids v
                                         WHERE v.invoice_id = r.invoice_id)), 0))
            AS credit_total,
          COALESCE((SELECT SUM(p.amount) FROM payments p
                    WHERE p.customer_id = c.id), 0)
            AS paid_total
        FROM customers c
        WHERE c.is_deleted = 0
          AND (? = '' OR c.name LIKE ? OR c.phone LIKE ?)
      )
      ORDER BY (credit_total - paid_total) DESC, name COLLATE NOCASE
      LIMIT 300
    ''', [q, like, like]);

    return rows
        .map((m) => CustomerWithBalance(
              customer: Customer.fromMap(m),
              creditTotal: m['credit_total'] as int,
              paidTotal: m['paid_total'] as int,
            ))
        .toList();
  }

  /// ثبت یا ویرایش مشتری
  Future<void> upsert(Customer customer) async {
    final db = await _appDb.database;
    await db.insert(
      'customers',
      customer.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    LocalChanges.mark();
  }

  /// حذف نرم: رکورد می‌ماند تا حذف هم همگام شود
  Future<void> softDelete(String id, String deviceId) async {
    final db = await _appDb.database;
    await db.update(
      'customers',
      {
        'is_deleted': 1,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'updated_by': deviceId,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    LocalChanges.mark();
  }

  /// ثبت پرداخت مشتری
  Future<void> addPayment({
    required String customerId,
    required int amount,
    String note = '',
    required String deviceId,
  }) async {
    final db = await _appDb.database;
    await db.insert('payments', {
      'id': const Uuid().v4(),
      'customer_id': customerId,
      'amount': amount,
      'note': note,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'device_id': deviceId,
    });
    LocalChanges.mark();
  }

  /// صورت‌حساب کامل یک مشتری. اگر مشتری پیدا نشود null برمی‌گرداند.
  /// فاکتورهای باطل‌شده (و برگشتی‌های آن‌ها) در صورت‌حساب نمی‌آیند.
  Future<CustomerStatement?> statement(String customerId) async {
    final db = await _appDb.database;

    final customerRows = await db.query(
      'customers',
      where: 'id = ?',
      whereArgs: [customerId],
      limit: 1,
    );
    if (customerRows.isEmpty) return null;

    // قدیمی‌ترین اول، برای تسویه به ترتیب زمان
    final invoiceRows = await db.query(
      'invoices',
      where: "customer_id = ? AND payment_type = 'credit' "
          'AND id NOT IN (SELECT invoice_id FROM invoice_voids)',
      whereArgs: [customerId],
      orderBy: 'created_at ASC',
    );
    final paymentRows = await db.query(
      'payments',
      where: 'customer_id = ?',
      whereArgs: [customerId],
      orderBy: 'created_at DESC',
    );
    final returnRows = await db.query(
      'returns',
      where: 'customer_id = ? '
          'AND invoice_id NOT IN (SELECT invoice_id FROM invoice_voids)',
      whereArgs: [customerId],
      orderBy: 'created_at DESC',
    );

    final invoices = invoiceRows.map(Invoice.fromMap).toList();
    final payments = paymentRows.map(Payment.fromMap).toList();
    final returns = returnRows.map(SaleReturn.fromMap).toList();

    final grossCredit = invoices.fold<int>(0, (sum, i) => sum + i.total);
    final returnTotal = returns.fold<int>(0, (sum, r) => sum + r.total);
    final paidTotal = payments.fold<int>(0, (sum, p) => sum + p.amount);

    // جمع برگشتی هر فاکتور
    final returnedByInvoice = <String, int>{};
    for (final r in returns) {
      returnedByInvoice[r.invoiceId] =
          (returnedByInvoice[r.invoiceId] ?? 0) + r.total;
    }

    // اول برگشتی‌ها به همان فاکتور اعمال می‌شوند،
    // بعد پرداخت‌ها از قدیمی‌ترین فاکتور شروع به تسویه می‌کنند
    var remaining = paidTotal;
    final paidByInvoice = <String, int>{};
    for (final inv in invoices) {
      final returned = math.min(returnedByInvoice[inv.id] ?? 0, inv.total);
      final need = inv.total - returned;
      final alloc =
          remaining <= 0 ? 0 : (remaining >= need ? need : remaining);
      paidByInvoice[inv.id] = returned + alloc;
      remaining -= alloc;
    }

    return CustomerStatement(
      customer: Customer.fromMap(customerRows.first),
      invoices: invoices.reversed.toList(), // جدیدترین اول برای نمایش
      payments: payments,
      returns: returns,
      paidByInvoice: paidByInvoice,
      grossCredit: grossCredit,
      returnTotal: returnTotal,
      paidTotal: paidTotal,
    );
  }
}