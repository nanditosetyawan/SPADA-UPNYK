import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/notification_channels.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/l10n/app_strings.dart';
import 'package:webvault/core/security/biometric_gate.dart';
import 'package:webvault/core/security/screen_security_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/core/theme/theme_channel.dart';
import 'package:webvault/core/utils/app_icon_channel.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/power_telemetry.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/app_shell.dart';
import 'package:webvault/presentation/screens/auth_lock_screen.dart';
import 'package:webvault/presentation/screens/course_detail_screen.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/screens/services_hub_screen.dart';
import 'package:webvault/presentation/screens/settings_screen.dart';
import 'package:webvault/presentation/screens/terms_screen.dart';
import 'package:webvault/presentation/widgets/course_banner_card.dart';
import 'package:webvault/presentation/widgets/soft_components.dart';

class _MemVaultService extends SecureVaultService {
  _MemVaultService({AppSecurityConfig? initial})
      : _config = initial ??
            const AppSecurityConfig(
              termsAccepted: true,
              preLoginTutorialDone: true,
              postLoginTutorialDone: true,
            );

  AppSecurityConfig _config;
  int saveCount = 0;

  int? _lastUnlockedAtMs;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async => _config;

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig config) async {
    _config = config;
    saveCount++;
  }

  @override
  Future<int?> readLastUnlockedAtMs() async => _lastUnlockedAtMs;

  @override
  Future<void> writeLastUnlockedAtMs(int value) async {
    _lastUnlockedAtMs = value;
  }

  @override
  Future<void> clearLastUnlockedAtMs() async {
    _lastUnlockedAtMs = null;
  }
}

class _NoopThemeChannel extends ThemeChannel {
  @override
  Future<bool> setDarkMode(bool isDark) async => true;
}

class _NoopAppIconChannel extends AppIconChannel {
  @override
  Future<String?> getActiveIcon() async => AppIconCatalog.defaultId;

  @override
  Future<bool> setActiveIcon(String iconId) async => true;
}

class _NoopScreenSecurity extends ScreenSecurityChannel {
  @override
  Future<bool> restore({required bool globalFlagSecure}) async => true;
}

class _NoopBiometricGate extends BiometricGate {
  @override
  Future<BiometricResult> authenticate({String reason = ''}) async =>
      BiometricResult.cancelled;
}

class _StubServiceStatusNotifier extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState(
        isRunning: false,
        activeSiteCount: 1,
        notificationGranted: true,
        batteryOptimizationIgnored: true,
        exactAlarmGranted: true,
      );
}

class _StubSiteListNotifier extends SiteListNotifier {
  _StubSiteListNotifier(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[_site];

  @override
  Future<void> refresh() async {}
}

class _FakeAcademicRepository extends AcademicRepository {
  _FakeAcademicRepository({
    required this.course,
    required this.items,
    required this.sessions,
    required this.schedules,
  }) : super(AppDatabase());

  final SiteCourse course;
  final List<CourseItem> items;
  final List<AttendanceSession> sessions;
  final List<AttendanceSchedule> schedules;

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = false,
  }) async =>
      course.siteId == siteId &&
              (!currentSemesterOnly || course.isCurrentSemester)
          ? <SiteCourse>[course]
          : const <SiteCourse>[];

  @override
  Future<SiteCourse?> getCourseById(String courseId) async =>
      courseId == course.id ? course : null;

  @override
  Future<List<CourseItem>> getItemsByCourse(String courseId) async =>
      courseId == course.id ? items : const <CourseItem>[];

  @override
  Future<List<AttendanceSession>> getAttendanceSessionsByCourse(
    String courseId,
  ) async =>
      courseId == course.id ? sessions : const <AttendanceSession>[];

  @override
  Future<List<AttendanceSchedule>> getSchedulesByCourse(String courseId) async =>
      courseId == course.id ? schedules : const <AttendanceSchedule>[];
}

