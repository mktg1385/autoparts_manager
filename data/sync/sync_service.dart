import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../repositories/settings_repository.dart';
import 'sync_apply.dart';
import 'sync_crypto.dart';
import 'sync_images.dart';
import 'sync_models.dart';
import 'sync_server.dart';
import 'sync_store.dart';

class _Reply {
  const _Reply(this.data, this.peerAdmin);

  final Map<String, dynamic> data;

  /// طرف مقابل با کد ادمین ثابت کرد که ادمین است
  final bool peerAdmin;
}

/// موتور همگام‌سازی: هم پاسخ‌دهی به درخواست‌های گوشی‌های دیگر ([handle])
/// و هم شروع همگام‌سازی با یک گوشی ([syncWith]).
class SyncService {
  SyncService({
    required this.store,
    required this.apply,
    required this.loadDevice,
    required this.openDb,
    required this.onDataChanged,
    SyncImages? images,
  }) : images = images ?? SyncImages(openDb: openDb);

  final SyncStore store;
  final SyncApply apply;
  final Future<DeviceSettings> Function() loadDevice;
  final Future<Database> Function() openDb;

  /// بعد از تغییر داده‌ها صدا زده می‌شود (برای invalidate همه Providerها)
  final void Function() onDataChanged;

  /// انتقال فایل عکس کالاها
  final SyncImages images;

  static const String _pathManifest = '/sync/manifest';
  static const String _pathIds = '/sync/ids';
  static const String _pathExchange = '/sync/exchange';
  static const String _pathImgNeed = '/sync/img-need';
  static const String _pathImgGet = '/sync/img-get';
  static const String _pathImgPut = '/sync/img-put';

  /// ترتیب اعمال جدول‌ها
  static const List<String> _tableOrder = [
    SyncKinds.categories,
    SyncKinds.customers,
    SyncKinds.products,
    SyncKinds.productCosts,
  ];

  /// آیا همگام‌سازی (سمت کلاینت) در حال اجراست
  final ValueNotifier<bool> running = ValueNotifier<bool>(false);

  /// متن مرحله فعلی برای نمایش در صفحه
  final ValueNotifier<String> stage = ValueNotifier<String>('');

  /// ۲۰۰ خط آخر لاگ (بدون کد مغازه و امضا)
  final ValueNotifier<List<String>> log = ValueNotifier<List<String>>(const []);

  // ----------------------------- لاگ -----------------------------

  String _two(int n) => n.toString().padLeft(2, '0');

  void _log(String message) {
    final t = DateTime.now();
    final line = '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}  $message';
    final next = [...log.value, line];
    log.value = next.length > 200 ? next.sublist(next.length - 200) : next;
  }

  void _setStage(String text) {
    stage.value = text;
  }

  // ----------------------------- کمکی‌ها -----------------------------

  static Map<String, dynamic> _map(Object? v) {
    if (v is Map<String, dynamic>) return v;
    if (v is Map) return Map<String, dynamic>.from(v);
    throw SyncException.badData();
  }

  static List<dynamic> _list(Object? v) => v is List ? v : const [];

  static List<String> _strings(Object? v, {int max = 1000000}) {
    if (v == null) return const [];
    if (v is! List) throw SyncException.badData();
    if (v.length > max) throw SyncException.tooBig();
    return [for (final e in v) if (e is String) e];
  }

  static Iterable<List<T>> _chunks<T>(List<T> list, int size) sync* {
    for (var i = 0; i < list.length; i += size) {
      yield list.sublist(i, i + size > list.length ? list.length : i + size);
    }
  }

  static int _status(String code) {
    switch (code) {
      case SyncErrorCode.auth:
        return 401;
      case SyncErrorCode.noCode:
        return 403;
      case SyncErrorCode.busy:
        return 409;
      case SyncErrorCode.tooBig:
        return 413;
      case SyncErrorCode.version:
        return 426;
      default:
        return 400;
    }
  }

