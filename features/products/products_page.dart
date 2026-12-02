import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/category_icons.dart';
import '../../core/utils/format_utils.dart';
import '../../core/utils/text_utils.dart';
import '../../core/utils/units.dart';
import '../../data/models/product_filter.dart';
import '../../data/providers.dart';
import '../../data/repositories/product_repository.dart';
import 'barcode_scanner_page.dart';
import 'categories_page.dart';
import 'category_chips_bar.dart';
import 'product_filter_sheet.dart';
import 'product_form_page.dart';
import 'product_image.dart';

/// نتیجه انتخاب دسته در پنجره انتقال گروهی (id خالی = بدون دسته)
class _CategoryChoice {
  const _CategoryChoice(this.id);
  final String? id;
}

class ProductsPage extends ConsumerStatefulWidget {
  const ProductsPage({super.key});

  @override
  ConsumerState<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends ConsumerState<ProductsPage> {
  final _controller = TextEditingController();
  Timer? _debounce;
  ProductFilter _filter = const ProductFilter();

  /// کالاهای انتخاب‌شده در حالت انتخاب گروهی (فقط ادمین)
  final Set<String> _selected = {};

  /// کالاهای نمایش‌داده‌شده فعلی، برای «انتخاب همه»
  List<ProductWithStock> _visible = const [];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // تاخیر ۳۰۰ میلی‌ثانیه‌ای تا با هر حرف کوئری اجرا نشود
  void _onChanged(String v) {
    setState(() {}); // برای نمایش یا پنهان شدن دکمه پاک کردن
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _filter = _filter.copyWith(query: v));
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _controller.clear();
    setState(() => _filter = _filter.copyWith(query: ''));
  }

  void _toggle(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  Future<void> _openFilters() async {
    final result = await showModalBottomSheet<ProductFilter>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ProductFilterSheet(initial: _filter),
    );
    if (result != null && mounted) setState(() => _filter = result);
  }

