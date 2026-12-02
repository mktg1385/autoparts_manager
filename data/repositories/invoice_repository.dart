import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import '../models/invoice.dart';
import '../sync/local_changes.dart';

class InvoiceRepository {
  InvoiceRepository(this._appDb);
  final AppDatabase _appDb;

  /// ستون‌های فاکتور همراه با اطلاعات ابطال (اگر باطل شده باشد)
  static const _selectWithVoid = '''
    SELECT i.*, v.created_at AS voided_at, v.reason AS void_reason
    FROM invoices i
    LEFT JOIN invoice_voids v ON v.invoice_id = i.id
  ''';

  /// ثبت فاکتور: خود فاکتور، ردیف‌ها و کاهش موجودی، همه در یک تراکنش.
  /// اگر هر مرحله خطا بدهد هیچ‌چیز ثبت نمی‌شود.
  ///
  /// paymentType: 'cash' یا 'credit'. در نسیه customerId لازم است.
  /// قیمت خرید لحظه فروش روی هر ردیف ذخیره می‌شود (فقط روی گوشی ادمین
  /// که جدول product_costs دارد؛ روی گوشی فروشنده خالی می‌ماند).
  Future<Invoice> create({
    required String deviceId,
    String? customerName,
    String? customerId,
    String paymentType = 'cash',
    String? note,
    required List<InvoiceDraftLine> lines,
  }) async {
    final db = await _appDb.database;
    final now = DateTime.now().millisecondsSinceEpoch;
    late Invoice invoice;

    await db.transaction((txn) async {
      invoice = await _insertInvoice(
        txn,
        invoiceId: const Uuid().v4(),
        deviceId: deviceId,
        createdAt: now,
        movementAt: now,
        customerName: customerName,
        customerId: customerId,
        paymentType: paymentType,
        note: note,
        lines: lines,
      );
    });

    LocalChanges.mark();
    return invoice;
  }

  /// ویرایش فاکتور = ابطال فاکتور قدیمی + ثبت نسخه‌ی اصلاح‌شده، در یک تراکنش.
  ///
  /// - نسخه‌ی جدید شماره‌ی تازه می‌گیرد ولی createdAt فاکتور قدیمی را نگه
  ///   می‌دارد تا تاریخ در تقویم و گزارش‌ها عوض نشود.
  /// - فاکتور قدیمی با replaced_by = شناسه‌ی نسخه‌ی جدید باطل می‌شود.
  /// - اگر فاکتور باطل بوده یا برگشتی دارد StateError پرتاب می‌شود
  ///   و هیچ‌چیز ثبت نمی‌شود.
  Future<Invoice> editInvoice({
    required String oldInvoiceId,
    required String deviceId,
    String? customerName,
    String? customerId,
    String paymentType = 'cash',
    String? note,
    required List<InvoiceDraftLine> lines,
  }) async {
    if (lines.isEmpty) {
      throw StateError('فاکتور باید حداقل یک ردیف داشته باشد');
    }
    final db = await _appDb.database;
    final now = DateTime.now().millisecondsSinceEpoch;
    late Invoice invoice;

    await db.transaction((txn) async {
      final old = await txn.query(
        'invoices',
        columns: ['created_at'],
        where: 'id = ?',
        whereArgs: [oldInvoiceId],
        limit: 1,
      );
      if (old.isEmpty) throw StateError('فاکتور پیدا نشد');
      final oldCreatedAt = old.first['created_at'] as int;

      invoice = await _insertInvoice(
        txn,
        invoiceId: const Uuid().v4(),
        deviceId: deviceId,
        createdAt: oldCreatedAt,
        movementAt: now,
        customerName: customerName,
        customerId: customerId,
        paymentType: paymentType,
        note: note,
        lines: lines,
      );

      // اگر قبلاً باطل شده یا برگشتی دارد، همین‌جا StateError می‌دهد
      // و کل تراکنش (از جمله فاکتور جدید) برگردانده می‌شود
      await _voidInTxn(
        txn,
        invoiceId: oldInvoiceId,
        deviceId: deviceId,
        reason: 'ویرایش فاکتور؛ جایگزین: ${invoice.invoiceNo}',
        replacedBy: invoice.id,
        now: now,
      );
    });

    LocalChanges.mark();
    return invoice;
  }

