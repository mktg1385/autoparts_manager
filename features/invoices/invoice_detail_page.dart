import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:printing/printing.dart';

import '../../core/utils/format_utils.dart';
import '../../data/models/invoice.dart';
import '../../data/models/sale_return.dart';
import '../../data/providers.dart';
import '../../data/services/pdf_service.dart';
import 'new_invoice_page.dart';
import 'new_return_page.dart';
import 'return_tile.dart';

/// جزئیات یک فاکتور ثبت‌شده، با چاپ و ارسال PDF، ثبت برگشتی، ویرایش (همه)
/// و ابطال (فقط ادمین)
class InvoiceDetailPage extends ConsumerWidget {
  const InvoiceDetailPage({super.key, required this.invoice});

  /// نسخه‌ای که هنگام باز کردن صفحه داشتیم؛ وضعیت تازه از invoiceProvider می‌آید
  final Invoice invoice;

  /// ساخت PDF فاکتور و چاپ یا ارسال آن
  Future<void> _export(
    BuildContext context,
    WidgetRef ref, {
    required bool share,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('در حال ساخت PDF...')),
    );

    try {
      final items =
          await ref.read(invoiceRepositoryProvider).items(invoice.id);
      final shop = await ref.read(shopInfoProvider.future);
      final bytes = await ref.read(pdfServiceProvider).buildInvoicePdf(
            invoice: invoice,
            items: items,
            shop: shop,
          );
      messenger.hideCurrentSnackBar();

      if (share) {
        await Printing.sharePdf(
            bytes: bytes, filename: '${invoice.invoiceNo}.pdf');
      } else {
        await Printing.layoutPdf(
          name: invoice.invoiceNo,
          format: PdfPageFormat.a5,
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

  Future<void> _newReturn(BuildContext context) async {
    final ret = await Navigator.of(context).push<SaleReturn>(
      MaterialPageRoute(builder: (_) => NewReturnPage(invoice: invoice)),
    );
    if (ret == null || !context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('برگشتی ${ret.returnNo} ثبت شد')),
    );
  }

  /// ویرایش فاکتور: صفحه‌ی ویرایش باز می‌شود؛ بعد از ثبت، این صفحه با
  /// نسخه‌ی اصلاح‌شده جایگزین می‌شود
  Future<void> _edit(BuildContext context, Invoice inv) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    final result = await navigator.push<Invoice>(
      MaterialPageRoute(builder: (_) => NewInvoicePage(editFrom: inv)),
    );
    if (result == null || !context.mounted) return;

    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'فاکتور ${inv.invoiceNo} باطل شد و نسخه‌ی اصلاح‌شده '
          '${result.invoiceNo} ثبت شد',
        ),
      ),
    );
    navigator.pushReplacement(
      MaterialPageRoute(builder: (_) => InvoiceDetailPage(invoice: result)),
    );
  }

  /// ابطال فاکتور: دیالوگ تأیید، سپس ثبت ابطال و تازه‌سازی لیست‌ها
  Future<void> _void(BuildContext context, WidgetRef ref, Invoice inv) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _VoidDialog(invoiceNo: inv.invoiceNo),
    );
    if (reason == null || !context.mounted) return;

    // قبل از هر await گرفته می‌شوند تا بعد از بسته‌شدن صفحه هم امن باشند
    final messenger = ScaffoldMessenger.of(context);
    final refresh = ref.read(refreshAllDataProvider);
    final repo = ref.read(invoiceRepositoryProvider);
    final deviceFuture = ref.read(deviceSettingsProvider.future);

    try {
      final device = await deviceFuture;
      await repo.voidInvoice(
        invoiceId: inv.id,
        deviceId: device.deviceId,
        reason: reason.isEmpty ? null : reason,
      );
      refresh();
      messenger.showSnackBar(
        const SnackBar(content: Text('فاکتور ابطال شد و کالاها به موجودی برگشتند')),
      );
    } on StateError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('خطا در ابطال: $e')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final inv = ref.watch(invoiceProvider(invoice.id)).value ?? invoice;
    final voided = inv.isVoided;
    final isAdmin =
        ref.watch(deviceSettingsProvider).value?.role?.name == 'admin';

    final items = ref.watch(invoiceItemsProvider(inv.id));
    final returns = ref.watch(invoiceReturnsProvider(inv.id));
    final customer = inv.customerName;
    final note = inv.note;
    final returnList = returns.value ?? const <SaleReturn>[];
    final returnedTotal = returnList.fold<int>(0, (sum, r) => sum + r.total);
    final hasReturns = returnList.isNotEmpty;

    final voidReason = inv.voidReason;
    final totalStyle = voided
        ? Theme.of(context).textTheme.titleLarge?.copyWith(
              decoration: TextDecoration.lineThrough,
              color: scheme.outline,
            )
        : Theme.of(context).textTheme.titleLarge;

    final editLabel = voided
        ? 'ویرایش (فاکتور باطل است)'
        : hasReturns
            ? 'ویرایش (فاکتور برگشتی دارد)'
            : 'ویرایش فاکتور';

    return Scaffold(
      appBar: AppBar(
        title: Text('فاکتور ${inv.invoiceNo}'),
        actions: [
          IconButton(
            tooltip: 'چاپ فاکتور',
            icon: const Icon(Icons.print),
            onPressed: () => _export(context, ref, share: false),
          ),
          IconButton(
            tooltip: 'ارسال PDF',
            icon: const Icon(Icons.share),
            onPressed: () => _export(context, ref, share: true),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (voided)
            Card(
              color: scheme.errorContainer,
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.block, color: scheme.onErrorContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'این فاکتور باطل شده است',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(color: scheme.onErrorContainer),
                          ),
                          if (inv.voidedAt != null)
                            Text(
                              'تاریخ ابطال: ${formatJalali(inv.voidedAt!)}',
                              style: TextStyle(color: scheme.onErrorContainer),
                            ),
                          if (voidReason != null && voidReason.isNotEmpty)
                            Text(
                              'دلیل: $voidReason',
                              style: TextStyle(color: scheme.onErrorContainer),
                            ),
                          Text(
                            'مبلغ آن از فروش و حساب مشتری کم شده و کالاها به موجودی برگشته‌اند.',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: scheme.onErrorContainer),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Text('تاریخ: ${formatJalali(inv.createdAt)}'),
          Text(
            inv.isCredit
                ? 'نوع پرداخت: نسیه (به حساب مشتری)'
                : 'نوع پرداخت: نقدی',
          ),
          if (customer != null) Text('مشتری: $customer'),
          if (note != null && note.isNotEmpty) Text('برای: $note'),
          const SizedBox(height: 12),
          const Divider(),
          items.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Text('خطا: $e'),
            data: (rows) => Column(
              children: [
                for (final it in rows)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(it.productName),
                    subtitle:
                        Text('${it.qty} × ${formatMoney(it.unitPrice)} تومان'),
                    trailing: Text(formatMoney(it.total)),
                  ),
              ],
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Text('جمع کل',
                    style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                Text('${formatMoney(inv.total)} تومان', style: totalStyle),
              ],
            ),
          ),

          // خلاصه بعد از برگشتی
          if (returnedTotal > 0 && !voided) ...[
            Row(
              children: [
                const Text('برگشتی'),
                const Spacer(),
                Text('- ${formatMoney(returnedTotal)} تومان'),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text('خالص فاکتور',
                    style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                Text(
                  '${formatMoney(inv.total - returnedTotal)} تومان',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          ],

          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: voided ? null : () => _newReturn(context),
            icon: const Icon(Icons.assignment_return_outlined),
            label: Text(voided ? 'ثبت برگشتی (فاکتور باطل است)' : 'ثبت برگشتی'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed:
                (voided || hasReturns) ? null : () => _edit(context, inv),
            icon: const Icon(Icons.edit_outlined),
            label: Text(editLabel),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => _export(context, ref, share: false),
            icon: const Icon(Icons.print),
            label: const Text('چاپ فاکتور (A5)'),
          ),
          if (isAdmin && !voided) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: scheme.error,
                side: BorderSide(color: scheme.error),
              ),
              onPressed: () => _void(context, ref, inv),
              icon: const Icon(Icons.block),
              label: const Text('ابطال فاکتور'),
            ),
          ],

          // برگشتی‌های این فاکتور
          if (returnList.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('برگشتی‌های این فاکتور',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final r in returnList) ReturnTile(ret: r),
          ],
        ],
      ),
    );
  }
}

/// دیالوگ تأیید ابطال؛ با «انصراف» null و با «ابطال» متن دلیل (شاید خالی) برمی‌گرداند
class _VoidDialog extends StatefulWidget {
  const _VoidDialog({required this.invoiceNo});

  final String invoiceNo;

  @override
  State<_VoidDialog> createState() => _VoidDialogState();
}

class _VoidDialogState extends State<_VoidDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('ابطال فاکتور ${widget.invoiceNo}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'با ابطال، کالاهای این فاکتور به موجودی برمی‌گردد و مبلغ آن از '
            'فروش و حساب مشتری کم می‌شود. فاکتور در لیست با علامت «باطل شده» '
            'می‌ماند و این کار قابل بازگشت نیست.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: 'دلیل ابطال (اختیاری)',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('انصراف'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(_reason.text.trim()),
          child: const Text('ابطال فاکتور'),
        ),
      ],
    );
  }
}