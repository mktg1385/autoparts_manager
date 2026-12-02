import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:printing/printing.dart';

import '../../core/utils/format_utils.dart';
import '../../core/utils/text_utils.dart';
import '../../data/models/customer.dart';
import '../../data/models/invoice.dart';
import '../../data/providers.dart';
import '../../data/services/pdf_service.dart';
import '../invoices/return_tile.dart';
import 'customer_form_page.dart';

/// صفحه حساب یک مشتری: مانده بدهی، اقلام گرفته‌شده، برگشتی‌ها، پرداخت‌ها
/// و صورت‌حساب PDF
class CustomerDetailPage extends ConsumerWidget {
  const CustomerDetailPage({super.key, required this.customerId});

  final String customerId;

  Future<bool> _confirm(
    BuildContext context,
    String title,
    String message, {
    String okText = 'بله',
  }) async {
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

  void _toast(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// ساخت صورت‌حساب PDF و چاپ یا ارسال آن
  Future<void> _exportStatement(
    BuildContext context,
    WidgetRef ref,
    CustomerStatement st, {
    required bool share,
    required bool onlyUnsettled,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('در حال ساخت PDF...')),
    );

    try {
      final repo = ref.read(invoiceRepositoryProvider);

      // اقلام هر فاکتور نسیه
      final itemsByInvoice = <String, List<InvoiceItem>>{};
      for (final inv in st.invoices) {
        itemsByInvoice[inv.id] = await repo.items(inv.id);
      }

      final shop = await ref.read(shopInfoProvider.future);
      final bytes = await ref.read(pdfServiceProvider).buildStatementPdf(
            statement: st,
            itemsByInvoice: itemsByInvoice,
            shop: shop,
            onlyUnsettled: onlyUnsettled,
          );
      messenger.hideCurrentSnackBar();

      final fileName = 'statement-${st.customer.id.substring(0, 8)}.pdf';
      if (share) {
        await Printing.sharePdf(bytes: bytes, filename: fileName);
      } else {
        await Printing.layoutPdf(
          name: fileName,
          format: PdfPageFormat.a4,
          dynamicLayout: false,
          onLayout: (_) async => bytes,
        );
      }
    } on PdfFontMissingException catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text('خطا در ساخت PDF: $e')));
    }
  }

  /// ثبت پرداخت. مبلغ به‌صورت پیش‌فرض کل بدهی است.
  Future<void> _addPayment(
    BuildContext context,
    WidgetRef ref,
    CustomerStatement st,
  ) async {
    final amountC =
        TextEditingController(text: st.balance > 0 ? '${st.balance}' : '');
    final noteC = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ثبت پرداخت'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('مانده بدهی: ${formatMoney(st.balance)} تومان'),
              const SizedBox(height: 12),
              TextField(
                controller: amountC,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9۰-۹٠-٩,٬]')),
                ],
                decoration: const InputDecoration(
                  labelText: 'مبلغ پرداختی (تومان)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteC,
                decoration: const InputDecoration(
                  labelText: 'توضیحات (اختیاری، مثلاً کارت به کارت)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('انصراف')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('ثبت')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    final amount = parseInt(amountC.text);
    if (amount <= 0) {
      _toast(context, 'مبلغ پرداخت باید بیشتر از صفر باشد');
      return;
    }

    if (amount > st.balance) {
      final go = await _confirm(
        context,
        'مبلغ بیشتر از بدهی',
        'مبلغ پرداختی از بدهی فعلی بیشتر است و مشتری بستانکار می‌شود. ادامه می‌دهی؟',
        okText: 'ثبت شود',
      );
      if (!go || !context.mounted) return;
    }

    final device = await ref.read(deviceSettingsProvider.future);
    await ref.read(customerRepositoryProvider).addPayment(
          customerId: customerId,
          amount: amount,
          note: noteC.text.trim(),
          deviceId: device.deviceId,
        );
    ref.invalidate(customerStatementProvider(customerId));
    ref.invalidate(customersProvider);

    if (context.mounted) _toast(context, 'پرداخت ثبت شد');
  }

  Future<void> _edit(BuildContext context, Customer customer) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CustomerFormPage(existing: customer)),
    );
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    CustomerStatement st,
  ) async {
    if (st.balance != 0) {
      _toast(context, 'این مشتری هنوز مانده حساب دارد و حذف نمی‌شود');
      return;
    }
    final ok = await _confirm(
      context,
      'حذف مشتری',
      'این مشتری حذف شود؟',
      okText: 'حذف',
    );
    if (!ok || !context.mounted) return;

    final device = await ref.read(deviceSettingsProvider.future);
    await ref
        .read(customerRepositoryProvider)
        .softDelete(customerId, device.deviceId);
    ref.invalidate(customersProvider);

    if (context.mounted) Navigator.of(context).pop();
  }

  /// برچسب وضعیت یک فاکتور نسیه
  Widget _statusText(BuildContext context, int total, int settled) {
    final scheme = Theme.of(context).colorScheme;
    if (settled >= total) {
      return Text('تسویه شده', style: TextStyle(color: scheme.primary));
    }
    if (settled > 0) {
      return Text(
        'مانده: ${formatMoney(total - settled)} تومان',
        style: TextStyle(color: scheme.error),
      );
    }
    return Text('تسویه نشده', style: TextStyle(color: scheme.error));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statement = ref.watch(customerStatementProvider(customerId));
    final isAdmin = ref.watch(deviceSettingsProvider).value?.isAdmin ?? false;

    return statement.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(body: Center(child: Text('خطا: $e'))),
      data: (st) {
        if (st == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('مشتری پیدا نشد')),
          );
        }

        final scheme = Theme.of(context).colorScheme;
        final balance = st.balance;
        final invoiceNoById = {for (final i in st.invoices) i.id: i.invoiceNo};

        // جمع برگشتی هر فاکتور
        final returnedByInvoice = <String, int>{};
        for (final r in st.returns) {
          returnedByInvoice[r.invoiceId] =
              (returnedByInvoice[r.invoiceId] ?? 0) + r.total;
        }

        return Scaffold(
          appBar: AppBar(
            title: Text(st.customer.name),
            actions: [
              PopupMenuButton<String>(
                tooltip: 'صورت‌حساب PDF',
                icon: const Icon(Icons.picture_as_pdf),
                onSelected: (v) => _exportStatement(
                  context,
                  ref,
                  st,
                  share: v.startsWith('share'),
                  onlyUnsettled: v.endsWith('unsettled'),
                ),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'print_unsettled',
                    child: Text('چاپ صورت‌حساب (فقط تسویه‌نشده‌ها)'),
                  ),
                  PopupMenuItem(
                    value: 'share_unsettled',
                    child: Text('ارسال PDF (فقط تسویه‌نشده‌ها)'),
                  ),
                  PopupMenuItem(
                    value: 'print_all',
                    child: Text('چاپ صورت‌حساب (همه اقلام)'),
                  ),
                  PopupMenuItem(
                    value: 'share_all',
                    child: Text('ارسال PDF (همه اقلام)'),
                  ),
                ],
              ),
              if (isAdmin) ...[
                IconButton(
                  tooltip: 'ویرایش',
                  icon: const Icon(Icons.edit),
                  onPressed: () => _edit(context, st.customer),
                ),
                IconButton(
                  tooltip: 'حذف',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(context, ref, st),
                ),
              ],
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // کارت مانده حساب
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (st.customer.phone.isNotEmpty)
                        Text('تلفن: ${st.customer.phone}'),
                      if (st.customer.note.isNotEmpty)
                        Text('توضیحات: ${st.customer.note}'),
                      const SizedBox(height: 12),
                      Text(balance < 0 ? 'بستانکار' : 'مانده بدهی'),
                      Text(
                        '${formatMoney(balance.abs())} تومان',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(
                              color: balance > 0 ? scheme.error : null,
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 12,
                        children: [
                          Text(
                            'جمع نسیه: ${formatMoney(st.grossCredit)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (st.returnTotal > 0)
                            Text(
                              'برگشتی: ${formatMoney(st.returnTotal)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          Text(
                            'جمع پرداخت: ${formatMoney(st.paidTotal)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () => _addPayment(context, ref, st),
                        icon: const Icon(Icons.payments_outlined),
                        label: const Text('ثبت پرداخت'),
                      ),
                    ],
                  ),
                ),
              ),

              // اقلام گرفته‌شده
              const SizedBox(height: 16),
              Text(
                'اقلام گرفته‌شده (فاکتورهای نسیه)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (st.invoices.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('هنوز فاکتور نسیه‌ای برای این مشتری ثبت نشده'),
                ),
              for (final inv in st.invoices)
                Card(
                  child: ExpansionTile(
                    title: Text(
                      '${formatJalali(inv.createdAt)} • ${inv.invoiceNo}',
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (inv.note != null && inv.note!.isNotEmpty)
                          Text('برای: ${inv.note}'),
                        if ((returnedByInvoice[inv.id] ?? 0) > 0)
                          Text(
                            'برگشتی: ${formatMoney(returnedByInvoice[inv.id]!)} تومان',
                          ),
                        _statusText(
                            context, inv.total, st.paidByInvoice[inv.id] ?? 0),
                      ],
                    ),
                    trailing: Text('${formatMoney(inv.total)} تومان'),
                    children: [
                      // اقلام فقط وقتی باز شود بارگذاری می‌شوند
                      Consumer(
                        builder: (context, ref, _) {
                          final items = ref.watch(invoiceItemsProvider(inv.id));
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
                                    subtitle: Text(
                                        '${it.qty} × ${formatMoney(it.unitPrice)} تومان'),
                                    trailing: Text(formatMoney(it.total)),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),

              // برگشتی‌ها
              if (st.returns.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('برگشتی‌ها',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                for (final r in st.returns)
                  ReturnTile(ret: r, invoiceNo: invoiceNoById[r.invoiceId]),
              ],

              // پرداخت‌ها
              const SizedBox(height: 16),
              Text('پرداخت‌ها', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (st.payments.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('هنوز پرداختی ثبت نشده'),
                ),
              for (final pay in st.payments)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.payments_outlined),
                    title: Text('${formatMoney(pay.amount)} تومان'),
                    subtitle: Text(
                      pay.note.isEmpty
                          ? formatJalali(pay.createdAt)
                          : '${formatJalali(pay.createdAt)} • ${pay.note}',
                    ),
                  ),
                ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }
}