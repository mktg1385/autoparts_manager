import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'db/app_database.dart';
import 'models/category.dart';
import 'models/customer.dart';
import 'models/invoice.dart';
import 'models/product_filter.dart';
import 'models/sale_return.dart';
import 'repositories/category_repository.dart';
import 'repositories/customer_repository.dart';
import 'repositories/invoice_repository.dart';
import 'repositories/product_repository.dart';
import 'repositories/return_repository.dart';
import 'repositories/settings_repository.dart';
import 'services/image_service.dart';
import 'services/pdf_service.dart';
import 'sync/auto_sync.dart';
import 'sync/local_changes.dart';
import 'sync/peer_discovery.dart';
import 'sync/sync_apply.dart';
import 'sync/sync_crypto.dart' show SyncHeaders;
import 'sync/sync_models.dart';
import 'sync/sync_server.dart';
import 'sync/sync_service.dart';
import 'sync/sync_store.dart';

/// نسخه ساختار دیتابیس (باید با _dbVersion در app_database.dart یکی باشد).
/// دو گوشی با نسخه متفاوت همگام نمی‌شوند.
const int _kSyncDbVersion = 6;

final appDatabaseProvider =
    Provider<AppDatabase>((ref) => AppDatabase.instance);

final productRepositoryProvider = Provider<ProductRepository>(
  (ref) => ProductRepository(ref.watch(appDatabaseProvider)),
);

final categoryRepositoryProvider = Provider<CategoryRepository>(
  (ref) => CategoryRepository(ref.watch(appDatabaseProvider)),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(appDatabaseProvider)),
);

final invoiceRepositoryProvider = Provider<InvoiceRepository>(
  (ref) => InvoiceRepository(ref.watch(appDatabaseProvider)),
);

final customerRepositoryProvider = Provider<CustomerRepository>(
  (ref) => CustomerRepository(ref.watch(appDatabaseProvider)),
);

final returnRepositoryProvider = Provider<ReturnRepository>(
  (ref) => ReturnRepository(ref.watch(appDatabaseProvider)),
);

final imageServiceProvider = Provider<ImageService>((ref) => ImageService());

final pdfServiceProvider = Provider<PdfService>((ref) => PdfService());

/// شناسه و نقش این گوشی
final deviceSettingsProvider = FutureProvider<DeviceSettings>(
  (ref) => ref.watch(settingsRepositoryProvider).load(),
);

// -------------------------------------------------------------------
// همگام‌سازی
// -------------------------------------------------------------------

/// خواندن داده‌ها برای همگام‌سازی
final syncStoreProvider = Provider<SyncStore>(
  (ref) => SyncStore(
    openDb: () => ref.read(appDatabaseProvider).database,
    dbVersion: _kSyncDbVersion,
  ),
);

/// اعمال داده‌های دریافتی و پشتیبان‌گیری
final syncApplyProvider = Provider<SyncApply>(
  (ref) => SyncApply(openDb: () => ref.read(appDatabaseProvider).database),
);

/// بعد از همگام‌سازی (یا تغییر مهم مثل ابطال فاکتور) همه لیست‌ها را از نو می‌خواند.
/// استفاده: ref.read(refreshAllDataProvider)();
///
/// نوع این provider عمداً صریح نوشته شده تا حلقه وابستگی
/// refreshAllData ← syncService ← lastSyncs شکسته شود.
final Provider<void Function()> refreshAllDataProvider =
    Provider<void Function()>((ref) {
  return () {
    ref.invalidate(productsProvider);
    ref.invalidate(categoriesProvider);
    ref.invalidate(carModelsProvider);
    ref.invalidate(invoicesProvider);
    ref.invalidate(invoiceProvider);
    ref.invalidate(invoiceItemsProvider);
    ref.invalidate(returnableLinesProvider);
    ref.invalidate(invoiceReturnsProvider);
    ref.invalidate(returnItemsProvider);
    ref.invalidate(recentReturnsProvider);
    ref.invalidate(customersProvider);
    ref.invalidate(customerStatementProvider);
    ref.invalidate(shopInfoProvider);
    ref.invalidate(deviceSettingsProvider);
    ref.invalidate(syncStatsProvider);
    ref.invalidate(lastSyncsProvider);
  };
});

/// هسته همگام‌سازی (هم سمت سرور، هم سمت آغازکننده)
/// نوع صریح برای شکستن حلقه وابستگی (توضیح بالا)
final Provider<SyncService> syncServiceProvider =
    Provider<SyncService>((ref) {
  return SyncService(
    store: ref.watch(syncStoreProvider),
    apply: ref.watch(syncApplyProvider),
    loadDevice: () => ref.read(settingsRepositoryProvider).load(),
    openDb: () => ref.read(appDatabaseProvider).database,
    onDataChanged: () async {
      ref.read(refreshAllDataProvider)();
    },
  );
});

/// همگام‌سازی خودکار کم‌مصرف. به LocalChanges وصل می‌شود تا بعد از هر
/// تغییر محلی (که repositoryها اعلام می‌کنند) یک چرخه شروع شود.
final Provider<AutoSyncService> autoSyncProvider =
    Provider<AutoSyncService>((ref) {
  final auto = AutoSyncService(
    service: ref.read(syncServiceProvider),
    discovery: ref.read(peerDiscoveryProvider),
    openDb: () => ref.read(appDatabaseProvider).database,
    loadDevice: () => ref.read(settingsRepositoryProvider).load(),
  );
  LocalChanges.onChange = auto.nudge;
  ref.onDispose(() {
    LocalChanges.onChange = null;
    auto.dispose();
  });
  return auto;
});

