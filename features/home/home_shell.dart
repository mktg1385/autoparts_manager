import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../data/repositories/settings_repository.dart';
import '../../data/sync/auto_sync.dart';
import '../../data/sync/background_sync.dart';
import '../../data/sync/sync_server.dart';
import '../customers/customers_page.dart';
import '../invoices/invoices_page.dart';
import '../products/products_page.dart';
import '../settings/settings_page.dart';
import '../sync/sync_page.dart';
import 'auto_sync_bar.dart';

/// قاب اصلی برنامه با نوار پایین:
/// کالاها، فاکتورها، مشتریان، همگام‌سازی، تنظیمات
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell>
    with WidgetsBindingObserver {
  int _index = 0;
  late final SyncServer _server;
  late final AutoSyncService _auto;

  /// برنامه روی صفحه است؟
  bool _foreground = true;

  /// سرویس پس‌زمینه روشن است (و سرور داخل آن اجرا می‌شود)؟
  bool _serviceOn = false;

  bool _modeBusy = false;
  bool _modeAgain = false;
  Timer? _refreshDebounce;

  static const List<Widget> _pages = [
    ProductsPage(),
    InvoicesPage(),
    CustomersPage(),
    SyncPage(),
    SettingsPage(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _server = ref.read(syncServerProvider);
    _auto = ref.read(autoSyncProvider);
    BackgroundSync.listen(_onTaskData);
    unawaited(_auto.start());
    unawaited(_applyMode());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshDebounce?.cancel();
    BackgroundSync.unlisten(_onTaskData);
    _auto.pause();
    _server.stop();
    // اگر کاربر از حساب خارج شده، سرویس همین حالا متوجه می‌شود و خودش را می‌بندد
    BackgroundSync.reload();
    super.dispose();
  }

  /// تصمیم می‌گیرد سرور کجا اجرا شود:
  /// سرویس پس‌زمینه روشن ← سرور داخل سرویس (UI سرور بالا نمی‌آورد)
  /// وگرنه ← سرور خود برنامه، فقط وقتی برنامه باز است.
  Future<void> _applyMode() async {
    if (_modeBusy) {
      _modeAgain = true;
      return;
    }
    _modeBusy = true;
    try {
      do {
        _modeAgain = false;
        if (!mounted) return;
        final d = await ref.read(deviceSettingsProvider.future);
        if (!mounted) return;
        final on = await BackgroundSync.apply(d, allowStart: _foreground);
        if (!mounted) return;
        _serviceOn = on;
        if (on) {
          await _server.stop();
        } else if (_foreground) {
          await _server.start();
        }
      } while (_modeAgain);
    } catch (_) {
      // خطای غیرمنتظره: حداقل سرور خود برنامه روشن بماند
      if (mounted && _foreground) await _server.start();
    } finally {
      _modeBusy = false;
    }
  }

  /// پیام از سرویس پس‌زمینه: داده‌ها از گوشی دیگر رسیده‌اند
  void _onTaskData(Object data) {
    if (data is! Map || data['type'] != 'changed') return;
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 600), () {
      if (mounted) ref.read(refreshAllDataProvider)();
    });
  }

  /// وقتی برنامه باز است همگام‌سازی خودکار روشن است و در پس‌زمینه خاموش.
  /// سرور فقط وقتی خاموش می‌شود که سرویس پس‌زمینه کار آن را انجام نمی‌دهد.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      unawaited(_auto.start());
      unawaited(_applyMode());
    } else if (state == AppLifecycleState.paused) {
      _foreground = false;
      _auto.pause();
      if (!_serviceOn) unawaited(_server.stop());
    }
  }

  @override
  Widget build(BuildContext context) {
    // با تغییر تنظیمات پس‌زمینه (روشن/خاموش، ساعت کاری) سرویس هماهنگ می‌شود
    ref.listen<AsyncValue<DeviceSettings>>(deviceSettingsProvider,
        (prev, next) {
      final n = next.value;
      if (n == null) return;
      final p = prev?.value;
      if (p == null ||
          p.backgroundSync != n.backgroundSync ||
          p.loggedIn != n.loggedIn ||
          p.workFrom != n.workFrom ||
          p.workTo != n.workTo) {
        unawaited(_applyMode());
        BackgroundSync.reload();
      }
    });

    return Scaffold(
      // IndexedStack حالت هر صفحه (مثل متن جستجو) را نگه می‌دارد.
      // HeroMode تضمین می‌کند فقط دکمه شناور تب فعال در انیمیشن‌های
      // انتقال صفحه شرکت کند و خطای «چند Hero با یک برچسب» پیش نیاید.
      body: Column(
        children: [
          Expanded(
            child: IndexedStack(
              index: _index,
              children: [
                for (var i = 0; i < _pages.length; i++)
                  HeroMode(enabled: i == _index, child: _pages[i]),
              ],
            ),
          ),
          const AutoSyncBar(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'کالاها',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'فاکتورها',
          ),
          NavigationDestination(
            icon: Icon(Icons.storefront_outlined),
            selectedIcon: Icon(Icons.storefront),
            label: 'مشتریان',
          ),
          NavigationDestination(
            icon: Icon(Icons.sync_outlined),
            selectedIcon: Icon(Icons.sync),
            label: 'همگام‌سازی',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'تنظیمات',
          ),
        ],
      ),
    );
  }
}