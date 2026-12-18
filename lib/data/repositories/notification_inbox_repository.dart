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

  /// Menghapus entri `notification_inbox` (baik resmi SPADA maupun pengingat)
  /// yang masa hidup 1 bulan kalendernya masing-masing telah habis per [nowMs],
  /// sekaligus melengkapi kolom `expires_at` pada baris lama pra-v9 secara ringkas.
  Future<int> purgeExpired(String siteId, int nowMs) async {
    final db = await _database.database;

    // Backfill eksisting pra-v9 satu kali dengan perhitungan bulan kalender tepat.
    final legacyRows = await db.query(
      _table,
      columns: const <String>['id', 'received_at', 'origin', 'title', 'body'],
      where: 'site_id = ? AND (expires_at IS NULL OR expires_at <= 0)',
      whereArgs: <Object?>[siteId],
    );
    if (legacyRows.isNotEmpty) {
      await db.transaction((txn) async {
        for (final row in legacyRows) {
          final id = row['id'] as String?;
          final rec = (row['received_at'] as num?)?.toInt() ?? 0;
          if (id == null) continue;
          final exp = NotificationInboxItem.computeOneMonthExpiryMs(
            rec > 0 ? rec : nowMs,
          );
          final origin = row['origin'] as String? ?? '';
          final updates = <String, Object?>{'expires_at': exp};
          if (origin != NotificationOrigin.spadaOfficial.value) {
            final cleanT =
                NotificationInboxItem.cleanReminderText(row['title'] as String? ?? '');
            final cleanB =
                NotificationInboxItem.cleanReminderText(row['body'] as String? ?? '');
            updates['title'] = cleanT;
            updates['body'] = cleanB;
          }
          await txn.update(
            _table,
            updates,
            where: 'id = ?',
            whereArgs: <Object?>[id],
          );
        }
      });
    }

    final deleted = await db.delete(
      _table,
      where: 'site_id = ? AND expires_at > 0 AND expires_at <= ?',
      whereArgs: <Object?>[siteId, nowMs],
    );
    if (deleted > 0) {
      try {
        await db.rawQuery('PRAGMA optimize');
      } catch (_) {}
    }
    return deleted;
  }

  Future<int> clearForSite(String siteId) async {
    final db = await _database.database;
    return db.delete(
      _table,
      where: 'site_id = ?',
      whereArgs: <Object?>[siteId],
    );
  }

  /// Menyimpan metadata alarm OS cadangan agar dapat direkonsiliasi otomatis ke
  /// kotak notifikasi segera setelah waktu pemicunya berlalu.
  Future<void> upsertPendingBackupAlarm({
    required int alarmId,
    required String siteId,
    required NotificationCategory category,
    String? courseId,
    String? courseName,
    required String title,
    required String body,
    String? targetUrl,
    required int triggerAtMs,
  }) async {
    final db = await _database.database;
    await db.insert(
      AppDatabase.tablePendingBackupAlarms,
      <String, Object?>{
        'alarm_id': alarmId,
        'site_id': siteId,
        'category': category.value,
        'course_id': courseId,
        'course_name': courseName,
        'title': title,
        'body': body,
        'target_url': targetUrl,
        'trigger_at_ms': triggerAtMs,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removePendingBackupAlarm(int alarmId) async {
    final db = await _database.database;
    await db.delete(
      AppDatabase.tablePendingBackupAlarms,
      where: 'alarm_id = ?',
      whereArgs: <Object?>[alarmId],
    );
  }

  /// Menghapus alarm tertunda yang tidak lagi termasuk dalam daftar [keepIds]
  /// (mis. sesi dihapus dosen / tugas sudah dikumpulkan) dan mengembalikan ID-nya
  /// agar OS AlarmManager ikut dibatalkan.
  Future<List<int>> deletePendingBackupAlarmsExcept(
    String siteId,
    Set<int> keepIds,
  ) async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tablePendingBackupAlarms,
      columns: const <String>['alarm_id'],
      where: 'site_id = ?',
      whereArgs: <Object?>[siteId],
    );
    final staleIds = <int>[];
    for (final row in rows) {
      final aid = (row['alarm_id'] as num?)?.toInt();
      if (aid != null && !keepIds.contains(aid)) {
        staleIds.add(aid);
      }
    }
    if (staleIds.isNotEmpty) {
      final placeholders = List<String>.filled(staleIds.length, '?').join(',');
      await db.delete(
        AppDatabase.tablePendingBackupAlarms,
        where: 'alarm_id IN ($placeholders)',
        whereArgs: staleIds,
      );
    }
    return staleIds;
  }

  /// Memindahkan seluruh alarm pengingat OS yang waktu pemicunya sudah lewat
  /// ke `notification_inbox` secara idempoten (memakai kunci `eval:<siteId>:<id>`).
  Future<int> reconcileDueBackupAlarms(
    String siteId,
    int nowMs, {
    Duration maxAge = const Duration(days: 14),
  }) async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tablePendingBackupAlarms,
      where: 'site_id = ? AND trigger_at_ms <= ?',
      whereArgs: <Object?>[siteId, nowMs],
      orderBy: 'trigger_at_ms ASC',
    );
    if (rows.isEmpty) return 0;

    final oldestAllowedMs = nowMs - maxAge.inMilliseconds;
    final itemsToInsert = <NotificationInboxItem>[];
    final processedIds = <int>[];

    for (final r in rows) {
      final aid = (r['alarm_id'] as num?)?.toInt();
      final triggerMs = (r['trigger_at_ms'] as num?)?.toInt() ?? 0;
      if (aid == null) continue;
      processedIds.add(aid);
      if (triggerMs < oldestAllowedMs) continue;

      final extId = 'eval:$siteId:$aid';
      final url = r['target_url'] as String?;
      final uri = url != null ? Uri.tryParse(url) : null;
      final cmid = uri?.queryParameters['id']?.trim();
      itemsToInsert.add(
        NotificationInboxItem(
          id: NotificationInboxItem.makeId(siteId, extId),
          siteId: siteId,
          origin: NotificationOrigin.appReminder,
          category: NotificationCategory.parse(
            r['category'] as String? ?? 'system',
          ),
          externalId: extId,
          cmid: (cmid != null && cmid.isNotEmpty) ? cmid : null,
          courseId: r['course_id'] as String?,
          courseName: r['course_name'] as String?,
          title: NotificationInboxItem.cleanReminderText(
            r['title'] as String? ?? '',
          ),
          body: NotificationInboxItem.cleanReminderText(
            r['body'] as String? ?? '',
          ),
          targetUrl: url,
          isRead: false,
          createdAt: triggerMs,
          receivedAt: nowMs,
          expiresAt: NotificationInboxItem.computeOneMonthExpiryMs(nowMs),
        ),
      );
    }

    var inserted = 0;
    if (itemsToInsert.isNotEmpty) {
      inserted = await insertAllSilent(itemsToInsert);
    }
    if (processedIds.isNotEmpty) {
      final placeholders =
          List<String>.filled(processedIds.length, '?').join(',');
      await db.delete(
        AppDatabase.tablePendingBackupAlarms,
        where: 'alarm_id IN ($placeholders)',
        whereArgs: processedIds,
      );
    }
    return inserted;
  }
}
