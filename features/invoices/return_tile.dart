import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/format_utils.dart';
import '../../data/models/sale_return.dart';
import '../../data/providers.dart';

/// نمایش یک فاکتور برگشتی. اقلام فقط وقتی کارت باز شود بارگذاری می‌شوند.
class ReturnTile extends ConsumerWidget {
  const ReturnTile({super.key, required this.ret, this.invoiceNo});

  final SaleReturn ret;

  /// اگر داده شود، شماره فاکتور اصلی هم نمایش داده می‌شود
  final String? invoiceNo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final note = ret.note;
    final sub = [
      if (invoiceNo != null) 'فاکتور $invoiceNo',
      if (note != null && note.isNotEmpty) 'علت: $note',
    ].join(' • ');

    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.assignment_return_outlined),
        title: Text('${ret.returnNo} • ${formatJalali(ret.createdAt)}'),
        subtitle: sub.isEmpty ? null : Text(sub),
        trailing: Text('${formatMoney(ret.total)} تومان'),
        children: [
          Consumer(
            builder: (context, ref, _) {
              final items = ref.watch(returnItemsProvider(ret.id));
              return items.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Text('خطا: $e'),
                data: (rows) => Column(
                  children: [
                    for (final it in rows)
                      ListTile(
                        dense: true,
                        title: Text(it.productName),
                        subtitle:
                            Text('${it.qty} × ${formatMoney(it.unitPrice)} تومان'),
                        trailing: Text(formatMoney(it.total)),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}