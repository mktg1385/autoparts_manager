import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../repositories/settings_repository.dart';
import 'network_utils.dart';
import 'peer_discovery.dart';
import 'sync_models.dart';
import 'sync_service.dart';

enum AutoSyncPhase { idle, syncing, ok, offline, noPeer, error, disabled }

/// وضعیت همگام‌سازی خودکار برای نمایش در نوار پایین
@immutable
class AutoSyncStatus {
  const AutoSyncStatus({
    this.phase = AutoSyncPhase.idle,
    this.message = '',
    this.lastOkAt = 0,
    this.enabled = true,
  });

  final AutoSyncPhase phase;
  final String message;

  /// زمان آخرین همگام‌سازی موفق (میلی‌ثانیه)، ۰ یعنی هنوز نبوده
  final int lastOkAt;
  final bool enabled;
}

class _Peer {
  _Peer(this.deviceId, this.ip, this.name);

  final String deviceId;
  String ip;
  String name;
  int lastSyncAt = 0;
}

/// همگام‌سازی خودکار کم‌مصرف.
/// بدون polling دائمی: بعد از هر تغییر محلی (با debounce)، هنگام باز شدن
/// برنامه و هر ۶۰ ثانیه فقط وقتی برنامه روی صفحه است یک ping سبک.
class AutoSyncService {
  AutoSyncService({
    required this.service,
    required this.discovery,
    required this.openDb,
    required this.loadDevice,
  });

  final SyncService service;
  final PeerDiscovery discovery;
  final Future<Database> Function() openDb;
  final Future<DeviceSettings> Function() loadDevice;

  static const Duration debounce = Duration(seconds: 3);
  static const Duration checkEvery = Duration(seconds: 60);
  static const Duration safetyEvery = Duration(minutes: 10);
  static const Duration scanEvery = Duration(minutes: 10);
  static const Duration busyRetry = Duration(seconds: 8);

  static const String _peerPrefix = 'peer_ip_';
  static const String _enabledKey = 'auto_sync';

  final ValueNotifier<AutoSyncStatus> status =
      ValueNotifier<AutoSyncStatus>(const AutoSyncStatus());

  final Map<String, _Peer> _peers = {};
  final Set<String> _wasUnreachable = {};

  Future<void>? _loading;
  bool _enabled = true;
  bool _foreground = false;
  bool _dirty = false;
  bool _cycling = false;
  int _lastOkAt = 0;
  int _lastScanAt = 0;
  int _busyRetries = 0;

  Timer? _periodic;
  Timer? _debounce;

  // ----------------------------- وضعیت -----------------------------

  void _publish([AutoSyncPhase? phase, String? message]) {
    final cur = status.value;
    status.value = AutoSyncStatus(
      phase: phase ??
          (_enabled
              ? (cur.phase == AutoSyncPhase.disabled
                  ? AutoSyncPhase.idle
                  : cur.phase)
              : AutoSyncPhase.disabled),
      message: message ?? (phase == null ? cur.message : ''),
      lastOkAt: _lastOkAt,
      enabled: _enabled,
    );
  }

  // ----------------------------- بارگذاری -----------------------------

  Future<void> _load() => _loading ??= _doLoad();

  Future<void> _doLoad() async {
    try {
      final db = await openDb();
      final rows = await db.query(
        'app_settings',
        columns: ['key', 'value'],
        where: "key = '$_enabledKey' OR key LIKE '$_peerPrefix%'",
      );
      for (final r in rows) {
        final key = r['key'] as String;
        final value = (r['value'] as String?) ?? '';
        if (key == _enabledKey) {
          _enabled = value != '0';
        } else if (key.startsWith(_peerPrefix)) {
          final id = key.substring(_peerPrefix.length);
          try {
            final j = jsonDecode(value) as Map<String, dynamic>;
            final ip = (j['ip'] as String?) ?? '';
            if (id.isNotEmpty && ip.isNotEmpty) {
              _peers.putIfAbsent(
                  id, () => _Peer(id, ip, (j['name'] as String?) ?? ''));
            }
          } catch (_) {}
        }
      }
      final syncs = await service.allLastSyncs();
      for (final s in syncs) {
        final p = _peers[s.peerDeviceId];
        if (p != null && s.at > p.lastSyncAt) p.lastSyncAt = s.at;
        if (s.at > _lastOkAt) _lastOkAt = s.at;
      }
    } catch (_) {
      _loading = null; // دفعه بعد دوباره تلاش شود
      return;
    }
    _publish(_enabled
        ? (_lastOkAt > 0 ? AutoSyncPhase.ok : AutoSyncPhase.idle)
        : AutoSyncPhase.disabled);
  }

