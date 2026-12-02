import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/format_utils.dart';
import '../../data/models/invoice.dart';
import '../../data/models/sale_return.dart';
import '../../data/providers.dart';
import 'invoice_calendar.dart';
import 'invoice_detail_page.dart';
import 'new_invoice_page.dart';

/// لیست فاکتورها، تقویم شمسی و خلاصه فروش (امروز یا روز انتخاب‌شده).
/// فاکتورهای باطل در لیست می‌مانند ولی در جمع‌ها حساب نمی‌شوند.
class InvoicesPage extends ConsumerStatefulWidget {
  const InvoicesPage({super.key});

  @override
  ConsumerState<InvoicesPage> createState() => _InvoicesPageState();
}

class _InvoicesPageState extends ConsumerState<InvoicesPage> {
  DateTime? _selected; // null = همه‌ی فاکتورها
  bool _showCal = false;

  Future<void> _newInvoice() async {
    final invoice = await Navigator.of(context).push<Invoice>(
      MaterialPageRoute(builder: (_) => const NewInvoicePage()),
    );
    if (invoice == null || !mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('فاکتور ${invoice.invoiceNo} ثبت شد')),
    );
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => InvoiceDetailPage(invoice: invoice)),
    );
  }

  Widget _summaryCard(
    List<Invoice> items,
    List<SaleReturn> returns,
  ) {
    final day = _selected ?? DateTime.now();
    // فاکتورهای باطل در جمع فروش نمی‌آیند
    final dayItems = items
        .where((i) =>
            !i.isVoided && calSameDay(dateFromStamp(i.createdAt), day))
        .toList();
    final sales = dayItems.fold<int>(0, (sum, i) => sum + i.total);
    final credit = dayItems
        .where((i) => i.isCredit)
        .fold<int>(0, (sum, i) => sum + i.total);
    final dayReturns = returns
        .where((r) => calSameDay(dateFromStamp(r.createdAt), day))
        .fold<int>(0, (sum, r) => sum + r.total);
    final net = sales - dayReturns;

    final title = _selected == null
        ? 'فروش امروز (${dayItems.length} فاکتور)'
        : 'فروش ${calDayLabel(day)} (${dayItems.length} فاکتور)';

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(Icons.today),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title),
                  Text(
                    '${formatMoney(net)} تومان',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (dayReturns > 0)
                    Text(
                      'فروش ${formatMoney(sales)} - برگشتی ${formatMoney(dayReturns)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (credit > 0)
                    Text(
                      'که ${formatMoney(credit)} تومان آن نسیه است',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Wrap(
        spacing: 8,
        children: [
          FilterChip(
            avatar: const Icon(Icons.calendar_month, size: 18),
            label: const Text('تقویم'),
            selected: _showCal,
            onSelected: (v) => setState(() => _showCal = v),
          ),
          if (_selected != null)
            ActionChip(
              avatar: const Icon(Icons.clear, size: 18),
              label: Text('همه (حذف فیلتر ${calDayLabel(_selected!)})'),
              onPressed: () => setState(() => _selected = null),
            ),
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, Invoice inv) {
    final scheme = Theme.of(context).colorScheme;
    final customer = inv.customerName;
    final voided = inv.isVoided;
    final strike = TextStyle(
      decoration: TextDecoration.lineThrough,
      color: scheme.outline,
    );

    final title = customer == null ? inv.invoiceNo : '${inv.invoiceNo} • $customer';
    final date = inv.isCredit
        ? '${formatJalali(inv.createdAt)} • نسیه'
        : formatJalali(inv.createdAt);

    return ListTile(
      leading: CircleAvatar(
        backgroundColor: voided ? scheme.errorContainer : null,
        child: Icon(
          voided
              ? Icons.block
              : (inv.isCredit ? Icons.schedule : Icons.receipt_long),
          color: voided ? scheme.onErrorContainer : null,
        ),
      ),
      title: Text(title, style: voided ? strike : null),
      subtitle: voided
          ? Text(
              '$date • باطل شده',
              style: TextStyle(color: scheme.error),
            )
          : Text(date),
      trailing: Text(
        '${formatMoney(inv.total)} تومان',
        style: voided ? strike : null,
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InvoiceDetailPage(invoice: inv),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final invoices = ref.watch(invoicesProvider);
    final returns =
        ref.watch(recentReturnsProvider).value ?? const <SaleReturn>[];

    return Scaffold(
      appBar: AppBar(title: const Text('فاکتورها')),
      body: invoices.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('خطا: $e')),
        data: (items) {
          if (items.isEmpty) {
            return const Center(
              child: Text('هنوز فاکتوری ثبت نشده. دکمه فاکتور جدید را بزن.'),
            );
          }

          final shown = _selected == null
              ? items
              : items
                  .where((i) =>
                      calSameDay(dateFromStamp(i.createdAt), _selected!))
                  .toList();

          return Column(
            children: [
              _summaryCard(items, returns),
              _filterRow(),
              if (_showCal)
                Card(
                  margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: InvoiceCalendar(
                    invoices: items,
                    selected: _selected,
                    onSelect: (d) => setState(() => _selected = d),
                  ),
                ),
              const SizedBox(height: 4),
              Expanded(
                child: shown.isEmpty
                    ? const Center(child: Text('در این روز فاکتوری ثبت نشده.'))
                    : ListView.separated(
                        itemCount: shown.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) => _tile(context, shown[i]),
                      ),
              ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newInvoice,
        icon: const Icon(Icons.add),
        label: const Text('فاکتور جدید'),
      ),
    );
  }
}