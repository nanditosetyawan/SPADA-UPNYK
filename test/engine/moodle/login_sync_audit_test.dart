import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' hide AndroidOptions;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/notification_rule.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/models/web_notification_payload.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/notification_rule_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/http_form_reauth_runner.dart';
import 'package:webvault/engine/background/keep_alive_worker.dart';
import 'package:webvault/engine/moodle/academic_reminder_evaluator.dart';
import 'package:webvault/engine/moodle/moodle_mobile_ws_client.dart';
import 'package:webvault/engine/moodle/spada_profile_service.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/engine/notifications/notification_router.dart';
import 'package:webvault/engine/webview/cookie_sync_manager.dart';

class _MemStorage extends FlutterSecureStorage {
  final Map<String, String> data = <String, String>{};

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
      data[key];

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
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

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
    data.remove(key);
  }
}

class _AuditSiteRepo extends SiteRepository {
  _AuditSiteRepo(
    this.site, {
    SiteCredentials? creds,
    SyncedCookieSet? cookies,
    this.meta,
  })  : _creds = creds,
        _cookies = cookies,
        vault = SecureVaultService(storage: _MemStorage()),
        super(AppDatabase(), SecureVaultService(storage: _MemStorage()));

  final SecureVaultService vault;
  SiteProfile site;
  SiteCredentials? _creds;
  SyncedCookieSet? _cookies;
  Map<String, dynamic>? meta;

  @override
  Future<SiteProfile?> getById(String id) async => id == site.id ? site : null;

  @override
  Future<SiteCredentials?> readCredentials(String siteId) async => _creds;

  @override
  Future<SavedCredentialsBook> setDefaultCredential(
    String siteId,
    String username,
  ) async {
    if (_creds != null) {
      _creds = SiteCredentials(
        username: username,
        password: _creds!.password,
        displayName: _creds!.displayName,
        updatedAt: _creds!.updatedAt,
      );
    }
    return SavedCredentialsBook(
      items: _creds == null ? const <SiteCredentials>[] : <SiteCredentials>[_creds!],
      defaultUsername: username,
    );
  }

  @override
  Future<void> attachDisplayNameToCredential(
    String siteId,
    String username,
    String displayName,
  ) async {}

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async => _cookies;

  @override
  Future<void> saveCookies(String siteId, SyncedCookieSet cookies) async {
    _cookies = cookies;
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async => meta;

  @override
  Future<void> saveSessionMeta(
    String siteId,
    Map<String, dynamic> data,
  ) async {
    meta = Map<String, dynamic>.from(data);
  }

  @override
  Future<void> updateAuthStatus(String siteId, AuthStatus status) async {
    site = site.copyWith(authStatus: status);
  }
}

class _AuditAcademicRepo extends AcademicRepository {
  _AuditAcademicRepo() : super(AppDatabase());

  final Map<String, SiteCourse> courses = <String, SiteCourse>{};
  final Map<String, CourseItem> items = <String, CourseItem>{};

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      courses.values.toList();

  @override
  Future<CourseSemesterDiff> upsertEnrolledCourses(
    String siteId,
    List<SiteCourse> incoming,
  ) async {
    for (final c in incoming) {
      courses[c.id] = c;
    }
    return CourseSemesterDiff(
      hadPriorCourses: false,
      addedCourses: incoming,
      archivedCount: 0,
      activeCourses: incoming,
    );
  }

  @override
  Future<List<CourseTaskWithCourse>> getAllTasksForSite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      const <CourseTaskWithCourse>[];

  @override
  Future<List<CourseTaskWithCourse>> getTasksNeedingDeadlineCheck(
    String siteId,
  ) async =>
      const <CourseTaskWithCourse>[];

  @override
  Future<List<AttendanceSessionWithCourse>> getMonitorableAttendanceSessions(
    String siteId,
  ) async =>
      const <AttendanceSessionWithCourse>[];

  @override
  Future<List<AttendanceScheduleWithCourse>> getAllEnabledSchedulesForSite(
    String siteId,
  ) async =>
      const <AttendanceScheduleWithCourse>[];

