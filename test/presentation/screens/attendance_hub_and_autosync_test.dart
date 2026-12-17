import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/app_constants.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/attendance_hub_screen.dart';
import 'package:webvault/presentation/screens/browser_screen.dart';
import 'package:webvault/presentation/widgets/spada_sync_dialog.dart';

class _MemVaultService extends SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig();
}

class _MutableAcademicRepo extends AcademicRepository {
  _MutableAcademicRepo({
    required this.courses,
    required this.sessions,
    required this.schedules,
    required this.tasks,
  }) : super(AppDatabase());

  final List<SiteCourse> courses;
  final List<AttendanceSessionWithCourse> sessions;
  final List<AttendanceScheduleWithCourse> schedules;
  final List<CourseTaskWithCourse> tasks;

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = false,
  }) async {
    return courses
        .where((c) => !currentSemesterOnly || c.isCurrentSemester)
        .toList(growable: false);
  }

  @override
  Future<List<AttendanceSessionWithCourse>> getAttendanceSessionsForSite(
    String siteId, {
    bool currentSemesterOnly = true,
    bool onlyMonitored = false,
  }) async =>
      List<AttendanceSessionWithCourse>.of(sessions);

  @override
  Future<List<AttendanceScheduleWithCourse>> getAllEnabledSchedulesForSite(
    String siteId,
  ) async =>
      List<AttendanceScheduleWithCourse>.of(schedules);

  @override
  Future<List<CourseTaskWithCourse>> getAllTasksForSite(
    String siteId, {
    bool currentSemesterOnly = false,
  }) async =>
      List<CourseTaskWithCourse>.of(tasks);

  @override
  Future<List<CourseSummary>> getCourseSummaries(
    String siteId, {
    bool currentSemesterOnly = true,
    int? nowMs,
  }) async {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return courses
        .where((c) => !currentSemesterOnly || c.isCurrentSemester)
        .map((c) {
          final courseTasks =
              tasks.where((t) => t.course.id == c.id).toList(growable: false);
          final openSess = sessions
              .where(
                (s) =>
                    s.course.id == c.id &&
                    (s.session.canSubmitNow || s.session.isOpenAt(now)) &&
                    !s.session.isRecordedPresent,
              )
              .map((s) => s.session)
              .firstOrNull;
          return CourseSummary(
            course: c,
            totalTasks: courseTasks.length,
            pendingTasks:
                courseTasks.where((t) => !t.item.isSubmitted).length,
            materialCount: 3,
            scheduleCount:
                schedules.where((s) => s.course.id == c.id).length,
            openAttendanceSession: openSess,
          );
        })
        .toList(growable: false);
  }
}

class _SpySpadaSyncService implements SpadaSyncService {
  _SpySpadaSyncService({this.onSyncCourse});

  final Future<({bool ok, bool authExpired, String? errorMessage})> Function(
    String courseId,
  )? onSyncCourse;

  final List<String> syncedCourseIds = <String>[];
  int siteSyncCalls = 0;

  @override
  Future<({bool ok, bool authExpired, String? errorMessage})>
      syncCourseOnDemand(SiteProfile site, String courseId) async {
    syncedCourseIds.add(courseId);
    if (onSyncCourse != null) return onSyncCourse!(courseId);
    return (ok: true, authExpired: false, errorMessage: null);
  }

