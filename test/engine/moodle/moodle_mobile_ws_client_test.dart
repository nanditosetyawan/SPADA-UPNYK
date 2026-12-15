import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/constants/app_constants.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/log_sanitizer.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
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
import 'package:webvault/engine/background/notification_poller.dart';
import 'package:webvault/engine/moodle/academic_reminder_evaluator.dart';
import 'package:webvault/engine/moodle/moodle_mobile_ws_client.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/engine/notifications/notification_router.dart';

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
}

class _MemSiteRepo extends SiteRepository {
  _MemSiteRepo({this.creds, this.cookies})
      : super(AppDatabase(), SecureVaultService(storage: _MemStorage()));

  SiteCredentials? creds;
  SyncedCookieSet? cookies;
  Map<String, dynamic>? meta;

  @override
  Future<SiteCredentials?> readCredentials(String siteId) async => creds;

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async => cookies;

  @override
  Future<void> saveCookies(String siteId, SyncedCookieSet cookies) async {
    this.cookies = cookies;
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async => meta;

  @override
  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> meta) async {
    this.meta = meta;
  }
}

class _MemAcademicRepo extends AcademicRepository {
  _MemAcademicRepo() : super(AppDatabase());

  final Map<String, SiteCourse> courses = <String, SiteCourse>{};
  final Map<String, CourseItem> items = <String, CourseItem>{};
  final Map<String, List<AttendanceSession>> sessions =
      <String, List<AttendanceSession>>{};
  final Map<String, List<AttendanceSchedule>> schedules =
      <String, List<AttendanceSchedule>>{};

  @override
  Future<CourseSemesterDiff> upsertEnrolledCourses(
    String siteId,
    List<SiteCourse> incoming,
  ) async {
    final hadPrior = courses.values.any((c) => c.isCurrentSemester);
    final activeRemote = incoming.map((c) => c.remoteCourseId).toSet();
    var archived = 0;
    for (final e in courses.entries.toList()) {
      if (e.value.isCurrentSemester &&
          !activeRemote.contains(e.value.remoteCourseId)) {
        courses[e.key] = e.value.copyWith(isCurrentSemester: false);
        archived++;
      }
    }
    final added = <SiteCourse>[];
    final active = <SiteCourse>[];
    for (final c in incoming) {
      final prev = courses[c.id];
      if (prev == null) {
        courses[c.id] = c.copyWith(isCurrentSemester: true);
        added.add(courses[c.id]!);
      } else {
        courses[c.id] = prev.copyWith(
          fullname: c.fullname,
          shortname: c.shortname,
          isCurrentSemester: true,
        );
      }
      active.add(courses[c.id]!);
    }
    return CourseSemesterDiff(
      hadPriorCourses: hadPrior,
      addedCourses: added,
      archivedCount: archived,
      activeCourses: active,
    );
  }

  @override
  Future<List<SiteCourse>> upsertPastCourses(
    String siteId,
    List<SiteCourse> pastCourses,
  ) async {
    final saved = <SiteCourse>[];
    for (final c in pastCourses) {
      if (!courses.containsKey(c.id)) {
        final created = c.copyWith(
          isCurrentSemester: false,
          monitorEnabled: false,
        );
        courses[c.id] = created;
        saved.add(created);
      }
    }
    return saved;
  }

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      courses.values
          .where((c) => !currentSemesterOnly || c.isCurrentSemester)
          .toList();

  @override
  Future<CourseItemDiff> upsertCourseItems(
    SiteCourse course,
    List<CourseItem> incoming,
    int nowMs,
  ) async {
    final hasBaseline = course.baselineSyncedAt != null;
    final newMats = <CourseItem>[];
    final newTasks = <CourseItem>[];
    for (final it in incoming) {
      final prev = items[it.id];
      if (prev == null) {
        items[it.id] = it;
        if (hasBaseline && course.monitorEnabled && course.isCurrentSemester) {
          if (it.category == CourseItemCategory.material) newMats.add(it);
          if (it.category == CourseItemCategory.task) newTasks.add(it);
        }
      } else {
        items[it.id] = prev.copyWith(
          dueAt: it.dueAt ?? prev.dueAt,
          isSubmitted:
              it.submissionStatus != null ? it.isSubmitted : prev.isSubmitted,
          submissionStatus: it.submissionStatus ?? prev.submissionStatus,
          updatedAt: nowMs,
        );
      }
    }
    return CourseItemDiff(newMaterials: newMats, newTasks: newTasks);
  }