  @override
  Future<void> applyCalendarDueEvents(
    String siteId,
    List<CourseItem> events,
    int nowMs,
  ) async {}
}

class _FakeLogRepo extends NotificationLogRepository {
  _FakeLogRepo() : super(AppDatabase());

  @override
  Future<bool> markSeenIfNew(WebNotificationPayload payload) async => false;
}

class _FakeRuleRepo extends NotificationRuleRepository {
  _FakeRuleRepo() : super(AppDatabase());

  @override
  Future<List<NotificationRule>> getEnabledBySite(String siteId) async =>
      const <NotificationRule>[];
}

class _SpyDispatcher implements NotificationDispatcher {
  final List<String> manualAlerts = <String>[];

  @override
  Future<void> dispatchNotification({
    required WebNotificationPayload payload,
    NotificationRule? rule,
    String? siteName,
  }) async {}

  @override
  Future<void> showManualActionRequired({
    required String siteId,
    required String siteName,
    String? reason,
    String? targetUrl,
  }) async {
    manualAlerts.add('$siteId:$reason');
  }
}

class _AuditHttpAdapter implements HttpClientAdapter {
  _AuditHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

class _InMemoryCookieManager implements CookieManager {
  final List<Cookie> store = <Cookie>[];
  final List<String> deletedDomains = <String>[];

  @override
  Future<List<Cookie>> getCookies({
    required WebUri url,
    InAppWebViewController? iosBelow11WebViewController,
    InAppWebViewController? webViewController,
  }) async =>
      List<Cookie>.from(store);

  @override
  Future<bool> setCookie({
    required WebUri url,
    required String name,
    required String value,
    String path = '/',
    String? domain,
    int? expiresDate,
    int? maxAge,
    bool? isSecure,
    bool? isHttpOnly,
    HTTPCookieSameSitePolicy? sameSite,
    InAppWebViewController? iosBelow11WebViewController,
    InAppWebViewController? webViewController,
  }) async {
    store.removeWhere((c) => c.name == name);
    store.add(
      Cookie(
        name: name,
        value: value,
        domain: domain ?? url.host,
        path: path,
        isSecure: isSecure,
        isHttpOnly: isHttpOnly,
      ),
    );
    return true;
  }

  @override
  Future<bool> deleteCookie({
    required WebUri url,
    required String name,
    String path = '/',
    String? domain,
    InAppWebViewController? iosBelow11WebViewController,
    InAppWebViewController? webViewController,
  }) async {
    store.removeWhere((c) => c.name == name);
    return true;
  }

