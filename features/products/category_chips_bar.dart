import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/product_filter.dart';
import '../../data/providers.dart';

/// نوار افقی دسته‌بندی برای فیلتر سریع کالاها.
/// selectedId: null = همه، ProductFilter.noCategory = بدون دسته، یا شناسه دسته.
class CategoryChipsBar extends ConsumerWidget {
  const CategoryChipsBar({
    super.key,
    required this.selectedId,
    required this.onSelected,
  });

  final String? selectedId;
  final ValueChanged<String?> onSelected;

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(categoriesProvider).value;
    if (summary == null) return const SizedBox(height: 44);

    final chips = <Widget>[
      _chip('همه (${summary.total})', selectedId == null,
          () => onSelected(null)),
    ];

    for (final c in summary.items) {
      final id = c.category.id;
      if (c.count == 0 && selectedId != id) continue;
      chips.add(_chip(
        '${c.category.name} (${c.count})',
        selectedId == id,
        () => onSelected(id),
      ));
    }

    if (summary.uncategorized > 0 || selectedId == ProductFilter.noCategory) {
      chips.add(_chip(
        'بدون دسته (${summary.uncategorized})',
        selectedId == ProductFilter.noCategory,
        () => onSelected(ProductFilter.noCategory),
      ));
    }

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: chips,
      ),
    );
  }
}