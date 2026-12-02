import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'sync_models.dart';
import 'sync_store.dart';

/// بخش اعمال همگام‌سازی: ادغام ردیف‌ها و درج رویدادهای دریافتی.
class SyncApply {
  SyncApply({required this.openDb});

  final Future<Database> Function() openDb;

  // ----------------------------- قفل سراسری -----------------------------

  static bool _busy = false;
  static bool get isBusy => _busy;

  /// فقط یک عملیات همگام‌سازی در هر لحظه (چه سرور، چه کلاینت)
  static Future<T> exclusive<T>(Future<T> Function() action) async {
    if (_busy) throw SyncException.busy();
    _busy = true;
    try {
      return await action();
    } finally {
      _busy = false;
    }
  }

  // ----------------------------- بک‌آپ -----------------------------

  static bool _backedUp = false;

  /// پشتیبان‌گیری از دیتابیس؛ مسیر فایل پشتیبان را برمی‌گرداند
  Future<String> backupNow() async {
    final db = await openDb();
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {
      // اگر WAL فعال نباشد خطا مهم نیست
    }
    final target = '${db.path}.bak';
    await File(db.path).copy(target);
    return target;
  }

  /// قبل از اولین اعمال داده در هر اجرای برنامه، یک‌بار بک‌آپ می‌گیرد
  Future<void> ensureBackup() async {
    if (_backedUp) return;
    await backupNow();
    _backedUp = true;
  }

  // ----------------------------- مشخصات ستون‌ها -----------------------------
  // s = رشته (پیش‌فرض خالی)، n = رشته یا null، i = عدد صحیح، d = اعشاری

  static const Map<String, Map<String, String>> _lwwSpec = {
    SyncKinds.products: {
      'id': 's',
      'name': 's',
      'part_number': 's',
      'car_model': 's',
      'barcode': 'n',
      'image_name': 'n',
      'unit': 's',
      'category_id': 'n',
      'sell_price': 'i',
      'updated_at': 'i',
      'updated_by': 's',
      'is_deleted': 'i',
    },
    SyncKinds.productCosts: {
      'product_id': 's',
      'buy_price': 'i',
      'updated_at': 'i',
      'updated_by': 's',
    },
    SyncKinds.categories: {
      'id': 's',
      'name': 's',
      'sort_order': 'i',
      'updated_at': 'i',
      'updated_by': 's',
      'is_deleted': 'i',
    },
    SyncKinds.customers: {
      'id': 's',
      'name': 's',
      'phone': 's',
      'note': 's',
      'updated_at': 'i',
      'updated_by': 's',
      'is_deleted': 'i',
    },
  };

  static const Map<String, String> _invoiceSpec = {
    'id': 's',
    'invoice_no': 's',
    'customer_name': 'n',
    'total': 'i',
    'created_at': 'i',
    'device_id': 's',
    'customer_id': 'n',
    'payment_type': 's',
    'note': 'n',
  };

  static const Map<String, String> _invoiceItemSpec = {
    'id': 's',
    'invoice_id': 's',
    'product_id': 's',
    'product_name': 's',
    'unit': 's',
    'qty': 'd',
    'unit_price': 'i',
    'cost_price': 'i',
  };

  static const Map<String, String> _returnSpec = {
    'id': 's',
    'return_no': 's',
    'invoice_id': 's',
    'customer_id': 'n',
    'total': 'i',
    'note': 'n',
    'created_at': 'i',
    'device_id': 's',
  };

  static const Map<String, String> _returnItemSpec = {
    'id': 's',
    'return_id': 's',
    'invoice_item_id': 's',
    'product_id': 's',
    'product_name': 's',
    'unit': 's',
    'qty': 'd',
    'unit_price': 'i',
  };

  static const Map<String, String> _movementSpec = {
    'id': 's',
    'product_id': 's',
    'qty': 'd',
    'type': 's',
    'ref_id': 'n',
    'created_at': 'i',
    'device_id': 's',
  };

  static const Map<String, String> _paymentSpec = {
    'id': 's',
    'customer_id': 's',
    'amount': 'i',
    'note': 'n',
    'created_at': 'i',
    'device_id': 's',
  };