  @override
  Future<List<CourseItem>> getItemsByCourse(String courseId) async =>
      items.values.where((i) => i.courseId == courseId).toList();

  @override
  Future<List<CourseTaskWithCourse>> getAllTasksForSite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      items.values
          .where((i) => i.category == CourseItemCategory.task)
          .map(
            (i) => CourseTaskWithCourse(
              course: courses[i.courseId]!,
              item: i,
              pendingCountInCourse: 1,
            ),
          )
          .toList();

  @override
  Future<List<CourseTaskWithCourse>> getTasksNeedingDeadlineCheck(
    String siteId,
  ) async =>
      const <CourseTaskWithCourse>[];

  @override
  Future<void> replaceAttendanceSessionsForCourse(
    SiteCourse course,
    List<AttendanceSession> incoming,
  ) async {
    sessions[course.id] = incoming;
  }

  @override
  Future<List<AttendanceSession>> getAttendanceSessionsByCourse(
    String courseId,
  ) async =>
      sessions[courseId] ?? const <AttendanceSession>[];

  @override
  Future<List<AttendanceSessionWithCourse>> getMonitorableAttendanceSessions(
    String siteId,
  ) async =>
      const <AttendanceSessionWithCourse>[];

  @override
  Future<List<AttendanceSchedule>> getSchedulesByCourse(String courseId) async =>
      schedules[courseId] ?? const <AttendanceSchedule>[];

  @override
  Future<List<AttendanceScheduleWithCourse>> getAllEnabledSchedulesForSite(
    String siteId,
  ) async =>
      const <AttendanceScheduleWithCourse>[];

  @override
  Future<void> updateCourseSyncMetadata(
    String courseId, {
    int? attendanceCmid,
    String? attendanceUrl,
    int? baselineSyncedAt,
    required int lastSyncedAt,
  }) async {
    final c = courses[courseId];
    if (c == null) return;
    courses[courseId] = c.copyWith(
      attendanceCmid: attendanceCmid ?? c.attendanceCmid,
      attendanceUrl: attendanceUrl ?? c.attendanceUrl,
      baselineSyncedAt: baselineSyncedAt ?? c.baselineSyncedAt,
      lastSyncedAt: lastSyncedAt,
    );
  }
}

class _FakeLogRepo extends NotificationLogRepository {
  _FakeLogRepo() : super(AppDatabase());
  final Set<String> seen = <String>{};

  @override
  Future<bool> markSeenIfNew(WebNotificationPayload payload) async =>
      seen.add('${payload.externalId}:${payload.title}:${payload.body}');
}

class _FakeRuleRepo extends NotificationRuleRepository {
  _FakeRuleRepo() : super(AppDatabase());

  @override
  Future<List<NotificationRule>> getEnabledBySite(String siteId) async =>
      const <NotificationRule>[];
}

class _FakeDispatcher implements NotificationDispatcher {
  final List<WebNotificationPayload> dispatched = <WebNotificationPayload>[];

  @override
  Future<void> dispatchNotification({
    required WebNotificationPayload payload,
    NotificationRule? rule,
    String? siteName,
  }) async {
    dispatched.add(payload);
  }

  @override
  Future<void> showManualActionRequired({
    required String siteId,
    required String siteName,
    String? reason,
    String? targetUrl,
  }) async {}
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      handler(options);
}

ResponseBody _jsonBody(Object data, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: <String, List<String>>{
        'content-type': ['application/json'],
      },
    );

