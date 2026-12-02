import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;
import 'package:uuid/uuid.dart';

import '../../core/utils/text_utils.dart';
import '../../core/utils/units.dart';
import '../../data/models/product.dart';
import '../../data/providers.dart';
import '../../data/repositories/product_repository.dart';
import '../../data/services/image_service.dart';
import 'barcode_scanner_page.dart';
import 'product_image.dart';

class ProductFormPage extends ConsumerStatefulWidget {
  const ProductFormPage({
    super.key,
    this.existing,
    this.initialBarcode,
    this.initialCategoryId,
  });

  /// null = ثبت کالای جدید، غیر null = ویرایش
  final ProductWithStock? existing;

  /// بارکدی که از اسکن آمده (برای ثبت کالای جدید)
  final String? initialBarcode;

  /// دسته‌ای که از قبل انتخاب شود (برای ثبت کالای جدید)
  final String? initialCategoryId;

  @override
  ConsumerState<ProductFormPage> createState() => _ProductFormPageState();
}

class _ProductFormPageState extends ConsumerState<ProductFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _part;
  late final TextEditingController _car;
  late final TextEditingController _barcode;
  late final TextEditingController _sell;
  late final TextEditingController _buy;
  late final TextEditingController _stock;
  late final ImageService _imageService;
  bool _saving = false;
  bool _saved = false;

  /// piece (عدد) یا meter (متر). بعد از ثبت کالا قابل تغییر نیست.
  String _unit = kUnitPiece;

  /// شناسه دسته؛ رشته خالی یعنی بدون دسته
  String _categoryId = '';

  /// نام فایل عکس فعلی کالا
  String? _imageName;

  /// عکس اصلی کالا قبل از ویرایش
  String? _originalImage;

  /// عکس‌هایی که در همین جلسه گرفته شده و هنوز ذخیره نشده‌اند
  final List<String> _pendingImages = [];

  bool get _isEdit => widget.existing != null;
  bool get _isMeter => _unit == kUnitMeter;

  @override
  void initState() {
    super.initState();
    // ref را اینجا نگه می‌داریم تا در dispose لازم نباشد
    _imageService = ref.read(imageServiceProvider);

    final e = widget.existing?.product;
    _name = TextEditingController(text: e?.name ?? '');
    _part = TextEditingController(text: e?.partNumber ?? '');
    _car = TextEditingController(text: e?.carModel ?? '');
    _barcode = TextEditingController(
        text: e?.barcode ?? widget.initialBarcode ?? '');
    _sell = TextEditingController(text: e == null ? '' : '${e.sellPrice}');
    _buy = TextEditingController();
    _stock = TextEditingController();
    _unit = e?.unit ?? kUnitPiece;
    _categoryId = e?.categoryId ?? widget.initialCategoryId ?? '';
    _imageName = e?.imageName;
    _originalImage = e?.imageName;
    if (e != null) _loadBuyPrice(e.id);
  }

  Future<void> _loadBuyPrice(String id) async {
    final v = await ref.read(productRepositoryProvider).getBuyPrice(id);
    if (mounted && v != null) _buy.text = '$v';
  }

  @override
  void dispose() {
    // اگر ذخیره نشده، عکس‌های تازه‌گرفته‌شده را پاک کن
    if (!_saved) {
      for (final name in _pendingImages) {
        unawaited(_imageService.delete(name));
      }
    }
    for (final c in [_name, _part, _car, _barcode, _sell, _buy, _stock]) {
      c.dispose();
    }
    super.dispose();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// گرفتن عکس از دوربین یا گالری
  Future<void> _pickImage(ImageSource source) async {
    try {
      final name = await _imageService.pickAndSave(source);
      if (name == null || !mounted) return;

      // اگر عکس قبلی هم در همین جلسه گرفته شده بود، همین الان پاکش کن
      final previous = _imageName;
      if (previous != null && _pendingImages.contains(previous)) {
        _pendingImages.remove(previous);
        unawaited(_imageService.delete(previous));
      }

      _pendingImages.add(name);
      setState(() => _imageName = name);
    } catch (e) {
      if (mounted) _toast('خطا در گرفتن عکس: $e');
    }
  }

  void _removeImage() {
    final current = _imageName;
    if (current != null && _pendingImages.contains(current)) {
      _pendingImages.remove(current);
      unawaited(_imageService.delete(current));
    }
    // اگر عکس اصلی کالا بود، بعد از ذخیره پاک می‌شود
    setState(() => _imageName = null);
  }

  /// اسکن بارکد با دوربین و گذاشتن آن در فیلد بارکد
  Future<void> _scanBarcode() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (code == null || !mounted) return;

    final value = normalizeText(code);
    final exists = await ref
        .read(productRepositoryProvider)
        .barcodeExists(value, excludeId: widget.existing?.product.id);
    if (!mounted) return;

    if (exists) {
      _toast('این بارکد قبلاً برای کالای دیگری ثبت شده است');
      return;
    }
    setState(() => _barcode.text = value);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final repo = ref.read(productRepositoryProvider);
    final device = await ref.read(deviceSettingsProvider.future);
    final barcode = normalizeText(_barcode.text);

    if (barcode.isNotEmpty &&
        await repo.barcodeExists(barcode,
            excludeId: widget.existing?.product.id)) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast('این بارکد قبلاً برای کالای دیگری ثبت شده است');
      return;
    }

    final product = Product(
      id: widget.existing?.product.id ?? const Uuid().v4(),
      name: normalizeText(_name.text),
      partNumber: normalizeText(_part.text),
      carModel: normalizeText(_car.text),
      barcode: barcode.isEmpty ? null : barcode,
      imageName: _imageName,
      unit: _unit,
      categoryId: _categoryId.isEmpty ? null : _categoryId,
      sellPrice: parseInt(_sell.text),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      updatedBy: device.deviceId,
    );

    // کالای عددی فقط عدد صحیح، کالای متری اعشاری هم می‌پذیرد
    var stockChange = parseQty(_stock.text);
    if (!_isMeter) stockChange = stockChange.roundToDouble();

    await repo.save(
      product: product,
      buyPrice: parseInt(_buy.text),
      stockChange: stockChange,
    );

    // عکس قدیمی اگر عوض یا حذف شده باشد، پاک می‌شود
    final original = _originalImage;
    if (original != null && original != _imageName) {
      await _imageService.delete(original);
    }
    _saved = true;

    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف کالا'),
        content: const Text('این کالا حذف شود؟'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('انصراف')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;

    final device = await ref.read(deviceSettingsProvider.future);
    await ref
        .read(productRepositoryProvider)
        .softDelete(widget.existing!.product.id, device.deviceId);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Widget _field(
    TextEditingController c,
    String label, {
    bool required = false,
    bool number = false,
    bool decimal = false,
    bool signed = false,
    bool ltr = false,
    String? helper,
    Widget? suffix,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextFormField(
        controller: c,
        textDirection: ltr ? TextDirection.ltr : null,
        keyboardType: number
            ? TextInputType.numberWithOptions(signed: signed, decimal: decimal)
            : TextInputType.text,
        inputFormatters: number
            ? [
                FilteringTextInputFormatter.allow(
                  RegExp(decimal
                      ? r'[0-9۰-۹٠-٩.٫/,\-]'
                      : r'[0-9۰-۹٠-٩,٬\-]'),
                ),
              ]
            : null,
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 3,
          suffixIcon: suffix,
          border: const OutlineInputBorder(),
        ),
        validator: required
            ? (v) => (v == null || v.trim().isEmpty) ? 'این فیلد لازم است' : null
            : null,
      ),
    );
  }

  Widget _imageSection() {
    return Column(
      children: [
        ProductImage(imageName: _imageName, size: 160, borderRadius: 16),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => _pickImage(ImageSource.camera),
              icon: const Icon(Icons.photo_camera),
              label: const Text('دوربین'),
            ),
            OutlinedButton.icon(
              onPressed: () => _pickImage(ImageSource.gallery),
              icon: const Icon(Icons.photo_library),
              label: const Text('گالری'),
            ),
            if (_imageName != null)
              IconButton(
                tooltip: 'حذف عکس',
                onPressed: _removeImage,
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
      ],
    );
  }

  /// انتخاب واحد کالا: عدد یا متر (فقط هنگام ثبت کالای جدید)
  Widget _unitSection() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('واحد فروش', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: kUnitPiece,
                  label: Text('عدد'),
                  icon: Icon(Icons.inventory_2_outlined),
                ),
                ButtonSegment(
                  value: kUnitMeter,
                  label: Text('متر'),
                  icon: Icon(Icons.straighten),
                ),
              ],
              selected: {_unit},
              onSelectionChanged:
                  _isEdit ? null : (s) => setState(() => _unit = s.first),
            ),
          ),
          if (_isEdit)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'واحد کالای ثبت‌شده قابل تغییر نیست.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }

  /// انتخاب دسته‌بندی. رشته خالی یعنی بدون دسته.
  Widget _categoryField() {
    final items = ref.watch(categoriesProvider).value?.items ?? const [];
    final ids = items.map((c) => c.category.id).toSet();
    final value = ids.contains(_categoryId) ? _categoryId : '';

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InputDecorator(
        decoration: const InputDecoration(
          labelText: 'دسته‌بندی',
          border: OutlineInputBorder(),
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            isExpanded: true,
            value: value,
            items: [
              const DropdownMenuItem(value: '', child: Text('بدون دسته')),
              for (final c in items)
                DropdownMenuItem(
                  value: c.category.id,
                  child: Text(c.category.name),
                ),
            ],
            onChanged: (v) => setState(() => _categoryId = v ?? ''),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unitName = unitLabel(_unit);
    final priceSuffix = _isMeter ? 'هر متر' : '';

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'ویرایش کالا' : 'کالای جدید'),
        actions: [
          if (_isEdit)
            IconButton(onPressed: _delete, icon: const Icon(Icons.delete)),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _imageSection(),
            const SizedBox(height: 20),
            _unitSection(),
            _field(_name, 'نام قطعه', required: true),
            _categoryField(),
            _field(_part, 'شماره فنی (Part Number)', ltr: true),
            _field(_car, 'مدل خودرو'),
            _field(
              _barcode,
              'بارکد',
              ltr: true,
              suffix: IconButton(
                tooltip: 'اسکن بارکد',
                icon: const Icon(Icons.qr_code_scanner),
                onPressed: _scanBarcode,
              ),
            ),
            _field(
              _sell,
              'قیمت فروش $priceSuffix (تومان)'.replaceAll('  ', ' '),
              required: true,
              number: true,
            ),
            _field(
              _buy,
              'قیمت خرید $priceSuffix (تومان)'.replaceAll('  ', ' '),
              required: true,
              number: true,
            ),
            _field(
              _stock,
              _isEdit
                  ? 'تغییر موجودی ($unitName)'
                  : 'موجودی اولیه ($unitName)',
              number: true,
              decimal: _isMeter,
              signed: _isEdit,
              helper: _isEdit
                  ? 'موجودی فعلی: ${widget.existing!.stockText}. برای ورود کالا عدد مثبت، برای کاهش عدد منفی (مثلاً -2)'
                  : (_isMeter
                      ? 'می‌توانی اعشاری بنویسی، مثل 12.5 متر'
                      : null),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
  }
}