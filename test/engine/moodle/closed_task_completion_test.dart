import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/moodle/moodle_mobile_ws_client.dart';
import 'package:webvault/engine/moodle/spada_parser.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';

class _MemSiteRepo implements SiteRepository {
  _MemSiteRepo({Map<String, dynamic>? meta})
      : _meta = Map<String, dynamic>.from(meta ?? <String, dynamic>{});

  Map<String, dynamic> _meta;

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async =>
      const SyncedCookieSet(
        domain: 'spada.upnyk.ac.id',
        cookies: <SyncedCookie>[],
        syncedAt: 0,
      );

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
    final active = <SiteCourse>[];
    for (final c in incoming) {
      final prev = courses[c.id];
      final saved = prev == null
          ? c
          : prev.copyWith(
              fullname: c.fullname,
              shortname: c.shortname,
              viewUrl: c.viewUrl,
            );
      courses[c.id] = saved;
      active.add(saved);
    }
    return CourseSemesterDiff(
      hadPriorCourses: false,
      addedCourses: const <SiteCourse>[],
      archivedCount: 0,
      activeCourses: active,
      archivedCourses: const <SiteCourse>[],
    );
  }

  @override
  Future<List<CourseItem>> getItemsByCourse(String courseId) async =>
      items.values.where((i) => i.courseId == courseId).toList(growable: false);

  @override
  Future<List<CourseTaskWithCourse>> getAllTasksForSite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      const <CourseTaskWithCourse>[];

  @override
  Future<CourseItemDiff> upsertCourseItems(
    SiteCourse course,
    List<CourseItem> incoming,
    int nowMs,
  ) async {
    for (final item in incoming) {
      final prev = items[item.id];
      if (prev == null) {
        items[item.id] = item;
      } else {
        final nextSubmitted =
            item.submissionStatus != null ? item.isSubmitted : prev.isSubmitted;
        items[item.id] = prev.copyWith(
          title: item.title.isNotEmpty ? item.title : prev.title,
          itemUrl: item.itemUrl ?? prev.itemUrl,
          dueAt: item.dueAt ?? prev.dueAt,
          isSubmitted: nextSubmitted,
          submissionStatus: item.submissionStatus ?? prev.submissionStatus,
          updatedAt: nowMs,
        );
      }
    }
    return const CourseItemDiff(
      newMaterials: <CourseItem>[],
      newTasks: <CourseItem>[],
    );
  }

  @override
  Future<List<AttendanceSchedule>> getSchedulesByCourse(String courseId) async =>
      const <AttendanceSchedule>[];

  @override
  Future<int> importSchedulesFromSessions(SiteCourse course) async => 0;

  @override
  Future<void> replaceAttendanceSessionsForCourse(
    SiteCourse course,
    List<AttendanceSession> incoming,
  ) async {}

  @override
  Future<void> updateCourseSyncMetadata(
    String courseId, {
    int? attendanceCmid,
    String? attendanceUrl,
    int? baselineSyncedAt,
    int? lastSyncedAt,
  }) async {
    final prev = courses[courseId];
    if (prev == null) return;
    courses[courseId] = prev.copyWith(
      attendanceCmid: attendanceCmid ?? prev.attendanceCmid,
      attendanceUrl: attendanceUrl ?? prev.attendanceUrl,
      baselineSyncedAt: baselineSyncedAt ?? prev.baselineSyncedAt,
      lastSyncedAt: lastSyncedAt ?? prev.lastSyncedAt,
    );
  }
}

class _FakeWsClient extends MoodleMobileWsClient {
  _FakeWsClient({
    required super.sites,
    required this.handler,
  });

  final Future<MoodleWsResult> Function(
    String wsfunction,
    Map<String, Object?> params,
  ) handler;

  @override
  Future<
      ({
        String? token,
        String? userid,
        bool wsUnavailable,
        int httpRequests,
        int rxBytes,
        int txBytes,
      })> ensureToken(
    SiteProfile site, {
    bool forceRefresh = false,
    int? nowMs,
  }) async =>
      (
        token: 'tok-test',
        userid: '777',
        wsUnavailable: false,
        httpRequests: 0,
        rxBytes: 0,
        txBytes: 0,
      );