  Future<void> _openForm(
      {ProductWithStock? existing, String? barcode}) async {
    // اگر یک دسته انتخاب است، کالای جدید در همان دسته ساخته می‌شود
    final cat = _filter.categoryId;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProductFormPage(
          existing: existing,
          initialBarcode: barcode,
          initialCategoryId:
              (cat == null || cat == ProductFilter.noCategory) ? null : cat,
        ),
      ),
    );
    if (changed == true) {
      ref.invalidate(productsProvider);
      ref.invalidate(categoriesProvider);
      ref.invalidate(carModelsProvider);
    }
  }

  /// اسکن بارکد برای استعلام سریع یا ثبت کالای جدید
  Future<void> _scanLookup() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (code == null || !mounted) return;

    final barcode = normalizeText(code);
    final found =
        await ref.read(productRepositoryProvider).findByBarcode(barcode);
    if (!mounted) return;

    if (found != null) {
      await _showProductSheet(found);
      return;
    }

    final isAdmin = ref.read(deviceSettingsProvider).value?.isAdmin ?? false;
    if (!isAdmin) {
      _toast('کالایی با بارکد $barcode ثبت نشده است');
      return;
    }

    final create = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('کالا ثبت نشده'),
        content: Text('بارکد $barcode هنوز ثبت نشده. کالای جدید ثبت شود؟'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('انصراف')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('ثبت کالا')),
        ],
      ),
    );
    if (create == true && mounted) await _openForm(barcode: barcode);
  }

  /// برگه اطلاعات کالا (با اسکن یا با لمس در گوشی فروشنده)
  Future<void> _showProductSheet(ProductWithStock item) async {
    final isAdmin = ref.read(deviceSettingsProvider).value?.isAdmin ?? false;
    // قیمت خرید فقط روی گوشی ادمین خوانده می‌شود
    final buy = isAdmin
        ? await ref.read(productRepositoryProvider).getBuyPrice(item.product.id)
        : null;
    final summary = await ref.read(categoriesProvider.future);
    if (!mounted) return;

    final p = item.product;
    final per = p.isMeter ? ' / متر' : '';
    final catName = summary.nameOf(p.categoryId);

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (p.imageName != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ProductImage(
                      imageName: p.imageName, size: 200, borderRadius: 16),
                ),
              ),
            Text(p.name, style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (catName != null) Text('دسته: $catName'),
            if (p.partNumber.isNotEmpty) Text('شماره فنی: ${p.partNumber}'),
            if (p.carModel.isNotEmpty) Text('مدل خودرو: ${p.carModel}'),
            const SizedBox(height: 12),
            Text('قیمت فروش: ${formatMoney(p.sellPrice)} تومان$per',
                style: Theme.of(ctx).textTheme.titleMedium),
            Text('موجودی: ${item.stockText}'),
            if (isAdmin && buy != null)
              Text('قیمت خرید: ${formatMoney(buy)} تومان$per'),
            if (isAdmin) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  _openForm(existing: item);
                },
                child: const Text('ویرایش'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// انتقال کالاهای انتخاب‌شده به یک دسته
  Future<void> _assignCategory() async {
    final summary = await ref.read(categoriesProvider.future);
    if (!mounted) return;

    final choice = await showModalBottomSheet<_CategoryChoice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'انتقال ${_selected.length} کالا به دسته:',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.label_off_outlined),
              title: const Text('بدون دسته'),
              onTap: () => Navigator.pop(ctx, const _CategoryChoice(null)),
            ),
            for (final c in summary.items)
              ListTile(
                leading: Icon(categoryIcon(c.category.id)),
                title: Text(c.category.name),
                onTap: () =>
                    Navigator.pop(ctx, _CategoryChoice(c.category.id)),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;

    final device = await ref.read(deviceSettingsProvider.future);
    final count = _selected.length;
    await ref
        .read(productRepositoryProvider)
        .setCategory(_selected.toList(), choice.id, device.deviceId);

    ref.invalidate(productsProvider);
    ref.invalidate(categoriesProvider);
    if (!mounted) return;
    setState(_selected.clear);
    _toast('$count کالا منتقل شد');
  }

  Future<void> _manageCategories() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CategoriesPage()),
    );
    ref.invalidate(categoriesProvider);
    ref.invalidate(productsProvider);
  }

  PreferredSizeWidget _appBar(bool isAdmin) {
    if (_selected.isNotEmpty) {
      return AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => setState(_selected.clear),
        ),
        title: Text('${_selected.length} انتخاب شده'),
        actions: [
          IconButton(
            tooltip: 'انتخاب همه',
            icon: const Icon(Icons.select_all),
            onPressed: () => setState(() {
              _selected
                ..clear()
                ..addAll(_visible.map((e) => e.product.id));
            }),
          ),
          IconButton(
            tooltip: 'انتقال به دسته',
            icon: const Icon(Icons.drive_file_move_outlined),
            onPressed: _assignCategory,
          ),
        ],
      );
    }

    return AppBar(
      title: Text(isAdmin ? 'کالاها (ادمین)' : 'کالاها'),
      actions: [
        IconButton(
          tooltip: 'اسکن بارکد',
          icon: const Icon(Icons.qr_code_scanner),
          onPressed: _scanLookup,
        ),
        if (isAdmin)
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'categories') _manageCategories();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'categories',
                child: Text('مدیریت دسته‌بندی‌ها'),
              ),
            ],
          ),
      ],
    );
  }

  /// برچسب‌های قابل حذف برای فیلترهای پیشرفته فعال
  List<Widget> _activeChips() {
    final chips = <Widget>[];

    if (_filter.stock != StockFilter.all) {
      chips.add(InputChip(
        label: Text(_filter.stock.label),
        onDeleted: () =>
            setState(() => _filter = _filter.copyWith(stock: StockFilter.all)),
      ));
    }
    if (_filter.unit != null) {
      chips.add(InputChip(
        label: Text('واحد: ${unitLabel(_filter.unit!)}'),
        onDeleted: () => setState(() => _filter = _filter.copyWith(unit: null)),
      ));
    }
    if (_filter.carModel != null) {
      chips.add(InputChip(
        label: Text(_filter.carModel!),
        onDeleted: () =>
            setState(() => _filter = _filter.copyWith(carModel: null)),
      ));
    }
    if (_filter.sort != ProductSort.name) {
      chips.add(InputChip(
        label: Text('مرتب: ${_filter.sort.label}'),
        onDeleted: () =>
            setState(() => _filter = _filter.copyWith(sort: ProductSort.name)),
      ));
    }
    return chips;
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = ref.watch(deviceSettingsProvider).value?.isAdmin ?? false;
    final products = ref.watch(productsProvider(_filter));
    final summary = ref.watch(categoriesProvider).value;
    final selecting = _selected.isNotEmpty;
    final activeChips = _activeChips();

    return PopScope(
      // دکمه برگشت اول حالت انتخاب را می‌بندد
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selected.clear);
      },
      child: Scaffold(
        appBar: _appBar(isAdmin),
        body: Column(
          children: [
            // جستجو و دکمه فیلتر
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      onChanged: _onChanged,
                      decoration: InputDecoration(
                        hintText: 'جستجو: نام، شماره فنی، بارکد، مدل خودرو',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _controller.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: _clearSearch,
                              ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'فیلتر و مرتب‌سازی',
                    onPressed: _openFilters,
                    icon: Badge(
                      isLabelVisible: _filter.advancedCount > 0,
                      label: Text('${_filter.advancedCount}'),
                      child: const Icon(Icons.tune),
                    ),
                  ),
                ],
              ),
            ),

            // نوار دسته‌بندی
            CategoryChipsBar(
              selectedId: _filter.categoryId,
              onSelected: (id) =>
                  setState(() => _filter = _filter.copyWith(categoryId: id)),
            ),

            // فیلترهای فعال
            if (activeChips.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(spacing: 8, children: activeChips),
                ),
              ),

            Expanded(
              child: products.when(
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('خطا: $e')),
                data: (items) {
                  _visible = items;

                  if (items.isEmpty) {
                    return const Center(child: Text('کالایی پیدا نشد'));
                  }
                  final limited = items.length >= ProductRepository.listLimit;

                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            limited
                                ? 'فقط ${items.length} مورد اول نمایش داده شد؛ جستجو یا فیلتر کن'
                                : '${items.length} کالا',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ),
                      Expanded(
                        child: ListView.separated(
                          itemCount: items.length,
                          separatorBuilder: (_, __) =>
                              const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final item = items[i];
                            final p = item.product;
                            final selected = _selected.contains(p.id);
                            final sub = [
                              summary?.nameOf(p.categoryId) ?? '',
                              p.partNumber,
                              p.carModel,
                            ].where((s) => s.isNotEmpty).join(' • ');

                            return ListTile(
                              selected: selected,
                              leading: selected
                                  ? const CircleAvatar(
                                      child: Icon(Icons.check),
                                    )
                                  : ProductImage(imageName: p.imageName),
                              title: Text(p.name),
                              subtitle: sub.isEmpty ? null : Text(sub),
                              trailing: Column(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${formatMoney(p.sellPrice)} تومان${p.isMeter ? ' / متر' : ''}',
                                  ),
                                  Text(
                                    'موجودی: ${item.stockText}',
                                    style: TextStyle(
                                      color: item.stock <= 0
                                          ? Theme.of(context)
                                              .colorScheme
                                              .error
                                          : null,
                                    ),
                                  ),
                                ],
                              ),
                              onTap: () {
                                if (selecting) {
                                  _toggle(p.id);
                                } else if (isAdmin) {
                                  _openForm(existing: item);
                                } else {
                                  _showProductSheet(item);
                                }
                              },
                              // نگه داشتن انگشت: شروع انتخاب گروهی (ادمین)
                              onLongPress:
                                  isAdmin ? () => _toggle(p.id) : null,
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
        floatingActionButton: (isAdmin && !selecting)
            ? FloatingActionButton(
                onPressed: () => _openForm(),
                child: const Icon(Icons.add),
              )
            : null,
      ),
    );
  }
}