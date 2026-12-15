import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/app_database.dart';
import '../../core/security/secure_vault_service.dart';
import '../models/site_credentials.dart';
import '../models/site_profile.dart';
import '../models/synced_cookie.dart';

/// Kumpulan kredensial tersimpan milik satu situs beserta akun default aktif.
class SavedCredentialsBook {
  const SavedCredentialsBook({
    this.items = const <SiteCredentials>[],
    this.defaultUsername,
  });

  final List<SiteCredentials> items;
  final String? defaultUsername;

  SiteCredentials? get selectedDefault {
    if (items.isEmpty) return null;
    if (defaultUsername != null && defaultUsername!.isNotEmpty) {
      for (final item in items) {
        if (item.username == defaultUsername) return item;
      }
    }
    return items.first;
  }
}

/// CRUD profil situs di SQLite, dikoordinasikan dengan brankas terenkripsi.
class SiteRepository {
  SiteRepository(this._database, this._vault, {Uuid uuid = const Uuid()})
      : _uuid = uuid;

  final AppDatabase _database;
  final SecureVaultService _vault;
  final Uuid _uuid;

  static const String _table = AppDatabase.tableSiteProfiles;

  String newId() => _uuid.v4();

  Future<List<SiteProfile>> getAll() async {
    final db = await _database.database;
    final rows = await db.query(_table, orderBy: 'name COLLATE NOCASE ASC');
    return rows.map(SiteProfile.fromMap).toList(growable: false);
  }

