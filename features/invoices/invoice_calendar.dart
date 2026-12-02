import 'package:flutter/material.dart';
import 'package:shamsi_date/shamsi_date.dart';

import '../../data/models/invoice.dart';

const List<String> kCalMonthNames = [
  'فروردین',
  'اردیبهشت',
  'خرداد',
  'تیر',
  'مرداد',
  'شهریور',
  'مهر',
  'آبان',
  'آذر',
  'دی',
  'بهمن',
  'اسفند',
];

/// ارقام فارسی
String calFa(int n) => n.toString().replaceAllMapped(
      RegExp(r'\d'),
      (m) => '۰۱۲۳۴۵۶۷۸۹'[int.parse(m[0]!)],
    );

bool calSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// تبدیل زمان ذخیره‌شده (میلی‌ثانیه، ثانیه یا DateTime) به زمان محلی
DateTime dateFromStamp(Object v) {
  if (v is DateTime) return v.toLocal();
  if (v is String) return DateTime.parse(v).toLocal();
  final n = v as int;
  final ms = n < 100000000000 ? n * 1000 : n;
  return DateTime.fromMillisecondsSinceEpoch(ms);
}

/// مثلاً «۱۲ مهر ۱۴۰۴»
String calDayLabel(DateTime d) {
  final j = Jalali.fromDateTime(d);
  return '${calFa(j.day)} ${kCalMonthNames[j.month - 1]} ${calFa(j.year)}';
}

/// تقویم ماهانه‌ی شمسی با تعداد فاکتور هر روز (فاکتورهای باطل شمرده نمی‌شوند)
class InvoiceCalendar extends StatefulWidget {
  const InvoiceCalendar({
    super.key,
    required this.invoices,
    required this.selected,
    required this.onSelect,
  });

  final List<Invoice> invoices;
  final DateTime? selected;

  /// null یعنی انتخاب برداشته شد
  final ValueChanged<DateTime?> onSelect;

  @override
  State<InvoiceCalendar> createState() => _InvoiceCalendarState();
}

class _InvoiceCalendarState extends State<InvoiceCalendar> {
  late int _y;
  late int _m;

  static const _weekDays = ['ش', 'ی', 'د', 'س', 'چ', 'پ', 'ج'];

  @override
  void initState() {
    super.initState();
    final j = Jalali.fromDateTime(widget.selected ?? DateTime.now());
    _y = j.year;
    _m = j.month;
  }

  void _shift(int delta) {
    var m = _m + delta;
    var y = _y;
    if (m > 12) {
      m = 1;
      y++;
    } else if (m < 1) {
      m = 12;
      y--;
    }
    setState(() {
      _y = y;
      _m = m;
    });
  }

  void _goToday() {
    final j = Jalali.fromDateTime(DateTime.now());
    setState(() {
      _y = j.year;
      _m = j.month;
    });
  }

  DateTime _midnight(Jalali j) {
    final d = j.toDateTime();
    return DateTime(d.year, d.month, d.day);
  }

  /// تعداد فاکتور هر روز ماه (کلید = شماره‌ی روز شمسی)؛ فاکتور باطل شمرده نمی‌شود
  Map<int, int> _counts(DateTime start, DateTime end) {
    final map = <int, int>{};
    for (final inv in widget.invoices) {
      if (inv.isVoided) continue;
      final dt = dateFromStamp(inv.createdAt);
      if (dt.isBefore(start) || !dt.isBefore(end)) continue;
      final day = Jalali.fromDateTime(dt).day;
      map[day] = (map[day] ?? 0) + 1;
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final first = Jalali(_y, _m, 1);
    final next = _m == 12 ? Jalali(_y + 1, 1, 1) : Jalali(_y, _m + 1, 1);
    final start = _midnight(first);
    final end = _midnight(next);
    final len = first.monthLength;
    // ستون صفر = شنبه
    final offset = (start.weekday + 1) % 7;
    final rows = ((offset + len) / 7).ceil();
    final counts = _counts(start, end);
    final now = DateTime.now();

    Widget cell(int dayNum) {
      final date = DateTime(start.year, start.month, start.day + dayNum - 1);
      final isSel =
          widget.selected != null && calSameDay(widget.selected!, date);
      final isToday = calSameDay(now, date);
      final count = counts[dayNum] ?? 0;

      return Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: isSel ? scheme.primary : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: isToday && !isSel
                ? BorderSide(color: scheme.primary)
                : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => widget.onSelect(isSel ? null : date),
            child: SizedBox(
              height: 44,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    calFa(dayNum),
                    style: TextStyle(
                      color: isSel ? scheme.onPrimary : null,
                      fontWeight: isToday ? FontWeight.bold : null,
                    ),
                  ),
                  if (count > 0)
                    Text(
                      calFa(count),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: isSel ? scheme.onPrimary : scheme.tertiary,
                      ),
                    )
                  else
                    const SizedBox(height: 14),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => _shift(-1),
                icon: const Icon(Icons.chevron_right),
                tooltip: 'ماه قبل',
              ),
              Expanded(
                child: Text(
                  '${kCalMonthNames[_m - 1]} ${calFa(_y)}',
                  textAlign: TextAlign.center,
                  style: textTheme.titleMedium,
                ),
              ),
              TextButton(onPressed: _goToday, child: const Text('امروز')),
              IconButton(
                onPressed: () => _shift(1),
                icon: const Icon(Icons.chevron_left),
                tooltip: 'ماه بعد',
              ),
            ],
          ),
          Row(
            children: [
              for (final w in _weekDays)
                Expanded(
                  child: Center(
                    child: Text(
                      w,
                      style: textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (var r = 0; r < rows; r++)
            Row(
              children: [
                for (var c = 0; c < 7; c++)
                  Expanded(
                    child: () {
                      final dayNum = r * 7 + c - offset + 1;
                      if (dayNum < 1 || dayNum > len) {
                        return const SizedBox(height: 48);
                      }
                      return cell(dayNum);
                    }(),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}