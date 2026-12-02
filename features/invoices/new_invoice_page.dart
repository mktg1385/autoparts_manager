import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/format_utils.dart';
import '../../core/utils/text_utils.dart';
import '../../core/utils/units.dart';
import '../../data/models/customer.dart';
import '../../data/models/invoice.dart';
import '../../data/providers.dart';
import '../../data/repositories/product_repository.dart';
import '../customers/customer_picker_page.dart';
import '../products/barcode_scanner_page.dart';
import '../products/product_image.dart';
import 'product_picker_page.dart';
import 'qty_dialog.dart';

/// صفحه صدور فاکتور فروش، یا ویرایش یک فاکتور ثبت‌شده (وقتی editFrom داده شود).
/// بعد از ثبت موفق، فاکتور (Invoice) را برمی‌گرداند.
///
/// ویرایش = فاکتور قبلی باطل می‌شود و نسخه‌ی اصلاح‌شده با همان تاریخ ثبت می‌شود.
class NewInvoicePage extends ConsumerStatefulWidget {
  const NewInvoicePage({super.key, this.editFrom});

  /// اگر null نباشد، صفحه در حالت ویرایش این فاکتور است
  final Invoice? editFrom;

  @override
  ConsumerState<NewInvoicePage> createState() => _NewInvoicePageState();
}

class _NewInvoicePageState extends ConsumerState<NewInvoicePage> {
  final List<InvoiceDraftLine> _lines = [];

  /// نام مشتری در فاکتور نقدی (اختیاری)
  final _cashName = TextEditingController();

  /// برای کدام مشتری یا خودرو، در فاکتور نسیه (اختیاری)
  final _forWhom = TextEditingController();

  /// 'cash' یا 'credit'
  String _paymentType = 'cash';

  // مشتری (باطری‌سازی) انتخاب‌شده در فاکتور نسیه
  String? _custId;
  String? _custName;
  String _custPhone = '';

  bool _saving = false;

  /// در حالت ویرایش تا خوانده‌شدن ردیف‌ها true است
  late bool _loading = widget.editFrom != null;

  bool get _isEdit => widget.editFrom != null;
  bool get _isCredit => _paymentType == 'credit';

  int get _total => _lines.fold<int>(0, (sum, l) => sum + l.total);

  @override
  void initState() {
    super.initState();
    final e = widget.editFrom;
    if (e != null) {
      _paymentType = e.isCredit ? 'credit' : 'cash';
      if (e.isCredit) {
        _custId = e.customerId;
        _custName = e.customerName;
        _forWhom.text = e.note ?? '';
      } else {
        _cashName.text = e.customerName ?? '';
      }
      _loadEdit(e);
    }
  }