  /// ردیف‌های یک فاکتور به شکل ردیف قابل‌ویرایش (برای صفحه‌ی ویرایش).
  /// موجودی هر ردیف = موجودی فعلی + تعداد همان کالا در این فاکتور،
  /// چون با ویرایش، فاکتور قدیمی ابطال و کالاها آزاد می‌شوند.
  Future<List<InvoiceDraftLine>> editableLines(String invoiceId) async {
    final db = await _appDb.database;
    final rows = await db.query(
      'invoice_items',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
      orderBy: 'rowid',
    );
    if (rows.isEmpty) return [];

    final oldQty = <String, double>{};
    for (final r in rows) {
      final id = r['product_id'] as String;
      oldQty[id] = (oldQty[id] ?? 0) + (r['qty'] as num).toDouble();
    }
    final ids = oldQty.keys.toList();
    final marks = List.filled(ids.length, '?').join(',');

    final stockRows = await db.rawQuery(
      'SELECT product_id, SUM(qty) AS s FROM stock_movements '
      'WHERE product_id IN ($marks) GROUP BY product_id',
      ids,
    );
    final stock = <String, double>{
      for (final r in stockRows)
        r['product_id'] as String: ((r['s'] as num?) ?? 0).toDouble(),
    };

    // نام عکس کالاها (فقط ظاهری؛ اگر خوانده نشد ردیف‌ها بدون عکس نشان داده می‌شوند)
    final images = <String, String?>{};
    try {
      final imgRows = await db.query(
        'products',
        columns: ['id', 'image_name'],
        where: 'id IN ($marks)',
        whereArgs: ids,
      );
      for (final r in imgRows) {
        images[r['id'] as String] = r['image_name'] as String?;
      }
    } catch (_) {}

    final result = <InvoiceDraftLine>[];
    for (final r in rows) {
      final id = r['product_id'] as String;
      final line = InvoiceDraftLine(
        productId: id,
        productName: r['product_name'] as String,
        imageName: images[id],
        unit: r['unit'] as String,
        stock: _r3((stock[id] ?? 0) + (oldQty[id] ?? 0)),
        unitPrice: (r['unit_price'] as num).toInt(),
      );
      line.qty = (r['qty'] as num).toDouble();
      result.add(line);
    }
    return result;
  }

  /// ابطال فاکتور (فقط ادمین؛ کنترل نقش در صفحه انجام می‌شود).
  ///
  /// - خود فاکتور و ردیف‌هایش دست‌نخورده می‌مانند و یک رکورد ابطال ثبت می‌شود.
  /// - برای هر حرکت فروش، یک حرکت معکوس (type = 'void') ثبت می‌شود تا
  ///   موجودی برگردد. شناسه‌ها قطعی هستند (void-...) تا ابطال هم‌زمان روی
  ///   دو گوشی، موجودی را دو بار برنگرداند.
  /// - اگر فاکتور برگشتی دارد یا قبلاً باطل شده، StateError پرتاب می‌شود
  ///   و هیچ‌چیز ثبت نمی‌شود.
  Future<void> voidInvoice({
    required String invoiceId,
    required String deviceId,
    String? reason,
  }) async {
    final db = await _appDb.database;
    final now = DateTime.now().millisecondsSinceEpoch;

    await db.transaction((txn) async {
      await _voidInTxn(
        txn,
        invoiceId: invoiceId,
        deviceId: deviceId,
        reason: reason,
        replacedBy: null,
        now: now,
      );
    });

    LocalChanges.mark();
  }

  /// جدیدترین فاکتورها (فاکتور باطل‌شده هم هست و voidedAt دارد)
  Future<List<Invoice>> list({int limit = 3000}) async {
    final db = await _appDb.database;
    final rows = await db.rawQuery(
      '$_selectWithVoid ORDER BY i.created_at DESC LIMIT ?',
      [limit],
    );
    return rows.map(Invoice.fromMap).toList();
  }

  /// یک فاکتور همراه با وضعیت ابطال؛ اگر نبود null
  Future<Invoice?> get(String id) async {
    final db = await _appDb.database;
    final rows = await db.rawQuery(
      '$_selectWithVoid WHERE i.id = ? LIMIT 1',
      [id],
    );
    if (rows.isEmpty) return null;
    return Invoice.fromMap(rows.first);
  }

  /// ردیف‌های یک فاکتور
  Future<List<InvoiceItem>> items(String invoiceId) async {
    final db = await _appDb.database;
    final rows = await db.query(
      'invoice_items',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
      orderBy: 'rowid',
    );
    return rows.map(InvoiceItem.fromMap).toList();
  }

  // ---------------------------------------------------------------
  // منطق مشترک داخل تراکنش
  // ---------------------------------------------------------------

  static double _r3(double v) => double.parse(v.toStringAsFixed(3));

