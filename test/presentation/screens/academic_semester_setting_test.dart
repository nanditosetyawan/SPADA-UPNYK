import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/security/screen_security_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/http_form_reauth_runner.dart';
import 'package:webvault/engine/background/keep_alive_worker.dart';
import 'package:webvault/engine/moodle/spada_profile_service.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/attendance_hub_screen.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/screens/profile_screen.dart';
import 'package:webvault/presentation/screens/settings_screen.dart';

class _MemVaultService extends SecureVaultService {
  _MemVaultService({AppSecurityConfig? initial})
      : _config = initial ?? const AppSecurityConfig();

  AppSecurityConfig _config;
  int saveCount = 0;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async => _config;

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig config) async {
    _config = config;
    saveCount++;
  }
}

class _StubServiceStatusNotifier extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState(
        isRunning: true,
        activeSiteCount: 1,
        notificationGranted: true,
        batteryOptimizationIgnored: true,
        exactAlarmGranted: true,
      );
}

class _FakeAcademicRepository extends AcademicRepository {
  _FakeAcademicRepository(this._courses) : super(AppDatabase());

  final List<SiteCourse> _courses;

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = false,
  }) async {
    if (!currentSemesterOnly) return List<SiteCourse>.of(_courses);
    return _courses
        .where((c) => c.isCurrentSemester)
        .toList(growable: false);
  }

  @override
  Future<List<CourseSummary>> getCourseSummaries(
    String siteId, {
    bool currentSemesterOnly = true,
    int? nowMs,
  }) async {
    final list = await getCoursesBySite(
      siteId,
      currentSemesterOnly: currentSemesterOnly,
    );
    return list
        .map(
          (c) => CourseSummary(
            course: c,
            totalTasks: 1,
            pendingTasks: 0,
            materialCount: 2,
            scheduleCount: 0,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<List<AttendanceSessionWithCourse>> getAttendanceSessionsForSite(
    String siteId, {
    bool currentSemesterOnly = true,
    bool onlyMonitored = false,
  }) async =>
      const <AttendanceSessionWithCourse>[];
}

class _SpySyncService implements SpadaSyncService {
  _SpySyncService(this.onSync, {this.onSyncWithProgress});

  final Future<SpadaSyncOutcome> Function({
    required bool forceFullScan,
    required bool includePastSemesters,
  }) onSync;

  final Future<SpadaSyncOutcome> Function({
    required bool forceFullScan,
    required bool includePastSemesters,
    void Function(SpadaSyncProgress progress)? onProgress,
  })? onSyncWithProgress;

  @override
  Future<SpadaSyncOutcome> syncSite(
    SiteProfile site, {
    bool forceFullScan = false,
    bool includePastSemesters = false,
    Duration? fullScanMinAge,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) {
    final handler = onSyncWithProgress;
    if (handler != null) {
      return handler(
        forceFullScan: forceFullScan,
        includePastSemesters: includePastSemesters,
        onProgress: onProgress,
      );
    }
    return onSync(
      forceFullScan: forceFullScan,
      includePastSemesters: includePastSemesters,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubSiteListNotifier extends SiteListNotifier {
  _StubSiteListNotifier(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => [_site];

  @override
  Future<void> refresh() async {}
}

class _NoopScreenSecurity extends ScreenSecurityChannel {
  @override
  Future<bool> restore({required bool globalFlagSecure}) async => true;
}

class _MemProfileService extends SpadaProfileService {
  _MemProfileService(SiteRepository sites)
      : super(
          sites: sites,
          keepAlive: KeepAliveWorker(sites),
          reauthRunner: HttpFormReauthRunner(
            sites: sites,
            circuitBreaker: CircuitBreaker(),
          ),
        );

  @override
  Future<ProfileRefreshOutcome> refreshSessionAndProfile(
    SiteProfile site, {
    bool waitForProfile = false,
  }) async =>
      const ProfileRefreshOutcome(sessionActive: true, message: 'OK');
}

void main() {
  final site = SpadaPreset.createProfile(id: 'spada-sem-test').copyWith(
    authStatus: AuthStatus.active,
  );
  final now = DateTime.now().millisecondsSinceEpoch;
  final currentCourse = SiteCourse(
    id: 'c-cur',
    siteId: site.id,
    remoteCourseId: 201,
    shortname: 'IF-261-IMK',
    fullname: 'Interaksi Manusia dan Komputer',
    semesterCode: '20261',
    isCurrentSemester: true,
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=201',
    baselineSyncedAt: now,
  );
  final pastCourse = SiteCourse(
    id: 'c-past',
    siteId: site.id,
    remoteCourseId: 102,
    shortname: 'IF-252-ALGO',
    fullname: 'Algoritma dan Struktur Data',
    semesterCode: '20252',
    isCurrentSemester: false,
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=102',
    baselineSyncedAt: now,
  );
  final currentSummary = CourseSummary(
    course: currentCourse,
    totalTasks: 1,
    pendingTasks: 1,
    materialCount: 2,
    scheduleCount: 0,
  );
  final pastSummary = CourseSummary(
    course: pastCourse,
    totalTasks: 0,
    pendingTasks: 0,
    materialCount: 4,
    scheduleCount: 0,
  );

  group('AppSecurityConfig showAllSemesters', () {
    test('default false (Semester Ini) dan round-trip toMap/fromMap', () {
      const def = AppSecurityConfig();
      expect(def.showAllSemesters, isFalse);

      final parsedMissing = AppSecurityConfig.fromMap(const <String, dynamic>{});
      expect(parsedMissing.showAllSemesters, isFalse);

      final updated = def.copyWith(showAllSemesters: true);
      expect(updated.showAllSemesters, isTrue);

      final roundTrip = AppSecurityConfig.fromMap(updated.toMap());
      expect(roundTrip.showAllSemesters, isTrue);
    });
  });

  group('SettingsScreen card Akademik', () {
    testWidgets(
      'card Akademik berada di antara Mesin dan Notifikasi, slide-down saat diketuk & simpan pilihan semester',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final vault = _MemVaultService();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(vault),
              serviceStatusProvider.overrideWith(
                _StubServiceStatusNotifier.new,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: SettingsScreen(site: site),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Posisi vertikal: Auto-Cek Latar/Mesin -> Akademik -> Notifikasi.
        final mesinY = tester.getTopLeft(find.text('Mesin')).dy;
        final akademikY = tester.getTopLeft(find.text('Akademik')).dy;
        final notifY = tester.getTopLeft(find.text('Notifikasi')).dy;
        expect(mesinY, lessThan(akademikY));
        expect(akademikY, lessThan(notifY));

        // Awalnya terlipat: opsi detail belum tampil, label ringkas = Semester Ini.
        expect(find.text('Tampilan Semester'), findsNothing);
        expect(find.text('Semester Ini'), findsOneWidget);
        expect(find.text('Semua'), findsNothing);

        // Ketuk Akademik -> melebar ke bawah menampilkan Semester Ini & Semua.
        await tester.tap(find.text('Akademik'));
        await tester.pumpAndSettle();
        expect(find.text('Tampilan Semester'), findsOneWidget);
        expect(find.text('Hanya mata kuliah semester aktif'), findsOneWidget);
        expect(find.text('Semua semester yang pernah dilalui'), findsOneWidget);

        // Pilih Semua -> tersimpan ke vault & ringkasan header berubah menjadi Semua.
        await tester.tap(find.text('Semua'));
        await tester.pumpAndSettle();
        expect((await vault.readSecurityConfig()).showAllSemesters, isTrue);
        expect(vault.saveCount, 1);

        // Lipat kembali -> ringkasan header menunjukkan Semua.
        await tester.tap(find.text('Akademik'));
        await tester.pumpAndSettle();
        expect(find.text('Tampilan Semester'), findsNothing);
        expect(find.text('Semua'), findsOneWidget);

        // Buka lagi dan pilih kembali Semester Ini -> tersimpan false.
        await tester.tap(find.text('Akademik'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Semester Ini'));
        await tester.pumpAndSettle();
        expect((await vault.readSecurityConfig()).showAllSemesters, isFalse);
        expect(vault.saveCount, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'bebas overflow pada layar sempit 300x640 saat Akademik terlipat dan melebar',
      (tester) async {
        tester.view.physicalSize = const Size(300, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final vault = _MemVaultService();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(vault),
              serviceStatusProvider.overrideWith(
                _StubServiceStatusNotifier.new,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: SettingsScreen(site: site),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(find.text('Akademik'), 200);
        await tester.tap(find.text('Akademik'));
        await tester.pumpAndSettle();
        expect(find.text('Tampilan Semester'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('CoursesScreen mengikuti Setting Akademik tanpa tombol kanan atas', () {
    Future<void> pumpCourses(
      WidgetTester tester, {
      required bool showAllSemesters,
    }) async {
      final vault = _MemVaultService(
        initial: AppSecurityConfig(showAllSemesters: showAllSemesters),
      );
      final fakeRepo = _FakeAcademicRepository(<SiteCourse>[
        currentCourse,
        pastCourse,
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(vault),
            academicRepositoryProvider.overrideWithValue(fakeRepo),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Dito',
              ),
            ),
            courseSummariesProvider(
              (siteId: site.id, currentOnly: true),
            ).overrideWith((ref) async => <CourseSummary>[currentSummary]),
            courseSummariesProvider(
              (siteId: site.id, currentOnly: false),
            ).overrideWith(
              (ref) async => <CourseSummary>[currentSummary, pastSummary],
            ),
            siteTasksProvider(
              (siteId: site.id, currentOnly: true),
            ).overrideWith(
              (ref) async => <CourseTaskWithCourse>[
                CourseTaskWithCourse(
                  course: currentCourse,
                  pendingCountInCourse: 1,
                  item: CourseItem(
                    id: 'item-cur',
                    siteId: site.id,
                    courseId: currentCourse.id,
                    remoteCmid: '9001',
                    moduleType: 'assign',
                    category: CourseItemCategory.task,
                    title: 'Tugas Aktif Semester Ini',
                    dueAt: now + const Duration(days: 2).inMilliseconds,
                    firstSeenAt: now,
                    updatedAt: now,
                  ),
                ),
              ],
            ),
            siteTasksProvider(
              (siteId: site.id, currentOnly: false),
            ).overrideWith(
              (ref) async => <CourseTaskWithCourse>[
                CourseTaskWithCourse(
                  course: pastCourse,
                  pendingCountInCourse: 1,
                  item: CourseItem(
                    id: 'item-past',
                    siteId: site.id,
                    courseId: pastCourse.id,
                    remoteCmid: '8001',
                    moduleType: 'assign',
                    category: CourseItemCategory.task,
                    title: 'Tugas Lampau Sudah Lewat',
                    dueAt: now - const Duration(days: 200).inMilliseconds,
                    firstSeenAt: now,
                    updatedAt: now,
                  ),
                ),
              ],
            ),
            siteSchedulesProvider(site.id).overrideWith(
              (ref) async => const <AttendanceScheduleWithCourse>[],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CoursesScreen(site: site),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'mode default Semester Ini tidak menampilkan ChoiceChip AppBar dan hanya memuat semester aktif',
      (tester) async {
        await pumpCourses(tester, showAllSemesters: false);

        final appBarChips = find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(ChoiceChip),
        );
        expect(appBarChips, findsNothing);
        expect(find.text('Semester Ini'), findsNothing);
        expect(find.text('Interaksi Manusia dan Komputer'), findsOneWidget);
        expect(find.text('Algoritma dan Struktur Data'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'mode Semua menampilkan seluruh semester tanpa tombol ChoiceChip di AppBar',
      (tester) async {
        await pumpCourses(tester, showAllSemesters: true);

        final appBarChips = find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(ChoiceChip),
        );
        expect(appBarChips, findsNothing);
        expect(find.text('Interaksi Manusia dan Komputer'), findsOneWidget);
        expect(find.text('Algoritma dan Struktur Data'), findsOneWidget);
        expect(find.text('2 semester · 2 matkul'), findsOneWidget);

        // Buka tab Deadline: hanya tugas semester aktif, tugas lampau TIDAK bocor!
        await tester.tap(find.text('Deadline'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Tugas Aktif Semester Ini'), findsOneWidget);
        expect(find.text('Tugas Lampau Sudah Lewat'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Auto-reload lintas layar saat ubah Semester Ini <-> Semua', () {
    testWidgets(
      'mengubah ke Semua memicu auto-sync arsip semester lampau & langsung memperbarui Home serta Presensi tanpa refresh manual',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final vault = _MemVaultService();
        final storedCourses = <SiteCourse>[currentCourse];
        final fakeRepo = _FakeAcademicRepository(storedCourses);
        var syncCalls = 0;
        bool? lastIncludePast;
        final spySync = _SpySyncService(({
          required forceFullScan,
          required includePastSemesters,
        }) async {
          syncCalls++;
          lastIncludePast = includePastSemesters;
          if (includePastSemesters &&
              !storedCourses.any((c) => c.id == pastCourse.id)) {
            storedCourses.add(pastCourse);
          }
          return const SpadaSyncOutcome(ok: true, courseCount: 1);
        });

        final tabNotifier = ValueNotifier<int>(0);
        addTearDown(tabNotifier.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(vault),
              academicRepositoryProvider.overrideWithValue(fakeRepo),
              spadaSyncServiceProvider.overrideWithValue(spySync),
              serviceStatusProvider.overrideWith(
                _StubServiceStatusNotifier.new,
              ),
              spadaAccountProvider.overrideWith(
                (ref) async => SpadaAccountSnapshot(
                  site: site,
                  isLoggedIn: true,
                  username: '124240083',
                  displayName: 'Dito',
                ),
              ),
              siteTasksProvider(
                (siteId: site.id, currentOnly: true),
              ).overrideWith((ref) async => const <CourseTaskWithCourse>[]),
              siteTasksProvider(
                (siteId: site.id, currentOnly: false),
              ).overrideWith((ref) async => const <CourseTaskWithCourse>[]),
              siteSchedulesProvider(site.id).overrideWith(
                (ref) async => const <AttendanceScheduleWithCourse>[],
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child ?? const SizedBox.shrink(),
              ),
              home: ValueListenableBuilder<int>(
                valueListenable: tabNotifier,
                builder: (context, idx, _) => IndexedStack(
                  index: idx,
                  children: [
                    const HomeScreen(),
                    const AttendanceHubScreen(),
                    SettingsScreen(site: site),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Awal (Semester Ini): Home hanya tampilkan matkul aktif.
        expect(find.text('Mata Kuliah Aktif'), findsOneWidget);
        expect(find.text('Interaksi Manusia dan Komputer'), findsOneWidget);
        expect(find.text('Algoritma dan Struktur Data'), findsNothing);

        // Buka Settings -> Akademik -> pilih Semua.
        tabNotifier.value = 2;
        await tester.pumpAndSettle();
        await tester.tap(find.text('Akademik'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Semua'));
        await tester.pumpAndSettle();

        // Otomatis memicu sinkronisasi semester lampau (tanpa refresh manual).
        expect(syncCalls, 1);
        expect(lastIncludePast, isTrue);
        expect(find.text('Lanjut'), findsOneWidget);
        await tester.tap(find.text('Lanjut'));
        await tester.pumpAndSettle();

        // Kembali ke Home: otomatis sudah Semua Mata Kuliah termasuk matkul lampau!
        tabNotifier.value = 0;
        await tester.pumpAndSettle();
        expect(find.text('Semua Mata Kuliah'), findsOneWidget);
        expect(find.text('Interaksi Manusia dan Komputer'), findsOneWidget);
        final homeScroll = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.text('Algoritma dan Struktur Data'),
          250,
          scrollable: homeScroll.first,
        );
        expect(find.text('Algoritma dan Struktur Data'), findsOneWidget);

        // Buka Presensi: otomatis menampilkan matkul lampau juga tanpa refresh manual!
        tabNotifier.value = 1;
        await tester.pumpAndSettle();
        final attScroll = find.descendant(
          of: find.byType(AttendanceHubScreen),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.text('Algoritma dan Struktur Data'),
          250,
          scrollable: attScroll.first,
        );
        expect(find.text('Algoritma dan Struktur Data'), findsOneWidget);

        // Kembali ke Settings -> ubah kembali ke Semester Ini -> instan tanpa sync ulang.
        tabNotifier.value = 2;
        await tester.pumpAndSettle();
        await tester.tap(find.text('Semester Ini'));
        await tester.pumpAndSettle();
        expect(syncCalls, 1);

        // Kembali ke Home & Presensi: matkul lampau langsung hilang tanpa refresh manual!
        tabNotifier.value = 0;
        await tester.pumpAndSettle();
        expect(find.text('Mata Kuliah Aktif'), findsOneWidget);
        expect(find.text('Algoritma dan Struktur Data'), findsNothing);

        tabNotifier.value = 1;
        await tester.pumpAndSettle();
        expect(find.text('Algoritma dan Struktur Data'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Pull-to-refresh Home, Presensi, dan Profil mengikuti setting Akademik',
      () {
    testWidgets(
      'seret ke bawah di Home, Presensi, dan Profil menampilkan Memindai materi semester aktif vs Memindai semua materi sesuai Akademik',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final vault = _MemVaultService(
          initial: const AppSecurityConfig(showAllSemesters: false),
        );
        final fakeRepo = _FakeAcademicRepository(<SiteCourse>[
          currentCourse,
          pastCourse,
        ]);
        final siteRepo = SiteRepository(AppDatabase(), vault);

        final capturedCalls = <({bool forceFullScan, bool includePast})>[];
        Completer<SpadaSyncOutcome>? pendingSync;
        void Function(SpadaSyncProgress)? activeProgressCb;

        final spySync = _SpySyncService(
          ({required forceFullScan, required includePastSemesters}) async =>
              const SpadaSyncOutcome(ok: true, courseCount: 1),
          onSyncWithProgress: ({
            required forceFullScan,
            required includePastSemesters,
            onProgress,
          }) async {
            capturedCalls.add((
              forceFullScan: forceFullScan,
              includePast: includePastSemesters,
            ));
            activeProgressCb = onProgress;
            onProgress?.call(
              SpadaSyncProgress(
                stage: SpadaSyncStage.scanningCourses,
                message: includePastSemesters
                    ? 'Memindai semua materi...'
                    : 'Memindai materi semester aktif...',
                detail: includePastSemesters
                    ? 'Memeriksa semua mata kuliah dari semua semester'
                    : 'Memeriksa mata kuliah semester aktif',
                completedCourses: 1,
                totalCourses: 2,
              ),
            );
            final comp = Completer<SpadaSyncOutcome>();
            pendingSync = comp;
            return comp.future;
          },
        );

        final tabNotifier = ValueNotifier<int>(0);
        addTearDown(tabNotifier.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(vault),
              academicRepositoryProvider.overrideWithValue(fakeRepo),
              siteRepositoryProvider.overrideWithValue(siteRepo),
              siteListProvider.overrideWith(() => _StubSiteListNotifier(site)),
              screenSecurityChannelProvider
                  .overrideWithValue(_NoopScreenSecurity()),
              spadaProfileServiceProvider
                  .overrideWithValue(_MemProfileService(siteRepo)),
              spadaSyncServiceProvider.overrideWithValue(spySync),
              serviceStatusProvider.overrideWith(
                _StubServiceStatusNotifier.new,
              ),
              spadaAccountProvider.overrideWith(
                (ref) async => SpadaAccountSnapshot(
                  site: site,
                  isLoggedIn: true,
                  username: '124240083',
                  displayName: 'Dito',
                ),
              ),
              siteTasksProvider(
                (siteId: site.id, currentOnly: true),
              ).overrideWith((ref) async => const <CourseTaskWithCourse>[]),
              siteSchedulesProvider(site.id).overrideWith(
                (ref) async => const <AttendanceScheduleWithCourse>[],
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child ?? const SizedBox.shrink(),
              ),
              home: ValueListenableBuilder<int>(
                valueListenable: tabNotifier,
                builder: (context, idx, _) => IndexedStack(
                  index: idx,
                  children: const [
                    HomeScreen(),
                    AttendanceHubScreen(),
                    ProfileScreen(),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> dragScreenAndVerify(
          Type screenType, {
          required bool expectAll,
        }) async {
          final scrollable = find.descendant(
            of: find.byType(screenType),
            matching: find.byType(CustomScrollView),
          );
          await tester.drag(scrollable.first, const Offset(0, 180));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 220));
          await tester.pump(const Duration(milliseconds: 50));

          expect(activeProgressCb, isNotNull);
          expect(capturedCalls.last.forceFullScan, isTrue);
          expect(capturedCalls.last.includePast, expectAll);

          if (expectAll) {
            expect(find.text('Memindai semua materi...'), findsOneWidget);
            expect(find.textContaining('semester aktif'), findsNothing);
          } else {
            expect(
              find.text('Memindai materi semester aktif...'),
              findsOneWidget,
            );
            expect(find.textContaining('semua materi'), findsNothing);
          }

          pendingSync?.complete(
            SpadaSyncOutcome(ok: true, courseCount: expectAll ? 2 : 1),
          );
          await tester.pump(const Duration(milliseconds: 50));
          await tester.tap(find.text('Lanjut'));
          await tester.pumpAndSettle();
        }

        // Mode Semester Ini -> seret ke bawah pada Home, Presensi, dan Profil.
        await dragScreenAndVerify(HomeScreen, expectAll: false);
        tabNotifier.value = 1;
        await tester.pumpAndSettle();
        await dragScreenAndVerify(AttendanceHubScreen, expectAll: false);
        tabNotifier.value = 2;
        await tester.pumpAndSettle();
        await dragScreenAndVerify(ProfileScreen, expectAll: false);

        // Ubah Akademik ke Semua -> seret ke bawah pada Profil, Presensi, dan Home.
        await vault.writeSecurityConfig(
          const AppSecurityConfig(showAllSemesters: true),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ProfileScreen)),
        );
        container.invalidate(appSecurityConfigProvider);
        await tester.pumpAndSettle();

        await dragScreenAndVerify(ProfileScreen, expectAll: true);
        tabNotifier.value = 1;
        await tester.pumpAndSettle();
        await dragScreenAndVerify(AttendanceHubScreen, expectAll: true);
        tabNotifier.value = 0;
        await tester.pumpAndSettle();
        await dragScreenAndVerify(HomeScreen, expectAll: true);

        expect(capturedCalls.length, 6);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