  Future<void> _loadEdit(Invoice e) async {
    try {
      final lines =
          await ref.read(invoiceRepositoryProvider).editableLines(e.id);
      if (!mounted) return;
      setState(() {
        _lines
          ..clear()
          ..addAll(lines);
        _loading = false;
      });
    } catch (err) {
      if (!mounted) return;
      _toast('خطا در خواندن فاکتور: $err');
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _cashName.dispose();
    _forWhom.dispose();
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

  /// گرفتن قیمت از کاربر (فقط ادمین)
  Future<int?> _askPrice(InvoiceDraftLine line) {
    final c = TextEditingController(text: '${line.unitPrice}');
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
            line.unit == kUnitMeter ? 'قیمت هر متر (تومان)' : 'قیمت واحد (تومان)'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9۰-۹٠-٩,٬]')),
          ],
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('انصراف')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, parseInt(c.text)),
              child: const Text('تأیید')),
        ],
      ),
    );
  }

  /// افزودن کالا. کالای عددی تکراری یکی زیاد می‌شود،
  /// کالای متری فوراً مقدارش را می‌پرسد.
  Future<void> _addProduct(ProductWithStock item) async {
    final p = item.product;
    final index = _lines.indexWhere((l) => l.productId == p.id);

    if (index >= 0) {
      final line = _lines[index];
      if (p.isMeter) {
        await _editQty(line);
      } else {
        setState(() => line.qty += 1);
      }
      return;
    }

    final line = InvoiceDraftLine(
      productId: p.id,
      productName: p.name,
      imageName: p.imageName,
      unit: p.unit,
      stock: item.stock,
      unitPrice: p.sellPrice,
    );
    setState(() => _lines.add(line));
    if (p.isMeter) await _editQty(line);
  }

  Future<void> _pickProduct() async {
    final item = await Navigator.of(context).push<ProductWithStock>(
      MaterialPageRoute(builder: (_) => const ProductPickerPage()),
    );
    if (item != null && mounted) await _addProduct(item);
  }

  Future<void> _scanProduct() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (code == null || !mounted) return;

    final barcode = normalizeText(code);
    final item =
        await ref.read(productRepositoryProvider).findByBarcode(barcode);
    if (!mounted) return;

    if (item == null) {
      _toast('کالایی با بارکد $barcode ثبت نشده است');
      return;
    }
    await _addProduct(item);
  }

  Future<void> _pickCustomer() async {
    final c = await Navigator.of(context).push<Customer>(
      MaterialPageRoute(builder: (_) => const CustomerPickerPage()),
    );
    if (c != null && mounted) {
      setState(() {
        _custId = c.id;
        _custName = c.name;
        _custPhone = c.phone;
      });
    }
  }

  Future<void> _editPrice(InvoiceDraftLine line) async {
    final v = await _askPrice(line);
    if (v != null && mounted) setState(() => line.unitPrice = v);
  }

  Future<void> _editQty(InvoiceDraftLine line) async {
    final v = await showQtyDialog(
      context,
      title: line.unit == kUnitMeter ? 'چند متر؟' : 'تعداد',
      initial: line.qty,
      unit: line.unit,
    );
    if (v != null && mounted) setState(() => line.qty = v);
  }

  Future<void> _save() async {
    if (_lines.isEmpty) {
      _toast('هنوز کالایی به فاکتور اضافه نشده است');
      return;
    }

    final customerId = _custId;
    final customerName = _custName;
    if (_isCredit && customerId == null) {
      _toast('برای فاکتور نسیه باید مشتری (باطری‌سازی) را انتخاب کنی');
      return;
    }

    final zero = _lines.where((l) => l.unitPrice <= 0).toList();
    if (zero.isNotEmpty) {
      _toast('قیمت «${zero.first.productName}» صفر است');
      return;
    }

    // هشدار موجودی: اجازه می‌دهیم ادامه بدهد چون ممکن است موجودی ثبت‌شده قدیمی باشد
    final short = _lines.where((l) => l.qty > l.stock + 0.0001).toList();
    if (short.isNotEmpty) {
      final names = short.map((l) => '• ${l.productName}').join('\n');
      final ok = await _confirm(
        'موجودی کافی نیست',
        'موجودی ثبت‌شده این کالاها از مقدار فاکتور کمتر است:\n$names\n\nبا این حال فاکتور ثبت شود؟',
        okText: 'ثبت شود',
      );
      if (!ok) return;
    }

    // تأیید فاکتور نسیه
    if (_isCredit && customerName != null) {
      final ok = await _confirm(
        'ثبت فاکتور نسیه',
        'مبلغ ${formatMoney(_total)} تومان به حساب «$customerName» اضافه می‌شود.',
        okText: 'ثبت شود',
      );
      if (!ok) return;
    }

    // تأیید ویرایش
    final edit = widget.editFrom;
    if (edit != null) {
      final ok = await _confirm(
        'ثبت ویرایش',
        'فاکتور ${edit.invoiceNo} باطل می‌شود و نسخه‌ی اصلاح‌شده با همان '
            'تاریخ و یک شماره‌ی جدید ثبت می‌شود. ادامه می‌دهی؟',
        okText: 'ثبت ویرایش',
      );
      if (!ok) return;
    }

    // قبل از await گرفته می‌شوند تا بعد از بسته‌شدن صفحه هم امن باشند
    final repo = ref.read(invoiceRepositoryProvider);
    final refresh = ref.read(refreshAllDataProvider);

    setState(() => _saving = true);
    try {
      final device = await ref.read(deviceSettingsProvider.future);
      final cashName = normalizeText(_cashName.text);
      final forWhom = normalizeText(_forWhom.text);

      final String? name = _isCredit
          ? customerName
          : (cashName.isEmpty ? null : cashName);
      final String? cid = _isCredit ? customerId : null;
      final String? note = _isCredit && forWhom.isNotEmpty ? forWhom : null;

      final Invoice invoice;
      if (edit != null) {
        invoice = await repo.editInvoice(
          oldInvoiceId: edit.id,
          deviceId: device.deviceId,
          paymentType: _paymentType,
          customerId: cid,
          customerName: name,
          note: note,
          lines: _lines,
        );
      } else {
        invoice = await repo.create(
          deviceId: device.deviceId,
          paymentType: _paymentType,
          customerId: cid,
          customerName: name,
          note: note,
          lines: _lines,
        );
      }

      // موجودی‌ها، لیست فاکتورها و حساب مشتریان تغییر کرده‌اند
      refresh();

      if (!mounted) return;
      Navigator.of(context).pop(invoice);
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast('خطا در ثبت فاکتور: $e');
    }
  }

  Widget _lineCard(int index, bool isAdmin) {
    final line = _lines[index];
    final isMeter = line.unit == kUnitMeter;
    final over = line.qty > line.stock + 0.0001;
    final step = unitStep(line.unit);
    final canMinus = roundQty(line.qty - step) >= unitMin(line.unit);
    final scheme = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ProductImage(imageName: line.imageName, size: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    line.productName,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'حذف از فاکتور',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => setState(() => _lines.removeAt(index)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                // قیمت واحد: فقط ادمین می‌تواند ویرایش کند
                InkWell(
                  onTap: isAdmin ? () => _editPrice(line) : null,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${formatMoney(line.unitPrice)} تومان${isMeter ? ' / متر' : ''}',
                        ),
                        if (isAdmin) ...[
                          const SizedBox(width: 4),
                          Icon(Icons.edit, size: 14, color: scheme.primary),
                        ],
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: canMinus
                      ? () => setState(
                          () => line.qty = roundQty(line.qty - step))
                      : null,
                ),
                InkWell(
                  onTap: () => _editQty(line),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 4),
                    child: Text(
                      isMeter
                          ? '${formatNumber(line.qty)} متر'
                          : formatNumber(line.qty),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: () =>
                      setState(() => line.qty = roundQty(line.qty + step)),
                ),
              ],
            ),
            Row(
              children: [
                Text(
                  'موجودی: ${qtyText(line.stock, line.unit)}',
                  style: TextStyle(color: over ? scheme.error : null),
                ),
                const Spacer(),
                Text(
                  'جمع: ${formatMoney(line.total)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// بخش مشتری: در نقدی نام اختیاری، در نسیه انتخاب باطری‌سازی
  Widget _customerSection() {
    if (_isCredit) {
      return Column(
        children: [
          ListTile(
            shape: RoundedRectangleBorder(
              side: BorderSide(color: Theme.of(context).colorScheme.outline),
              borderRadius: BorderRadius.circular(4),
            ),
            leading: const Icon(Icons.storefront),
            title: Text(_custName ?? 'انتخاب باطری‌سازی (الزامی)'),
            subtitle: _custPhone.isNotEmpty ? Text(_custPhone) : null,
            trailing: const Icon(Icons.chevron_left),
            onTap: _pickCustomer,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _forWhom,
            decoration: const InputDecoration(
              labelText: 'برای کدام مشتری یا خودرو؟ (اختیاری)',
              hintText: 'مثلاً پراید سفید، آقای احمدی',
              prefixIcon: Icon(Icons.directions_car_outlined),
              border: OutlineInputBorder(),
            ),
          ),
        ],
      );
    }
    return TextField(
      controller: _cashName,
      decoration: const InputDecoration(
        labelText: 'نام مشتری (اختیاری)',
        prefixIcon: Icon(Icons.person_outline),
        border: OutlineInputBorder(),
      ),
    );
  }

  /// نوار توضیح حالت ویرایش
  Widget _editBanner(Invoice e) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.edit_note, color: scheme.tertiary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'ویرایش فاکتور ${e.invoiceNo}\n'
              'با ثبت، فاکتور قبلی باطل می‌شود و نسخه‌ی اصلاح‌شده با همان '
              'تاریخ ثبت می‌شود.',
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = ref.watch(deviceSettingsProvider).value?.isAdmin ?? false;
    final edit = widget.editFrom;

    return PopScope(
      // اگر کالایی اضافه شده باشد، قبل از خروج تأیید می‌گیرد
      canPop: _lines.isEmpty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final ok = await _confirm(
          _isEdit ? 'انصراف از ویرایش' : 'انصراف از فاکتور',
          _isEdit
              ? 'تغییرات ثبت نشده و فاکتور قبلی دست‌نخورده می‌ماند. '
                  'از صفحه خارج می‌شوی؟'
              : 'فاکتور هنوز ثبت نشده است. از صفحه خارج می‌شوی؟',
          okText: 'خروج',
        );
        if (ok && mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEdit ? 'ویرایش فاکتور' : 'فاکتور فروش جدید'),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                    child: Column(
                      children: [
                        if (edit != null) _editBanner(edit),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(
                                value: 'cash',
                                label: Text('نقدی'),
                                icon: Icon(Icons.payments_outlined),
                              ),
                              ButtonSegment(
                                value: 'credit',
                                label: Text('نسیه'),
                                icon: Icon(Icons.schedule),
                              ),
                            ],
                            selected: {_paymentType},
                            onSelectionChanged: (s) =>
                                setState(() => _paymentType = s.first),
                          ),
                        ),
                        const SizedBox(height: 12),
                        _customerSection(),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _pickProduct,
                            icon: const Icon(Icons.search),
                            label: const Text('افزودن کالا'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _scanProduct,
                            icon: const Icon(Icons.qr_code_scanner),
                            label: const Text('اسکن بارکد'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Expanded(
                    child: _lines.isEmpty
                        ? const Center(
                            child: Text('با دکمه‌های بالا کالا اضافه کن'),
                          )
                        : ListView.builder(
                            itemCount: _lines.length,
                            itemBuilder: (_, i) => _lineCard(i, isAdmin),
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
                                  Text(_isCredit ? 'جمع کل (نسیه)' : 'جمع کل'),
                                  Text(
                                    '${formatMoney(_total)} تومان',
                                    style:
                                        Theme.of(context).textTheme.titleLarge,
                                  ),
                                ],
                              ),
                            ),
                            FilledButton.icon(
                              onPressed: _saving ? null : _save,
                              icon: _saving
                                  ? const SizedBox(
                                      height: 18,
                                      width: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : const Icon(Icons.check),
                              label: Text(
                                  _isEdit ? 'ثبت ویرایش' : 'ثبت فاکتور'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}