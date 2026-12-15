import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/utils/user_agent_helper.dart';
import 'package:webvault/data/models/notification_rule.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/models/web_notification_payload.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/notification_rule_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/keep_alive_worker.dart';
import 'package:webvault/engine/background/notification_poller.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/engine/notifications/notification_router.dart';

class _FakeSiteRepository extends SiteRepository {
  _FakeSiteRepository(this.profile, {this.cookies})
      : super(AppDatabase(), SecureVaultService());

  SiteProfile profile;
  SyncedCookieSet? cookies;
  Map<String, dynamic>? sessionMeta;
  final List<SiteCredentials> credentialItems = <SiteCredentials>[];
  String? defaultUsername;
  final Map<String, String> attachedDisplayNames = <String, String>{};

  @override
  Future<SiteProfile?> getById(String id) async =>
      id == profile.id ? profile : null;

  @override
  Future<SavedCredentialsBook> readCredentialsBook(String siteId) async =>
      SavedCredentialsBook(
        items: List<SiteCredentials>.unmodifiable(credentialItems),
        defaultUsername: defaultUsername,
      );

  @override
  Future<void> attachDisplayNameToCredential(
    String siteId,
    String username,
    String displayName,
  ) async {
    attachedDisplayNames[username] = displayName;
    final idx = credentialItems.indexWhere((c) => c.username == username);
    if (idx >= 0) {
      credentialItems[idx] =
          credentialItems[idx].copyWith(displayName: displayName);
    }
  }

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async => cookies;

  @override
  Future<void> saveCookies(String siteId, SyncedCookieSet c) async {
    cookies = c;
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async =>
      sessionMeta;

  @override
  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> meta) async {
    sessionMeta = meta;
  }

  @override
  Future<void> updateAuthStatus(String id, AuthStatus status) async {
    profile = profile.copyWith(authStatus: status);
  }
}

class _FakeNotifLogRepo extends NotificationLogRepository {
  _FakeNotifLogRepo() : super(AppDatabase());
  final Set<String> _seen = <String>{};

  @override
  Future<bool> markSeenIfNew(WebNotificationPayload payload) async =>
      _seen.add(NotificationLogRepository.hashOf(payload));
}

class _FakeRuleRepo extends NotificationRuleRepository {
  _FakeRuleRepo() : super(AppDatabase());

  @override
  Future<List<NotificationRule>> getEnabledBySite(String siteId) async =>
      const <NotificationRule>[];
}

class _FakeDispatcher implements NotificationDispatcher {
  final List<WebNotificationPayload> sent = <WebNotificationPayload>[];

  @override
  Future<void> dispatchNotification({
    required WebNotificationPayload payload,
    NotificationRule? rule,
    String? siteName,
  }) async {
    sent.add(payload);
  }

  @override
  Future<void> showManualActionRequired({
    required String siteId,
    required String siteName,
    String? reason,
    String? targetUrl,
  }) async {}
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options, String body)
      handler;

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
    return handler(options, utf8.decode(bytes));
  }

  @override
  void close({bool force = false}) {}
}

SiteProfile _site({
  AuthStatus authStatus = AuthStatus.unknown,
  String? notifEndpoint,
  String notifMethod = 'GET',
  String? notifMapping,
}) =>
    SiteProfile(
      id: 'spada-1',
      name: 'SPADA UPNYK',
      baseUrl: 'https://spada.upnyk.ac.id',
      loginUrlPattern: '/login/index.php',
      usernameSelector: '#username',
      passwordSelector: '#password',
      submitSelector: '#loginbtn',
      userAgent: UserAgentHelper.defaultUserAgent,
      keepAliveUrl: 'https://spada.upnyk.ac.id/my/',
      notificationMode: NotificationMode.restPoll,
      notificationEndpoint: notifEndpoint,
      notificationHttpMethod: notifMethod,
      notificationJsonMapping: notifMapping,
      authStatus: authStatus,
      createdAt: 1000,
      updatedAt: 1000,
    );