  @override
  Future<bool> deleteCookies({
    required WebUri url,
    String path = '/',
    String? domain,
    InAppWebViewController? iosBelow11WebViewController,
    InAppWebViewController? webViewController,
  }) async {
    deletedDomains.add(domain ?? url.host);
    store.clear();
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Audit Bug Login & Sinkronisasi SPADA', () {
    test(
      'HttpFormReauthRunner membatalkan request via CancelToken tanpa merusak CircuitBreaker',
      () async {
        final site = SpadaPreset.createProfile(id: 'spada-cancel');
        final repo = _AuditSiteRepo(
          site,
          creds: const SiteCredentials(
            username: '124240083',
            password: r'$nanDitok555',
            updatedAt: 1000,
          ),
        );
        final breaker = CircuitBreaker();
        final cancelToken = CancelToken();
        final dio = Dio()
          ..httpClientAdapter = _AuditHttpAdapter((opts) async {
            cancelToken.cancel('user_cancelled');
            throw DioException.requestCancelled(
              requestOptions: opts,
              reason: 'user_cancelled',
            );
          });

        final runner = HttpFormReauthRunner(
          sites: repo,
          circuitBreaker: breaker,
          dio: dio,
        );
        final res = await runner.reauthenticate(
          repo.site,
          cancelToken: cancelToken,
        );
        expect(res.isSuccess, isFalse);
        expect(res.status, HttpFormReauthStatus.failed);
        expect(breaker.stateOf(site.id), CircuitState.closed);
        expect(repo.site.authStatus, isNot(AuthStatus.manualActionRequired));
      },
    );

    test(
      'HttpFormReauthRunner otomatis pulih dari HTTP 500 login page & reset manualLogout/reauthAttempts',
      () async {
        var loginGets = 0;
        final site = SpadaPreset.createProfile(id: 'spada-500');
        final repo = _AuditSiteRepo(
          site,
          creds: const SiteCredentials(
            username: '124240083',
            password: r'$nanDitok555',
            updatedAt: 1000,
          ),
          meta: <String, dynamic>{
            'manualLogout': true,
            'reauthAttempts': <int>[100, 200],
          },
        );
        final breaker = CircuitBreaker();
        final dio = Dio()
          ..httpClientAdapter = _AuditHttpAdapter((opts) async {
            if (opts.uri.path == '/login/index.php' && opts.method == 'GET') {
              loginGets++;
              if (loginGets == 1) {
                return ResponseBody.fromString('Server Error', 500);
              }
              return ResponseBody.fromString(
                '<form id="login" action="https://spada.upnyk.ac.id/login/index.php" method="post">'
                '<input type="hidden" name="logintoken" value="tok_ok" />'
                '<input id="username" name="username" />'
                '<input id="password" type="password" name="password" /></form>',
                200,
                headers: {
                  'set-cookie': ['MoodleSession=pre500; path=/'],
                },
              );
            }
            if (opts.uri.path == '/login/index.php' && opts.method == 'POST') {
              return ResponseBody.fromString(
                '',
                303,
                headers: {
                  'location': ['https://spada.upnyk.ac.id/my/'],
                  'set-cookie': ['MoodleSession=auth500; path=/; secure'],
                },
              );
            }
            if (opts.uri.path == '/my/') {
              return ResponseBody.fromString(
                '<html><script>M.cfg={"sesskey":"sk500_ok"};</script>'
                '<div id="nav-notification-popover-container" data-userid="32637"></div>'
                '<span class="usertext">SULTANNANG</span></html>',
                200,
              );
            }
            return ResponseBody.fromString('', 404);
          });

        final runner = HttpFormReauthRunner(
          sites: repo,
          circuitBreaker: breaker,
          dio: dio,
          clock: () => 50000,
        );
        final res = await runner.reauthenticate(repo.site);
        expect(res.isSuccess, isTrue);
        expect(loginGets, 2);
        expect(repo.site.authStatus, AuthStatus.active);
        expect(repo.meta?['manualLogout'], isFalse);
        expect(repo.meta?['reauthAttempts'], isEmpty);
        expect(repo.meta?['sesskey'], 'sk500_ok');
      },
    );

    test(
      'SpadaProfileService menolak auto-login diam-diam & fetchProfile saat manualLogout == true',
      () async {
        var httpCount = 0;
        final site = SpadaPreset.createProfile(id: 'spada-profile-leak');
        final repo = _AuditSiteRepo(
          site,
          creds: const SiteCredentials(
            username: '124240083',
            password: 'secret',
            updatedAt: 1000,
          ),
          meta: <String, dynamic>{'manualLogout': true},
        );
        final dio = Dio()
          ..httpClientAdapter = _AuditHttpAdapter((opts) async {
            httpCount++;
            return ResponseBody.fromString('', 500);
          });
        final service = SpadaProfileService(
          sites: repo,
          keepAlive: KeepAliveWorker(repo, dio: dio),
          reauthRunner: HttpFormReauthRunner(
            sites: repo,
            circuitBreaker: CircuitBreaker(),
            dio: dio,
          ),
          dio: dio,
        );

        final res = await service.refreshSessionAndProfile(repo.site);
        final prof = await service.fetchProfile(repo.site);
        expect(res.sessionActive, isFalse);
        expect(res.reauthenticated, isFalse);
        expect(prof, isNull);
        expect(httpCount, 0);
        expect(repo.meta?['manualLogout'], isTrue);
      },
    );

    test(
      'CookieSyncManager tetap menyuntikkan cookie HTTP baru meski WebView kosong/MoodleSession berbeda & clearWebViewCookies hapus domain',
      () async {
        final site = SpadaPreset.createProfile(id: 'spada-cookie-sync');
        final vault = SecureVaultService(storage: _MemStorage());
        await vault.writeWebViewSyncAt(site.id, 9000);
        await vault.writeCookies(site.id, <String, Object?>{
          'syncedAt': 5000,
          'domain': 'spada.upnyk.ac.id',
          'cookies': <Map<String, Object?>>[
            <String, Object?>{
              'name': 'MoodleSession',
              'value': 'fresh_http_sess_99',
              'domain': 'spada.upnyk.ac.id',
              'path': '/',
              'isSecure': true,
              'isHttpOnly': true,
            },
          ],
        });

        final cm = _InMemoryCookieManager();
        cm.store.add(
          Cookie(
            name: 'MoodleSession',
            value: 'old_logged_out_sess',
            domain: 'spada.upnyk.ac.id',
          ),
        );
        final manager = CookieSyncManager(
          vault,
          cookieManager: cm,
          clock: () => 12000,
        );

        final res = await manager.restoreToWebView(site);
        expect(res, CookieSyncResult.restoredToWebView);
        expect(
          cm.store.singleWhere((c) => c.name == 'MoodleSession').value,
          'fresh_http_sess_99',
        );

        await manager.clearWebViewCookies(site);
        expect(cm.store, isEmpty);
        expect(cm.deletedDomains, contains('spada.upnyk.ac.id'));
        expect(cm.deletedDomains, contains('.spada.upnyk.ac.id'));
        expect(await vault.readWebViewSyncAt(site.id), isNull);
      },
    );

    test(
      'SpadaSyncService membatalkan sinkronisasi bila manualLogout terjadi sebelum penulisan matkul',
      () async {
        final site = SpadaPreset.createProfile(id: 'spada-abort-logout')
            .copyWith(authStatus: AuthStatus.active);
        final repo = _AuditSiteRepo(
          site,
          cookies: const SyncedCookieSet(
            syncedAt: 1000,
            domain: 'spada.upnyk.ac.id',
            cookies: [
              SyncedCookie(
                name: 'MoodleSession',
                value: 'valid123',
                domain: 'spada.upnyk.ac.id',
              ),
            ],
          ),
          meta: <String, dynamic>{'sesskey': 'sk1', 'manualLogout': false},
        );
        final academicRepo = _AuditAcademicRepo();
        final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))
          ..httpClientAdapter = _AuditHttpAdapter((opts) async {
            if (opts.uri.toString().contains('core_course_get_enrolled')) {
              // Simulasikan pengguna menekan Keluar Sesi di tengah network call.
              repo.meta = <String, dynamic>{'manualLogout': true};
              return ResponseBody.fromString(
                jsonEncode([
                  {
                    'error': false,
                    'data': {
                      'courses': [
                        {
                          'id': 51365,
                          'fullname': 'Audit TI SI-A (20261)',
                          'shortname': '261SI-A',
                          'viewurl':
                              'https://spada.upnyk.ac.id/course/view.php?id=51365',
                          'hidden': false,
                        }
                      ],
                    },
                  },
                  {
                    'error': false,
                    'data': {'events': []},
                  },
                ]),
                200,
                headers: {'content-type': ['application/json']},
              );
            }
            return ResponseBody.fromString('', 404);
          });

        final sync = SpadaSyncService(
          sites: repo,
          academicRepo: academicRepo,
          router: NotificationRouter(
            notificationLogs: _FakeLogRepo(),
            rules: _FakeRuleRepo(),
            dispatcher: _SpyDispatcher(),
          ),
          evaluator: AcademicReminderEvaluator(
            academicRepo: academicRepo,
            onCancel: (_) async {},
            onNotify: ({
              required id,
              required kind,
              required soundResourceName,
              required title,
              required body,
              required siteId,
              targetUrl,
            }) async {},
          ),
          dio: dio,
        );

        final out = await sync.syncSite(repo.site, forceFullScan: true);
        expect(out.cancelled, isTrue);
        expect(academicRepo.courses, isEmpty);
      },
    );

