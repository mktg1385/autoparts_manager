import 'units.dart';

/// یکسان‌سازی متن: ي←ی، ك←ک، ارقام فارسی و عربی ← انگلیسی
String normalizeText(String input) {
  const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  const persianDigits = '۰۱۲۳۴۵۶۷۸۹';
  final sb = StringBuffer();
  for (final ch in input.runes.map(String.fromCharCode)) {
    final a = arabicDigits.indexOf(ch);
    final p = persianDigits.indexOf(ch);
    if (a >= 0) {
      sb.write(a);
    } else if (p >= 0) {
      sb.write(p);
    } else if (ch == 'ي') {
      sb.write('ی');
    } else if (ch == 'ك') {
      sb.write('ک');
    } else {
      sb.write(ch);
    }
  }
  return sb.toString().trim();
}

/// تبدیل متن به عدد صحیح. جداکننده هزارگان را حذف می‌کند. اگر نامعتبر بود 0.
int parseInt(String s) {
  final clean = normalizeText(s).replaceAll(',', '').replaceAll('٬', '');
  return int.tryParse(clean) ?? 0;
}

/// تبدیل متن به عدد اعشاری (برای مقدار کالا). اعشار می‌تواند
/// «.» یا «/» یا «,» یا «٫» باشد: 2.5 ، 2/5 ، 2,5 ، ۲٫۵
/// اگر نامعتبر بود 0.
double parseQty(String s) {
  var clean = normalizeText(s)
      .replaceAll('٫', '.')
      .replaceAll('/', '.')
      .replaceAll(',', '.')
      .replaceAll(' ', '');

  // اگر چند نقطه بود فقط اولی معتبر است
  final dot = clean.indexOf('.');
  if (dot >= 0) {
    clean = clean.substring(0, dot + 1) +
        clean.substring(dot + 1).replaceAll('.', '');
  }
  return roundQty(double.tryParse(clean) ?? 0);
}