  static const Map<String, String> _voidSpec = {
    'id': 's',
    'invoice_id': 's',
    'reason': 'n',
    'replaced_by': 'n',
    'created_at': 'i',
    'device_id': 's',
  };

  static final RegExp _imageNameRe = RegExp(r'^[A-Za-z0-9._-]{1,120}$');

  // ----------------------------- کمکی‌ها -----------------------------

  static Map<String, Object?>? _clean(Object? raw, Map<String, String> spec) {
    if (raw is! Map) return null;
    final out = <String, Object?>{};
    spec.forEach((col, t) {
      final v = raw[col];
      switch (t) {
        case 's':
          out[col] = v == null ? '' : '$v';
          break;
        case 'n':
          out[col] = v == null ? null : '$v';
          break;
        case 'i':
          out[col] = v is num ? v.toInt() : 0;
          break;
        default:
          out[col] = v is num ? v.toDouble() : 0.0;
      }
    });
    return out;
  }

  static Iterable<List<T>> _chunks<T>(List<T> list, int size) sync* {
    for (var i = 0; i < list.length; i += size) {
      yield list.sublist(i, i + size > list.length ? list.length : i + size);
    }
  }

  static void _warn(SyncResult result, String msg) {
    if (result.warnings.length < 10 && !result.warnings.contains(msg)) {
      result.warnings.add(msg);
    }
  }

  // ----------------------------- ردیف‌های قابل ویرایش (LWW) -----------------------------

  /// ردیف‌های دریافتی را با قانون LWW ادغام می‌کند. تعداد ردیف‌های اعمال‌شده را برمی‌گرداند.
  Future<int> applyRows(
    String table,
    List<dynamic> rows, {
    required bool allowCosts,
    required SyncResult result,
  }) async {
    final spec = _lwwSpec[table];
    if (spec == null) throw SyncException.badData('جدول نامعتبر');
    if (table == SyncKinds.productCosts && !allowCosts) return 0;

    final idCol = table == SyncKinds.productCosts ? 'product_id' : 'id';

    final cleaned = <Map<String, Object?>>[];
    for (final r in rows) {
      final c = _clean(r, spec);
      if (c == null) continue;
      if ((c[idCol] as String).isEmpty) continue;
      if ((c['updated_at'] as int) <= 0) continue;
      cleaned.add(c);
    }
    if (cleaned.isEmpty) return 0;

    await ensureBackup();
    final db = await openDb();
    var applied = 0;

    await db.transaction((txn) async {
      for (final chunk in _chunks(cleaned, 400)) {
        final ids = [for (final c in chunk) c[idCol] as String];
        final marks = List.filled(ids.length, '?').join(',');
        final local = await txn.query(
          table,
          columns: [idCol, 'updated_at', 'updated_by'],
          where: '$idCol IN ($marks)',
          whereArgs: ids,
        );
        final stamps = <String, RowStamp>{
          for (final r in local)
            r[idCol] as String: RowStamp(
              (r['updated_at'] as num?)?.toInt() ?? 0,
              (r['updated_by'] as String?) ?? '',
            ),
        };

        for (final c in chunk) {
          final id = c[idCol] as String;
          final incoming =
              RowStamp(c['updated_at'] as int, c['updated_by'] as String);
          final mine = stamps[id];
          if (mine != null && !incoming.isNewerThan(mine)) continue;

          if (table == SyncKinds.products) {
            await _fixProduct(txn, c, result);
          }

          if (mine == null) {
            await txn.insert(table, c,
                conflictAlgorithm: ConflictAlgorithm.ignore);
          } else {
            await txn.update(table, c, where: '$idCol = ?', whereArgs: [id]);
          }
          applied++;
        }
      }
    });

    result.countPulled(table, applied);
    return applied;
  }

