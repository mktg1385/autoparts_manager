import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/text_utils.dart';
import '../../data/models/customer.dart';
import '../../data/providers.dart';

/// ثبت یا ویرایش مشتری. بعد از ذخیره، Customer را برمی‌گرداند.
class CustomerFormPage extends ConsumerStatefulWidget {
  const CustomerFormPage({super.key, this.existing});

  /// null = مشتری جدید
  final Customer? existing;

  @override
  ConsumerState<CustomerFormPage> createState() => _CustomerFormPageState();
}

class _CustomerFormPageState extends ConsumerState<CustomerFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _note;
  bool _saving = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _phone = TextEditingController(text: e?.phone ?? '');
    _note = TextEditingController(text: e?.note ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final device = await ref.read(deviceSettingsProvider.future);
    final customer = Customer(
      id: widget.existing?.id ?? const Uuid().v4(),
      name: normalizeText(_name.text),
      phone: normalizeText(_phone.text),
      note: _note.text.trim(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      updatedBy: device.deviceId,
    );
    await ref.read(customerRepositoryProvider).upsert(customer);

    ref.invalidate(customersProvider);
    ref.invalidate(customerStatementProvider(customer.id));

    if (!mounted) return;
    Navigator.of(context).pop(customer);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'ویرایش مشتری' : 'مشتری جدید'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: TextFormField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: 'نام (مثلاً باطری‌سازی آقای احمدی)',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'نام را وارد کن'
                    : null,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'شماره تلفن',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: TextFormField(
                controller: _note,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'توضیحات (آدرس و...)',
                  border: OutlineInputBorder(),
                ),
              ),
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