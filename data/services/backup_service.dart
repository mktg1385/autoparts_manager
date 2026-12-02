import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shamsi_date/shamsi_date.dart';
import 'package:sqflite/sqflite.dart';

import '../providers.dart';
import '../sync/local_changes.dart';
import '../sync/sync_apply.dart';

/// خطای پشتیبان‌گیری یا بازیابی با پیام فارسی قابل نمایش
class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// خلاصه محتوای یک فایل پشتیبان (برای نمایش قبل از بازیابی)
class BackupInfo {
  const BackupInfo({
    required this.dbVersion,
    required this.createdAt,
    required this.shopName,
    required this.products,
    required this.customers,
    required this.invoices,
    required this.images,
    required this.sizeBytes,
  });

  final int dbVersion;
  final int createdAt;
  final String shopName;
  final int products;
  final int customers;
  final int invoices;
  final int images;
  final int sizeBytes;
}

/// نتیجه بازیابی
class RestoreResult {
  const RestoreResult({required this.imagesAdded});

  /// تعداد عکس‌هایی که روی این گوشی نبود و اضافه شد
  final int imagesAdded;
}

/// پشتیبان‌گیری از کل داده‌ها در یک فایل .mbak و بازیابی از آن.
///
/// قالب فایل: ۵ بایت امضا (MBAK1) و سپس چند بخش پشت‌سرهم:
/// [طول نام: ۲ بایت][نام][طول داده: ۴ بایت][داده] و در پایان دو بایت صفر.
/// بخش‌ها: meta.json، db (فایل دیتابیس)، img/<نام عکس>.
class BackupService {
  BackupService({required this.openDb, required this.imagesDir});

  final Future<Database> Function() openDb;
  final Future<String> Function() imagesDir;

  static const List<int> _magic = [0x4D, 0x42, 0x41, 0x4B, 0x31];
  static const int _maxMeta = 1024 * 1024;
  static const String _truncated =
      'فایل پشتیبان ناقص است (شاید دانلود یا ارسال کامل نشده). دوباره بگیرش.';

  static final RegExp _nameRe = RegExp(r'^[A-Za-z0-9._-]{1,120}$');

  /// کلیدهایی که هویت همین گوشی هستند و با بازیابی عوض نمی‌شوند
  static const Set<String> _identityKeys = {
    'device_id',
    'device_name',
    'role',
    'user_username',
    'user_phone',
    'logged_in',
    'shop_code',
    'admin_code',
    'bg_sync',
    'bg_from',
    'bg_to',
    'auto_sync',
  };

  /// شمارنده‌ها هیچ‌وقت عقب نمی‌روند
  static const List<String> _seqKeys = ['invoice_seq', 'return_seq'];

  // ----------------------------- کمکی‌ها -----------------------------

  static int _i(Object? v) => v is num ? v.toInt() : 0;

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _stamp(DateTime d) {
    final j = Jalali.fromDateTime(d);
    return '${j.year}-${_two(j.month)}-${_two(j.day)}-${_two(d.hour)}${_two(d.minute)}';
  }

  Future<int> _count(Database db, String sql) async =>
      Sqflite.firstIntValue(await db.rawQuery(sql)) ?? 0;

  Future<int> _userVersion(Database db) async =>
      Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')) ?? 0;

  Future<void> _checkpoint(Database db) async {
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {
      // اگر WAL فعال نباشد مهم نیست
    }
  }

  /// مقدار یک تنظیم از دیتابیس اصلی ('main') یا فایل ضمیمه‌شده ('bk')
  Future<String> _setting(Database db, String schema, String key) async {
    final rows = await db.rawQuery(
      'SELECT value FROM $schema.app_settings WHERE key = ?',
      [key],
    );
    if (rows.isEmpty) return '';
    return (rows.first['value'] as String?) ?? '';
  }

  // ----------------------------- خواندن/نوشتن قالب فایل -----------------------------

  static Future<void> _writeHeader(
      RandomAccessFile out, String name, int len) async {
    final nameBytes = utf8.encode(name);
    final head = ByteData(2)..setUint16(0, nameBytes.length);
    await out.writeFrom(head.buffer.asUint8List());
    await out.writeFrom(nameBytes);
    final size = ByteData(4)..setUint32(0, len);
    await out.writeFrom(size.buffer.asUint8List());
  }

  static Future<void> _writeBytes(
      RandomAccessFile out, String name, List<int> data) async {
    await _writeHeader(out, name, data.length);
    await out.writeFrom(data);
  }