  /// اعمال داده با قفل. اگر قفل گرفته بود چند بار کوتاه صبر می‌کند.
  Future<T> _withLock<T>(Future<T> Function() action) async {
    for (var i = 0;; i++) {
      try {
        return await SyncApply.exclusive(action);
      } on SyncException catch (e) {
        if (e.code != SyncErrorCode.busy || i >= 10) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  // ===========================================================================
  // سمت سرور: پاسخ به درخواست گوشی‌های دیگر
  // ===========================================================================

  Future<SyncReply> handle(SyncIncoming req) async {
    try {
      if (req.method != 'POST') return SyncReply.error(405, 'bad_method');

      final device = await loadDevice();
      final keys = SyncKeys.fromCodes(
        shopCode: device.shopCode,
        adminCode: device.adminCode,
        isAdminRole: device.isAdmin,
      );

      final peerId = req.headers[SyncHeaders.device];
      final time = int.tryParse(req.headers[SyncHeaders.time] ?? '');
      final sig = req.headers[SyncHeaders.sig];
      if (peerId == null || peerId.isEmpty || time == null || sig == null) {
        throw SyncException.auth();
      }

      SyncCrypto.checkClock(time);
      final ok = SyncCrypto.verifyRequest(
        keys,
        method: req.method,
        path: req.path,
        time: time,
        body: req.body,
        signature: sig,
      );
      if (!ok) throw SyncException.auth();

      final peerAdmin = SyncCrypto.verifyAdminProof(
          keys, sig, req.headers[SyncHeaders.admin]);
      final data = _map(SyncCrypto.unpackJson(req.body));

      final Map<String, Object?> out;
      switch (req.path) {
        case _pathManifest:
          out = await _onManifest(device, data);
          break;
        case _pathIds:
          out = await _onIds(device, data, peerAdmin);
          break;
        case _pathExchange:
          out = await _onExchange(device, data, peerAdmin);
          break;
        case _pathImgNeed:
          out = await _onImgNeed();
          break;
        case _pathImgGet:
          out = await _onImgGet(data);
          break;
        case _pathImgPut:
          out = await _onImgPut(data);
          break;
        default:
          return SyncReply.error(404, 'not_found');
      }
      return _signedReply(keys, req.path, sig, out);
    } on SyncException catch (e) {
      _log('درخواست رد شد (${e.code})');
      return SyncReply.error(_status(e.code), e.code);
    } catch (e) {
      _log('خطای سرور: $e');
      return SyncReply.error(500, 'internal');
    }
  }

  SyncReply _signedReply(
    SyncKeys keys,
    String path,
    String requestSig,
    Map<String, Object?> data,
  ) {
    final body = SyncCrypto.packJson(data);
    final time = DateTime.now().millisecondsSinceEpoch;
    final sig = SyncCrypto.signResponse(
      keys,
      status: 200,
      path: path,
      time: time,
      requestSig: requestSig,
      body: body,
    );
    final headers = <String, String>{
      SyncHeaders.time: '$time',
      SyncHeaders.sig: sig,
    };
    final proof = SyncCrypto.adminProof(keys, sig);
    if (proof != null) headers[SyncHeaders.admin] = proof;
    return SyncReply(200, body, headers);
  }

  Future<Map<String, Object?>> _onManifest(
    DeviceSettings device,
    Map<String, dynamic> data,
  ) async {
    final peer = SyncManifest.fromJson(_map(data['manifest']));
    final mine = await store.buildManifest(
      deviceId: device.deviceId,
      deviceName: device.deviceName,
      includeCosts: device.isAdmin,
    );
    mine.ensureCompatible(peer);
    return {'manifest': mine.toJson()};
  }

  Future<Map<String, Object?>> _onIds(
    DeviceSettings device,
    Map<String, dynamic> data,
    bool peerAdmin,
  ) async {
    final allowCosts = device.isAdmin && peerAdmin;

    final digests = <String, Object?>{};
    for (final t in _strings(data['tables'], max: 20)) {
      if (!SyncKinds.lwwTables.contains(t)) {
        throw SyncException.badData('جدول');
      }
      if (t == SyncKinds.productCosts && !allowCosts) continue;
      final d = await store.digest(t);
      digests[t] = {for (final e in d.entries) e.key: e.value.toJson()};
    }

    final eventIds = <String, Object?>{};
    final months = data['months'];
    if (months is Map) {
      for (final entry in months.entries) {
        final type = '${entry.key}';
        if (!SyncKinds.eventTypes.contains(type)) {
          throw SyncException.badData('نوع رویداد');
        }
        final perMonth = <String, Object?>{};
        for (final m in _strings(entry.value, max: 600)) {
          perMonth[m] = await store.eventIds(type, m);
        }
        eventIds[type] = perMonth;
      }
    }

    return {'digests': digests, 'eventIds': eventIds};
  }

  Future<Map<String, Object?>> _onExchange(
    DeviceSettings device,
    Map<String, dynamic> data,
    bool peerAdmin,
  ) async {
    final allowCosts = device.isAdmin && peerAdmin;
    final push = data['push'] is Map ? _map(data['push']) : <String, dynamic>{};
    final pull = data['pull'] is Map ? _map(data['pull']) : <String, dynamic>{};

    // ----- اعمال داده‌های ارسالی طرف مقابل -----
    final shop = push['shop'];
    final rows = push['rows'];
    final events = _list(push['events']);
    final hasPush = shop is Map ||
        (rows is Map && rows.isNotEmpty) ||
        events.isNotEmpty;

    if (hasPush) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final r = SyncResult(peerDeviceId: '', peerName: '', startedAt: now);
      final applied = await SyncApply.exclusive(() async {
        var n = 0;
        if (shop is Map) {
          if (await apply.applyShop(ShopSnapshot.fromJson(_map(shop)), r)) {
            n++;
          }
        }
        if (rows is Map) {
          for (final t in _tableOrder) {
            final list = _list(rows[t]);
            if (list.isEmpty) continue;
            n += await apply.applyRows(t, list,
                allowCosts: allowCosts, result: r);
          }
        }
        if (events.isNotEmpty) {
          n += await apply.applyEvents(events,
              isAdmin: device.isAdmin, keepCosts: allowCosts, result: r);
        }
        return n;
      });
      if (applied > 0) {
        _log('از گوشی مقابل دریافت شد: ${r.summaryText()}');
        onDataChanged();
      }
    }

    // ----- ارسال داده‌های درخواستی -----
    final rowsOut = <String, Object?>{};
    final pullRows = pull['rows'];
    if (pullRows is Map) {
      for (final t in _tableOrder) {
        if (pullRows[t] == null) continue;
        rowsOut[t] = await store.readRows(
          t,
          _strings(pullRows[t], max: 1000),
          allowCosts: allowCosts,
        );
      }
    }

    final eventsOut = <Map<String, Object?>>[];
    final pullEvents = pull['events'];
    if (pullEvents is Map) {
      for (final entry in pullEvents.entries) {
        final type = '${entry.key}';
        if (!SyncKinds.eventTypes.contains(type)) {
          throw SyncException.badData('نوع رویداد');
        }
        eventsOut.addAll(await store.buildEvents(
          type,
          _strings(entry.value, max: 1000),
          allowCosts: allowCosts,
        ));
      }
    }

    Object? shopOut;
    if (pull['shop'] == true) {
      shopOut = (await store.readShop())?.toJson();
    }

    return {'rows': rowsOut, 'events': eventsOut, 'shop': shopOut};
  }

  // ----------------------------- عکس‌ها (سمت سرور) -----------------------------

  /// کدام عکس‌های کالاهای من روی دیسک نیست و کدام‌ها هست
  Future<Map<String, Object?>> _onImgNeed() async {
    final s = await images.scan();
    return {'need': s.missing, 'has': s.present};
  }

  /// فایل عکس‌های درخواستی را (تا سقف حجم یک دسته) می‌دهد
  Future<Map<String, Object?>> _onImgGet(Map<String, dynamic> data) async {
    final names = _strings(data['names'], max: 50);
    final files = await images.read(names);
    return {'files': files};
  }

  /// عکس‌های ارسالی را فقط اگر یکی از کالاهای من به آن اشاره کند و
  /// هنوز روی دیسک نباشد ذخیره می‌کند
  Future<Map<String, Object?>> _onImgPut(Map<String, dynamic> data) async {
    final allowed = (await images.scan()).missing.toSet();
    final saved = await images.save(data['files'], allowed: allowed);
    if (saved.isNotEmpty) {
      _log('${saved.length} عکس از گوشی مقابل دریافت شد');
      onDataChanged();
    }
    return {'saved': saved};
  }

  // ===========================================================================
  // سمت کلاینت: همگام‌سازی با یک گوشی
  // ===========================================================================

  /// همگام‌سازی دوطرفه با گوشی‌ای که در [ip] است
  Future<SyncResult> syncWith(String ip) async {
    if (running.value) {
      throw const SyncException('busy', 'همگام‌سازی دیگری در حال اجراست.');
    }
    running.value = true;
    try {
      return await _run(ip);
    } on SyncException catch (e) {
      _log('خطا: ${e.message}');
      rethrow;
    } catch (e) {
      _log('خطای غیرمنتظره: $e');
      throw SyncException('internal', 'خطای غیرمنتظره در همگام‌سازی: $e');
    } finally {
      running.value = false;
      stage.value = '';
    }
  }

  Future<SyncResult> _run(String ip) async {
    final device = await loadDevice();
    final keys = SyncKeys.fromCodes(
      shopCode: device.shopCode,
      adminCode: device.adminCode,
      isAdminRole: device.isAdmin,
    );
    final startedAt = DateTime.now().millisecondsSinceEpoch;

    // ----- ۱) Manifest -----
    _setStage('در حال اتصال...');
    _log('شروع همگام‌سازی با $ip');

    final mine = await store.buildManifest(
      deviceId: device.deviceId,
      deviceName: device.deviceName,
      includeCosts: device.isAdmin,
    );
    final r1 = await _post(
        ip, keys, device, _pathManifest, {'manifest': mine.toJson()});
    final theirs = SyncManifest.fromJson(_map(r1.data['manifest']));
    mine.ensureCompatible(theirs);
    if (theirs.deviceId == device.deviceId) {
      throw SyncException.badData('این گوشی همان گوشی خودت است');
    }

    final allowCosts = device.isAdmin && r1.peerAdmin;
    final result = SyncResult(
      peerDeviceId: theirs.deviceId,
      peerName: theirs.deviceName,
      startedAt: startedAt,
    );
    _log('متصل شد: ${theirs.deviceName} '
        '(${allowCosts ? 'تبادل قیمت خرید فعال' : 'بدون قیمت خرید'})');

    try {
      // ----- ۲) تشخیص تفاوت‌ها -----
      _setStage('در حال مقایسه داده‌ها...');

      final tablesToCheck = [
        for (final t in SyncKinds.lwwTables)
          if ((t != SyncKinds.productCosts || allowCosts) &&
              mine.tableDiffers(theirs, t))
            t,
      ];
      final months = <String, List<String>>{};
      for (final type in SyncKinds.eventTypes) {
        final m = mine.differingMonths(theirs, type);
        if (m.isNotEmpty) months[type] = m;
      }
      final shopPull = theirs.shopUpdatedAt > mine.shopUpdatedAt;
      final shopPush = mine.shopUpdatedAt > theirs.shopUpdatedAt;

      final pullRows = <String, List<String>>{};
      final pushRows = <String, List<String>>{};
      final pullEvents = <String, List<String>>{};
      final pushEvents = <String, List<String>>{};

      if (tablesToCheck.isNotEmpty || months.isNotEmpty) {
        final r2 = await _post(ip, keys, device, _pathIds, {
          'tables': tablesToCheck,
          'months': months,
        });

        final digests = r2.data['digests'] is Map
            ? _map(r2.data['digests'])
            : <String, dynamic>{};
        for (final t in tablesToCheck) {
          final raw = digests[t];
          final theirDigest = <String, RowStamp>{};
          if (raw is Map) {
            raw.forEach((id, v) => theirDigest['$id'] = RowStamp.fromJson(v));
          }
          final myDigest = await store.digest(t);

          final pull = <String>[];
          final push = <String>[];
          theirDigest.forEach((id, s) {
            final m = myDigest[id];
            if (m == null || s.isNewerThan(m)) pull.add(id);
          });
          myDigest.forEach((id, s) {
            final o = theirDigest[id];
            if (o == null || s.isNewerThan(o)) push.add(id);
          });
          if (pull.isNotEmpty) pullRows[t] = pull;
          if (push.isNotEmpty) pushRows[t] = push;
        }

        final idsByType = r2.data['eventIds'] is Map
            ? _map(r2.data['eventIds'])
            : <String, dynamic>{};
        for (final entry in months.entries) {
          final type = entry.key;
          final perMonth = idsByType[type] is Map
              ? _map(idsByType[type])
              : <String, dynamic>{};
          final pull = <String>[];
          final push = <String>[];
          for (final month in entry.value) {
            final theirIds = _strings(perMonth[month]).toSet();
            final myIds = (await store.eventIds(type, month)).toSet();
            pull.addAll(theirIds.difference(myIds));
            push.addAll(myIds.difference(theirIds));
          }
          if (pull.isNotEmpty) pullEvents[type] = pull;
          if (push.isNotEmpty) pushEvents[type] = push;
        }
      }

      // ----- ۳) ارسال -----
      if (shopPush) {
        final s = await store.readShop();
        if (s != null) {
          _setStage('ارسال اطلاعات مغازه...');
          await _post(ip, keys, device, _pathExchange, {
            'push': {'shop': s.toJson()},
          });
          result.countPushed(SyncKinds.shop);
        }
      }

      for (final t in _tableOrder) {
        final ids = pushRows[t];
        if (ids == null) continue;
        var sent = 0;
        for (final chunk in _chunks(ids, SyncStore.batchSize)) {
          _setStage('ارسال ${SyncKinds.label(t)} ($sent از ${ids.length})');
          final rows = await store.readRows(t, chunk, allowCosts: allowCosts);
          sent += chunk.length;
          if (rows.isEmpty) continue;
          await _post(ip, keys, device, _pathExchange, {
            'push': {
              'rows': {t: rows},
            },
          });
          result.countPushed(t, rows.length);
        }
      }

      for (final type in SyncKinds.eventTypes) {
        final ids = pushEvents[type];
        if (ids == null) continue;
        var sent = 0;
        for (final chunk in _chunks(ids, SyncStore.batchSize)) {
          _setStage('ارسال ${SyncKinds.label(type)} ($sent از ${ids.length})');
          final events =
              await store.buildEvents(type, chunk, allowCosts: allowCosts);
          sent += chunk.length;
          if (events.isEmpty) continue;
          await _post(ip, keys, device, _pathExchange, {
            'push': {'events': events},
          });
          result.countPushed(type, events.length);
        }
      }

      // ----- ۴) دریافت -----
      if (shopPull) {
        _setStage('دریافت اطلاعات مغازه...');
        final r = await _post(ip, keys, device, _pathExchange, {
          'pull': {'shop': true},
        });
        final sj = r.data['shop'];
        if (sj is Map) {
          await _withLock(
              () => apply.applyShop(ShopSnapshot.fromJson(_map(sj)), result));
        }
      }

      for (final t in _tableOrder) {
        final ids = pullRows[t];
        if (ids == null) continue;
        var got = 0;
        for (final chunk in _chunks(ids, SyncStore.batchSize)) {
          _setStage('دریافت ${SyncKinds.label(t)} ($got از ${ids.length})');
          final r = await _post(ip, keys, device, _pathExchange, {
            'pull': {
              'rows': {t: chunk},
            },
          });
          final rowsMap = r.data['rows'];
          final list = rowsMap is Map ? _list(rowsMap[t]) : const <dynamic>[];
          got += chunk.length;
          if (list.isEmpty) continue;
          await _withLock(() => apply.applyRows(t, list,
              allowCosts: allowCosts, result: result));
        }
      }

      for (final type in SyncKinds.eventTypes) {
        final ids = pullEvents[type];
        if (ids == null) continue;
        var got = 0;
        for (final chunk in _chunks(ids, SyncStore.batchSize)) {
          _setStage('دریافت ${SyncKinds.label(type)} ($got از ${ids.length})');
          final r = await _post(ip, keys, device, _pathExchange, {
            'pull': {
              'events': {type: chunk},
            },
          });
          final list = _list(r.data['events']);
          got += chunk.length;
          if (list.isEmpty) continue;
          await _withLock(() => apply.applyEvents(list,
              isAdmin: device.isAdmin,
              keepCosts: allowCosts,
              result: result));
        }
      }

      // ----- ۵) عکس‌ها (بعد از اعمال داده‌ها، تا نام‌ها روی دیتابیس باشند) -----
      await _syncImages(ip, keys, device, result);

      // ----- ۶) پایان -----
      result.finishedAt = DateTime.now().millisecondsSinceEpoch;
      await _saveLastSync(LastSync(
        peerDeviceId: theirs.deviceId,
        peerName: theirs.deviceName,
        at: result.finishedAt,
        summary: result.summaryText(),
      ));
      for (final w in result.warnings) {
        _log('هشدار: $w');
      }
      _log('پایان: ${result.summaryText()} (${result.durationMs} میلی‌ثانیه)');
      return result;
    } finally {
      // حتی اگر وسط کار خطا شود، آنچه دریافت شده در صفحه‌ها دیده شود
      if (result.totalPulled > 0) onDataChanged();
    }
  }

  // ----------------------------- عکس‌ها (سمت کلاینت) -----------------------------

  /// انتقال دوطرفه فایل عکس‌ها. خطا در این مرحله کل همگام‌سازی را خراب
  /// نمی‌کند و فقط یک هشدار ثبت می‌شود.
  Future<void> _syncImages(
    String ip,
    SyncKeys keys,
    DeviceSettings device,
    SyncResult result,
  ) async {
    try {
      _setStage('بررسی عکس‌ها...');
      final r = await _post(
          ip, keys, device, _pathImgNeed, const <String, Object?>{});
      final theirNeed = _strings(r.data['need'], max: 100000).toSet();
      final theirHas = _strings(r.data['has'], max: 100000).toSet();

      final mine = await images.scan();
      final toGet = [
        for (final n in mine.missing)
          if (theirHas.contains(n)) n,
      ];
      final toPut = [
        for (final n in mine.present)
          if (theirNeed.contains(n)) n,
      ];

      final lost = mine.missing.where((n) => !theirHas.contains(n)).length;
      if (lost > 0) {
        _log('$lost عکس کالا روی هیچ‌کدام از دو گوشی پیدا نشد');
      }

      // ----- دریافت -----
      var pending = toGet;
      var received = 0;
      for (var pass = 0; pass < 3 && pending.isNotEmpty; pass++) {
        final failed = <String>[];
        for (final chunk in _chunks(pending, SyncImages.batchCount)) {
          _setStage('دریافت عکس‌ها ($received از ${toGet.length})');
          final res = await _post(ip, keys, device, _pathImgGet, {
            'names': chunk,
          });
          final saved = await images.save(res.data['files'],
              allowed: chunk.toSet());
          received += saved.length;
          result.countPulled(SyncKinds.image, saved.length);
          final savedSet = saved.toSet();
          failed.addAll(chunk.where((n) => !savedSet.contains(n)));
        }
        if (failed.length == pending.length) break;
        pending = failed;
      }

      // ----- ارسال -----
      var left = toPut;
      var sent = 0;
      for (var pass = 0; pass < 3 && left.isNotEmpty; pass++) {
        final failed = <String>[];
        for (final chunk in _chunks(left, SyncImages.batchCount)) {
          _setStage('ارسال عکس‌ها ($sent از ${toPut.length})');
          final files = await images.read(chunk);
          if (files.isEmpty) {
            failed.addAll(chunk);
            continue;
          }
          final res = await _post(ip, keys, device, _pathImgPut, {
            'files': files,
          });
          final saved = _strings(res.data['saved'], max: 1000).toSet();
          sent += saved.length;
          result.countPushed(SyncKinds.image, saved.length);
          failed.addAll(chunk.where((n) => !saved.contains(n)));
        }
        if (failed.length == left.length) break;
        left = failed;
      }
    } on SyncException catch (e) {
      result.warnings.add('انتقال عکس‌ها کامل نشد: ${e.message}');
    } catch (e) {
      result.warnings.add('انتقال عکس‌ها کامل نشد: $e');
    }
  }

  // ----------------------------- HTTP کلاینت -----------------------------

  Future<_Reply> _post(
    String ip,
    SyncKeys keys,
    DeviceSettings device,
    String path,
    Map<String, Object?> payload,
  ) async {
    for (var attempt = 0;; attempt++) {
      try {
        return await _postOnce(ip, keys, device, path, payload);
      } on SyncException catch (e) {
        if (e.code == SyncErrorCode.busy && attempt < 2) {
          _log('گوشی مقابل مشغول است؛ ۳ ثانیه صبر می‌کنم...');
          await Future<void>.delayed(const Duration(seconds: 3));
          continue;
        }
        rethrow;
      }
    }
  }

  Future<_Reply> _postOnce(
    String ip,
    SyncKeys keys,
    DeviceSettings device,
    String path,
    Map<String, Object?> payload,
  ) async {
    final body = SyncCrypto.packJson(payload);
    final time = DateTime.now().millisecondsSinceEpoch;
    final sig = SyncCrypto.signRequest(keys,
        method: 'POST', path: path, time: time, body: body);

    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 5);

    try {
      final req = await client
          .postUrl(Uri.parse('http://$ip:${SyncServer.port}$path'))
          .timeout(const Duration(seconds: 10));
      req.headers.contentType = ContentType.binary;
      req.headers.set(SyncHeaders.device, device.deviceId);
      req.headers.set(SyncHeaders.time, '$time');
      req.headers.set(SyncHeaders.sig, sig);
      final proof = SyncCrypto.adminProof(keys, sig);
      if (proof != null) req.headers.set(SyncHeaders.admin, proof);
      req.contentLength = body.length;
      req.add(body);

      final res = await req.close().timeout(const Duration(seconds: 90));
      final bytes = await _readAll(res).timeout(const Duration(seconds: 90));

      if (res.statusCode != 200) {
        throw _errorFor(res.headers.value('x-error') ?? '', res.statusCode);
      }

      final resTime = int.tryParse(res.headers.value(SyncHeaders.time) ?? '');
      final resSig = res.headers.value(SyncHeaders.sig);
      if (resTime == null || resSig == null) throw SyncException.auth();

      SyncCrypto.checkClock(resTime);
      final ok = SyncCrypto.verifyResponse(
        keys,
        status: 200,
        path: path,
        time: resTime,
        requestSig: sig,
        body: bytes,
        signature: resSig,
      );
      if (!ok) throw SyncException.auth();

      final peerAdmin = keys.isAdmin &&
          SyncCrypto.verifyAdminProof(
              keys, resSig, res.headers.value(SyncHeaders.admin));

      return _Reply(_map(SyncCrypto.unpackJson(bytes)), peerAdmin);
    } on SyncException {
      rethrow;
    } on TimeoutException {
      throw SyncException.network('زمان انتظار تمام شد');
    } on SocketException catch (e) {
      throw SyncException.network(e.message);
    } on HttpException catch (e) {
      throw SyncException.network(e.message);
    } finally {
      client.close(force: true);
    }
  }

  Future<Uint8List> _readAll(HttpClientResponse res) async {
    final b = BytesBuilder(copy: false);
    await for (final chunk in res) {
      b.add(chunk);
      if (b.length > kMaxBodyBytes) throw SyncException.tooBig();
    }
    return b.takeBytes();
  }

  SyncException _errorFor(String code, int status) {
    switch (code) {
      case SyncErrorCode.clock:
        return SyncException.clock();
      case SyncErrorCode.auth:
        return SyncException.auth();
      case SyncErrorCode.noCode:
        return const SyncException(
          SyncErrorCode.noCode,
          'کد مغازه روی گوشی مقابل ثبت نشده است.',
        );
      case SyncErrorCode.busy:
        return SyncException.busy();
      case SyncErrorCode.version:
        return SyncException.version('گوشی مقابل نسخه دیگری دارد');
      case SyncErrorCode.badData:
        return SyncException.badData('گوشی مقابل داده را نپذیرفت');
      case SyncErrorCode.tooBig:
        return SyncException.tooBig();
      default:
        return SyncException.network('پاسخ نامعتبر ($status)');
    }
  }

  // ----------------------------- آخرین همگام‌سازی -----------------------------

  Future<void> _saveLastSync(LastSync s) async {
    final db = await openDb();
    await db.insert(
      'app_settings',
      {'key': 'sync_at_${s.peerDeviceId}', 'value': s.encode()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// آخرین همگام‌سازی موفق با یک گوشی
  Future<LastSync?> lastSyncOf(String peerDeviceId) async {
    final db = await openDb();
    final rows = await db.query('app_settings',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: ['sync_at_$peerDeviceId'],
        limit: 1);
    if (rows.isEmpty) return null;
    return LastSync.decode(rows.first['value'] as String?);
  }

  /// همه همگام‌سازی‌های ثبت‌شده، جدیدترین اول
  Future<List<LastSync>> allLastSyncs() async {
    final db = await openDb();
    final rows = await db.query('app_settings',
        columns: ['value'], where: "key LIKE 'sync_at_%'");
    final list = <LastSync>[
      for (final r in rows)
        if (LastSync.decode(r['value'] as String?) case final s?) s,
    ];
    list.sort((a, b) => b.at.compareTo(a.at));
    return list;
  }
}