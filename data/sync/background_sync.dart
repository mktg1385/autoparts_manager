import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../repositories/settings_repository.dart';
import 'background_task.dart';

/// کنترل سرویس پس‌زمینه از سمت UI.
/// روی غیر اندروید همه‌ی متدها بی‌اثرند (برای iOS در آینده).
class BackgroundSync {
  BackgroundSync._();

  static const int _serviceId = 4170;
  static bool _inited = false;

  static bool get supported => Platform.isAndroid;

  /// یک‌بار در main قبل از runApp صدا زده می‌شود
  static void init() {
    if (!supported || _inited) return;
    _inited = true;

    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'shop_sync',
        channelName: 'همگام‌سازی مغازه',
        channelDescription:
            'برای دریافت اطلاعات از گوشی‌های دیگر وقتی برنامه بسته است',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        // بعد از روشن‌شدن گوشی و بعد از به‌روزرسانی برنامه خودکار شروع شود
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
        // کم‌مصرف: بدون Wake Lock و بدون Wi-Fi Lock
        allowWakeLock: false,
        allowWifiLock: false,
      ),
    );
  }

  /// آیا سرویس الان روشن است؟
  static Future<bool> get isRunning async {
    if (!supported) return false;
    try {
      return await FlutterForegroundTask.isRunningService;
    } catch (_) {
      return false;
    }
  }

  /// سرویس را مطابق تنظیمات روشن یا خاموش می‌کند.
  /// خروجی true یعنی الان سرویس روشن است (و سرور داخل آن اجرا می‌شود).
  /// [allowStart] وقتی false باشد فقط خاموش‌کردن مجاز است
  /// (اندروید ۱۲+ شروع سرویس از پس‌زمینه را ممنوع می‌کند).
  static Future<bool> apply(
    DeviceSettings s, {
    bool allowStart = true,
  }) async {
    if (!supported) return false;
    try {
      final wanted = s.hasAccount && s.loggedIn && s.backgroundSync;
      final running = await FlutterForegroundTask.isRunningService;

      if (!wanted) {
        if (running) await FlutterForegroundTask.stopService();
        return false;
      }
      if (running) return true;
      if (!allowStart) return false;

      // اندروید ۱۳ به بالا: اجازه‌ی نمایش اعلان
      final perm = await FlutterForegroundTask.checkNotificationPermission();
      if (perm != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }

      final result = await FlutterForegroundTask.startService(
        serviceId: _serviceId,
        notificationTitle: 'همگام‌سازی مغازه',
        notificationText: 'در حال آماده‌سازی…',
        callback: backgroundSyncEntry,
      );
      return result is ServiceRequestSuccess;
    } catch (e) {
      debugPrint('bg sync apply: $e');
      return false;
    }
  }

  /// به سرویس می‌گوید تنظیمات را همین حالا دوباره بخواند
  static void reload() {
    if (!supported) return;
    try {
      FlutterForegroundTask.sendDataToTask('reload');
    } catch (_) {}
  }

  /// دریافت پیام‌های سرویس (مثلاً «داده تغییر کرد»)
  static void listen(void Function(Object data) callback) {
    if (!supported) return;
    FlutterForegroundTask.addTaskDataCallback(callback);
  }

  static void unlisten(void Function(Object data) callback) {
    if (!supported) return;
    FlutterForegroundTask.removeTaskDataCallback(callback);
  }
}