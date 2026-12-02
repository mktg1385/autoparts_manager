import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/password_utils.dart';
import '../db/app_database.dart';
import '../sync/local_changes.dart';

enum DeviceRole { admin, seller }

/// مشخصات این گوشی و حساب کاربری که روی آن وارد شده
class DeviceSettings {
  final String deviceId;

  /// نام نمایشی کاربر (در همگام‌سازی هم به‌عنوان نام گوشی نشان داده می‌شود)
  final String deviceName;

  /// null یعنی هنوز ثبت‌نام نشده
  final DeviceRole? role;

  final String? username;
  final String phone;

  /// آیا کاربر وارد شده است (بعد از ورود ذخیره می‌ماند)
  final bool loggedIn;

  /// کد مغازه: روی هر سه گوشی یکسان است و در همگام‌سازی استفاده می‌شود
  final String shopCode;

  /// کد ادمین: فقط روی گوشی‌های ادمین و یکسان است
  final String adminCode;

  /// همگام‌سازی در پس‌زمینه (سرویس همیشه‌روشن) روشن است؟
  /// پیش‌فرض: فروشنده روشن، ادمین خاموش.
  final bool backgroundSync;

  /// ساعت شروع و پایان کار سرویس پس‌زمینه (۰ تا ۲۳).
  /// بیرون از این بازه سرویس خاموش می‌ماند.
  final int workFrom;
  final int workTo;

  const DeviceSettings({
    required this.deviceId,
    required this.deviceName,
    required this.role,
    this.username,
    this.phone = '',
    this.loggedIn = false,
    this.shopCode = '',
    this.adminCode = '',
    this.backgroundSync = false,
    this.workFrom = 7,
    this.workTo = 23,
  });

  bool get isAdmin => role == DeviceRole.admin;

  /// آیا ثبت‌نام (ساخت حساب) انجام شده است
  bool get hasAccount => username != null && role != null;

  /// آیا ساعت داده‌شده داخل ساعت کاری است؟
  /// اگر شروع و پایان برابر باشند یعنی ۲۴ ساعته.
  /// اگر شروع بزرگ‌تر از پایان باشد بازه از نیمه‌شب عبور می‌کند (مثلاً ۲۰ تا ۴).
  bool inWorkHours(DateTime now) {
    final h = now.hour;
    if (workFrom == workTo) return true;
    if (workFrom < workTo) return h >= workFrom && h < workTo;
    return h >= workFrom || h < workTo;
  }
}

/// اطلاعات مغازه که روی سربرگ فاکتورها چاپ می‌شود
class ShopInfo {
  final String name;
  final String phone;
  final String address;

  const ShopInfo({
    required this.name,
    required this.phone,
    required this.address,
  });

  /// مقدار پیش‌فرض تا وقتی ادمین چیزی ذخیره نکرده
  static const ShopInfo defaults = ShopInfo(
    name: 'لوازم برقی و یدکی مهدی',
    phone: '09384986918',
    address:
        'بهشهر، بلوار شهید هاشمی‌نژاد، گرائیل محله، بعد از پل هوایی و قبل از مسجد امام حسن عسکری',
  );
}

class SettingsRepository {
  SettingsRepository(this._appDb);
  final AppDatabase _appDb;

  // ---------------------------------------------------------------
  // خواندن و نوشتن تنظیمات
  // ---------------------------------------------------------------

  Future<Map<String, String>> _all() async {
    final db = await _appDb.database;
    final rows = await db.query('app_settings');
    return {for (final r in rows) r['key'] as String: r['value'] as String};
  }