  Future<void> _savePeer(_Peer p) async {
    try {
      final db = await openDb();
      await db.insert(
        'app_settings',
        {
          'key': '$_peerPrefix${p.deviceId}',
          'value': jsonEncode({'ip': p.ip, 'name': p.name}),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {}
  }

  Future<_Peer> _remember(String id, String ip, String? name) async {
    var p = _peers[id];
    var changed = false;
    if (p == null) {
      p = _Peer(id, ip, name ?? '');
      _peers[id] = p;
      changed = true;
    } else {
      if (p.ip != ip) {
        p.ip = ip;
        changed = true;
      }
      if (name != null && name.isNotEmpty && p.name != name) {
        p.name = name;
        changed = true;
      }
    }
    if (changed) await _savePeer(p);
    return p;
  }

  Future<void> _forget(_Peer p) async {
    _peers.remove(p.deviceId);
    _wasUnreachable.remove(p.deviceId);
    try {
      final db = await openDb();
      await db.delete('app_settings',
          where: 'key = ?', whereArgs: ['$_peerPrefix${p.deviceId}']);
    } catch (_) {}
  }

  // ----------------------------- API عمومی -----------------------------

  /// برنامه روی صفحه آمد (یا اولین بار باز شد)
  Future<void> start() async {
    _foreground = true;
    await _load();
    _publish(_enabled
        ? (_lastOkAt > 0 ? AutoSyncPhase.ok : AutoSyncPhase.idle)
        : AutoSyncPhase.disabled);
    if (!_enabled) return;
    _dirty = true; // با باز شدن برنامه یک بار با همه گوشی‌های در دسترس همگام شو
    _startTimers();
    _kick(const Duration(seconds: 2));
  }

  /// برنامه به پس‌زمینه رفت: تایمرها خاموش می‌شوند
  void pause() {
    _foreground = false;
    _periodic?.cancel();
    _periodic = null;
    final pending = _debounce?.isActive ?? false;
    _debounce?.cancel();
    _debounce = null;
    // تغییر ارسال‌نشده هست؟ یک تلاش آخر (بدون اسکن)
    if (pending && _dirty && _enabled) unawaited(_cycle(last: true));
  }

  /// بعد از هر تغییر محلی صدا زده می‌شود
  void nudge() {
    _dirty = true;
    if (!_foreground || !_enabled) return;
    _kick(debounce);
  }

  /// همگام‌سازی دستی از نوار وضعیت (حتی اگر خودکار خاموش باشد)
  Future<void> syncNow() async {
    _dirty = true;
    await _cycle(force: true);
  }

  Future<void> setEnabled(bool value) async {
    await _load();
    _enabled = value;
    try {
      final db = await openDb();
      await db.insert(
        'app_settings',
        {'key': _enabledKey, 'value': value ? '1' : '0'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {}
    if (value) {
      _dirty = true;
      _publish(_lastOkAt > 0 ? AutoSyncPhase.ok : AutoSyncPhase.idle);
      if (_foreground) {
        _startTimers();
        _kick(const Duration(seconds: 1));
      }
    } else {
      _periodic?.cancel();
      _periodic = null;
      _debounce?.cancel();
      _debounce = null;
      _publish(AutoSyncPhase.disabled);
    }
  }

  /// یک گوشی با موفقیت به ما وصل شد (از روی درخواست احراز‌شده)
  Future<void> notePeer(String deviceId, String ip) async {
    if (deviceId.isEmpty || ip.isEmpty) return;
    try {
      await _load();
      final p = await _remember(deviceId, ip, null);
      p.lastSyncAt = DateTime.now().millisecondsSinceEpoch;
      _wasUnreachable.remove(deviceId);
    } catch (_) {}
  }

  void dispose() {
    _periodic?.cancel();
    _debounce?.cancel();
  }

  // ----------------------------- تایمرها -----------------------------

  void _startTimers() {
    _periodic?.cancel();
    _periodic = Timer.periodic(checkEvery, (_) => unawaited(_cycle()));
  }

  void _kick(Duration d) {
    _debounce?.cancel();
    _debounce = Timer(d, () => unawaited(_cycle()));
  }

  // ----------------------------- یک چرخه -----------------------------

  Future<void> _cycle({bool force = false, bool last = false}) async {
    if (_cycling) {
      if (_dirty) _kick(busyRetry);
      return;
    }
    if (!force && !_enabled) return;
    if (!force && !last && !_foreground) return;

    _cycling = true;
    var retrySoon = false;
    try {
      await _load();
      if (!force && !_enabled) return;

      final device = await loadDevice();
      if (device.role == null) return; // هنوز ثبت‌نام کامل نشده

      if (service.running.value) {
        retrySoon = true;
        return;
      }

      final net = await findLocalNetwork();
      if (net == null || !net.isWifi) {
        _publish(AutoSyncPhase.offline, 'به Wi-Fi مغازه وصل نیستی');
        return;
      }

      final wasDirty = _dirty || force;
      _dirty = false;
      final now = DateTime.now().millisecondsSinceEpoch;

      // ----- ۱) ping سبک به IPهای ذخیره‌شده -----
      final saved = _peers.values.toList();
      final pings = await Future.wait([
        for (final p in saved) discovery.ping(p.ip),
      ]);

      final targets = <_Peer>[];
      var reachable = 0;
      var anyUnreachable = false;
      for (var i = 0; i < saved.length; i++) {
        final p = saved[i];
        if (pings[i] == null) {
          anyUnreachable = true;
          _wasUnreachable.add(p.deviceId);
          continue;
        }
        reachable++;
        final stale = now - p.lastSyncAt > safetyEvery.inMilliseconds;
        if (wasDirty || stale || _wasUnreachable.contains(p.deviceId)) {
          targets.add(p);
        }
      }

      // ----- ۲) اسکن کامل، فقط در صورت نیاز و با محدودیت زمانی -----
      final wantScan = saved.isEmpty || (anyUnreachable && wasDirty);
      final canScan =
          !last && (force || now - _lastScanAt >= scanEvery.inMilliseconds);
      if (wantScan && canScan) {
        _lastScanAt = now;
        _publish(AutoSyncPhase.syncing, 'در حال جستجوی گوشی‌ها...');
        final found = await discovery.scan(
          myIp: net.ip,
          myDeviceId: device.deviceId,
        );
        for (final f in found) {
          if (f.isSelf || f.deviceId.isEmpty) continue;
          final p = await _remember(f.deviceId, f.ip, f.deviceName);
          if (!targets.any((t) => t.deviceId == p.deviceId)) targets.add(p);
        }
      }

      // ----- ۳) همگام‌سازی با هر گوشی -----
      var okCount = 0;
      var busy = false;
      String? errorText;
      var lastSummary = '';

      for (final p in List<_Peer>.of(targets)) {
        _publish(
          AutoSyncPhase.syncing,
          p.name.isEmpty ? 'در حال همگام‌سازی...' : 'همگام‌سازی با ${p.name}...',
        );
        try {
          final r = await service.syncWith(p.ip);
          okCount++;
          _lastOkAt = r.finishedAt;
          _wasUnreachable.remove(p.deviceId);
          lastSummary = r.nothingChanged ? '' : r.summaryText();

          if (r.peerDeviceId.isNotEmpty && r.peerDeviceId != p.deviceId) {
            // آن IP حالا مال گوشی دیگری است
            await _forget(p);
            final np = await _remember(r.peerDeviceId, p.ip, r.peerName);
            np.lastSyncAt = r.finishedAt;
          } else {
            p.lastSyncAt = r.finishedAt;
            await _remember(p.deviceId, p.ip, r.peerName);
          }
        } on SyncException catch (e) {
          if (e.code == SyncErrorCode.busy) {
            busy = true;
            _dirty = true;
          } else {
            errorText = e.message;
            if (e.code == SyncErrorCode.network) {
              _dirty = true;
            } else if (e.code == SyncErrorCode.auth) {
              await _forget(p);
            }
          }
        } catch (e) {
          errorText = 'خطای غیرمنتظره: $e';
        }
      }

      // ----- ۴) وضعیت نهایی -----
      if (errorText != null) {
        _publish(AutoSyncPhase.error, errorText);
      } else if (okCount > 0) {
        _busyRetries = 0;
        _publish(AutoSyncPhase.ok, lastSummary);
      } else if (busy) {
        retrySoon = true;
        _publish(AutoSyncPhase.idle,
            'گوشی مقابل مشغول است؛ کمی بعد دوباره امتحان می‌شود');
      } else if (reachable == 0) {
        _publish(
          AutoSyncPhase.noPeer,
          _peers.isEmpty
              ? 'گوشی دیگری پیدا نشد'
              : 'گوشی‌های دیگر در دسترس نیستند',
        );
      } else {
        _publish(_lastOkAt > 0 ? AutoSyncPhase.ok : AutoSyncPhase.idle);
      }
    } catch (e) {
      _publish(AutoSyncPhase.error, 'خطا در همگام‌سازی خودکار: $e');
    } finally {
      _cycling = false;
      if (retrySoon && _busyRetries < 5 && _foreground && _enabled) {
        _busyRetries++;
        _kick(busyRetry);
      }
    }
  }
}