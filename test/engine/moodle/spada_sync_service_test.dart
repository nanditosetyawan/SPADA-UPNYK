import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/constants/app_constants.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/notification_rule.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/models/web_notification_payload.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/notification_rule_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/moodle/academic_reminder_evaluator.dart';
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
  _MemSiteRepo() : super(AppDatabase(), SecureVaultService(storage: _MemStorage()));

  SyncedCookieSet? cookies = const SyncedCookieSet(
    syncedAt: 1000,
    domain: 'spada.upnyk.ac.id',
    cookies: [
      SyncedCookie(
        name: 'MoodleSession',
        value: 'sess123',
        domain: 'spada.upnyk.ac.id',
      ),
    ],
  );
  Map<String, dynamic>? meta;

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
  Future<SiteCourse?> getCourseById(String courseId) async => courses[courseId];

  @override
  Future<void> setItemManualCompleted(
    String itemId, {
    required bool completed,
    required int nowMs,
  }) async {
    final prev = items[itemId];
    if (prev == null) return;
    items[itemId] = prev.copyWith(
      manualCompleted: completed,
      canToggleCompletion: true,
      updatedAt: nowMs,
    );
  }

  @override
  Future<List<String>> pruneMissingCourseItems(
    String courseId,
    Set<String> keepCmids,
  ) async {
    final deleted = <String>[];
    items.removeWhere((id, it) {
      if (it.courseId == courseId && !keepCmids.contains(it.remoteCmid)) {
        deleted.add(id);
        return true;
      }
      return false;
    });
    return deleted;
  }

  @override
  Future<CourseSemesterDiff> upsertEnrolledCourses(
    String siteId,
    List<SiteCourse> incoming,
  ) async {
    final hadPrior = courses.isNotEmpty;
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
      final prev = courses[c.id];
      if (prev == null) {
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
          isSubmitted: it.submissionStatus != null ? it.isSubmitted : prev.isSubmitted,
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
  Future<AttendanceSchedule> saveSchedule(AttendanceSchedule schedule) async {
    schedules.putIfAbsent(schedule.courseId, () => <AttendanceSchedule>[]).add(schedule);
    return schedule;
  }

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

ResponseBody _jsonBody(Object data) => ResponseBody.fromString(
      jsonEncode(data),
      200,
      headers: <String, List<String>>{
        'content-type': ['application/json'],
      },
    );

ResponseBody _htmlBody(String html) => ResponseBody.fromString(
      html,
      200,
      headers: <String, List<String>>{
        'content-type': ['text/html'],
      },
    );

void main() {
  test('SpadaSyncService baseline hening, deteksi materi/tugas baru, dan ganti semester', () async {
    var phase = 1;
    final now = DateTime(2026, 12, 14, 9, 0).millisecondsSinceEpoch;
    final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))
      ..httpClientAdapter = _FakeAdapter((req) {
        final u = req.uri.toString();
        if (u.endsWith('/my/')) {
          return _htmlBody(
            '<script>M.cfg={"sesskey":"key123"};</script><div id="nav-notification-popover-container" data-userid="32637"></div>',
          );
        }
        if (u.contains('core_course_get_enrolled_courses_by_timeline_classification')) {
          final bodyText = req.data?.toString() ?? '';
          if (bodyText.contains('"past"')) {
            return _jsonBody([
              {
                'error': false,
                'data': {
                  'courses': [
                    {
                      'id': 41010,
                      'fullname': 'Algoritma Pemrograman (20251)',
                      'shortname': '251SI-A',
                      'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=41010',
                      'hidden': false,
                    }
                  ],
                },
              }
            ]);
          }
          if (phase <= 2) {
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
                      'hidden': false,
                    }
                  ],
                },
              }
            ]);
          }
          // Fase 3: semester berganti ke 20262.
          return _jsonBody([
            {
              'error': false,
              'data': {
                'courses': [
                  {
                    'id': 60001,
                    'fullname': 'Tata Kelola TI SI-A (20262)',
                    'shortname': '262SI-A',
                    'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=60001',
                    'hidden': false,
                  }
                ],
              },
            }
          ]);
        }
        if (u.contains('core_calendar_get_action_events_by_timesort')) {
          return _jsonBody([
            {'error': false, 'data': {'events': []}}
          ]);
        }
        if (u.contains('/course/view.php?id=51365')) {
          final extra = phase >= 2
              ? '''
                <li id="module-901" class="activity resource modtype_resource">
                  <a class="aalink" href="/mod/resource/view.php?id=901">
                    <span class="instancename">Slide Pertemuan 14 <span class="accesshide">File</span></span>
                  </a>
                </li>
                <li id="module-902" class="activity assign modtype_assign">
                  <a class="aalink" href="/mod/assign/view.php?id=902">
                    <span class="instancename">Tugas Akhir Audit <span class="accesshide">Assignment</span></span>
                  </a>
                </li>'''
              : '';
          return _htmlBody('''
            <div class="section main">
              <h3 class="sectionname">Topik 1</h3>
              <ul>
                <li id="module-799209" class="activity attendance modtype_attendance">
                  <a class="aalink" href="/mod/attendance/view.php?id=799209">
                    <span class="instancename">Presensi <span class="accesshide">Attendance</span></span>
                  </a>
                </li>
                <li id="module-100" class="activity resource modtype_resource">
                  <a class="aalink" href="/mod/resource/view.php?id=100">
                    <span class="instancename">RPS <span class="accesshide">File</span></span>
                  </a>
                </li>
                $extra
              </ul>
            </div>
          ''');
        }
        if (u.contains('/course/view.php?id=60001')) {
          return _htmlBody('<div class="section main"><h3 class="sectionname">Intro</h3><ul></ul></div>');
        }
        if (u.contains('/mod/assign/index.php?id=51365')) {
          final extraRow = phase >= 2
              ? '<tr><td>Topik 1</td><td><a href="/mod/assign/view.php?id=902">Tugas Akhir Audit</a></td><td>Tuesday, 15 December 2026, 11:59 PM</td><td>No submission</td><td>-</td></tr>'
              : '';
          return _htmlBody('<table class="generaltable"><tbody>$extraRow</tbody></table>');
        }
        if (u.contains('/mod/assign/index.php?id=60001')) {
          return _htmlBody('<table class="generaltable"><tbody></tbody></table>');
        }
        if (u.contains('/mod/attendance/view.php')) {
          return _htmlBody('''
            <table class="generaltable">
              <thead><tr><th>Date</th><th>Description</th><th>Status</th></tr></thead>
              <tbody>
                <tr><td>Mon 24 Aug 2026 7:25AM - 8AM</td><td>Regular class session</td><td>Present</td></tr>
                <tr><td>Mon 31 Aug 2026 7:25AM - 8AM</td><td>Regular class session</td><td>Present</td></tr>
              </tbody>
            </table>
          ''');
        }
        return _htmlBody('');
      });

    final siteRepo = _MemSiteRepo();
    final academicRepo = _MemAcademicRepo();
    final dispatcher = _FakeDispatcher();
    final router = NotificationRouter(
      notificationLogs: _FakeLogRepo(),
      rules: _FakeRuleRepo(),
      dispatcher: dispatcher,
    );
    final semesterAlerts = <String>[];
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
      }) async {
        semesterAlerts.add('$title|$body');
      },
    );
    final sync = SpadaSyncService(
      sites: siteRepo,
      academicRepo: academicRepo,
      router: router,
      evaluator: evaluator,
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

    // Fase 1: baseline scan -> tersimpan tanpa banjir notifikasi & jadwal otomatis terbentuk.
    final r1 = await sync.syncSite(site);
    expect(r1.ok, isTrue);
    expect(r1.courseCount, 1);
    expect(dispatcher.dispatched, isEmpty);
    expect(academicRepo.schedules['spada-1:51365'], isNotEmpty);

    // Fase 2: materi & tugas baru masuk -> 2 notifikasi terkirim.
    phase = 2;
    final r2 = await sync.syncSite(site);
    expect(r2.ok, isTrue);
    expect(r2.newMaterialCount, 1);
    expect(r2.newTaskCount, 1);
    expect(dispatcher.dispatched, hasLength(2));
    expect(dispatcher.dispatched[0].title, contains('Materi baru'));
    expect(dispatcher.dispatched[1].title, contains('Tugas baru'));

    // Fase 3: semester berganti -> matkul lama diarsipkan (isCurrentSemester=false), matkul baru aktif.
    phase = 3;
    final r3 = await sync.syncSite(site);
    expect(r3.ok, isTrue, reason: r3.errorMessage);
    expect(academicRepo.courses['spada-1:51365']!.isCurrentSemester, isFalse);
    expect(academicRepo.courses['spada-1:60001']!.isCurrentSemester, isTrue);
    expect(dispatcher.dispatched.last.title, contains('semester diperbarui'));

    // Fase 4: delta sync (forceFullScan: false) tidak me-request ulang HTML penuh
    // ketika baseline sudah ada & belum melewati fullScanMinAge (hanya 2 AJAX req).
    final r4 = await sync.syncSite(
      site,
      forceFullScan: false,
      fullScanMinAge: const Duration(hours: 2),
    );
    expect(r4.ok, isTrue);
    expect(r4.httpRequests, 2);
    expect(academicRepo.courses.containsKey('spada-1:41010'), isFalse);

    // Fase 5: includePastSemesters: true mengambil semester lampau secara dinamis
    // tanpa mengganggu status semester aktif.
    final r5 = await sync.syncSite(
      site,
      forceFullScan: false,
      fullScanMinAge: const Duration(hours: 2),
      includePastSemesters: true,
    );
    expect(r5.ok, isTrue);
    final past = academicRepo.courses['spada-1:41010'];
    expect(past, isNotNull);
    expect(past!.semesterCode, '20251');
    expect(past.isCurrentSemester, isFalse);
    expect(past.monitorEnabled, isFalse);
    expect(academicRepo.courses['spada-1:60001']!.isCurrentSemester, isTrue);

    // Fase 6: forceFullScan ulang dengan HTML identik menyimpan hash & aman tanpa spam.
    final hashes = (siteRepo.meta?['courseHtmlHashes'] as Map?) ?? {};
    expect(hashes['spada-1:60001'], isNotNull);
    final beforeDispatched = dispatcher.dispatched.length;
    final r6 = await sync.syncSite(site, forceFullScan: true);
    expect(r6.ok, isTrue);
    expect(r6.newMaterialCount, 0);
    expect(r6.newTaskCount, 0);
    expect(dispatcher.dispatched.length, beforeDispatched);

    // Fase 7: callback progres berurutan & coalescing panggilan bersamaan mengembalikan hasil nyata.
    final seenStages = <SpadaSyncStage>[];
    final joinedStages = <SpadaSyncStage>[];
    final concurrent = await Future.wait([
      sync.syncSite(
        site,
        forceFullScan: true,
        onProgress: (p) => seenStages.add(p.stage),
      ),
      sync.syncSite(
        site,
        forceFullScan: true,
        onProgress: (p) => joinedStages.add(p.stage),
      ),
    ]);
    expect(concurrent[0].ok, isTrue);
    expect(concurrent[1].ok, isTrue);
    expect(concurrent[0].courseCount, 1);
    expect(concurrent[1].courseCount, 1);
    expect(seenStages, contains(SpadaSyncStage.connecting));
    expect(seenStages, contains(SpadaSyncStage.fetchingCourses));
    expect(seenStages, contains(SpadaSyncStage.scanningCourses));
    expect(seenStages, contains(SpadaSyncStage.done));
    expect(joinedStages, isNotEmpty);
  });

  test(
    'Moodle AJAX multi-call batching (#37) menggabungkan matkul + kalender ke 1 HTTP POST dengan fallback aman',
    () async {
      final now = DateTime(2026, 12, 14, 9, 0).millisecondsSinceEpoch;
      var ajaxPosts = 0;
      var receivedBatchSizes = <int>[];
      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))
        ..httpClientAdapter = _FakeAdapter((req) {
          final u = req.uri.toString();
          if (u.contains('lib/ajax/service.php')) {
            ajaxPosts++;
            final body = jsonDecode(req.data as String) as List<dynamic>;
            receivedBatchSizes.add(body.length);
            return _jsonBody([
              for (final item in body)
                if ((item as Map)['methodname'] ==
                    'core_course_get_enrolled_courses_by_timeline_classification')
                  {
                    'error': false,
                    'data': {
                      'courses': [
                        {
                          'id': 70001,
                          'fullname': 'Keamanan Sistem Informasi (20261)',
                          'shortname': '261KSI',
                          'viewurl':
                              'https://spada.upnyk.ac.id/course/view.php?id=70001',
                        },
                      ],
                    },
                  }
                else
                  {
                    'error': false,
                    'data': {
                      'events': [
                        {
                          'id': 9101,
                          'name': 'Tugas Batch 1',
                          'modulename': 'assign',
                          'instance': 9101,
                          'timesort': (now ~/ 1000) + 7200,
                          'url':
                              'https://spada.upnyk.ac.id/mod/assign/view.php?id=9101',
                          'course': {'id': 70001},
                        },
                      ],
                    },
                  },
            ]);
          }
          if (u.contains('/course/view.php') ||
              u.contains('/mod/assign/index.php') ||
              u.contains('/mod/quiz/index.php')) {
            return _htmlBody('<html><body><div role="main"></div></body></html>');
          }
          return ResponseBody.fromString('not found', 404);
        });

      final siteRepo = _MemSiteRepo()
        ..meta = <String, dynamic>{'sesskey': 'batchkey123'};
      final academicRepo = _MemAcademicRepo();
      final dispatcher = _FakeDispatcher();
      final router = NotificationRouter(
        notificationLogs: _FakeLogRepo(),
        rules: _FakeRuleRepo(),
        dispatcher: dispatcher,
      );
      final evaluator = AcademicReminderEvaluator(
        academicRepo: academicRepo,
        notificationService: LocalNotificationService(),
        clock: () => now,
        onNotify: ({
          required id,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {},
        onSchedule: ({
          required id,
          required triggerAtMs,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {},
        onCancel: (_) async {},
      );

      final sync = SpadaSyncService(
        sites: siteRepo,
        academicRepo: academicRepo,
        router: router,
        evaluator: evaluator,
        dio: dio,
        clock: () => now,
      );
      final site = SiteProfile(
        id: 'spada-batch',
        name: 'SPADA UPNYK',
        baseUrl: 'https://spada.upnyk.ac.id',
        loginUrlPattern: '/login/index.php',
        usernameSelector: '#username',
        passwordSelector: '#password',
        submitSelector: '#loginbtn',
        userAgent: 'Mozilla/5.0',
        keepAliveUrl: 'https://spada.upnyk.ac.id/my/',
        createdAt: now,
        updatedAt: now,
      );

      final out = await sync.syncSite(site, forceFullScan: false);
      expect(out.ok, isTrue);
      expect(out.courseCount, 1);
      // 2 metode Moodle (matkul aktif + kalender tugas) dikirim dalam tepat 1 POST.
      expect(ajaxPosts, 1);
      expect(receivedBatchSizes, <int>[2]);
      expect(academicRepo.courses['spada-batch:70001'], isNotNull);
    },
  );

  test(
    'QA E2E: penambahan sesi acak (9->10), pengurangan (11->7->hapus4), error HTML presensi aman, dan cancel backup alarm usai Mark as Done',
    () async {
      final now = DateTime(2026, 12, 18, 9, 0).millisecondsSinceEpoch;
      var sessionCountMode = 1; // 1: 9 sesi, 2: 10 sesi, 3: 7 sesi, 4: error page
      var includeTask = true;

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final u = options.uri.toString();
            if (u.contains('/mod/attendance/view.php')) {
              if (sessionCountMode == 4) {
                return handler.resolve(
                  Response<String>(
                    requestOptions: options,
                    statusCode: 200,
                    data: '<html><body><div class="alert alert-danger">Server sibuk</div></body></html>',
                  ),
                );
              }
              final targetTotal = switch (sessionCountMode) {
                1 => 9,
                2 => 10,
                3 => 7,
                _ => 7,
              };
              final buf = StringBuffer(
                '<div class="attfiltercontrols">All sessions</div>'
                '<table class="generaltable"><thead><tr><th>Date</th><th>Description</th><th>Status</th></tr></thead><tbody>',
              );
              for (var i = 0; i < targetTotal; i++) {
                final day = 1 + i * 7;
                final mo = day <= 31 ? 'Aug' : 'Sep';
                final dom = day <= 31 ? day : (day - 31);
                buf.write(
                  '<tr><td>Mon $dom $mo 2026 8AM - 9AM</td><td>Sesi ${i + 1}</td><td>Present</td></tr>',
                );
              }
              buf.write('</tbody></table>');
              return handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: buf.toString(),
                ),
              );
            }
            if (u.contains('/course/view.php')) {
              final taskLi = includeTask
                  ? '''
                        <li id="module-9001" class="activity assign modtype_assign">
                          <a class="aalink" href="/mod/assign/view.php?id=9001">
                            <span class="instancename">Tugas Kelompok 1</span>
                          </a>
                        </li>'''
                  : '';
              return handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: '''
                  <div id="region-main">
                    <div class="section main">
                      <h3 class="sectionname">Pertemuan</h3>
                      <ul>
                        <li id="module-799209" class="activity attendance modtype_attendance">
                          <a class="aalink" href="/mod/attendance/view.php?id=799209">
                            <span class="instancename">Presensi</span>
                          </a>
                        </li>
                        $taskLi
                      </ul>
                    </div>
                  </div>
                  ''',
                ),
              );
            }
            if (u.contains('/mod/assign/index.php')) {
              final row = includeTask
                  ? '<tr><td>Pertemuan</td><td><a href="/mod/assign/view.php?id=9001">Tugas Kelompok 1</a></td><td>Saturday, 19 December 2026, 9:00 AM</td><td>No submission</td><td>-</td></tr>'
                  : '';
              return handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: '<table class="generaltable"><tbody>$row</tbody></table>',
                ),
              );
            }
            if (u.contains('core_completion_update_activity_completion_status_manually')) {
              return handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode([
                    {'error': false, 'data': {'status': true, 'warnings': []}}
                  ]),
                ),
              );
            }
            return handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: '<div id="region-main"></div>',
              ),
            );
          },
        ),
      );

      final siteRepo = _MemSiteRepo()
        ..meta = <String, dynamic>{'sesskey': 'sess123', 'userid': '1'};
      final academicRepo = _MemAcademicRepo();
      final course = SiteCourse(
        id: 'spada-qa:51365',
        siteId: 'spada-qa',
        remoteCourseId: 51365,
        shortname: 'IAK',
        fullname: 'Integrasi Aplikasi Korporasi SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=51365',
        attendanceCmid: 799209,
        attendanceUrl: 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=799209',
        baselineSyncedAt: now - 60000,
      );
      academicRepo.courses[course.id] = course;
      final taskItem = CourseItem(
        id: CourseItem.makeId('spada-qa', '9001'),
        siteId: 'spada-qa',
        courseId: course.id,
        remoteCmid: '9001',
        moduleType: 'assign',
        category: CourseItemCategory.task,
        title: 'Tugas Kelompok 1',
        dueAt: now + const Duration(hours: 12).inMilliseconds,
        canToggleCompletion: true,
        firstSeenAt: now - 60000,
        updatedAt: now - 60000,
      );
      academicRepo.items[taskItem.id] = taskItem;

      final cancelledAlarms = <int>[];
      final evaluator = _TrackingEval(
        academicRepo: academicRepo,
        clock: () => now,
        onCancel: (id) async => cancelledAlarms.add(id),
      );
      final sync = SpadaSyncService(
        sites: siteRepo,
        academicRepo: academicRepo,
        evaluator: evaluator,
        dio: dio,
        clock: () => now,
      );
      final site = SiteProfile(
        id: 'spada-qa',
        name: 'SPADA UPNYK',
        baseUrl: 'https://spada.upnyk.ac.id',
        loginUrlPattern: '/login/index.php',
        usernameSelector: '#username',
        passwordSelector: '#password',
        submitSelector: '#loginbtn',
        userAgent: 'Mozilla/5.0',
        keepAliveUrl: 'https://spada.upnyk.ac.id/my/',
        createdAt: now,
        updatedAt: now,
      );

      // 1. Awal: 9 sesi tercatat -> tambah sesi ke-10 -> jadi 10 sesi!
      await sync.syncCourseOnDemand(site, course.id);
      expect(academicRepo.sessions[course.id], hasLength(9));
      expect(evaluator.backupSyncCount, 1);

      sessionCountMode = 2;
      await sync.syncCourseOnDemand(site, course.id);
      expect(academicRepo.sessions[course.id], hasLength(10));

      // 2. Dosen hapus 3 sesi (10 -> 7 sesi): hanya 7 tersisa di HP.
      sessionCountMode = 3;
      await sync.syncCourseOnDemand(site, course.id);
      expect(academicRepo.sessions[course.id], hasLength(7));

      // 3. Guard halaman error sementara: sesi tidak boleh terhapus menjadi 0!
      sessionCountMode = 4;
      await sync.syncCourseOnDemand(site, course.id);
      expect(academicRepo.sessions[course.id], hasLength(7));

      // 4. Mark as done langsung menjalankan syncBackupDeadlineAlarms & membatalkan alarm tugas.
      final beforeBackupCount = evaluator.backupSyncCount;
      final toggleRes = await sync.toggleTaskManualCompletion(
        site,
        taskItem,
        completed: true,
      );
      expect(toggleRes.ok, isTrue);
      expect(academicRepo.items[taskItem.id]!.isCompleted, isTrue);
      expect(academicRepo.items[taskItem.id]!.isSubmitted, isFalse);
      expect(evaluator.backupSyncCount, greaterThan(beforeBackupCount));
      expect(
        cancelledAlarms,
        containsAll(<int>[
          AcademicReminderEvaluator.deadline5hId(taskItem.id),
          AcademicReminderEvaluator.deadlineClosedId(taskItem.id),
        ]),
      );

      // 5. Dosen menghapus tugas dari SPADA -> item ikut dipangkas & alarm dibatalkan.
      cancelledAlarms.clear();
      includeTask = false;
      await sync.syncCourseOnDemand(site, course.id);
      expect(academicRepo.items.containsKey(taskItem.id), isFalse);
      expect(
        cancelledAlarms,
        containsAll(<int>[
          AcademicReminderEvaluator.deadline5hId(taskItem.id),
          AcademicReminderEvaluator.deadlineClosedId(taskItem.id),
        ]),
      );
    },
  );

  test(
    'delta sync (mode Hemat 30m) tetap menyapu sesi presensi hari lain tanpa menunggu full scan 2 jam',
    () async {
      final t0 = DateTime(2026, 12, 18, 9, 0).millisecondsSinceEpoch;
      var currentClockMs = t0;
      var hasDec24Session = false;
      var courseViewHits = 0;
      var attendanceViewHits = 0;

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final u = options.uri.toString();
            if (u.contains('core_course_get_enrolled_courses_by_timeline')) {
              return handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode([
                    {
                      'error': false,
                      'data': {
                        'courses': [
                          {
                            'id': 52490,
                            'fullname': 'Integrasi Aplikasi Korporasi SI-A (20261)',
                            'shortname': 'IAK',
                            'startdate': 1755000000,
                            'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=52490',
                            'hidden': false,
                          },
                        ],
                      },
                    }
                  ]),
                ),
              );
            }
            if (u.contains('core_calendar_get_action_events_by_timesort')) {
              return handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode([
                    {'error': false, 'data': {'events': []}}
                  ]),
                ),
              );
            }
            if (u.contains('/course/view.php')) {
              courseViewHits++;
              return handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: '''
                  <div id="region-main">
                    <div class="section main">
                      <h3 class="sectionname">Presensi</h3>
                      <ul>
                        <li id="module-794674" class="activity attendance modtype_attendance">
                          <a class="aalink" href="/mod/attendance/view.php?id=794674">
                            <span class="instancename">Presensi</span>
                          </a>
                        </li>
                      </ul>
                    </div>
                  </div>
                  ''',
                ),
              );
            }
            if (u.contains('/mod/attendance/view.php')) {
              attendanceViewHits++;
              final extraRow = hasDec24Session
                  ? '<tr><td>Thu 24 Dec 2026 10AM - 11AM</td><td>Pertemuan Tambahan</td><td>?</td></tr>'
                  : '';
              return handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: '''
                  <div class="attfiltercontrols">All sessions</div>
                  <table class="generaltable">
                    <thead><tr><th>Date</th><th>Description</th><th>Status</th></tr></thead>
                    <tbody>
                      <tr><td>Fri 11 Dec 2026 1PM - 2PM</td><td>Pertemuan 16</td><td>Present</td></tr>
                      $extraRow
                    </tbody>
                  </table>
                  ''',
                ),
              );
            }
            return handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: '<div id="region-main"></div>',
              ),
            );
          },
        ),
      );

      final siteRepo = _MemSiteRepo()
        ..meta = <String, dynamic>{'sesskey': 'sess123', 'userid': '1'};
      final academicRepo = _MemAcademicRepo();
      final evaluator = _TrackingEval(
        academicRepo: academicRepo,
        clock: () => currentClockMs,
      );
      final sync = SpadaSyncService(
        sites: siteRepo,
        academicRepo: academicRepo,
        evaluator: evaluator,
        dio: dio,
        clock: () => currentClockMs,
      );
      final site = SiteProfile(
        id: 'spada-sweep',
        name: 'SPADA UPNYK',
        baseUrl: 'https://spada.upnyk.ac.id',
        loginUrlPattern: '/login/index.php',
        usernameSelector: '#username',
        passwordSelector: '#password',
        submitSelector: '#loginbtn',
        userAgent: 'Mozilla/5.0',
        keepAliveUrl: 'https://spada.upnyk.ac.id/my/',
        createdAt: t0,
        updatedAt: t0,
      );

      // Sinkron awal.
      await sync.syncSite(site, forceFullScan: true);
      expect(academicRepo.sessions['spada-sweep:52490'], hasLength(1));

      // 30 menit kemudian (mode Hemat): dosen menambah sesi tgl 24 Des tanpa kalender.
      // Delta sync tetap menyapu attendance/view.php tanpa mengulang course/view!
      currentClockMs += const Duration(minutes: 30).inMilliseconds;
      hasDec24Session = true;
      courseViewHits = 0;
      attendanceViewHits = 0;

      final deltaRes = await sync.syncSite(
        site,
        forceFullScan: false,
        fullScanMinAge: const Duration(minutes: 60),
      );
      expect(deltaRes.ok, isTrue);
      expect(courseViewHits, 0);
      expect(attendanceViewHits, 1);
      expect(academicRepo.sessions['spada-sweep:52490'], hasLength(2));
    },
  );
}

class _TrackingEval extends AcademicReminderEvaluator {
  _TrackingEval({
    required super.academicRepo,
    super.clock,
    super.onCancel,
  });

  int backupSyncCount = 0;

  @override
  Future<int> evaluateSite(SiteProfile site) async => 0;

  @override
  Future<void> syncBackupDeadlineAlarms(SiteProfile site) async {
    backupSyncCount++;
    await super.syncBackupDeadlineAlarms(site);
  }
}
