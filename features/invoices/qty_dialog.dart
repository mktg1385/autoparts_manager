import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/utils/text_utils.dart';
import '../../core/utils/units.dart';

/// پنجره گرفتن مقدار. مقدار معتبر (بزرگ‌تر از صفر) را برمی‌گرداند،
/// یا null اگر کاربر انصراف دهد.
/// برای کالای عددی فقط عدد صحیح، برای متری اعشاری هم قبول است.
/// اگر max داده شود، بیشتر از آن قبول نمی‌شود.
Future<double?> showQtyDialog(
  BuildContext context, {
  required String title,
  required double initial,
  required String unit,
  double? max,
}) {
  final allowFraction = unitAllowsFraction(unit);
  final controller = TextEditingController(text: formatNumber(initial));
  String? error;

  return showDialog<double>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        void submit() {
          var v = parseQty(controller.text);
          if (!allowFraction) v = v.roundToDouble();

          if (v <= 0) {
            setLocal(() => error = 'مقدار باید بیشتر از صفر باشد');
            return;
          }
          if (max != null && v > max + 0.0001) {
            setLocal(() => error =
                'حداکثر ${formatNumber(max)} ${unitLabel(unit)} مجاز است');
            return;
          }
          Navigator.pop(ctx, v);
        }

        return AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.numberWithOptions(
                    decimal: allowFraction,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                      RegExp(allowFraction
                          ? r'[0-9۰-۹٠-٩.٫/,]'
                          : r'[0-9۰-۹٠-٩]'),
                    ),
                  ],
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    errorText: error,
                    suffixText: unitLabel(unit),
                  ),
                ),
                if (allowFraction) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final v in const [0.5, 1.0, 2.0, 5.0, 10.0])
                        if (max == null || v <= max + 0.0001)
                          ActionChip(
                            label: Text(formatNumber(v)),
                            onPressed: () => setLocal(() {
                              controller.text = formatNumber(v);
                              error = null;
                            }),
                          ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('انصراف'),
            ),
            FilledButton(onPressed: submit, child: const Text('تأیید')),
          ],
        );
      },
    ),
  );
}