  /// بارکد تکراری و نام فایل عکس نامعتبر را پیش از ذخیره اصلاح می‌کند
  Future<void> _fixProduct(
    Transaction txn,
    Map<String, Object?> c,
    SyncResult result,
  ) async {
    final img = c['image_name'] as String?;
    if (img != null && !_imageNameRe.hasMatch(img)) c['image_name'] = null;

    final barcode = c['barcode'] as String?;
    if (barcode != null && barcode.isNotEmpty) {
      final dup = await txn.query(
        'products',
        columns: ['id'],
        where: 'barcode = ? AND id != ?',
        whereArgs: [barcode, c['id']],
        limit: 1,
      );
      if (dup.isNotEmpty) {
        c['barcode'] = null;
        _warn(result, 'بارکد «$barcode» برای دو کالا ثبت شده بود و روی یکی حذف شد.');
      }
    }
  }

  // ----------------------------- رویدادها (Append-only) -----------------------------

  /// رویدادهای دریافتی را درج می‌کند. شناسه موجود نادیده گرفته می‌شود.
  ///
  /// [isAdmin]: این گوشی ادمین است (می‌تواند cost_price را از product_costs پر کند)
  /// [keepCosts]: طرف مقابل ادمین تأییدشده است و cost_price او معتبر است
  Future<int> applyEvents(
    List<dynamic> events, {
    required bool isAdmin,
    required bool keepCosts,
    required SyncResult result,
  }) async {
    if (events.isEmpty) return 0;
    await ensureBackup();
    final db = await openDb();

    var applied = 0;
    var failed = 0;

    for (final e in events) {
      if (e is! Map) {
        failed++;
        continue;
      }
      final type = e['type'];
      try {
        final ok = await db.transaction(
          (txn) => _applyEvent(txn, e, isAdmin, keepCosts && isAdmin, result),
        );
        if (ok) {
          applied++;
          result.countPulled('$type');
        }
      } catch (_) {
        failed++;
      }
    }

    if (failed > 0) _warn(result, '$failed رویداد دریافتی اعمال نشد.');
    return applied;
  }

  Future<bool> _exists(Transaction txn, String table, String id) async {
    final r = await txn.query(table,
        columns: ['id'], where: 'id = ?', whereArgs: [id], limit: 1);
    return r.isNotEmpty;
  }

