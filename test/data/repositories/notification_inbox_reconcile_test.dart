import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:webvault/core/constants/app_constants.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/data/models/notification_inbox_item.dart';
import 'package:webvault/data/repositories/notification_inbox_repository.dart';

class _InMemoryInboxDb implements Database {
  final List<Map<String, Object?>> pendingRows = <Map<String, Object?>>[];
  final List<Map<String, Object?>> inboxRows = <Map<String, Object?>>[];

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    if (table == AppDatabase.tablePendingBackupAlarms) {
      pendingRows.removeWhere((r) => r['alarm_id'] == values['alarm_id']);
      pendingRows.add(Map<String, Object?>.of(values));
      return pendingRows.length;
    }
    if (table == AppDatabase.tableNotificationInbox) {
      final exists = inboxRows.any((r) => r['id'] == values['id']);
      if (exists && conflictAlgorithm == ConflictAlgorithm.ignore) {
        return 0;
      }
      if (exists) {
        inboxRows.removeWhere((r) => r['id'] == values['id']);
      }
      inboxRows.add(Map<String, Object?>.of(values));
      return inboxRows.length;
    }
    throw UnimplementedError(table);
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (table == AppDatabase.tablePendingBackupAlarms) {
      if (where == 'site_id = ? AND trigger_at_ms <= ?') {
        final siteId = whereArgs![0]! as String;
        final nowMs = (whereArgs[1]! as num).toInt();
        final filtered = pendingRows
            .where(
              (r) =>
                  r['site_id'] == siteId &&
                  ((r['trigger_at_ms']! as num).toInt() <= nowMs),
            )
            .map((r) => Map<String, Object?>.of(r))
            .toList()
          ..sort(
            (a, b) => (a['trigger_at_ms']! as num)
                .toInt()
                .compareTo((b['trigger_at_ms']! as num).toInt()),
          );
        return filtered;
      }
      if (where == 'site_id = ?') {
        final siteId = whereArgs![0]! as String;
        return pendingRows
            .where((r) => r['site_id'] == siteId)
            .map((r) => Map<String, Object?>.of(r))
            .toList();
      }
    }
    if (table == AppDatabase.tableNotificationInbox) {
      if (where == 'site_id = ? AND (expires_at IS NULL OR expires_at <= 0)' &&
          whereArgs != null) {
        final siteId = whereArgs[0]! as String;
        return inboxRows
            .where(
              (r) =>
                  r['site_id'] == siteId &&
                  ((r['expires_at'] as num?)?.toInt() ?? 0) <= 0,
            )
            .map((r) => Map<String, Object?>.of(r))
            .toList();
      }
      if (where != null && where.startsWith('site_id = ?')) {
        final siteId = whereArgs![0]! as String;
        return inboxRows
            .where((r) {
              if (r['site_id'] != siteId) return false;
              if (where.contains('origin = ?') && whereArgs.length > 1) {
                return r['origin'] == whereArgs[1];
              }
              return true;
            })
            .map((r) => Map<String, Object?>.of(r))
            .toList();
      }
    }
    return const <Map<String, Object?>>[];
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    if (table == AppDatabase.tableNotificationInbox &&
        where == 'id = ?' &&
        whereArgs != null) {
      final id = whereArgs.first;
      var updated = 0;
      for (var i = 0; i < inboxRows.length; i++) {
        if (inboxRows[i]['id'] == id) {
          inboxRows[i] = <String, Object?>{...inboxRows[i], ...values};
          updated++;
        }
      }
      return updated;
    }
    return 0;
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async =>
      const <Map<String, Object?>>[];

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    if (table == AppDatabase.tablePendingBackupAlarms && whereArgs != null) {
      final before = pendingRows.length;
      if (where == 'alarm_id = ?') {
        pendingRows.removeWhere((r) => r['alarm_id'] == whereArgs.first);
      } else if (where != null && where.startsWith('alarm_id IN (')) {
        final ids = whereArgs.toSet();
        pendingRows.removeWhere((r) => ids.contains(r['alarm_id']));
      }
      return before - pendingRows.length;
    }
    if (table == AppDatabase.tableNotificationInbox &&
        where == 'site_id = ? AND expires_at > 0 AND expires_at <= ?' &&
        whereArgs != null) {
      final before = inboxRows.length;
      final siteId = whereArgs[0]! as String;
      final nowMs = (whereArgs[1]! as num).toInt();
      inboxRows.removeWhere(
        (r) =>
            r['site_id'] == siteId &&
            ((r['expires_at'] as num?)?.toInt() ?? 0) > 0 &&
            ((r['expires_at'] as num?)?.toInt() ?? 0) <= nowMs,
      );
      return before - inboxRows.length;
    }
    return 0;
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    return action(_InMemoryTransaction(this));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _InMemoryTransaction implements Transaction {
  _InMemoryTransaction(this._db);
  final _InMemoryInboxDb _db;

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) =>
      _db.insert(
        table,
        values,
        nullColumnHack: nullColumnHack,
        conflictAlgorithm: conflictAlgorithm,
      );

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) =>
      _db.update(
        table,
        values,
        where: where,
        whereArgs: whereArgs,
        conflictAlgorithm: conflictAlgorithm,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _InMemoryAppDb extends AppDatabase {
  _InMemoryAppDb(this._fakeDb);
  final _InMemoryInboxDb _fakeDb;

  @override
  Future<Database> get database async => _fakeDb;
}

void main() {
  test('skema v9 mendefinisikan expires_at dan membersihkan dot/Deteksi SPADA', () {
    expect(AppConstants.databaseVersion, 9);
    expect(AppDatabase.tablePendingBackupAlarms, 'pending_backup_alarms');
    expect(
      NotificationInboxItem.cleanReminderText(
        'Jadwal Jumat 12:50 - 13:30 • Deteksi SPADA.',
      ),
      'Jadwal Jumat 12:50 - 13:30.',
    );
    expect(
      NotificationInboxItem.cleanReminderText(
        'Tugas 1 • 3 tugas belum dikumpulkan.',
      ),
      'Tugas 1, 3 tugas belum dikumpulkan.',
    );
  });

  test(
    'reconcileDueBackupAlarms memindahkan alarm pengingat yg sudah jatuh tempo ke inbox secara idempoten',
    () async {
      final fakeDb = _InMemoryInboxDb();
      final repo = NotificationInboxRepository(_InMemoryAppDb(fakeDb));
      final baseMs = DateTime(2026, 12, 18, 12, 55).millisecondsSinceEpoch;

      // 1. Alarm jatuh tempo (12:45 dan 12:50) -> harus masuk inbox.
      await repo.upsertPendingBackupAlarm(
        alarmId: 101,
        siteId: 'spada-1',
        category: NotificationCategory.attendance,
        courseId: 'spada-1:52490',
        courseName: 'Integrasi Aplikasi Korporasi SI-A',
        title: 'Presensi Integrasi Aplikasi Korporasi Dimulai',
        body: 'Jadwal Jumat 12:50 - 13:30.',
        targetUrl: 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=991',
        triggerAtMs: baseMs - 10 * 60 * 1000,
      );

      // 2. Alarm masa depan (13:30) -> belum boleh dipindah.
      await repo.upsertPendingBackupAlarm(
        alarmId: 102,
        siteId: 'spada-1',
        category: NotificationCategory.attendance,
        courseId: 'spada-1:52490',
        courseName: 'Integrasi Aplikasi Korporasi SI-A',
        title: 'Presensi Berikutnya',
        body: 'Jadwal mendatang.',
        triggerAtMs: baseMs + 35 * 60 * 1000,
      );

      // 3. Alarm kadaluarsa > 14 hari -> dibersihkan tanpa masuk inbox.
      await repo.upsertPendingBackupAlarm(
        alarmId: 103,
        siteId: 'spada-1',
        category: NotificationCategory.task,
        title: 'Alarm Lama',
        body: 'Sudah lewat jauh.',
        triggerAtMs: baseMs - const Duration(days: 16).inMilliseconds,
      );

      final inserted = await repo.reconcileDueBackupAlarms('spada-1', baseMs);
      expect(inserted, 1);

      final all = await repo.getForSite('spada-1');
      final reminders = await repo.getForSite(
        'spada-1',
        origin: NotificationOrigin.appReminder,
      );
      expect(all, hasLength(1));
      expect(reminders, hasLength(1));
      expect(reminders.single.externalId, 'eval:spada-1:101');
      expect(reminders.single.cmid, '991');
      expect(reminders.single.isRead, isFalse);

      // Sisa di pending hanya alarm 102 (masa depan).
      expect(fakeDb.pendingRows, hasLength(1));
      expect(fakeDb.pendingRows.single['alarm_id'], 102);

      // Rekonsiliasi ulang idempoten.
      final secondRun = await repo.reconcileDueBackupAlarms('spada-1', baseMs);
      expect(secondRun, 0);

      // Hapus alarm yatim kecuali {999} -> mengembalikan 102 untuk dibatalkan OS.
      final stale = await repo.deletePendingBackupAlarmsExcept('spada-1', {999});
      expect(stale, [102]);
      expect(fakeDb.pendingRows, isEmpty);
    },
  );

  test(
    'purgeExpired menghapus riwayat resmi SPADA & pengingat tepat 1 bulan kalender per item secara mandiri',
    () async {
      final fakeDb = _InMemoryInboxDb();
      final repo = NotificationInboxRepository(_InMemoryAppDb(fakeDb));

      final dec1 = DateTime(2026, 12, 1, 9, 30).millisecondsSinceEpoch;
      final dec10 = DateTime(2026, 12, 10, 14, 0).millisecondsSinceEpoch;

      // Item 1: Resmi SPADA masuk 1 Des -> kadaluarsa 1 Jan.
      await repo.insertIfNew(
        NotificationInboxItem(
          id: NotificationInboxItem.makeId('spada-1', 'spada:dec1'),
          siteId: 'spada-1',
          origin: NotificationOrigin.spadaOfficial,
          category: NotificationCategory.forum,
          externalId: 'spada:dec1',
          title: 'Pengumuman 1 Des',
          body: 'Forum kelas',
          createdAt: dec1,
          receivedAt: dec1,
        ),
      );
      // Item 2: Pengingat aplikasi masuk 10 Des -> kadaluarsa 10 Jan.
      await repo.insertIfNew(
        NotificationInboxItem(
          id: NotificationInboxItem.makeId('spada-1', 'eval:spada-1:dec10'),
          siteId: 'spada-1',
          origin: NotificationOrigin.appReminder,
          category: NotificationCategory.attendance,
          externalId: 'eval:spada-1:dec10',
          title: 'Presensi 10 Des',
          body: 'Jadwal Kamis 08:00 - 09:40.',
          createdAt: dec10,
          receivedAt: dec10,
        ),
      );

      // Item 3: Baris legacy tanpa expires_at + masih punya "• Deteksi SPADA".
      fakeDb.inboxRows.add(<String, Object?>{
        'id': NotificationInboxItem.makeId('spada-1', 'eval:spada-1:legacy'),
        'site_id': 'spada-1',
        'origin': NotificationOrigin.appReminder.value,
        'category': NotificationCategory.attendance.value,
        'external_id': 'eval:spada-1:legacy',
        'title': 'Presensi Legacy',
        'body': 'Jadwal Jumat 12:50 - 13:30 • Deteksi SPADA.',
        'is_read': 0,
        'created_at': dec10,
        'received_at': dec10,
        'expires_at': 0,
      });

      // Tanggal 31 Des -> semua belum genap 1 bulan -> 0 terhapus, teks legacy bersih.
      final dec31 = DateTime(2026, 12, 31, 23, 59).millisecondsSinceEpoch;
      expect(await repo.purgeExpired('spada-1', dec31), 0);
      final beforeItems = await repo.getForSite('spada-1');
      expect(beforeItems, hasLength(3));
      final cleanedLegacy = beforeItems.firstWhere(
        (e) => e.externalId == 'eval:spada-1:legacy',
      );
      expect(cleanedLegacy.body, 'Jadwal Jumat 12:50 - 13:30.');
      expect(cleanedLegacy.body, isNot(contains('•')));

      // Tanggal 1 Jan jam 09:30 -> HANYA item 1 Des yang terhapus! Item 10 Des tetap ada.
      final jan1 = DateTime(2027, 1, 1, 9, 30).millisecondsSinceEpoch;
      expect(await repo.purgeExpired('spada-1', jan1), 1);
      final afterJan1 = await repo.getForSite('spada-1');
      expect(afterJan1.map((e) => e.externalId), isNot(contains('spada:dec1')));
      expect(afterJan1, hasLength(2));

      // Uji clamp akhir bulan: 31 Jan -> 28 Feb.
      final jan31 = DateTime(2027, 1, 31, 10, 0).millisecondsSinceEpoch;
      final feb28 = DateTime(2027, 2, 28, 10, 0).millisecondsSinceEpoch;
      expect(NotificationInboxItem.computeOneMonthExpiryMs(jan31), feb28);
    },
  );
}
