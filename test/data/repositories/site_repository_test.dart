import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/utils/user_agent_helper.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/repositories/site_repository.dart';

class _MemorySecureStorage extends FlutterSecureStorage {
  _MemorySecureStorage();

  final Map<String, String> store = <String, String>{};
  String? failWriteKey;
  String? failDeleteKey;

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (key == failWriteKey) {
      throw PlatformException(code: 'WRITE_FAIL', message: 'Simulasi gagal tulis');
    }
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      store[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (key == failDeleteKey) {
      throw PlatformException(code: 'DEL_FAIL', message: 'Simulasi gagal hapus');
    }
    store.remove(key);
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    store.clear();
  }
}

class _InMemoryDatabase implements Database {
  final Map<String, List<Map<String, Object?>>> tables =
      <String, List<Map<String, Object?>>>{
    AppDatabase.tableSiteProfiles: <Map<String, Object?>>[],
  };

  @override
  bool get isOpen => true;

  @override
  String get path => ':memory:';

  @override
  Future<void> close() async {}

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final rows = tables.putIfAbsent(table, () => <Map<String, Object?>>[]);
    rows.add(Map<String, Object?>.of(values));
    return rows.length;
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
    var rows = List<Map<String, Object?>>.from(
      tables[table] ?? const <Map<String, Object?>>[],
    );
    if (where == 'id = ?' && whereArgs != null && whereArgs.isNotEmpty) {
      rows = rows.where((r) => r['id'] == whereArgs.first).toList();
    } else if (where == 'is_active = 1') {
      rows = rows.where((r) => r['is_active'] == 1).toList();
    }
    if (orderBy != null && orderBy.contains('name')) {
      rows.sort((a, b) => (a['name'] as String)
          .toLowerCase()
          .compareTo((b['name'] as String).toLowerCase()));
    }
    if (limit != null && rows.length > limit) {
      rows = rows.take(limit).toList();
    }
    return rows.map((r) => Map<String, Object?>.of(r)).toList();
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final rows = tables[table] ?? const <Map<String, Object?>>[];
    var updated = 0;
    for (var i = 0; i < rows.length; i++) {
      if (where == 'id = ?' &&
          whereArgs != null &&
          rows[i]['id'] == whereArgs.first) {
        rows[i] = <String, Object?>{...rows[i], ...values};
        updated++;
      }
    }
    return updated;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final rows = tables[table];
    if (rows == null) return 0;
    final before = rows.length;
    if (where == 'id = ?' && whereArgs != null && whereArgs.isNotEmpty) {
      rows.removeWhere((r) => r['id'] == whereArgs.first);
    }
    return before - rows.length;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _InMemoryAppDatabase extends AppDatabase {
  final _InMemoryDatabase db = _InMemoryDatabase();

  @override
  Future<Database> get database async => db;
}

SiteProfile _sampleSite(String id, {String name = 'SPADA', bool active = true}) {
  return SiteProfile(
    id: id,
    name: name,
    baseUrl: 'https://spada.upnyk.ac.id',
    loginUrlPattern: '/login/index.php',
    usernameSelector: '#username',
    passwordSelector: '#password',
    submitSelector: '#loginbtn',
    userAgent: UserAgentHelper.defaultUserAgent,
    keepAliveUrl: 'https://spada.upnyk.ac.id/',
    isActive: active,
    createdAt: 1000,
    updatedAt: 1000,
  );
}

void main() {
  group('SiteRepository CRUD & Isolasi Brankas', () {
    late _InMemoryAppDatabase db;
    late _MemorySecureStorage storage;
    late SecureVaultService vault;
    late SiteRepository repo;

    setUp(() {
      db = _InMemoryAppDatabase();
      storage = _MemorySecureStorage();
      vault = SecureVaultService(storage: storage);
      repo = SiteRepository(db, vault);
    });

    test('create, read, update, dan isolasi rahasia dari SQLite', () async {
      final site = _sampleSite('site-1');
      const creds = SiteCredentials(
        username: '123210001',
        password: 'rahasia"123\\',
        totpSecret: 'JBSWY3DPEHPK3PXP',
        updatedAt: 1000,
      );

      await repo.create(site, credentials: creds);

      // Pastikan SQLite tidak menyimpan kredensial maupun nilai cookie.
      final dbRows = db.db.tables[AppDatabase.tableSiteProfiles]!;
      expect(dbRows, hasLength(1));
      expect(dbRows.single.values.join(','), isNot(contains('rahasia')));
      expect(dbRows.single.values.join(','), isNot(contains('123210001')));

      // Kredensial terbaca lewat brankas.
      expect(storage.store.containsKey(SecureVaultService.credKey('site-1')), isTrue);
      final readCreds = await repo.readCredentials('site-1');
      expect(readCreds?.username, '123210001');
      expect(readCreds?.password, 'rahasia"123\\');
      expect(readCreds.toString(), 'SiteCredentials(****)');

      // Update profil dan status.
      await repo.update(site.copyWith(name: 'SPADA Baru'));
      await repo.updateAuthStatus('site-1', AuthStatus.active);
      await repo.setActive('site-1', false);

      final loaded = await repo.getById('site-1');
      expect(loaded?.name, 'SPADA Baru');
      expect(loaded?.authStatus, AuthStatus.active);
      expect(loaded?.isActive, isFalse);
      expect(await repo.getActive(), isEmpty);
    });

    test('delete menghapus profil, kredensial, dan cookie secara atomik tanpa menyentuh situs lain',
        () async {
      await repo.create(
        _sampleSite('site-1', name: 'Satu'),
        credentials: const SiteCredentials(
          username: 'u1',
          password: 'p1',
          updatedAt: 1000,
        ),
      );
      await repo.saveCookies(
        'site-1',
        const SyncedCookieSet(
          syncedAt: 1000,
          domain: 'spada.upnyk.ac.id',
          cookies: [
            SyncedCookie(
              name: 'MoodleSession',
              value: 'secret-session-1',
              domain: 'spada.upnyk.ac.id',
            ),
          ],
        ),
      );

      await repo.create(
        _sampleSite('site-2', name: 'Dua'),
        credentials: const SiteCredentials(
          username: 'u2',
          password: 'p2',
          updatedAt: 1000,
        ),
      );

      await repo.delete('site-1');

      expect(await repo.getById('site-1'), isNull);
      expect(await repo.readCredentials('site-1'), isNull);
      expect(await repo.readCookies('site-1'), isNull);
      expect(storage.store.containsKey(SecureVaultService.credKey('site-1')), isFalse);
      expect(storage.store.containsKey(SecureVaultService.cookiesKey('site-1')), isFalse);

      // Situs ke-2 tetap utuh.
      expect(await repo.getById('site-2'), isNotNull);
      expect((await repo.readCredentials('site-2'))?.password, 'p2');
    });

    test('rollback atomik bila penghapusan cookie di brankas gagal', () async {
      await repo.create(
        _sampleSite('site-1'),
        credentials: const SiteCredentials(
          username: 'u1',
          password: 'p1',
          updatedAt: 1000,
        ),
      );
      await repo.saveCookies(
        'site-1',
        const SyncedCookieSet(
          syncedAt: 1000,
          domain: 'spada.upnyk.ac.id',
          cookies: [
            SyncedCookie(
              name: 'MoodleSession',
              value: 'sess-val',
              domain: 'spada.upnyk.ac.id',
            ),
          ],
        ),
      );

      storage.failDeleteKey = SecureVaultService.cookiesKey('site-1');

      await expectLater(repo.delete('site-1'), throwsA(isA<PlatformException>()));

      // Kredensial yang sempat terhapus harus dipulihkan, dan baris DB tetap ada.
      expect((await repo.readCredentials('site-1'))?.password, 'p1');
      expect((await repo.readCookies('site-1'))?.cookies.single.value, 'sess-val');
      expect(await repo.getById('site-1'), isNotNull);
    });

    test('rollback baris SQLite bila penyimpanan kredensial gagal saat create',
        () async {
      storage.failWriteKey = SecureVaultService.credKey('site-err');

      await expectLater(
        repo.create(
          _sampleSite('site-err'),
          credentials: const SiteCredentials(
            username: 'u',
            password: 'p',
            updatedAt: 1000,
          ),
        ),
        throwsA(isA<PlatformException>()),
      );

      expect(await repo.getById('site-err'), isNull);
      expect(await repo.getAll(), isEmpty);
    });

    test('multi-kredensial: tambah, pilih default, dan hapus menyinkronkan cred utama',
        () async {
      final site = _sampleSite('spada-multi');
      await repo.create(site);

      // Tambah akun pertama -> otomatis default & tersinkron ke readCredentials.
      var book = await repo.upsertCredentialAccount(
        site.id,
        const SiteCredentials(
          username: '123220001',
          password: 'pass1',
          updatedAt: 1000,
        ),
      );
      expect(book.items, hasLength(1));
      expect(book.defaultUsername, '123220001');
      expect((await repo.readCredentials(site.id))?.username, '123220001');

      // Tambah akun kedua -> default tetap akun pertama sampai dipilih manual.
      book = await repo.upsertCredentialAccount(
        site.id,
        const SiteCredentials(
          username: '123220002',
          password: 'pass2',
          updatedAt: 2000,
        ),
      );
      expect(book.items, hasLength(2));
      expect(book.defaultUsername, '123220001');

      // Pilih akun kedua menjadi default -> cred_[siteId] langsung berganti.
      book = await repo.setDefaultCredential(site.id, '123220002');
      expect(book.defaultUsername, '123220002');
      expect((await repo.readCredentials(site.id))?.username, '123220002');
      expect((await repo.readCredentials(site.id))?.password, 'pass2');

      // Hapus akun kedua -> otomatis mempromosikan akun pertama.
      book = await repo.removeCredentialAccount(site.id, '123220002');
      expect(book.items, hasLength(1));
      expect(book.defaultUsername, '123220001');
      expect((await repo.readCredentials(site.id))?.username, '123220001');

      // Hapus akun terakhir -> kredensial bersih total.
      book = await repo.removeCredentialAccount(site.id, '123220001');
      expect(book.items, isEmpty);
      expect(await repo.readCredentials(site.id), isNull);
    });
  });
}

