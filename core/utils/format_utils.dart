import 'package:intl/intl.dart';
import 'package:shamsi_date/shamsi_date.dart';

final NumberFormat _moneyFormat = NumberFormat.decimalPattern('en');

/// قالب‌بندی پول با جداکننده هزارگان: 1250000 → 1,250,000
String formatMoney(int value) => _moneyFormat.format(value);

/// تاریخ شمسی از میلی‌ثانیه: 1405/07/29  14:35
String formatJalali(int millis, {bool withTime = true}) {
  final dt = DateTime.fromMillisecondsSinceEpoch(millis);
  final j = Jalali.fromDateTime(dt);
  final date =
      '${j.year}/${j.month.toString().padLeft(2, '0')}/${j.day.toString().padLeft(2, '0')}';
  if (!withTime) return date;
  final time =
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  return '$date  $time';
}

/// آیا این زمان مربوط به امروز است؟
bool isToday(int millis) {
  final d = DateTime.fromMillisecondsSinceEpoch(millis);
  final now = DateTime.now();
  return d.year == now.year && d.month == now.month && d.day == now.day;
}