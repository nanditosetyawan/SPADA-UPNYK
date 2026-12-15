import '../../core/constants/app_constants.dart';
import '../../core/database/app_database.dart';
import '../../core/security/log_sanitizer.dart';
import '../models/session_log_entry.dart';

/// Penyimpanan log sesi terpaginasi dengan batas baris per situs.
class SessionLogRepository {
  SessionLogRepository(
    this._database, {
    this.maxRowsPerSite = AppConstants.sessionLogMaxRowsPerSite,
  });

  final AppDatabase _database;
  final int maxRowsPerSite;

  static const String _table = AppDatabase.tableSessionLogs;

  /// Menambah log. Pesan disensor otomatis, lalu baris lama dipangkas.
  Future<void> add({
    required String siteId,
    required SessionEventType type,
    int? httpStatus,
    required String message,
  }) async {
    final db = await _database.database;
    final safe = LogSanitizer.sanitize(message);
    await db.transaction((txn) async {
      await txn.insert(
        _table,
        SessionLogEntry(
          siteId: siteId,
          eventType: type,
          httpStatus: httpStatus,
          message: safe,
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ).toMap(),
      );
      await txn.rawDelete(
        'DELETE FROM $_table WHERE site_id = ? AND id NOT IN ('
        'SELECT id FROM $_table WHERE site_id = ? '
        'ORDER BY created_at DESC, id DESC LIMIT ?)',
        [siteId, siteId, maxRowsPerSite],
      );
    });
  }

  /// Halaman log (terbaru lebih dulu); [page] dimulai dari 0.
  Future<List<SessionLogEntry>> getPage(
    String siteId, {
    int page = 0,
    int pageSize = AppConstants.logPageSize,
  }) async {
    final db = await _database.database;
    final rows = await db.query(
      _table,
      where: 'site_id = ?',
      whereArgs: [siteId],
      orderBy: 'created_at DESC, id DESC',
      limit: pageSize,
      offset: page * pageSize,
    );
    return rows.map(SessionLogEntry.fromMap).toList(growable: false);
  }

  Future<int> count(String siteId) async {
    final db = await _database.database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM $_table WHERE site_id = ?',
      [siteId],
    );
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<int> clear(String siteId) async {
    final db = await _database.database;
    return db.delete(_table, where: 'site_id = ?', whereArgs: [siteId]);
  }
}

