/// فیلتر موجودی
enum StockFilter { all, inStock, outOfStock }

/// مرتب‌سازی لیست کالاها
enum ProductSort { name, newest, priceLow, priceHigh, stockLow, stockHigh }

extension StockFilterLabel on StockFilter {
  String get label => switch (this) {
        StockFilter.all => 'همه',
        StockFilter.inStock => 'موجود',
        StockFilter.outOfStock => 'ناموجود',
      };
}

extension ProductSortLabel on ProductSort {
  String get label => switch (this) {
        ProductSort.name => 'نام (الفبا)',
        ProductSort.newest => 'جدیدترین',
        ProductSort.priceLow => 'ارزان‌ترین',
        ProductSort.priceHigh => 'گران‌ترین',
        ProductSort.stockLow => 'کم‌موجودی‌ترین',
        ProductSort.stockHigh => 'پرموجودی‌ترین',
      };
}

const Object _keep = Object();

/// همه شرط‌های جستجو و فیلتر لیست کالاها.
/// چون کلید Provider هم هست، == و hashCode دارد.
class ProductFilter {
  const ProductFilter({
    this.query = '',
    this.categoryId,
    this.stock = StockFilter.all,
    this.unit,
    this.carModel,
    this.sort = ProductSort.name,
  });

  /// مقدار ویژه categoryId برای «کالاهای بدون دسته»
  static const String noCategory = '__none__';

  final String query;

  /// null = همه دسته‌ها، noCategory = بدون دسته، وگرنه شناسه دسته
  final String? categoryId;

  final StockFilter stock;

  /// null = همه، یا 'piece' یا 'meter'
  final String? unit;

  /// null = همه مدل‌ها
  final String? carModel;

  final ProductSort sort;

  /// تعداد فیلترهای پیشرفته فعال (برای نشان روی دکمه فیلتر)
  int get advancedCount =>
      (stock != StockFilter.all ? 1 : 0) +
      (unit != null ? 1 : 0) +
      (carModel != null ? 1 : 0) +
      (sort != ProductSort.name ? 1 : 0);

  /// برای فیلدهای nullable (categoryId, unit, carModel) می‌شود null هم داد
  ProductFilter copyWith({
    String? query,
    Object? categoryId = _keep,
    StockFilter? stock,
    Object? unit = _keep,
    Object? carModel = _keep,
    ProductSort? sort,
  }) {
    return ProductFilter(
      query: query ?? this.query,
      categoryId:
          identical(categoryId, _keep) ? this.categoryId : categoryId as String?,
      stock: stock ?? this.stock,
      unit: identical(unit, _keep) ? this.unit : unit as String?,
      carModel:
          identical(carModel, _keep) ? this.carModel : carModel as String?,
      sort: sort ?? this.sort,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ProductFilter &&
      other.query == query &&
      other.categoryId == categoryId &&
      other.stock == stock &&
      other.unit == unit &&
      other.carModel == carModel &&
      other.sort == sort;

  @override
  int get hashCode =>
      Object.hash(query, categoryId, stock, unit, carModel, sort);
}