import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/power_telemetry.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/spada_user_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_inbox_repository.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/notification_rule_repository.dart';
import 'package:webvault/data/repositories/power_telemetry_repository.dart';
import 'package:webvault/data/repositories/session_log_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/http_form_reauth_runner.dart';
import 'package:webvault/engine/background/keep_alive_worker.dart';
import 'package:webvault/engine/moodle/spada_profile_service.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/data/models/notification_rule.dart';
import 'package:webvault/data/models/web_notification_payload.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/engine/webview/cookie_sync_manager.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/browser_session_provider.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/app_shell.dart';
import 'package:webvault/presentation/screens/attendance_hub_screen.dart';
import 'package:webvault/presentation/screens/browser_screen.dart';
import 'package:webvault/presentation/screens/course_detail_screen.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';
import 'package:webvault/presentation/screens/profile_screen.dart';
import 'package:webvault/presentation/widgets/course_banner_card.dart';
import 'package:webvault/presentation/widgets/spada_auth_dialogs.dart';
import 'package:webvault/presentation/widgets/spada_portal_banner_card.dart';
import 'package:webvault/presentation/widgets/spada_sync_dialog.dart';

class _StubServiceStatus extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState(
        notificationGranted: true,
        batteryOptimizationIgnored: true,
        exactAlarmGranted: true,
      );

  @override
  Future<void> refresh() async {}

  @override
  Future<void> reloadSitesIfRunning() async {}
}

class _StubSiteList extends SiteListNotifier {
  _StubSiteList(this.site);
  final SiteProfile site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[site];

  @override
  Future<void> refresh() async {}
}

class _BrutalSiteRepo extends SiteRepository {
  _BrutalSiteRepo(this._site, this._items)
      : super(AppDatabase(), SecureVaultService());

  SiteProfile _site;
  final List<SiteCredentials> _items;
  String? defaultUser = '124240083';
  Map<String, dynamic>? meta = <String, dynamic>{'manualLogout': true};

  @override
  Future<SiteProfile?> getById(String id) async =>
      id == _site.id ? _site : null;

  @override
  Future<List<SiteProfile>> getAll() async => <SiteProfile>[_site];

  @override
  Future<SavedCredentialsBook> readCredentialsBook(String siteId) async =>
      SavedCredentialsBook(
        items: List<SiteCredentials>.unmodifiable(_items),
        defaultUsername: defaultUser,
      );

  @override
  Future<SiteCredentials?> readCredentials(String siteId) async =>
      _items.firstOrNull;

  @override
  Future<SavedCredentialsBook> setDefaultCredential(
    String siteId,
    String username,
  ) async {
    defaultUser = username;
    return readCredentialsBook(siteId);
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
  Future<void> attachDisplayNameToCredential(
    String siteId,
    String username,
    String displayName,
  ) async {}

  @override
  Future<void> updateAuthStatus(String siteId, AuthStatus status) async {
    _site = _site.copyWith(authStatus: status);
  }

  @override
  Future<void> clearCookies(String siteId) async {}

  @override
  Future<void> clearSessionMeta(String siteId) async {
    meta = null;
  }
}

class _SpyProfileService extends SpadaProfileService {
  _SpyProfileService(SiteRepository sites)
      : super(
          sites: sites,
          keepAlive: KeepAliveWorker(sites),
          reauthRunner: HttpFormReauthRunner(
            sites: sites,
            circuitBreaker: CircuitBreaker(),
          ),
        );

  int refreshCalls = 0;

  @override
  Future<ProfileRefreshOutcome> refreshSessionAndProfile(
    SiteProfile site, {
    bool waitForProfile = false,
  }) async {
    refreshCalls++;
    return const ProfileRefreshOutcome(sessionActive: true);
  }

  @override
  Future<SpadaUserProfile?> fetchProfile(
    SiteProfile site, {
    bool allowReauth = true,
  }) async =>
      null;
}

class _HungThenOkReauthRunner extends HttpFormReauthRunner {
  _HungThenOkReauthRunner({
    required SiteRepository sites,
  })  : _repo = sites,
        super(sites: sites, circuitBreaker: CircuitBreaker());

