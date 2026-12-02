import 'dart:convert';

/// نام نوع داده‌هایی که همگام می‌شوند (هم در JSON و هم در رابط کاربری استفاده می‌شود)
class SyncKinds {
  SyncKinds._();

  // جدول‌های قابل ویرایش (LWW)
  static const String products = 'products';
  static const String categories = 'categories';
  static const String customers = 'customers';
  static const String productCosts = 'product_costs';

  // رویدادهای فقط‌افزودنی (Append-only)
  static const String invoice = 'invoice';
  static const String ret = 'return';
  static const String payment = 'payment';
  static const String stock = 'stock';

  /// ابطال فاکتور (باید بعد از invoice پردازش شود)
  static const String invoiceVoid = 'invoice_void';

  // اطلاعات مغازه
  static const String shop = 'shop';

  // فایل عکس کالاها (فقط برای شمارش و نمایش در خلاصه)
  static const String image = 'image';

  static const List<String> lwwTables = [
    products,
    categories,
    customers,
    productCosts,
  ];

  /// ترتیب مهم است: invoice_void عمداً آخر است تا فاکتورش زودتر برسد
  static const List<String> eventTypes = [
    invoice,
    ret,
    payment,
    stock,
    invoiceVoid,
  ];

  static const Map<String, String> _labels = {
    products: 'کالا',
    categories: 'دسته‌بندی',
    customers: 'مشتری',
    productCosts: 'قیمت خرید',
    invoice: 'فاکتور',
    ret: 'برگشتی',
    payment: 'پرداخت',
    stock: 'رویداد موجودی',
    invoiceVoid: 'ابطال فاکتور',
    shop: 'اطلاعات مغازه',
    image: 'عکس',
  };

  static String label(String kind) => _labels[kind] ?? kind;
}

/// کدهای خطای همگام‌سازی
class SyncErrorCode {
  SyncErrorCode._();

  static const String clock = 'clock';
  static const String auth = 'auth';
  static const String noCode = 'no_code';
  static const String busy = 'busy';
  static const String version = 'version';
  static const String network = 'network';
  static const String badData = 'bad_data';
  static const String tooBig = 'too_big';
}

/// خطای همگام‌سازی با پیام فارسی قابل نمایش به کاربر
class SyncException implements Exception {
  const SyncException(this.code, this.message);

  final String code;
  final String message;

  factory SyncException.clock() => const SyncException(
        SyncErrorCode.clock,
        'تاریخ و ساعت دو گوشی بیش از ۱۵ دقیقه اختلاف دارد. '
        'در تنظیمات هر دو گوشی «تاریخ و ساعت خودکار» را روشن کن.',
      );

  factory SyncException.auth() => const SyncException(
        SyncErrorCode.auth,
        'احراز هویت نشد. کد مغازه این دو گوشی یکسان نیست '
        'یا برنامه آن گوشی نسخه دیگری است.',
      );

  factory SyncException.noCode() => const SyncException(
        SyncErrorCode.noCode,
        'کد مغازه روی این گوشی ثبت نشده است. '
        'از صفحه ثبت‌نام، حساب را با کد مغازه بساز.',
      );

  factory SyncException.busy() => const SyncException(
        SyncErrorCode.busy,
        'گوشی مقابل مشغول همگام‌سازی دیگری است. چند ثانیه بعد دوباره امتحان کن.',
      );

  factory SyncException.version(String detail) => SyncException(
        SyncErrorCode.version,
        'نسخه برنامه یا دیتابیس دو گوشی یکسان نیست ($detail). '
        'هر دو گوشی را به یک نسخه برنامه ببر.',
      );

  factory SyncException.network(String detail) => SyncException(
        SyncErrorCode.network,
        'ارتباط با گوشی مقابل برقرار نشد: $detail',
      );

  factory SyncException.badData([String detail = '']) => SyncException(
        SyncErrorCode.badData,
        detail.isEmpty
            ? 'داده دریافتی معتبر نیست.'
            : 'داده دریافتی معتبر نیست: $detail',
      );

  factory SyncException.tooBig() => const SyncException(
        SyncErrorCode.tooBig,
        'حجم داده دریافتی بیش از حد مجاز است.',
      );

  @override
  String toString() => message;
}

/// نتیجه احراز هویت یک درخواست روی سرور
class PeerAuth {
  const PeerAuth({required this.deviceId, required this.adminVerified});

