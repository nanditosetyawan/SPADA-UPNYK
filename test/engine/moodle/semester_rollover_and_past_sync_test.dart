import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/models/web_notification_payload.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/moodle/academic_reminder_evaluator.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/engine/notifications/notification_router.dart';

class _MemSiteRepo implements SiteRepository {
  _MemSiteRepo({required this.cookies, Map<String, dynamic>? meta})
      : _meta = Map<String, dynamic>.from(meta ?? <String, dynamic>{});

  final SyncedCookieSet cookies;
  Map<String, dynamic> _meta;

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async => cookies;

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async =>
      Map<String, dynamic>.from(_meta);

  @override
  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> data) async {
    _meta = Map<String, dynamic>.from(data);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemAcademicRepo extends AcademicRepository {
  _MemAcademicRepo() : super(AppDatabase());

  final Map<String, SiteCourse> courses = <String, SiteCourse>{};
  final Map<String, CourseItem> items = <String, CourseItem>{};
  final Map<String, AttendanceSession> sessions = <String, AttendanceSession>{};
  final Map<String, AttendanceSchedule> schedules =
      <String, AttendanceSchedule>{};

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async {
    return courses.values
        .where(
          (c) =>
              c.siteId == siteId &&
              (!currentSemesterOnly || c.isCurrentSemester),
        )
        .toList(growable: false);
  }

  @override
  Future<SiteCourse?> getCourseById(String courseId) async => courses[courseId];

  @override
  Future<CourseSemesterDiff> upsertEnrolledCourses(
    String siteId,
    List<SiteCourse> incoming,
  ) async {
    final hadPrior = courses.values.any((c) => c.siteId == siteId);
    final incomingIds = incoming.map((c) => c.remoteCourseId).toSet();
    final archived = <SiteCourse>[];
    final added = <SiteCourse>[];
    final active = <SiteCourse>[];

    if (incoming.isNotEmpty) {
      for (final old in courses.values.toList()) {
        if (old.siteId == siteId &&
            old.isCurrentSemester &&
            !incomingIds.contains(old.remoteCourseId)) {
          final updatedOld =
              old.copyWith(isCurrentSemester: false, monitorEnabled: false);
          courses[old.id] = updatedOld;
          for (final entry in schedules.entries.toList()) {
            if (entry.value.courseId == old.id) {
              schedules[entry.key] = entry.value.copyWith(isEnabled: false);
            }
          }
          archived.add(updatedOld);
        }
      }
    }

    for (final c in incoming) {
      final id = SiteCourse.makeId(siteId, c.remoteCourseId);
      final prev = courses[id];
      if (prev == null) {
        final created = c.copyWith(id: id, siteId: siteId, isCurrentSemester: true);
        courses[id] = created;
        added.add(created);
        active.add(created);
      } else {
        final merged = prev.copyWith(
          shortname: c.shortname,
          fullname: c.fullname,
          semesterCode: c.semesterCode ?? prev.semesterCode,
          viewUrl: c.viewUrl,
          isCurrentSemester: true,
          monitorEnabled: !prev.isCurrentSemester ? c.monitorEnabled : prev.monitorEnabled,
        );
        courses[id] = merged;
        active.add(merged);
      }
    }

    return CourseSemesterDiff(
      hadPriorCourses: hadPrior,
      addedCourses: added,
      archivedCount: archived.length,
      activeCourses: active,
      archivedCourses: archived,
    );
  }

  @override
  Future<List<SiteCourse>> upsertPastCourses(
    String siteId,
    List<SiteCourse> pastCourses,
  ) async {
    final saved = <SiteCourse>[];
    for (final c in pastCourses) {
      final id = SiteCourse.makeId(siteId, c.remoteCourseId);
      final prev = courses[id];
      if (prev == null) {
        final created = c.copyWith(
          id: id,
          siteId: siteId,
          isCurrentSemester: false,
          monitorEnabled: false,
        );
        courses[id] = created;
        saved.add(created);
      } else if (!prev.isCurrentSemester) {
        courses[id] = prev.copyWith(fullname: c.fullname);
        saved.add(courses[id]!);
      }
    }
    return saved;
  }

  @override
  Future<List<CourseItem>> getItemsByCourse(String courseId) async =>
      items.values.where((i) => i.courseId == courseId).toList(growable: false);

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
        if (hasBaseline) {
          if (it.category == CourseItemCategory.task) {
            newTasks.add(it);
          } else {
            newMats.add(it);
          }
        }
      } else {
        items[it.id] = prev.copyWith(
          title: it.title,
          dueAt: it.dueAt ?? prev.dueAt,
          isSubmitted: it.isSubmitted || prev.isSubmitted,
          submissionStatus: it.submissionStatus ?? prev.submissionStatus,
          updatedAt: nowMs,
        );
      }
    }
    return CourseItemDiff(newMaterials: newMats, newTasks: newTasks);
  }

  @override
  Future<void> applyCalendarDueEvents(
    String siteId,
    List<CourseItem> events,
    int nowMs,
  ) async {}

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

  @override
  Future<void> replaceAttendanceSessionsForCourse(
    SiteCourse course,
    List<AttendanceSession> incoming,
  ) async {
    sessions.removeWhere((_, s) => s.courseId == course.id);
    for (final s in incoming) {
      sessions[s.id] = s;
    }
  }

  @override
  Future<List<AttendanceSession>> getAttendanceSessionsByCourse(
    String courseId,
  ) async =>
      sessions.values
          .where((s) => s.courseId == courseId)
          .toList(growable: false);

  @override
  Future<List<AttendanceSchedule>> getSchedulesByCourse(String courseId) async =>
      schedules.values
          .where((s) => s.courseId == courseId)
          .toList(growable: false);

  @override
  Future<int> importSchedulesFromSessions(SiteCourse course) async {
    final list = await getAttendanceSessionsByCourse(course.id);
    if (list.isEmpty) return 0;
    final dt = DateTime.fromMillisecondsSinceEpoch(list.first.startAt);
    final id = 'sched_${course.id}';
    schedules[id] = AttendanceSchedule(
      id: id,
      siteId: course.siteId,
      courseId: course.id,
      weekday: dt.weekday,
      startMinute: dt.hour * 60 + dt.minute,
      endMinute: dt.hour * 60 + dt.minute + 100,
      leadMinutes: 5,
      isEnabled: true,
    );
    return 1;
  }

  @override
  Future<List<CourseTaskWithCourse>> getAllTasksForSite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async {
    final allowed = (await getCoursesBySite(
      siteId,
      currentSemesterOnly: currentSemesterOnly,
    ))
        .fold<Map<String, SiteCourse>>(<String, SiteCourse>{}, (m, c) {
      m[c.id] = c;
      return m;
    });
    return items.values
        .where(
          (i) =>
              i.category == CourseItemCategory.task &&
              allowed.containsKey(i.courseId),
        )
        .map(
          (i) => CourseTaskWithCourse(
            course: allowed[i.courseId]!,
            item: i,
            pendingCountInCourse: 1,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<List<CourseTaskWithCourse>> getTasksNeedingDeadlineCheck(
    String siteId,
  ) async {
    final all = await getAllTasksForSite(siteId, currentSemesterOnly: true);
    return all
        .where(
          (e) =>
              e.course.monitorEnabled &&
              !e.item.isSubmitted &&
              e.item.dueAt != null,
        )
        .toList(growable: false);
  }

  @override
  Future<List<AttendanceSessionWithCourse>> getMonitorableAttendanceSessions(
    String siteId,
  ) async {
    final allowed = (await getCoursesBySite(siteId, currentSemesterOnly: true))
        .where((c) => c.monitorEnabled)
        .fold<Map<String, SiteCourse>>(<String, SiteCourse>{}, (m, c) {
      m[c.id] = c;
      return m;
    });
    return sessions.values
        .where((s) => allowed.containsKey(s.courseId))
        .map((s) => AttendanceSessionWithCourse(course: allowed[s.courseId]!, session: s))
        .toList(growable: false);
  }

  @override
  Future<List<AttendanceScheduleWithCourse>> getAllEnabledSchedulesForSite(
    String siteId,
  ) async {
    final allowed = (await getCoursesBySite(siteId, currentSemesterOnly: true))
        .where((c) => c.monitorEnabled)
        .fold<Map<String, SiteCourse>>(<String, SiteCourse>{}, (m, c) {
      m[c.id] = c;
      return m;
    });
    return schedules.values
        .where((s) => s.isEnabled && allowed.containsKey(s.courseId))
        .map(
          (s) => AttendanceScheduleWithCourse(
            course: allowed[s.courseId]!,
            schedule: s,
          ),
        )
        .toList(growable: false);
  }
}

class _SpyRouter implements NotificationRouter {
  final List<WebNotificationPayload> routed = <WebNotificationPayload>[];

  @override
  Future<NotificationRouteResult> route(
    WebNotificationPayload payload, {
    String? siteName,
    String fallbackChannelKind = 'general',
    String? fallbackSound,
  }) async {
    routed.add(payload);
    return const NotificationRouteResult(dispatched: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

String _courseHtml({
  required String matCmid,
  required String matTitle,
  required String taskCmid,
  required String taskTitle,
  String? attCmid,
  String? extraTaskCmid,
  String? extraTaskTitle,
}) =>
    '''
<div id="region-main">
  <ul class="topics">
    <li class="section main">
      <span class="sectionname">Pertemuan 1</span>
      <ul class="section">
        <li class="activity resource modtype_resource" id="module-$matCmid">
          <a class="aalink" href="https://spada.upnyk.ac.id/mod/resource/view.php?id=$matCmid"><span class="instancename">$matTitle</span></a>
        </li>
        <li class="activity assign modtype_assign" id="module-$taskCmid">
          <a class="aalink" href="https://spada.upnyk.ac.id/mod/assign/view.php?id=$taskCmid"><span class="instancename">$taskTitle</span></a>
        </li>
        ${extraTaskCmid != null ? '<li class="activity assign modtype_assign" id="module-$extraTaskCmid"><a class="aalink" href="https://spada.upnyk.ac.id/mod/assign/view.php?id=$extraTaskCmid"><span class="instancename">$extraTaskTitle</span></a></li>' : ''}
        ${attCmid != null ? '<li class="activity attendance modtype_attendance" id="module-$attCmid"><a class="aalink" href="https://spada.upnyk.ac.id/mod/attendance/view.php?id=$attCmid"><span class="instancename">Presensi Kuliah</span></a></li>' : ''}
      </ul>
    </li>
  </ul>
</div>
''';

String _assignHtml({
  required String cmid,
  required String title,
  required String dueText,
  required String statusText,
}) =>
    '''
<table class="generaltable">
  <tbody>
    <tr>
      <td>Topik 1</td>
      <td><a href="https://spada.upnyk.ac.id/mod/assign/view.php?id=$cmid">$title</a></td>
      <td>$dueText</td>
      <td>$statusText</td>
      <td>-</td>
    </tr>
  </tbody>
</table>
''';

String _attendanceHtml({
  required String dateText,
  required String timeRange,
  required String statusText,
}) =>
    '''
<table class="generaltable">
  <thead><tr><th>Date</th><th>Description</th><th>Status</th><th>Points</th></tr></thead>
  <tbody>
    <tr>
      <td>$dateText $timeRange</td>
      <td>Pertemuan 1</td>
      <td>$statusText</td>
      <td>2/2</td>
    </tr>
  </tbody>
</table>
''';

void main() {
  final site = SpadaPreset.createProfile(id: 'spada_rollover');
  final nowMs = DateTime(2026, 9, 10, 9, 0).millisecondsSinceEpoch;

  test(
    'Login awal hanya ambil semester aktif; klik Semua 1x memindai penuh materi/tugas/presensi lampau dengan 0 notifikasi & 0 scan ulang',
    () async {
      final academic = _MemAcademicRepo();
      final sites = _MemSiteRepo(
        cookies: SyncedCookieSet(
          domain: 'spada.upnyk.ac.id',
          syncedAt: nowMs,
          cookies: const [
            SyncedCookie(
              name: 'MoodleSession',
              value: 'ok',
              domain: 'spada.upnyk.ac.id',
            ),
          ],
        ),
        meta: <String, dynamic>{'sesskey': 'sk123', 'userid': '99'},
      );
      final router = _SpyRouter();
      final scheduledAlarmIds = <int>[];
      final cancelledAlarmIds = <int>[];
      final firedNotifTitles = <String>[];
      final evaluator = AcademicReminderEvaluator(
        academicRepo: academic,
        clock: () => nowMs,
        readSoundConfig: () async => const AppSecurityConfig(),
        onNotify: ({
          required id,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {
          firedNotifTitles.add(title);
        },
        onSchedule: ({
          required id,
          required triggerAtMs,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {
          scheduledAlarmIds.add(id);
        },
        onCancel: (id) async {
          cancelledAlarmIds.add(id);
        },
      );

      final visitedCourseViews = <int>[];
      final dio = Dio();
      dio.httpClientAdapter = _MockAdapter((opts) {
        final url = opts.uri.toString();
        if (url.contains('lib/ajax/service.php')) {
          final body = opts.data.toString();
          if (body.contains('"classification":"past"')) {
            return ResponseBody.fromString(
              jsonEncode([
                {
                  'error': false,
                  'data': {
                    'courses': [
                      {
                        'id': 401,
                        'fullname': 'Algoritma Semester 4 (20252)',
                        'shortname': 'IF-401',
                        'viewurl':
                            'https://spada.upnyk.ac.id/course/view.php?id=401',
                      },
                      {
                        'id': 402,
                        'fullname': 'Matkul Terkunci Semester 2 (20242)',
                        'shortname': 'IF-402',
                        'viewurl':
                            'https://spada.upnyk.ac.id/course/view.php?id=402',
                      },
                    ],
                  },
                },
              ]),
              200,
              headers: {'content-type': ['application/json']},
            );
          }
          // Batch inprogress + calendar events
          return ResponseBody.fromString(
            jsonEncode([
              {
                'error': false,
                'data': {
                  'courses': [
                    {
                      'id': 501,
                      'fullname': 'Pemrograman Mobile Sem 5 (20261)',
                      'shortname': 'IF-501',
                      'viewurl':
                          'https://spada.upnyk.ac.id/course/view.php?id=501',
                    },
                  ],
                },
              },
              {'error': false, 'data': {'events': []}},
            ]),
            200,
            headers: {'content-type': ['application/json']},
          );
        }
        if (url.contains('/course/view.php?id=501')) {
          visitedCourseViews.add(501);
          return ResponseBody.fromString(
            _courseHtml(
              matCmid: '5101',
              matTitle: 'Slide Flutter',
              taskCmid: '5102',
              taskTitle: 'Tugas Sem 5',
              attCmid: '5103',
            ),
            200,
          );
        }
        if (url.contains('/course/view.php?id=401')) {
          visitedCourseViews.add(401);
          return ResponseBody.fromString(
            _courseHtml(
              matCmid: '4101',
              matTitle: 'Modul Graph Sem 4',
              taskCmid: '4102',
              taskTitle: 'Tugas Graph Sem 4',
              attCmid: '4103',
            ),
            200,
          );
        }
        if (url.contains('/course/view.php?id=402')) {
          visitedCourseViews.add(402);
          return ResponseBody.fromString('Forbidden', 403);
        }
        if (url.contains('/mod/assign/index.php?id=501')) {
          return ResponseBody.fromString(
            _assignHtml(
              cmid: '5102',
              title: 'Tugas Sem 5',
              dueText: 'Friday, 11 September 2026, 23:59',
              statusText: 'No submission',
            ),
            200,
          );
        }
        if (url.contains('/mod/assign/index.php?id=401')) {
          return ResponseBody.fromString(
            _assignHtml(
              cmid: '4102',
              title: 'Tugas Graph Sem 4',
              dueText: 'Monday, 12 May 2025, 23:59',
              statusText: 'Submitted for grading',
            ),
            200,
          );
        }
        if (url.contains('/mod/attendance/view.php?id=5103')) {
          return ResponseBody.fromString(
            _attendanceHtml(
              dateText: 'Thu 10 Sep 2026',
              timeRange: '13:00 - 14:40',
              statusText: '?',
            ),
            200,
          );
        }
        if (url.contains('/mod/attendance/view.php?id=4103')) {
          return ResponseBody.fromString(
            _attendanceHtml(
              dateText: 'Mon 12 May 2025',
              timeRange: '08:00 - 09:40',
              statusText: 'Present',
            ),
            200,
          );
        }
        return ResponseBody.fromString('<html></html>', 200);
      });

      final sync = SpadaSyncService(
        sites: sites,
        academicRepo: academic,
        router: router,
        evaluator: evaluator,
        dio: dio,
        clock: () => nowMs,
      );

      // 1. Login pertama: includePastSemesters=false -> HANYA semester 5 yang diambil!
      final loginSync = await sync.syncSite(
        site,
        forceFullScan: true,
        includePastSemesters: false,
      );
      expect(loginSync.ok, isTrue);
      expect(academic.courses.keys, ['${site.id}:501']);
      expect(visitedCourseViews, [501]);

      // 2. Pengguna pertama kali mengklik "Semua": includePastSemesters=true, forceFullScan=false.
      visitedCourseViews.clear();
      router.routed.clear();
      firedNotifTitles.clear();
      scheduledAlarmIds.clear();

      final firstAllSync = await sync.syncSite(
        site,
        forceFullScan: false,
        includePastSemesters: true,
      );
      expect(firstAllSync.ok, isTrue);
      // Total seluruh matkul (1 aktif + 2 lampau = 3), bukan hanya 1 matkul aktif!
      expect(firstAllSync.courseCount, 3);
      expect(firstAllSync.newMaterialCount, 0);
      expect(firstAllSync.newTaskCount, 0);
      // Matkul lampau 401 & 402 dipindai 1x (baseline); 401 lengkap materi, tugas, & presensi!
      expect(visitedCourseViews, containsAll(<int>[401, 402]));
      final past401 = academic.courses['${site.id}:401']!;
      expect(past401.isCurrentSemester, isFalse);
      expect(past401.monitorEnabled, isFalse);
      expect(past401.baselineSyncedAt, isNotNull);
      // Matkul terkunci 402 tetap ditandai baseline agar tidak memicu loop sync.
      expect(academic.courses['${site.id}:402']!.baselineSyncedAt, isNotNull);

      final pastItems = await academic.getItemsByCourse(past401.id);
      expect(pastItems.map((i) => i.title), containsAll(['Modul Graph Sem 4', 'Tugas Graph Sem 4']));
      final pastTask = pastItems.firstWhere((i) => i.category == CourseItemCategory.task);
      expect(pastTask.isSubmitted, isTrue);
      final pastSessions = await academic.getAttendanceSessionsByCourse(past401.id);
      expect(pastSessions, hasLength(1));
      expect(pastSessions.single.statusText, 'Present');
      // NOL jadwal mingguan, NOL notifikasi, NOL alarm untuk matkul lampau!
      expect(await academic.getSchedulesByCourse(past401.id), isEmpty);
      expect(router.routed, isEmpty);
      expect(firedNotifTitles, isEmpty);
      expect(
        scheduledAlarmIds.contains(
          AcademicReminderEvaluator.deadline5hId(pastTask.id),
        ),
        isFalse,
      );

      // 3. Sinkronisasi kedua saat "Semua" aktif -> matkul lampau TIDAK dipindai ulang!
      visitedCourseViews.clear();
      final secondAllSync = await sync.syncSite(
        site,
        forceFullScan: false,
        includePastSemesters: true,
      );
      expect(secondAllSync.ok, isTrue);
      expect(visitedCourseViews.contains(401), isFalse);
      expect(visitedCourseViews.contains(402), isFalse);
    },
  );

  test(
    'Pergantian Semester 5 -> Semester 6 mengarsipkan Sem 5, membatalkan semua alarm Sem 5, menjaga riwayat Sem 5 di Semua, dan mengaktifkan notifikasi Sem 6 dengan mulus',
    () async {
      final academic = _MemAcademicRepo();
      final sites = _MemSiteRepo(
        cookies: SyncedCookieSet(
          domain: 'spada.upnyk.ac.id',
          syncedAt: nowMs,
          cookies: const [
            SyncedCookie(
              name: 'MoodleSession',
              value: 'ok',
              domain: 'spada.upnyk.ac.id',
            ),
          ],
        ),
        meta: <String, dynamic>{'sesskey': 'sk123', 'userid': '99'},
      );
      final router = _SpyRouter();
      final scheduledAlarmIds = <int>[];
      final cancelledAlarmIds = <int>[];
      final evaluator = AcademicReminderEvaluator(
        academicRepo: academic,
        clock: () => nowMs,
        readSoundConfig: () async => const AppSecurityConfig(),
        onSchedule: ({
          required id,
          required triggerAtMs,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {
          scheduledAlarmIds.add(id);
        },
        onCancel: (id) async {
          cancelledAlarmIds.add(id);
        },
      );

      var phase = 1; // 1 = Sem 5 aktif, 2 = Sem 6 tiba, 3 = tugas baru Sem 6 rilis, 4 = glitch server kosong
      final dio = Dio();
      dio.httpClientAdapter = _MockAdapter((opts) {
        final url = opts.uri.toString();
        if (url.contains('lib/ajax/service.php')) {
          if (phase == 1) {
            return ResponseBody.fromString(
              jsonEncode([
                {
                  'error': false,
                  'data': {
                    'courses': [
                      {
                        'id': 501,
                        'fullname': 'Rekayasa Sem 5 (20261)',
                        'shortname': 'IF-501',
                        'viewurl':
                            'https://spada.upnyk.ac.id/course/view.php?id=501',
                      },
                    ],
                  },
                },
                {'error': false, 'data': {'events': []}},
              ]),
              200,
              headers: {'content-type': ['application/json']},
            );
          }
          if (phase == 4) {
            // Simulasi glitch sementara server mengembalikan list kosong.
            return ResponseBody.fromString(
              jsonEncode([
                {'error': false, 'data': {'courses': []}},
                {'error': false, 'data': {'events': []}},
              ]),
              200,
              headers: {'content-type': ['application/json']},
            );
          }
          return ResponseBody.fromString(
            jsonEncode([
              {
                'error': false,
                'data': {
                  'courses': [
                    {
                      'id': 601,
                      'fullname': 'Skripsi & Metodologi Sem 6 (20262)',
                      'shortname': 'IF-601',
                      'viewurl':
                          'https://spada.upnyk.ac.id/course/view.php?id=601',
                    },
                  ],
                },
              },
              {'error': false, 'data': {'events': []}},
            ]),
            200,
            headers: {'content-type': ['application/json']},
          );
        }
        if (url.contains('/course/view.php?id=501')) {
          return ResponseBody.fromString(
            _courseHtml(
              matCmid: '5201',
              matTitle: 'Materi Sem 5',
              taskCmid: '5202',
              taskTitle: 'Tugas Sem 5',
              attCmid: '5203',
            ),
            200,
          );
        }
        if (url.contains('/mod/assign/index.php?id=501')) {
          return ResponseBody.fromString(
            _assignHtml(
              cmid: '5202',
              title: 'Tugas Sem 5',
              dueText: 'Friday, 11 September 2026, 23:59',
              statusText: 'No submission',
            ),
            200,
          );
        }
        if (url.contains('/mod/attendance/view.php?id=5203')) {
          return ResponseBody.fromString(
            _attendanceHtml(
              dateText: 'Thu 10 Sep 2026',
              timeRange: '13:00 - 14:40',
              statusText: '?',
            ),
            200,
          );
        }
        if (url.contains('/course/view.php?id=601')) {
          return ResponseBody.fromString(
            _courseHtml(
              matCmid: '6201',
              matTitle: 'Silabus Sem 6',
              taskCmid: '6202',
              taskTitle: 'Proposal Awal Sem 6',
              attCmid: '6203',
              extraTaskCmid: phase >= 3 ? '6209' : null,
              extraTaskTitle: phase >= 3 ? 'Tugas Baru Sem 6' : null,
            ),
            200,
          );
        }
        if (url.contains('/mod/assign/index.php?id=601')) {
          return ResponseBody.fromString(
            _assignHtml(
              cmid: '6202',
              title: 'Proposal Awal Sem 6',
              dueText: 'Sunday, 13 September 2026, 23:59',
              statusText: 'No submission',
            ),
            200,
          );
        }
        if (url.contains('/mod/attendance/view.php?id=6203')) {
          return ResponseBody.fromString(
            _attendanceHtml(
              dateText: 'Fri 11 Sep 2026',
              timeRange: '10:00 - 11:40',
              statusText: '?',
            ),
            200,
          );
        }
        return ResponseBody.fromString('<html></html>', 200);
      });

      final sync = SpadaSyncService(
        sites: sites,
        academicRepo: academic,
        router: router,
        evaluator: evaluator,
        dio: dio,
        clock: () => nowMs,
      );

      // Fase 1: Semester 5 aktif -> terjadwal alarm deadline + jadwal mingguan Sem 5.
      await sync.syncSite(site, forceFullScan: true);
      final sem5Course = academic.courses['${site.id}:501']!;
      expect(sem5Course.isCurrentSemester, isTrue);
      expect(sem5Course.monitorEnabled, isTrue);
      final sem5Task = (await academic.getItemsByCourse(sem5Course.id))
          .firstWhere((i) => i.category == CourseItemCategory.task);
      final sem5Scheds = await academic.getSchedulesByCourse(sem5Course.id);
      expect(sem5Scheds, isNotEmpty);
      expect(
        scheduledAlarmIds,
        contains(AcademicReminderEvaluator.deadline5hId(sem5Task.id)),
      );

      // Fase 2: Semester 6 dimulai -> Sem 5 diarsipkan otomatis, alarm Sem 5 dibatalkan,
      // data Sem 5 tetap ada di "Semua", dan Sem 6 menjadi aktif.
      phase = 2;
      cancelledAlarmIds.clear();
      scheduledAlarmIds.clear();
      router.routed.clear();

      final rollover = await sync.syncSite(site, forceFullScan: true);
      expect(rollover.ok, isTrue);

      final archivedSem5 = academic.courses['${site.id}:501']!;
      final activeSem6 = academic.courses['${site.id}:601']!;
      expect(archivedSem5.isCurrentSemester, isFalse);
      expect(archivedSem5.monitorEnabled, isFalse);
      expect(activeSem6.isCurrentSemester, isTrue);
      expect(activeSem6.monitorEnabled, isTrue);
      expect(activeSem6.baselineSyncedAt, isNotNull);

      // Jadwal mingguan Sem 5 dinonaktifkan & seluruh alarm OS Sem 5 dibatalkan!
      expect(
        (await academic.getSchedulesByCourse(archivedSem5.id))
            .every((s) => !s.isEnabled),
        isTrue,
      );
      expect(
        cancelledAlarmIds,
        contains(AcademicReminderEvaluator.deadline5hId(sem5Task.id)),
      );
      expect(
        cancelledAlarmIds,
        contains(AcademicReminderEvaluator.deadlineClosedId(sem5Task.id)),
      );

      // Data Sem 5 tetap utuh saat dilihat di mode "Semua" (currentSemesterOnly=false).
      final allCourses =
          await academic.getCoursesBySite(site.id, currentSemesterOnly: false);
      expect(allCourses.map((c) => c.remoteCourseId), containsAll([501, 601]));
      expect(
        (await academic.getItemsByCourse(archivedSem5.id)).length,
        greaterThanOrEqualTo(2),
      );

      // Fase 3: Tugas baru terbit di Semester 6 -> notifikasi HANYA untuk Sem 6,
      // dan meski Sem 5 dipindai ulang on-demand, NOL notifikasi bocor dari Sem 5!
      phase = 3;
      router.routed.clear();
      final sem6Update = await sync.syncSite(site, forceFullScan: true);
      expect(sem6Update.ok, isTrue);
      expect(sem6Update.newTaskCount, 1);
      expect(router.routed.length, 1);
      expect(router.routed.single.title, contains('Skripsi & Metodologi Sem 6'));

      router.routed.clear();
      await sync.syncCourseOnDemand(site, archivedSem5.id);
      expect(router.routed, isEmpty);

      // Fase 4: Glitch server mengembalikan list kosong -> Sem 6 TIDAK terarsipkan.
      phase = 4;
      final glitchSync = await sync.syncSite(site, forceFullScan: false);
      expect(glitchSync.ok, isTrue);
      expect(academic.courses['${site.id}:601']!.isCurrentSemester, isTrue);
    },
  );

  test(
    'Putus sinyal & cancel di tengah sinkronisasi menjaga data aman tanpa duplikat dan lanjut otomatis saat sinkron ulang',
    () async {
      final academic = _MemAcademicRepo();
      final sites = _MemSiteRepo(
        cookies: SyncedCookieSet(
          domain: 'spada.upnyk.ac.id',
          syncedAt: nowMs,
          cookies: const [
            SyncedCookie(
              name: 'MoodleSession',
              value: 'ok',
              domain: 'spada.upnyk.ac.id',
            ),
          ],
        ),
        meta: <String, dynamic>{'sesskey': 'sk123', 'userid': '99'},
      );
      final evaluator = AcademicReminderEvaluator(
        academicRepo: academic,
        clock: () => nowMs,
        readSoundConfig: () async => const AppSecurityConfig(),
        onCancel: (_) async {},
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
      );

      var failOnCourse4 = true;
      CancelToken? cancelOnCourse4;
      final dio = Dio();
      dio.httpClientAdapter = _MockAdapter((opts) {
        final url = opts.uri.toString();
        if (url.contains('lib/ajax/service.php')) {
          return ResponseBody.fromString(
            jsonEncode([
              {
                'error': false,
                'data': {
                  'courses': [
                    for (final id in [701, 702, 703, 704])
                      {
                        'id': id,
                        'fullname': 'Matkul $id (20261)',
                        'shortname': 'IF-$id',
                        'viewurl':
                            'https://spada.upnyk.ac.id/course/view.php?id=$id',
                      },
                  ],
                },
              },
              {'error': false, 'data': {'events': []}},
            ]),
            200,
            headers: {'content-type': ['application/json']},
          );
        }
        if (url.contains('/course/view.php?id=704')) {
          if (cancelOnCourse4 != null && !cancelOnCourse4.isCancelled) {
            cancelOnCourse4.cancel('user_cancelled');
            throw DioException(
              requestOptions: opts,
              type: DioExceptionType.cancel,
            );
          }
          if (failOnCourse4) {
            throw DioException(
              requestOptions: opts,
              type: DioExceptionType.connectionError,
              message: 'Socket closed',
            );
          }
        }
        final match = RegExp(r'id=(\d+)').firstMatch(url);
        final cid = match?.group(1) ?? '701';
        if (url.contains('/course/view.php')) {
          return ResponseBody.fromString(
            _courseHtml(
              matCmid: '${cid}1',
              matTitle: 'Materi $cid',
              taskCmid: '${cid}2',
              taskTitle: 'Tugas $cid',
            ),
            200,
          );
        }
        return ResponseBody.fromString('<html></html>', 200);
      });

      final sync = SpadaSyncService(
        sites: sites,
        academicRepo: academic,
        evaluator: evaluator,
        dio: dio,
        clock: () => nowMs,
      );

      // 1. Sinyal terputus pada chunk ke-2 (matkul 704): matkul 701..703 tetap aman,
      //    matkul 704 tetap baselineSyncedAt == null (belum ditandai selesai palsu).
      final netDrop = await sync.syncSite(site, forceFullScan: true);
      expect(netDrop.ok, isFalse);
      expect(netDrop.cancelled, isFalse);
      expect(netDrop.errorMessage, contains('Koneksi terputus'));
      expect(academic.courses['${site.id}:701']!.baselineSyncedAt, isNotNull);
      expect(academic.courses['${site.id}:702']!.baselineSyncedAt, isNotNull);
      expect(academic.courses['${site.id}:703']!.baselineSyncedAt, isNotNull);
      expect(academic.courses['${site.id}:704']!.baselineSyncedAt, isNull);

      // 2. Pengguna meng-cancel pada chunk ke-2: berhenti bersih (cancelled=true),
      //    tidak error, dan tidak merusak matkul 701..703 yang sudah masuk.
      failOnCourse4 = false;
      final token = CancelToken();
      cancelOnCourse4 = token;
      final cancelledRes = await sync.syncSite(
        site,
        forceFullScan: false,
        cancelToken: token,
      );
      expect(cancelledRes.cancelled, isTrue);
      expect(cancelledRes.ok, isFalse);
      expect(academic.courses['${site.id}:704']!.baselineSyncedAt, isNull);

      // 3. Sinkron ulang saat sinyal pulih: otomatis melanjutkan matkul 704,
      //    seluruh 4 matkul & 8 item lengkap dengan 0 duplikat!
      cancelOnCourse4 = null;
      final resumed = await sync.syncSite(site, forceFullScan: false);
      expect(resumed.ok, isTrue);
      expect(resumed.courseCount, 4);
      expect(academic.courses['${site.id}:704']!.baselineSyncedAt, isNotNull);
      expect(academic.courses.length, 4);
      expect(academic.items.length, 8);
    },
  );

  test(
    'label progres sync terpisah ketat (semester aktif vs semua) & refresh ulang mode Semua memperbarui data matkul lampau tanpa bocor notifikasi',
    () async {
      final nowMs = DateTime(2026, 10, 15, 10, 0).millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-scope-refresh');
      final sites = _MemSiteRepo(
        cookies: SyncedCookieSet(
          domain: 'spada.upnyk.ac.id',
          syncedAt: nowMs,
          cookies: const [
            SyncedCookie(
              name: 'MoodleSession',
              value: 'sess-scope',
              domain: 'spada.upnyk.ac.id',
            ),
          ],
        ),
        meta: const <String, dynamic>{'sesskey': 'k-scope', 'userid': '12'},
      );
      final academic = _MemAcademicRepo();
      final evaluator = AcademicReminderEvaluator(
        academicRepo: academic,
        clock: () => nowMs,
        readSoundConfig: () async => const AppSecurityConfig(),
        onCancel: (_) async {},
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
      );
      final router = _SpyRouter();

      var pastVersion = 1;
      final requestedCourseIds = <int>[];
      var fetchedPastListCount = 0;

      final dio = Dio();
      dio.httpClientAdapter = _MockAdapter((opts) {
        final url = opts.uri.toString();
        if (url.contains('lib/ajax/service.php')) {
          final reqBody = opts.data is String
              ? jsonDecode(opts.data as String)
              : opts.data;
          final calls = reqBody is List ? reqBody : <dynamic>[];
          final firstArgs =
              calls.isNotEmpty ? (calls.first as Map)['args'] as Map : {};
          final isPastQuery = firstArgs['classification'] == 'past';
          if (isPastQuery) {
            fetchedPastListCount++;
            return ResponseBody.fromString(
              jsonEncode([
                {
                  'error': false,
                  'data': {
                    'courses': [
                      {
                        'id': 801,
                        'fullname': 'Algoritma Lampau (20252)',
                        'shortname': '252100-SI-A',
                        'viewurl':
                            'https://spada.upnyk.ac.id/course/view.php?id=801',
                      },
                    ],
                  },
                },
              ]),
              200,
              headers: {'content-type': ['application/json']},
            );
          }
          return ResponseBody.fromString(
            jsonEncode([
              {
                'error': false,
                'data': {
                  'courses': [
                    {
                      'id': 802,
                      'fullname': 'Keamanan Sistem Informasi (20261)',
                      'shortname': '261200-SI-A',
                      'viewurl':
                          'https://spada.upnyk.ac.id/course/view.php?id=802',
                    },
                  ],
                },
              },
              {'error': false, 'data': {'events': []}},
            ]),
            200,
            headers: {'content-type': ['application/json']},
          );
        }
        if (url.contains('/course/view.php?id=802')) {
          requestedCourseIds.add(802);
          return ResponseBody.fromString(
            _courseHtml(
              matCmid: '8021',
              matTitle: 'Materi Aktif 1',
              taskCmid: '8022',
              taskTitle: 'Tugas Aktif 1',
            ),
            200,
          );
        }
        if (url.contains('/course/view.php?id=801')) {
          requestedCourseIds.add(801);
          return ResponseBody.fromString(
            pastVersion == 1
                ? _courseHtml(
                    matCmid: '8011',
                    matTitle: 'Materi Lampau Lama',
                    taskCmid: '8012',
                    taskTitle: 'Tugas Lampau Lama',
                  )
                : _courseHtml(
                    matCmid: '8011',
                    matTitle: 'Materi Lampau Lama',
                    taskCmid: '8012',
                    taskTitle: 'Tugas Lampau Lama',
                    extraTaskCmid: '8013',
                    extraTaskTitle: 'Materi Lampau Tambahan Baru',
                  ),
            200,
          );
        }
        return ResponseBody.fromString('<html></html>', 200);
      });

      final sync = SpadaSyncService(
        sites: sites,
        academicRepo: academic,
        router: router,
        evaluator: evaluator,
        dio: dio,
        clock: () => nowMs,
      );

      // 1. Mode Semester Ini (`includePastSemesters: false`):
      //    Hanya label "semester aktif", TIDAK mengambil atau memindai "past".
      final activeProgress = <SpadaSyncProgress>[];
      final resActiveOnly = await sync.syncSite(
        site,
        forceFullScan: true,
        includePastSemesters: false,
        onProgress: activeProgress.add,
      );
      expect(resActiveOnly.ok, isTrue);
      expect(resActiveOnly.courseCount, 1);
      expect(fetchedPastListCount, 0);
      expect(requestedCourseIds, <int>[802]);
      expect(
        activeProgress.any(
          (p) =>
              p.message == 'Memindai materi semester aktif...' &&
              p.stage == SpadaSyncStage.scanningCourses,
        ),
        isTrue,
      );
      expect(
        activeProgress.any(
          (p) => p.detail == 'Memeriksa mata kuliah semester aktif',
        ),
        isTrue,
      );
      expect(
        activeProgress.any(
          (p) =>
              p.message.toLowerCase().contains('semua') ||
              (p.detail?.toLowerCase().contains('semua') ?? false),
        ),
        isFalse,
      );

      // 2. Mode Semua (`includePastSemesters: true`) kali pertama -> label "semua",
      //    tidak ada teks "Memeriksa mata kuliah semester aktif", baseline matkul 801 masuk.
      requestedCourseIds.clear();
      final allProgress1 = <SpadaSyncProgress>[];
      final resAll1 = await sync.syncSite(
        site,
        forceFullScan: false,
        includePastSemesters: true,
        onProgress: allProgress1.add,
      );
      expect(resAll1.ok, isTrue);
      expect(resAll1.courseCount, 2);
      expect(fetchedPastListCount, 1);
      expect(requestedCourseIds, contains(801));
      expect(
        allProgress1.any(
          (p) => p.detail == 'Memeriksa semua mata kuliah dari semua semester',
        ),
        isTrue,
      );
      expect(
        allProgress1.any((p) => p.message == 'Memindai semua materi...'),
        isTrue,
      );
      expect(
        allProgress1.any(
          (p) =>
              p.detail == 'Memeriksa mata kuliah semester aktif' ||
              p.message.toLowerCase().contains('semester aktif'),
        ),
        isFalse,
      );

      // 3. Refresh ulang di mode Semua (`forceFullScan: true, includePastSemesters: true`)
      //    setelah kedua semester sudah baselined: materi baru di matkul lampau 801
      //    ikut terambil & ter-update, TANPA memicu notifikasi apa pun!
      requestedCourseIds.clear();
      router.routed.clear();
      pastVersion = 2;
      final resAll2 = await sync.syncSite(
        site,
        forceFullScan: true,
        includePastSemesters: true,
      );
      expect(resAll2.ok, isTrue);
      expect(resAll2.courseCount, 2);
      expect(requestedCourseIds, containsAll(<int>[801, 802]));
      final pastItems = await academic.getItemsByCourse('${site.id}:801');
      expect(
        pastItems.any((i) => i.title == 'Materi Lampau Tambahan Baru'),
        isTrue,
      );
      expect(router.routed, isEmpty);

      // 4. Refresh lagi setelah kembali ke Semester Ini (`includePastSemesters: false`):
      //    tidak mengambil/memindai matkul lampau dan tidak membocorkan jumlah total!
      requestedCourseIds.clear();
      final resBackToActive = await sync.syncSite(
        site,
        forceFullScan: true,
        includePastSemesters: false,
      );
      expect(resBackToActive.ok, isTrue);
      expect(resBackToActive.courseCount, 1);
      expect(requestedCourseIds, <int>[802]);
    },
  );
}