void main() {
  final site = SpadaPreset.createProfile(id: 'spada-l10n-e2e').copyWith(
    authStatus: AuthStatus.active,
  );
  final now = DateTime.now().millisecondsSinceEpoch;

  final spadaCourse = SiteCourse(
    id: 'c-db',
    siteId: site.id,
    remoteCourseId: 301,
    shortname: 'SI-261-BDL',
    fullname: 'Basis Data Lanjut (20261)',
    semesterCode: '20261',
    courseCategory: 'S1 Sistem Informasi',
    isCurrentSemester: true,
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=301',
    baselineSyncedAt: now,
  );

  final spadaTaskItem = CourseItem(
    id: 'item-er',
    siteId: site.id,
    courseId: spadaCourse.id,
    remoteCmid: '701',
    moduleType: 'assign',
    category: CourseItemCategory.task,
    sectionName: 'Pertemuan 3',
    title: 'Tugas ER Diagram Kampus',
    itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=701',
    dueAt: now + const Duration(hours: 6).inMilliseconds,
    firstSeenAt: now - 3600000,
    updatedAt: now,
  );

  final spadaMaterialItem = CourseItem(
    id: 'item-pdf',
    siteId: site.id,
    courseId: spadaCourse.id,
    remoteCmid: '702',
    moduleType: 'resource',
    category: CourseItemCategory.material,
    sectionName: 'Pertemuan 1',
    title: 'Slide Normalisasi BCNF',
    itemUrl: 'https://spada.upnyk.ac.id/mod/resource/view.php?id=702',
    firstSeenAt: now - 7200000,
    updatedAt: now,
  );

  final spadaTaskEntry = CourseTaskWithCourse(
    course: spadaCourse,
    item: spadaTaskItem,
    pendingCountInCourse: 1,
  );

  final spadaSummary = CourseSummary(
    course: spadaCourse,
    totalTasks: 1,
    pendingTasks: 1,
    materialCount: 1,
    scheduleCount: 1,
    nextDueAt: spadaTaskItem.dueAt,
    nextDueTitle: spadaTaskItem.title,
  );

  final spadaSession = AttendanceSession(
    id: 'sess-db-1',
    siteId: site.id,
    courseId: spadaCourse.id,
    cmid: '801',
    startAt: now - 3600000,
    endAt: now + 3600000,
    description: 'Pertemuan 4 Normalisasi',
    statusText: 'Hadir',
    canSubmitNow: false,
  );

  final spadaSchedule = AttendanceSchedule(
    id: 'sched-db-1',
    siteId: site.id,
    courseId: spadaCourse.id,
    weekday: DateTime.monday,
    startMinute: 8 * 60,
    endMinute: 9 * 60 + 40,
    leadMinutes: 5,
  );

  final fakeAccount = SpadaAccountSnapshot(
    site: site,
    isLoggedIn: true,
    username: '123220099',
    displayName: 'Budi Mahasiswa',
    lastKeepAliveAt: now,
    hasSavedCredentials: true,
  );

  Widget wrapWithReactiveApp({
    required _MemVaultService vault,
    required Widget home,
    Size viewport = const Size(390, 844),
    bool disableAnimations = true,
  }) {
    final academicRepo = _FakeAcademicRepository(
      course: spadaCourse,
      items: <CourseItem>[spadaTaskItem, spadaMaterialItem],
      sessions: <AttendanceSession>[spadaSession],
      schedules: <AttendanceSchedule>[spadaSchedule],
    );

    return ProviderScope(
      overrides: [
        initialSecurityConfigProvider.overrideWithValue(vault._config),
        secureVaultProvider.overrideWithValue(vault),
        themeChannelProvider.overrideWithValue(_NoopThemeChannel()),
        appIconChannelProvider.overrideWithValue(_NoopAppIconChannel()),
        screenSecurityChannelProvider.overrideWithValue(_NoopScreenSecurity()),
        biometricGateProvider.overrideWithValue(_NoopBiometricGate()),
        powerSnapshotLifecycleProvider.overrideWithValue(null),
        serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
        siteListProvider.overrideWith(() => _StubSiteListNotifier(site)),
        spadaSiteProvider.overrideWith((ref) async => site),
        spadaAccountProvider.overrideWith((ref) async => fakeAccount),
        academicRepositoryProvider.overrideWithValue(academicRepo),
        appSecurityConfigProvider.overrideWith(
          (ref) => vault.readSecurityConfig(),
        ),
        courseSummariesProvider.overrideWith(
          (ref, arg) async => <CourseSummary>[spadaSummary],
        ),
        siteTasksProvider.overrideWith(
          (ref, arg) async => <CourseTaskWithCourse>[spadaTaskEntry],
        ),
        siteSchedulesProvider.overrideWith(
          (ref, id) async => <AttendanceScheduleWithCourse>[
            AttendanceScheduleWithCourse(
              course: spadaCourse,
              schedule: spadaSchedule,
            ),
          ],
        ),
        siteAttendanceSessionsProvider.overrideWith(
          (ref, id) async => <AttendanceSessionWithCourse>[
            AttendanceSessionWithCourse(
              course: spadaCourse,
              session: spadaSession,
            ),
          ],
        ),
        powerReport24hProvider.overrideWith(
          (ref) async => const PowerReport24h(
            observedHours: 2.0,
            totalEstimatedMah: 1.2,
            estimatedBatteryPct: 0.02,
            batteryCapacityMah: 5000,
            capacityIsMeasured: true,
            projected24hMah: 14.4,
            projected24hPct: 0.29,
            cpuMah: 0.3,
            radioMah: 0.7,
            wakeLockFloorMah: 0.0,
            keepAliveReqs: 2,
            restPollReqs: 2,
            academicSyncCycles: 1,
            academicHttpReqs: 4,
            reminderEvals: 1,
            reauthReqs: 0,
            watchdogActiveHours: 0.0,
            wifiEvents: 4,
            mobileEvents: 0,
            effectiveCpuMs: 1200,
            kernelDeltaCpuMs: 1200,
            appRxBytes: 12000,
            appTxBytes: 2400,
            kernelDeltaRxBytes: 12000,
            kernelDeltaTxBytes: 2400,
            deviceDischargePct: 1.5,
            deviceDischargeMah: 75.0,
            observedDischargeHours: 2.0,
            hourlySeries: <HourlyPowerPoint>[],
            liveSnapshot: null,
          ),
        ),
      ],
      child: _TestRootHost(
        viewport: viewport,
        disableAnimations: disableAnimations,
        home: home,
      ),
    );
  }

  group('AppSecurityConfig languageCode', () {
    test('default id, round-trip toMap/fromMap id & en, fallback aman', () {
      const def = AppSecurityConfig();
      expect(def.languageCode, 'id');
      expect(def.language, AppLanguage.id);

      final missing = AppSecurityConfig.fromMap(const <String, dynamic>{});
      expect(missing.languageCode, 'id');
      expect(missing.language, AppLanguage.id);

      final invalid = AppSecurityConfig.fromMap(
        const <String, dynamic>{'languageCode': 'fr'},
      );
      expect(invalid.language, AppLanguage.id);

      final enCfg = def.copyWith(languageCode: 'en');
      expect(enCfg.language, AppLanguage.en);

      final roundTrip = AppSecurityConfig.fromMap(enCfg.toMap());
      expect(roundTrip.languageCode, 'en');
      expect(roundTrip.language, AppLanguage.en);
    });

    test('terjemahan semester, pluralisasi, Account Profile & Settings alami', () {
      final en = AppStrings.forLanguage(AppLanguage.en);
      final id = AppStrings.forLanguage(AppLanguage.id);

      expect(en.semesterLabel('1', 2026), 'Fall 2026/2027');
      expect(en.semesterLabel('2', 2026), 'Spring 2026/2027');
      expect(en.semesterLabel('3', 2026), 'Short Term 2026/2027');
      expect(id.semesterLabel('1', 2026), 'Gasal 2026/2027');
      expect(id.semesterLabel('2', 2026), 'Genap 2026/2027');

      expect(en.profileHeaderAccount, 'Account Profile');
      expect(en.settingsTitle, 'Settings');
      expect(id.settingsTitle, 'Setting');

      expect(en.replyCountText(1), '· 1 reply');
      expect(en.replyCountText(3), '· 3 replies');
      expect(en.courseMaterialsCount(1), '1 item');
      expect(en.courseMaterialsCount(5), '5 items');
      expect(en.sessionCountUnit(1), '1 session');
      expect(en.sessionCountUnit(2), '2 sessions');
      expect(en.activeCoursesMeta(1), '1 course');
      expect(en.activeCoursesMeta(4), '4 courses');
      expect(en.deleteCredSemantic('Dito'), 'Delete credentials for Dito');
    });
  });

  group('SettingsScreen 4 card + subjudul + Bahasa expandable tanpa radio', () {
    testWidgets(
        '4 grup subjudul & 4 card terpisah, Bahasa di bawah Notifikasi, tanpa radio, switching ID <-> EN + Dark Mode di 300x640',
        (tester) async {
      final vault = _MemVaultService(
        initial: const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
          themeMode: 'light',
          languageCode: 'id',
        ),
      );
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        wrapWithReactiveApp(
          vault: vault,
          viewport: const Size(300, 640),
          home: SettingsScreen(site: site),
        ),
      );
      await tester.pumpAndSettle();

      // 4 grup caption + 4 SoftCard utama terpisah.
      expect(find.text('Sinkronisasi Latar'), findsOneWidget);
      expect(find.text('Cakupan Semester'), findsOneWidget);
      expect(find.text('Tampilan & Preferensi'), findsOneWidget);
      expect(find.text('Sistem & Info'), findsOneWidget);
      expect(find.byType(SoftCard), findsNWidgets(4));

      // Urutan vertikal di Card 3: Icon Aplikasi < Terang < Notifikasi < Bahasa,
      // lalu Card 4: Izin Sistem, Log Sesi, S&K berada di SoftCard berbeda.
      final iconCard = find.ancestor(
        of: find.text('Icon Aplikasi'),
        matching: find.byType(SoftCard),
      );
      final bahasaCard = find.ancestor(
        of: find.byKey(const ValueKey<String>('settings_language_toggle')),
        matching: find.byType(SoftCard),
      );
      final izinCard = find.ancestor(
        of: find.text('Izin Sistem'),
        matching: find.byType(SoftCard),
      );
      expect(iconCard, findsOneWidget);
      expect(bahasaCard, findsOneWidget);
      expect(izinCard, findsOneWidget);
      expect(
        tester.widget<SoftCard>(bahasaCard),
        same(tester.widget<SoftCard>(iconCard)),
      );
      expect(
        tester.widget<SoftCard>(izinCard),
        isNot(same(tester.widget<SoftCard>(bahasaCard))),
      );

      final iconY = tester.getTopLeft(find.text('Icon Aplikasi')).dy;
      final themeY = tester.getTopLeft(find.text('Terang')).dy;
      final notifY = tester.getTopLeft(find.text('Notifikasi')).dy;
      final bahasaY = tester.getTopLeft(find.text('Bahasa')).dy;
      final izinY = tester.getTopLeft(find.text('Izin Sistem')).dy;
      expect(iconY, lessThan(themeY));
      expect(themeY, lessThan(notifY));
      expect(notifY, lessThan(bahasaY));
      expect(bahasaY, lessThan(izinY));

      // Awalnya terlipat: opsi Indonesia/Inggris detail belum muncul.
      expect(
        find.byKey(const ValueKey<String>('settings_language_opt_id')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('settings_language_opt_en')),
        findsNothing,
      );

      // Ketuk Bahasa -> melebar ke bawah tanpa radio button sama sekali.
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('settings_language_toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('settings_language_toggle')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('settings_language_opt_id')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings_language_opt_en')),
        findsOneWidget,
      );
      final flagIdFinder =
          find.byKey(const ValueKey<String>('settings_language_flag_id'));
      final flagEnFinder =
          find.byKey(const ValueKey<String>('settings_language_flag_en'));
      expect(flagIdFinder, findsOneWidget);
      expect(flagEnFinder, findsOneWidget);
      // Bendera berada di sisi kanan label teks pada kedua opsi.
      expect(
        tester.getTopLeft(flagIdFinder).dx,
        greaterThan(tester.getTopRight(find.text('Indonesia').last).dx),
      );
      expect(
        tester.getTopLeft(flagEnFinder).dx,
        greaterThan(tester.getTopRight(find.text('Inggris').first).dx),
      );
      // Indonesia aktif (berwarna penuh, opacity 1.0) vs Inggris tidak aktif (abu-abu, opacity < 0.7).
      double flagOpacity(Finder flagFinder) => tester
          .widget<Opacity>(
            find.descendant(of: flagFinder, matching: find.byType(Opacity)),
          )
          .opacity;
      expect(flagOpacity(flagIdFinder), closeTo(1.0, 0.01));
      expect(flagOpacity(flagEnFinder), lessThan(0.7));

      expect(find.byType(Radio<Object>), findsNothing);
      expect(find.byType(RadioListTile<Object>), findsNothing);
      expect(find.byType(RadioGroup<Object>), findsNothing);

      // Pilih Inggris -> langsung berubah global & tersimpan ke vault ('en'),
      // dan status warna/abu-abu kedua bendera bertukar mulus.
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('settings_language_opt_en')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('settings_language_opt_en')),
      );
      await tester.pumpAndSettle();

      expect(flagOpacity(flagEnFinder), closeTo(1.0, 0.01));
      expect(flagOpacity(flagIdFinder), lessThan(0.7));

      expect((await vault.readSecurityConfig()).languageCode, 'en');
      expect(AppStrings.current.language, AppLanguage.en);
      expect(find.text('Language'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.text('Background Sync'), findsOneWidget);
      expect(find.text('Semester Scope'), findsOneWidget);
      expect(find.text('Display & Preferences'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('System & Info'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('System & Info'), findsOneWidget);
      expect(find.text('System Permissions'), findsOneWidget);
      expect(find.text('Session Logs'), findsOneWidget);
      expect(find.text('T&C'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Light'),
        -180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('App Icon'), findsOneWidget);
      expect(find.text('Light'), findsOneWidget);
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
      expect(find.text('Indonesian'), findsOneWidget);

      // Nyalakan Dark Mode juga saat opsi English terpilih: cek bebas overflow & warna tonal rapi.
      await tester.ensureVisible(find.text('Light'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();
      expect(find.text('Dark'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('settings_language_opt_en')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('settings_language_opt_en')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Dark Mode borderless bottom card di Home & Detail Matkul', () {
    testWidgets(
        'CourseBannerCard & _EditorialSurfaceCard lepas border di Dark Mode, tetap utuh di Light Mode',
        (tester) async {
      final lightPalette = AppTheme.light().extension<AppPalette>()!;
      for (final dark in <bool>[false, true]) {
        final vault = _MemVaultService(
          initial: AppSecurityConfig(
            termsAccepted: true,
            preLoginTutorialDone: true,
            postLoginTutorialDone: true,
            themeMode: dark ? 'dark' : 'light',
          ),
        );

        await tester.pumpWidget(
          const SizedBox.shrink(),
        );
        await tester.pumpWidget(
          KeyedSubtree(
            key: ValueKey<String>('wrap_banner_$dark'),
            child: wrapWithReactiveApp(
              vault: vault,
              home: Scaffold(
                body: ListView(
                  children: <Widget>[
                    CourseBannerCard(
                      summary: spadaSummary,
                      accentColor: lightPalette.accentBlue,
                      nowMs: now,
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bannerBoxFinder = find
            .descendant(
              of: find.byType(CourseBannerCard),
              matching: find.byType(DecoratedBox),
            )
            .first;
        final bannerBox = tester.widget<DecoratedBox>(bannerBoxFinder);
        final bannerDec = bannerBox.decoration as BoxDecoration;
        expect(bannerDec.border, isNull);

        await tester.pumpWidget(
          KeyedSubtree(
            key: ValueKey<String>('wrap_detail_$dark'),
            child: wrapWithReactiveApp(
              vault: vault,
              home: CourseDetailScreen(
                site: site,
                courseId: spadaCourse.id,
                accentColor: lightPalette.accentBlue,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final heroDecorators = tester.widgetList<DecoratedBox>(
          find.ancestor(
            of: find.text('Basis Data Lanjut (20261)'),
            matching: find.byType(DecoratedBox),
          ),
        );
        final heroSurfaceDec = heroDecorators
            .map((b) => b.decoration)
            .whereType<BoxDecoration>()
            .firstWhere(
              (d) =>
                  d.borderRadius == BorderRadius.circular(AppRadii.cardRound),
            );
        if (dark) {
          expect(heroSurfaceDec.border, isNull);
        } else {
          expect(heroSurfaceDec.border, isNotNull);
        }
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('E2E Bilingual ID <-> EN & Isolasi Konten SPADA', () {
    testWidgets(
        'mengubah bahasa mengubah seluruh teks UI aplikasi di Home, Detail, Layanan, S&K, Lock Screen sambil membiarkan data SPADA persis sama',
        (tester) async {
      final vault = _MemVaultService(
        initial: const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
          languageCode: 'id',
        ),
      );
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      Future<void> verifyHarness({
        required Widget child,
        required void Function(WidgetRef ref) onIdChecked,
        required void Function() onEnChecked,
      }) async {
        late WidgetRef capturedRef;
        await tester.pumpWidget(
          wrapWithReactiveApp(
            vault: vault,
            home: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                return child;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        onIdChecked(capturedRef);

        await capturedRef
            .read(appLanguageProvider.notifier)
            .setLanguage(AppLanguage.en);
        await tester.pumpAndSettle();
        onEnChecked();

        await capturedRef
            .read(appLanguageProvider.notifier)
            .setLanguage(AppLanguage.id);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      // 1. HomeScreen + CoursesScreen (halaman terpisah, teks SPADA tetap verbatim).
      await verifyHarness(
        child: const HomeScreen(),
        onIdChecked: (_) {
          expect(find.text('Mata Kuliah Aktif'), findsOneWidget);
          expect(find.text('Deadline Prioritas'), findsOneWidget);
          expect(find.text('Basis Data Lanjut (20261)'), findsWidgets);
          expect(find.text('Tugas ER Diagram Kampus'), findsWidgets);
        },
        onEnChecked: () {
          expect(find.text('Active Courses'), findsOneWidget);
          expect(find.text('Priority Deadlines'), findsOneWidget);
          // Data asli SPADA tidak boleh diterjemahkan:
          expect(find.text('Basis Data Lanjut (20261)'), findsWidgets);
          expect(find.text('Tugas ER Diagram Kampus'), findsWidgets);
        },
      );

      // 2. CourseDetailScreen (chrome UI <-> EN, tugas/materi/status presensi SPADA tetap verbatim).
      await verifyHarness(
        child: CourseDetailScreen(
          site: site,
          courseId: spadaCourse.id,
          accentColor: AppTheme.light().extension<AppPalette>()!.accentBlue,
        ),
        onIdChecked: (_) {
          expect(find.text('Detail Mata Kuliah'), findsOneWidget);
          expect(find.text('Halaman Matkul'), findsOneWidget);
          expect(find.text('Nilai'), findsOneWidget);
          expect(find.text('Partisipan'), findsOneWidget);
          expect(find.text('Forum & Pengumuman'), findsOneWidget);
          expect(find.text('Sesi Presensi SPADA'), findsOneWidget);
          expect(find.textContaining('Tugas & Kuis'), findsOneWidget);
          expect(find.textContaining('Materi Kuliah'), findsOneWidget);
          expect(find.text('Basis Data Lanjut (20261)'), findsOneWidget);
          expect(find.text('Tugas ER Diagram Kampus'), findsOneWidget);
          expect(find.text('Slide Normalisasi BCNF'), findsOneWidget);
        },
        onEnChecked: () {
          expect(find.text('Course Details'), findsOneWidget);
          expect(find.text('Course Page'), findsOneWidget);
          expect(find.text('Grades'), findsOneWidget);
          expect(find.text('Participants'), findsOneWidget);
          expect(find.text('Forum & News'), findsOneWidget);
          expect(find.text('SPADA Attendance Sessions'), findsOneWidget);
          expect(find.textContaining('Tasks & Quizzes'), findsOneWidget);
          expect(find.textContaining('Course Materials'), findsOneWidget);
          // Data SPADA persis sama:
          expect(find.text('Basis Data Lanjut (20261)'), findsOneWidget);
          expect(find.text('Tugas ER Diagram Kampus'), findsOneWidget);
          expect(find.text('Slide Normalisasi BCNF'), findsOneWidget);
        },
      );

      // 3. CoursesScreen (Deadline Prioritas <-> Priority Deadlines).
      await verifyHarness(
        child: CoursesScreen(site: site),
        onIdChecked: (_) {
          expect(find.text('Deadline Prioritas'), findsOneWidget);
          expect(find.text('Tugas ER Diagram Kampus'), findsOneWidget);
        },
        onEnChecked: () {
          expect(find.text('Priority Deadlines'), findsOneWidget);
          expect(find.text('Tugas ER Diagram Kampus'), findsOneWidget);
        },
      );

      // 4. ServicesHubScreen & TermsScreen & AuthLockScreen + NotificationChannels.
      await verifyHarness(
        child: const ServicesHubScreen(),
        onIdChecked: (_) {
          expect(find.text('Layanan'), findsOneWidget);
          expect(find.text('Pemantauan baterai & sistem'), findsOneWidget);
          expect(find.text('Estimasi Konsumsi'), findsOneWidget);
          expect(
            NotificationChannels.displaySoundLabel(
              NotificationChannels.soundUrgent,
            ),
            AppStrings.forLanguage(AppLanguage.id).soundUrgentLabel,
          );
        },
        onEnChecked: () {
          expect(find.text('Services'), findsOneWidget);
          expect(find.text('Battery & system monitor'), findsOneWidget);
          expect(find.text('Estimated Usage'), findsOneWidget);
          expect(
            NotificationChannels.displaySoundLabel(
              NotificationChannels.soundUrgent,
            ),
            AppStrings.forLanguage(AppLanguage.en).soundUrgentLabel,
          );
          expect(
            NotificationChannels.displaySoundLabel(
              NotificationChannels.soundUrgent,
            ),
            isNot(AppStrings.forLanguage(AppLanguage.id).soundUrgentLabel),
          );
        },
      );

      await verifyHarness(
        child: const TermsScreen(isOnboardingGate: false),
        onIdChecked: (_) {
          expect(find.text('S&K'), findsOneWidget);
          expect(find.text('Ketentuan Penggunaan'), findsOneWidget);
        },
        onEnChecked: () {
          expect(find.text('T&C'), findsOneWidget);
          expect(find.text('Terms of Use'), findsOneWidget);
        },
      );

      final lockVault = _MemVaultService(
        initial: const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
          biometricEnabled: true,
          languageCode: 'id',
        ),
      );
      late WidgetRef lockRef;
      await tester.pumpWidget(
        wrapWithReactiveApp(
          vault: lockVault,
          home: Consumer(
            builder: (context, ref, _) {
              lockRef = ref;
              return const AuthLockScreen();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Akses SPADA terkunci'), findsOneWidget);
      await lockRef
          .read(appLanguageProvider.notifier)
          .setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.text('SPADA access locked'), findsOneWidget);
      await lockRef
          .read(appLanguageProvider.notifier)
          .setLanguage(AppLanguage.id);
      await tester.pumpAndSettle();

      // 5. AppShell bottom navbar labels & active state sync cleanly too.
      final shellRefKey = GlobalKey();
      await tester.pumpWidget(
        wrapWithReactiveApp(
          vault: vault,
          home: KeyedSubtree(key: shellRefKey, child: const AppShell()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Presensi'), findsOneWidget);
      expect(find.text('Layanan'), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byKey(shellRefKey)),
      );
      await container
          .read(appLanguageProvider.notifier)
          .setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Attendance'), findsOneWidget);
      expect(find.text('Services'), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'pergantian bahasa di Settings memudar halus (cross-fade) tanpa lonjakan mendadak saat animasi aktif',
        (tester) async {
      final vault = _MemVaultService(
        initial: const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
          languageCode: 'id',
        ),
      );
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        wrapWithReactiveApp(
          vault: vault,
          disableAnimations: false,
          home: SettingsScreen(site: site),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('settings_language_toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('settings_language_toggle')),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('settings_language_opt_en')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('settings_language_opt_en')),
      );

      // Frame pertama pasca tap memulai cross-dissolve simultan pada teks (tanpa kilatan flash redup seluruh layar).
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final outOpacity = tester
          .widget<FadeTransition>(
            find
                .ancestor(
                  of: find.text('Setting'),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;
      final inOpacity = tester
          .widget<FadeTransition>(
            find
                .ancestor(
                  of: find.text('Settings'),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;
      expect(outOpacity, lessThan(0.95));
      expect(outOpacity, greaterThan(0.05));
      expect(inOpacity, lessThan(0.95));
      expect(inOpacity, greaterThan(0.05));
      // Pastikan pembungkus card utama di dalam SettingsScreen tidak didim/diflash.
      expect(
        find.ancestor(
          of: find.byType(SwitchListTile),
          matching: find.descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(FadeTransition),
          ),
        ),
        findsNothing,
      );

      // Usai koreografi (220ms+): teks berbahasa Inggris penuh & tersimpan.
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
      expect((await vault.readSecurityConfig()).languageCode, 'en');

      // Regresi: langsung ganti balik ke Indonesia tanpa keluar dari menu Setting -> wajib berhasil!
      await tester.tap(
        find.byKey(const ValueKey<String>('settings_language_opt_id')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Setting'), findsOneWidget);
      expect(find.text('Bahasa'), findsOneWidget);
      expect((await vault.readSecurityConfig()).languageCode, 'id');

      // Tukar ke Inggris lagi berturut-turut untuk pastikan bebas lock status animasi.
      await tester.tap(
        find.byKey(const ValueKey<String>('settings_language_opt_en')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
      expect((await vault.readSecurityConfig()).languageCode, 'en');
      expect(tester.takeException(), isNull);
    });
  });
}

class _TestRootHost extends ConsumerWidget {
  const _TestRootHost({
    required this.viewport,
    this.disableAnimations = true,
    required this.home,
  });

  final Size viewport;
  final bool disableAnimations;
  final Widget home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<AsyncValue<AppSecurityConfig>>(appSecurityConfigProvider,
        (_, next) {
      final cfg = next.value;
      if (cfg != null) {
        ref.read(themeModeProvider.notifier).syncFromConfig(cfg);
        ref.read(appLanguageProvider.notifier).syncFromConfig(cfg);
      }
    });
    final themeMode = ref.watch(themeModeProvider);
    final lang = ref.watch(appLanguageProvider);
    AppStrings.setCurrent(lang);
    final l10n = AppStrings.forLanguage(lang);

    return AppStringsScope(
      strings: l10n,
      child: MaterialApp(
        locale: Locale(lang.code),
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: themeMode,
        themeAnimationDuration: Duration.zero,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: disableAnimations,
            size: viewport,
          ),
          child: child ?? const SizedBox.shrink(),
        ),
        home: home,
      ),
    );
  }
}