  /// درج فاکتور + ردیف‌ها + حرکت‌های فروش داخل تراکنش داده‌شده.
  /// createdAt تاریخ فاکتور است؛ movementAt زمان واقعی حرکت موجودی.
  Future<Invoice> _insertInvoice(
    Transaction txn, {
    required String invoiceId,
    required String deviceId,
    required int createdAt,
    required int movementAt,
    String? customerName,
    String? customerId,
    required String paymentType,
    String? note,
    required List<InvoiceDraftLine> lines,
  }) async {
    final total = lines.fold<int>(0, (sum, l) => sum + l.total);

    // شماره فاکتور: چهار حرف اول شناسه گوشی + شمارنده این گوشی
    final seqRows = await txn.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['invoice_seq'],
      limit: 1,
    );
    final lastSeq = seqRows.isEmpty
        ? 0
        : int.tryParse(seqRows.first['value'] as String) ?? 0;
    final seq = lastSeq + 1;
    await txn.insert(
      'app_settings',
      {'key': 'invoice_seq', 'value': '$seq'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    final code = deviceId.replaceAll('-', '').substring(0, 4).toUpperCase();
    final invoiceNo = 'F-$code-${seq.toString().padLeft(4, '0')}';

    final invoice = Invoice(
      id: invoiceId,
      invoiceNo: invoiceNo,
      customerName: customerName,
      customerId: customerId,
      paymentType: paymentType,
      note: note,
      total: total,
      createdAt: createdAt,
      deviceId: deviceId,
    );
    await txn.insert('invoices', invoice.toMap());

    for (final l in lines) {
      // قیمت خرید همین لحظه (اگر این گوشی قیمت خرید داشته باشد)
      final costRows = await txn.query(
        'product_costs',
        columns: ['buy_price'],
        where: 'product_id = ?',
        whereArgs: [l.productId],
        limit: 1,
      );
      final cost =
          costRows.isEmpty ? null : costRows.first['buy_price'] as int;

      await txn.insert('invoice_items', {
        'id': const Uuid().v4(),
        'invoice_id': invoiceId,
        'product_id': l.productId,
        'product_name': l.productName, // کپی نام برای فاکتورهای قدیمی
        'unit': l.unit,
        'qty': l.qty,
        'unit_price': l.unitPrice,
        'cost_price': cost,
      });

      // فروش = تغییر منفی موجودی
      await txn.insert('stock_movements', {
        'id': const Uuid().v4(),
        'product_id': l.productId,
        'qty': -l.qty,
        'type': 'sale',
        'ref_id': invoiceId,
        'created_at': movementAt,
        'device_id': deviceId,
      });
    }

    return invoice;
  }

  /// ابطال داخل تراکنش داده‌شده (بررسی‌ها، رکورد ابطال و حرکت‌های معکوس)
  Future<void> _voidInTxn(
    Transaction txn, {
    required String invoiceId,
    required String deviceId,
    String? reason,
    String? replacedBy,
    required int now,
  }) async {
    final voidId = 'void-$invoiceId';
    final cleanReason = reason?.trim();

    final inv = await txn.query(
      'invoices',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [invoiceId],
      limit: 1,
    );
    if (inv.isEmpty) throw StateError('فاکتور پیدا نشد');

    final already = await txn.query(
      'invoice_voids',
      columns: ['id'],
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
      limit: 1,
    );
    if (already.isNotEmpty) {
      throw StateError('این فاکتور قبلاً باطل شده است');
    }

    final hasReturn = await txn.query(
      'returns',
      columns: ['id'],
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
      limit: 1,
    );
    if (hasReturn.isNotEmpty) {
      throw StateError(
        'این فاکتور برگشتی دارد و باطل یا ویرایش نمی‌شود. '
        'اگر لازم است، برگشتی را رسیدگی کن.',
      );
    }

    final sales = await txn.query(
      'stock_movements',
      where: "ref_id = ? AND type = 'sale'",
      whereArgs: [invoiceId],
    );

    await txn.insert(
      'invoice_voids',
      {
        'id': voidId,
        'invoice_id': invoiceId,
        'reason':
            (cleanReason == null || cleanReason.isEmpty) ? null : cleanReason,
        'replaced_by': replacedBy,
        'created_at': now,
        'device_id': deviceId,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );

    for (final m in sales) {
      final q = m['qty'] as num;
      await txn.insert(
        'stock_movements',
        {
          'id': 'void-${m['id']}',
          'product_id': m['product_id'],
          'qty': -q, // معکوس فروش = افزایش موجودی
          'type': 'void',
          'ref_id': voidId,
          'created_at': now,
          'device_id': deviceId,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }
}