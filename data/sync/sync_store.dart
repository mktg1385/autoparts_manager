import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'sync_crypto.dart';
import 'sync_models.dart';

/// مهر زمانی یک ردیف قابل ویرایش (LWW): زمان و دستگاه آخرین ویرایش
class RowStamp {
  const RowStamp(this.updatedAt, this.updatedBy);

  final int updatedAt;
  final String updatedBy;

  List<Object> toJson() => [updatedAt, updatedBy];

  factory RowStamp.fromJson(dynamic v) {
    if (v is List && v.length >= 2 && v[0] is num && v[1] is String) {
      return RowStamp((v[0] as num).toInt(), v[1] as String);
    }
    throw SyncException.badData('digest');
  }

  /// قانون LWW: زمان بزرگ‌تر برنده است؛ در تساوی، updated_by بزرگ‌تر
  bool isNewerThan(RowStamp other) =>
      updatedAt > other.updatedAt ||
      (updatedAt == other.updatedAt &&
          updatedBy.compareTo(other.updatedBy) > 0);
}

/// بخش خواندن همگام‌سازی: ساخت Manifest، digest، ردیف‌ها و رویدادها.
/// این کلاس هیچ‌چیز را در دیتابیس تغییر نمی‌دهد.
///
/// فیلتر نقش: پارامتر [allowCosts] فقط وقتی true باشد که این گوشی ادمین است
/// و طرف مقابل هم کد ادمین را ثابت کرده. در غیر این صورت هیچ قیمت خریدی
/// (product_costs و invoice_items.cost_price) از این کلاس بیرون نمی‌رود.
class SyncStore {
  SyncStore({required this.openDb, required this.dbVersion});

  final Future<Database> Function() openDb;
  final int dbVersion;

  /// حداکثر تعداد شناسه در یک کوئری IN (حد SQLite ۹۹۹ متغیر است)
  static const int idChunk = 400;

  /// اندازه پیشنهادی هر دسته انتقال
  static const int batchSize = 300;

  static final RegExp _monthRe = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$');

  // ----------------------------- کمکی‌ها -----------------------------

  static void _checkTable(String table) {
    if (!SyncKinds.lwwTables.contains(table)) {
      throw SyncException.badData('جدول نامعتبر');
    }
  }

  static String _idColumn(String table) =>
      table == SyncKinds.productCosts ? 'product_id' : 'id';

  static int _int(Object? v) => (v is num) ? v.toInt() : 0;

  /// مقدار qty همیشه گرد می‌شود؛ عدد صحیح به‌صورت int فرستاده می‌شود
  static Object? _qty(Object? v) {
    if (v is! num) return v;
    final r = (v * 10000).round() / 10000;
    return r == r.roundToDouble() ? r.round() : r;
  }

  /// کپی ردیف به شکل قابل‌ارسال در JSON
  static Map<String, Object?> _plain(
    Map<String, Object?> row, {
    bool hideCost = false,
  }) {
    final out = <String, Object?>{};
    row.forEach((k, v) {
      if (v is Uint8List) return;
      out[k] = (k == 'qty') ? _qty(v) : v;
    });
    if (hideCost && out.containsKey('cost_price')) out['cost_price'] = null;
    return out;
  }

  static Iterable<List<T>> _chunks<T>(List<T> list, int size) sync* {
    for (var i = 0; i < list.length; i += size) {
      yield list.sublist(i, math.min(i + size, list.length));
    }
  }

  Future<List<Map<String, Object?>>> _byIds(
    Database db,
    String table,
    String column,
    List<String> ids, {
    String? extraWhere,
  }) async {
    final out = <Map<String, Object?>>[];
    for (final c in _chunks(ids, idChunk)) {
      final marks = List.filled(c.length, '?').join(',');
      final where = extraWhere == null
          ? '$column IN ($marks)'
          : '$column IN ($marks) AND $extraWhere';
      out.addAll(await db.query(table, where: where, whereArgs: c));
    }
    return out;
  }

  static Map<String, List<Map<String, Object?>>> _group(
    List<Map<String, Object?>> rows,
    String key,
  ) {
    final m = <String, List<Map<String, Object?>>>{};
    for (final r in rows) {
      (m[r[key] as String] ??= []).add(r);
    }
    return m;
  }

  static int _stampHash(String id, RowStamp s) =>
      SyncCrypto.rowHash('$id|${s.updatedBy}', s.updatedAt);