  final SiteRepository _repo;
  int calls = 0;
  final List<CancelToken?> tokens = <CancelToken?>[];
  final Completer<void> firstAttemptGate = Completer<void>();

  @override
  Future<HttpFormReauthResult> reauthenticate(
    SiteProfile site, {
    CancelToken? cancelToken,
  }) async {
    calls++;
    tokens.add(cancelToken);
    if (calls == 1) {
      cancelToken?.whenCancel.then((_) {
        if (!firstAttemptGate.isCompleted) firstAttemptGate.complete();
      });
      await firstAttemptGate.future;
      return const HttpFormReauthResult(
        status: HttpFormReauthStatus.failed,
        message: 'Proses login dibatalkan.',
      );
    }
    await _repo.saveSessionMeta(site.id, <String, dynamic>{
      'username': '124240083',
      'displayName': 'Dito Mahasiswa',
      'manualLogout': false,
    });
    return const HttpFormReauthResult(
      status: HttpFormReauthStatus.success,
      message: 'OK',
    );
  }
}

class _SpySyncService implements SpadaSyncService {
  int syncCalls = 0;
  int courseDemandCalls = 0;

  @override
  Future<SpadaSyncOutcome> syncSite(
    SiteProfile site, {
    bool forceFullScan = true,
    Duration fullScanMinAge = const Duration(minutes: 60),
    bool includePastSemesters = false,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    syncCalls++;
    return const SpadaSyncOutcome(ok: true, courseCount: 11);
  }

  @override
  Future<({bool authExpired, String? errorMessage, bool ok})>
      syncCourseOnDemand(
    SiteProfile site,
    String courseId,
  ) async {
    courseDemandCalls++;
    return (ok: true, authExpired: false, errorMessage: null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopVault implements SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig(
        termsAccepted: true,
        preLoginTutorialDone: true,
        postLoginTutorialDone: true,
      );

  @override
  void invalidateSiteCache(String siteId) {}

  @override
  Future<void> deleteWebViewSyncAt(String siteId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopAcademicRepo extends AcademicRepository {
  _NoopAcademicRepo() : super(AppDatabase());

  @override
  Future<void> clearAllAcademicDataForSite(String siteId) async {}

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      const <SiteCourse>[];
}

class _NoopPowerRepo implements PowerTelemetryRepository {
  @override
  Future<void> recordWorkEvent({
    required PowerWorkType type,
    int httpReqs = 0,
    int rxBytes = 0,
    int txBytes = 0,
    int workMs = 0,
    bool onMobileData = false,
    bool countNetworkEvent = true,
    int heartbeatMs = 0,
    String batteryMode = 'saver',
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubCookieSync implements CookieSyncManager {
  @override
  Future<CookieSyncResult> restoreToWebView(SiteProfile site) async =>
      CookieSyncResult.upToDate;

  @override
  Future<CookieSyncResult> syncFromWebView(
    SiteProfile site, {
    dynamic controller,
  }) async =>
      CookieSyncResult.upToDate;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopLogRepo implements NotificationLogRepository {
  @override
  Future<int> clearForSite(String siteId) async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopInboxRepo implements NotificationInboxRepository {
  @override
  Future<int> clearForSite(String siteId) async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopRuleRepo implements NotificationRuleRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopSessionLogRepo implements SessionLogRepository {
  @override
  Future<int> clear(String siteId) async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SpyLocalNotificationService extends LocalNotificationService {
  final List<String> manualAlerts = <String>[];
  final List<String> cancelledManualIds = <String>[];

  @override
  Future<void> showManualActionRequired({
    required String siteId,
    required String siteName,
    String? reason,
    String? targetUrl,
  }) async {
    manualAlerts.add('$siteId:$reason');
  }

  @override
  Future<void> cancelManualActionRequired(String siteId) async {
    cancelledManualIds.add(siteId);
  }

  @override
  Future<void> showSyncProgressNotification({
    required String siteId,
    required String title,
    required String body,
    required int progressPercent,
  }) async {}

  @override
  Future<void> dismissSyncProgressNotification() async {}

  @override
  Future<void> cancelAllNotifications() async {}

  @override
  Future<void> dispatchNotification({
    required WebNotificationPayload payload,
    NotificationRule? rule,
    String? siteName,
  }) async {}
}

void main() {
  setUp(SpadaSyncSessionManager.resetForTest);
  tearDown(SpadaSyncSessionManager.resetForTest);

  final site = SpadaPreset.createProfile(id: 'spada-brutal');
  final now = DateTime.now().millisecondsSinceEpoch;
  final course = SiteCourse(
    id: '${site.id}:101',
    siteId: site.id,
    remoteCourseId: 101,
    shortname: '261SI-A',
    fullname: 'Audit TI SI-A (20261)',
    semesterCode: '20261',
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=101',
    baselineSyncedAt: now,
  );
  final task = CourseTaskWithCourse(
    course: course,
    pendingCountInCourse: 1,
    item: CourseItem(
      id: 'task-1',
      siteId: site.id,
      courseId: course.id,
      remoteCmid: '5001',
      moduleType: 'assign',
      category: CourseItemCategory.task,
      title: 'Worksheet 2 Audit TI',
      canToggleCompletion: true,
      dueAt: now + const Duration(hours: 4).inMilliseconds,
      firstSeenAt: now - 3600000,
      updatedAt: now,
    ),
  );
  final summary = CourseSummary(
    course: course,
    totalTasks: 1,
    pendingTasks: 1,
    materialCount: 2,
    scheduleCount: 1,
    nextDueAt: task.item.dueAt,
    nextDueTitle: task.item.title,
  );
  final openAtt = AttendanceSessionWithCourse(
    course: course,
    session: AttendanceSession(
      id: 'att-open',
      siteId: site.id,
      courseId: course.id,
      cmid: '888',
      startAt: now - 600000,
      endAt: now + 600000,
      description: 'Pertemuan Live',
      canSubmitNow: true,
      submitUrl: 'https://spada.upnyk.ac.id/mod/attendance/attendance.php?sessid=1',
    ),
  );
  final schedule = AttendanceScheduleWithCourse(
    course: course,
    schedule: AttendanceSchedule(
      id: 'sched-1',
      siteId: site.id,
      courseId: course.id,
      weekday: DateTime.monday,
      startMinute: 8 * 60,
      endMinute: 9 * 60,
      leadMinutes: 5,
    ),
  );

  Future<void> expectGateAndDismiss(WidgetTester tester) async {
    expect(find.text('SPADA Belum Aktif'), findsOneWidget);
    expect(find.text('Silakan login terlebih dahulu'), findsOneWidget);
    await tester.tap(find.byType(MinimalDialogCloseButton));
    await tester.pumpAndSettle();
    expect(find.text('SPADA Belum Aktif'), findsNothing);
  }

  testWidgets(
    'BRUTAL DOOR MATRIX: seluruh jalan masuk (Home, Matkul, Detail, Deadline, Presensi, Profil pull-to-refresh) menutup celah saat logout',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final repo = _BrutalSiteRepo(
        site,
        const <SiteCredentials>[
          SiteCredentials(
            username: '124240083',
            password: r'$nanDitok555',
            displayName: 'Dito',
            updatedAt: 1000,
          ),
        ],
      );
      final spyProfile = _SpyProfileService(repo);
      final spySync = _SpySyncService();
      final loggedOutSnapshot = SpadaAccountSnapshot(
        site: site,
        isLoggedIn: false,
        hasSavedCredentials: true,
        username: '124240083',
      );

      List<dynamic> sharedOverrides() => [
            powerSnapshotLifecycleProvider.overrideWithValue(null),
            serviceStatusProvider.overrideWith(_StubServiceStatus.new),
            siteListProvider.overrideWith(() => _StubSiteList(site)),
            siteRepositoryProvider.overrideWithValue(repo),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            academicRepositoryProvider.overrideWithValue(_NoopAcademicRepo()),
            powerTelemetryRepositoryProvider.overrideWithValue(_NoopPowerRepo()),
            spadaProfileServiceProvider.overrideWithValue(spyProfile),
            spadaSyncServiceProvider.overrideWithValue(spySync),
            spadaSiteProvider.overrideWith((ref) async => site),
            spadaAccountProvider.overrideWith((ref) async => loggedOutSnapshot),
            appSecurityConfigProvider.overrideWith(
              (ref) async => const AppSecurityConfig(
                termsAccepted: true,
                preLoginTutorialDone: true,
                postLoginTutorialDone: true,
              ),
            ),
            courseSummariesProvider
                .overrideWith((ref, arg) async => <CourseSummary>[summary]),
            siteTasksProvider
                .overrideWith((ref, arg) async => <CourseTaskWithCourse>[task]),
            siteSchedulesProvider.overrideWith(
              (ref, id) async => <AttendanceScheduleWithCourse>[schedule],
            ),
            siteAttendanceSessionsProvider.overrideWith(
              (ref, id) async => <AttendanceSessionWithCourse>[openAtt],
            ),
            courseDetailProvider(course.id).overrideWith(
              (ref) async => CourseDetailData(
                course: course,
                items: <CourseItem>[task.item],
                sessions: <AttendanceSession>[openAtt.session],
                schedules: <AttendanceSchedule>[schedule.schedule],
              ),
            ),
            powerReport24hProvider.overrideWith(
              (ref) async => const PowerReport24h(
                observedHours: 1,
                totalEstimatedMah: 1,
                estimatedBatteryPct: 0.1,
                batteryCapacityMah: 5000,
                capacityIsMeasured: true,
                projected24hMah: 10,
                projected24hPct: 0.2,
                cpuMah: 0.2,
                radioMah: 0.4,
                wakeLockFloorMah: 0,
                keepAliveReqs: 0,
                restPollReqs: 0,
                academicSyncCycles: 0,
                academicHttpReqs: 0,
                reminderEvals: 0,
                reauthReqs: 0,
                watchdogActiveHours: 0,
                wifiEvents: 0,
                mobileEvents: 0,
                effectiveCpuMs: 0,
                kernelDeltaCpuMs: 0,
                appRxBytes: 0,
                appTxBytes: 0,
                kernelDeltaRxBytes: 0,
                kernelDeltaTxBytes: 0,
                deviceDischargePct: 0,
                deviceDischargeMah: 0,
                observedDischargeHours: 1,
                hourlySeries: <HourlyPowerPoint>[],
                liveSnapshot: null,
              ),
            ),
          ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: sharedOverrides().cast(),
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const AppShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Door 1: Home -> Portal Website banner card
      await tester.tap(find.byType(SpadaPortalBannerCard));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      // Door 2: Home -> Tombol "Lihat" Deadline Prioritas
      await tester.tap(find.text('Lihat'));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      // Door 3: Home -> Tap & Long-press kartu Deadline Prioritas
      await tester.tap(find.text('Worksheet 2 Audit TI'));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);
      await tester.longPress(find.text('Worksheet 2 Audit TI'));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      // Door 4: Home -> Course banner card
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -350));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CourseBannerCard).first);
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      // Door 5: Presensi -> Isi Presensi Sekarang + Pull-to-refresh
      await tester.tap(find.text('Presensi').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Isi Presensi Sekarang'));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      final attScroll = find.descendant(
        of: find.byType(AttendanceHubScreen),
        matching: find.byType(Scrollable),
      );
      await tester.drag(attScroll.first, const Offset(0, 180));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      // Door 6: Profil -> Pull-to-refresh saat logout + hasSavedCredentials=true TIDAK BOLEH bocor auto-login!
      await tester.tap(find.text('Login').last);
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(Scrollable).last,
        const Offset(0, 180),
      );
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);
      expect(spyProfile.refreshCalls, 0);
      expect(spySync.syncCalls, 0);

      // Door 7: CoursesScreen (Deadline Prioritas) dengan state logout -> tap, long-press, refresh terkunci ke dialog
      await tester.pumpWidget(
        ProviderScope(
          overrides: sharedOverrides().cast(),
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: CoursesScreen(site: site),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Worksheet 2 Audit TI'));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      await tester.longPress(find.text('Worksheet 2 Audit TI'));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      await tester.drag(find.byType(Scrollable).first, const Offset(0, 180));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);
      expect(spySync.syncCalls, 0);

      // Door 8: CourseDetailScreen dengan state logout -> sync, Nilai, Partisipan, Forum terkunci ke dialog
      await tester.pumpWidget(
        ProviderScope(
          overrides: sharedOverrides().cast(),
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: CourseDetailScreen(site: site, courseId: course.id),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(spySync.courseDemandCalls, 0);

      await tester.tap(find.byTooltip('Muat materi & tugas matkul ini'));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      await tester.tap(find.byKey(const ValueKey<String>('course_detail_grades_btn')));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      await tester.tap(find.byKey(const ValueKey<String>('course_detail_participants_btn')));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);

      await tester.tap(find.byKey(const ValueKey<String>('course_detail_forum_btn')));
      await tester.pumpAndSettle();
      await expectGateAndDismiss(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Cancel login auto-reauth yang macet langsung membebaskan state agar retry kedua langsung sukses',
    (tester) async {
      final repo = _BrutalSiteRepo(
        site,
        const <SiteCredentials>[
          SiteCredentials(
            username: '124240083',
            password: r'$nanDitok555',
            updatedAt: 1000,
          ),
        ],
      );
      final runner = _HungThenOkReauthRunner(sites: repo);
      final spySync = _SpySyncService();
      final spyNotifs = _SpyLocalNotificationService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            spadaAutoLoginRunnerProvider.overrideWithValue(runner),
            spadaSyncServiceProvider.overrideWithValue(spySync),
            serviceStatusProvider.overrideWith(_StubServiceStatus.new),
            siteListProvider.overrideWith(() => _StubSiteList(site)),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            powerTelemetryRepositoryProvider.overrideWithValue(_NoopPowerRepo()),
            academicRepositoryProvider.overrideWithValue(_NoopAcademicRepo()),
            notificationLogRepositoryProvider.overrideWithValue(_NoopLogRepo()),
            notificationInboxRepositoryProvider
                .overrideWithValue(_NoopInboxRepo()),
            sessionLogRepositoryProvider
                .overrideWithValue(_NoopSessionLogRepo()),
            localNotificationServiceProvider.overrideWithValue(spyNotifs),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => startSpadaLoginFlow(
                      context: context,
                      ref: ref,
                      site: site,
                    ),
                    child: const Text('Buka Login'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      // Percobaan ke-1: dialog Lanjut -> stuck menunggu jaringan -> tekan Tutup (X).
      await tester.tap(find.text('Buka Login'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lanjut'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(SpadaSyncSessionManager.hasActiveSync, isTrue);
      expect(find.byType(MinimalDialogCloseButton), findsOneWidget);

      await tester.tap(find.byType(MinimalDialogCloseButton));
      await tester.pumpAndSettle();

      // Harus langsung bersih & membatalkan CancelToken tanpa menunggu hang selesai!
      expect(runner.tokens.single?.isCancelled, isTrue);
      expect(SpadaSyncSessionManager.hasActiveSync, isFalse);

      // Percobaan ke-2 segera setelah batal: tidak macet di modal mati, langsung selesai sukses!
      await tester.tap(find.text('Buka Login'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lanjut'));
      await tester.pumpAndSettle();

      expect(runner.calls, 2);
      expect(spySync.syncCalls, 1);
      expect(spyNotifs.manualAlerts, isEmpty);
      expect(find.text('11'), findsOneWidget);
      expect(find.text('Mata Kuliah'), findsOneWidget);
    },
  );

  testWidgets(
    'BrowserScreen saat idle/auth gagal tidak menyalakan notifikasi mendesak OS',
    (tester) async {
      final repo = _BrutalSiteRepo(site, const <SiteCredentials>[]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            cookieSyncManagerProvider.overrideWithValue(_StubCookieSync()),
            notificationLogRepositoryProvider.overrideWithValue(_NoopLogRepo()),
            notificationInboxRepositoryProvider.overrideWithValue(_NoopInboxRepo()),
            notificationRuleRepositoryProvider.overrideWithValue(_NoopRuleRepo()),
            sessionLogRepositoryProvider.overrideWithValue(_NoopSessionLogRepo()),
            secureVaultProvider.overrideWithValue(_NoopVault()),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: BrowserScreen(
              site: site,
              breaker: CircuitBreaker(),
              webContentBuilder: (_) => const Center(child: Text('Web Ready')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Web Ready'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen saat SUDAH login lalu pull-to-refresh menembak keep-alive & menampilkan galat jaringan (bukan SPADA Belum Aktif) saat offline',
    (tester) async {
      final activeSite = site.copyWith(authStatus: AuthStatus.active);
      final repo = _BrutalSiteRepo(
        activeSite,
        const <SiteCredentials>[
          SiteCredentials(
            username: '124240083',
            password: r'$nanDitok555',
            displayName: 'Dito',
            updatedAt: 1000,
          ),
        ],
      )..meta = <String, dynamic>{'manualLogout': false};

      final offlineProfile = _OfflineErrorProfileService(repo);
      final loggedInSnapshot = SpadaAccountSnapshot(
        site: activeSite,
        isLoggedIn: true,
        hasSavedCredentials: true,
        username: '124240083',
        displayName: 'Dito',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            powerSnapshotLifecycleProvider.overrideWithValue(null),
            serviceStatusProvider.overrideWith(_StubServiceStatus.new),
            siteListProvider.overrideWith(() => _StubSiteList(activeSite)),
            siteRepositoryProvider.overrideWithValue(repo),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            academicRepositoryProvider.overrideWithValue(_NoopAcademicRepo()),
            powerTelemetryRepositoryProvider.overrideWithValue(_NoopPowerRepo()),
            spadaProfileServiceProvider.overrideWithValue(offlineProfile),
            spadaSyncServiceProvider.overrideWithValue(_SpySyncService()),
            spadaSiteProvider.overrideWith((ref) async => activeSite),
            spadaAccountProvider.overrideWith((ref) async => loggedInSnapshot),
            localNotificationServiceProvider
                .overrideWithValue(_SpyLocalNotificationService()),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Scaffold(body: ProfileScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView), const Offset(0, 180));
      await tester.pumpAndSettle();

      expect(offlineProfile.calls, 1);
      expect(find.text('Sinkronisasi Gagal'), findsOneWidget);
      expect(find.text('Gagal menghubungi server SPADA.'), findsOneWidget);
      expect(find.text('SPADA Belum Aktif'), findsNothing);
    },
  );
}

class _OfflineErrorProfileService extends SpadaProfileService {
  _OfflineErrorProfileService(SiteRepository sites)
      : super(
          sites: sites,
          keepAlive: KeepAliveWorker(sites),
          reauthRunner: HttpFormReauthRunner(
            sites: sites,
            circuitBreaker: CircuitBreaker(),
          ),
        );

  int calls = 0;

  @override
  Future<ProfileRefreshOutcome> refreshSessionAndProfile(
    SiteProfile site, {
    bool waitForProfile = false,
  }) async {
    calls++;
    return const ProfileRefreshOutcome(
      sessionActive: false,
      isNetworkError: true,
      message: 'Gagal menghubungi server SPADA.',
    );
  }
}
