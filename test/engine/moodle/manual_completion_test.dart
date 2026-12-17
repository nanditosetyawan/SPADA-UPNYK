import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/notification_rule_repository.dart';
import 'package:webvault/data/repositories/session_log_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/moodle/academic_reminder_evaluator.dart';
import 'package:webvault/engine/moodle/spada_parser.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/engine/notifications/notification_router.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/course_detail_screen.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/priority_deadline_card.dart';
import 'package:webvault/presentation/widgets/task_manual_done_button.dart';

class _MemVault extends SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig();
}

class _FakeSiteRepo extends SiteRepository {
  _FakeSiteRepo(this._meta) : super(AppDatabase(), _MemVault());

  Map<String, dynamic> _meta;

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async =>
      Map<String, dynamic>.from(_meta);

  @override
  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> meta) async {
    _meta = Map<String, dynamic>.from(meta);
  }

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async =>
      const SyncedCookieSet(
        domain: 'spada.upnyk.ac.id',
        cookies: <SyncedCookie>[
          SyncedCookie(
            name: 'MoodleSession',
            value: 'sess123',
            domain: 'spada.upnyk.ac.id',
            path: '/',
            isSecure: true,
          ),
        ],
        syncedAt: 1700000000000,
      );
}

class _InMemoryAcademicRepo extends AcademicRepository {
  _InMemoryAcademicRepo(this.course, this.items) : super(AppDatabase());

  final SiteCourse course;
  final List<CourseItem> items;

  @override
  Future<SiteCourse?> getCourseById(String courseId) async =>
      courseId == course.id ? course : null;

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = false,
  }) async =>
      <SiteCourse>[course];

  @override
  Future<List<CourseItem>> getItemsByCourse(String courseId) async =>
      List<CourseItem>.of(items);

  @override
  Future<List<AttendanceSchedule>> getSchedulesByCourse(
    String courseId,
  ) async =>
      const <AttendanceSchedule>[];

  @override
  Future<void> setItemManualCompleted(
    String itemId, {
    required bool completed,
    required int nowMs,
  }) async {
    final idx = items.indexWhere((it) => it.id == itemId);
    if (idx >= 0) {
      // Strictly preserves isSubmitted & submissionStatus!
      items[idx] = items[idx].copyWith(
        manualCompleted: completed,
        canToggleCompletion: true,
        updatedAt: nowMs,
      );
    }
  }
}

class _NoopEvaluator extends AcademicReminderEvaluator {
  _NoopEvaluator(AcademicRepository repo)
      : super(
          academicRepo: repo,
          notificationService: LocalNotificationService(),
          sessionLogs: SessionLogRepository(AppDatabase()),
        );

  int evalCalls = 0;

  @override
  Future<int> evaluateSite(SiteProfile site) async {
    evalCalls++;
    return 0;
  }
}

class _SpyAdapter implements HttpClientAdapter {
  final List<({Uri uri, String method, String body})> requests =
      <({Uri uri, String method, String body})>[];
  bool failNextWithInvalidSesskey = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bodyStr = options.data?.toString() ?? '';
    requests.add((uri: options.uri, method: options.method, body: bodyStr));