  /// شناسه دستگاه درخواست‌دهنده (از سربرگ)
  final String deviceId;

  /// آیا طرف مقابل با کد ادمین ثابت کرده که ادمین است؟
  /// فقط وقتی true است که این گوشی هم ادمین باشد و بتواند اثبات را بررسی کند.
  final bool adminVerified;
}

// ---------------------------------------------------------------------------
// کمک‌کننده‌های تبدیل JSON
// ---------------------------------------------------------------------------

List<int> _pair(dynamic v) {
  if (v is List && v.length >= 2) {
    return [(v[0] as num).toInt(), (v[1] as num).toInt()];
  }
  return const [0, 0];
}

bool _samePair(List<int>? a, List<int>? b) {
  final x = a ?? const [0, 0];
  final y = b ?? const [0, 0];
  return x[0] == y[0] && x[1] == y[1];
}

/// خلاصه داده‌های یک گوشی. برای فهمیدن اینکه چه چیزی باید رد و بدل شود.
///
/// - [tables]: برای هر جدول LWW مقدار [تعداد، هش XOR از id و updated_at]
/// - [events]: برای هر نوع رویداد و هر ماه (UTC، مثل 2025-03) مقدار [تعداد، هش XOR شناسه‌ها]
class SyncManifest {
  const SyncManifest({
    required this.protocol,
    required this.dbVersion,
    required this.deviceId,
    required this.deviceName,
    required this.time,
    required this.shopUpdatedAt,
    required this.tables,
    required this.events,
  });

  final int protocol;
  final int dbVersion;
  final String deviceId;
  final String deviceName;

  /// زمان ساخت Manifest (میلی‌ثانیه)
  final int time;

  /// زمان آخرین ویرایش اطلاعات مغازه؛ ۰ یعنی هرگز ویرایش نشده
  final int shopUpdatedAt;

  final Map<String, List<int>> tables;
  final Map<String, Map<String, List<int>>> events;

  /// اگر نسخه پروتکل یا دیتابیس فرق کند، همگام‌سازی متوقف می‌شود
  void ensureCompatible(SyncManifest other) {
    if (protocol != other.protocol) {
      throw SyncException.version('پروتکل ${other.protocol} با $protocol');
    }
    if (dbVersion != other.dbVersion) {
      throw SyncException.version(
          'دیتابیس نسخه ${other.dbVersion} با $dbVersion');
    }
  }

  /// آیا خلاصه یک جدول LWW بین دو گوشی فرق دارد؟
  bool tableDiffers(SyncManifest other, String table) =>
      !_samePair(tables[table], other.tables[table]);

  /// ماه‌هایی که رویدادهای [type] در آن‌ها بین دو گوشی فرق دارد (مرتب‌شده)
  List<String> differingMonths(SyncManifest other, String type) {
    final mine = events[type] ?? const <String, List<int>>{};
    final theirs = other.events[type] ?? const <String, List<int>>{};
    final months = <String>{...mine.keys, ...theirs.keys};
    final result = months
        .where((m) => !_samePair(mine[m], theirs[m]))
        .toList()
      ..sort();
    return result;
  }

  Map<String, dynamic> toJson() => {
        'protocol': protocol,
        'dbVersion': dbVersion,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'time': time,
        'shopUpdatedAt': shopUpdatedAt,
        'tables': tables,
        'events': events,
      };

  factory SyncManifest.fromJson(Map<String, dynamic> j) {
    try {
      final tables = <String, List<int>>{};
      (j['tables'] as Map? ?? const {}).forEach((k, v) {
        tables['$k'] = _pair(v);
      });

      final events = <String, Map<String, List<int>>>{};
      (j['events'] as Map? ?? const {}).forEach((type, months) {
        final m = <String, List<int>>{};
        (months as Map? ?? const {}).forEach((month, v) {
          m['$month'] = _pair(v);
        });
        events['$type'] = m;
      });

      return SyncManifest(
        protocol: (j['protocol'] as num).toInt(),
        dbVersion: (j['dbVersion'] as num).toInt(),
        deviceId: j['deviceId'] as String,
        deviceName: (j['deviceName'] as String?) ?? '',
        time: (j['time'] as num).toInt(),
        shopUpdatedAt: ((j['shopUpdatedAt'] as num?) ?? 0).toInt(),
        tables: tables,
        events: events,
      );
    } on TypeError {
      throw SyncException.badData('Manifest');
    } on NoSuchMethodError {
      throw SyncException.badData('Manifest');
    }
  }
}

