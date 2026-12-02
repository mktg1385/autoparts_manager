/// یک دسته‌بندی کالا (مثل «باتری»)
class Category {
  final String id;
  final String name;
  final int sortOrder;
  final int updatedAt;
  final String updatedBy;
  final bool isDeleted;

  const Category({
    required this.id,
    required this.name,
    this.sortOrder = 0,
    required this.updatedAt,
    required this.updatedBy,
    this.isDeleted = false,
  });

  factory Category.fromMap(Map<String, Object?> m) => Category(
        id: m['id'] as String,
        name: m['name'] as String,
        sortOrder: m['sort_order'] as int,
        updatedAt: m['updated_at'] as int,
        updatedBy: m['updated_by'] as String,
        isDeleted: (m['is_deleted'] as int) == 1,
      );
}

/// دسته همراه با تعداد کالاهای آن
class CategoryWithCount {
  final Category category;
  final int count;

  const CategoryWithCount({required this.category, required this.count});
}

/// خلاصه همه دسته‌ها برای نوار دسته‌بندی و صفحه مدیریت
class CategorySummary {
  final List<CategoryWithCount> items;

  /// تعداد کالاهای بدون دسته
  final int uncategorized;

  /// تعداد همه کالاها
  final int total;

  const CategorySummary({
    required this.items,
    required this.uncategorized,
    required this.total,
  });

  /// نام یک دسته از روی شناسه (اگر پیدا نشد null)
  String? nameOf(String? id) {
    if (id == null) return null;
    for (final c in items) {
      if (c.category.id == id) return c.category.name;
    }
    return null;
  }
}