  @override
  Future<MoodleWsResult> callRest(
    SiteProfile site, {
    required String wsfunction,
    Map<String, Object?> params = const <String, Object?>{},
    int? nowMs,
    bool allowTokenRefresh = true,
    CancelToken? cancelToken,
  }) =>
      handler(wsfunction, params);

  @override
  Future<void> refreshProfileMetaIfNeeded(
    SiteProfile site, {
    int? nowMs,
  }) async {}
}

class _FakeHtmlAdapter implements HttpClientAdapter {
  _FakeHtmlAdapter(this.responder);

  final ({int status, String body}) Function(Uri uri) responder;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final res = responder(options.uri);
    return ResponseBody.fromString(
      res.body,
      res.status,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('SpadaParser — deteksi tugas/kuis ditutup vs masih terbuka', () {
    test('parseAssignSubmissionStatusWs menandai tugas ditutup/terkunci/dinilai sebagai selesai dan tugas terbuka/belum dibuka sebagai belum selesai', () {
      final nowMs = DateTime(2026, 12, 15, 12, 0).millisecondsSinceEpoch;
      final pastCutoffMs = DateTime(2026, 12, 10, 23, 59).millisecondsSinceEpoch;
      final futureOpenMs = DateTime(2026, 12, 20, 8, 0).millisecondsSinceEpoch;

      final locked = SpadaParser.parseAssignSubmissionStatusWs(
        jsonEncode({
          'lastattempt': {
            'submission': {'status': 'new'},
            'locked': true,
            'submissionsenabled': true,
            'canedit': false,
            'cansubmit': false,
            'graded': false,
          },
        }),
        nowMs: nowMs,
      );
      expect(locked.isSubmitted, isTrue);
      expect(locked.statusLabel, 'Ditutup');

      // Lewat cut-off namun status masih "new" (belum ada pengajuan) dan tidak
      // dikunci dosen -> tetap belum selesai sampai dikumpulkan/dinilai/Mark as done.
      final pastCutoffNoAttempt = SpadaParser.parseAssignSubmissionStatusWs(
        jsonEncode({
          'lastattempt': {
            'submission': {'status': 'new'},
            'locked': false,
            'submissionsenabled': true,
            'canedit': false,
            'cansubmit': false,
            'graded': false,
          },
        }),
        nowMs: nowMs,
        cutoffAt: pastCutoffMs,
      );
      expect(pastCutoffNoAttempt.isSubmitted, isFalse);
      expect(pastCutoffNoAttempt.statusLabel, 'Belum dikumpulkan');

      final stillOpen = SpadaParser.parseAssignSubmissionStatusWs(
        jsonEncode({
          'lastattempt': {
            'submission': {'status': 'new'},
            'locked': false,
            'submissionsenabled': true,
            'canedit': true,
            'cansubmit': false,
            'graded': false,
          },
        }),
        nowMs: nowMs,
      );
      expect(stillOpen.isSubmitted, isFalse);

      final notYetOpen = SpadaParser.parseAssignSubmissionStatusWs(
        jsonEncode({
          'lastattempt': {
            'submission': {'status': 'new'},
            'locked': false,
            'submissionsenabled': true,
            'canedit': false,
            'cansubmit': false,
            'graded': false,
          },
        }),
        nowMs: nowMs,
        allowSubmissionsFromAt: futureOpenMs,
      );
      expect(notYetOpen.isSubmitted, isFalse);
      expect(notYetOpen.statusLabel, 'Belum dibuka');

      final gradedOffline = SpadaParser.parseAssignSubmissionStatusWs(
        jsonEncode({
          'lastattempt': {
            'submission': {'status': 'new'},
            'locked': false,
            'submissionsenabled': true,
            'canedit': true,
            'cansubmit': false,
            'graded': false,
          },
          'feedback': {
            'grade': {'grade': '88.00'},
            'gradefordisplay': '88,00 / 100,00',
          },
        }),
        nowMs: nowMs,
      );
      expect(gradedOffline.isSubmitted, isTrue);
      expect(gradedOffline.statusLabel, 'Dinilai / Selesai');
    });

    test('parseAssignIndexHtml membaca kolom skor (cells[4]) dan parseAssignViewHtml membedakan tugas tertutup vs terbuka', () {
      const course = SiteCourse(
        id: 's1:10',
        siteId: 's1',
        remoteCourseId: 10,
        shortname: 'IF-AT',
        fullname: 'Audit TI',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=10',
      );
      const indexHtml = '''
      <table class="generaltable"><tbody>
        <tr>
          <td>Topik 1</td>
          <td><a href="/mod/assign/view.php?id=501">Tugas Offline Dinilai</a></td>
          <td>10 December 2026, 23:59</td>
          <td>No submission</td>
          <td>92.00</td>
        </tr>
        <tr>
          <td>Topik 2</td>
          <td><a href="/mod/assign/view.php?id=502">Tugas Belum Dikerjakan</a></td>
          <td>20 December 2026, 23:59</td>
          <td>No submission</td>
          <td>-</td>
        </tr>
      </tbody></table>
      ''';
      final parsedIndex = SpadaParser.parseAssignIndexHtml(
        course,
        indexHtml,
        baseUrl: 'https://spada.upnyk.ac.id',
        nowMs: DateTime(2026, 12, 15).millisecondsSinceEpoch,
      );
      expect(parsedIndex.length, 2);
      expect(parsedIndex[0].isSubmitted, isTrue);
      expect(parsedIndex[0].submissionStatus, contains('92.00'));
      expect(parsedIndex[1].isSubmitted, isFalse);

      // Halaman tugas masih terbuka (status No attempt & belum dinilai,
      // misalnya tugas kelompok yang dikumpulkan perwakilan dan lewat cut-off):
      // TIDAK boleh otomatis dianggap selesai sebelum user klik Mark as done.
      const unsubmittedPastCutoffHtml = '''
      <div id="region-main">
        <div class="submissionstatustable">
          <table class="generaltable">
            <tr><th>Submission status</th><td>No attempt</td></tr>
            <tr><th>Grading status</th><td>Not graded</td></tr>
          </table>
        </div>
      </div>
      ''';
      final unsubmittedRes =
          SpadaParser.parseAssignViewHtml(unsubmittedPastCutoffHtml);
      expect(unsubmittedRes.isClosed, isFalse);
      expect(unsubmittedRes.isSubmitted, isFalse);

      // Halaman yang benar-benar diblokir aksesnya tetap dianggap Ditutup.
      const restrictedAssignHtml = '''
      <div id="region-main">
        <div id="notice" class="box errorbox">
          This activity is not available.
        </div>
      </div>
      ''';
      final restrictedRes =
          SpadaParser.parseAssignViewHtml(restrictedAssignHtml);
      expect(restrictedRes.isClosed, isTrue);
      expect(restrictedRes.isSubmitted, isTrue);
      expect(restrictedRes.statusLabel, 'Ditutup');

      const openAssignHtml = '''
      <div id="region-main">
        <div class="submissionstatustable">
          <table class="generaltable">
            <tr><th>Status pengajuan</th><td>Tidak ada pengajuan</td></tr>
          </table>
        </div>
        <form action="https://spada.upnyk.ac.id/mod/assign/view.php">
          <button type="submit">Tambahkan pengajuan</button>
        </form>
      </div>
      ''';
      final openRes = SpadaParser.parseAssignViewHtml(openAssignHtml);
      expect(openRes.isSubmitted, isFalse);
      expect(openRes.isClosed, isFalse);
    });

    test('parseQuizViewAttemptHtml menandai kuis ditutup sebagai selesai dan kuis belum dibuka sebagai belum selesai', () {
      const closedQuizHtml = '''
      <div id="region-main">
        <p>Kuis ini ditutup pada Senin, 14 Desember 2026, 23:59</p>
      </div>
      ''';
      final closed = SpadaParser.parseQuizViewAttemptHtml(closedQuizHtml);
      expect(closed.isFinished, isTrue);
      expect(closed.statusLabel, 'Ditutup');

      const futureQuizHtml = '''
      <div id="region-main">
        <p>This quiz will not be available until Sunday, 20 December 2026, 08:00</p>
      </div>
      ''';
      final future = SpadaParser.parseQuizViewAttemptHtml(futureQuizHtml);
      expect(future.isFinished, isFalse);
      expect(future.statusLabel, 'Belum dibuka');
    });
  });

  group('SpadaSyncService (WS & HTML) — status ditutup, accessDenied, hidden, & dibuka kembali', () {
    test(
      'WS menandai tugas accessDenied, terkunci, kuis lewat timeclose, & tugas disembunyikan sebagai selesai, lalu mengembalikan ke belum selesai jika dosen membuka kembali',
      () async {
        final site = SpadaPreset.createProfile(id: 'spada-closed-test');
        final siteRepo = _MemSiteRepo();
        final academicRepo = _MemAcademicRepo();
        final nowMs = DateTime(2026, 12, 15, 12, 0).millisecondsSinceEpoch;
        final pastSec =
            DateTime(2026, 12, 12, 23, 59).millisecondsSinceEpoch ~/ 1000;
        final futureSec =
            DateTime(2026, 12, 22, 23, 59).millisecondsSinceEpoch ~/ 1000;

        var hideTaskOpen = false;
        var reopenLockedTask = false;

        final wsClient = _FakeWsClient(
          sites: siteRepo,
          handler: (fn, params) async {
            if (fn ==
                'core_course_get_enrolled_courses_by_timeline_classification') {
              return MoodleWsResult(
                ok: true,
                rawJson: jsonEncode({
                  'courses': [
                    {
                      'id': 101,
                      'shortname': 'IF-AT',
                      'fullname': 'Audit TI (20261)',
                      'viewurl':
                          'https://spada.upnyk.ac.id/course/view.php?id=101',
                    },
                  ],
                }),
              );
            }
            if (fn == 'core_calendar_get_action_events_by_timesort') {
              return MoodleWsResult(
                ok: true,
                rawJson: jsonEncode({'events': []}),
              );
            }
            if (fn == 'mod_assign_get_assignments') {
              return MoodleWsResult(
                ok: true,
                rawJson: jsonEncode({
                  'courses': [
                    {
                      'id': 101,
                      'assignments': [
                        {
                          'id': 1,
                          'cmid': 1001,
                          'name': 'Tugas Terkunci',
                          'duedate': reopenLockedTask ? futureSec : pastSec,
                          'cutoffdate': reopenLockedTask ? 0 : pastSec,
                        },
                        {
                          'id': 2,
                          'cmid': 1002,
                          'name': 'Tugas Masih Terbuka',
                          'duedate': pastSec,
                          'cutoffdate': 0,
                        },
                        {
                          'id': 3,
                          'cmid': 1003,
                          'name': 'Tugas Tidak Bisa Dibuka',
                          'duedate': pastSec,
                          'cutoffdate': 0,
                        },
                      ],
                    },
                  ],
                }),
              );
            }
            if (fn == 'mod_quiz_get_quizzes_by_courses') {
              return MoodleWsResult(
                ok: true,
                rawJson: jsonEncode({
                  'quizzes': [
                    {
                      'id': 11,
                      'coursemodule': 2001,
                      'name': 'Kuis Sudah Tutup',
                      'timeclose': pastSec,
                    },
                    {
                      'id': 12,
                      'coursemodule': 2002,
                      'name': 'Kuis Masih Buka',
                      'timeclose': futureSec,
                    },
                  ],
                }),
              );
            }
            if (fn == 'core_course_get_contents') {
              return MoodleWsResult(
                ok: true,
                rawJson: jsonEncode([
                  {
                    'name': 'Pertemuan 1',
                    'modules': [
                      {
                        'id': 1001,
                        'modname': 'assign',
                        'name': 'Tugas Terkunci',
                        'url':
                            'https://spada.upnyk.ac.id/mod/assign/view.php?id=1001',
                        'uservisible': true,
                      },
                      {
                        'id': 1002,
                        'modname': 'assign',
                        'name': 'Tugas Masih Terbuka',
                        'url':
                            'https://spada.upnyk.ac.id/mod/assign/view.php?id=1002',
                        'uservisible': !hideTaskOpen,
                      },
                      {
                        'id': 1003,
                        'modname': 'assign',
                        'name': 'Tugas Tidak Bisa Dibuka',
                        'url':
                            'https://spada.upnyk.ac.id/mod/assign/view.php?id=1003',
                        'uservisible': true,
                      },
                      {
                        'id': 2001,
                        'modname': 'quiz',
                        'name': 'Kuis Sudah Tutup',
                        'url':
                            'https://spada.upnyk.ac.id/mod/quiz/view.php?id=2001',
                        'uservisible': true,
                      },
                      {
                        'id': 2002,
                        'modname': 'quiz',
                        'name': 'Kuis Masih Buka',
                        'url':
                            'https://spada.upnyk.ac.id/mod/quiz/view.php?id=2002',
                        'uservisible': true,
                      },
                    ],
                  },
                ]),
              );
            }
            if (fn == 'mod_assign_get_submission_status') {
              final assignId = params['assignid'];
              if (assignId == 1) {
                return MoodleWsResult(
                  ok: true,
                  rawJson: jsonEncode({
                    'lastattempt': {
                      'submission': {'status': 'new'},
                      'locked': !reopenLockedTask,
                      'submissionsenabled': true,
                      'canedit': reopenLockedTask,
                      'cansubmit': false,
                      'graded': false,
                    },
                  }),
                );
              }
              if (assignId == 2) {
                return MoodleWsResult(
                  ok: true,
                  rawJson: jsonEncode({
                    'lastattempt': {
                      'submission': {'status': 'new'},
                      'locked': false,
                      'submissionsenabled': true,
                      'canedit': true,
                      'cansubmit': false,
                      'graded': false,
                    },
                  }),
                );
              }
              if (assignId == 3) {
                return const MoodleWsResult(
                  ok: false,
                  errorCode: 'nopermissions',
                );
              }
            }
            if (fn == 'mod_quiz_get_user_attempts') {
              return MoodleWsResult(
                ok: true,
                rawJson: jsonEncode({'attempts': []}),
              );
            }
            return const MoodleWsResult(ok: false, errorCode: 'unknown');
          },
        );

        final dio = Dio()
          ..httpClientAdapter = _FakeHtmlAdapter(
            (_) => (status: 404, body: ''),
          );
        final sync = SpadaSyncService(
          sites: siteRepo,
          academicRepo: academicRepo,
          wsClient: wsClient,
          dio: dio,
          clock: () => nowMs,
        );

        final res1 = await sync.syncSite(site, forceFullScan: true);
        expect(res1.ok, isTrue);

        var items = await academicRepo.getItemsByCourse(
          SiteCourse.makeId(site.id, 101),
        );
        var byCmid = {for (final i in items) i.remoteCmid: i};
        expect(byCmid['1001']!.isSubmitted, isTrue);
        expect(byCmid['1001']!.submissionStatus, 'Ditutup');
        expect(byCmid['1002']!.isSubmitted, isFalse);
        expect(byCmid['1003']!.isSubmitted, isTrue);
        expect(byCmid['1003']!.submissionStatus, 'Ditutup');
        expect(byCmid['2001']!.isSubmitted, isTrue);
        expect(byCmid['2001']!.submissionStatus, 'Ditutup');
        expect(byCmid['2002']!.isSubmitted, isFalse);

        hideTaskOpen = true;
        reopenLockedTask = true;
        final res2 = await sync.syncSite(site, forceFullScan: true);
        expect(res2.ok, isTrue);

        items = await academicRepo.getItemsByCourse(
          SiteCourse.makeId(site.id, 101),
        );
        byCmid = {for (final i in items) i.remoteCmid: i};
        expect(byCmid['1002']!.isSubmitted, isTrue);
        expect(byCmid['1002']!.submissionStatus, 'Ditutup');
        expect(byCmid['1001']!.isSubmitted, isFalse);
      },
    );

    test(
      'HTML fallback menandai tugas HTTP 403 atau tanpa tombol kirim sebagai Ditutup dan tugas terbuka sebagai belum selesai',
      () async {
        final site = SpadaPreset.createProfile(id: 'spada-html-closed');
        final siteRepo = _MemSiteRepo(meta: <String, dynamic>{'sesskey': 'sk1'});
        final academicRepo = _MemAcademicRepo();
        final nowMs = DateTime(2026, 12, 15, 12, 0).millisecondsSinceEpoch;

        final dio = Dio()
          ..httpClientAdapter = _FakeHtmlAdapter((uri) {
            final path = uri.path;
            if (path.contains('/lib/ajax/service.php')) {
              return (
                status: 200,
                body: jsonEncode([
                  {
                    'error': false,
                    'data': {
                      'courses': [
                        {
                          'id': 202,
                          'shortname': 'IF-ML',
                          'fullname': 'Pembelajaran Mesin (20261)',
                          'viewurl':
                              'https://spada.upnyk.ac.id/course/view.php?id=202',
                        },
                      ],
                    },
                  },
                  {
                    'error': false,
                    'data': {'events': []},
                  },
                ]),
              );
            }
            if (path.contains('/course/view.php')) {
              return (
                status: 200,
                body: '''
                <div id="region-main">
                  <ul class="topics">
                    <li class="section main">
                      <span class="sectionname">Minggu 1</span>
                      <ul class="section img-text">
                        <li id="module-3001" class="activity assign modtype_assign">
                          <span class="instancename">Tugas Tanpa Link</span>
                        </li>
                        <li id="module-3002" class="activity assign modtype_assign">
                          <a class="aalink" href="/mod/assign/view.php?id=3002">
                            <span class="instancename">Tugas 403</span>
                          </a>
                        </li>
                        <li id="module-3003" class="activity assign modtype_assign">
                          <a class="aalink" href="/mod/assign/view.php?id=3003">
                            <span class="instancename">Tugas Overdue Masih Buka</span>
                          </a>
                        </li>
                      </ul>
                    </li>
                  </ul>
                </div>
                ''',
              );
            }
            if (path.contains('/mod/assign/index.php')) {
              return (
                status: 200,
                body: '''
                <div id="region-main">
                  <table class="generaltable"><tbody>
                    <tr>
                      <td>Minggu 1</td>
                      <td><a href="/mod/assign/view.php?id=3002">Tugas 403</a></td>
                      <td>10 December 2026, 23:59</td>
                      <td>No submission</td>
                      <td>-</td>
                    </tr>
                    <tr>
                      <td>Minggu 1</td>
                      <td><a href="/mod/assign/view.php?id=3003">Tugas Overdue Masih Buka</a></td>
                      <td>10 December 2026, 23:59</td>
                      <td>No submission</td>
                      <td>-</td>
                    </tr>
                  </tbody></table>
                </div>
                ''',
              );
            }
            if (path.contains('/mod/quiz/index.php')) {
              return (status: 200, body: '<div id="region-main"></div>');
            }
            if (path.contains('/mod/assign/view.php') &&
                uri.queryParameters['id'] == '3002') {
              return (status: 403, body: 'Forbidden');
            }
            if (path.contains('/mod/assign/view.php') &&
                uri.queryParameters['id'] == '3003') {
              return (
                status: 200,
                body: '''
                <div id="region-main">
                  <div class="submissionstatustable">
                    <table class="generaltable">
                      <tr><th>Submission status</th><td>No submission</td></tr>
                    </table>
                  </div>
                  <form action="/mod/assign/view.php?action=editsubmission">
                    <button type="submit">Add submission</button>
                  </form>
                </div>
                ''',
              );
            }
            return (status: 404, body: '');
          });

        final sync = SpadaSyncService(
          sites: siteRepo,
          academicRepo: academicRepo,
          dio: dio,
          clock: () => nowMs,
        );

        final res = await sync.syncSite(site, forceFullScan: true);
        expect(res.ok, isTrue);

        final items = await academicRepo.getItemsByCourse(
          SiteCourse.makeId(site.id, 202),
        );
        final byCmid = {for (final i in items) i.remoteCmid: i};
        expect(byCmid['3001']!.isSubmitted, isTrue);
        expect(byCmid['3001']!.submissionStatus, 'Ditutup');
        expect(byCmid['3002']!.isSubmitted, isTrue);
        expect(byCmid['3002']!.submissionStatus, 'Ditutup');
        expect(byCmid['3003']!.isSubmitted, isFalse);
      },
    );
  });
}
