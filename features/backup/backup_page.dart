import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/utils/format_utils.dart';
import '../../data/providers.dart';
import '../../data/services/backup_service.dart';
import '../../data/sync/sync_models.dart' show SyncErrorCode, SyncException;

/// پشتیبان‌گیری و بازیابی (فقط ادمین)
class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  /// متن در حال انجام؛ null یعنی بیکار
  String? _busy;
  String? _result;

  /// بالاتر از این حجم، ذخیره مستقیم (که فایل را در حافظه می‌خواند) انجام نمی‌شود
  static const int _maxSaveBytes = 150 * 1024 * 1024;

  static String _size(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} مگابایت';
    }
    return '${(bytes / 1024).ceil()} کیلوبایت';
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _run(String text, Future<void> Function() action) async {
    if (_busy != null) return;
    setState(() {
      _busy = text;
      _result = null;
    });
    try {
      await action();
    } on BackupException catch (e) {
      _toast(e.message);
    } on SyncException catch (e) {
      _toast(e.code == SyncErrorCode.busy
          ? 'همین الان همگام‌سازی در جریان است. چند ثانیه بعد دوباره امتحان کن.'
          : e.message);
    } catch (e) {
      _toast('خطا: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ----------------------------- ارسال -----------------------------

  Future<void> _share() => _run('در حال ساخت فایل پشتیبان...', () async {
        final file = await ref.read(backupServiceProvider).createBackup();
        final name = file.uri.pathSegments.last;
        final size = await file.length();
        if (!mounted) return;
        setState(() => _result = 'فایل ساخته شد: $name (${_size(size)})');

        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: 'application/octet-stream')],
            subject: 'پشتیبان لوازم برقی و یدکی مهدی',
            text: 'پشتیبان برنامه مغازه',
          ),
        );
      });

  // ----------------------------- ذخیره روی گوشی -----------------------------

  Future<void> _save() => _run('در حال ساخت فایل پشتیبان...', () async {
        final file = await ref.read(backupServiceProvider).createBackup();
        final name = file.uri.pathSegments.last;
        final size = await file.length();
        if (size > _maxSaveBytes) {
          throw const BackupException(
            'حجم فایل زیاد است. از دکمه «ارسال» استفاده کن و در Files یا ایتا ذخیره‌اش کن.',
          );
        }
        final bytes = await file.readAsBytes();
        final saved = await FilePicker.platform.saveFile(
          dialogTitle: 'ذخیره فایل پشتیبان',
          fileName: name,
          bytes: bytes,
        );
        if (!mounted) return;
        if (saved == null) return; // کاربر انصراف داد
        setState(() => _result = 'ذخیره شد: $name (${_size(size)})');
      });

  // ----------------------------- بازیابی -----------------------------

  Future<bool> _confirmRestore(BackupInfo info) async {
    final shop = info.shopName.isEmpty ? '—' : info.shopName;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return AlertDialog(
          title: const Text('بازیابی از این پشتیبان؟'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('تاریخ ساخت: ${formatJalali(info.createdAt)}'),
                Text('مغازه: $shop'),
                Text('کالا: ${info.products} • مشتری: ${info.customers}'),
                Text('فاکتور: ${info.invoices} • عکس: ${info.images}'),
                Text('حجم: ${_size(info.sizeBytes)}'),
                const SizedBox(height: 12),
                Text(
                  'همه اطلاعات فعلی این گوشی با محتوای این فایل جایگزین می‌شود. '
                  'از وضعیت فعلی یک نسخه امن نگه داشته می‌شود. '
                  'بعد از بازیابی یک بار همگام‌سازی بزن تا داده‌های جدیدتر '
                  'گوشی‌های دیگر هم برسد.',
                  style: TextStyle(color: scheme.error),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('انصراف'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('بازیابی'),
            ),
          ],
        );
      },
    );
    return ok ?? false;
  }

  Future<void> _restore() => _run('در حال انتخاب فایل...', () async {
        final picked = await FilePicker.platform.pickFiles(type: FileType.any);
        if (picked == null || picked.files.isEmpty) return;
        final path = picked.files.single.path;
        if (path == null) {
          throw const BackupException('مسیر فایل خوانده نشد. فایل را در حافظه گوشی ذخیره کن و دوباره انتخاب کن.');
        }

        final service = ref.read(backupServiceProvider);
        final refresh = ref.read(refreshAllDataProvider);

        if (mounted) setState(() => _busy = 'در حال بررسی فایل...');
        final info = await service.inspect(path);
        if (!mounted) return;
        if (!await _confirmRestore(info)) return;

        if (mounted) setState(() => _busy = 'در حال بازیابی...');
        final r = await service.restore(path);
        refresh();
        if (!mounted) return;
        setState(() {
          _result = r.imagesAdded > 0
              ? 'بازیابی انجام شد (${r.imagesAdded} عکس اضافه شد).'
              : 'بازیابی انجام شد.';
        });
        _toast('بازیابی انجام شد. یک بار همگام‌سازی بزن.');
      });

  // ----------------------------- رابط -----------------------------

  @override
  Widget build(BuildContext context) {
    final device = ref.watch(deviceSettingsProvider);
    final isAdmin = device.value?.role?.name == 'admin';
    final busy = _busy;

    if (!device.hasValue) {
      return Scaffold(
        appBar: AppBar(title: const Text('پشتیبان‌گیری و بازیابی')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (!isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('پشتیبان‌گیری و بازیابی')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'پشتیبان‌گیری و بازیابی فقط برای ادمین است.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('پشتیبان‌گیری و بازیابی')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy != null)
            Card(
              color: scheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(busy)),
                  ],
                ),
              ),
            ),
          if (_result != null && busy == null)
            Card(
              color: scheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(Icons.check_circle, color: scheme.onPrimaryContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _result!,
                        style: TextStyle(color: scheme.onPrimaryContainer),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('ساخت فایل پشتیبان', style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(
                    'همه کالاها، فاکتورها، مشتری‌ها، موجودی و عکس‌ها در یک فایل '
                    'ذخیره می‌شود. آن را در ایتا (یا هر پیام‌رسان دیگر) برای خودت '
                    'بفرست یا در حافظه گوشی نگه دار.',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: busy == null ? _share : null,
                    icon: const Icon(Icons.share),
                    label: const Text('ساخت و ارسال (ایتا، ...)'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: busy == null ? _save : null,
                    icon: const Icon(Icons.save_alt),
                    label: const Text('ذخیره در حافظه گوشی'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'این فایل شامل قیمت خرید و کد مغازه است. فقط برای خودت یا '
                    'افراد مطمئن بفرست.',
                    style: textTheme.bodySmall?.copyWith(color: scheme.error),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('بازیابی از فایل', style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(
                    'فایل پشتیبان (با پسوند mbak.) را انتخاب کن. اگر آن را در ایتا '
                    'گرفته‌ای، اول در حافظه گوشی ذخیره‌اش کن. قبل از بازیابی '
                    'محتوای فایل به تو نشان داده می‌شود و تأیید می‌گیرد.',
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: busy == null ? _restore : null,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('انتخاب فایل و بازیابی'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('نکته‌ها', style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text('• هر چند روز یک بار پشتیبان بگیر و در ایتا نگه دار.'),
                  const Text(
                      '• هویت همین گوشی (نام، نقش، ورود) با بازیابی عوض نمی‌شود.'),
                  const Text(
                      '• روی گوشی جدید اول ثبت‌نام را با کد مغازه کامل کن، بعد بازیابی بزن.'),
                  const Text(
                      '• فایل پشتیبان فقط با همان نسخه برنامه بازیابی می‌شود.'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}