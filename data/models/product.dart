import '../../core/utils/units.dart';

class Product {
  final String id;
  final String name;
  final String partNumber;
  final String carModel;
  final String? barcode;
  final String? imageName;

  /// piece (عدد) یا meter (متر)
  final String unit;

  /// شناسه دسته‌بندی (null = بدون دسته)
  final String? categoryId;

  /// قیمت فروش (برای کالای متری: قیمت هر متر)
  final int sellPrice;
  final int updatedAt;
  final String updatedBy;
  final bool isDeleted;

  const Product({
    required this.id,
    required this.name,
    this.partNumber = '',
    this.carModel = '',
    this.barcode,
    this.imageName,
    this.unit = kUnitPiece,
    this.categoryId,
    this.sellPrice = 0,
    required this.updatedAt,
    required this.updatedBy,
    this.isDeleted = false,
  });

  bool get isMeter => unit == kUnitMeter;

  factory Product.fromMap(Map<String, Object?> m) => Product(
        id: m['id'] as String,
        name: m['name'] as String,
        partNumber: m['part_number'] as String,
        carModel: m['car_model'] as String,
        barcode: m['barcode'] as String?,
        imageName: m['image_name'] as String?,
        unit: (m['unit'] as String?) ?? kUnitPiece,
        categoryId: m['category_id'] as String?,
        sellPrice: m['sell_price'] as int,
        updatedAt: m['updated_at'] as int,
        updatedBy: m['updated_by'] as String,
        isDeleted: (m['is_deleted'] as int) == 1,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'part_number': partNumber,
        'car_model': carModel,
        'barcode': barcode,
        'image_name': imageName,
        'unit': unit,
        'category_id': categoryId,
        'sell_price': sellPrice,
        'updated_at': updatedAt,
        'updated_by': updatedBy,
        'is_deleted': isDeleted ? 1 : 0,
      };
}