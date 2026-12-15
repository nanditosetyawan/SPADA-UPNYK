import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/utils/user_agent_helper.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/http_form_reauth_runner.dart';

class _FakeSiteRepository extends SiteRepository {
  _FakeSiteRepository({
    required this.profile,
    this.credentials,
  }) : super(AppDatabase(), SecureVaultService());

  SiteProfile profile;
  SiteCredentials? credentials;
  SyncedCookieSet? cookies;
  Map<String, dynamic>? sessionMeta;
  String? defaultUsername;
  final Map<String, String> attachedDisplayNames = <String, String>{};
  final List<AuthStatus> statusHistory = <AuthStatus>[];

  @override
  Future<SiteProfile?> getById(String id) async =>
      id == profile.id ? profile : null;

  @override
  Future<SiteCredentials?> readCredentials(String siteId) async => credentials;

  @override
  Future<SavedCredentialsBook> setDefaultCredential(
    String siteId,
    String username,
  ) async {
    defaultUsername = username;
    return SavedCredentialsBook(
      items: credentials != null ? <SiteCredentials>[credentials!] : const [],
      defaultUsername: defaultUsername,
    );
  }

  @override
  Future<void> attachDisplayNameToCredential(
    String siteId,
    String username,
    String displayName,
  ) async {
    attachedDisplayNames[username] = displayName;
  }

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async => cookies;

  @override
  Future<void> saveCookies(String siteId, SyncedCookieSet c) async {
    cookies = c;
  }

  @override
  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> meta) async {
    sessionMeta = meta;
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async =>
      sessionMeta;

  @override
  Future<void> updateAuthStatus(String id, AuthStatus status) async {
    statusHistory.add(status);
    profile = profile.copyWith(authStatus: status);
  }
}

class _RecordedRequest {
  _RecordedRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.body,
  });

  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final String body;
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(_RecordedRequest req) handler;
  final List<_RecordedRequest> requests = <_RecordedRequest>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final c in requestStream) {
        chunks.addAll(c);
      }
    }
    final rec = _RecordedRequest(
      method: options.method,
      uri: options.uri,
      headers: options.headers,
      body: utf8.decode(chunks),
    );
    requests.add(rec);
    return handler(rec);
  }

  @override
  void close({bool force = false}) {}
}

SiteProfile _spadaSite() => SiteProfile(
      id: 'spada-1',
      name: 'SPADA UPNYK',
      baseUrl: 'https://spada.upnyk.ac.id',
      loginUrlPattern: '/login/index.php',
      usernameSelector: '#username',
      passwordSelector: '#password',
      submitSelector: '#loginbtn',
      userAgent: UserAgentHelper.defaultUserAgent,
      keepAliveUrl: 'https://spada.upnyk.ac.id/',
      createdAt: 1000,
      updatedAt: 1000,
    );

const String _spadaLoginHtml = '''
<html><body id="page-login-index">
<form class="mt-3" action="https://spada.upnyk.ac.id/login/index.php" method="post" id="login">
  <input type="hidden" name="logintoken" value="Tok3nFresh999">
  <input id="anchor" type="hidden" name="anchor" value="">
  <input type="text" name="username" id="username">
  <input type="password" name="password" id="password">
  <button type="submit" id="loginbtn">Masuk</button>
</form>
</body></html>
''';

