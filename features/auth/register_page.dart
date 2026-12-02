import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/text_utils.dart';
import '../../data/providers.dart';
import '../../data/repositories/settings_repository.dart';

/// فرم ثبت‌نام اولیه: نام، نام کاربری، رمز، تلفن، نقش و کدها.
/// بعد از ثبت، حساب ذخیره می‌شود و دیگر ورود لازم نیست.
class RegisterPage extends ConsumerStatefulWidget {
  const RegisterPage({super.key, this.initial});

  /// اگر گوشی قبلاً نقش گرفته باشد، نام و نقش قبلی در فرم پر می‌شود
  final DeviceSettings? initial;

  @override
  ConsumerState<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends ConsumerState<RegisterPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _username;
  late final TextEditingController _phone;
  late final TextEditingController _password;
  late final TextEditingController _shopCode;
  late final TextEditingController _adminCode;

  DeviceRole _role = DeviceRole.seller;
  bool _hidePassword = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    _name = TextEditingController(text: i?.deviceName ?? '');
    _username = TextEditingController(text: i?.username ?? '');
    _phone = TextEditingController(text: i?.phone ?? '');
    _password = TextEditingController();
    _shopCode = TextEditingController(text: i?.shopCode ?? '');
    _adminCode = TextEditingController(text: i?.adminCode ?? '');
    _role = i?.role ?? DeviceRole.seller;
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _username,
      _phone,
      _password,
      _shopCode,
      _adminCode,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---- اعتبارسنجی (ساده و بدون سخت‌گیری) ----

  String? _validateName(String? v) =>
      (v == null || v.trim().isEmpty) ? 'نام را وارد کن' : null;

  String? _validateUsername(String? v) {
    final s = normalizeText(v ?? '');
    if (!RegExp(r'^[A-Za-z0-9_.]{3,20}$').hasMatch(s)) {
      return '۳ تا ۲۰ حرف انگلیسی، عدد یا _ (بدون فاصله)';
    }
    return null;
  }

  String? _validatePhone(String? v) {
    final s = normalizeText(v ?? '');
    if (!RegExp(r'^\d{10,11}$').hasMatch(s)) {
      return 'شماره تماس را درست وارد کن';
    }
    return null;
  }

  String? _validatePassword(String? v) =>
      (v == null || v.length < 4) ? 'رمز حداقل ۴ کاراکتر باشد' : null;

  String? _validateCode(String? v) {
    final s = normalizeText(v ?? '');
    if (!RegExp(r'^\d{4,8}$').hasMatch(s)) return 'یک عدد ۴ تا ۸ رقمی بنویس';
    return null;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    await ref.read(settingsRepositoryProvider).registerAccount(
          displayName: _name.text.trim(),
          username: normalizeText(_username.text),
          password: _password.text,
          phone: normalizeText(_phone.text),
          role: _role,
          shopCode: normalizeText(_shopCode.text),
          adminCode: normalizeText(_adminCode.text),
        );
    ref.invalidate(deviceSettingsProvider);

    if (!mounted) return;
    // اگر این صفحه از «ثبت‌نام با حساب جدید» باز شده باشد، بسته می‌شود
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required String? Function(String?) validator,
    TextInputType? keyboard,
    bool ltr = false,
    bool digitsOnly = false,
    Widget? suffix,
    bool obscure = false,
    String? helper,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextFormField(
        controller: controller,
        validator: validator,
        keyboardType: keyboard,
        obscureText: obscure,
        textDirection: ltr ? TextDirection.ltr : null,
        inputFormatters: digitsOnly
            ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9۰-۹٠-٩]'))]
            : null,
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 3,
          prefixIcon: Icon(icon),
          suffixIcon: suffix,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isAdmin = _role == DeviceRole.admin;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.build_circle_outlined,
                          size: 44,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'خوش آمدی',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'یک بار مشخصاتت را وارد کن؛ بعد از آن دیگر ورود لازم نیست',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 24),
                    Text('نقش', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    SegmentedButton<DeviceRole>(
                      segments: const [
                        ButtonSegment(
                          value: DeviceRole.admin,
                          label: Text('ادمین'),
                          icon: Icon(Icons.admin_panel_settings_outlined),
                        ),
                        ButtonSegment(
                          value: DeviceRole.seller,
                          label: Text('فروشنده'),
                          icon: Icon(Icons.point_of_sale),
                        ),
                      ],
                      selected: {_role},
                      onSelectionChanged: (s) =>
                          setState(() => _role = s.first),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      isAdmin
                          ? 'دسترسی کامل: ثبت کالا، قیمت خرید، سود و زیان'
                          : 'جستجو، قیمت فروش، فاکتور و برگشتی',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 20),
                    _field(
                      controller: _name,
                      label: 'نام و نام خانوادگی',
                      icon: Icons.person_outline,
                      validator: _validateName,
                    ),
                    _field(
                      controller: _username,
                      label: 'نام کاربری (انگلیسی)',
                      icon: Icons.alternate_email,
                      validator: _validateUsername,
                      ltr: true,
                    ),
                    _field(
                      controller: _phone,
                      label: 'شماره تماس',
                      icon: Icons.phone_outlined,
                      validator: _validatePhone,
                      keyboard: TextInputType.phone,
                      ltr: true,
                      digitsOnly: true,
                    ),
                    _field(
                      controller: _password,
                      label: 'رمز',
                      icon: Icons.lock_outline,
                      validator: _validatePassword,
                      obscure: _hidePassword,
                      suffix: IconButton(
                        icon: Icon(
                          _hidePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            setState(() => _hidePassword = !_hidePassword),
                      ),
                    ),
                    _field(
                      controller: _shopCode,
                      label: 'کد مغازه',
                      icon: Icons.storefront_outlined,
                      validator: _validateCode,
                      keyboard: TextInputType.number,
                      ltr: true,
                      digitsOnly: true,
                      helper:
                          'یک عدد ۴ تا ۸ رقمی که روی هر سه گوشی باید یکسان باشد. '
                          'اگر این اولین گوشی است خودت یک عدد انتخاب کن و روی بقیه همان را بزن.',
                    ),
                    if (isAdmin)
                      _field(
                        controller: _adminCode,
                        label: 'کد ادمین',
                        icon: Icons.verified_user_outlined,
                        validator: _validateCode,
                        keyboard: TextInputType.number,
                        ltr: true,
                        digitsOnly: true,
                        helper:
                            'فقط ادمین‌ها. روی گوشی تو و برادرت باید یکسان باشد. '
                            'قیمت خرید فقط به گوشی‌هایی که این کد را دارند می‌رسد.',
                      ),
                    const SizedBox(height: 4),
                    FilledButton.icon(
                      onPressed: _saving ? null : _submit,
                      icon: _saving
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('ثبت و ورود'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}