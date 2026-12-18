import 'package:sqflite/sqflite.dart';

import '../../core/database/app_database.dart';
import '../models/notification_inbox_item.dart';

/// Repositori SQLite untuk riwayat notifikasi terpadu (`notification_inbox`)
/// dengan penyisipan idempoten berbasis indeks unik `(site_id, external_id)`.
class NotificationInboxRepository {
  NotificationInboxRepository(this._database);

  final AppDatabase _database;

  static const String _table = AppDatabase.tableNotificationInbox;

  /// Menyisipkan satu entri hanya jika belum ada `(site_id, external_id)`.
  /// Mengembalikan `true` jika benar-benar baris baru.
  Future<bool> insertIfNew(NotificationInboxItem item) async {
    final db = await _database.database;
    final rowId = await db.insert(
      _table,
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return rowId != 0;
  }

  /// Menyisipkan banyak entri sekaligus secara senyap (idempoten).
  /// Mengembalikan jumlah baris baru yang benar-benar masuk.
  Future<int> insertAllSilent(List<NotificationInboxItem> items) async {
    if (items.isEmpty) return 0;
    final db = await _database.database;
    var inserted = 0;
    await db.transaction((txn) async {
      for (final item in items) {
        final rowId = await txn.insert(
          _table,
          item.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (rowId != 0) inserted++;
      }
    });
    return inserted;
  }

  Future<bool> hasAnyForSite(String siteId) async {
    final db = await _database.database;
    final rows = await db.query(
      _table,
      columns: const <String>['id'],
      where: 'site_id = ?',
      whereArgs: <Object?>[siteId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> hasByExternalId(String siteId, String externalId) async {
    final db = await _database.database;
    final rows = await db.query(
      _table,
      columns: const <String>['id'],
      where: 'site_id = ? AND external_id = ?',
      whereArgs: <Object?>[siteId, externalId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> hasActivityOrReminderForCmid(
    String siteId,
    String cmid,
  ) async {
    final db = await _database.database;
    final rows = await db.query(
      _table,
      columns: const <String>['id'],
      where:
          'site_id = ? AND cmid = ? AND origin != ?',
      whereArgs: <Object?>[
        siteId,
        cmid,
        NotificationOrigin.spadaOfficial.value,
      ],
      limit: 1,
    );
    if (rows.isNotEmpty) return true;

    final seenRows = await db.query(
      AppDatabase.tableSeenNotifications,
      columns: const <String>['hash_id'],
      where: 'site_id = ? AND external_id = ?',
      whereArgs: <Object?>[siteId, 'item:$cmid'],
      limit: 1,
    );
    return seenRows.isNotEmpty;
  }

  /// Mengecek apakah lonceng resmi SPADA sudah lebih dulu mengirim notifikasi
  /// aktivitas/pengingat (selain tanda terima/nilai/forum) untuk `cmid` ini
  /// agar pemindai matkul tidak membunyikan notifikasi kedua untuk item sama.
  Future<bool> hasOfficialActivityAlertForCmid(
    String siteId,
    String cmid,
  ) async {
    final db = await _database.database;
    final rows = await db.query(
      _table,
      columns: const <String>['id'],
      where:
          'site_id = ? AND cmid = ? AND origin = ? AND category IN (?, ?, ?)',
      whereArgs: <Object?>[
        siteId,
        cmid,
        NotificationOrigin.spadaOfficial.value,
        NotificationCategory.task.value,
        NotificationCategory.material.value,
        NotificationCategory.attendance.value,
      ],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<List<NotificationInboxItem>> getForSite(
    String siteId, {
    NotificationOrigin? origin,
    bool officialOnly = false,
    bool appOnly = false,
    int limit = 250,
  }) async {
    final db = await _database.database;
    var where = 'site_id = ?';
    final args = <Object?>[siteId];
    if (origin != null) {
      where = '$where AND origin = ?';
      args.add(origin.value);
    } else if (officialOnly) {
      where = '$where AND origin = ?';
      args.add(NotificationOrigin.spadaOfficial.value);
    } else if (appOnly) {
      where = '$where AND origin != ?';
      args.add(NotificationOrigin.spadaOfficial.value);
    }
    final rows = await db.query(
      _table,
      where: where,
      whereArgs: args,
      orderBy: 'created_at DESC, received_at DESC',
      limit: limit,
    );
    return rows.map(NotificationInboxItem.fromMap).toList(growable: false);
  }

  Future<int> unreadCountForSite(String siteId) async {
    final db = await _database.database;
    final raw = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT COUNT(*) FROM $_table WHERE site_id = ? AND is_read = 0',
        <Object?>[siteId],
      ),
    );
    return raw ?? 0;
  }

  Future<void> markRead(String id) async {
    final db = await _database.database;
    await db.update(
      _table,
      const <String, Object?>{'is_read': 1},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  Future<void> markAllRead(String siteId) async {
    final db = await _database.database;
    await db.update(
      _table,
      const <String, Object?>{'is_read': 1},
      where: 'site_id = ? AND is_read = 0',
      whereArgs: <Object?>[siteId],
    );
  }

  Future<void> markRemoteNotificationRead(
    String siteId,
    int remoteNotificationId,
  ) async {
    final db = await _database.database;
    await db.update(
      _table,
      const <String, Object?>{'is_read': 1},
      where: 'site_id = ? AND remote_notification_id = ?',
      whereArgs: <Object?>[siteId, remoteNotificationId],
    );
  }

  Future<int> pruneExcess(String siteId, {int keepLatest = 300}) async {
    final db = await _database.database;
    return db.rawDelete(
      '''
DELETE FROM $_table
WHERE site_id = ?
  AND is_read = 1
  AND id NOT IN (
    SELECT id FROM $_table
    WHERE site_id = ?
    ORDER BY created_at DESC, received_at DESC
    LIMIT ?
  )
''',
      <Object?>[siteId, siteId, keepLatest],
    );
  }

  Future<int> clearForSite(String siteId) async {
    final db = await _database.database;
    return db.delete(
      _table,
      where: 'site_id = ?',
      whereArgs: <Object?>[siteId],
    );
  }
}
