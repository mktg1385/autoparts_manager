import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/category_icons.dart';
import '../../data/models/category.dart';
import '../../data/providers.dart';

/// مدیریت دسته‌بندی‌ها (فقط ادمین): افزودن، تغییر نام و حذف
class CategoriesPage extends ConsumerWidget {
  const CategoriesPage({super.key});

  void _toast(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// پنجره گرفتن نام. نام واردشده یا null (در صورت انصراف) را برمی‌گرداند.
  Future<String?> _askName(
    BuildContext context, {
    required String title,
    String initial = '',
  }) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'نام دسته',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => Navigator.pop(ctx, c.text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('ذخیره'),
          ),
        ],
      ),
    );
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final name = await _askName(context, title: 'دسته جدید');
    if (name == null || !context.mounted) return;

    try {
      final device = await ref.read(deviceSettingsProvider.future);
      await ref.read(categoryRepositoryProvider).add(name, device.deviceId);
      ref.invalidate(categoriesProvider);
    } on StateError catch (e) {
      if (context.mounted) _toast(context, e.message);
    }
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    Category category,
  ) async {
    final name = await _askName(
      context,
      title: 'تغییر نام دسته',
      initial: category.name,
    );
    if (name == null || !context.mounted) return;

    try {
      final device = await ref.read(deviceSettingsProvider.future);
      await ref
          .read(categoryRepositoryProvider)
          .rename(category.id, name, device.deviceId);
      ref.invalidate(categoriesProvider);
    } on StateError catch (e) {
      if (context.mounted) _toast(context, e.message);
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    CategoryWithCount item,
  ) async {
    final extra = item.count > 0
        ? '\n${item.count} کالای این دسته «بدون دسته» می‌شوند.'
        : '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف دسته'),
        content: Text('دسته «${item.category.name}» حذف شود؟$extra'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    final device = await ref.read(deviceSettingsProvider.future);
    await ref
        .read(categoryRepositoryProvider)
        .delete(item.category.id, device.deviceId);
    ref.invalidate(categoriesProvider);
    ref.invalidate(productsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(categoriesProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('دسته‌بندی‌ها')),
      body: summary.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('خطا: $e')),
        data: (s) {
          if (s.items.isEmpty) {
            return const Center(
              child: Text('دسته‌ای نیست. با دکمه پایین یکی بساز.'),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.only(bottom: 88),
            itemCount: s.items.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final item = s.items[i];
              return ListTile(
                leading: CircleAvatar(
                  child: Icon(categoryIcon(item.category.id)),
                ),
                title: Text(item.category.name),
                subtitle: Text('${item.count} کالا'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'تغییر نام',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _rename(context, ref, item.category),
                    ),
                    IconButton(
                      tooltip: 'حذف',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(context, ref, item),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(context, ref),
        icon: const Icon(Icons.add),
        label: const Text('دسته جدید'),
      ),
    );
  }
}