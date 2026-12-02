import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/text_utils.dart';
import '../../core/utils/units.dart';
import '../db/app_database.dart';
import '../models/product.dart';
import '../models/product_filter.dart';
import '../sync/local_changes.dart';

/// کالا + موجودی محاسبه‌شده
class ProductWithStock {
  final Product product;
  final double stock;
  const ProductWithStock(this.product, this.stock);

  /// موجودی با واحد برای نمایش: «12» یا «2.5 متر»
  String get stockText => qtyText(stock, product.unit);
}

class ProductRepository {
  ProductRepository(this._appDb);
  final AppDatabase _appDb;

  /// حداکثر تعداد نتیجه در یک لیست
  static const int listLimit = 300;

  /// جمع تاریخچه موجودی هر کالا
  static const _stockJoin = '''
    LEFT JOIN (
      SELECT product_id, SUM(qty) AS stock
      FROM stock_movements
      GROUP BY product_id
    ) s ON s.product_id = p.id
  ''';

  ProductWithStock _fromRow(Map<String, Object?> m) => ProductWithStock(
        Product.fromMap(m),
        roundQty((m['stock'] as num).toDouble()),
      );

  String _orderBy(ProductSort sort) => switch (sort) {
        ProductSort.name => 'p.name COLLATE NOCASE',
        ProductSort.newest => 'p.updated_at DESC, p.name COLLATE NOCASE',
        ProductSort.priceLow =>
          'p.sell_price ASC, p.name COLLATE NOCASE',
        ProductSort.priceHigh =>
          'p.sell_price DESC, p.name COLLATE NOCASE',
        ProductSort.stockLow =>
          'COALESCE(s.stock, 0) ASC, p.name COLLATE NOCASE',
        ProductSort.stockHigh =>
          'COALESCE(s.stock, 0) DESC, p.name COLLATE NOCASE',
      };

  /// لیست کالاها با جستجو، فیلتر و مرتب‌سازی. حداکثر [listLimit] نتیجه.
  Future<List<ProductWithStock>> list(ProductFilter f) async {
    final db = await _appDb.database;

    final where = <String>['p.is_deleted = 0'];
    final args = <Object?>[];

    final q = normalizeText(f.query);
    if (q.isNotEmpty) {
      final like = '%$q%';
      where.add('(p.name LIKE ? OR p.part_number LIKE ? '
          'OR p.barcode LIKE ? OR p.car_model LIKE ?)');
      args.addAll([like, like, like, like]);
    }

    final cat = f.categoryId;
    if (cat == ProductFilter.noCategory) {
      where.add('p.category_id IS NULL');
    } else if (cat != null) {
      where.add('p.category_id = ?');
      args.add(cat);
    }

    if (f.unit != null) {
      where.add('p.unit = ?');
      args.add(f.unit);
    }

    if (f.carModel != null) {
      where.add('p.car_model LIKE ?');
      args.add('%${f.carModel}%');
    }

    // از آستانه ۰٫۰۰۰۵ استفاده می‌کنیم تا خطای ممیز شناور در موجودی
    // اعشاری، کالا را اشتباهاً «موجود» نشان ندهد
    switch (f.stock) {
      case StockFilter.all:
        break;
      case StockFilter.inStock:
        where.add('COALESCE(s.stock, 0) > 0.0005');
      case StockFilter.outOfStock:
        where.add('COALESCE(s.stock, 0) <= 0.0005');
    }

    final rows = await db.rawQuery('''
      SELECT p.*, COALESCE(s.stock, 0) AS stock
      FROM products p
      $_stockJoin
      WHERE ${where.join(' AND ')}
      ORDER BY ${_orderBy(f.sort)}
      LIMIT $listLimit
    ''', args);

    return rows.map(_fromRow).toList();
  }

  /// جستجوی ساده فقط با متن
  Future<List<ProductWithStock>> search(String query) =>
      list(ProductFilter(query: query));

  /// پیدا کردن کالا با بارکد دقیق (برای اسکن)
  Future<ProductWithStock?> findByBarcode(String barcode) async {
    final db = await _appDb.database;
    final rows = await db.rawQuery('''
      SELECT p.*, COALESCE(s.stock, 0) AS stock
      FROM products p
      $_stockJoin
      WHERE p.is_deleted = 0 AND p.barcode = ?
      LIMIT 1
    ''', [barcode]);
    if (rows.isEmpty) return null;
    return _fromRow(rows.first);
  }

  /// مدل‌های خودرویی که روی کالاها ثبت شده (پرتکرارها اول)
  Future<List<String>> carModels() async {
    final db = await _appDb.database;
    final rows = await db.rawQuery('''
      SELECT car_model, COUNT(*) AS c
      FROM products
      WHERE is_deleted = 0 AND car_model != ''
      GROUP BY car_model
      ORDER BY c DESC, car_model COLLATE NOCASE
      LIMIT 300
    ''');
    return rows.map((r) => r['car_model'] as String).toList();
  }

  Future<int?> getBuyPrice(String productId) async {
    final db = await _appDb.database;
    final rows = await db.query('product_costs',
        columns: ['buy_price'],
        where: 'product_id = ?',
        whereArgs: [productId],
        limit: 1);
    return rows.isEmpty ? null : rows.first['buy_price'] as int;
  }

  Future<bool> barcodeExists(String barcode, {String? excludeId}) async {
    final db = await _appDb.database;
    final rows = await db.query(
      'products',
      columns: ['id'],
      where: 'barcode = ? AND is_deleted = 0 AND id != ?',
      whereArgs: [barcode, excludeId ?? ''],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// ذخیره کالا، قیمت خرید و تغییر موجودی در یک تراکنش.
  /// stockChange مثبت = ورود کالا، منفی = کاهش (می‌تواند اعشاری باشد)
  Future<void> save({
    required Product product,
    int? buyPrice,
    double stockChange = 0,
  }) async {
    final db = await _appDb.database;
    final now = product.updatedAt;
    await db.transaction((txn) async {
      await txn.insert('products', product.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);

      if (buyPrice != null) {
        await txn.insert(
          'product_costs',
          {
            'product_id': product.id,
            'buy_price': buyPrice,
            'updated_at': now,
            'updated_by': product.updatedBy,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      if (stockChange != 0) {
        await txn.insert('stock_movements', {
          'id': const Uuid().v4(),
          'product_id': product.id,
          'qty': roundQty(stockChange),
          'type': stockChange > 0 ? 'purchase' : 'adjust',
          'ref_id': null,
          'created_at': now,
          'device_id': product.updatedBy,
        });
      }
    });
    LocalChanges.mark();
  }

  /// انتقال چند کالا به یک دسته (categoryId خالی = بدون دسته)
  Future<void> setCategory(
    List<String> productIds,
    String? categoryId,
    String deviceId,
  ) async {
    if (productIds.isEmpty) return;
    final db = await _appDb.database;
    final now = DateTime.now().millisecondsSinceEpoch;

    await db.transaction((txn) async {
      for (final id in productIds) {
        await txn.update(
          'products',
          {
            'category_id': categoryId,
            'updated_at': now,
            'updated_by': deviceId,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
    LocalChanges.mark();
  }

  /// حذف نرم: رکورد می‌ماند تا حذف هم همگام شود
  Future<void> softDelete(String id, String deviceId) async {
    final db = await _appDb.database;
    await db.update(
      'products',
      {
        'is_deleted': 1,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'updated_by': deviceId,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    LocalChanges.mark();
  }
}