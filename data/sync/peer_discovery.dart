import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'sync_server.dart';

/// یک گوشی که در شبکه پیدا شده
class PeerInfo {
  const PeerInfo({
    required this.ip,
    required this.deviceId,
    required this.deviceName,
    required this.role,
    required this.isSelf,
  });

  final String ip;
  final String deviceId;
  final String deviceName;

  /// 'admin' یا 'seller' (یا خالی اگر هنوز تنظیم نشده)
  final String role;

  /// آیا همین گوشی است
  final bool isSelf;
}

/// پیدا کردن گوشی‌های دیگر با اسکن آدرس‌های همان شبکه (x.x.x.1 تا x.x.x.254)
class PeerDiscovery {
  /// اسکن شبکه. onProgress تعداد آدرس‌های بررسی‌شده را گزارش می‌دهد.
  Future<List<PeerInfo>> scan({
    required String myIp,
    required String myDeviceId,
    void Function(int done, int total)? onProgress,
  }) async {
    final parts = myIp.split('.');
    if (parts.length != 4) return const [];
    final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';

    const total = 254;
    const batchSize = 32;

    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 700);
    final found = <PeerInfo>[];
    var done = 0;

    try {
      for (var start = 1; start <= total; start += batchSize) {
        final end = math.min(start + batchSize - 1, total);
        final batch = <Future<void>>[];

        for (var i = start; i <= end; i++) {
          final ip = '$prefix.$i';
          batch.add(
            _probe(client, ip, myIp, myDeviceId).then((peer) {
              if (peer != null) found.add(peer);
            }).whenComplete(() {
              done++;
              onProgress?.call(done, total);
            }),
          );
        }
        await Future.wait(batch);
      }
    } finally {
      client.close(force: true);
    }

    found.sort((a, b) => _lastOctet(a.ip).compareTo(_lastOctet(b.ip)));
    return found;
  }

  int _lastOctet(String ip) => int.tryParse(ip.split('.').last) ?? 0;

  /// بررسی یک آدرس. اگر برنامه ما آنجا باشد PeerInfo برمی‌گرداند.
  Future<PeerInfo?> _probe(
    HttpClient client,
    String ip,
    String myIp,
    String myDeviceId,
  ) async {
    try {
      final req = await client
          .getUrl(Uri.parse('http://$ip:${SyncServer.port}/hello'))
          .timeout(const Duration(milliseconds: 900));
      final res = await req.close().timeout(const Duration(milliseconds: 1500));

      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }

      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(milliseconds: 1500));
      final map = jsonDecode(body) as Map<String, dynamic>;
      if (map['app'] != SyncServer.appId) return null;

      final deviceId = (map['deviceId'] as String?) ?? '';
      return PeerInfo(
        ip: ip,
        deviceId: deviceId,
        deviceName: (map['deviceName'] as String?) ?? '',
        role: (map['role'] as String?) ?? '',
        isSelf: ip == myIp || deviceId == myDeviceId,
      );
    } catch (_) {
      return null;
    }
  }

  /// تست اتصال به یک گوشی. زمان پاسخ را به میلی‌ثانیه برمی‌گرداند،
  /// یا null اگر پاسخ نیامد.
  Future<int?> ping(String ip) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 1500);
    final sw = Stopwatch()..start();
    try {
      final req = await client
          .getUrl(Uri.parse('http://$ip:${SyncServer.port}/ping'))
          .timeout(const Duration(seconds: 2));
      final res = await req.close().timeout(const Duration(seconds: 2));
      await res.drain<void>();
      return res.statusCode == 200 ? sw.elapsedMilliseconds : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}