    if (options.uri.path.endsWith('/my/')) {
      return ResponseBody.fromString(
        '<html><script>M.cfg={"sesskey":"freshKey99"};</script></html>',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/html'],
        },
      );
    }

    if (failNextWithInvalidSesskey) {
      failNextWithInvalidSesskey = false;
      return ResponseBody.fromString(
        jsonEncode([
          {
            'error': true,
            'exception': {
              'errorcode': 'invalidsesskey',
              'message': 'Invalid sesskey',
            },
          }
        ]),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }

    return ResponseBody.fromString(
      jsonEncode([
        {
          'error': false,
          'data': {'status': true, 'warnings': []},
        }
      ]),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _SpySyncService implements SpadaSyncService {
  _SpySyncService(this.onToggle);

  final Future<({bool ok, bool authExpired, String? errorMessage})> Function(
    CourseItem item,
    bool completed,
  ) onToggle;

  @override
  Future<({bool ok, bool authExpired, String? errorMessage})>
      toggleTaskManualCompletion(
    SiteProfile site,
    CourseItem item, {
    required bool completed,
  }) =>
          onToggle(item, completed);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  final site = SpadaPreset.createProfile(
    id: 'site-spada-done-test',
    nowMs: nowMs,
  ).copyWith(authStatus: AuthStatus.active);

  final course = SiteCourse(
    id: 'course-mhp',
    siteId: site.id,
    remoteCourseId: 53007,
    shortname: 'SI-MHP',
    fullname: 'Manajemen Hubungan Pelanggan SI-D (20261)',
    semesterCode: '20261',
    isCurrentSemester: true,
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=53007',
    baselineSyncedAt: nowMs,
  );

  test(
    'SpadaParser.parseCourseViewHtml reads manual:undo (Done) vs manual:mark-done cleanly without touching isSubmitted',
    () {
      const html = '''
      <ul class="topics">
        <li class="section main">
          <span class="sectionname">Pertemuan 1</span>
          <ul class="section img-text">
            <li class="activity assign modtype_assign hasinfo" id="module-829132">
              <a class="aalink" href="https://spada.upnyk.ac.id/mod/assign/view.php?id=829132">
                <span class="instancename">Worksheet 1(Tugas Kelompok)<span class="accesshide"> Assignment</span></span>
              </a>
              <button data-action="toggle-manual-completion" data-toggletype="manual:undo" data-cmid="829132">Done</button>
            </li>
            <li class="activity assign modtype_assign hasinfo" id="module-829153">
              <a class="aalink" href="https://spada.upnyk.ac.id/mod/assign/view.php?id=829153">
                <span class="instancename">Worksheet 2 (Tugas Kelompok)<span class="accesshide"> Assignment</span></span>
              </a>
              <button data-action="toggle-manual-completion" data-toggletype="manual:mark-done" data-cmid="829153">Tandai selesai</button>
            </li>
          </ul>
        </li>
      </ul>
      ''';

      final parsed = SpadaParser.parseCourseViewHtml(
        course,
        html,
        baseUrl: site.baseUrl,
        nowMs: nowMs,
      );
      expect(parsed.items.length, 2);

      final w1 = parsed.items.firstWhere((e) => e.remoteCmid == '829132');
      expect(w1.canToggleCompletion, isTrue);
      expect(w1.manualCompleted, isTrue);
      expect(w1.isSubmitted, isFalse);
      expect(w1.isCompleted, isTrue);
      expect(w1.isMarkedDoneOnly, isTrue);

      final w2 = parsed.items.firstWhere((e) => e.remoteCmid == '829153');
      expect(w2.canToggleCompletion, isTrue);
      expect(w2.manualCompleted, isFalse);
      expect(w2.isSubmitted, isFalse);
      expect(w2.isCompleted, isFalse);
    },
  );

  test(
    'toggleTaskManualCompletion calls ONLY core_completion_update_activity_completion_status_manually, recovers stale sesskey, and NEVER modifies submission',
    () async {
      final groupTask = CourseItem(
        id: CourseItem.makeId(site.id, '829153'),
        siteId: site.id,
        courseId: course.id,
        remoteCmid: '829153',
        moduleType: 'assign',
        category: CourseItemCategory.task,
        title: 'Worksheet 2 (Tugas Kelompok)',
        itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=829153',
        dueAt: nowMs - 3600000,
        isSubmitted: false,
        submissionStatus: 'Belum dikumpulkan',
        manualCompleted: false,
        canToggleCompletion: true,
        firstSeenAt: nowMs,
        updatedAt: nowMs,
      );

      final academicRepo = _InMemoryAcademicRepo(course, [groupTask]);
      final evaluator = _NoopEvaluator(academicRepo);
      final adapter = _SpyAdapter()..failNextWithInvalidSesskey = true;
      final dio = Dio()..httpClientAdapter = adapter;
      final siteRepo = _FakeSiteRepo({'sesskey': 'oldKey'});

      final sync = SpadaSyncService(
        sites: siteRepo,
        academicRepo: academicRepo,
        router: NotificationRouter(
          notificationLogs: NotificationLogRepository(AppDatabase()),
          rules: NotificationRuleRepository(AppDatabase()),
          dispatcher: LocalNotificationService(),
        ),
        evaluator: evaluator,
        dio: dio,
        clock: () => nowMs,
      );

      // 1. Mark as done (completed = true) with stale sesskey auto-recovery.
      final resDone = await sync.toggleTaskManualCompletion(
        site,
        groupTask,
        completed: true,
      );
      expect(resDone.ok, isTrue);
      expect(academicRepo.items.first.manualCompleted, isTrue);
      expect(academicRepo.items.first.isSubmitted, isFalse);
      expect(academicRepo.items.first.submissionStatus, 'Belum dikumpulkan');
      expect(evaluator.evalCalls, 1);

      // 2. Undo (completed = false) — must NEVER cancel or alter submission.
      final resUndo = await sync.toggleTaskManualCompletion(
        site,
        academicRepo.items.first,
        completed: false,
      );
      expect(resUndo.ok, isTrue);
      expect(academicRepo.items.first.manualCompleted, isFalse);
      expect(academicRepo.items.first.isSubmitted, isFalse);
      expect(academicRepo.items.first.submissionStatus, 'Belum dikumpulkan');

      // Assert ZERO mod_assign / submission write endpoints were ever touched.
      final postReqs =
          adapter.requests.where((r) => r.method.toUpperCase() == 'POST');
      expect(postReqs, isNotEmpty);
      for (final r in postReqs) {
        expect(r.uri.path, '/lib/ajax/service.php');
        expect(
          r.uri.queryParameters['info'],
          'core_completion_update_activity_completion_status_manually',
        );
        expect(r.uri.toString(), isNot(contains('mod/assign')));
        expect(r.body, isNot(contains('removesubmission')));
        expect(r.body, isNot(contains('editsubmission')));
      }
    },
  );

  test('canShowManualDoneToggle strictly excludes submitted tasks and materials',
      () {
    final submittedAssign = CourseItem(
      id: 'i1',
      siteId: site.id,
      courseId: course.id,
      remoteCmid: '839934',
      moduleType: 'assign',
      category: CourseItemCategory.task,
      title: 'PRESENTASI TAHAP 2',
      itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=839934',
      isSubmitted: true,
      submissionStatus: 'Submitted for grading',
      manualCompleted: true,
      canToggleCompletion: true,
      firstSeenAt: nowMs,
      updatedAt: nowMs,
    );
    final materialPdf = CourseItem(
      id: 'i2',
      siteId: site.id,
      courseId: course.id,
      remoteCmid: '800001',
      moduleType: 'resource',
      category: CourseItemCategory.material,
      title: 'Slide Pertemuan 1',
      itemUrl: 'https://spada.upnyk.ac.id/mod/resource/view.php?id=800001',
      manualCompleted: false,
      canToggleCompletion: true,
      firstSeenAt: nowMs,
      updatedAt: nowMs,
    );
    final unsubmittedGroup = CourseItem(
      id: 'i3',
      siteId: site.id,
      courseId: course.id,
      remoteCmid: '829153',
      moduleType: 'assign',
      category: CourseItemCategory.task,
      title: 'Worksheet 2 (Tugas Kelompok)',
      itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=829153',
      isSubmitted: false,
      manualCompleted: false,
      canToggleCompletion: true,
      firstSeenAt: nowMs,
      updatedAt: nowMs,
    );

    expect(canShowManualDoneToggle(submittedAssign), isFalse);
    expect(canShowManualDoneToggle(materialPdf), isFalse);
    expect(canShowManualDoneToggle(unsubmittedGroup), isTrue);
  });

  testWidgets(
    'HomeScreen PriorityDeadlineCard & CoursesScreen Deadline tab use long-press blur spotlight without physical buttons on narrow 300dp screen',
    (tester) async {
      tester.view.physicalSize = const Size(300, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var task = CourseItem(
        id: CourseItem.makeId(site.id, '829153'),
        siteId: site.id,
        courseId: course.id,
        remoteCmid: '829153',
        moduleType: 'assign',
        category: CourseItemCategory.task,
        title: 'Worksheet 2 (Tugas Kelompok)',
        itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=829153',
        dueAt: nowMs - 3600000,
        isSubmitted: false,
        manualCompleted: false,
        canToggleCompletion: true,
        firstSeenAt: nowMs,
        updatedAt: nowMs,
      );
      final submittedTask = CourseItem(
        id: CourseItem.makeId(site.id, '839934'),
        siteId: site.id,
        courseId: course.id,
        remoteCmid: '839934',
        moduleType: 'assign',
        category: CourseItemCategory.task,
        title: 'PRESENTASI TAHAP 2',
        itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=839934',
        dueAt: nowMs + 86400000,
        isSubmitted: true,
        submissionStatus: 'Submitted for grading',
        manualCompleted: true,
        canToggleCompletion: true,
        firstSeenAt: nowMs,
        updatedAt: nowMs,
      );
      final toggles = <bool>[];
      final spySync = _SpySyncService((it, completed) async {
        toggles.add(completed);
        task = task.copyWith(manualCompleted: completed);
        return (ok: true, authExpired: false, errorMessage: null);
      });

      final repo = _InMemoryAcademicRepo(course, [task, submittedTask]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVault()),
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
            courseSummariesProvider((siteId: site.id, currentOnly: true))
                .overrideWith(
              (ref) async => [
                CourseSummary(
                  course: course,
                  totalTasks: 2,
                  pendingTasks: task.isCompleted ? 0 : 1,
                  materialCount: 0,
                  scheduleCount: 0,
                ),
              ],
            ),
            siteTasksProvider((siteId: site.id, currentOnly: true)).overrideWith(
              (ref) async => [
                CourseTaskWithCourse(
                  course: course,
                  item: task,
                  pendingCountInCourse: task.isCompleted ? 0 : 1,
                ),
                CourseTaskWithCourse(
                  course: course,
                  item: submittedTask,
                  pendingCountInCourse: task.isCompleted ? 0 : 1,
                ),
              ],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const Scaffold(body: HomeScreen()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Pastikan TIDAK ada tombol fisik TaskManualDoneButton di Home.
      expect(find.byType(TaskManualDoneButton), findsNothing);

      final scrollable = find.byType(Scrollable).first;
      final homeCardFinder =
          find.byKey(ValueKey<String>('home_deadline_card_${task.id}'));
      await tester.scrollUntilVisible(
        homeCardFinder,
        120,
        scrollable: scrollable,
      );
      await tester.pump(const Duration(milliseconds: 350));

      // Tekan lama kartu membuka overlay blur sorotan + tombol fly Tandai selesai.
      await tester.longPress(homeCardFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final backdropFinder =
          find.byKey(const ValueKey<String>('deadline-blur-backdrop'));
      final highlightFinder =
          find.byKey(const ValueKey<String>('deadline-highlighted-card'));
      final flyActionFinder =
          find.byKey(const ValueKey<String>('deadline-fly-action-button'));
      expect(backdropFinder, findsOneWidget);
      expect(highlightFinder, findsOneWidget);
      expect(flyActionFinder, findsOneWidget);
      expect(find.text('Tandai selesai'), findsOneWidget);

      // Mengetuk kartu yang sedang disorot tidak menutup mode blur.
      await tester.tap(highlightFinder);
      await tester.pump(const Duration(milliseconds: 120));
      expect(backdropFinder, findsOneWidget);

      // Mengetuk area blur di luar kartu & tombol menutup mode blur.
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(backdropFinder, findsNothing);

      // Tekan lama lagi lalu tekan Tandai selesai.
      await tester.longPress(homeCardFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(flyActionFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(toggles, [true]);
      expect(backdropFinder, findsNothing);
      // Setelah ditandai selesai, tugas hilang dari Deadline Prioritas.
      expect(find.text('Worksheet 2 (Tugas Kelompok)'), findsNothing);
      expect(find.text('Urungkan'), findsOneWidget);

      // Buka CoursesScreen (Matkul & Tugas) langsung pada tab Deadline (index 1).
      repo.items[0] = task;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVault()),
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
            courseSummariesProvider((siteId: site.id, currentOnly: true))
                .overrideWith(
              (ref) async => [
                CourseSummary(
                  course: course,
                  totalTasks: 2,
                  pendingTasks: 0,
                  materialCount: 0,
                  scheduleCount: 0,
                ),
              ],
            ),
            siteTasksProvider((siteId: site.id, currentOnly: true)).overrideWith(
              (ref) async => [
                CourseTaskWithCourse(
                  course: course,
                  item: task,
                  pendingCountInCourse: 0,
                ),
                CourseTaskWithCourse(
                  course: course,
                  item: submittedTask,
                  pendingCountInCourse: 0,
                ),
              ],
            ),
            siteSchedulesProvider(site.id).overrideWith(
              (ref) async => const <AttendanceScheduleWithCourse>[],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CoursesScreen(site: site, initialTab: 1),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Halaman khusus Deadline Prioritas memakai PriorityDeadlineCard tanpa tab & tanpa tombol fisik.
      expect(find.text('Deadline Prioritas'), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(TaskManualDoneButton), findsNothing);
      expect(find.byType(PriorityDeadlineCard), findsNWidgets(2));
      expect(find.text('Ditandai selesai'), findsOneWidget);
      expect(find.text('Sudah dikumpulkan'), findsOneWidget);

      // Kartu selesai memakai ikon wavyCheck hijau muda kalem.
      final wavyIcons = tester.widgetList<AppSvgIcon>(
        find.byWidgetPredicate(
          (w) =>
              w is AppSvgIcon &&
              w.asset == AppIcons.wavyCheck &&
              w.color == AppColors.deadlineSuccessIcon,
        ),
      );
      expect(wavyIcons.length, 2);

      // Tekan lama pada tugas yang benar-benar sudah dikumpulkan TIDAK membuka overlay
      // dan tidak salah membuka WebView.
      final submittedCardFinder = find.byKey(
        ValueKey<String>('deadline_tab_card_${submittedTask.id}'),
      );
      expect(
        tester.widget<PriorityDeadlineCard>(submittedCardFinder).onLongPress,
        isNull,
      );
      await tester.longPress(submittedCardFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(backdropFinder, findsNothing);

      // Tekan lama pada tugas yang ditandai selesai manual membuka Batal tandai selesai.
      final manualDoneCardFinder = find.byKey(
        ValueKey<String>('deadline_tab_card_${task.id}'),
      );
      await tester.longPress(manualDoneCardFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(backdropFinder, findsOneWidget);
      expect(find.text('Batal tandai selesai'), findsOneWidget);

      await tester.tap(flyActionFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(toggles, [true, false]);
      expect(backdropFinder, findsNothing);

      // Pastikan CourseDetailScreen juga memakai kartu tugas tanpa tombol fisik
      // dengan tekan lama sorotan blur untuk Batal tandai selesai.
      repo.items[0] = task.copyWith(manualCompleted: true);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVault()),
            academicRepositoryProvider.overrideWithValue(repo),
            spadaSyncServiceProvider.overrideWithValue(spySync),
            courseDetailProvider(course.id).overrideWith(
              (ref) async => CourseDetailData(
                course: course,
                items: [repo.items[0]],
                sessions: const <AttendanceSession>[],
                schedules: const <AttendanceSchedule>[],
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CourseDetailScreen(site: site, courseId: course.id),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(TaskManualDoneButton), findsNothing);
      expect(find.text('Tugas & Kuis'), findsOneWidget);
      expect(find.textContaining('0 belum selesai'), findsNothing);
      expect(find.text('Ditandai selesai'), findsOneWidget);

      final detailCardFinder = find.byKey(
        ValueKey<String>('detail_task_card_${task.id}'),
      );
      await tester.scrollUntilVisible(
        detailCardFinder,
        140,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.longPress(detailCardFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(backdropFinder, findsOneWidget);
      expect(find.text('Batal tandai selesai'), findsOneWidget);

      await tester.tap(flyActionFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(toggles, [true, false, false]);
      expect(backdropFinder, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
