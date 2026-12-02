import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../services/image_service.dart';

/// انتقال فایل عکس کالاها بین گوشی‌ها.
/// خود SyncService فقط نام عکس را همگام می‌کند؛ این کلاس فایل‌ها را
/// می‌خواند، اعتبارسنجی می‌کند و روی دیسک می‌نویسد.
class SyncImages {
  SyncImages({
    required this.openDb,
    Future<String> Function()? dirPath,
  }) : _dirPath = dirPath ?? (() => ImageService().directoryPath());

  final Future<Database> Function() openDb;
  final Future<String> Function() _dirPath;

  /// سقف حجم هر عکس (بایت)
  static const int maxImageBytes = 1024 * 1024;

  /// سقف حجم مجموع عکس‌های یک پاسخ/درخواست (بایت، قبل از base64)
  static const int maxBatchBytes = 5 * 1024 * 1024;

  /// تعداد عکس در هر دسته
  static const int batchCount = 8;

  static final RegExp _nameRe = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]{0,119}$');
  static const Set<String> _exts = {'.webp', '.jpg', '.jpeg', '.png'};

  String? _cachedDir;

  Future<String> _dir() async => _cachedDir ??= await _dirPath();

  /// نام فایل امن است؟ (بدون مسیر، بدون نقطه اول، پسوند مجاز)
  static bool isValidName(String name) {
    if (!_nameRe.hasMatch(name)) return false;
    return _exts.contains(p.extension(name).toLowerCase());
  }

  /// چند بایت اول فایل شبیه JPEG/PNG/WebP است؟
  static bool looksLikeImage(Uint8List b) {
    if (b.length < 12) return false;
    final jpeg = b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
    final png = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;
    final webp = b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50;
    return jpeg || png || webp;
  }

  /// نام عکس‌های کالاهای حذف‌نشده
  Future<Set<String>> referencedNames() async {
    final db = await openDb();
    final rows = await db.query(
      'products',
      columns: ['image_name'],
      where: "is_deleted = 0 AND image_name IS NOT NULL AND image_name != ''",
    );
    final out = <String>{};
    for (final r in rows) {
      final n = ((r['image_name'] as String?) ?? '').trim();
      if (n.isNotEmpty && isValidName(n)) out.add(n);
    }
    return out;
  }

  /// عکس‌های مورد استفاده کالاها را به دو دسته تقسیم می‌کند:
  /// موجود روی دیسک و ناموجود
  Future<({List<String> present, List<String> missing})> scan() async {
    final dir = await _dir();
    final present = <String>[];
    final missing = <String>[];
    for (final name in await referencedNames()) {
      if (await File(p.join(dir, name)).exists()) {
        present.add(name);
      } else {
        missing.add(name);
      }
    }
    return (present: present, missing: missing);
  }

  /// خواندن فایل‌ها و تبدیل به base64. موارد نامعتبر/بزرگ/ناموجود رد می‌شوند.
  /// اگر مجموع حجم از سقف دسته بگذرد بقیه برگردانده نمی‌شوند (کلاینت دوباره می‌خواهد).
  Future<Map<String, String>> read(List<String> names) async {
    final dir = await _dir();
    final out = <String, String>{};
    var total = 0;
    for (final name in names) {
      if (!isValidName(name)) continue;
      try {
        final f = File(p.join(dir, name));
        if (!await f.exists()) continue;
        final size = await f.length();
        if (size <= 0 || size > maxImageBytes) continue;
        if (out.isNotEmpty && total + size > maxBatchBytes) break;
        final bytes = await f.readAsBytes();
        if (!looksLikeImage(bytes)) continue;
        out[name] = base64Encode(bytes);
        total += size;
      } catch (_) {
        // این عکس خوانده نشد؛ بقیه ادامه پیدا کنند
      }
    }
    return out;
  }

  /// ذخیره فایل‌های دریافتی. فقط نام‌های داخل [allowed] پذیرفته می‌شوند.
  /// نام عکس‌های ذخیره‌شده را برمی‌گرداند.
  Future<List<String>> save(
    Object? files, {
    required Set<String> allowed,
  }) async {
    if (files is! Map) return const [];
    final dir = await _dir();
    final saved = <String>[];
    var total = 0;

    for (final entry in files.entries) {
      final name = '${entry.key}';
      final value = entry.value;
      if (value is! String) continue;
      if (!allowed.contains(name) || !isValidName(name)) continue;
      try {
        final target = File(p.join(dir, name));
        if (await target.exists()) continue;

        final bytes = base64Decode(value);
        if (bytes.isEmpty || bytes.length > maxImageBytes) continue;
        total += bytes.length;
        if (total > maxBatchBytes) break;
        if (!looksLikeImage(bytes)) continue;

        final tmp = File('${target.path}.part');
        await tmp.writeAsBytes(bytes, flush: true);
        await tmp.rename(target.path);
        saved.add(name);
      } on FormatException {
        // base64 خراب
      } catch (_) {
        // خطای دیسک برای این عکس؛ بقیه ادامه پیدا کنند
      }
    }
    return saved;
  }
}