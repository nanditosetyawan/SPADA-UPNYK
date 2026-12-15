import '../../core/constants/app_constants.dart';
import '../../core/database/app_database.dart';
import '../../core/utils/hash_utils.dart';
import '../models/web_notification_payload.dart';

/// Deduplikasi `seen_notifications` dan pembersihan data lama.
class NotificationLogRepository {
  NotificationLogRepository(this._database);

  final AppDatabase _database;

  static const String _table = AppDatabase.tableSeenNotifications;

  /// Hash deduplikasi untuk [payload].
  static String hashOf(WebNotificationPayload payload) =>
      HashUtils.notificationHash(
        siteId: payload.siteId,
        externalId: payload.externalId,
        title: payload.title,
        body: payload.body,
        targetUrl: payload.targetUrl,
      );

  Future<bool> hasSeen(String hashId) async {
    final db = await _database.database;
    final rows = await db.query(
      _table,
      columns: ['hash_id'],
      where: 'hash_id = ?',
      whereArgs: [hashId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// Mencatat notifikasi bila belum pernah terlihat. Mengembalikan true jika
  /// notifikasi baru (harus diteruskan), false jika duplikat.
  Future<bool> markSeenIfNew(WebNotificationPayload payload) async {
    final hash = hashOf(payload);
    final db = await _database.database;
    return db.transaction<bool>((txn) async {
      final rows = await txn.query(
        _table,
        columns: ['hash_id'],
        where: 'hash_id = ?',
        whereArgs: [hash],
        limit: 1,
      );
      if (rows.isNotEmpty) return false;
      await txn.insert(_table, <String, Object?>{
        'hash_id': hash,
        'site_id': payload.siteId,
        'external_id': payload.externalId,
        'title': payload.title,
        'body': payload.body,
        'target_url': payload.targetUrl,
        'seen_at': DateTime.now().millisecondsSinceEpoch,
      });
      return true;
    });
  }

  /// Menghapus catatan lebih lama dari [retention] (bawaan 30 hari).
  /// Mengembalikan jumlah baris yang dihapus.
  Future<int> pruneOld({
    Duration retention = AppConstants.seenNotificationRetention,
    DateTime? now,
  }) async {
    final cutoff = (now ?? DateTime.now()).subtract(retention).millisecondsSinceEpoch;
    final db = await _database.database;
    return db.delete(_table, where: 'seen_at < ?', whereArgs: [cutoff]);
  }

  Future<int> clearForSite(String siteId) async {
    final db = await _database.database;
    return db.delete(_table, where: 'site_id = ?', whereArgs: [siteId]);
  }
}