  Future<void> _insert(
      Transaction txn, String table, Map<String, Object?> values) async {
    await txn.insert(table, values, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<bool> _applyEvent(
    Transaction txn,
    Map e,
    bool isAdmin,
    bool keepCosts,
    SyncResult result,
  ) async {
    final type = e['type'];
    final id = e['id'];
    final data = e['data'];
    if (type is! String || id is! String || id.isEmpty || data is! Map) {
      throw SyncException.badData('رویداد');
    }

    switch (type) {
      case SyncKinds.invoice:
        if (await _exists(txn, 'invoices', id)) return false;
        final head = _clean(data['invoice'], _invoiceSpec);
        if (head == null) throw SyncException.badData('فاکتور');
        head['id'] = id;
        await _insert(txn, 'invoices', head);

        for (final raw in (data['items'] as List? ?? const [])) {
          final it = _clean(raw, _invoiceItemSpec);
          if (it == null || (it['id'] as String).isEmpty) continue;
          it['invoice_id'] = id;
          var cost = keepCosts ? (it['cost_price'] as int) : 0;
          if (cost <= 0 && isAdmin) {
            final r = await txn.query('product_costs',
                columns: ['buy_price'],
                where: 'product_id = ?',
                whereArgs: [it['product_id']],
                limit: 1);
            if (r.isNotEmpty) cost = (r.first['buy_price'] as num?)?.toInt() ?? 0;
          }
          it['cost_price'] = cost;
          await _insert(txn, 'invoice_items', it);
        }

        for (final raw in (data['movements'] as List? ?? const [])) {
          final m = _clean(raw, _movementSpec);
          if (m == null || (m['id'] as String).isEmpty) continue;
          m['type'] = 'sale';
          m['ref_id'] = id;
          await _insert(txn, 'stock_movements', m);
        }

        final dup = await txn.query('invoices',
            columns: ['id'],
            where: 'invoice_no = ? AND id != ?',
            whereArgs: [head['invoice_no'], id],
            limit: 1);
        if (dup.isNotEmpty) {
          _warn(result, 'شماره فاکتور ${head['invoice_no']} تکراری است.');
        }
        return true;

      case SyncKinds.ret:
        if (await _exists(txn, 'returns', id)) return false;
        final head = _clean(data['return'], _returnSpec);
        if (head == null) throw SyncException.badData('برگشتی');
        head['id'] = id;
        await _insert(txn, 'returns', head);

        for (final raw in (data['items'] as List? ?? const [])) {
          final it = _clean(raw, _returnItemSpec);
          if (it == null || (it['id'] as String).isEmpty) continue;
          it['return_id'] = id;
          await _insert(txn, 'return_items', it);
        }

        for (final raw in (data['movements'] as List? ?? const [])) {
          final m = _clean(raw, _movementSpec);
          if (m == null || (m['id'] as String).isEmpty) continue;
          m['type'] = 'return';
          m['ref_id'] = id;
          await _insert(txn, 'stock_movements', m);
        }
        return true;

      case SyncKinds.payment:
        if (await _exists(txn, 'payments', id)) return false;
        final p = _clean(data['payment'], _paymentSpec);
        if (p == null) throw SyncException.badData('پرداخت');
        p['id'] = id;
        await _insert(txn, 'payments', p);
        return true;

      case SyncKinds.stock:
        if (await _exists(txn, 'stock_movements', id)) return false;
        final m = _clean(data['movement'], _movementSpec);
        if (m == null) throw SyncException.badData('موجودی');
        final t = m['type'];
        if (t != 'purchase' && t != 'adjust') {
          throw SyncException.badData('نوع حرکت موجودی');
        }
        m['id'] = id;
        m['ref_id'] = null;
        await _insert(txn, 'stock_movements', m);
        return true;

      case SyncKinds.invoiceVoid:
        if (await _exists(txn, 'invoice_voids', id)) return false;
        final v = _clean(data['void'], _voidSpec);
        if (v == null) throw SyncException.badData('ابطال فاکتور');
        v['id'] = id;
        final invoiceId = v['invoice_id'] as String;
        if (invoiceId.isEmpty) throw SyncException.badData('ابطال فاکتور');

        // فاکتور باید روی این گوشی باشد؛ وگرنه حرکت معکوس بدون حرکت فروش
        // ثبت می‌شود. با خطا رد می‌شود و در همگام‌سازی بعدی دوباره امتحان می‌شود.
        if (!await _exists(txn, 'invoices', invoiceId)) {
          throw SyncException.badData('فاکتور این ابطال هنوز نرسیده است');
        }

        // هر فاکتور فقط یک‌بار باطل می‌شود (مثلاً ابطال هم‌زمان روی دو گوشی)
        final already = await txn.query('invoice_voids',
            columns: ['id'],
            where: 'invoice_id = ?',
            whereArgs: [invoiceId],
            limit: 1);
        if (already.isNotEmpty) return false;

        await _insert(txn, 'invoice_voids', v);

        for (final raw in (data['movements'] as List? ?? const [])) {
          final m = _clean(raw, _movementSpec);
          if (m == null || (m['id'] as String).isEmpty) continue;
          m['type'] = 'void';
          m['ref_id'] = id;
          await _insert(txn, 'stock_movements', m);
        }
        return true;
    }
    throw SyncException.badData('نوع رویداد');
  }

  // ----------------------------- اطلاعات مغازه -----------------------------

  /// اگر اطلاعات دریافتی جدیدتر باشد ذخیره می‌کند و true برمی‌گرداند
  Future<bool> applyShop(ShopSnapshot s, SyncResult result) async {
    if (s.updatedAt <= 0) return false;
    final db = await openDb();

    final rows = await db.query('app_settings',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: ['shop_updated_at'],
        limit: 1);
    final mine = rows.isEmpty
        ? 0
        : int.tryParse('${rows.first['value'] ?? ''}') ?? 0;
    if (s.updatedAt <= mine) return false;

    await db.transaction((txn) async {
      final values = <String, String>{
        'shop_name': s.name,
        'shop_phone': s.phone,
        'shop_address': s.address,
        'shop_updated_at': '${s.updatedAt}',
      };
      for (final e in values.entries) {
        await txn.insert(
          'app_settings',
          {'key': e.key, 'value': e.value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    result.countPulled(SyncKinds.shop);
    return true;
  }
}