/// سرور همگام‌سازی این گوشی (فقط وقتی برنامه باز است اجرا می‌شود)
final Provider<SyncServer> syncServerProvider = Provider<SyncServer>((ref) {
  final service = ref.read(syncServiceProvider);
  final auto = ref.read(autoSyncProvider);
  final server = SyncServer(
    infoProvider: () async {
      final d = await ref.read(deviceSettingsProvider.future);
      return {
        'deviceId': d.deviceId,
        'deviceName': d.deviceName,
        'role': d.role?.name ?? '',
      };
    },
    handler: (req) async {
      final reply = await service.handle(req);
      // فقط درخواست‌های احراز‌شده: IP این گوشی را برای دفعه بعد نگه دار
      if (reply.status == 200) {
        unawaited(auto.notePeer(
            req.headers[SyncHeaders.device] ?? '', req.remoteIp));
      }
      return reply;
    },
  );
  ref.onDispose(server.stop);
  return server;
});

/// آمار داده‌های این گوشی (برای صفحه همگام‌سازی)
final syncStatsProvider = FutureProvider.autoDispose<ShopSnapshotStats>(
  (ref) => ref.watch(syncStoreProvider).stats(),
);

/// آخرین همگام‌سازی با هر گوشی
final lastSyncsProvider = FutureProvider.autoDispose<List<LastSync>>(
  (ref) async {
    final dynamic raw = await ref.watch(syncServiceProvider).allLastSyncs();
    if (raw is Map) return raw.values.whereType<LastSync>().toList();
    if (raw is Iterable) return raw.whereType<LastSync>().toList();
    return <LastSync>[];
  },
);

/// پیدا کردن گوشی‌های دیگر در شبکه
final peerDiscoveryProvider =
    Provider<PeerDiscovery>((ref) => PeerDiscovery());

/// مسیر پوشه عکس‌ها
final imagesDirProvider = FutureProvider<String>(
  (ref) => ref.watch(imageServiceProvider).directoryPath(),
);

/// اطلاعات مغازه (سربرگ فاکتور)
final shopInfoProvider = FutureProvider<ShopInfo>(
  (ref) => ref.watch(settingsRepositoryProvider).loadShopInfo(),
);

/// لیست کالاها بر اساس جستجو، فیلتر و مرتب‌سازی
final productsProvider =
    FutureProvider.autoDispose.family<List<ProductWithStock>, ProductFilter>(
  (ref, filter) => ref.watch(productRepositoryProvider).list(filter),
);

/// دسته‌بندی‌ها با تعداد کالا
final categoriesProvider = FutureProvider.autoDispose<CategorySummary>(
  (ref) => ref.watch(categoryRepositoryProvider).summary(),
);

/// مدل‌های خودروی ثبت‌شده روی کالاها (برای فیلتر)
final carModelsProvider = FutureProvider.autoDispose<List<String>>(
  (ref) => ref.watch(productRepositoryProvider).carModels(),
);

/// لیست فاکتورها
final invoicesProvider = FutureProvider.autoDispose<List<Invoice>>(
  (ref) => ref.watch(invoiceRepositoryProvider).list(),
);

/// وضعیت تازه یک فاکتور (شامل ابطال)
final invoiceProvider =
    FutureProvider.autoDispose.family<Invoice?, String>(
  (ref, invoiceId) => ref.watch(invoiceRepositoryProvider).get(invoiceId),
);

/// ردیف‌های یک فاکتور
final invoiceItemsProvider =
    FutureProvider.autoDispose.family<List<InvoiceItem>, String>(
  (ref, invoiceId) => ref.watch(invoiceRepositoryProvider).items(invoiceId),
);

/// ردیف‌های یک فاکتور همراه با مقدار قبلاً برگشت‌شده
final returnableLinesProvider =
    FutureProvider.autoDispose.family<List<ReturnableLine>, String>(
  (ref, invoiceId) =>
      ref.watch(returnRepositoryProvider).returnableLines(invoiceId),
);

/// برگشتی‌های یک فاکتور
final invoiceReturnsProvider =
    FutureProvider.autoDispose.family<List<SaleReturn>, String>(
  (ref, invoiceId) => ref.watch(returnRepositoryProvider).forInvoice(invoiceId),
);

/// ردیف‌های یک برگشتی
final returnItemsProvider =
    FutureProvider.autoDispose.family<List<ReturnItem>, String>(
  (ref, returnId) => ref.watch(returnRepositoryProvider).items(returnId),
);

/// جدیدترین برگشتی‌ها
final recentReturnsProvider = FutureProvider.autoDispose<List<SaleReturn>>(
  (ref) => ref.watch(returnRepositoryProvider).recent(),
);

/// لیست مشتریان (باطری‌سازی‌ها) با مانده حساب
final customersProvider =
    FutureProvider.autoDispose.family<List<CustomerWithBalance>, String>(
  (ref, query) => ref.watch(customerRepositoryProvider).search(query),
);

/// صورت‌حساب یک مشتری
final customerStatementProvider =
    FutureProvider.autoDispose.family<CustomerStatement?, String>(
  (ref, customerId) =>
      ref.watch(customerRepositoryProvider).statement(customerId),
);