  static Future<void> _writeFile(
      RandomAccessFile out, String name, File src) async {
    final len = await src.length();
    await _writeHeader(out, name, len);
    var written = 0;
    await for (final chunk in src.openRead()) {
      await out.writeFrom(chunk);
      written += chunk.length;
    }
    if (written != len) {
      throw const BackupException('یکی از فایل‌ها هنگام ساخت پشتیبان تغییر کرد. دوباره امتحان کن.');
    }
  }

  static Future<Uint8List> _readExact(RandomAccessFile f, int n) async {
    final b = BytesBuilder(copy: false);
    var left = n;
    while (left > 0) {
      final chunk = await f.read(left);
      if (chunk.isEmpty) throw const BackupException(_truncated);
      b.add(chunk);
      left -= chunk.length;
    }
    return b.takeBytes();
  }

  static Future<void> _checkMagic(RandomAccessFile f) async {
    final head = await f.read(_magic.length);
    if (head.length != _magic.length) {
      throw const BackupException('این فایل، پشتیبان این برنامه نیست.');
    }
    for (var i = 0; i < _magic.length; i++) {
      if (head[i] != _magic[i]) {
        throw const BackupException('این فایل، پشتیبان این برنامه نیست.');
      }
    }
  }

  /// نام بخش بعدی؛ null یعنی به نشانه پایان رسیدیم
  static Future<String?> _readName(RandomAccessFile f) async {
    final h = await _readExact(f, 2);
    final n = ByteData.sublistView(h).getUint16(0);
    if (n == 0) return null;
    return utf8.decode(await _readExact(f, n), allowMalformed: true);
  }

  static Future<int> _readLen(RandomAccessFile f) async {
    final b = await _readExact(f, 4);
    return ByteData.sublistView(b).getUint32(0);
  }

  static Future<void> _skip(RandomAccessFile f, int len) async {
    final pos = await f.position();
    if (pos + len > await f.length()) throw const BackupException(_truncated);
    await f.setPosition(pos + len);
  }

  static Future<void> _copyTo(RandomAccessFile src, int len, File dest) async {
    final out = await dest.open(mode: FileMode.write);
    try {
      var left = len;
      while (left > 0) {
        final chunk = await src.read(left < 65536 ? left : 65536);
        if (chunk.isEmpty) throw const BackupException(_truncated);
        await out.writeFrom(chunk);
        left -= chunk.length;
      }
    } finally {
      await out.close();
    }
  }

  static Map<String, dynamic> _parseMeta(Uint8List bytes) {
    try {
      final j = jsonDecode(utf8.decode(bytes));
      if (j is Map<String, dynamic> && j['format'] == 1) return j;
    } catch (_) {}
    throw const BackupException('اطلاعات داخل فایل پشتیبان خوانده نشد.');
  }

  static BackupInfo _infoFrom(Map<String, dynamic> m, int size) => BackupInfo(
        dbVersion: _i(m['dbVersion']),
        createdAt: _i(m['createdAt']),
        shopName: (m['shopName'] as String?) ?? '',
        products: _i(m['products']),
        customers: _i(m['customers']),
        invoices: _i(m['invoices']),
        images: _i(m['images']),
        sizeBytes: size,
      );

  // ----------------------------- ساخت پشتیبان -----------------------------

  /// فایل پشتیبان را در پوشه موقت می‌سازد و برمی‌گرداند.
  Future<File> createBackup() => SyncApply.exclusive(() async {
        final db = await openDb();
        await _checkpoint(db);

        final tmp = await getTemporaryDirectory();
        await for (final e in tmp.list()) {
          if (e is! File) continue;
          final n = e.uri.pathSegments.last;
          if (n.startsWith('mahdi-backup-') || n == 'backup-db.tmp') {
            try {
              await e.delete();
            } catch (_) {}
          }
        }

        // فهرست عکس‌ها
        final images = <File>[];
        final imgDir = Directory(await imagesDir());
        if (await imgDir.exists()) {
          await for (final e in imgDir.list(followLinks: false)) {
            if (e is File && _nameRe.hasMatch(e.uri.pathSegments.last)) {
              images.add(e);
            }
          }
        }

        final now = DateTime.now();
        final meta = <String, Object?>{
          'format': 1,
          'dbVersion': await _userVersion(db),
          'createdAt': now.millisecondsSinceEpoch,
          'shopName': await _setting(db, 'main', 'shop_name'),
          'products':
              await _count(db, 'SELECT COUNT(*) FROM products WHERE is_deleted = 0'),
          'customers':
              await _count(db, 'SELECT COUNT(*) FROM customers WHERE is_deleted = 0'),
          'invoices': await _count(db, 'SELECT COUNT(*) FROM invoices'),
          'images': images.length,
        };

        final dbCopy = File('${tmp.path}/backup-db.tmp');
        final target = File('${tmp.path}/mahdi-backup-${_stamp(now)}.mbak');
        await File(db.path).copy(dbCopy.path);

        var ok = false;
        final out = await target.open(mode: FileMode.write);
        try {
          await out.writeFrom(_magic);
          await _writeBytes(out, 'meta.json', utf8.encode(jsonEncode(meta)));
          await _writeFile(out, 'db', dbCopy);
          for (final img in images) {
            await _writeFile(out, 'img/${img.uri.pathSegments.last}', img);
          }
          await out.writeFrom(const [0, 0]);
          await out.flush();
          ok = true;
        } finally {
          await out.close();
          try {
            await dbCopy.delete();
          } catch (_) {}
          if (!ok) {
            try {
              await target.delete();
            } catch (_) {}
          }
        }
        return target;
      });

