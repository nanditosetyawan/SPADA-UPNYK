import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/session_log_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/http_form_reauth_runner.dart';
import 'package:webvault/engine/background/keep_alive_worker.dart';
import 'package:webvault/engine/moodle/account_session_cleaner.dart';
import 'package:webvault/engine/moodle/moodle_mobile_ws_client.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';

/// Simulasi repositori in-memory utuh untuk menguji siklus penuh lintas akun:
/// Login A -> Tambah B (tetap Unknown) -> Keep-Alive A -> Logout A ->
/// Login B -> Isolasi data & Default=B -> Anti-logout B (tidak salah tembak A) ->
/// Pindah kembali ke A -> Isolasi data & Default=A -> Anti-logout A.
class _E2eSiteRepo extends SiteRepository {
  _E2eSiteRepo(this.site) : super(AppDatabase(), SecureVaultService());

  SiteProfile site;
  final List<SiteCredentials> _bookItems = <SiteCredentials>[];
  String? _defaultUsername;
  SyncedCookieSet? cookies;
  Map<String, dynamic>? sessionMeta;

  @override
  Future<SiteProfile?> getById(String id) async =>
      id == site.id ? site : null;

  @override
  Future<List<SiteProfile>> getAll() async => <SiteProfile>[site];

  @override
  Future<SavedCredentialsBook> readCredentialsBook(String siteId) async =>
      SavedCredentialsBook(
        items: List<SiteCredentials>.unmodifiable(_bookItems),
        defaultUsername: _defaultUsername,
      );

  @override
  Future<SiteCredentials?> readCredentials(String siteId) async =>
      (await readCredentialsBook(siteId)).selectedDefault;

  @override
  Future<SavedCredentialsBook> upsertCredentialAccount(
    String siteId,
    SiteCredentials creds, {
    bool makeDefault = false,
  }) async {
    final idx = _bookItems.indexWhere((c) => c.username == creds.username);
    if (idx >= 0) {
      _bookItems[idx] = creds;
    } else {
      _bookItems.add(creds);
    }
    if (makeDefault || _defaultUsername == null) {
      _defaultUsername = creds.username;
    }
    return readCredentialsBook(siteId);
  }

  @override
  Future<SavedCredentialsBook> setDefaultCredential(
    String siteId,
    String username,
  ) async {
    if (_bookItems.any((c) => c.username == username)) {
      _defaultUsername = username;
    }
    return readCredentialsBook(siteId);
  }

  @override
  Future<void> attachDisplayNameToCredential(
    String siteId,
    String username,
    String displayName,
  ) async {
    final idx = _bookItems.indexWhere((c) => c.username == username);
    if (idx >= 0) {
      _bookItems[idx] = _bookItems[idx].copyWith(displayName: displayName);
    }
  }

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async => cookies;

  @override
  Future<void> saveCookies(String siteId, SyncedCookieSet c) async {
    cookies = c;
  }

  @override
  Future<void> clearCookies(String siteId) async {
    cookies = null;
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async =>
      sessionMeta == null ? null : Map<String, dynamic>.from(sessionMeta!);

  @override
  Future<void> saveSessionMeta(
    String siteId,
    Map<String, dynamic> meta,
  ) async {
    sessionMeta = Map<String, dynamic>.from(meta);
  }

  @override
  Future<void> clearSessionMeta(String siteId) async {
    sessionMeta = null;
  }

  @override
  Future<void> updateAuthStatus(String id, AuthStatus status) async {
    site = site.copyWith(authStatus: status);
  }
}

class _InMemAcademicTxn implements Transaction {
  _InMemAcademicTxn(this.store);
  final Map<String, List<Map<String, Object?>>> store;

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final rows = store[table];
    if (rows == null) return 0;
    final count = rows.length;
    rows.clear();
    return count;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _InMemAcademicDb implements Database {
  final Map<String, List<Map<String, Object?>>> store =
      <String, List<Map<String, Object?>>>{
    AppDatabase.tableSiteCourses: <Map<String, Object?>>[],
    AppDatabase.tableCourseItems: <Map<String, Object?>>[],
    AppDatabase.tableAttendanceSessions: <Map<String, Object?>>[],
    AppDatabase.tableAttendanceSchedules: <Map<String, Object?>>[],
    AppDatabase.tableCustomSounds: <Map<String, Object?>>[
      <String, Object?>{'id': 'snd-1', 'name': 'Alarm Ku'},
    ],
  };

  @override
  bool get isOpen => true;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) =>
      action(_InMemAcademicTxn(store));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopNotifLogRepo extends NotificationLogRepository {
  _NoopNotifLogRepo() : super(AppDatabase());
  int clearCount = 0;

  @override
  Future<int> clearForSite(String siteId) async {
    clearCount++;
    return 1;
  }
}

class _NoopSessionLogRepo extends SessionLogRepository {
  _NoopSessionLogRepo() : super(AppDatabase());
  int clearCount = 0;

