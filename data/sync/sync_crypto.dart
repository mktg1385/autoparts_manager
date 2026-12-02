import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'sync_models.dart';

/// نسخه پروتکل همگام‌سازی. با هر تغییر ناسازگار یکی زیاد شود.
const int kSyncProtocol = 1;

/// بیشترین اختلاف مجاز ساعت دو گوشی (۱۵ دقیقه)
const int kMaxClockSkewMs = 15 * 60 * 1000;

/// بیشترین حجم بدنه فشرده‌شده (۱۶ مگابایت)
const int kMaxBodyBytes = 16 * 1024 * 1024;

/// بیشترین حجم JSON بعد از باز کردن فشرده‌سازی (۶۴ مگابایت)
const int kMaxJsonBytes = 64 * 1024 * 1024;

/// تعداد دورهای کند کردن کلید (برای سخت‌تر شدن حدس کد مغازه)
const int kKeyRounds = 20000;

/// نام سربرگ‌های HTTP همگام‌سازی
class SyncHeaders {
  SyncHeaders._();

  static const String device = 'x-device';
  static const String time = 'x-time';
  static const String sig = 'x-sig';
  static const String admin = 'x-admin';
}

/// کلیدهای مشتق‌شده از کد مغازه و کد ادمین.
/// هر بار از کدهای فعلی ساخته می‌شود (کد مغازه ممکن است عوض شود).
class SyncKeys {
  SyncKeys._(this.shopKey, this.adminKey);

  final Uint8List shopKey;

  /// فقط روی گوشی ادمین (وقتی کد ادمین ثبت شده) مقدار دارد
  final Uint8List? adminKey;

  bool get isAdmin => adminKey != null;

  /// اگر کد مغازه خالی باشد SyncException(no_code) می‌دهد
  factory SyncKeys.fromCodes({
    required String shopCode,
    required String adminCode,
    required bool isAdminRole,
  }) {
    final shop = shopCode.trim();
    if (shop.isEmpty) throw SyncException.noCode();

    final admin = adminCode.trim();
    final shopKey = SyncCrypto._stretch('shop', shop);
    final adminKey = (isAdminRole && admin.isNotEmpty)
        ? SyncCrypto._stretch('admin', '$shop:$admin')
        : null;
    return SyncKeys._(shopKey, adminKey);
  }
}

/// توابع امضا، فشرده‌سازی و هش پروتکل همگام‌سازی
class SyncCrypto {
  SyncCrypto._();

  // کش کلید مشتق‌شده؛ کلیدش خود ورودی است، پس تغییر کد اشتباهی نمی‌دهد.
  static final Map<String, Uint8List> _keyCache = {};

  static Uint8List _stretch(String label, String secret) {
    final cacheKey = '$label|$secret';
    final cached = _keyCache[cacheKey];
    if (cached != null) return cached;

    final salt = utf8.encode('autoparts-sync-v1|$label');
    var h = Uint8List.fromList(
        sha256.convert([...salt, ...utf8.encode(secret)]).bytes);
    for (var i = 0; i < kKeyRounds; i++) {
      h = Uint8List.fromList(sha256.convert([...h, ...salt]).bytes);
    }

    if (_keyCache.length > 8) _keyCache.clear();
    _keyCache[cacheKey] = h;
    return h;
  }

  // ----------------------------- هش و HMAC -----------------------------

  static String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  static String hmacHex(Uint8List key, String message) =>
      Hmac(sha256, key).convert(utf8.encode(message)).toString();

  /// مقایسه رشته‌ها در زمان ثابت
  static bool safeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  // ----------------------------- امضای درخواست -----------------------------

  /// امضای درخواست روی بایت‌های فشرده‌شده بدنه
  static String signRequest(
    SyncKeys keys, {
    required String method,
    required String path,
    required int time,
    required List<int> body,
  }) {
    final msg = 'req\n${method.toUpperCase()}\n$path\n$time\n${sha256Hex(body)}';
    return hmacHex(keys.shopKey, msg);
  }

  static bool verifyRequest(
    SyncKeys keys, {
    required String method,
    required String path,
    required int time,
    required List<int> body,
    required String signature,
  }) {
    final expected = signRequest(keys,
        method: method, path: path, time: time, body: body);
    return safeEquals(expected, signature);
  }

