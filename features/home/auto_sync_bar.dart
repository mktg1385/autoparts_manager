import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../data/sync/auto_sync.dart';

String _fa(int n) {
  const fa = '۰۱۲۳۴۵۶۷۸۹';
  return n.toString().split('').map((c) {
    final i = int.tryParse(c);
    return i == null ? c : fa[i];
  }).join();
}

String _ago(int ms) {
  final sec = (DateTime.now().millisecondsSinceEpoch - ms) ~/ 1000;
  if (sec < 45) return 'چند لحظه پیش';
  final min = sec ~/ 60;
  if (min < 60) return '${_fa(min < 1 ? 1 : min)} دقیقه پیش';
  final h = min ~/ 60;
  if (h < 24) return '${_fa(h)} ساعت پیش';
  return '${_fa(h ~/ 24)} روز پیش';
}

String _lastOkLine(AutoSyncStatus s) => s.lastOkAt > 0
    ? 'آخرین همگام‌سازی موفق: ${_ago(s.lastOkAt)}'
    : 'هنوز همگام‌سازی موفقی ثبت نشده';

String _barText(AutoSyncStatus s) {
  switch (s.phase) {
    case AutoSyncPhase.syncing:
      return s.message.isEmpty ? 'در حال همگام‌سازی...' : s.message;
    case AutoSyncPhase.disabled:
      return 'همگام‌سازی خودکار خاموش است';
    case AutoSyncPhase.offline:
    case AutoSyncPhase.noPeer:
    case AutoSyncPhase.error:
      return s.lastOkAt > 0
          ? '${s.message} • ${_lastOkLine(s)}'
          : s.message;
    case AutoSyncPhase.idle:
      return s.message.isNotEmpty ? s.message : _lastOkLine(s);
    case AutoSyncPhase.ok:
      return _lastOkLine(s);
  }
}

IconData _icon(AutoSyncPhase p) {
  switch (p) {
    case AutoSyncPhase.disabled:
      return Icons.sync_disabled;
    case AutoSyncPhase.offline:
      return Icons.wifi_off;
    case AutoSyncPhase.noPeer:
      return Icons.phonelink_off;
    case AutoSyncPhase.error:
      return Icons.error_outline;
    case AutoSyncPhase.ok:
      return Icons.check_circle_outline;
    case AutoSyncPhase.idle:
    case AutoSyncPhase.syncing:
      return Icons.sync;
  }
}

/// نوار باریک وضعیت همگام‌سازی بالای نوار پایین
class AutoSyncBar extends ConsumerWidget {
  const AutoSyncBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auto = ref.watch(autoSyncProvider);
    return ValueListenableBuilder<AutoSyncStatus>(
      valueListenable: auto.status,
      builder: (context, s, _) {
        final scheme = Theme.of(context).colorScheme;
        final bad = s.phase == AutoSyncPhase.error;
        final bg = bad ? scheme.errorContainer : scheme.surfaceContainerHigh;
        final fg = bad ? scheme.onErrorContainer : scheme.onSurfaceVariant;

        return Material(
          color: bg,
          child: InkWell(
            onTap: () => _openSheet(context, auto),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Row(
                children: [
                  if (s.phase == AutoSyncPhase.syncing)
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: fg),
                    )
                  else
                    Icon(_icon(s.phase), size: 16, color: fg),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _barText(s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .labelMedium
                          ?.copyWith(color: fg),
                    ),
                  ),
                  Icon(Icons.keyboard_arrow_up, size: 18, color: fg),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _openSheet(BuildContext context, AutoSyncService auto) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ValueListenableBuilder<AutoSyncStatus>(
          valueListenable: auto.status,
          builder: (ctx, s, _) {
            final busy = s.phase == AutoSyncPhase.syncing;
            final theme = Theme.of(ctx);
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('همگام‌سازی خودکار'),
                    subtitle: const Text(
                      'بعد از هر تغییر، اطلاعات خودکار به گوشی‌های دیگر می‌رسد.',
                    ),
                    value: s.enabled,
                    onChanged: (v) => unawaited(auto.setEnabled(v)),
                  ),
                  const SizedBox(height: 4),
                  Text(_lastOkLine(s), style: theme.textTheme.bodyMedium),
                  if (s.message.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      s.message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: s.phase == AutoSyncPhase.error
                            ? theme.colorScheme.error
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: busy
                        ? null
                        : () {
                            Navigator.of(ctx).pop();
                            unawaited(auto.syncNow());
                          },
                    icon: const Icon(Icons.sync),
                    label: const Text('همگام‌سازی همین حالا'),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'فعلاً برنامه روی گوشی مقابل هم باید باز و روی صفحه باشد.',
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}