  Future<void> _set(String key, String value) async {
    final db = await _appDb.database;
    await db.insert('app_settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _setAll(Map<String, String> entries) async {
    final db = await _appDb.database;
    final batch = db.batch();
    entries.forEach((key, value) {
      batch.insert(
        'app_settings',
        {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    await batch.commit(noResult: true);
  }

  Future<DeviceSettings> load() async {
    final m = await _all();

    var deviceId = m['device_id'];
    if (deviceId == null) {
      deviceId = const Uuid().v4();
      await _set('device_id', deviceId);
    }

    final roleStr = m['role'];
    final role = roleStr == null ? null : DeviceRole.values.byName(roleStr);

    // اگر کاربر هنوز انتخابی نکرده: فروشنده روشن، ادمین خاموش
    final bgRaw = m['bg_sync'];
    final backgroundSync =
        bgRaw == null ? role == DeviceRole.seller : bgRaw == '1';

    final from = (int.tryParse(m['bg_from'] ?? '') ?? 7).clamp(0, 23);
    final to = (int.tryParse(m['bg_to'] ?? '') ?? 23).clamp(0, 23);

    return DeviceSettings(
      deviceId: deviceId,
      deviceName: m['device_name'] ?? '',
      role: role,
      username: m['user_username'],
      phone: m['user_phone'] ?? '',
      loggedIn: m['logged_in'] == '1',
      shopCode: m['shop_code'] ?? '',
      adminCode: m['admin_code'] ?? '',
      backgroundSync: backgroundSync,
      workFrom: from,
      workTo: to,
    );
  }

  // ---------------------------------------------------------------
  // همگام‌سازی در پس‌زمینه
  // ---------------------------------------------------------------

  /// روشن یا خاموش کردن سرویس پس‌زمینه
  Future<void> setBackgroundSync(bool enabled) =>
      _set('bg_sync', enabled ? '1' : '0');

  /// ساعت کاری سرویس پس‌زمینه (هر کدام ۰ تا ۲۳)
  Future<void> setWorkHours(int from, int to) {
    return _setAll({
      'bg_from': from.clamp(0, 23).toString(),
      'bg_to': to.clamp(0, 23).toString(),
    });
  }

  // ---------------------------------------------------------------
  // حساب کاربری
  // ---------------------------------------------------------------

  /// ساخت حساب و ورود. رمز به‌صورت هش‌شده با نمک ذخیره می‌شود.
  Future<void> registerAccount({
    required String displayName,
    required String username,
    required String password,
    required String phone,
    required DeviceRole role,
    required String shopCode,
    String adminCode = '',
  }) async {
    final salt = newSalt();
    await _setAll({
      'device_name': displayName,
      'user_username': username,
      'user_phone': phone,
      'user_pass_salt': salt,
      'user_pass_hash': hashPassword(password, salt),
      'role': role.name,
      'shop_code': shopCode,
      'admin_code': role == DeviceRole.admin ? adminCode : '',
      'logged_in': '1',
    });
  }

  /// آیا رمز درست است؟
  Future<bool> verifyPassword(String password) async {
    final m = await _all();
    final salt = m['user_pass_salt'];
    final hash = m['user_pass_hash'];
    if (salt == null || hash == null) return false;
    return hashPassword(password, salt) == hash;
  }

  /// ورود با نام کاربری و رمز. در صورت موفقیت ورود ذخیره می‌شود.
  Future<bool> login({
    required String username,
    required String password,
  }) async {
    final m = await _all();
    final stored = m['user_username'];
    if (stored == null ||
        stored.toLowerCase() != username.trim().toLowerCase()) {
      return false;
    }
    if (!await verifyPassword(password)) return false;
    await _set('logged_in', '1');
    return true;
  }

  /// خروج از حساب. اطلاعات برنامه (کالاها، فاکتورها و...) می‌ماند.
  Future<void> logout() => _set('logged_in', '0');

  /// تغییر نام نمایشی و شماره تماس
  Future<void> updateProfile({
    required String displayName,
    required String phone,
  }) {
    return _setAll({'device_name': displayName, 'user_phone': phone});
  }

  /// تغییر رمز. اگر رمز فعلی اشتباه باشد false برمی‌گرداند.
  Future<bool> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    if (!await verifyPassword(oldPassword)) return false;
    final salt = newSalt();
    await _setAll({
      'user_pass_salt': salt,
      'user_pass_hash': hashPassword(newPassword, salt),
    });
    return true;
  }

  /// بازنشانی رمز فراموش‌شده با کد مغازه. اگر کد اشتباه باشد false برمی‌گرداند.
  Future<bool> resetPassword({
    required String shopCode,
    required String newPassword,
  }) async {
    final m = await _all();
    final stored = m['shop_code'] ?? '';
    if (stored.isEmpty || stored != shopCode.trim()) return false;
    final salt = newSalt();
    await _setAll({
      'user_pass_salt': salt,
      'user_pass_hash': hashPassword(newPassword, salt),
      'logged_in': '1',
    });
    return true;
  }

  // ---------------------------------------------------------------
  // اطلاعات مغازه
  // ---------------------------------------------------------------

  /// اطلاعات مغازه؛ اگر چیزی ذخیره نشده باشد مقدار پیش‌فرض برمی‌گردد
  Future<ShopInfo> loadShopInfo() async {
    final m = await _all();
    return ShopInfo(
      name: m['shop_name'] ?? ShopInfo.defaults.name,
      phone: m['shop_phone'] ?? ShopInfo.defaults.phone,
      address: m['shop_address'] ?? ShopInfo.defaults.address,
    );
  }

  /// ذخیره اطلاعات مغازه. زمان ویرایش (میلی‌ثانیه) هم ثبت می‌شود تا در
  /// همگام‌سازی «جدیدترین ویرایش» برنده شود. تا وقتی ادمین یک‌بار ذخیره
  /// نکرده باشد، اطلاعات پیش‌فرض بین گوشی‌ها منتقل نمی‌شود.
  /// بعد از ذخیره، همگام‌سازی خودکار خبردار می‌شود.
  Future<void> saveShopInfo(ShopInfo info) async {
    await _setAll({
      'shop_name': info.name,
      'shop_phone': info.phone,
      'shop_address': info.address,
      'shop_updated_at': DateTime.now().millisecondsSinceEpoch.toString(),
    });
    LocalChanges.mark();
  }
}