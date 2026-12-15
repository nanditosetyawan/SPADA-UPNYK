import 'package:uuid/uuid.dart';

import '../../core/database/app_database.dart';
import '../models/notification_rule.dart';

/// Hook untuk menghapus NotificationChannel Android lama (mis. dari
/// LocalNotificationService).
typedef ChannelDeleter = Future<void> Function(String channelId);

/// Hook untuk mendaftarkan NotificationChannel baru setelah versi naik.
typedef ChannelRegistrar = Future<void> Function(NotificationRule rule);

/// CRUD aturan notifikasi dan kenaikan `channel_version` saat suara berubah.
class NotificationRuleRepository {
  NotificationRuleRepository(
    this._database, {
    this.deleteChannel,
    this.registerChannel,
    Uuid uuid = const Uuid(),
  }) : _uuid = uuid;

  final AppDatabase _database;
  final Uuid _uuid;

  /// Dipanggil dengan ID kanal lama sebelum versi dinaikkan.
  final ChannelDeleter? deleteChannel;

  /// Dipanggil dengan aturan versi baru untuk mendaftarkan kanalnya.
  final ChannelRegistrar? registerChannel;

  static const String _table = AppDatabase.tableNotificationRules;

  String newId() => _uuid.v4();

  Future<List<NotificationRule>> getBySite(String siteId) async {
    final db = await _database.database;
    final rows = await db.query(
      _table,
      where: 'site_id = ?',
      whereArgs: [siteId],
      orderBy: 'priority DESC, rule_name COLLATE NOCASE ASC',
    );
    return rows.map(NotificationRule.fromMap).toList(growable: false);
  }

  /// Aturan aktif, urut prioritas tertinggi lebih dulu.
  Future<List<NotificationRule>> getEnabledBySite(String siteId) async {
    final db = await _database.database;
    final rows = await db.query(
      _table,
      where: 'site_id = ? AND is_enabled = 1',
      whereArgs: [siteId],
      orderBy: 'priority DESC',
    );
    return rows.map(NotificationRule.fromMap).toList(growable: false);
  }

  Future<NotificationRule?> getById(String id) async {
    final db = await _database.database;
    final rows = await db.query(_table, where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : NotificationRule.fromMap(rows.first);
  }

  Future<NotificationRule> create(NotificationRule rule) async {
    final db = await _database.database;
    await db.insert(_table, rule.toMap());
    await registerChannel?.call(rule);
    return rule;
  }

  /// Memperbarui aturan. Jika `sound_resource_name` berubah, kanal lama
  /// dihapus, `channel_version` naik 1, lalu kanal baru didaftarkan.
  Future<NotificationRule> update(NotificationRule rule) async {
    final existing = await getById(rule.id);
    if (existing == null) {
      throw StateError('Aturan tidak ditemukan: ${rule.id}');
    }
    var toSave = rule;
    final soundChanged = existing.soundResourceName != rule.soundResourceName;
    if (soundChanged) {
      await deleteChannel?.call(existing.channelId);
      toSave = rule.copyWith(
        channelBaseId: existing.channelBaseId,
        channelVersion: existing.channelVersion + 1,
      );
    }
    final db = await _database.database;
    await db.update(_table, toSave.toMap(), where: 'id = ?', whereArgs: [toSave.id]);
    if (soundChanged) {
      await registerChannel?.call(toSave);
    }
    return toSave;
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final db = await _database.database;
    await db.update(
      _table,
      <String, Object?>{'is_enabled': enabled ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> delete(String id) async {
    final existing = await getById(id);
    final db = await _database.database;
    await db.delete(_table, where: 'id = ?', whereArgs: [id]);
    if (existing != null) {
      await deleteChannel?.call(existing.channelId);
    }
  }
}

