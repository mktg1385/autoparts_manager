import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/format_utils.dart';
import '../../data/models/customer.dart';
import '../../data/providers.dart';
import 'customer_form_page.dart';

/// انتخاب مشتری (باطری‌سازی) برای فاکتور نسیه.
/// مشتری انتخاب‌شده (Customer) به صفحه قبل برگردانده می‌شود.
class CustomerPickerPage extends ConsumerStatefulWidget {
  const CustomerPickerPage({super.key});

  @override
  ConsumerState<CustomerPickerPage> createState() => _CustomerPickerPageState();
}

class _CustomerPickerPageState extends ConsumerState<CustomerPickerPage> {
  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _query = v);
    });
  }

  /// ساخت مشتری جدید و انتخاب فوری آن
  Future<void> _createNew() async {
    final created = await Navigator.of(context).push<Customer>(
      MaterialPageRoute(builder: (_) => const CustomerFormPage()),
    );
    if (created != null && mounted) Navigator.of(context).pop(created);
  }

  @override
  Widget build(BuildContext context) {
    final customers = ref.watch(customersProvider(_query));
    final errorColor = Theme.of(context).colorScheme.error;

    return Scaffold(
      appBar: AppBar(title: const Text('انتخاب مشتری')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _controller,
              onChanged: _onChanged,
              decoration: const InputDecoration(
                hintText: 'جستجو: نام یا تلفن',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(
            child: customers.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('خطا: $e')),
              data: (items) {
                if (items.isEmpty) {
                  return const Center(
                    child: Text('مشتری پیدا نشد. با دکمه پایین مشتری جدید بساز.'),
                  );
                }
                return ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final item = items[i];
                    final c = item.customer;
                    return ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.storefront)),
                      title: Text(c.name),
                      subtitle: c.phone.isEmpty ? null : Text(c.phone),
                      trailing: item.balance > 0
                          ? Text(
                              'بدهی: ${formatMoney(item.balance)}',
                              style: TextStyle(color: errorColor),
                            )
                          : null,
                      onTap: () => Navigator.of(context).pop(c),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createNew,
        icon: const Icon(Icons.add),
        label: const Text('مشتری جدید'),
      ),
    );
  }
}