  // ----------------------------- بررسی فایل -----------------------------

  /// فقط سرایند فایل را می‌خواند (سریع) تا قبل از بازیابی به کاربر نشان داده شود.
  Future<BackupInfo> inspect(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      throw const BackupException('فایل پیدا نشد.');
    }
    final size = await file.length();
    final raf = await file.open();
    try {
      await _checkMagic(raf);
      while (true) {
        final name = await _readName(raf);
        if (name == null) break;
        final len = await _readLen(raf);
        if (name == 'meta.json') {
          if (len > _maxMeta) throw const BackupException('فایل پشتیبان خراب است.');
          return _infoFrom(_parseMeta(await _readExact(raf, len)), size);
        }
        await _skip(raf, len);
      }
    } finally {
      await raf.close();
    }
    throw const BackupException('فایل پشتیبان خراب است.');
  }

  // ----------------------------- بازیابی -----------------------------

  /// داده‌های این گوشی را با محتوای فایل پشتیبان جایگزین می‌کند.
  Future<RestoreResult> restore(String path) async {
    final result = await SyncApply.exclusive(() => _restore(path));
    // تغییر محلی: همگام‌سازی بعدی داده‌های جدیدتر گوشی‌های دیگر را می‌آورد
    LocalChanges.mark();
    return result;
  }

  Future<RestoreResult> _restore(String path) async {
    final src = File(path);
    if (!await src.exists()) throw const BackupException('فایل پیدا نشد.');

    final tmp = await getTemporaryDirectory();
    final stage = Directory('${tmp.path}/mbak_restore');
    if (await stage.exists()) await stage.delete(recursive: true);
    await Directory('${stage.path}/img').create(recursive: true);

    try {
      final meta = await _extract(src, stage);
      final dbFile = File('${stage.path}/restore.db');
      if (meta == null || !await dbFile.exists()) {
        throw const BackupException('فایل پشتیبان کامل نیست.');
      }

      final db = await openDb();
      final local = await _userVersion(db);
      final theirs = _i(meta['dbVersion']);
      if (theirs != local) {
        throw BackupException(
          'نسخه دیتابیس این پشتیبان ($theirs) با نسخه برنامه ($local) فرق دارد. '
          'برنامه را به همان نسخه‌ای ببر که پشتیبان را ساخته.',
        );
      }

      // نسخه امن از وضعیت فعلی، پیش از هر تغییر
      await _checkpoint(db);
      await File(db.path).copy('${db.path}.pre-restore.bak');

      await _importDb(db, dbFile.path);
      final added = await _restoreImages(stage);
      return RestoreResult(imagesAdded: added);
    } finally {
      try {
        await stage.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// بخش‌های فایل را در پوشه موقت باز می‌کند و meta را برمی‌گرداند
  Future<Map<String, dynamic>?> _extract(File file, Directory stage) async {
    Map<String, dynamic>? meta;
    final raf = await file.open();
    try {
      await _checkMagic(raf);
      while (true) {
        final name = await _readName(raf);
        if (name == null) return meta; // نشانه پایان؛ فایل کامل است
        final len = await _readLen(raf);

        if (name == 'meta.json') {
          if (len > _maxMeta) throw const BackupException('فایل پشتیبان خراب است.');
          meta = _parseMeta(await _readExact(raf, len));
        } else if (name == 'db') {
          await _copyTo(raf, len, File('${stage.path}/restore.db'));
        } else if (name.startsWith('img/')) {
          final imgName = name.substring(4);
          if (_nameRe.hasMatch(imgName)) {
            await _copyTo(raf, len, File('${stage.path}/img/$imgName'));
          } else {
            await _skip(raf, len);
          }
        } else {
          await _skip(raf, len);
        }
      }
    } finally {
      await raf.close();
    }
  }

  /// محتوای جدول‌ها را داخل یک تراکنش با فایل پشتیبان جایگزین می‌کند
  Future<void> _importDb(Database db, String backupPath) async {
    await db.execute('ATTACH DATABASE ? AS bk', [backupPath]);
    try {
      final check = await db.rawQuery('PRAGMA bk.quick_check');
      if (check.isEmpty || '${check.first.values.first}' != 'ok') {
        throw const BackupException('دیتابیس داخل فایل پشتیبان خراب است.');
      }

      final bkVersion =
          Sqflite.firstIntValue(await db.rawQuery('PRAGMA bk.user_version')) ?? 0;
      if (bkVersion != await _userVersion(db)) {
        throw const BackupException('نسخه دیتابیس داخل فایل با برنامه فرق دارد.');
      }

      final mineCode = await _setting(db, 'main', 'shop_code');
      final theirCode = await _setting(db, 'bk', 'shop_code');
      if (mineCode.isNotEmpty && theirCode.isNotEmpty && mineCode != theirCode) {
        throw const BackupException(
          'کد مغازه این فایل با کد مغازه این گوشی فرق دارد؛ '
          'این پشتیبان مال مغازه دیگری است.',
        );
      }

      // برنامه جدول‌ها: فقط ستون‌های مشترک کپی می‌شوند
      final tables = await db.rawQuery(
        "SELECT name FROM main.sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%' AND name != 'android_metadata'",
      );
      final plans = <String, List<String>>{};
      for (final t in tables) {
        final name = t['name'] as String;
        final mine = [
          for (final c in await db.rawQuery('PRAGMA main.table_info("$name")'))
            c['name'] as String,
        ];
        final theirs = {
          for (final c in await db.rawQuery('PRAGMA bk.table_info("$name")'))
            c['name'] as String,
        };
        if (theirs.isEmpty) {
          throw BackupException('جدول «$name» در فایل پشتیبان نیست.');
        }
        final common = mine.where(theirs.contains).toList();
        if (common.isEmpty) {
          throw BackupException('ساختار جدول «$name» در فایل پشتیبان فرق دارد.');
        }
        plans[name] = common;
      }

      await db.transaction((txn) async {
        await txn.execute('PRAGMA defer_foreign_keys = ON');

        // هویت و شمارنده‌های فعلی این گوشی را نگه می‌داریم
        final localSettings = <String, String>{};
        for (final r in await txn.query('app_settings')) {
          localSettings['${r['key']}'] = '${r['value'] ?? ''}';
        }

        for (final e in plans.entries) {
          final cols = e.value.map((c) => '"$c"').join(', ');
          await txn.execute('DELETE FROM main."${e.key}"');
          await txn.execute(
            'INSERT INTO main."${e.key}" ($cols) SELECT $cols FROM bk."${e.key}"',
          );
        }

        Future<void> put(String key, String value) => txn.insert(
              'app_settings',
              {'key': key, 'value': value},
              conflictAlgorithm: ConflictAlgorithm.replace,
            );

        for (final key in _identityKeys) {
          final v = localSettings[key];
          if (v != null) await put(key, v);
        }

        for (final key in _seqKeys) {
          final mine = int.tryParse(localSettings[key] ?? '');
          if (mine == null) continue;
          final rows = await txn.query('app_settings',
              columns: ['value'], where: 'key = ?', whereArgs: [key], limit: 1);
          final restored =
              rows.isEmpty ? null : int.tryParse('${rows.first['value'] ?? ''}');
          if (restored == null || mine > restored) await put(key, '$mine');
        }
      });
    } finally {
      try {
        await db.execute('DETACH DATABASE bk');
      } catch (_) {}
    }
  }

  /// عکس‌هایی که روی این گوشی نیستند اضافه می‌شوند (عکس موجود دست‌نخورده می‌ماند)
  Future<int> _restoreImages(Directory stage) async {
    final src = Directory('${stage.path}/img');
    if (!await src.exists()) return 0;

    final dest = Directory(await imagesDir());
    if (!await dest.exists()) await dest.create(recursive: true);

    var added = 0;
    await for (final e in src.list()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      if (!_nameRe.hasMatch(name)) continue;
      final target = File('${dest.path}${Platform.pathSeparator}$name');
      if (await target.exists()) continue;
      await e.copy(target.path);
      added++;
    }
    return added;
  }
}

final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(
    openDb: () => ref.read(appDatabaseProvider).database,
    imagesDir: () => ref.read(imageServiceProvider).directoryPath(),
  ),
);