    test(
      'SpadaSyncService menandai wsDisabledUntil saat WS membalas accessexception agar sync berikutnya instan ke AJAX',
      () async {
        var wsTokenHits = 0;
        var wsRestHits = 0;
        var ajaxHits = 0;
        final now = 1000000;
        final site = SpadaPreset.createProfile(id: 'spada-ws-cache')
            .copyWith(authStatus: AuthStatus.active);
        final repo = _AuditSiteRepo(
          site,
          creds: const SiteCredentials(
            username: '124240083',
            password: 'pw',
            updatedAt: 500,
          ),
          cookies: const SyncedCookieSet(
            syncedAt: 1000,
            domain: 'spada.upnyk.ac.id',
            cookies: [
              SyncedCookie(
                name: 'MoodleSession',
                value: 'valid',
                domain: 'spada.upnyk.ac.id',
              ),
            ],
          ),
          meta: <String, dynamic>{'sesskey': 'sk_ajax', 'manualLogout': false},
        );
        final academicRepo = _AuditAcademicRepo();
        final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))
          ..httpClientAdapter = _AuditHttpAdapter((opts) async {
            final p = opts.uri.path;
            if (p == '/login/token.php') {
              wsTokenHits++;
              return ResponseBody.fromString(
                jsonEncode({'token': 'ws_tok_1'}),
                200,
              );
            }
            if (p == '/webservice/rest/server.php') {
              wsRestHits++;
              final fn = opts.uri.queryParameters['wsfunction'] ?? '';
              if (fn == 'core_webservice_get_site_info') {
                return ResponseBody.fromString(
                  jsonEncode({'userid': 32637, 'fullname': 'Dito'}),
                  200,
                );
              }
              return ResponseBody.fromString(
                jsonEncode({
                  'exception': 'webservice_access_exception',
                  'errorcode': 'accessexception',
                  'message': 'Access control exception',
                }),
                200,
              );
            }
            if (p == '/lib/ajax/service.php') {
              ajaxHits++;
              return ResponseBody.fromString(
                jsonEncode([
                  {
                    'error': false,
                    'data': {'courses': []},
                  },
                  {
                    'error': false,
                    'data': {'events': []},
                  },
                ]),
                200,
              );
            }
            return ResponseBody.fromString('', 200);
          });