void main() {
  test('LogSanitizer menyensor wstoken dan privatetoken', () {
    final sanitizedUrl = LogSanitizer.sanitizeUrl(
      'https://spada.upnyk.ac.id/webservice/rest/server.php?wstoken=secretws123&privatetoken=priv999&wsfunction=test',
    );
    expect(sanitizedUrl, isNot(contains('secretws123')));
    expect(sanitizedUrl, isNot(contains('priv999')));

    final sanitizedJson = LogSanitizer.sanitize(
      '{"token":"tok_abc","privatetoken":"priv_xyz","wsfunction":"core_course"}',
    );
    expect(sanitizedJson, isNot(contains('tok_abc')));
    expect(sanitizedJson, isNot(contains('priv_xyz')));
  });

  test('MoodleMobileWsClient caching token, auto-refresh invalidtoken, dan cooldown', () async {
    var nowMs = 1_000_000;
    var tokenSeq = 0;
    var allowTokenCall = true;
    var forceInvalidTokenOnce = true;
    var wsDisabledMode = false;
    final recordedRequests = <String>[];

    final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))
      ..httpClientAdapter = _FakeAdapter((req) {
        final u = req.uri.toString();
        final body = req.data?.toString() ?? '';
        recordedRequests.add('$u|$body');

        if (u.endsWith('/login/token.php')) {
          if (wsDisabledMode) {
            return _jsonBody({
              'error': 'Web services disabled',
              'errorcode': 'enablewsdescription',
            });
          }
          if (!allowTokenCall) {
            return _jsonBody({
              'error': 'Invalid login',
              'errorcode': 'invalidlogin',
            });
          }
          tokenSeq++;
          return _jsonBody({
            'token': 'wstok_$tokenSeq',
            'privatetoken': 'priv_$tokenSeq',
          });
        }

        if (u.contains('webservice/rest/server.php')) {
          final parsed = Uri.splitQueryString(body);
          if (parsed['wsfunction'] == 'core_webservice_get_site_info') {
            return _jsonBody({'userid': 32637, 'sitename': 'SPADA UPNYK'});
          }
          if (parsed['wsfunction'] == 'mod_assign_get_assignments') {
            if (forceInvalidTokenOnce && parsed['wstoken'] == 'wstok_1') {
              forceInvalidTokenOnce = false;
              return _jsonBody({
                'exception': 'moodle_exception',
                'errorcode': 'invalidtoken',
                'message': 'Invalid token',
              });
            }
            // Pastikan parameter list courseids diflatten & token tidak berada di URL.
            expect(req.uri.queryParameters.containsKey('wstoken'), isFalse);
            expect(parsed['courseids[0]'], '101');
            expect(parsed['courseids[1]'], '202');
            expect(parsed['wstoken'], 'wstok_2');
            return _jsonBody({'courses': []});
          }
        }
        return _jsonBody({'error': 'unexpected'}, status: 404);
      });

    final siteRepo = _MemSiteRepo(
      creds: const SiteCredentials(
        username: '124230001',
        password: 'pw1',
        updatedAt: 500,
      ),
    );
    final client = MoodleMobileWsClient(
      sites: siteRepo,
      dio: dio,
      clock: () => nowMs,
    );
    final site = SpadaPreset.createProfile(id: 'spada-1', nowMs: nowMs);

    // 1. Acquire token pertama kali + userid via get_site_info.
    final t1 = await client.ensureToken(site);
    expect(t1.token, 'wstok_1');
    expect(t1.userid, '32637');
    expect(t1.httpRequests, 2);

    // 2. Pemanggilan kedua dari cache: 0 request HTTP.
    final t2 = await client.ensureToken(site);
    expect(t2.token, 'wstok_1');
    expect(t2.httpRequests, 0);

    // 3. callRest kena invalidtoken -> otomatis refresh ke wstok_2 & retry sukses.
    final callRes = await client.callRest(
      site,
      wsfunction: 'mod_assign_get_assignments',
      params: const <String, Object?>{
        'courseids': <int>[101, 202],
      },
    );
    expect(callRes.ok, isTrue);
    expect(siteRepo.meta?['wsToken'], 'wstok_2');

    // 4. Kegagalan login mengaktifkan cooldown 5 menit, tapi reset saat password berubah.
    allowTokenCall = false;
    siteRepo.meta = <String, dynamic>{};
    siteRepo.creds = const SiteCredentials(
      username: '124230001',
      password: 'wrong',
      updatedAt: 600,
    );
    final fail1 = await client.ensureToken(site, nowMs: nowMs);
    expect(fail1.token, isNull);
    expect(fail1.httpRequests, 1);

    final beforeCooldown = await client.ensureToken(site, nowMs: nowMs + 60_000);
    expect(beforeCooldown.token, isNull);
    expect(beforeCooldown.httpRequests, 0); // diblokir cooldown

    allowTokenCall = true;
    siteRepo.creds = const SiteCredentials(
      username: '124230001',
      password: 'new_pw_fixed',
      updatedAt: 700,
    );
    final afterCredUpdate =
        await client.ensureToken(site, nowMs: nowMs + 60_000);
    expect(afterCredUpdate.token, 'wstok_3');
    expect(afterCredUpdate.httpRequests, 2);

    // 5. enablewsdescription -> menandai wsUnavailable selama 24 jam.
    wsDisabledMode = true;
    siteRepo.meta = <String, dynamic>{};
    final disabled1 = await client.ensureToken(site, nowMs: nowMs);
    expect(disabled1.wsUnavailable, isTrue);
    expect(disabled1.httpRequests, 1);
    final disabled2 =
        await client.ensureToken(site, nowMs: nowMs + 3_600_000);
    expect(disabled2.wsUnavailable, isTrue);
    expect(disabled2.httpRequests, 0);
  });

  test('NotificationPoller berjalan memakai wstoken tanpa web cookie & memfilter unread preflight', () async {
    var unread = 0;
    final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))
      ..httpClientAdapter = _FakeAdapter((req) {
        final u = req.uri.toString();
        final body = req.data?.toString() ?? '';
        if (u.endsWith('/login/token.php')) {
          return _jsonBody({'token': 'ws_notif_tok'});
        }
        if (u.contains('webservice/rest/server.php')) {
          final parsed = Uri.splitQueryString(body);
          final fn = parsed['wsfunction'];
          if (fn == 'core_webservice_get_site_info') {
            return _jsonBody({'userid': 32637});
          }
          if (fn == 'message_popup_get_unread_popup_notification_count') {
            return ResponseBody.fromString(unread.toString(), 200);
          }
          if (fn == 'message_popup_get_popup_notifications') {
            return _jsonBody({
              'notifications': [
                {
                  'id': 901,
                  'subject': 'Tugas Basis Data',
                  'smallmessage': 'Dikumpulkan sebelum jam 23.59',
                  'contexturl': 'https://spada.upnyk.ac.id/mod/assign/view.php?id=88',
                  'component': 'mod_assign',
                  'timecreated': 1776000000,
                  'read': false,
                }
              ],
              'unreadcount': 1,
            });
          }
        }
        return _jsonBody({'error': 'no cookie'}, status: 401);
      });

    final siteRepo = _MemSiteRepo(
      creds: const SiteCredentials(
        username: '124230001',
        password: 'pw1',
        updatedAt: 500,
      ),
      cookies: null,
    );
    final dispatcher = _FakeDispatcher();
    final router = NotificationRouter(
      notificationLogs: _FakeLogRepo(),
      rules: _FakeRuleRepo(),
      dispatcher: dispatcher,
      clock: () => 2_000_000,
    );
    final wsClient = MoodleMobileWsClient(
      sites: siteRepo,
      dio: dio,
      clock: () => 2_000_000,
    );
    final poller = NotificationPoller(
      sites: siteRepo,
      router: router,
      dio: dio,
      wsClient: wsClient,
      clock: () => 2_000_000,
      enableUnreadCountGate: true,
    );
    final site = SpadaPreset.createProfile(id: 'spada-1', nowMs: 2_000_000);

    // Unread = 0 -> berhenti di preflight tanpa mengambil payload besar.
    final p0 = await poller.pollRest(site);
    expect(p0.authExpired, isFalse);
    expect(p0.didHttpRequest, isTrue);
    expect(p0.dispatchedCount, 0);
    expect(dispatcher.dispatched, isEmpty);

    // Unread = 1 -> mengunduh popup notifications REST dan dispatch.
    unread = 1;
    final p1 = await poller.pollRest(site);
    expect(p1.authExpired, isFalse);
    expect(p1.dispatchedCount, 1);
    expect(dispatcher.dispatched, hasLength(1));
    expect(dispatcher.dispatched.first.title, 'Tugas Basis Data');
  });

  test('SpadaSyncService menyinkronkan penuh via wstoken tanpa web cookie & fallback saat accessexception', () async {
    const now = 1780000000000;
    var blockWsCourses = false;

    final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))
      ..httpClientAdapter = _FakeAdapter((req) {
        final u = req.uri.toString();
        final body = req.data?.toString() ?? '';

        if (u.endsWith('/login/token.php')) {
          return _jsonBody({'token': 'ws_sync_tok'});
        }

        if (u.contains('webservice/rest/server.php')) {
          final parsed = Uri.splitQueryString(body);
          final fn = parsed['wsfunction'];

          if (fn == 'core_webservice_get_site_info') {
            return _jsonBody({'userid': 32637});
          }
          if (fn == 'core_course_get_enrolled_courses_by_timeline_classification') {
            if (blockWsCourses) {
              return _jsonBody({
                'exception': 'webservice_access_exception',
                'errorcode': 'accessexception',
                'message': 'Access control exception',
              });
            }
            if (parsed['classification'] == 'past') {
              return _jsonBody({
                'courses': [
                  {
                    'id': 41010,
                    'fullname': 'Algoritma Pemrograman (20251)',
                    'shortname': '251SI-A',
                    'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=41010',
                    'hidden': false,
                  }
                ],
              });
            }
            return _jsonBody({
              'courses': [
                {
                  'id': 51365,
                  'fullname': 'Audit TI SI-A (20261)',
                  'shortname': '261SI-A',
                  'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=51365',
                  'hidden': false,
                }
              ],
            });
          }
          if (fn == 'core_calendar_get_action_events_by_timesort') {
            return _jsonBody({'events': []});
          }
          if (fn == 'mod_assign_get_assignments') {
            return _jsonBody({
              'courses': [
                {
                  'id': 51365,
                  'assignments': [
                    {
                      'id': 701,
                      'cmid': 9102,
                      'course': 51365,
                      'name': 'Worksheet 1',
                      'duedate': 1780500000,
                    }
                  ],
                }
              ],
            });
          }
          if (fn == 'mod_quiz_get_quizzes_by_courses') {
            return _jsonBody({
              'quizzes': [
                {
                  'id': 801,
                  'course': 51365,
                  'coursemodule': 9103,
                  'name': 'Kuis Pekan 1',
                  'timeclose': 1780600000,
                }
              ],
            });
          }
          if (fn == 'core_course_get_contents') {
            return _jsonBody([
              {
                'id': 1,
                'name': 'Pertemuan 1',
                'modules': [
                  {
                    'id': 9101,
                    'name': 'Slide Pengantar &amp; Kontrak',
                    'modname': 'resource',
                    'url': 'https://spada.upnyk.ac.id/mod/resource/view.php?id=9101',
                    'visible': 1,
                    'uservisible': true,
                  },
                  {
                    'id': 9102,
                    'name': 'Worksheet 1',
                    'modname': 'assign',
                    'url': 'https://spada.upnyk.ac.id/mod/assign/view.php?id=9102',
                    'visible': 1,
                    'uservisible': true,
                  },
                  {
                    'id': 9103,
                    'name': 'Kuis Pekan 1',
                    'modname': 'quiz',
                    'url': 'https://spada.upnyk.ac.id/mod/quiz/view.php?id=9103',
                    'visible': 1,
                    'uservisible': true,
                  },
                  {
                    'id': 9104,
                    'name': 'Presensi',
                    'modname': 'attendance',
                    'url': 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=9104',
                    'visible': 1,
                    'uservisible': true,
                  },
                ],
              }
            ]);
          }
          if (fn == 'mod_assign_get_submission_status') {
            return _jsonBody({
              'lastattempt': {
                'submission': {'status': 'submitted'},
                'graded': false,
              },
            });
          }
          if (fn == 'mod_quiz_get_user_attempts') {
            return _jsonBody({
              'attempts': [
                {'id': 15, 'state': 'finished', 'timefinish': 1779990000}
              ],
            });
          }
        }

        // Attendance HTML redirect -> simulasi web cookie kedaluwarsa saat WS aktif!
        if (u.contains('mod/attendance/view.php')) {
          return ResponseBody.fromString(
            '',
            303,
            headers: <String, List<String>>{
              'location': ['https://spada.upnyk.ac.id/login/index.php'],
            },
          );
        }

        // Fallback cookie flow saat accessexception.
        if (u.endsWith('/my/')) {
          return ResponseBody.fromString(
            '<script>M.cfg={"sesskey":"webkey"};</script>',
            200,
            headers: <String, List<String>>{
              'content-type': ['text/html'],
            },
          );
        }
        if (u.contains('lib/ajax/service.php')) {
          if (u.contains('core_course_get_enrolled_courses')) {
            return _jsonBody([
              {
                'error': false,
                'data': {
                  'courses': [
                    {
                      'id': 51365,
                      'fullname': 'Audit TI SI-A (20261)',
                      'shortname': '261SI-A',
                      'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=51365',
                    }
                  ],
                },
              }
            ]);
          }
          return _jsonBody([
            {'error': false, 'data': {'events': []}}
          ]);
        }
        if (u.contains('/course/view.php') ||
            u.contains('/mod/assign/index.php') ||
            u.contains('/mod/quiz/index.php')) {
          return ResponseBody.fromString('<html></html>', 200);
        }
        return _jsonBody({'error': 'unhandled'}, status: 404);
      });

    final siteRepo = _MemSiteRepo(
      creds: const SiteCredentials(
        username: '124230001',
        password: 'pw1',
        updatedAt: 500,
      ),
      cookies: null,
    );
    final academicRepo = _MemAcademicRepo();
    final dispatcher = _FakeDispatcher();
    final router = NotificationRouter(
      notificationLogs: _FakeLogRepo(),
      rules: _FakeRuleRepo(),
      dispatcher: dispatcher,
      clock: () => now,
    );
    final evaluator = AcademicReminderEvaluator(
      academicRepo: academicRepo,
      clock: () => now,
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
    );
    final wsClient = MoodleMobileWsClient(
      sites: siteRepo,
      dio: dio,
      clock: () => now,
    );
    final sync = SpadaSyncService(
      sites: siteRepo,
      academicRepo: academicRepo,
      router: router,
      evaluator: evaluator,
      wsClient: wsClient,
      dio: dio,
      clock: () => now,
    );
    final site = SiteProfile(
      id: 'spada-1',
      name: 'SPADA UPNYK',
      baseUrl: 'https://spada.upnyk.ac.id',
      loginUrlPattern: '/login/index.php',
      usernameSelector: '#username',
      passwordSelector: '#password',
      submitSelector: '#loginbtn',
      userAgent: 'Mozilla/5.0 Chrome/131.0.0.0 Mobile Safari/537.36',
      keepAliveUrl: 'https://spada.upnyk.ac.id/my/',
      keepAliveIntervalSec: AppConstants.defaultKeepAliveIntervalSec,
      createdAt: 1,
      updatedAt: 1,
    );

    final r1 = await sync.syncSite(site, includePastSemesters: true);
    expect(r1.ok, isTrue, reason: r1.errorMessage);
    expect(r1.authExpired, isFalse);
    expect(r1.courseCount, 2);
    expect(academicRepo.courses.containsKey('spada-1:41010'), isTrue);
    expect(academicRepo.courses['spada-1:41010']!.isCurrentSemester, isFalse);
    expect(academicRepo.items['spada-1:9101']!.title, 'Slide Pengantar & Kontrak');
    expect(academicRepo.items['spada-1:9102']!.isSubmitted, isTrue);
    expect(academicRepo.items['spada-1:9102']!.dueAt, 1780500000000);
    expect(academicRepo.items['spada-1:9103']!.isSubmitted, isTrue);
    expect(siteRepo.meta?['courseWsHashes'], isA<Map>());

    // Siklus kedua dengan JSON identik terkena courseWsHashes short-circuit.
    final reqsBefore = r1.httpRequests;
    final r2 = await sync.syncSite(site);
    expect(r2.ok, isTrue);
    expect(r2.courseCount, 1);
    expect(r2.httpRequests, lessThan(reqsBefore));

    // Bila server mengembalikan accessexception pada WS, jatuh kembali ke cookie AJAX/HTML.
    blockWsCourses = true;
    final rFallback = await sync.syncSite(site);
    expect(rFallback.ok, isTrue, reason: rFallback.errorMessage);
  });
}

