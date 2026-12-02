import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/text_utils.dart';
import '../db/app_database.dart';
import '../models/category.dart';
import '../sync/local_changes.dart';

class CategoryRepository {
  CategoryRepository(this._appDb);
  final AppDatabase _appDb;

  /// همه دسته‌ها با تعداد کالای هر کدام، و تعداد کالاهای بدون دسته
  Future<CategorySummary> summary() async {
    final db = await _appDb.database;

    final rows = await db.rawQuery('''
      SELECT c.*,
        (SELECT COUNT(*) FROM products p
         WHERE p.category_id = c.id AND p.is_deleted = 0) AS cnt
      FROM categories c
      WHERE c.is_deleted = 0
      ORDER BY c.sort_order, c.name COLLATE NOCASE
    ''');

    final uncategorized = Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM products '
          'WHERE is_deleted = 0 AND category_id IS NULL',
        )) ??
        0;
    final total = Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM products WHERE is_deleted = 0',
        )) ??
        0;

    return CategorySummary(
      items: rows
          .map((m) => CategoryWithCount(
                category: Category.fromMap(m),
                count: m['cnt'] as int,
              ))
          .toList(),
      uncategorized: uncategorized,
      total: total,
    );
  }

  /// آیا نام دیگری با همین نام وجود دارد؟
  Future<bool> _nameExists(DatabaseExecutor db, String name,
      {String? excludeId}) async {
    final rows = await db.query(
      'categories',
      columns: ['id'],
      where: 'is_deleted = 0 AND name = ? COLLATE NOCASE AND id != ?',
      whereArgs: [name, excludeId ?? ''],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// ساخت دسته جدید. اگر نام تکراری یا خالی باشد StateError پرتاب می‌شود.
  Future<void> add(String rawName, String deviceId) async {
    final name = normalizeText(rawName);
    if (name.isEmpty) throw StateError('نام دسته را وارد کن');

    final db = await _appDb.database;
    if (await _nameExists(db, name)) {
      throw StateError('این نام قبلاً استفاده شده است');
    }

    final maxRows = await db
        .rawQuery('SELECT COALESCE(MAX(sort_order), 0) AS m FROM categories');
    final order = (maxRows.first['m'] as int) + 1;

    await db.insert('categories', {
      'id': const Uuid().v4(),
      'name': name,
      'sort_order': order,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      'updated_by': deviceId,
      'is_deleted': 0,
    });
    LocalChanges.mark();
  }

  /// تغییر نام دسته. اگر نام تکراری یا خالی باشد StateError پرتاب می‌شود.
  Future<void> rename(String id, String rawName, String deviceId) async {
    final name = normalizeText(rawName);
    if (name.isEmpty) throw StateError('نام دسته را وارد کن');

    final db = await _appDb.database;
    if (await _nameExists(db, name, excludeId: id)) {
      throw StateError('این نام قبلاً استفاده شده است');
    }

    await db.update(
      'categories',
      {
        'name': name,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'updated_by': deviceId,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    LocalChanges.mark();
  }

  /// حذف نرم دسته. کالاهای آن «بدون دسته» می‌شوند.
  Future<void> delete(String id, String deviceId) async {
    final db = await _appDb.database;
    final now = DateTime.now().millisecondsSinceEpoch;

    await db.transaction((txn) async {
      await txn.update(
        'categories',
        {'is_deleted': 1, 'updated_at': now, 'updated_by': deviceId},
        where: 'id = ?',
        whereArgs: [id],
      );
      await txn.update(
        'products',
        {'category_id': null, 'updated_at': now, 'updated_by': deviceId},
        where: 'category_id = ?',
        whereArgs: [id],
      );
    });
    LocalChanges.mark();
  }
}