  @override
  Future<SpadaSyncOutcome> syncSite(
    SiteProfile site, {
    bool forceFullScan = true,
    Duration fullScanMinAge = AppConstants.fullCourseScanInterval,
    bool includePastSemesters = false,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    siteSyncCalls++;
    return const SpadaSyncOutcome(ok: true, courseCount: 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  tearDown(() {
    SpadaSyncSessionManager.resetForTest();
    BrowserScreen.clearVisitedUrlsForTest();
  });

  final nowMs = DateTime.now().millisecondsSinceEpoch;
  final site = SpadaPreset.createProfile(
    id: 'site-spada-att-test',
    nowMs: nowMs,
  ).copyWith(authStatus: AuthStatus.active);

  final courseEtika = SiteCourse(
    id: 'course-etika',
    siteId: site.id,
    remoteCourseId: 401,
    shortname: 'SI-ETIKA',
    fullname: 'Etika Profesi TI SI-A (20261)',
    semesterCode: '20261',
    isCurrentSemester: true,
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=401',
    attendanceCmid: 901,
    attendanceUrl: 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=901',
    baselineSyncedAt: nowMs,
  );

  final courseAudit = SiteCourse(
    id: 'course-audit',
    siteId: site.id,
    remoteCourseId: 402,
    shortname: 'SI-AUDIT',
    fullname: 'Audit Sistem Informasi Lanjutan Kelas Khusus SI-A (20261)',
    semesterCode: '20261',
    isCurrentSemester: true,
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=402',
    attendanceCmid: 902,
    attendanceUrl: 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=902',
    baselineSyncedAt: nowMs,
  );

  testWidgets(
    'AttendanceHubScreen hides Dibuka pill, merges Presensi Per Mata Kuliah into Jadwal Pengingat with breaklined reminder & progress bar, and fits 300dp',
    (tester) async {
      tester.view.physicalSize = const Size(300, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _MutableAcademicRepo(
        courses: [courseEtika, courseAudit],
        sessions: [
          AttendanceSessionWithCourse(
            course: courseEtika,
            session: AttendanceSession(
              id: 's1',
              siteId: site.id,
              courseId: courseEtika.id,
              cmid: '901',
              startAt: nowMs - 86400000,
              endAt: nowMs - 82800000,
              description: 'Pertemuan 1',
              statusText: 'Present',
            ),
          ),
          AttendanceSessionWithCourse(
            course: courseEtika,
            session: AttendanceSession(
              id: 's2',
              siteId: site.id,
              courseId: courseEtika.id,
              cmid: '901',
              startAt: nowMs - 600000,
              endAt: nowMs + 1800000,
              description: 'Regular class session',
              statusText: null,
              canSubmitNow: true,
              submitUrl:
                  'https://spada.upnyk.ac.id/mod/attendance/attendance.php?sessid=777',
            ),
          ),
          AttendanceSessionWithCourse(
            course: courseAudit,
            session: AttendanceSession(
              id: 's3',
              siteId: site.id,
              courseId: courseAudit.id,
              cmid: '902',
              startAt: nowMs - 86400000,
              endAt: nowMs - 82800000,
              description: 'Pertemuan 1',
              statusText: 'Present',
            ),
          ),
        ],
        schedules: [
          AttendanceScheduleWithCourse(
            course: courseEtika,
            schedule: AttendanceSchedule(
              id: 'sch-etika',
              siteId: site.id,
              courseId: courseEtika.id,
              weekday: 5,
              startMinute: 600,
              endMinute: 720,
              leadMinutes: 5,
              isEnabled: true,
            ),
          ),
        ],
        tasks: const <CourseTaskWithCourse>[],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVaultService()),
            academicRepositoryProvider.overrideWithValue(repo),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Dito',
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.15),
              ),
              child: child!,
            ),
            home: const Scaffold(body: AttendanceHubScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Seksi Presensi Dibuka Sekarang tampil TANPA badge "Dibuka".
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('Presensi Dibuka Sekarang'),
        120,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Presensi Dibuka Sekarang'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Isi Presensi Sekarang'),
        120,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Isi Presensi Sekarang'), findsOneWidget);
      expect(find.text('Dibuka'), findsNothing);

      // 2. Seksi "Presensi Per Mata Kuliah" sudah digabung ke "Jadwal Pengingat"
      //    dan penghitung "1 aktif" BUKAN tombol (mengetuknya tidak membuka detail).
      await tester.scrollUntilVisible(
        find.text('Jadwal Pengingat'),
        220,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Presensi Per Mata Kuliah'), findsNothing);
      final counterFinder = find.text('1 aktif');
      expect(counterFinder, findsOneWidget);
      expect(
        find.ancestor(of: counterFinder, matching: find.byType(TextButton)),
        findsNothing,
      );
      await tester.tap(counterFinder);
      await tester.pumpAndSettle();
      // Tetap berada di AttendanceHubScreen (tidak masuk ke Detail Mata Kuliah).
      expect(find.text('Jadwal Pengingat'), findsOneWidget);

      // 3. Singkatan hari "JUM" tampil di kotak kiri tanpa jam duplikat, lalu
      //    rentang jam "10:00 - 12:00" (tanpa pengulangan "Jumat,"),
      //    "Ingat 5 menit sebelumnya", dan progres di bawahnya.
      await tester.scrollUntilVisible(
        find.text('1/2 sesi hadir'),
        220,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      final dayShortFinder = find.text('JUM');
      final timeFinder = find.text('10:00 - 12:00');
      final reminderFinder = find.text('Ingat 5 menit sebelumnya');
      final progressMetaFinder = find.text('1/2 sesi hadir');
      expect(dayShortFinder, findsOneWidget);
      expect(find.text('10:00'), findsNothing);
      expect(find.text('Jumat, 10:00 - 12:00'), findsNothing);
      expect(timeFinder, findsOneWidget);
      expect(reminderFinder, findsOneWidget);
      expect(progressMetaFinder, findsOneWidget);
      expect(
        tester.getTopLeft(dayShortFinder).dx,
        lessThan(tester.getTopLeft(timeFinder).dx),
      );
      expect(
        tester.getTopLeft(reminderFinder).dy,
        greaterThan(tester.getTopLeft(timeFinder).dy + 8),
      );
      expect(
        tester.getTopLeft(progressMetaFinder).dy,
        greaterThan(tester.getTopLeft(reminderFinder).dy + 8),
      );

      // 4. Matkul tanpa jadwal mingguan tetap tampil di bawah agar progresnya utuh.
      await tester.scrollUntilVisible(
        find.text(courseAudit.fullname),
        220,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('1/1 sesi hadir'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsAtLeastNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'syncIfMissingAfterBrowserReturn auto-syncs course after attendance or task submit without manual refresh, and stays idle on plain dashboard visit',
    (tester) async {
      final repo = _MutableAcademicRepo(
        courses: [courseEtika],
        sessions: [
          AttendanceSessionWithCourse(
            course: courseEtika,
            session: AttendanceSession(
              id: 's-open',
              siteId: site.id,
              courseId: courseEtika.id,
              cmid: '901',
              startAt: nowMs - 600000,
              endAt: nowMs + 1800000,
              description: 'Regular class session',
              statusText: null,
              canSubmitNow: true,
              submitUrl:
                  'https://spada.upnyk.ac.id/mod/attendance/attendance.php?sessid=888',
            ),
          ),
        ],
        schedules: const <AttendanceScheduleWithCourse>[],
        tasks: [
          CourseTaskWithCourse(
            course: courseEtika,
            pendingCountInCourse: 1,
            item: CourseItem(
              id: 'task-1',
              siteId: site.id,
              courseId: courseEtika.id,
              remoteCmid: '555',
              category: CourseItemCategory.task,
              moduleType: 'assign',
              title: 'Worksheet 1',
              dueAt: nowMs + 3600000,
              isSubmitted: false,
              itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=555',
              firstSeenAt: nowMs,
              updatedAt: nowMs,
            ),
          ),
        ],
      );

      final spySync = _SpySpadaSyncService(
        onSyncCourse: (cid) async {
          if (cid == courseEtika.id) {
            // Simulasikan server SPADA sudah mencatat presensi Present & tugas Dikumpulkan.
            repo.sessions[0] = AttendanceSessionWithCourse(
              course: courseEtika,
              session: repo.sessions[0].session.copyWith(
                statusText: 'Present',
                canSubmitNow: false,
              ),
            );
            repo.tasks[0] = CourseTaskWithCourse(
              course: courseEtika,
              pendingCountInCourse: 0,
              item: repo.tasks[0].item.copyWith(
                isSubmitted: true,
                submissionStatus: 'Submitted',
              ),
            );
          }
          return (ok: true, authExpired: false, errorMessage: null);
        },
      );

      late BuildContext capturedCtx;
      late WidgetRef capturedRef;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVaultService()),
            academicRepositoryProvider.overrideWithValue(repo),
            spadaSyncServiceProvider.overrideWithValue(spySync),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Dito',
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Consumer(
              builder: (context, ref, _) {
                capturedCtx = context;
                capturedRef = ref;
                return const Scaffold(body: AttendanceHubScreen());
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Awalnya "Presensi Dibuka Sekarang" muncul.
      expect(find.text('Presensi Dibuka Sekarang'), findsOneWidget);

      // Kunjungan dashboard biasa tanpa masuk presensi/tugas -> 0 request.
      await syncIfMissingAfterBrowserReturn(
        context: capturedCtx,
        ref: capturedRef,
        site: site,
        authenticated: true,
        visitedUrls: const <String>['https://spada.upnyk.ac.id/my/'],
      );
      expect(spySync.syncedCourseIds, isEmpty);
      expect(spySync.siteSyncCalls, 0);

      // Kembali dari WebView setelah submit presensi -> otomatis syncCourseOnDemand
      // tanpa refresh manual dan kartu "Presensi Dibuka Sekarang" langsung hilang!
      await syncIfMissingAfterBrowserReturn(
        context: capturedCtx,
        ref: capturedRef,
        site: site,
        authenticated: true,
        targetCourseId: courseEtika.id,
      );
      await tester.pumpAndSettle();

      expect(spySync.syncedCourseIds, [courseEtika.id]);
      expect(find.text('Presensi Dibuka Sekarang'), findsNothing);
      expect(find.text('100%'), findsWidgets);

      // Kunjungan lewat Portal Web langsung ke URL tugas (/mod/assign/view.php?id=555)
      // tanpa targetCourseId -> tetap terdeteksi otomatis & men-sync matkul terkait.
      await syncIfMissingAfterBrowserReturn(
        context: capturedCtx,
        ref: capturedRef,
        site: site,
        authenticated: true,
        visitedUrls: const <String>[
          'https://spada.upnyk.ac.id/mod/assign/view.php?id=555',
        ],
      );
      expect(spySync.syncedCourseIds, [courseEtika.id, courseEtika.id]);
      expect(SpadaSyncSessionManager.isQuietSyncing.value, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'persentase presensi akurat untuk matkul 16 sesi di muka (sesi masa depan tidak menjatuhkan %) dan otomatis menyesuaikan saat dosen menambah sesi baru',
    (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final sessions = <AttendanceSessionWithCourse>[
        // 9 sesi lampau hadir + 1 sesi lampau absen = 9/10 (90%).
        for (var i = 0; i < 9; i++)
          AttendanceSessionWithCourse(
            course: courseAudit,
            session: AttendanceSession(
              id: 'past-p-$i',
              siteId: site.id,
              courseId: courseAudit.id,
              cmid: '902',
              startAt: nowMs - (10 - i) * 86400000,
              endAt: nowMs - (10 - i) * 86400000 + 3600000,
              description: 'Pertemuan ${i + 1}',
              statusText: 'Present (2/2)',
            ),
          ),
        AttendanceSessionWithCourse(
          course: courseAudit,
          session: AttendanceSession(
            id: 'past-abs',
            siteId: site.id,
            courseId: courseAudit.id,
            cmid: '902',
            startAt: nowMs - 86400000,
            endAt: nowMs - 82800000,
            description: 'Pertemuan 10',
            statusText: 'Absent',
          ),
        ),
        // 6 sesi masa depan (pertemuan 11-16) belum berlangsung -> tidak menurunkan 90%.
        for (var i = 0; i < 6; i++)
          AttendanceSessionWithCourse(
            course: courseAudit,
            session: AttendanceSession(
              id: 'future-$i',
              siteId: site.id,
              courseId: courseAudit.id,
              cmid: '902',
              startAt: nowMs + (i + 1) * 7 * 86400000,
              endAt: nowMs + (i + 1) * 7 * 86400000 + 3600000,
              description: 'Pertemuan ${11 + i}',
              statusText: '?',
            ),
          ),
      ];

      final repo = _MutableAcademicRepo(
        courses: [courseAudit],
        sessions: sessions,
        schedules: const <AttendanceScheduleWithCourse>[],
        tasks: const <CourseTaskWithCourse>[],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVaultService()),
            academicRepositoryProvider.overrideWithValue(repo),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Dito',
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Scaffold(body: AttendanceHubScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Donut global menghitung 9/10 = 90% (bukan 9/16 = 56%).
      expect(find.text('90%'), findsAtLeastNWidgets(1));
      expect(find.text('9 sesi'), findsOneWidget);
      expect(find.text('1 sesi'), findsOneWidget);
      expect(find.textContaining('6 sesi terjadwal ke depan'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('9/10 sesi hadir · +6 terjadwal'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('9/10 sesi hadir · +6 terjadwal'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