  Future<List<SiteProfile>> getActive() async {
    final db = await _database.database;
    final rows = await db.query(
      _table,
      where: 'is_active = 1',
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(SiteProfile.fromMap).toList(growable: false);
  }

  Future<SiteProfile?> getById(String id) async {
    final db = await _database.database;
    final rows = await db.query(_table, where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : SiteProfile.fromMap(rows.first);
  }

  /// Menyimpan situs baru. Kredensial (jika ada) masuk ke brankas; bila
  /// penyimpanan kredensial gagal, baris SQLite dibatalkan.
  Future<SiteProfile> create(
    SiteProfile profile, {
    SiteCredentials? credentials,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final toSave = profile.copyWith(createdAt: now, updatedAt: now);
    final db = await _database.database;
    await db.insert(_table, toSave.toMap(), conflictAlgorithm: ConflictAlgorithm.abort);
    if (credentials != null) {
      try {
        await _vault.writeCredentials(toSave.id, credentials.toMap());
      } catch (_) {
        await db.delete(_table, where: 'id = ?', whereArgs: [toSave.id]);
        rethrow;
      }
    }
    return toSave;
  }

  Future<SiteProfile> update(
    SiteProfile profile, {
    SiteCredentials? credentials,
  }) async {
    final toSave = profile.copyWith(
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    final db = await _database.database;
    final count = await db.update(
      _table,
      toSave.toMap(),
      where: 'id = ?',
      whereArgs: [toSave.id],
    );
    if (count == 0) {
      throw StateError('Situs tidak ditemukan: ${toSave.id}');
    }
    if (credentials != null) {
      await _vault.writeCredentials(toSave.id, credentials.toMap());
    }
    return toSave;
  }

  Future<void> updateAuthStatus(String id, AuthStatus status) async {
    final db = await _database.database;
    await db.update(
      _table,
      <String, Object?>{
        'auth_status': status.value,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> setActive(String id, bool active) async {
    final db = await _database.database;
    await db.update(
      _table,
      <String, Object?>{
        'is_active': active ? 1 : 0,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Menghapus situs beserta kredensial dan cookie. Brankas dihapus lebih
  /// dulu agar tidak tersisa rahasia yatim; baris turunan SQLite terhapus
  /// lewat ON DELETE CASCADE.
  Future<void> delete(String id) async {
    await _vault.deleteSiteData(id);
    final db = await _database.database;
    await db.delete(_table, where: 'id = ?', whereArgs: [id]);
  }

  // --- Rahasia per situs ---

  Future<SiteCredentials?> readCredentials(String siteId) async {
    final map = await _vault.readCredentials(siteId);
    return map == null ? null : SiteCredentials.fromMap(map);
  }

  Future<void> saveCredentials(String siteId, SiteCredentials credentials) =>
      _vault.writeCredentials(siteId, credentials.toMap());

  /// Membaca daftar multi-kredensial untuk [siteId]. Bila daftar baru belum
  /// ada namun kredensial tunggal lama tersedia, otomatis diangkat menjadi
  /// 1 entri default.
  Future<SavedCredentialsBook> readCredentialsBook(String siteId) async {
    final listMap = await _vault.readCredentialList(siteId);
    if (listMap != null) {
      final rawItems = (listMap['items'] as List<Object?>?) ?? const <Object?>[];
      final items = rawItems
          .whereType<Map<Object?, Object?>>()
          .map((m) => SiteCredentials.fromMap(m.cast<String, Object?>()))
          .where((c) => c.username.trim().isNotEmpty && c.password.isNotEmpty)
          .toList(growable: false);
      final def = listMap['defaultUsername']?.toString().trim();
      final resolvedDef =
          items.any((c) => c.username == def) ? def : (items.isEmpty ? null : items.first.username);
      return SavedCredentialsBook(items: items, defaultUsername: resolvedDef);
    }

    final single = await readCredentials(siteId);
    if (single != null &&
        single.username.trim().isNotEmpty &&
        single.password.isNotEmpty) {
      return SavedCredentialsBook(
        items: <SiteCredentials>[single],
        defaultUsername: single.username,
      );
    }
    return const SavedCredentialsBook();
  }

  /// Menambah atau memperbarui satu entri akun ke daftar kredensial [siteId],
  /// dan menyinkronkan akun default ke kunci utama `cred_[siteId]` agar
  /// seluruh layanan anti-logout otomatis memakainya.
  Future<SavedCredentialsBook> upsertCredentialAccount(
    String siteId,
    SiteCredentials creds, {
    bool makeDefault = false,
  }) async {
    final book = await readCredentialsBook(siteId);
    final nextItems = List<SiteCredentials>.of(book.items);
    final cleanUsername = creds.username.trim();
    final idx = nextItems.indexWhere((c) => c.username == cleanUsername);
    final cleanName = creds.displayName?.trim();
    final resolvedName = (cleanName != null && cleanName.isNotEmpty)
        ? cleanName
        : (idx >= 0 ? nextItems[idx].displayName : null);
    final cleaned = SiteCredentials(
      username: cleanUsername,
      password: creds.password,
      displayName: resolvedName,
      totpSecret: null,
      updatedAt: creds.updatedAt,
    );
    if (idx >= 0) {
      nextItems[idx] = cleaned;
    } else {
      nextItems.add(cleaned);
    }
    final nextDefault = (makeDefault ||
            book.defaultUsername == null ||
            book.defaultUsername!.isEmpty)
        ? cleaned.username
        : book.defaultUsername!;
    return _persistCredentialsBook(siteId, nextItems, nextDefault);
  }

  /// Menyimpan atau memperbarui nama tampilan mahasiswa pada entri kredensial
  /// [username] agar dropdown login dapat menampilkan nama + NIM tanpa sandi.
  Future<void> attachDisplayNameToCredential(
    String siteId,
    String username,
    String displayName,
  ) async {
    final cleanUser = username.trim();
    final cleanName = displayName.trim();
    if (cleanUser.isEmpty || cleanName.isEmpty) return;
    final book = await readCredentialsBook(siteId);
    final idx = book.items.indexWhere((c) => c.username == cleanUser);
    if (idx < 0) return;
    if (book.items[idx].displayName == cleanName) return;
    final updated = List<SiteCredentials>.of(book.items);
    updated[idx] = updated[idx].copyWith(displayName: cleanName);
    await _persistCredentialsBook(
      siteId,
      updated,
      book.defaultUsername ?? cleanUser,
    );
  }

  /// Menetapkan [username] sebagai kredensial default aktif untuk anti-logout.
  Future<SavedCredentialsBook> setDefaultCredential(
    String siteId,
    String username,
  ) async {
    final book = await readCredentialsBook(siteId);
    if (!book.items.any((c) => c.username == username)) return book;
    return _persistCredentialsBook(siteId, book.items, username);
  }

  /// Menghapus satu akun tersimpan berdasarkan [username] dan mempromosikan
  /// akun lain bila akun yang dihapus tadinya default.
  Future<SavedCredentialsBook> removeCredentialAccount(
    String siteId,
    String username,
  ) async {
    final book = await readCredentialsBook(siteId);
    final nextItems = book.items
        .where((c) => c.username != username)
        .toList(growable: false);
    if (nextItems.isEmpty) {
      await _vault.deleteCredentialList(siteId);
      await _vault.deleteCredentials(siteId);
      return const SavedCredentialsBook();
    }
    final nextDefault = (book.defaultUsername == username ||
            !nextItems.any((c) => c.username == book.defaultUsername))
        ? nextItems.first.username
        : book.defaultUsername!;
    return _persistCredentialsBook(siteId, nextItems, nextDefault);
  }

  Future<SavedCredentialsBook> _persistCredentialsBook(
    String siteId,
    List<SiteCredentials> items,
    String defaultUsername,
  ) async {
    await _vault.writeCredentialList(siteId, <String, dynamic>{
      'defaultUsername': defaultUsername,
      'items': items.map((c) => c.toMap()).toList(growable: false),
    });
    final selected = items.firstWhere(
      (c) => c.username == defaultUsername,
      orElse: () => items.first,
    );
    await _vault.writeCredentials(siteId, selected.toMap());
    return SavedCredentialsBook(items: items, defaultUsername: selected.username);
  }

  Future<SyncedCookieSet?> readCookies(String siteId) async {
    final map = await _vault.readCookies(siteId);
    return map == null ? null : SyncedCookieSet.fromMap(map);
  }

  Future<void> saveCookies(String siteId, SyncedCookieSet cookies) =>
      _vault.writeCookies(siteId, cookies.toMap());

  Future<void> clearCookies(String siteId) => _vault.deleteCookies(siteId);

  Future<Map<String, dynamic>?> readSessionMeta(String siteId) =>
      _vault.readSessionMeta(siteId);

  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> meta) =>
      _vault.writeSessionMeta(siteId, meta);

  Future<void> clearSessionMeta(String siteId) =>
      _vault.deleteSessionMeta(siteId);
}