/// اطلاعات مغازه به‌همراه زمان آخرین ویرایش (برای LWW بین ادمین و فروشنده)
class ShopSnapshot {
  const ShopSnapshot({
    required this.name,
    required this.phone,
    required this.address,
    required this.updatedAt,
  });

  final String name;
  final String phone;
  final String address;
  final int updatedAt;

  Map<String, dynamic> toJson() => {
        'name': name,
        'phone': phone,
        'address': address,
        'updatedAt': updatedAt,
      };

  factory ShopSnapshot.fromJson(Map<String, dynamic> j) {
    try {
      return ShopSnapshot(
        name: (j['name'] as String?) ?? '',
        phone: (j['phone'] as String?) ?? '',
        address: (j['address'] as String?) ?? '',
        updatedAt: ((j['updatedAt'] as num?) ?? 0).toInt(),
      );
    } on TypeError {
      throw SyncException.badData('اطلاعات مغازه');
    }
  }
}

/// نتیجه یک بار همگام‌سازی با یک گوشی
class SyncResult {
  SyncResult({
    required this.peerDeviceId,
    required this.peerName,
    required this.startedAt,
  });

  final String peerDeviceId;
  final String peerName;
  final int startedAt;
  int finishedAt = 0;

  /// تعداد مواردی که از طرف مقابل گرفتیم و روی این گوشی اعمال شد
  final Map<String, int> pulled = {};

  /// تعداد مواردی که به طرف مقابل فرستادیم
  final Map<String, int> pushed = {};

  /// هشدارهای غیرمسدودکننده (مثلاً شماره فاکتور تکراری)
  final List<String> warnings = [];

  void countPulled(String kind, [int n = 1]) {
    if (n <= 0) return;
    pulled[kind] = (pulled[kind] ?? 0) + n;
  }

  void countPushed(String kind, [int n = 1]) {
    if (n <= 0) return;
    pushed[kind] = (pushed[kind] ?? 0) + n;
  }

  int get totalPulled => pulled.values.fold(0, (a, b) => a + b);
  int get totalPushed => pushed.values.fold(0, (a, b) => a + b);
  bool get nothingChanged => totalPulled == 0 && totalPushed == 0;

  int get durationMs => finishedAt == 0 ? 0 : finishedAt - startedAt;

  static String _line(String title, Map<String, int> m) {
    final parts = m.entries
        .map((e) => '${e.value} ${SyncKinds.label(e.key)}')
        .join('، ');
    return '$title: $parts';
  }

  /// خلاصه چندخطی فارسی برای نمایش در صفحه
  List<String> summaryLines() {
    if (nothingChanged) return const ['همه‌چیز از قبل یکسان بود.'];
    return [
      if (pulled.isNotEmpty) _line('دریافت شد', pulled),
      if (pushed.isNotEmpty) _line('ارسال شد', pushed),
    ];
  }

  /// خلاصه تک‌خطی برای ذخیره در LastSync
  String summaryText() => summaryLines().join(' | ');
}

/// آخرین همگام‌سازی موفق با یک گوشی (در app_settings با کلید sync_at_<deviceId>)
class LastSync {
  const LastSync({
    required this.peerDeviceId,
    required this.peerName,
    required this.at,
    required this.summary,
  });

  final String peerDeviceId;
  final String peerName;
  final int at;
  final String summary;

  String encode() => jsonEncode({
        'peerDeviceId': peerDeviceId,
        'peerName': peerName,
        'at': at,
        'summary': summary,
      });

  /// اگر متن خالی یا خراب باشد null برمی‌گرداند
  static LastSync? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return LastSync(
        peerDeviceId: j['peerDeviceId'] as String,
        peerName: (j['peerName'] as String?) ?? '',
        at: (j['at'] as num).toInt(),
        summary: (j['summary'] as String?) ?? '',
      );
    } catch (_) {
      return null;
    }
  }
}

/// آمار داده‌های روی همین گوشی (برای کارت «آمار داده‌های این گوشی»)
class ShopSnapshotStats {
  const ShopSnapshotStats({
    required this.products,
    required this.customers,
    required this.invoices,
    required this.buyPrices,
  });

  final int products;
  final int customers;
  final int invoices;

  /// تعداد قیمت‌های خرید روی این گوشی (روی گوشی فروشنده باید صفر باشد)
  final int buyPrices;
}