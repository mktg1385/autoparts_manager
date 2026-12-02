import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/format_utils.dart';
import '../../data/providers.dart';
import 'customer_detail_page.dart';
import 'customer_form_page.dart';

/// تب «مشتریان»: لیست باطری‌سازی‌ها با مانده حساب
class CustomersPage extends ConsumerStatefulWidget {
  const CustomersPage({super.key});

  @override
  ConsumerState<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends ConsumerState<CustomersPage> {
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

  Future<void> _add() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CustomerFormPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final customers = ref.watch(customersProvider(_query));
    final errorColor = Theme.of(context).colorScheme.error;

    return Scaffold(
      appBar: AppBar(title: const Text('مشتریان (باطری‌سازی‌ها)')),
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
                    child: Text('مشتری‌ای ثبت نشده. دکمه مشتری جدید را بزن.'),
                  );
                }

                final totalDebt = items
                    .where((i) => i.balance > 0)
                    .fold<int>(0, (sum, i) => sum + i.balance);

                return Column(
                  children: [
                    Card(
                      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            const Icon(Icons.account_balance_wallet_outlined),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('جمع بدهی مشتریان'),
                                  Text(
                                    '${formatMoney(totalDebt)} تومان',
                                    style:
                                        Theme.of(context).textTheme.titleLarge,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final item = items[i];
                          final c = item.customer;

                          Widget trailing;
                          if (item.balance > 0) {
                            trailing = Text(
                              'بدهی: ${formatMoney(item.balance)}',
                              style: TextStyle(
                                color: errorColor,
                                fontWeight: FontWeight.bold,
                              ),
                            );
                          } else if (item.balance < 0) {
                            trailing = Text(
                              'بستانکار: ${formatMoney(-item.balance)}',
                            );
                          } else {
                            trailing = const Text('تسویه');
                          }

                          return ListTile(
                            leading: const CircleAvatar(
                              child: Icon(Icons.storefront),
                            ),
                            title: Text(c.name),
                            subtitle: c.phone.isEmpty ? null : Text(c.phone),
                            trailing: trailing,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    CustomerDetailPage(customerId: c.id),
                              ),
                            ),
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('مشتری جدید'),
      ),
    );
  }
}