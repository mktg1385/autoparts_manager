import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/units.dart';
import '../db/app_database.dart';
import '../models/invoice.dart';
import '../models/sale_return.dart';
import '../sync/local_changes.dart';

class ReturnRepository {
  ReturnRepository(this._appDb);
  final AppDatabase _appDb;

  static const _linesSql = '''
    SELECT ii.*,
      COALESCE((SELECT SUM(ri.qty) FROM return_items ri
                WHERE ri.invoice_item_id = ii.id), 0) AS returned_qty
    FROM invoice_items ii
    WHERE ii.invoice_id = ?
    ORDER BY ii.rowid
  ''';

  ReturnableLine _line(Map<String, Object?> m) => ReturnableLine(
        item: InvoiceItem.fromMap(m),
        returnedQty: roundQty((m['returned_qty'] as num).toDouble()),
      );

  /// ردیف‌های یک فاکتور همراه با مقدار قبلاً برگشت‌شده
  Future<List<ReturnableLine>> returnableLines(String invoiceId) async {
    final db = await _appDb.database;
    final rows = await db.rawQuery(_linesSql, [invoiceId]);
    return rows.map(_line).toList();
  }

  /// ثبت فاکتور برگشتی: خود برگشتی، ردیف‌ها و برگشت موجودی در یک تراکنش.
  /// qtyByItemId: شناسه ردیف فاکتور ← مقدار برگشتی (می‌تواند اعشاری باشد).
  /// اگر مقدار بیشتر از مقدار قابل برگشت باشد، یا فاکتور باطل شده باشد،
  /// StateError پرتاب می‌شود و هیچ‌چیز ثبت نمی‌شود.
  Future<SaleReturn> create({
    required Invoice invoice,
    required String deviceId,
    String? note,
    required Map<String, double> qtyByItemId,
  }) async {
    final db = await _appDb.database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final returnId = const Uuid().v4();
    late SaleReturn result;

    await db.transaction((txn) async {
      // برای فاکتور باطل‌شده برگشتی ثبت نمی‌شود
      final voided = await txn.query(
        'invoice_voids',
        columns: ['id'],
        where: 'invoice_id = ?',
        whereArgs: [invoice.id],
        limit: 1,
      );
      if (voided.isNotEmpty) {
        throw StateError('این فاکتور باطل شده و برگشتی برایش ثبت نمی‌شود');
      }

      // دوباره از دیتابیس می‌خوانیم تا مقدار قابل برگشت قطعاً به‌روز باشد
      final rows = await txn.rawQuery(_linesSql, [invoice.id]);
      final lines = rows.map(_line).toList();

      var total = 0;
      final chosen = <MapEntry<ReturnableLine, double>>[];
      for (final line in lines) {
        final qty = roundQty(qtyByItemId[line.item.id] ?? 0);
        if (qty <= 0) continue;
        if (qty > line.available + 0.0001) {
          throw StateError(
            'مقدار برگشتی «${line.item.productName}» بیشتر از مقدار قابل برگشت است',
          );
        }
        chosen.add(MapEntry(line, qty));
        total += (qty * line.item.unitPrice).round();
      }
      if (chosen.isEmpty) {
        throw StateError('هیچ کالایی برای برگشت انتخاب نشده است');
      }

      // شماره برگشتی: چهار حرف اول شناسه گوشی + شمارنده این گوشی
      final seqRows = await txn.query(
        'app_settings',
        where: 'key = ?',
        whereArgs: ['return_seq'],
        limit: 1,
      );
      final lastSeq = seqRows.isEmpty
          ? 0
          : int.tryParse(seqRows.first['value'] as String) ?? 0;
      final seq = lastSeq + 1;
      await txn.insert(
        'app_settings',
        {'key': 'return_seq', 'value': '$seq'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final code = deviceId.replaceAll('-', '').substring(0, 4).toUpperCase();
      final returnNo = 'R-$code-${seq.toString().padLeft(4, '0')}';

      result = SaleReturn(
        id: returnId,
        returnNo: returnNo,
        invoiceId: invoice.id,
        customerId: invoice.customerId,
        total: total,
        note: note,
        createdAt: now,
        deviceId: deviceId,
      );
      await txn.insert('returns', result.toMap());

      for (final e in chosen) {
        final line = e.key;
        final qty = e.value;

        await txn.insert('return_items', {
          'id': const Uuid().v4(),
          'return_id': returnId,
          'invoice_item_id': line.item.id,
          'product_id': line.item.productId,
          'product_name': line.item.productName,
          'unit': line.item.unit,
          'qty': qty,
          'unit_price': line.item.unitPrice,
        });

        // برگشت = تغییر مثبت موجودی
        await txn.insert('stock_movements', {
          'id': const Uuid().v4(),
          'product_id': line.item.productId,
          'qty': qty,
          'type': 'return',
          'ref_id': returnId,
          'created_at': now,
          'device_id': deviceId,
        });
      }
    });

    LocalChanges.mark();
    return result;
  }

  /// برگشتی‌های یک فاکتور، جدیدترین اول
  Future<List<SaleReturn>> forInvoice(String invoiceId) async {
    final db = await _appDb.database;
    final rows = await db.query(
      'returns',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
      orderBy: 'created_at DESC',
    );
    return rows.map(SaleReturn.fromMap).toList();
  }

  /// ردیف‌های یک برگشتی
  Future<List<ReturnItem>> items(String returnId) async {
    final db = await _appDb.database;
    final rows = await db.query(
      'return_items',
      where: 'return_id = ?',
      whereArgs: [returnId],
      orderBy: 'rowid',
    );
    return rows.map(ReturnItem.fromMap).toList();
  }

  /// جدیدترین برگشتی‌ها
  Future<List<SaleReturn>> recent({int limit = 300}) async {
    final db = await _appDb.database;
    final rows = await db.query(
      'returns',
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(SaleReturn.fromMap).toList();
  }
}