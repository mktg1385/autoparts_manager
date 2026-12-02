import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/units.dart';
import '../../data/models/product_filter.dart';
import '../../data/providers.dart';

/// برگه فیلتر پیشرفته: موجودی، واحد، مدل خودرو و مرتب‌سازی.
/// فیلتر جدید (ProductFilter) را برمی‌گرداند. جستجو و دسته را دست نمی‌زند.
class ProductFilterSheet extends ConsumerStatefulWidget {
  const ProductFilterSheet({super.key, required this.initial});

  final ProductFilter initial;

  @override
  ConsumerState<ProductFilterSheet> createState() => _ProductFilterSheetState();
}

class _ProductFilterSheetState extends ConsumerState<ProductFilterSheet> {
  late StockFilter _stock;
  String? _unit;
  String? _carModel;
  late ProductSort _sort;

  @override
  void initState() {
    super.initState();
    _stock = widget.initial.stock;
    _unit = widget.initial.unit;
    _carModel = widget.initial.carModel;
    _sort = widget.initial.sort;
  }

  void _reset() {
    setState(() {
      _stock = StockFilter.all;
      _unit = null;
      _carModel = null;
      _sort = ProductSort.name;
    });
  }

  Future<void> _pickCarModel() async {
    final models = await ref.read(carModelsProvider.future);
    if (!mounted) return;

    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => _CarModelDialog(models: models, selected: _carModel),
    );
    if (picked == null) return;
    setState(() => _carModel = picked.isEmpty ? null : picked);
  }

  @override
  Widget build(BuildContext context) {
    final titleStyle = Theme.of(context).textTheme.titleSmall;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'فیلتر و مرتب‌سازی',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton(onPressed: _reset, child: const Text('پاک کردن')),
              ],
            ),
            const SizedBox(height: 12),

            // موجودی
            Text('موجودی', style: titleStyle),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<StockFilter>(
                segments: [
                  for (final s in StockFilter.values)
                    ButtonSegment(value: s, label: Text(s.label)),
                ],
                selected: {_stock},
                onSelectionChanged: (v) => setState(() => _stock = v.first),
              ),
            ),
            const SizedBox(height: 16),

            // واحد
            Text('واحد', style: titleStyle),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'all', label: Text('همه')),
                  ButtonSegment(value: kUnitPiece, label: Text('عدد')),
                  ButtonSegment(value: kUnitMeter, label: Text('متر')),
                ],
                selected: {_unit ?? 'all'},
                onSelectionChanged: (v) => setState(
                  () => _unit = v.first == 'all' ? null : v.first,
                ),
              ),
            ),
            const SizedBox(height: 16),

            // مدل خودرو
            Text('مدل خودرو', style: titleStyle),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _pickCarModel,
              icon: const Icon(Icons.directions_car_outlined),
              label: Text(_carModel ?? 'همه مدل‌ها'),
            ),
            const SizedBox(height: 16),

            // مرتب‌سازی
            Text('مرتب‌سازی', style: titleStyle),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final s in ProductSort.values)
                  ChoiceChip(
                    label: Text(s.label),
                    selected: _sort == s,
                    onSelected: (_) => setState(() => _sort = s),
                  ),
              ],
            ),
            const SizedBox(height: 20),

            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(
                  widget.initial.copyWith(
                    stock: _stock,
                    unit: _unit,
                    carModel: _carModel,
                    sort: _sort,
                  ),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text('نمایش نتایج'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// انتخاب مدل خودرو از بین مدل‌های ثبت‌شده، با جستجو.
/// رشته خالی یعنی «همه مدل‌ها».
class _CarModelDialog extends StatefulWidget {
  const _CarModelDialog({required this.models, required this.selected});

  final List<String> models;
  final String? selected;

  @override
  State<_CarModelDialog> createState() => _CarModelDialogState();
}

class _CarModelDialogState extends State<_CarModelDialog> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final shown = widget.models
        .where((m) => m.toLowerCase().contains(_search.toLowerCase()))
        .toList();

    return AlertDialog(
      title: const Text('انتخاب مدل خودرو'),
      content: SizedBox(
        width: double.maxFinite,
        height: 380,
        child: Column(
          children: [
            TextField(
              onChanged: (v) => setState(() => _search = v.trim()),
              decoration: const InputDecoration(
                hintText: 'جستجو',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: widget.models.isEmpty
                  ? const Center(
                      child: Text('هنوز مدل خودرویی روی کالاها ثبت نشده'),
                    )
                  : ListView(
                      children: [
                        ListTile(
                          dense: true,
                          title: const Text('همه مدل‌ها'),
                          selected: widget.selected == null,
                          onTap: () => Navigator.pop(context, ''),
                        ),
                        for (final m in shown)
                          ListTile(
                            dense: true,
                            title: Text(m),
                            selected: widget.selected == m,
                            onTap: () => Navigator.pop(context, m),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('انصراف'),
        ),
      ],
    );
  }
}