void main() {
  group('KeepAliveWorker', () {
    test('ping 200 mengirim UA & Cookie, memperbarui Set-Cookie, dan menyimpan sesskey',
        () async {
      final repo = _FakeSiteRepository(
        _site(),
        cookies: const SyncedCookieSet(
          syncedAt: 1000,
          domain: 'spada.upnyk.ac.id',
          cookies: [
            SyncedCookie(
              name: 'MoodleSession',
              value: 'sess_old',
              domain: 'spada.upnyk.ac.id',
              isSecure: true,
            ),
            SyncedCookie(
              name: 'cookiesession1',
              value: 'sticky_1',
              domain: 'spada.upnyk.ac.id',
              isHttpOnly: true,
            ),
          ],
        ),
      );

      final adapter = _MockAdapter((options, _) async {
        expect(options.followRedirects, isFalse);
        expect(options.headers['User-Agent'], UserAgentHelper.defaultUserAgent);
        expect(options.headers['Cookie'], contains('MoodleSession=sess_old'));
        expect(options.headers['Cookie'], contains('cookiesession1=sticky_1'));
        return ResponseBody.fromString(
          '<html><script>M.cfg={"sesskey":"FreshSessKey99"};</script>'
          '<div id="nav-notification-popover-container" data-userid="4321"></div></html>',
          200,
          headers: {
            'set-cookie': [
              'MoodleSession=sess_rotated; path=/; secure',
            ],
          },
        );
      });

      final worker = KeepAliveWorker(
        repo,
        dio: Dio()..httpClientAdapter = adapter,
        clock: () => 2000,
      );

      final out = await worker.ping(repo.profile);

      expect(out.status, KeepAliveStatus.ok);
      expect(out.httpStatus, 200);
      expect(repo.profile.authStatus, AuthStatus.active);
      expect(
        repo.cookies?.cookies.firstWhere((c) => c.name == 'MoodleSession').value,
        'sess_rotated',
      );
      // Cookie sticky-session yang tidak dikirim ulang tetap dipertahankan.
      expect(
        repo.cookies?.cookies.any((c) => c.name == 'cookiesession1'),
        isTrue,
      );
      expect(repo.sessionMeta?['sesskey'], 'FreshSessKey99');
      expect(repo.sessionMeta?['userid'], '4321');
    });

    test('mengembalikan EXPIRED saat menerima 302 menuju halaman login', () async {
      final repo = _FakeSiteRepository(_site(authStatus: AuthStatus.active));
      final worker = KeepAliveWorker(
        repo,
        dio: Dio()
          ..httpClientAdapter = _MockAdapter((_, _) async => ResponseBody.fromString(
                '',
                302,
                headers: {
                  'location': ['https://spada.upnyk.ac.id/login/index.php'],
                },
              )),
      );

      final out = await worker.ping(repo.profile);
      expect(out.status, KeepAliveStatus.expired);
      expect(repo.profile.authStatus, AuthStatus.expired);
    });

    test('mengembalikan EXPIRED saat menerima HTTP 401 atau HTML form password',
        () async {
      final repo = _FakeSiteRepository(_site(authStatus: AuthStatus.active));
      final worker401 = KeepAliveWorker(
        repo,
        dio: Dio()
          ..httpClientAdapter =
              _MockAdapter((_, _) async => ResponseBody.fromString('', 401)),
      );
      expect((await worker401.ping(repo.profile)).status, KeepAliveStatus.expired);

      final workerForm = KeepAliveWorker(
        repo,
        dio: Dio()
          ..httpClientAdapter = _MockAdapter((_, _) async =>
              ResponseBody.fromString('<form><input type="password"></form>', 200)),
      );
      expect(
          (await workerForm.ping(repo.profile)).status, KeepAliveStatus.expired);
    });

    test(
        'ping menempelkan displayName HANYA ke pemilik sesi aktif, bukan ke akun default lain',
        () async {
      final repo = _FakeSiteRepository(
        _site(authStatus: AuthStatus.active),
        cookies: const SyncedCookieSet(
          syncedAt: 1000,
          domain: 'spada.upnyk.ac.id',
          cookies: [
            SyncedCookie(
              name: 'MoodleSession',
              value: 'sess_owner_83',
              domain: 'spada.upnyk.ac.id',
              isSecure: true,
            ),
          ],
        ),
      )
        ..sessionMeta = <String, dynamic>{'username': '124240083'}
        ..defaultUsername = '124240018'
        ..credentialItems.addAll(const <SiteCredentials>[
          SiteCredentials(
            username: '124240083',
            password: 'pw1',
            updatedAt: 1,
          ),
          SiteCredentials(
            username: '124240018',
            password: 'pw2',
            updatedAt: 2,
          ),
        ]);

      final worker = KeepAliveWorker(
        repo,
        dio: Dio()
          ..httpClientAdapter = _MockAdapter((_, _) async => ResponseBody.fromString(
                '<html><script>M.cfg={"sesskey":"Key83"};</script>'
                '<span class="usertext mr-1">SULTANNANG NANDITO SETIYAWAN</span>'
                '<div id="nav-notification-popover-container" data-userid="83"></div></html>',
                200,
              )),
      );

      final out = await worker.ping(repo.profile);
      expect(out.status, KeepAliveStatus.ok);
      expect(repo.attachedDisplayNames['124240083'], 'SULTANNANG NANDITO SETIYAWAN');
      expect(repo.attachedDisplayNames.containsKey('124240018'), isFalse);
      expect(
        repo.credentialItems.firstWhere((c) => c.username == '124240018').displayName,
        isNull,
      );
    });

    test('tidak menimpa status MANUAL_ACTION_REQUIRED jika sesi masih expired',
        () async {
      final repo = _FakeSiteRepository(
        _site(authStatus: AuthStatus.manualActionRequired),
      );
      final worker = KeepAliveWorker(
        repo,
        dio: Dio()
          ..httpClientAdapter =
              _MockAdapter((_, _) async => ResponseBody.fromString('', 401)),
      );

      final out = await worker.ping(repo.profile);
      expect(out.status, KeepAliveStatus.expired);
      expect(repo.profile.authStatus, AuthStatus.manualActionRequired);
    });
  });

  group('Integrasi sesskey KeepAliveWorker -> NotificationPoller', () {
    test('NotificationPoller mengganti {{sesskey}} & {{userid}} dan melewati item read:true',
        () async {
      final site = _site(
        notifEndpoint:
            'https://spada.upnyk.ac.id/lib/ajax/service.php?sesskey={{sesskey}}&info=message_popup_get_popup_notifications',
        notifMethod: 'POST',
        notifMapping: jsonEncode({
          'itemsPath': '0.data.notifications',
          'id': 'id',
          'title': 'subject',
          'body': 'smallmessage',
          'url': 'contexturl',
          'tag': 'component',
          'timestamp': 'timecreated',
          'skipRead': true,
          'requestBody': [
            {
              'index': 0,
              'methodname': 'message_popup_get_popup_notifications',
              'args': {
                'limit': 20,
                'offset': 0,
                'useridto': '{{userid}}',
              }
            }
          ],
        }),
      );
      final repo = _FakeSiteRepository(site);
      final dispatcher = _FakeDispatcher();
      final router = NotificationRouter(
        notificationLogs: _FakeNotifLogRepo(),
        rules: _FakeRuleRepo(),
        dispatcher: dispatcher,
      );

      final adapter = _MockAdapter((options, reqBody) async {
        if (options.uri.path == '/my/') {
          return ResponseBody.fromString(
            '<script>M.cfg={"sesskey":"KeyMoodle777"};</script>'
            '<div id="nav-notification-popover-container" data-userid="55501"></div>',
            200,
          );
        }
        expect(options.uri.toString(),
            'https://spada.upnyk.ac.id/lib/ajax/service.php?sesskey=KeyMoodle777&info=message_popup_get_popup_notifications');
        expect(reqBody, contains('"useridto":"55501"'));
        return ResponseBody.fromString(
          jsonEncode([
            {
              'error': false,
              'data': {
                'notifications': [
                  {
                    'id': 54,
                    'subject': 'Sudah Dibaca',
                    'smallmessage': 'Lama',
                    'contexturl': 'https://spada.upnyk.ac.id/my/',
                    'timecreated': 1700000000,
                    'read': true,
                    'deleted': false,
                    'component': 'mod_forum',
                  },
                  {
                    'id': 55,
                    'subject': 'Tugas Kuliah',
                    'smallmessage': 'Dikumpulkan hari ini',
                    'contexturl': 'https://spada.upnyk.ac.id/mod/assign/view.php?id=5',
                    'timecreated': 1700000100,
                    'read': false,
                    'deleted': false,
                    'component': 'mod_assign',
                  }
                ]
              }
            }
          ]),
          200,
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final worker = KeepAliveWorker(repo, dio: dio);
      final poller = NotificationPoller(sites: repo, router: router, dio: dio);

      // Sebelum sesskey & userid tersedia, polling dilewati aman.
      final before = await poller.pollRest(site);
      expect(before.dispatchedCount, 0);

      // KeepAliveWorker mengambil sesskey & userid, lalu NotificationPoller memakainya.
      await worker.ping(site);
      final after = await poller.pollRest(site);
      expect(after.dispatchedCount, 1);
      expect(dispatcher.sent.single.title, 'Tugas Kuliah');
      expect(dispatcher.sent.single.externalId, '55');
      expect(dispatcher.sent.single.tag, 'mod_assign');
      expect(dispatcher.sent.single.receivedAt, 1700000100000);
    });

    test('enableUnreadCountGate melewati unduhan 40KB saat unread count == 0',
        () async {
      final site = _site(
        notifEndpoint:
            'https://spada.upnyk.ac.id/lib/ajax/service.php?sesskey={{sesskey}}&info=message_popup_get_popup_notifications',
        notifMethod: 'POST',
        notifMapping: jsonEncode({
          'itemsPath': '0.data.notifications',
          'id': 'id',
          'title': 'subject',
          'body': 'smallmessage',
          'url': 'contexturl',
          'tag': 'component',
          'timestamp': 'timecreated',
          'skipRead': true,
          'unreadCountPreflight': true,
        }),
      );
      final repo = _FakeSiteRepository(site);
      repo.sessionMeta = <String, dynamic>{'sesskey': 'sk1', 'userid': '999'};
      final dispatcher = _FakeDispatcher();
      final router = NotificationRouter(
        notificationLogs: _FakeNotifLogRepo(),
        rules: _FakeRuleRepo(),
        dispatcher: dispatcher,
      );

      var unreadReturn = 0;
      final calls = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options, _) async {
          final info = options.uri.queryParameters['info'] ?? '';
          calls.add(info);
          if (info == 'message_popup_get_unread_popup_notification_count') {
            return ResponseBody.fromString(
              jsonEncode([
                {'error': false, 'data': unreadReturn}
              ]),
              200,
            );
          }
          return ResponseBody.fromString(
            jsonEncode([
              {
                'error': false,
                'data': {
                  'notifications': [
                    {
                      'id': 88,
                      'subject': 'Presensi Dibuka',
                      'smallmessage': 'Isi hadir',
                      'contexturl': 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=8',
                      'timecreated': 1700000200,
                      'read': false,
                      'deleted': false,
                      'component': 'mod_attendance',
                    }
                  ]
                }
              }
            ]),
            200,
          );
        });

      final poller = NotificationPoller(
        sites: repo,
        router: router,
        dio: dio,
        enableUnreadCountGate: true,
      );

      // Saat unread == 0, endpoint payload penuh TIDAK dipanggil.
      final quiet = await poller.pollRest(site);
      expect(quiet.dispatchedCount, 0);
      expect(quiet.didHttpRequest, isTrue);
      expect(calls, ['message_popup_get_unread_popup_notification_count']);
      expect(dispatcher.sent, isEmpty);

      // Saat unread == 1, baru mengambil payload penuh & mengirim notif.
      calls.clear();
      unreadReturn = 1;
      final active = await poller.pollRest(site);
      expect(active.dispatchedCount, 1);
      expect(calls, [
        'message_popup_get_unread_popup_notification_count',
        'message_popup_get_popup_notifications',
      ]);
      expect(dispatcher.sent.single.title, 'Presensi Dibuka');
    });
  });
}