void main() {
  group('HttpFormReauthRunner', () {
    test(
        'GET login -> ekstrak logintoken + cookie -> POST -> ikuti 303 Moodle -> simpan cookie & sesskey',
        () async {
      final repo = _FakeSiteRepository(
        profile: _spadaSite(),
        credentials: const SiteCredentials(
          username: '123210001',
          password: 'pass\'with"quotes',
          updatedAt: 1000,
        ),
      );
      final breaker = CircuitBreaker();
      final adapter = _MockAdapter((req) async {
        if (req.method == 'GET' && req.uri.path == '/login/index.php') {
          if (req.uri.queryParameters.containsKey('testsession')) {
            return ResponseBody.fromString(
              '',
              303,
              headers: {
                'location': ['https://spada.upnyk.ac.id/my/'],
              },
            );
          }
          return ResponseBody.fromString(
            _spadaLoginHtml,
            200,
            headers: {
              'set-cookie': [
                'MoodleSession=prelogin_sess; path=/; secure',
                'cookiesession1=lb_sticky; Path=/; HttpOnly',
              ],
            },
          );
        }
        if (req.method == 'POST' && req.uri.path == '/login/index.php') {
          final form = Uri.splitQueryString(req.body);
          expect(form['logintoken'], 'Tok3nFresh999');
          expect(form['anchor'], '');
          expect(form['username'], '123210001');
          expect(form['password'], 'pass\'with"quotes');
          expect(req.headers['User-Agent'], UserAgentHelper.defaultUserAgent);
          expect(req.headers['Cookie'], contains('MoodleSession=prelogin_sess'));
          expect(req.headers['Cookie'], contains('cookiesession1=lb_sticky'));

          return ResponseBody.fromString(
            '',
            303,
            headers: {
              'location': [
                'https://spada.upnyk.ac.id/login/index.php?testsession=42',
              ],
              'set-cookie': [
                'MoodleSession=authed_sess_XYZ; path=/; secure; HttpOnly',
              ],
            },
          );
        }
        if (req.method == 'GET' && req.uri.path == '/my/') {
          expect(req.headers['Cookie'], contains('MoodleSession=authed_sess_XYZ'));
          return ResponseBody.fromString(
            '<html><script>M.cfg={"sesskey":"AbCdEf1234"};</script>'
            '<div id="nav-notification-popover-container" data-userid="9876"></div>'
            '<body>Dashboard</body></html>',
            200,
          );
        }
        return ResponseBody.fromString('Not found', 404);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final runner = HttpFormReauthRunner(
        sites: repo,
        circuitBreaker: breaker,
        dio: dio,
      );

      final res = await runner.reauthenticate(repo.profile);

      expect(res.isSuccess, isTrue);
      expect(repo.profile.authStatus, AuthStatus.active);
      expect(breaker.stateOf('spada-1'), CircuitState.closed);
      expect(breaker.attemptsInWindow('spada-1'), 0);
      expect(
        repo.cookies?.cookies.firstWhere((c) => c.name == 'MoodleSession').value,
        'authed_sess_XYZ',
      );
      expect(repo.sessionMeta?['sesskey'], 'AbCdEf1234');
      expect(repo.sessionMeta?['userid'], '9876');
      expect(repo.sessionMeta?['username'], '123210001');
      expect(repo.defaultUsername, '123210001');
      expect(adapter.requests.length, 4);
    });

    test(
        'berpindah akun saat reauth membersihkan metadata akun lama, set Default baru, dan tempel nama hanya ke NIM baru',
        () async {
      final repo = _FakeSiteRepository(
        profile: _spadaSite(),
        credentials: const SiteCredentials(
          username: '124240018',
          password: 'pw-18',
          updatedAt: 2000,
        ),
      )..sessionMeta = <String, dynamic>{
          'username': '124240083',
          'displayName': 'SULTANNANG NANDITO SETIYAWAN',
          'userid': '83',
          'wsToken': 'old-ws-83',
          'wsTokenUsername': '124240083',
          'avatarUrl': 'https://spada.upnyk.ac.id/avatar83.png',
          'profileDetails': <String, dynamic>{'email': 'old@upnyk.ac.id'},
        };

      final adapter = _MockAdapter((req) async {
        if (req.method == 'GET' && req.uri.path == '/login/index.php') {
          return ResponseBody.fromString(
            _spadaLoginHtml,
            200,
            headers: {
              'set-cookie': ['MoodleSession=pre18; path=/; secure'],
            },
          );
        }
        if (req.method == 'POST' && req.uri.path == '/login/index.php') {
          return ResponseBody.fromString(
            '',
            303,
            headers: {
              'location': ['https://spada.upnyk.ac.id/my/'],
              'set-cookie': ['MoodleSession=auth18; path=/; secure'],
            },
          );
        }
        if (req.method == 'GET' && req.uri.path == '/my/') {
          return ResponseBody.fromString(
            '<html><script>M.cfg={"sesskey":"Sess18"};</script>'
            '<span class="usertext mr-1">BUDI SANTOSO</span>'
            '<div id="nav-notification-popover-container" data-userid="18"></div></html>',
            200,
          );
        }
        return ResponseBody.fromString('Not found', 404);
      });

      final runner = HttpFormReauthRunner(
        sites: repo,
        circuitBreaker: CircuitBreaker(),
        dio: Dio()..httpClientAdapter = adapter,
      );

      final res = await runner.reauthenticate(repo.profile);
      expect(res.isSuccess, isTrue);
      expect(repo.defaultUsername, '124240018');
      expect(repo.sessionMeta?['username'], '124240018');
      expect(repo.sessionMeta?['displayName'], 'BUDI SANTOSO');
      expect(repo.sessionMeta?['userid'], '18');
      expect(repo.sessionMeta?['wsToken'], isNull);
      expect(repo.sessionMeta?['avatarUrl'], isNull);
      expect(repo.sessionMeta?['profileDetails'], isNull);
      expect(repo.attachedDisplayNames['124240018'], 'BUDI SANTOSO');
      expect(repo.attachedDisplayNames.containsKey('124240083'), isFalse);
    });

    test('membuka CircuitBreaker setelah 2 kali login ditolak dalam 60 detik',
        () async {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final repo = _FakeSiteRepository(
        profile: _spadaSite(),
        credentials: const SiteCredentials(
          username: '123',
          password: 'wrong',
          updatedAt: 1000,
        ),
      );
      final breaker = CircuitBreaker(clock: () => now);
      final adapter = _MockAdapter((req) async {
        // Baik GET maupun POST mengembalikan halaman form login.
        return ResponseBody.fromString(
          _spadaLoginHtml,
          200,
          headers: {
            'set-cookie': ['MoodleSession=s1; path=/; secure'],
          },
        );
      });

      final runner = HttpFormReauthRunner(
        sites: repo,
        circuitBreaker: breaker,
        dio: Dio()..httpClientAdapter = adapter,
        clock: () => now.millisecondsSinceEpoch,
      );

      final r1 = await runner.reauthenticate(repo.profile);
      final r2 = await runner.reauthenticate(repo.profile);
      final r3 = await runner.reauthenticate(repo.profile);

      expect(r1.status, HttpFormReauthStatus.failed);
      expect(r2.status, HttpFormReauthStatus.failed);
      expect(r3.status, HttpFormReauthStatus.circuitOpen);
      expect(breaker.stateOf('spada-1'), CircuitState.open);
      expect(repo.profile.authStatus, AuthStatus.manualActionRequired);
    });

    test('menolak dan tidak mengirim POST bila CAPTCHA terdeteksi', () async {
      final repo = _FakeSiteRepository(
        profile: _spadaSite(),
        credentials: const SiteCredentials(
          username: 'u',
          password: 'p',
          updatedAt: 1000,
        ),
      );
      final adapter = _MockAdapter((req) async {
        return ResponseBody.fromString(
          '<form><div class="g-recaptcha"></div><input type="password"></form>',
          200,
        );
      });
      final runner = HttpFormReauthRunner(
        sites: repo,
        circuitBreaker: CircuitBreaker(),
        dio: Dio()..httpClientAdapter = adapter,
      );

      final res = await runner.reauthenticate(repo.profile);
      expect(res.status, HttpFormReauthStatus.captchaRequired);
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.method, 'GET');
    });

    test('mengembalikan unsupportedForm untuk SPA tanpa input password di HTML awal',
        () async {
      final repo = _FakeSiteRepository(
        profile: _spadaSite(),
        credentials: const SiteCredentials(
          username: 'u',
          password: 'p',
          updatedAt: 1000,
        ),
      );
      final breaker = CircuitBreaker();
      final adapter = _MockAdapter((req) async {
        return ResponseBody.fromString('<div id="app"></div>', 200);
      });
      final runner = HttpFormReauthRunner(
        sites: repo,
        circuitBreaker: breaker,
        dio: Dio()..httpClientAdapter = adapter,
      );

      final res = await runner.reauthenticate(repo.profile);
      expect(res.status, HttpFormReauthStatus.unsupportedForm);
      expect(breaker.attemptsInWindow('spada-1'), 0);
    });

    test('mengembalikan noCredentials tanpa mengubah status ke manualActionRequired saat belum login',
        () async {
      final repo = _FakeSiteRepository(
        profile: _spadaSite().copyWith(authStatus: AuthStatus.unknown),
        credentials: null,
      );
      final runner = HttpFormReauthRunner(
        sites: repo,
        circuitBreaker: CircuitBreaker(),
        dio: Dio(),
      );

      final res = await runner.reauthenticate(repo.profile);
      expect(res.status, HttpFormReauthStatus.noCredentials);
      expect(repo.profile.authStatus, AuthStatus.unknown);
      expect(repo.statusHistory, isEmpty);
    });

    test('DioException tidak membekukan status ke manualActionRequired', () async {
      final repo = _FakeSiteRepository(
        profile: _spadaSite(),
        credentials: const SiteCredentials(
          username: '123',
          password: 'pwd',
          updatedAt: 1000,
        ),
      );
      final adapter = _MockAdapter((req) async {
        throw DioException(
          requestOptions: RequestOptions(path: req.uri.toString()),
          type: DioExceptionType.connectionTimeout,
          message: 'timeout',
        );
      });
      final runner = HttpFormReauthRunner(
        sites: repo,
        circuitBreaker: CircuitBreaker(),
        dio: Dio()..httpClientAdapter = adapter,
      );

      final res = await runner.reauthenticate(repo.profile);
      expect(res.status, HttpFormReauthStatus.failed);
      expect(res.message, contains('connectionTimeout'));
      expect(repo.profile.authStatus, isNot(AuthStatus.manualActionRequired));
    });
  });
}

