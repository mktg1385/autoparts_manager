import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../db/app_database.dart';
import '../repositories/settings_repository.dart';
import 'sync_apply.dart';
import 'sync_server.dart';
import 'sync_service.dart';
import 'sync_store.dart';
import 'sync_version.dart';

/// نقطه ورود سرویس پس‌زمینه. داخل ایزوله‌ی جداگانه‌ی سرویس اجرا می‌شود
/// و حتی وقتی برنامه از لیست اخیر پاک شده زنده می‌ماند.
@pragma('vm:entry-point')
void backgroundSyncEntry() {
  DartPluginRegistrant.ensureInitialized();
  FlutterForegroundTask.setTaskHandler(SyncTaskHandler());
}

/// سرور همگام‌سازی را داخل سرویس اجرا می‌کند:
/// - فقط در ساعت کاری روشن است؛
/// - هر ۵ دقیقه تنظیمات را دوباره می‌خواند (روشن/خاموش، ساعت کاری، خروج از حساب)؛
/// - بعد از دریافت داده به UI خبر می‌دهد تا لیست‌ها تازه شوند.
/// بدون Wake Lock و بدون polling شبکه.
class SyncTaskHandler extends TaskHandler {
  static const String _title = 'همگام‌سازی مغازه';

  SyncServer? _server;
  SettingsRepository? _settings;
  Timer? _timer;

  bool _busy = false;
  bool _again = false;

  // وضعیت برای متن اعلان
  bool _active = false;
  int _from = 7;
  DateTime? _lastReceive;
  String _lastText = '';

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // این ایزوله اتصال جداگانه‌ی خودش را به دیتابیس دارد
    AppDatabase.separateConnection = true;
    final db = AppDatabase.instance;
    final settings = SettingsRepository(db);
    _settings = settings;

    final service = SyncService(
      store: SyncStore(
        openDb: () => db.database,
        dbVersion: kSyncDbVersion,
      ),
      apply: SyncApply(openDb: () => db.database),
      loadDevice: () => settings.load(),
      openDb: () => db.database,
      onDataChanged: () async {
        _lastReceive = DateTime.now();
        try {
          FlutterForegroundTask.sendDataToMain(<String, Object>{
            'type': 'changed',
          });
        } catch (_) {}
        await _pushNotification();
      },
    );

    _server = SyncServer(
      infoProvider: () async {
        final d = await settings.load();
        return {
          'deviceId': d.deviceId,
          'deviceName': d.deviceName,
          'role': d.role?.name ?? '',
        };
      },
      handler: (req) => service.handle(req),
    );

    await _reconcile();
    _timer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => unawaited(_reconcile()),
    );
  }

  /// هیچ کار تکراری نداریم؛ زمان‌سنج بالا کافی است
  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _timer?.cancel();
    _timer = null;
    await _server?.stop();
  }

  /// پیام «reload» از UI: تنظیمات را همین حالا دوباره بخوان
  @override
  void onReceiveData(Object data) {
    if (data == 'reload') unawaited(_reconcile());
  }

  Future<void> _reconcile() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        await _reconcileOnce();
      } while (_again);
    } finally {
      _busy = false;
    }
  }

  Future<void> _reconcileOnce() async {
    final server = _server;
    final repo = _settings;
    if (server == null || repo == null) return;

    try {
      final s = await repo.load();

      // خارج‌شده از حساب یا خاموش‌شده در تنظیمات: سرویس خودش را می‌بندد
      if (!s.hasAccount || !s.loggedIn || !s.backgroundSync) {
        await server.stop();
        await FlutterForegroundTask.stopService();
        return;
      }

      _from = s.workFrom;
      _active = s.inWorkHours(DateTime.now());
      if (_active) {
        await server.start();
      } else {
        await server.stop();
      }
      await _pushNotification();
    } catch (e) {
      debugPrint('bg sync: $e');
    }
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  Future<void> _pushNotification() async {
    final server = _server;
    if (server == null) return;

    String text;
    if (!_active) {
      text = 'خارج از ساعت کاری؛ از ساعت $_from دوباره فعال می‌شود';
    } else if (server.status.value.running) {
      text = 'آماده دریافت اطلاعات از گوشی‌های دیگر';
      final t = _lastReceive;
      if (t != null) {
        text += ' | آخرین دریافت ${_two(t.hour)}:${_two(t.minute)}';
      }
    } else {
      text = 'پورت همگام‌سازی در دسترس نیست';
    }

    if (text == _lastText) return;
    _lastText = text;
    try {
      await FlutterForegroundTask.updateService(
        notificationTitle: _title,
        notificationText: text,
      );
    } catch (_) {}
  }
}