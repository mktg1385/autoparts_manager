import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/format_utils.dart';
import '../../data/models/product_filter.dart';
import '../../data/providers.dart';
import '../../data/repositories/product_repository.dart';
import '../products/category_chips_bar.dart';
import '../products/product_image.dart';

/// انتخاب یک کالا برای افزودن به فاکتور.
/// کالای انتخاب‌شده (ProductWithStock) به صفحه قبل برگردانده می‌شود.
class ProductPickerPage extends ConsumerStatefulWidget {
  const ProductPickerPage({super.key});

  @override
  ConsumerState<ProductPickerPage> createState() => _ProductPickerPageState();
}

class _ProductPickerPageState extends ConsumerState<ProductPickerPage> {
  final _controller = TextEditingController();
  Timer? _debounce;
  ProductFilter _filter = const ProductFilter();

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _filter = _filter.copyWith(query: v));
    });
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsProvider(_filter));
    final summary = ref.watch(categoriesProvider).value;

    return Scaffold(
      appBar: AppBar(title: const Text('انتخاب کالا')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              controller: _controller,
              onChanged: _onChanged,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'جستجو: نام، شماره فنی، بارکد، مدل خودرو',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          CategoryChipsBar(
            selectedId: _filter.categoryId,
            onSelected: (id) =>
                setState(() => _filter = _filter.copyWith(categoryId: id)),
          ),
          Expanded(
            child: products.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('خطا: $e')),
              data: (items) {
                if (items.isEmpty) {
                  return const Center(child: Text('کالایی پیدا نشد'));
                }
                return ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final item = items[i];
                    final p = item.product;
                    final sub = [
                      summary?.nameOf(p.categoryId) ?? '',
                      p.partNumber,
                      p.carModel,
                    ].where((s) => s.isNotEmpty).join(' • ');
                    return ListTile(
                      leading: ProductImage(imageName: p.imageName),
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
                                  ? Theme.of(context).colorScheme.error
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      onTap: () => Navigator.of(context).pop(item),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}