        final wsClient = MoodleMobileWsClient(
          sites: repo,
          dio: dio,
          clock: () => now,
        );
        final sync = SpadaSyncService(
          sites: repo,
          academicRepo: academicRepo,
          router: NotificationRouter(
            notificationLogs: _FakeLogRepo(),
            rules: _FakeRuleRepo(),
            dispatcher: _SpyDispatcher(),
          ),
          evaluator: AcademicReminderEvaluator(
            academicRepo: academicRepo,
            onCancel: (_) async {},
            onNotify: ({
              required id,
              required kind,
              required soundResourceName,
              required title,
              required body,
              required siteId,
              targetUrl,
            }) async {},
          ),
          wsClient: wsClient,
          dio: dio,
          clock: () => now,
        );

        await sync.syncSite(repo.site, forceFullScan: true);
        expect(wsTokenHits, 1);
        expect(wsRestHits, 2); // site_info + blocked course call
        expect(ajaxHits, 1);
        expect((repo.meta?['wsDisabledUntil'] as num?)?.toInt(), greaterThan(now));

        // Sinkronisasi ke-2 TIDAK boleh memanggil /login/token.php maupun WS REST lagi!
        await sync.syncSite(repo.site, forceFullScan: true);
        expect(wsTokenHits, 1);
        expect(wsRestHits, 2);
        expect(ajaxHits, 2);
      },
    );

    test(
      'SpadaProfileService saat SUDAH login selalu menembak keep-alive web request (bebas cooldown sistem) & auto-reauth bila sesi kedaluwarsa, serta membedakan networkError',
      () async {
        var now = 1000000;
        var myHits = 0;
        var sessionExpired = false;
        final site = SpadaPreset.createProfile(id: 'spada-prof-keepalive')
            .copyWith(authStatus: AuthStatus.active);
        final repo = _AuditSiteRepo(
          site,
          creds: const SiteCredentials(
            username: '124240083',
            password: r'$nanDitok555',
            updatedAt: 500,
          ),
          cookies: const SyncedCookieSet(
            syncedAt: 999000,
            domain: 'spada.upnyk.ac.id',
            cookies: [
              SyncedCookie(
                name: 'MoodleSession',
                value: 'active_1',
                domain: 'spada.upnyk.ac.id',
              ),
            ],
          ),
          meta: <String, dynamic>{
            'manualLogout': false,
            'lastKeepAliveAt': 999500,
            'userid': '32637',
          },
        );
        var simulateOffline = false;
        final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
          ..httpClientAdapter = _AuditHttpAdapter((opts) async {
            if (simulateOffline) {
              throw DioException(
                requestOptions: opts,
                type: DioExceptionType.connectionTimeout,
                message: 'timeout',
              );
            }
            final p = opts.uri.path;
            if (p == '/my/') {
              myHits++;
              if (sessionExpired) {
                return ResponseBody.fromString(
                  '',
                  303,
                  headers: {
                    'location': ['https://spada.upnyk.ac.id/login/index.php'],
                  },
                );
              }
              return ResponseBody.fromString(
                '<html><script>M.cfg={"sesskey":"sk_ka"};</script>'
                '<div id="nav-notification-popover-container" data-userid="32637"></div></html>',
                200,
              );
            }
            if (p == '/login/index.php' && opts.method == 'GET') {
              return ResponseBody.fromString(
                '<form id="login" action="https://spada.upnyk.ac.id/login/index.php" method="post">'
                '<input type="hidden" name="logintoken" value="tok_ka" />'
                '<input id="username" name="username" />'
                '<input id="password" type="password" name="password" /></form>',
                200,
                headers: {
                  'set-cookie': ['MoodleSession=pre_ka; path=/'],
                },
              );
            }
            if (p == '/login/index.php' && opts.method == 'POST') {
              sessionExpired = false;
              return ResponseBody.fromString(
                '',
                303,
                headers: {
                  'location': ['https://spada.upnyk.ac.id/my/'],
                  'set-cookie': ['MoodleSession=recovered_ka; path=/; secure'],
                },
              );
            }
            return ResponseBody.fromString('', 200);
          });

        final service = SpadaProfileService(
          sites: repo,
          keepAlive: KeepAliveWorker(repo, dio: dio, clock: () => now),
          reauthRunner: HttpFormReauthRunner(
            sites: repo,
            circuitBreaker: CircuitBreaker(),
            dio: dio,
            clock: () => now,
          ),
          dio: dio,
          clock: () => now,
        );

        // 1. Pull berulang selisih 1 detik tetap menembak /my/ (bukan diblokir cooldown rutin).
        now += 1000;
        final res1 = await service.runCancellableRefresh(repo.site);
        now += 1000;
        final res2 = await service.runCancellableRefresh(repo.site);
        expect(res1.sessionActive, isTrue);
        expect(res1.reauthenticated, isFalse);
        expect(res2.sessionActive, isTrue);
        expect(myHits, 2);
        expect(repo.meta?['lastKeepAliveAt'], now);

        // 2. Sesi kedaluwarsa di server (303) -> pull refresh langsung auto-login ulang.
        sessionExpired = true;
        final res3 = await service.runCancellableRefresh(repo.site);
        expect(res3.sessionActive, isTrue);
        expect(res3.reauthenticated, isTrue);
        expect((await repo.readCookies(site.id))!.cookies.first.value, 'recovered_ka');

        // 3. Koneksi putus -> isNetworkError == true agar UI tidak salah menampilkan "SPADA Belum Aktif".
        simulateOffline = true;
        final resOffline = await service.runCancellableRefresh(repo.site);
        expect(resOffline.sessionActive, isFalse);
        expect(resOffline.isNetworkError, isTrue);
      },
    );
  });
}