  @override
  Future<int> clear(String siteId) async {
    clearCount++;
    return 1;
  }
}

class _NoopVault implements SecureVaultService {
  int cacheInvalidations = 0;

  @override
  Future<void> deleteWebViewSyncAt(String siteId) async {}

  @override
  void invalidateSiteCache(String siteId) {
    cacheInvalidations++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopLocalNotif extends LocalNotificationService {
  int cancelAllCalls = 0;

  @override
  Future<void> cancelAllNotifications() async {
    cancelAllCalls++;
  }
}

/// Mock server SPADA yang menyimpan sesi valid per cookie & mencatat seluruh
/// POST login untuk membuktikan anti-logout tidak pernah salah tembak NIM.
class _MockSpadaServer implements HttpClientAdapter {
  final List<String> loginAttemptUsernames = <String>[];
  final List<String> wsTokenRequestUsernames = <String>[];
  bool forceExpireCurrentSession = false;

  static const _validUsers = <String, ({String pw, String name, String uid})>{
    '124240083': (
      pw: 'pw-83',
      name: 'SULTANNANG NANDITO SETIYAWAN',
      uid: '8301',
    ),
    '124240018': (
      pw: 'pw-18',
      name: 'MAHASISWA KEDUA UPNYK',
      uid: '1802',
    ),
  };

  static const _loginHtml = '''
<html><body id="page-login-index">
<form action="https://spada.upnyk.ac.id/login/index.php" method="post" id="login">
  <input type="hidden" name="logintoken" value="FreshTok123">
  <input type="text" name="username" id="username">
  <input type="password" name="password" id="password">
  <button type="submit" id="loginbtn">Masuk</button>
</form>
</body></html>
''';

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final c in requestStream) {
        bytes.addAll(c);
      }
    }
    final body = utf8.decode(bytes);
    final path = options.uri.path;
    final cookieHeader = options.headers['Cookie']?.toString() ?? '';

    if (path == '/login/token.php') {
      final form = Uri.splitQueryString(body);
      final user = form['username'] ?? '';
      final pw = form['password'] ?? '';
      wsTokenRequestUsernames.add(user);
      final rec = _validUsers[user];
      if (rec != null && rec.pw == pw) {
        return ResponseBody.fromString(
          jsonEncode(<String, Object?>{'token': 'ws_tok_$user'}),
          200,
          headers: {'content-type': ['application/json']},
        );
      }
      return ResponseBody.fromString(
        jsonEncode(<String, Object?>{'errorcode': 'invalidlogin'}),
        200,
        headers: {'content-type': ['application/json']},
      );
    }

    if (path == '/webservice/rest/server.php') {
      final form = Uri.splitQueryString(body);
      final tok = form['wstoken'] ?? '';
      final fn = form['wsfunction'] ?? '';
      if (fn == 'core_webservice_get_site_info') {
        for (final e in _validUsers.entries) {
          if (tok == 'ws_tok_${e.key}') {
            return ResponseBody.fromString(
              jsonEncode(<String, Object?>{
                'userid': int.parse(e.value.uid),
                'username': e.key,
                'fullname': e.value.name,
              }),
              200,
              headers: {'content-type': ['application/json']},
            );
          }
        }
      }
      return ResponseBody.fromString(
        jsonEncode(<String, Object?>{'errorcode': 'invalidtoken'}),
        200,
        headers: {'content-type': ['application/json']},
      );
    }

    if (path == '/login/index.php' && options.method == 'GET') {
      return ResponseBody.fromString(
        _loginHtml,
        200,
        headers: {
          'set-cookie': ['MoodleSession=prelogin; path=/; secure'],
        },
      );
    }

