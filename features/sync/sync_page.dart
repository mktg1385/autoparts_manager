import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../data/sync/network_utils.dart';
import '../../data/sync/peer_discovery.dart';
import '../../data/sync/sync_models.dart';
import '../../data/sync/sync_server.dart';

/// تب «همگام‌سازی»: با یک دکمه گوشی‌های دیگر پیدا می‌شوند و داده‌ها
/// دوطرفه به‌روز می‌شوند.
class SyncPage extends ConsumerStatefulWidget {
  const SyncPage({super.key});

  @override
  ConsumerState<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends ConsumerState<SyncPage> {
  LocalNetwork? _network;
  bool _networkLoaded = false;

  bool _scanning = false;
  int _done = 0;
  int _total = 254;
  bool _scannedOnce = false;
  List<PeerInfo> _peers = const [];

  bool _syncing = false;
  bool _backingUp = false;
  List<SyncResult> _results = const [];
  List<String> _errors = const [];

  /// نتیجه تست اتصال هر آی‌پی: میلی‌ثانیه، یا -1 اگر پاسخ نیامد
  final Map<String, int?> _pingResults = {};
  final Set<String> _pinging = {};

  bool get _busy => _scanning || _syncing;

  @override
  void initState() {
    super.initState();
    _loadNetwork();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _loadNetwork() async {
    final n = await findLocalNetwork();
    if (!mounted) return;
    setState(() {
      _network = n;
      _networkLoaded = true;
    });
  }

  // ---------------------------------------------------------------
  // جستجو
  // ---------------------------------------------------------------

  Future<void> _scan() async {
    if (_network == null) {
      await _loadNetwork();
      if (_network == null) return;
    }
    final net = _network!;

    setState(() {
      _scanning = true;
      _done = 0;
      _scannedOnce = true;
      _peers = const [];
      _pingResults.clear();
    });

    final device = await ref.read(deviceSettingsProvider.future);
    final peers = await ref.read(peerDiscoveryProvider).scan(
          myIp: net.ip,
          myDeviceId: device.deviceId,
          onProgress: (done, total) {
            if (!mounted) return;
            setState(() {
              _done = done;
              _total = total;
            });
          },
        );

    if (!mounted) return;
    setState(() {
      _peers = peers;
      _scanning = false;
    });
  }

  Future<void> _ping(PeerInfo peer) async {
    setState(() {
      _pinging.add(peer.ip);
      _pingResults.remove(peer.ip);
    });
    final ms = await ref.read(peerDiscoveryProvider).ping(peer.ip);
    if (!mounted) return;
    setState(() {
      _pinging.remove(peer.ip);
      _pingResults[peer.ip] = ms ?? -1;
    });
  }

  // ---------------------------------------------------------------
  // همگام‌سازی
  // ---------------------------------------------------------------

  /// جستجو و سپس همگام‌سازی با همه گوشی‌های پیدا شده
  Future<void> _syncAll() async {
    if (_busy) return;
    await _scan();
    if (!mounted) return;
    final targets = _peers.where((p) => !p.isSelf).toList();
    if (targets.isEmpty) {
      _toast('گوشی دیگری پیدا نشد');
      return;
    }
    await _runSync(targets);
  }

  Future<void> _runSync(List<PeerInfo> targets) async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _results = const [];
      _errors = const [];
    });

    final service = ref.read(syncServiceProvider);
    final refresh = ref.read(refreshAllDataProvider);
    final results = <SyncResult>[];
    final errors = <String>[];

    for (final peer in targets) {
      final name = peer.deviceName.isEmpty ? peer.ip : peer.deviceName;
      try {
        results.add(await service.syncWith(peer.ip));
      } on SyncException catch (e) {
        errors.add('$name: ${e.message}');
      } catch (e) {
        errors.add('$name: خطای غیرمنتظره ($e)');
      }
    }