  // ----------------------------- امضای پاسخ -----------------------------

  /// امضای پاسخ؛ به امضای درخواست گره می‌خورد تا پاسخ قدیمی یا جابه‌جاشده پذیرفته نشود
  static String signResponse(
    SyncKeys keys, {
    required int status,
    required String path,
    required int time,
    required String requestSig,
    required List<int> body,
  }) {
    final msg = 'res\n$status\n$path\n$time\n$requestSig\n${sha256Hex(body)}';
    return hmacHex(keys.shopKey, msg);
  }

  static bool verifyResponse(
    SyncKeys keys, {
    required int status,
    required String path,
    required int time,
    required String requestSig,
    required List<int> body,
    required String signature,
  }) {
    final expected = signResponse(keys,
        status: status,
        path: path,
        time: time,
        requestSig: requestSig,
        body: body);
    return safeEquals(expected, signature);
  }

  // ----------------------------- اثبات ادمین -----------------------------

  /// اثبات ادمین بودن روی یک امضا. روی گوشی فروشنده null برمی‌گرداند.
  static String? adminProof(SyncKeys keys, String signature) {
    final key = keys.adminKey;
    if (key == null) return null;
    return hmacHex(key, 'adm\n$signature');
  }

  /// بررسی اثبات ادمین طرف مقابل. اگر این گوشی ادمین نباشد false می‌دهد.
  static bool verifyAdminProof(
    SyncKeys keys,
    String signature,
    String? proof,
  ) {
    final key = keys.adminKey;
    if (key == null || proof == null || proof.isEmpty) return false;
    return safeEquals(hmacHex(key, 'adm\n$signature'), proof);
  }

  // ----------------------------- ساعت -----------------------------

  /// اگر اختلاف ساعت بیش از حد مجاز باشد SyncException(clock) می‌دهد
  static void checkClock(int peerTimeMs, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if ((now - peerTimeMs).abs() > kMaxClockSkewMs) {
      throw SyncException.clock();
    }
  }

  // ----------------------------- فشرده‌سازی JSON -----------------------------

  /// JSON را به بایت‌های gzip تبدیل می‌کند
  static Uint8List packJson(Object? data) {
    final raw = utf8.encode(jsonEncode(data));
    return Uint8List.fromList(gzip.encode(raw));
  }

  /// بایت‌های gzip را به JSON برمی‌گرداند. بدنه خالی = null.
  static dynamic unpackJson(List<int> bytes) {
    if (bytes.isEmpty) return null;
    if (bytes.length > kMaxBodyBytes) throw SyncException.tooBig();
    try {
      final raw = gzip.decode(bytes);
      if (raw.length > kMaxJsonBytes) throw SyncException.tooBig();
      return jsonDecode(utf8.decode(raw));
    } on SyncException {
      rethrow;
    } on FormatException {
      throw SyncException.badData();
    } on IOException {
      throw SyncException.badData();
    }
  }

  // ----------------------------- هش FNV-1a -----------------------------

  static int _fnv32(List<int> bytes, int seed) {
    var h = seed;
    for (final b in bytes) {
      h ^= b;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h;
  }

  /// هش ۵۲ بیتی (دو FNV-1a با seed متفاوت)؛ داخل بازه امن عدد صحیح JSON
  static int fnvHash52(String s) {
    final bytes = utf8.encode(s);
    final a = _fnv32(bytes, 0x811c9dc5);
    final b = _fnv32(bytes, 0x9747b28c);
    return (a << 20) | (b & 0xFFFFF);
  }

  /// هش یک ردیف LWW: ترکیب شناسه و زمان ویرایش
  static int rowHash(String id, int updatedAt) => fnvHash52('$id|$updatedAt');

  /// هش یک رویداد: فقط شناسه (رویداد تغییر نمی‌کند)
  static int eventHash(String id) => fnvHash52(id);

  /// کلید ماه (UTC) مثل 2025-03 از زمان میلی‌ثانیه
  static String monthKey(int createdAtMs) {
    final d = DateTime.fromMillisecondsSinceEpoch(createdAtMs, isUtc: true);
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}';
  }
}