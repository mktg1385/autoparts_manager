import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/providers.dart';
import 'data/sync/background_sync.dart';
import 'features/auth/login_page.dart';
import 'features/auth/register_page.dart';
import 'features/home/home_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // آماده‌سازی ارتباط بین برنامه و سرویس پس‌زمینه‌ی همگام‌سازی
  BackgroundSync.init();
  runApp(const ProviderScope(child: MyApp()));
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'مدیریت لوازم یدکی',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      // راست‌چین کردن کل برنامه
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: const AppGate(),
    );
  }
}

/// دروازه برنامه:
/// ثبت‌نام نشده ← فرم ثبت‌نام، خارج‌شده ← صفحه ورود، وگرنه قاب اصلی.
/// بعد از ورود، وضعیت ذخیره می‌ماند و دفعات بعد مستقیم وارد برنامه می‌شود.
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(deviceSettingsProvider);
    return settings.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(body: Center(child: Text('خطا: $e'))),
      data: (s) {
        if (!s.hasAccount) return RegisterPage(initial: s);
        if (!s.loggedIn) return LoginPage(settings: s);
        return const HomeShell();
      },
    );
  }
}