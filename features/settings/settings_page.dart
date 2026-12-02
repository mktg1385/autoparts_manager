import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/text_utils.dart';
import '../../data/providers.dart';
import '../../data/repositories/settings_repository.dart';
import '../../data/sync/background_sync.dart';
import '../backup/backup_page.dart';

/// تب «تنظیمات»: حساب کاربری، همگام‌سازی پس‌زمینه، پشتیبان‌گیری و اطلاعات مغازه
/// (اطلاعات مغازه و پشتیبان‌گیری را فقط ادمین می‌بیند/ویرایش می‌کند)
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage>
    with WidgetsBindingObserver {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  bool _loaded = false;
  bool _saving = false;

  // همگام‌سازی پس‌زمینه
  bool _bgBusy = false;
  bool? _ignoringBattery; // null = نامشخص

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _checkBattery();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // بعد از برگشتن از صفحه‌ی سیستم، وضعیت باتری دوباره خوانده شود
    if (state == AppLifecycleState.resumed) _checkBattery();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _load() async {
    final info = await ref.read(shopInfoProvider.future);
    if (!mounted) return;
    setState(() {
      _name.text = info.name;
      _phone.text = info.phone;
      _address.text = info.address;
      _loaded = true;
    });
  }

  /// وقتی اطلاعات مغازه از گوشی دیگر رسید، فرم را به‌روز می‌کند
  void _onShopInfoChanged(ShopInfo info) {
    if (!_loaded || _saving) return;
    if (_name.text != info.name) _name.text = info.name;
    if (_phone.text != info.phone) _phone.text = info.phone;
    if (_address.text != info.address) _address.text = info.address;
  }

  Future<void> _saveShop() async {
    if (_name.text.trim().isEmpty) {
      _toast('نام مغازه نمی‌تواند خالی باشد');
      return;
    }
    setState(() => _saving = true);

    await ref.read(settingsRepositoryProvider).saveShopInfo(
          ShopInfo(
            name: _name.text.trim(),
            phone: normalizeText(_phone.text),
            address: _address.text.trim(),
          ),
        );
    ref.invalidate(shopInfoProvider);

    if (!mounted) return;
    setState(() => _saving = false);
    _toast('اطلاعات مغازه ذخیره شد');
  }

  // ---------------------------------------------------------------
  // همگام‌سازی پس‌زمینه
  // ---------------------------------------------------------------

  Future<void> _checkBattery() async {
    if (!BackgroundSync.supported) return;
    try {
      final v = await FlutterForegroundTask.isIgnoringBatteryOptimizations;
      if (!mounted) return;
      setState(() => _ignoringBattery = v);
    } catch (_) {
      // وضعیت نامشخص می‌ماند
    }
  }

  Future<void> _requestBatteryExemption() async {
    try {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (_) {
      if (mounted) _toast('باز کردن تنظیمات باتری ممکن نشد');
    }
    await _checkBattery();
  }

  Future<void> _toggleBackground(bool value) async {
    if (_bgBusy) return;
    setState(() => _bgBusy = true);
    try {
      await ref.read(settingsRepositoryProvider).setBackgroundSync(value);
      // HomeShell با دیدن تغییر، سرویس را روشن/خاموش می‌کند
      ref.invalidate(deviceSettingsProvider);
    } finally {
      if (mounted) setState(() => _bgBusy = false);
    }
  }

  Future<void> _setHours(int from, int to) async {
    await ref.read(settingsRepositoryProvider).setWorkHours(from, to);
    ref.invalidate(deviceSettingsProvider);
  }

  String _hourLabel(int h) => '${h.toString().padLeft(2, '0')}:00';

  Widget _hourPicker({
    required String label,
    required int value,
    required bool enabled,
    required ValueChanged<int> onChanged,
  }) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        enabled: enabled,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value,
          isExpanded: true,
          items: [
            for (var h = 0; h < 24; h++)
              DropdownMenuItem(
                value: h,
                child: Text(
                  _hourLabel(h),
                  textDirection: TextDirection.ltr,
                ),
              ),
          ],
          onChanged: enabled
              ? (v) {
                  if (v != null) onChanged(v);
                }
              : null,
        ),
      ),
    );
  }

  Widget _backgroundCard(DeviceSettings d) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final allDay = d.workFrom == d.workTo;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.sync, color: scheme.primary),
                const SizedBox(width: 8),
                Text('همگام‌سازی در پس‌زمینه', style: textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 4),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('کار کردن حتی وقتی برنامه بسته است'),
              subtitle: const Text(
                'یک اعلان دائمی نمایش داده می‌شود و مصرف باتری کم است. '
                'برای گوشی فروشنده پیشنهاد می‌شود روشن باشد.',
              ),
              value: d.backgroundSync,
              onChanged: _bgBusy ? null : _toggleBackground,
            ),
            const Divider(),
            const SizedBox(height: 8),
            Text('ساعت کاری', style: textTheme.titleSmall),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _hourPicker(
                    label: 'از ساعت',
                    value: d.workFrom,
                    enabled: d.backgroundSync,
                    onChanged: (v) => _setHours(v, d.workTo),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _hourPicker(
                    label: 'تا ساعت',
                    value: d.workTo,
                    enabled: d.backgroundSync,
                    onChanged: (v) => _setHours(d.workFrom, v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              allDay
                  ? 'ساعت شروع و پایان برابر است؛ یعنی ۲۴ ساعته.'
                  : 'خارج از این ساعت‌ها گوشی دیگر همگام نمی‌شود '
                      'تا باتری کمتر مصرف شود.',
              style: textTheme.bodySmall,
            ),
            if (BackgroundSync.supported) ...[
              const SizedBox(height: 14),
              _batteryTile(),
              const SizedBox(height: 6),
              _miuiGuide(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _batteryTile() {
    final scheme = Theme.of(context).colorScheme;
    final ok = _ignoringBattery == true;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ok
            ? scheme.secondaryContainer.withValues(alpha: 0.5)
            : scheme.tertiaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            ok ? Icons.battery_charging_full : Icons.battery_alert_outlined,
            color: ok ? scheme.secondary : scheme.tertiary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              ok
                  ? 'برنامه از بهینه‌سازی باتری معاف است.'
                  : 'اگر اندروید برنامه را در پس‌زمینه می‌بندد، '
                      'معافیت از بهینه‌سازی باتری را بده.',
            ),
          ),
          if (!ok) ...[
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _requestBatteryExemption,
              child: const Text('معاف کن'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _miuiGuide() {
    Widget step(String n, String title, String body) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 12,
                child: Text(n, style: const TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text(body),
                  ],
                ),
              ),
            ],
          ),
        );

    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 4),
        leading: const Icon(Icons.phone_android),
        title: const Text('راهنمای گوشی‌های شیائومی / پوکو (MIUI)'),
        subtitle: const Text('اگر همگام‌سازی با برنامه‌ی بسته قطع می‌شود'),
        children: [
          step(
            '۱',
            'Autostart را روشن کن',
            'تنظیمات ← Apps ← Manage apps ← این برنامه ← Autostart',
          ),
          step(
            '۲',
            'Battery saver را روی No restrictions بگذار',
            'همان صفحه‌ی اطلاعات برنامه ← Battery saver ← No restrictions',
          ),
          step(
            '۳',
            'برنامه را در Recents قفل کن',
            'دکمه‌ی برنامه‌های اخیر را بزن، انگشتت را روی کارت این برنامه '
                'نگه دار و آیکن قفل را بزن.',
          ),
          const Text(
            'این تنظیمات را فقط یک بار لازم است انجام بدهی. '
            'اگر برنامه را با Force stop ببندی، سرویس تا باز شدن دوباره‌ی '
            'برنامه خاموش می‌ماند.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------
  // پشتیبان‌گیری و بازیابی (فقط ادمین)
  // ---------------------------------------------------------------

  Widget _backupCard() {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: CircleAvatar(
          backgroundColor: scheme.primaryContainer,
          child: Icon(Icons.backup_outlined, color: scheme.onPrimaryContainer),
        ),
        title: const Text('پشتیبان‌گیری و بازیابی'),
        subtitle: const Text(
          'ساخت یک فایل از همه‌ی اطلاعات برای ارسال در ایتا یا ذخیره، '
          'و بازگرداندن آن',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const BackupPage()),
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------
  // حساب کاربری
  // ---------------------------------------------------------------

  Future<void> _editProfile(DeviceSettings d) async {
    final nameC = TextEditingController(text: d.deviceName);
    final phoneC = TextEditingController(text: d.phone);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ویرایش مشخصات'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameC,
                decoration: const InputDecoration(
                  labelText: 'نام و نام خانوادگی',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phoneC,
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'شماره تماس',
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
              child: const Text('ذخیره')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final name = nameC.text.trim();
    final phone = normalizeText(phoneC.text);
    if (name.isEmpty) {
      _toast('نام نمی‌تواند خالی باشد');
      return;
    }
    if (!RegExp(r'^\d{10,11}$').hasMatch(phone)) {
      _toast('شماره تماس را درست وارد کن');
      return;
    }

    await ref
        .read(settingsRepositoryProvider)
        .updateProfile(displayName: name, phone: phone);
    ref.invalidate(deviceSettingsProvider);
    if (mounted) _toast('مشخصات ذخیره شد');
  }

  Future<void> _changePassword() async {
    final oldC = TextEditingController();
    final newC = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تغییر رمز'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: oldC,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'رمز فعلی',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: newC,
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
              child: const Text('تغییر')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    if (newC.text.length < 4) {
      _toast('رمز جدید حداقل ۴ کاراکتر باشد');
      return;
    }
    final done = await ref.read(settingsRepositoryProvider).changePassword(
          oldPassword: oldC.text,
          newPassword: newC.text,
        );
    if (!mounted) return;
    _toast(done ? 'رمز تغییر کرد' : 'رمز فعلی اشتباه است');
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('خروج از حساب'),
        content: const Text(
          'برای ورود دوباره به نام کاربری و رمز نیاز داری. '
          'اطلاعات برنامه پاک نمی‌شود.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('انصراف')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('خروج')),
        ],
      ),
    );
    if (ok != true) return;

    await ref.read(settingsRepositoryProvider).logout();
    ref.invalidate(deviceSettingsProvider);
  }

  Widget _accountCard(DeviceSettings d) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: scheme.primaryContainer,
                  child: Icon(
                    d.isAdmin
                        ? Icons.admin_panel_settings_outlined
                        : Icons.point_of_sale,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.deviceName.isEmpty ? 'بدون نام' : d.deviceName,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        d.isAdmin ? 'ادمین' : 'فروشنده',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'نام کاربری: ${d.username ?? '-'}',
              textDirection: TextDirection.rtl,
            ),
            Text('تلفن: ${d.phone.isEmpty ? '-' : d.phone}'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _editProfile(d),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('ویرایش مشخصات'),
                ),
                OutlinedButton.icon(
                  onPressed: _changePassword,
                  icon: const Icon(Icons.key_outlined),
                  label: const Text('تغییر رمز'),
                ),
                OutlinedButton.icon(
                  onPressed: _logout,
                  icon: const Icon(Icons.logout),
                  label: const Text('خروج از حساب'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // وقتی اطلاعات مغازه از همگام‌سازی عوض شد، فرم هم به‌روز شود
    ref.listen<AsyncValue<ShopInfo>>(shopInfoProvider, (prev, next) {
      final info = next.value;
      if (info != null) _onShopInfoChanged(info);
    });

    final device = ref.watch(deviceSettingsProvider).value;
    final isAdmin = device?.isAdmin ?? false;

    return Scaffold(
      appBar: AppBar(title: const Text('تنظیمات')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (device != null) _accountCard(device),
                if (device != null && BackgroundSync.supported) ...[
                  const SizedBox(height: 12),
                  _backgroundCard(device),
                ],
                if (isAdmin) ...[
                  const SizedBox(height: 12),
                  _backupCard(),
                ],
                const SizedBox(height: 20),
                Text(
                  'اطلاعات مغازه (روی سربرگ فاکتور چاپ می‌شود)',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _name,
                  enabled: isAdmin,
                  decoration: const InputDecoration(
                    labelText: 'نام مغازه',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _phone,
                  enabled: isAdmin,
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'تلفن',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _address,
                  enabled: isAdmin,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'آدرس',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                if (isAdmin)
                  FilledButton(
                    onPressed: _saving ? null : _saveShop,
                    child: _saving
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('ذخیره'),
                  )
                else
                  const Text('فقط ادمین می‌تواند این اطلاعات را تغییر دهد.'),
              ],
            ),
    );
  }
}