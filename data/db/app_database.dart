import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// مدیریت اتصال و ساخت جدول‌های دیتابیس محلی.
/// قیمت‌ها عدد صحیح (تومان) هستند. زمان‌ها میلی‌ثانیه از 1970.
///
/// نسخه ۲: مشتریان، پرداخت‌ها و ستون‌های جدید فاکتور.
/// نسخه ۳: فاکتور برگشتی.
/// نسخه ۴: واحد کالا (عدد یا متر) و قیمت خرید لحظه فروش.
/// نسخه ۵: دسته‌بندی کالاها.
/// نسخه ۶: ابطال فاکتور (جدول invoice_voids).
///
/// ستون‌های qty (موجودی، فاکتور، برگشتی) نوع INTEGER دارند ولی SQLite
/// مقدار اعشاری (2.5) را هم نگه می‌دارد.
///
/// همه دستورهای ساخت IF NOT EXISTS دارند و افزودن ستون فقط وقتی انجام
/// می‌شود که ستون وجود نداشته باشد، تا ارتقای تکراری برنامه را خراب نکند.
class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  static const _dbName = 'autoparts.db';
  static const _dbVersion = 6;

  /// در ایزوله‌ی سرویس پس‌زمینه true می‌شود تا اتصال مستقل از UI داشته
  /// باشد. (هر ایزوله مقدار خودش را دارد؛ در UI همیشه false است.)
  /// اتصال مشترک باعث می‌شد دستورهای دو ایزوله وسط تراکنش هم اجرا شوند.
  static bool separateConnection = false;

  Future<Database>? _opening;

  /// با کش کردن Future، حتی اگر چند بار همزمان صدا زده شود فقط یک بار باز می‌شود.
  /// اگر باز کردن خطا بدهد، کش پاک می‌شود تا دفعه بعد دوباره تلاش شود.
  Future<Database> get database => _opening ??= _open().catchError(
        (Object error) {
          _opening = null;
          throw error;
        },
      );

  Future<Database> _open() async {
    final dir = await getDatabasesPath();
    final path = p.join(dir, _dbName);
    await _backupBeforeUpgrade(path);
    return openDatabase(
      path,
      version: _dbVersion,
      singleInstance: !separateConnection,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  /// قبل از مهاجرت به نسخه جدید، یک کپی از فایل دیتابیس می‌گیرد
  /// (autoparts.db.pre-v6.bak). اگر دیتابیس هنوز نساخته شده یا نسخه‌اش
  /// قبلاً به‌روز شده باشد کاری نمی‌کند. خطای بک‌آپ جلوی باز شدن برنامه
  /// را نمی‌گیرد.
  Future<void> _backupBeforeUpgrade(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;

      var old = 0;
      final probe = await openDatabase(path, singleInstance: false);
      try {
        old = await probe.getVersion();
        if (old > 0 && old < _dbVersion) {
          try {
            await probe.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
          } catch (_) {
            // اگر WAL فعال نباشد مهم نیست
          }
        }
      } finally {
        await probe.close();
      }

      if (old > 0 && old < _dbVersion) {
        await file.copy('$path.pre-v$_dbVersion.bak');
      }
    } catch (_) {
      // بک‌آپ شکست خورد؛ مهاجرت بدون آن ادامه پیدا می‌کند
    }
  }

  /// وقتی سرویس پس‌زمینه و صفحه‌ی برنامه هم‌زمان به دیتابیس دسترسی دارند،
  /// به‌جای خطای «database is locked» تا ۸ ثانیه صبر می‌کنیم.
  /// rawQuery استفاده شده چون این PRAGMA یک ردیف برمی‌گرداند.
  Future<void> _onConfigure(Database db) async {
    try {
      await db.rawQuery('PRAGMA busy_timeout = 8000');
    } catch (_) {
      // اگر پشتیبانی نشد، برنامه بدون آن هم کار می‌کند
    }
  }

  /// نصب تازه: همه جدول‌ها در آخرین نسخه ساخته می‌شوند
  Future<void> _onCreate(Database db, int version) async {
    for (final sql in [
      ..._schema,
      ..._customersSchema,
      ..._returnsSchema,
      ..._categoriesSchema,
      ..._voidsSchema,
    ]) {
      await db.execute(sql);
    }
    await _seedCategories(db);
  }

  /// ارتقا از نسخه‌های قبلی بدون پاک شدن اطلاعات
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _addColumnIfMissing(db, 'invoices', 'customer_id', 'TEXT');
      await _addColumnIfMissing(
          db, 'invoices', 'payment_type', "TEXT NOT NULL DEFAULT 'cash'");
      await _addColumnIfMissing(db, 'invoices', 'note', 'TEXT');
      for (final sql in _customersSchema) {
        await db.execute(sql);
      }
    }
    if (oldVersion < 3) {
      for (final sql in _returnsSchema) {
        await db.execute(sql);
      }
    }
    if (oldVersion < 4) {
      await _addColumnIfMissing(
          db, 'products', 'unit', "TEXT NOT NULL DEFAULT 'piece'");
      await _addColumnIfMissing(
          db, 'invoice_items', 'unit', "TEXT NOT NULL DEFAULT 'piece'");
      await _addColumnIfMissing(db, 'invoice_items', 'cost_price', 'INTEGER');
      await _addColumnIfMissing(
          db, 'return_items', 'unit', "TEXT NOT NULL DEFAULT 'piece'");
    }
    if (oldVersion < 5) {
      await _addColumnIfMissing(db, 'products', 'category_id', 'TEXT');
      for (final sql in _categoriesSchema) {
        await db.execute(sql);
      }
      await _seedCategories(db);
    }
    if (oldVersion < 6) {
      for (final sql in _voidsSchema) {
        await db.execute(sql);
      }
    }
  }

  /// آیا جدول این ستون را دارد؟
  Future<bool> _hasColumn(Database db, String table, String column) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    return rows.any((r) => r['name'] == column);
  }

  /// SQLite برای ADD COLUMN دستور IF NOT EXISTS ندارد، پس خودمان چک می‌کنیم
  Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    if (!await _hasColumn(db, table, column)) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  /// دسته‌بندی‌های آماده. شناسه‌ها ثابت هستند تا همگام‌سازی بین گوشی‌ها
  /// دسته تکراری نسازد. updated_at صفر است تا هر تغییر ادمین جایگزین آن شود.
  static const List<(String, String)> _defaultCategories = [
    ('cat-battery', 'باتری'),
    ('cat-lights', 'چراغ و لامپ'),
    ('cat-filters', 'فیلتر'),
    ('cat-brakes', 'لنت و دیسک'),
    ('cat-ignition', 'شمع و وایر'),
    ('cat-cables', 'سیم و کابل'),
    ('cat-fuses', 'فیوز و رله'),
    ('cat-starter', 'استارت و دینام'),
    ('cat-sensors', 'سنسور'),
    ('cat-belts', 'تسمه و بلبرینگ'),
    ('cat-fluids', 'روغن و مایعات'),
    ('cat-body', 'لوازم بدنه'),
    ('cat-misc', 'متفرقه'),
  ];

  Future<void> _seedCategories(Database db) async {
    for (var i = 0; i < _defaultCategories.length; i++) {
      final c = _defaultCategories[i];
      await db.insert(
        'categories',
        {
          'id': c.$1,
          'name': c.$2,
          'sort_order': i,
          'updated_at': 0,
          'updated_by': 'system',
          'is_deleted': 0,
        },
        // اگر از قبل بود (یا ادمین تغییرش داده) دست نمی‌زنیم
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  static const List<String> _schema = [
    // کالاها. unit: piece | meter. category_id: دسته (می‌تواند خالی باشد).
    // is_deleted = حذف نرم، تا حذف هم همگام شود
    '''
    CREATE TABLE IF NOT EXISTS products(
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      part_number TEXT NOT NULL DEFAULT '',
      car_model TEXT NOT NULL DEFAULT '',
      barcode TEXT,
      image_name TEXT,
      unit TEXT NOT NULL DEFAULT 'piece',
      category_id TEXT,
      sell_price INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL,
      updated_by TEXT NOT NULL,
      is_deleted INTEGER NOT NULL DEFAULT 0
    )''',
    'CREATE INDEX IF NOT EXISTS idx_products_barcode ON products(barcode)',
    'CREATE INDEX IF NOT EXISTS idx_products_part ON products(part_number)',
    'CREATE INDEX IF NOT EXISTS idx_products_name ON products(name)',
    'CREATE INDEX IF NOT EXISTS idx_products_updated ON products(updated_at)',

    // قیمت خرید جدا است و هرگز به گوشی پدر ارسال نمی‌شود
    '''
    CREATE TABLE IF NOT EXISTS product_costs(
      product_id TEXT PRIMARY KEY,
      buy_price INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL,
      updated_by TEXT NOT NULL
    )''',

    // تاریخچه موجودی، فقط اضافه می‌شود. موجودی = جمع qty (می‌تواند اعشاری باشد)
    // qty مثبت = ورود کالا، منفی = فروش یا خروج.
    // type: purchase | sale | adjust | return | void
    '''
    CREATE TABLE IF NOT EXISTS stock_movements(
      id TEXT PRIMARY KEY,
      product_id TEXT NOT NULL,
      qty INTEGER NOT NULL,
      type TEXT NOT NULL,
      ref_id TEXT,
      created_at INTEGER NOT NULL,
      device_id TEXT NOT NULL
    )''',
    'CREATE INDEX IF NOT EXISTS idx_stock_product ON stock_movements(product_id)',

    // payment_type: cash | credit (نسیه). note: برای کدام مشتری یا خودرو (اختیاری)
    '''
    CREATE TABLE IF NOT EXISTS invoices(
      id TEXT PRIMARY KEY,
      invoice_no TEXT NOT NULL,
      customer_name TEXT,
      total INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      device_id TEXT NOT NULL,
      customer_id TEXT,
      payment_type TEXT NOT NULL DEFAULT 'cash',
      note TEXT
    )''',

    // product_name و unit کپی نام و واحد کالا هستند، برای فاکتورهای قدیمی.
    // cost_price قیمت خرید همان لحظه (فقط روی گوشی ادمین پر می‌شود)
    '''
    CREATE TABLE IF NOT EXISTS invoice_items(
      id TEXT PRIMARY KEY,
      invoice_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      product_name TEXT NOT NULL,
      unit TEXT NOT NULL DEFAULT 'piece',
      qty INTEGER NOT NULL,
      unit_price INTEGER NOT NULL,
      cost_price INTEGER
    )''',
    'CREATE INDEX IF NOT EXISTS idx_items_invoice ON invoice_items(invoice_id)',

    // تنظیمات این گوشی (حساب، نقش، شناسه گوشی، شمارنده فاکتور و برگشتی و...)
    '''
    CREATE TABLE IF NOT EXISTS app_settings(
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    )''',
  ];

  /// جدول‌های نسخه ۲ (هم در نصب تازه و هم در ارتقا اجرا می‌شود)
  static const List<String> _customersSchema = [
    // مشتریان (باطری‌سازی‌ها)
    '''
    CREATE TABLE IF NOT EXISTS customers(
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      phone TEXT NOT NULL DEFAULT '',
      note TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL,
      updated_by TEXT NOT NULL,
      is_deleted INTEGER NOT NULL DEFAULT 0
    )''',
    'CREATE INDEX IF NOT EXISTS idx_customers_name ON customers(name)',

    // پرداخت‌های مشتریان، فقط اضافه می‌شود
    '''
    CREATE TABLE IF NOT EXISTS payments(
      id TEXT PRIMARY KEY,
      customer_id TEXT NOT NULL,
      amount INTEGER NOT NULL,
      note TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL,
      device_id TEXT NOT NULL
    )''',
    'CREATE INDEX IF NOT EXISTS idx_payments_customer ON payments(customer_id)',
    'CREATE INDEX IF NOT EXISTS idx_invoices_customer ON invoices(customer_id)',
  ];

  /// جدول‌های نسخه ۳: فاکتور برگشتی (هم در نصب تازه و هم در ارتقا اجرا می‌شود)
  static const List<String> _returnsSchema = [
    // customer_id فقط برای برگشتیِ فاکتور نسیه پر است
    '''
    CREATE TABLE IF NOT EXISTS returns(
      id TEXT PRIMARY KEY,
      return_no TEXT NOT NULL,
      invoice_id TEXT NOT NULL,
      customer_id TEXT,
      total INTEGER NOT NULL,
      note TEXT,
      created_at INTEGER NOT NULL,
      device_id TEXT NOT NULL
    )''',
    'CREATE INDEX IF NOT EXISTS idx_returns_invoice ON returns(invoice_id)',
    'CREATE INDEX IF NOT EXISTS idx_returns_customer ON returns(customer_id)',

    // invoice_item_id: ردیفی از فاکتور که برگشت خورده
    '''
    CREATE TABLE IF NOT EXISTS return_items(
      id TEXT PRIMARY KEY,
      return_id TEXT NOT NULL,
      invoice_item_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      product_name TEXT NOT NULL,
      unit TEXT NOT NULL DEFAULT 'piece',
      qty INTEGER NOT NULL,
      unit_price INTEGER NOT NULL
    )''',
    'CREATE INDEX IF NOT EXISTS idx_return_items_return ON return_items(return_id)',
    'CREATE INDEX IF NOT EXISTS idx_return_items_invoice_item ON return_items(invoice_item_id)',
  ];

  /// جدول‌های نسخه ۵: دسته‌بندی کالاها (باید بعد از وجود ستون category_id اجرا شود)
  static const List<String> _categoriesSchema = [
    '''
    CREATE TABLE IF NOT EXISTS categories(
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL,
      updated_by TEXT NOT NULL,
      is_deleted INTEGER NOT NULL DEFAULT 0
    )''',
    'CREATE INDEX IF NOT EXISTS idx_products_category ON products(category_id)',
  ];

  /// جدول‌های نسخه ۶: ابطال فاکتور. فقط اضافه می‌شود (Append-only).
  /// شناسه‌ی هر ابطال از روی فاکتور ساخته می‌شود (void-<invoiceId>) تا اگر
  /// دو گوشی هم‌زمان یک فاکتور را باطل کردند، فقط یک ابطال حساب شود.
  /// replaced_by: اگر ابطال بخشی از «ویرایش» بوده، شناسه فاکتور جدید.
  static const List<String> _voidsSchema = [
    '''
    CREATE TABLE IF NOT EXISTS invoice_voids(
      id TEXT PRIMARY KEY,
      invoice_id TEXT NOT NULL,
      reason TEXT,
      replaced_by TEXT,
      created_at INTEGER NOT NULL,
      device_id TEXT NOT NULL
    )''',
    'CREATE UNIQUE INDEX IF NOT EXISTS idx_voids_invoice ON invoice_voids(invoice_id)',
  ];
}