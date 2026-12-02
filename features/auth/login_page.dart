import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/text_utils.dart';
import '../../data/providers.dart';
import '../../data/repositories/settings_repository.dart';
import 'register_page.dart';

/// صفحه ورود. فقط بعد از «خروج از حساب» دیده می‌شود.
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key, required this.settings});

  final DeviceSettings settings;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  late final TextEditingController _username;
  final _password = TextEditingController();
  bool _hidePassword = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _username = TextEditingController(text: widget.settings.username ?? '');
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_username.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'نام کاربری و رمز را وارد کن');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });

    final ok = await ref.read(settingsRepositoryProvider).login(
          username: normalizeText(_username.text),
          password: _password.text,
        );

    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'نام کاربری یا رمز اشتباه است';
      });
      return;
    }
    ref.invalidate(deviceSettingsProvider);
  }

  /// فراموشی رمز: با کد مغازه رمز جدید ساخته می‌شود
  Future<void> _forgotPassword() async {
    final codeC = TextEditingController();
    final passC = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('رمز را فراموش کردم'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('کد مغازه و رمز جدید را وارد کن.'),
              const SizedBox(height: 12),
              TextField(
                controller: codeC,
                keyboardType: TextInputType.number,
                textDirection: TextDirection.ltr,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9۰-۹٠-٩]')),
                ],
                decoration: const InputDecoration(
                  labelText: 'کد مغازه',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passC,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'رمز جدید',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('انصراف')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تغییر رمز')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    if (passC.text.length < 4) {
      setState(() => _error = 'رمز جدید حداقل ۴ کاراکتر باشد');
      return;
    }

    final done = await ref.read(settingsRepositoryProvider).resetPassword(
          shopCode: normalizeText(codeC.text),
          newPassword: passC.text,
        );
    if (!mounted) return;

    if (done) {
      ref.invalidate(deviceSettingsProvider);
    } else {
      setState(() => _error = 'کد مغازه اشتباه است');
    }
  }

  /// ساخت حساب تازه روی همین گوشی؛ اطلاعات برنامه (کالاها و...) می‌ماند
  Future<void> _newAccount() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ثبت‌نام با حساب جدید'),
        content: const Text(
          'حساب فعلی این گوشی با حساب جدید جایگزین می‌شود. '
          'کالاها، فاکتورها و بقیه اطلاعات برنامه پاک نمی‌شوند.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('انصراف')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('ادامه')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const RegisterPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = widget.settings.deviceName;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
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
                        Icons.lock_outline,
                        size: 40,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    name.isEmpty ? 'ورود' : 'سلام $name',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'برای ادامه وارد حسابت شو',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _username,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: 'نام کاربری',
                      prefixIcon: const Icon(Icons.alternate_email),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _password,
                    obscureText: _hidePassword,
                    onSubmitted: (_) => _busy ? null : _login(),
                    decoration: InputDecoration(
                      labelText: 'رمز',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _hidePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            setState(() => _hidePassword = !_hidePassword),
                      ),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: TextStyle(color: scheme.error),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: _busy ? null : _login,
                    icon: _busy
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.login),
                    label: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('ورود'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _forgotPassword,
                    child: const Text('رمز را فراموش کردم'),
                  ),
                  TextButton(
                    onPressed: _newAccount,
                    child: const Text('ثبت‌نام با حساب جدید'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}