    refresh();
    if (!mounted) return;
    setState(() {
      _syncing = false;
      _results = results;
      _errors = errors;
    });
  }

  Future<void> _backup() async {
    setState(() => _backingUp = true);
    try {
      await ref.read(syncApplyProvider).backupNow();
      if (!mounted) return;
      _toast('پشتیبان ساخته شد (فایل autoparts.db.bak کنار دیتابیس)');
    } catch (e) {
      if (!mounted) return;
      _toast('پشتیبان‌گیری انجام نشد: $e');
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  // ---------------------------------------------------------------
  // ابزارهای نمایش
  // ---------------------------------------------------------------

  String _roleLabel(String role) {
    switch (role) {
      case 'admin':
        return 'ادمین';
      case 'seller':
        return 'فروشنده';
      default:
        return 'نامشخص';
    }
  }

  /// «۵ دقیقه پیش» + ساعت
  String _ago(Object? at) {
    DateTime d;
    if (at is DateTime) {
      d = at;
    } else if (at is int) {
      d = DateTime.fromMillisecondsSinceEpoch(at);
    } else {
      return '';
    }
    final diff = DateTime.now().difference(d);
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    String rel;
    if (diff.inMinutes < 1) {
      rel = 'لحظاتی پیش';
    } else if (diff.inMinutes < 60) {
      rel = '${diff.inMinutes} دقیقه پیش';
    } else if (diff.inHours < 24) {
      rel = '${diff.inHours} ساعت پیش';
    } else {
      rel = '${diff.inDays} روز پیش';
    }
    return '$rel (ساعت $hh:$mm)';
  }

  List<String> _asLines(dynamic v) {
    if (v is Iterable) return v.map((e) => e.toString()).toList();
    if (v is String) return v.isEmpty ? <String>[] : v.split('\n');
    return <String>[];
  }

  // ---------------------------------------------------------------
  // کارت‌ها
  // ---------------------------------------------------------------

  Widget _thisDeviceCard(BuildContext context) {
    final server = ref.watch(syncServerProvider);
    final device = ref.watch(deviceSettingsProvider).value;
    final scheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('این گوشی', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (device != null)
              Text(
                'نام: ${device.deviceName.isEmpty ? 'بدون نام' : device.deviceName}  •  نقش: ${device.isAdmin ? 'ادمین' : 'فروشنده'}',
              ),
            const SizedBox(height: 4),
            if (!_networkLoaded)
              const Text('در حال بررسی شبکه...')
            else if (_network == null)
              Text(
                'به هیچ شبکه‌ای وصل نیستی. Wi-Fi مغازه را روشن کن.',
                style: TextStyle(color: scheme.error),
              )
            else ...[
              Text(
                'آی‌پی: ${_network!.ip}  (${_network!.interfaceName})',
                textDirection: TextDirection.ltr,
              ),
              if (!_network!.isWifi)
                Text(
                  'این شبکه Wi-Fi به نظر نمی‌رسد. به Wi-Fi مغازه وصل شو.',
                  style: TextStyle(color: scheme.error),
                ),
            ],
            const SizedBox(height: 4),
            ValueListenableBuilder<SyncServerStatus>(
              valueListenable: server.status,
              builder: (context, s, _) {
                if (s.running) {
                  return Text('سرور همگام‌سازی روشن است (پورت ${s.port})');
                }
                if (s.error != null) {
                  return Text(
                    'سرور روشن نشد: ${s.error}',
                    style: TextStyle(color: scheme.error),
                  );
                }
                return const Text('سرور همگام‌سازی خاموش است');
              },
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _loadNetwork,
                icon: const Icon(Icons.refresh),
                label: const Text('بروزرسانی آی‌پی'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionArea(BuildContext context) {
    final service = ref.watch(syncServiceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: _busy ? null : _syncAll,
          icon: const Icon(Icons.sync),
          label: const Text('همگام‌سازی با گوشی‌های دیگر'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _busy ? null : _scan,
          icon: const Icon(Icons.wifi_find),
          label: const Text('فقط جستجوی گوشی‌ها'),
        ),
        if (_scanning) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
          const SizedBox(height: 4),
          Text('در حال بررسی شبکه... $_done از $_total'),
        ],
        if (_syncing) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          const SizedBox(height: 4),
          ValueListenableBuilder<dynamic>(
            valueListenable: service.stage,
            builder: (context, v, _) {
              final text = v?.toString() ?? '';
              return Text(text.isEmpty ? 'در حال همگام‌سازی...' : text);
            },
          ),
        ],
      ],
    );
  }

  Widget _errorsCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'همگام‌سازی کامل نشد',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(color: scheme.onErrorContainer),
            ),
            const SizedBox(height: 6),
            for (final e in _errors)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child:
                    Text(e, style: TextStyle(color: scheme.onErrorContainer)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _resultCard(BuildContext context, SyncResult r) {
    final scheme = Theme.of(context).colorScheme;
    final name = r.peerName.isEmpty ? 'گوشی دیگر' : r.peerName;
    final lines = r.summaryLines();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'همگام‌سازی با $name انجام شد',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (r.nothingChanged)
              const Text('همه‌چیز یکسان بود و تغییری لازم نبود.')
            else
              for (final line in lines) Text('• $line'),
            const SizedBox(height: 6),
            Text(
              'مدت: ${r.durationMs} میلی‌ثانیه',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (r.warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'هشدارها:',
                style: TextStyle(
                    color: scheme.tertiary, fontWeight: FontWeight.bold),
              ),
              for (final w in r.warnings)
                Text('• $w', style: TextStyle(color: scheme.tertiary)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _peerTile(BuildContext context, PeerInfo peer) {
    final scheme = Theme.of(context).colorScheme;
    final result = _pingResults[peer.ip];
    final testing = _pinging.contains(peer.ip);

    String? resultText;
    Color? resultColor;
    if (result != null) {
      if (result >= 0) {
        resultText = 'اتصال برقرار است ($result میلی‌ثانیه)';
        resultColor = scheme.primary;
      } else {
        resultText = 'پاسخی نیامد';
        resultColor = scheme.error;
      }
    }

    final name = peer.deviceName.isEmpty ? 'بدون نام' : peer.deviceName;

    return Card(
      child: ListTile(
        leading: Icon(peer.isSelf ? Icons.phone_android : Icons.smartphone),
        title: Text(peer.isSelf ? '$name (این گوشی)' : name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${_roleLabel(peer.role)}  •  ${peer.ip}',
              textDirection: TextDirection.ltr,
            ),
            if (resultText != null)
              Text(resultText, style: TextStyle(color: resultColor)),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (testing)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              IconButton(
                tooltip: 'تست اتصال',
                onPressed: () => _ping(peer),
                icon: const Icon(Icons.network_check),
              ),
            if (!peer.isSelf)
              IconButton(
                tooltip: 'همگام‌سازی با این گوشی',
                onPressed: _busy ? null : () => _runSync([peer]),
                icon: const Icon(Icons.sync),
              ),
          ],
        ),
      ),
    );
  }

  Widget _lastSyncCard(BuildContext context) {
    final last = ref.watch(lastSyncsProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('آخرین همگام‌سازی',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            last.when(
              loading: () => const Text('در حال خواندن...'),
              error: (e, _) => Text('خطا: $e'),
              data: (list) {
                if (list.isEmpty) {
                  return const Text('هنوز همگام‌سازی انجام نشده است.');
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final l in list)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '${l.peerName.isEmpty ? 'گوشی دیگر' : l.peerName}: ${_ago(l.at)}\n${l.summary}',
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _statsCard(BuildContext context, bool isAdmin) {
    final stats = ref.watch(syncStatsProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('داده‌های این گوشی',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            stats.when(
              loading: () => const Text('در حال شمارش...'),
              error: (e, _) => Text('خطا: $e'),
              data: (s) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('کالاها: ${s.products}'),
                  Text('مشتریان: ${s.customers}'),
                  Text('فاکتورها: ${s.invoices}'),
                  if (isAdmin) Text('قیمت‌های خرید ثبت‌شده: ${s.buyPrices}'),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'بعد از همگام‌سازی، این اعداد روی همه گوشی‌ها باید برابر شود.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _backupCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('پشتیبان‌گیری',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text(
              'قبل از اولین دریافت داده در هر بار اجرای برنامه، خودکار یک '
              'پشتیبان ساخته می‌شود. اگر می‌خواهی همین حالا هم یکی داشته '
              'باشی، دکمه زیر را بزن.',
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _backingUp ? null : _backup,
              icon: _backingUp
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_alt),
              label: const Text('ساخت پشتیبان'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _logCard(BuildContext context) {
    final service = ref.watch(syncServiceProvider);
    return Card(
      child: ExpansionTile(
        title: const Text('گزارش فنی (برای عیب‌یابی)'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          ValueListenableBuilder<dynamic>(
            valueListenable: service.log,
            builder: (context, v, _) {
              final lines = _asLines(v);
              if (lines.isEmpty) {
                return const Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text('هنوز چیزی ثبت نشده.'),
                );
              }
              final text = lines.join('\n');
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        text,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: text));
                      if (!context.mounted) return;
                      _toast('لاگ کپی شد');
                    },
                    icon: const Icon(Icons.copy),
                    label: const Text('کپی لاگ'),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final others = _peers.where((p) => !p.isSelf).toList();
    final isAdmin = ref.watch(deviceSettingsProvider).value?.isAdmin ?? false;

    return Scaffold(
      appBar: AppBar(title: const Text('همگام‌سازی')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _thisDeviceCard(context),
          const SizedBox(height: 12),
          _actionArea(context),
          if (_errors.isNotEmpty) ...[
            const SizedBox(height: 12),
            _errorsCard(context),
          ],
          for (final r in _results) ...[
            const SizedBox(height: 12),
            _resultCard(context, r),
          ],
          if (_scannedOnce && !_scanning) ...[
            const SizedBox(height: 16),
            Text(
              others.isEmpty
                  ? 'گوشی دیگری پیدا نشد'
                  : 'گوشی‌های پیدا شده: ${others.length}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final peer in _peers) _peerTile(context, peer),
            if (others.isEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'چند نکته برای بررسی:\n'
                '• برنامه روی گوشی دیگر باید باز و روی صفحه باشد (نه در پس‌زمینه).\n'
                '• هر دو گوشی باید به همان Wi-Fi وصل باشند.\n'
                '• اگر هر دو اوکی بود، روتر ممکن است «جداسازی دستگاه‌ها» '
                '(Client Isolation یا AP Isolation) را روشن داشته باشد. '
                'در تنظیمات روتر باید خاموش شود.',
              ),
            ],
          ],
          const SizedBox(height: 16),
          _lastSyncCard(context),
          const SizedBox(height: 12),
          _statsCard(context, isAdmin),
          const SizedBox(height: 12),
          _backupCard(context),
          const SizedBox(height: 12),
          _logCard(context),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}