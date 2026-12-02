/// نقطه مرکزی «اشاره به تغییر محلی».
/// repositoryها بعد از هر نوشتن در دیتابیس [mark] را صدا می‌زنند و
/// همگام‌سازی خودکار به آن گوش می‌دهد. اعمال داده‌های دریافتی از
/// همگام‌سازی عمداً [mark] نمی‌زند تا حلقه ایجاد نشود.
class LocalChanges {
  LocalChanges._();

  static void Function()? onChange;

  static void mark() {
    try {
      onChange?.call();
    } catch (_) {}
  }
}