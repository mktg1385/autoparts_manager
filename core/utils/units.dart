/// واحدهای کالا. فعلاً فقط «عدد» و «متر».
const String kUnitPiece = 'piece';
const String kUnitMeter = 'meter';

String unitLabel(String unit) => unit == kUnitMeter ? 'متر' : 'عدد';

bool unitAllowsFraction(String unit) => unit == kUnitMeter;

/// گام دکمه‌های + و - در فاکتور
double unitStep(String unit) => unit == kUnitMeter ? 0.5 : 1;

/// کمترین مقدار مجاز
double unitMin(String unit) => unit == kUnitMeter ? 0.1 : 1;

/// گرد کردن به ۳ رقم اعشار (حذف خطای ممیز شناور)
double roundQty(double v) => (v * 1000).round() / 1000;

/// نمایش بدون صفر اضافه: 3.0 ← 3 ، 2.50 ← 2.5
String formatNumber(double v) {
  final r = roundQty(v);
  if (r == r.truncateToDouble()) return r.toStringAsFixed(0);
  return r.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');
}

/// مقدار همراه با واحد. در نمایش، کالای عددی فقط عدد دارد
/// (مثل «3») و کالای متری واحد هم دارد (مثل «2.5 متر»).
/// به همین دلیل می‌شود آن را مستقیم داخل متن گذاشت: '${item.qty}'
class Quantity {
  const Quantity(this.value, this.unit);

  final double value;
  final String unit;

  /// از مقدار خام دیتابیس (ممکن است int یا double باشد)
  factory Quantity.fromDb(Object? raw, Object? unit) => Quantity(
        roundQty(((raw ?? 0) as num).toDouble()),
        (unit as String?) ?? kUnitPiece,
      );

  @override
  String toString() => unit == kUnitMeter
      ? '${formatNumber(value)} ${unitLabel(unit)}'
      : formatNumber(value);
}

/// مقدار با واحد برای نمایش (همان قالب Quantity)
String qtyText(double value, String unit) => Quantity(value, unit).toString();