  Future<String?> _setting(Database db, String key) async {
    final rows = await db.query('app_settings',
        columns: ['value'], where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  // ----------------------------- digest ردیف‌های LWW -----------------------------

  /// شناسه ← مهر زمانی، برای همه ردیف‌های ویرایش‌شده (حذف‌شده‌ها هم هستند).
  /// ردیف‌های seed با updated_at=0 عمداً شامل نمی‌شوند.
  Future<Map<String, RowStamp>> digest(String table) async {
    _checkTable(table);
    final db = await openDb();
    return _stamps(db, table);
  }

  Future<Map<String, RowStamp>> _stamps(Database db, String table) async {
    final idCol = _idColumn(table);
    final rows = await db.query(
      table,
      columns: [idCol, 'updated_at', 'updated_by'],
      where: 'updated_at > 0',
    );
    final out = <String, RowStamp>{};
    for (final r in rows) {
      out[r[idCol] as String] = RowStamp(
        _int(r['updated_at']),
        (r['updated_by'] as String?) ?? '',
      );
    }
    return out;
  }

  /// ردیف‌های کامل برای ارسال. قیمت خرید فقط با [allowCosts] برمی‌گردد.
  Future<List<Map<String, Object?>>> readRows(
    String table,
    List<String> ids, {
    required bool allowCosts,
  }) async {
    _checkTable(table);
    if (table == SyncKinds.productCosts && !allowCosts) return const [];
    if (ids.isEmpty) return const [];
    final db = await openDb();
    final rows = await _byIds(db, table, _idColumn(table), ids,
        extraWhere: 'updated_at > 0');
    return rows.map((r) => _plain(r)).toList();
  }

  // ----------------------------- رویدادها -----------------------------

  Future<List<Map<String, Object?>>> _eventKeys(
    Database db,
    String type,
  ) {
    switch (type) {
      case SyncKinds.invoice:
        return db.query('invoices', columns: ['id', 'created_at']);
      case SyncKinds.ret:
        return db.query('returns', columns: ['id', 'created_at']);
      case SyncKinds.payment:
        return db.query('payments', columns: ['id', 'created_at']);
      case SyncKinds.stock:
        return db.query(
          'stock_movements',
          columns: ['id', 'created_at'],
          where: "ref_id IS NULL AND type IN ('purchase','adjust')",
        );
      case SyncKinds.invoiceVoid:
        return db.query('invoice_voids', columns: ['id', 'created_at']);
      default:
        throw SyncException.badData('نوع رویداد نامعتبر');
    }
  }

  /// بازه [شروع، پایان) یک ماه UTC به میلی‌ثانیه
  static List<int> _monthRange(String month) {
    if (!_monthRe.hasMatch(month)) throw SyncException.badData('ماه');
    final y = int.parse(month.substring(0, 4));
    final m = int.parse(month.substring(5, 7));
    final start = DateTime.utc(y, m).millisecondsSinceEpoch;
    final end = DateTime.utc(y, m + 1).millisecondsSinceEpoch;
    return [start, end];
  }

  /// شناسه رویدادهای یک نوع در یک ماه
  Future<List<String>> eventIds(String type, String month) async {
    final range = _monthRange(month);
    final db = await openDb();
    final rows = await _eventKeys(db, type);
    return [
      for (final r in rows)
        if (_int(r['created_at']) >= range[0] &&
            _int(r['created_at']) < range[1])
          r['id'] as String,
    ];
  }

  /// رویدادهای کامل برای ارسال. هر مورد:
  /// {type, id, createdAt, data:{...}}
  Future<List<Map<String, Object?>>> buildEvents(
    String type,
    List<String> ids, {
    required bool allowCosts,
  }) async {
    if (!SyncKinds.eventTypes.contains(type)) {
      throw SyncException.badData('نوع رویداد نامعتبر');
    }
    if (ids.isEmpty) return const [];
    final db = await openDb();
    final out = <Map<String, Object?>>[];

    Map<String, Object?> entry(
        String id, Object? createdAt, Map<String, Object?> data) {
      return {
        'type': type,
        'id': id,
        'createdAt': _int(createdAt),
        'data': data,
      };
    }

    for (final chunk in _chunks(ids, idChunk)) {
      switch (type) {
        case SyncKinds.invoice:
          final heads = await _byIds(db, 'invoices', 'id', chunk);
          final hids = [for (final h in heads) h['id'] as String];
          final items = _group(
              await _byIds(db, 'invoice_items', 'invoice_id', hids),
              'invoice_id');
          final moves = _group(
              await _byIds(db, 'stock_movements', 'ref_id', hids,
                  extraWhere: "type = 'sale'"),
              'ref_id');
          for (final h in heads) {
            final id = h['id'] as String;
            out.add(entry(id, h['created_at'], {
              'invoice': _plain(h),
              'items': [
                for (final r in items[id] ?? const <Map<String, Object?>>[])
                  _plain(r, hideCost: !allowCosts),
              ],
              'movements': [
                for (final r in moves[id] ?? const <Map<String, Object?>>[])
                  _plain(r),
              ],
            }));
          }
          break;

        case SyncKinds.ret:
          final heads = await _byIds(db, 'returns', 'id', chunk);
          final hids = [for (final h in heads) h['id'] as String];
          final items = _group(
              await _byIds(db, 'return_items', 'return_id', hids),
              'return_id');
          final moves = _group(
              await _byIds(db, 'stock_movements', 'ref_id', hids,
                  extraWhere: "type = 'return'"),
              'ref_id');
          for (final h in heads) {
            final id = h['id'] as String;
            out.add(entry(id, h['created_at'], {
              'return': _plain(h),
              'items': [
                for (final r in items[id] ?? const <Map<String, Object?>>[])
                  _plain(r),
              ],
              'movements': [
                for (final r in moves[id] ?? const <Map<String, Object?>>[])
                  _plain(r),
              ],
            }));
          }
          break;

        case SyncKinds.payment:
          for (final r in await _byIds(db, 'payments', 'id', chunk)) {
            out.add(entry(
                r['id'] as String, r['created_at'], {'payment': _plain(r)}));
          }
          break;

        case SyncKinds.stock:
          final rows = await _byIds(db, 'stock_movements', 'id', chunk,
              extraWhere: "ref_id IS NULL AND type IN ('purchase','adjust')");
          for (final r in rows) {
            out.add(entry(
                r['id'] as String, r['created_at'], {'movement': _plain(r)}));
          }
          break;

        case SyncKinds.invoiceVoid:
          // ابطال + حرکت‌های معکوس موجودی (ref_id آن‌ها شناسه خود ابطال است)
          final heads = await _byIds(db, 'invoice_voids', 'id', chunk);
          final hids = [for (final h in heads) h['id'] as String];
          final moves = _group(
              await _byIds(db, 'stock_movements', 'ref_id', hids,
                  extraWhere: "type = 'void'"),
              'ref_id');
          for (final h in heads) {
            final id = h['id'] as String;
            out.add(entry(id, h['created_at'], {
              'void': _plain(h),
              'movements': [
                for (final r in moves[id] ?? const <Map<String, Object?>>[])
                  _plain(r),
              ],
            }));
          }
          break;
      }
    }
    return out;
  }

  // ----------------------------- Manifest -----------------------------

  /// خلاصه داده‌های این گوشی.
  /// [includeCosts]: خلاصه product_costs فقط وقتی لازم است که طرف مقابل
  /// ادمین تأییدشده باشد.
  Future<SyncManifest> buildManifest({
    required String deviceId,
    required String deviceName,
    required bool includeCosts,
  }) async {
    final db = await openDb();

    final tables = <String, List<int>>{};
    for (final t in SyncKinds.lwwTables) {
      if (t == SyncKinds.productCosts && !includeCosts) continue;
      final stamps = await _stamps(db, t);
      var x = 0;
      stamps.forEach((id, s) => x ^= _stampHash(id, s));
      tables[t] = [stamps.length, x];
    }

    final events = <String, Map<String, List<int>>>{};
    for (final type in SyncKinds.eventTypes) {
      final rows = await _eventKeys(db, type);
      final counts = <String, int>{};
      final xors = <String, int>{};
      for (final r in rows) {
        final month = SyncCrypto.monthKey(_int(r['created_at']));
        counts[month] = (counts[month] ?? 0) + 1;
        xors[month] =
            (xors[month] ?? 0) ^ SyncCrypto.eventHash(r['id'] as String);
      }
      events[type] = {
        for (final m in counts.keys) m: [counts[m]!, xors[m]!],
      };
    }

    return SyncManifest(
      protocol: kSyncProtocol,
      dbVersion: dbVersion,
      deviceId: deviceId,
      deviceName: deviceName,
      time: DateTime.now().millisecondsSinceEpoch,
      shopUpdatedAt: await shopUpdatedAt(),
      tables: tables,
      events: events,
    );
  }

  // ----------------------------- اطلاعات مغازه -----------------------------

  Future<int> shopUpdatedAt() async {
    final db = await openDb();
    return int.tryParse(await _setting(db, 'shop_updated_at') ?? '') ?? 0;
  }

  /// اطلاعات مغازه؛ اگر هرگز ویرایش نشده باشد null (تا پیش‌فرض‌ها پخش نشوند)
  Future<ShopSnapshot?> readShop() async {
    final db = await openDb();
    final at = int.tryParse(await _setting(db, 'shop_updated_at') ?? '') ?? 0;
    if (at <= 0) return null;
    return ShopSnapshot(
      name: await _setting(db, 'shop_name') ?? '',
      phone: await _setting(db, 'shop_phone') ?? '',
      address: await _setting(db, 'shop_address') ?? '',
      updatedAt: at,
    );
  }

  // ----------------------------- آمار -----------------------------

  Future<ShopSnapshotStats> stats() async {
    final db = await openDb();
    Future<int> count(String sql) async =>
        Sqflite.firstIntValue(await db.rawQuery(sql)) ?? 0;

    return ShopSnapshotStats(
      products: await count('SELECT COUNT(*) FROM products WHERE is_deleted = 0'),
      customers:
          await count('SELECT COUNT(*) FROM customers WHERE is_deleted = 0'),
      invoices: await count('SELECT COUNT(*) FROM invoices'),
      buyPrices: await count('SELECT COUNT(*) FROM product_costs'),
    );
  }
}