    if (path == '/login/index.php' && options.method == 'POST') {
      final form = Uri.splitQueryString(body);
      final user = form['username'] ?? '';
      final pw = form['password'] ?? '';
      loginAttemptUsernames.add(user);
      final rec = _validUsers[user];
      if (rec != null && rec.pw == pw) {
        forceExpireCurrentSession = false;
        return ResponseBody.fromString(
          '',
          303,
          headers: {
            'location': ['https://spada.upnyk.ac.id/my/'],
            'set-cookie': ['MoodleSession=sess_$user; path=/; secure'],
          },
        );
      }
      return ResponseBody.fromString(_loginHtml, 200);
    }

    if (path == '/my/' || path == '/') {
      if (forceExpireCurrentSession) {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['https://spada.upnyk.ac.id/login/index.php'],
          },
        );
      }
      for (final e in _validUsers.entries) {
        if (cookieHeader.contains('MoodleSession=sess_${e.key}')) {
          return ResponseBody.fromString(
            '<html><script>M.cfg={"sesskey":"sk_${e.key}"};</script>'
            '<span class="usertext mr-1">${e.value.name}</span>'
            '<div id="nav-notification-popover-container" data-userid="${e.value.uid}"></div></html>',
            200,
          );
        }
      }
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://spada.upnyk.ac.id/login/index.php'],
        },
      );
    }

    return ResponseBody.fromString('Not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'Siklus E2E penuh: Login A -> Tambah B (Unknown) -> Logout A -> Login B -> Anti-logout B -> Balik ke A tanpa rusak data/kredensial/salah tembak',
    () async {
      final site = SpadaPreset.createProfile(id: 'spada-e2e');
      final repo = _E2eSiteRepo(site);
      final academicDb = _InMemAcademicDb();
      final academicRepo = AcademicRepository(
        AppDatabase(pathOverride: ':memory:', databaseOpener: (_) async => academicDb),
      );
      final notifLogs = _NoopNotifLogRepo();
      final sessionLogs = _NoopSessionLogRepo();
      final vault = _NoopVault();
      final localNotifs = _NoopLocalNotif();

      final server = _MockSpadaServer();
      final dio = Dio()..httpClientAdapter = server;
      final breaker = CircuitBreaker();
      final reauth = HttpFormReauthRunner(
        sites: repo,
        circuitBreaker: breaker,
        dio: dio,
      );
      final keepAlive = KeepAliveWorker(repo, dio: dio);
      final wsClient = MoodleMobileWsClient(sites: repo, dio: dio);

      // 1. Daftarkan & login akun A (124240083).
      await repo.upsertCredentialAccount(
        site.id,
        const SiteCredentials(username: '124240083', password: 'pw-83', updatedAt: 100),
        makeDefault: true,
      );
      final loginA = await reauth.reauthenticate(repo.site);
      expect(loginA.isSuccess, isTrue);
      expect((await repo.readCredentialsBook(site.id)).defaultUsername, '124240083');
      expect(repo.sessionMeta?['username'], '124240083');
      expect(repo.sessionMeta?['displayName'], 'SULTANNANG NANDITO SETIYAWAN');

      // Simulasikan data akademik A terisi di SQLite + wsToken A aktif.
      academicDb.store[AppDatabase.tableSiteCourses]!.add({'id': 'c-83', 'title': 'Audit TI'});
      academicDb.store[AppDatabase.tableCourseItems]!.add({'id': 't-83', 'title': 'Tugas A'});
      final wsA = await wsClient.ensureToken(repo.site, nowMs: 1000);
      expect(wsA.token, 'ws_tok_124240083');

      // 2. Tambah akun B (124240018) di Kredensial (belum login) & pilih Default B sementara.
      await repo.upsertCredentialAccount(
        site.id,
        const SiteCredentials(username: '124240018', password: 'pw-18', updatedAt: 200),
      );
      await repo.setDefaultCredential(site.id, '124240018');

      // Keep-alive & WS saat A masih aktif TIDAK BOLEH menempelkan nama A ke B!
      final pingA = await keepAlive.ping(repo.site);
      expect(pingA.status, KeepAliveStatus.ok);
      final wsStillA = await wsClient.ensureToken(repo.site, nowMs: 2000);
      expect(wsStillA.token, 'ws_tok_124240083');
      final bookAfterAddB = await repo.readCredentialsBook(site.id);
      expect(
        bookAfterAddB.items.firstWhere((c) => c.username == '124240018').displayName,
        isNull, // Tetap Unknown sampai B benar-benar login!
      );
      expect(
        bookAfterAddB.items.firstWhere((c) => c.username == '124240083').displayName,
        'SULTANNANG NANDITO SETIYAWAN',
      );

      // 3. Logout dari A -> semua data akademik A, cookie, wsToken, alarm harus bersih total,
      //    sedangkan daftar kredensial (A & B) dan custom_sounds tetap utuh!
      await AccountSessionCleaner.clearAccountData(
        site: repo.site,
        sites: repo,
        academic: academicRepo,
        notificationLogs: notifLogs,
        sessionLogs: sessionLogs,
        vault: vault,
        localNotifications: localNotifs,
        clearCookies: true,
        clearWebViewCookies: false,
        markManualLogout: true,
      );
      await repo.updateAuthStatus(site.id, AuthStatus.unknown);
      expect(academicDb.store[AppDatabase.tableSiteCourses], isEmpty);
      expect(academicDb.store[AppDatabase.tableCourseItems], isEmpty);
      expect(academicDb.store[AppDatabase.tableCustomSounds], hasLength(1));
      expect(repo.cookies, isNull);
      expect(repo.sessionMeta?['manualLogout'], isTrue);
      expect(repo.sessionMeta?['wsToken'], isNull);
      expect(repo.sessionMeta?['displayName'], isNull);
      expect(localNotifs.cancelAllCalls, 1);
      expect((await repo.readCredentialsBook(site.id)).items, hasLength(2));

      // 4. Login sebagai akun B (124240018).
      await repo.setDefaultCredential(site.id, '124240018');
      final loginB = await reauth.reauthenticate(repo.site);
      expect(loginB.isSuccess, isTrue);
      expect((await repo.readCredentialsBook(site.id)).defaultUsername, '124240018');
      expect(repo.sessionMeta?['username'], '124240018');
      expect(repo.sessionMeta?['displayName'], 'MAHASISWA KEDUA UPNYK');
      expect(
        (await repo.readCredentialsBook(site.id))
            .items
            .firstWhere((c) => c.username == '124240018')
            .displayName,
        'MAHASISWA KEDUA UPNYK',
      );
      // Nama akun A di brankas tetap aman tidak berubah.
      expect(
        (await repo.readCredentialsBook(site.id))
            .items
            .firstWhere((c) => c.username == '124240083')
            .displayName,
        'SULTANNANG NANDITO SETIYAWAN',
      );

      // 5. Simulasikan sesi B kedaluwarsa (HTTP 302) -> Anti-logout WAJIB menembak B, bukan A!
      server.loginAttemptUsernames.clear();
      server.forceExpireCurrentSession = true;
      final expiredPingB = await keepAlive.ping(repo.site);
      expect(expiredPingB.status, KeepAliveStatus.expired);
      final recoveredB = await reauth.reauthenticate(repo.site);
      expect(recoveredB.isSuccess, isTrue);
      expect(server.loginAttemptUsernames, <String>['124240018']);
      expect(repo.sessionMeta?['username'], '124240018');
      final wsB = await wsClient.ensureToken(repo.site, nowMs: 3000);
      expect(wsB.token, 'ws_tok_124240018');

      // 6. Switch kembali dari B ke A -> data B terhapus bersih, Default balik ke A,
      //    anti-logout berikutnya WAJIB menembak A (bukan B).
      academicDb.store[AppDatabase.tableSiteCourses]!.add({'id': 'c-18', 'title': 'Matkul B'});
      await AccountSessionCleaner.clearAccountData(
        site: repo.site,
        sites: repo,
        academic: academicRepo,
        notificationLogs: notifLogs,
        sessionLogs: sessionLogs,
        vault: vault,
        localNotifications: localNotifs,
        clearCookies: true,
        clearWebViewCookies: false,
        nextUsername: '124240083',
      );
      expect(academicDb.store[AppDatabase.tableSiteCourses], isEmpty);
      await repo.setDefaultCredential(site.id, '124240083');
      server.loginAttemptUsernames.clear();
      final loginBackA = await reauth.reauthenticate(repo.site);
      expect(loginBackA.isSuccess, isTrue);
      expect(server.loginAttemptUsernames, <String>['124240083']);
      expect((await repo.readCredentialsBook(site.id)).defaultUsername, '124240083');
      expect(repo.sessionMeta?['username'], '124240083');
      expect(repo.sessionMeta?['displayName'], 'SULTANNANG NANDITO SETIYAWAN');
      final wsBackA = await wsClient.ensureToken(repo.site, nowMs: 4000);
      expect(wsBackA.token, 'ws_tok_124240083');
    },
  );
}

