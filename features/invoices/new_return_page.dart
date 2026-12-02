import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/format_utils.dart';
import '../../core/utils/text_utils.dart';
import '../../core/utils/units.dart';
import '../../data/models/invoice.dart';
import '../../data/models/sale_return.dart';
import '../../data/providers.dart';
import 'qty_dialog.dart';

/// صفحه ثبت فاکتور برگشتی برای یک فاکتور.
/// بعد از ثبت موفق، SaleReturn را برمی‌گرداند.
class NewReturnPage extends ConsumerStatefulWidget {
  const NewReturnPage({super.key, required this.invoice});

  final Invoice invoice;

  @override
  ConsumerState<NewReturnPage> createState() => _NewReturnPageState();
}

class _NewReturnPageState extends ConsumerState<NewReturnPage> {
  /// شناسه ردیف فاکتور ← مقدار برگشتی
  final Map<String, double> _qty = {};
  final _note = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<bool> _confirm(String title, String message,
      {String okText = 'بله'}) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('خیر')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(okText)),
        ],
      ),
    );
    return result == true;
  }

  int _totalFor(List<ReturnableLine> lines) {
    var total = 0;
    for (final l in lines) {
      total += ((_qty[l.item.id] ?? 0) * l.item.unitPrice).round();
    }
    return total;
  }

  Future<void> _save(List<ReturnableLine> lines) async {
    final total = _totalFor(lines);
    if (total <= 0) {
      _toast('مقدار برگشتی هیچ کالایی مشخص نشده است');
      return;
    }

    final inv = widget.invoice;
    final amount = formatMoney(total);
    final message = inv.isCredit
        ? 'مبلغ $amount تومان از بدهی ${inv.customerName ?? 'مشتری'} کم می‌شود و کالاها به موجودی برمی‌گردند.'
        : 'کالاها به موجودی برمی‌گردند. مبلغ $amount تومان را نقداً به مشتری برگردان.';

    final ok = await _confirm('ثبت برگشتی', message, okText: 'ثبت شود');
    if (!ok) return;

    setState(() => _saving = true);
    try {
      final device = await ref.read(deviceSettingsProvider.future);
      final noteText = normalizeText(_note.text);

      final ret = await ref.read(returnRepositoryProvider).create(
            invoice: inv,
            deviceId: device.deviceId,
            note: noteText.isEmpty ? null : noteText,
            qtyByItemId: _qty,
          );

      // موجودی، فاکتورها، مشتریان و لیست برگشتی‌ها تغییر کرده‌اند
      ref.invalidate(returnableLinesProvider(inv.id));
      ref.invalidate(invoiceReturnsProvider(inv.id));
      ref.invalidate(returnItemsProvider);
      ref.invalidate(recentReturnsProvider);
      ref.invalidate(productsProvider);
      ref.invalidate(customersProvider);
      final customerId = inv.customerId;
      if (customerId != null) {
        ref.invalidate(customerStatementProvider(customerId));
      }

      if (!mounted) return;
      Navigator.of(context).pop(ret);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast('خطا در ثبت برگشتی: ${e is StateError ? e.message : e}');
    }
  }

  Future<void> _editQty(ReturnableLine l) async {
    final v = await showQtyDialog(
      context,
      title: l.item.unit == kUnitMeter ? 'چند متر برگردد؟' : 'تعداد برگشتی',
      initial: _qty[l.item.id] ?? l.available,
      unit: l.item.unit,
      max: l.available,
    );
    if (v != null && mounted) setState(() => _qty[l.item.id] = v);
  }

  Widget _lineCard(ReturnableLine l) {
    final unit = l.item.unit;
    final isMeter = unit == kUnitMeter;
    final qty = _qty[l.item.id] ?? 0;
    final step = unitStep(unit);
    final canReturn = l.available > 0.0001;
    final scheme = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.item.productName,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'فروخته‌شده: ${l.item.qty}  •  قبلاً برگشت‌شده: ${qtyText(l.returnedQty, unit)}  •  قابل برگشت: ${qtyText(l.available, unit)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              'قیمت واحد: ${formatMoney(l.item.unitPrice)} تومان${isMeter ? ' / متر' : ''}',
            ),
            const SizedBox(height: 6),
            if (!canReturn)
              Text(
                'این قلم کاملاً برگشت داده شده است',
                style: TextStyle(color: scheme.outline),
              )
            else
              Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: qty > 0.0001
                        ? () => setState(() =>
                            _qty[l.item.id] = math.max(0, roundQty(qty - step)))
                        : null,
                  ),
                  InkWell(
                    onTap: () => _editQty(l),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      child: Text(
                        qtyText(qty, unit),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: qty < l.available - 0.0001
                        ? () => setState(() => _qty[l.item.id] =
                            math.min(l.available, roundQty(qty + step)))
                        : null,
                  ),
                  TextButton(
                    onPressed: qty < l.available - 0.0001
                        ? () => setState(() => _qty[l.item.id] = l.available)
                        : null,
                    child: const Text('همه'),
                  ),
                  const Spacer(),
                  Text(
                    'مبلغ: ${formatMoney((qty * l.item.unitPrice).round())}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inv = widget.invoice;
    final lines = ref.watch(returnableLinesProvider(inv.id));

    return Scaffold(
      appBar: AppBar(title: Text('برگشتی فاکتور ${inv.invoiceNo}')),
      body: lines.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('خطا: $e')),
        data: (rows) {
          final total = _totalFor(rows);

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    inv.isCredit
                        ? 'فاکتور نسیه: مبلغ برگشتی از بدهی ${inv.customerName ?? 'مشتری'} کم می‌شود.'
                        : 'فاکتور نقدی: مبلغ برگشتی را نقداً به مشتری پس بده.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  children: [
                    for (final l in rows) _lineCard(l),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                        controller: _note,
                        decoration: const InputDecoration(
                          labelText: 'علت برگشت (اختیاری)',
                          hintText: 'مثلاً خراب بود، اشتباه گرفته بود',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Material(
                elevation: 8,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('جمع برگشتی'),
                              Text(
                                '${formatMoney(total)} تومان',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ],
                          ),
                        ),
                        FilledButton.icon(
                          onPressed:
                              _saving || total <= 0 ? null : () => _save(rows),
                          icon: _saving
                              ? const SizedBox(
                                  height: 18,
                                  width: 18,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : const Icon(Icons.assignment_return_outlined),
                          label: const Text('ثبت برگشتی'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}