import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/app.dart';
import 'package:webvault/core/constants/app_constants.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/notifications/custom_sound_channel.dart';
import 'package:webvault/core/security/biometric_gate.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/security/screen_security_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/custom_sound.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/spada_user_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/http_form_reauth_runner.dart';
import 'package:webvault/engine/background/keep_alive_worker.dart';
import 'package:webvault/engine/moodle/spada_profile_service.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/providers/tutorial_provider.dart';
import 'package:webvault/presentation/screens/app_shell.dart';
import 'package:webvault/presentation/screens/attendance_hub_screen.dart';
import 'package:webvault/presentation/screens/course_detail_screen.dart';
import 'package:webvault/presentation/screens/credentials_screen.dart';
import 'package:webvault/presentation/screens/profile_detail_screen.dart';
import 'package:webvault/presentation/screens/profile_screen.dart';
import 'package:webvault/presentation/screens/services_hub_screen.dart';
import 'package:webvault/presentation/screens/settings_screen.dart';
import 'package:webvault/presentation/screens/terms_screen.dart';

class _MemVaultService extends SecureVaultService {
  _MemVaultService([this.config = const AppSecurityConfig()]);

  AppSecurityConfig config;
  int? _lastUnlockedAtMs;
  int writes = 0;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async => config;

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig next) async {
    config = next;
    writes++;
  }

  @override
  Future<int?> readLastUnlockedAtMs() async => _lastUnlockedAtMs;

  @override
  Future<void> writeLastUnlockedAtMs(int timestampMs) async {
    _lastUnlockedAtMs = timestampMs;
  }

  @override
  Future<void> clearLastUnlockedAtMs() async {
    _lastUnlockedAtMs = null;
  }
}

class _StubServiceStatusNotifier extends ServiceStatusNotifier {
  _StubServiceStatusNotifier([this.initialRunning = true, this.onRunningChanged]);

  final bool initialRunning;
  final ValueChanged<bool>? onRunningChanged;

  @override
  ServiceStatusState build() => ServiceStatusState(
        isRunning: initialRunning,
        activeSiteCount: 1,
        notificationGranted: true,
        batteryOptimizationIgnored: true,
        exactAlarmGranted: true,
        engineMode: WatchdogEngineMode.ecoSleep,
        batteryMode: WatchdogBatteryMode.saver,
      );

  @override
  Future<bool> start() async {
    state = state.copyWith(isRunning: true);
    onRunningChanged?.call(true);
    return true;
  }

  @override
  Future<bool> startFromTutorialSkip() async {
    state = state.copyWith(isRunning: true);
    onRunningChanged?.call(true);
    return true;
  }

  @override
  Future<void> toggle() async {
    final next = !state.isRunning;
    state = state.copyWith(isRunning: next);
    onRunningChanged?.call(next);
  }

  @override
  Future<void> applyCheckPreset(BackgroundCheckPreset preset) async {
    state = state.copyWith(
      engineMode: preset.engineMode,
      batteryMode: preset.batteryMode,
    );
  }
}

class _StubSiteListNotifier extends SiteListNotifier {
  _StubSiteListNotifier(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[_site];
}

class _NoopScreenSecurity extends ScreenSecurityChannel {
  @override
  Future<bool> enable() async => true;

  @override
  Future<bool> restore({required bool globalFlagSecure}) async => true;
}

class _MemSiteRepo extends SiteRepository {
  _MemSiteRepo(
    _MemVaultService vault, {
    List<SiteCredentials>? seedCredentials,
  }) : super(AppDatabase(), vault) {
    if (seedCredentials != null && seedCredentials.isNotEmpty) {
      _items.addAll(seedCredentials);
      _defaultUser = seedCredentials.first.username;
    }
  }

  final List<SiteProfile> _sites = <SiteProfile>[];
  final List<SiteCredentials> _items = <SiteCredentials>[];
  String? _defaultUser;

  @override
  Future<List<SiteProfile>> getAll() async =>
      List<SiteProfile>.unmodifiable(_sites);

  @override
  Future<List<SiteProfile>> getActive() async =>
      _sites.where((s) => s.isActive).toList(growable: false);

  @override
  Future<SiteProfile> create(
    SiteProfile profile, {
    SiteCredentials? credentials,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final saved = profile.copyWith(createdAt: now, updatedAt: now);
    _sites.add(saved);
    return saved;
  }

  @override
  Future<SavedCredentialsBook> readCredentialsBook(String siteId) async =>
      SavedCredentialsBook(
        items: List<SiteCredentials>.unmodifiable(_items),
        defaultUsername: _defaultUser,
      );

  @override
  Future<SavedCredentialsBook> setDefaultCredential(
    String siteId,
    String username,
  ) async {
    if (_items.any((c) => c.username == username)) {
      _defaultUser = username;
    }
    return readCredentialsBook(siteId);
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async => null;

  @override
  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> meta) async {}
}

class _MemAcademicRepo extends AcademicRepository {
  _MemAcademicRepo() : super(AppDatabase());

  @override
  Future<List<CustomSound>> getCustomSounds() async => const <CustomSound>[];
}

class _FakeCustomSoundChannel extends CustomSoundChannel {
  final StreamController<String> _done = StreamController<String>.broadcast();

  @override
  Stream<String> get onPreviewCompleted => _done.stream;

  @override
  Future<bool?> probeUrgentVolumePolicyAccess() async => false;

  @override
  Future<bool> canOverrideUrgentVolume() async => false;

  @override
  Future<bool> previewSound(String sound) async => true;

  @override
  Future<void> stopPreview() async {}
}

class _StubBiometricGate extends BiometricGate {
  @override
  Future<BiometricResult> authenticate({
    String reason = 'Verifikasi identitas untuk membuka SPADA UPNYK',
  }) async =>
      BiometricResult.success;
}

class _StubProfileService extends SpadaProfileService {
  _StubProfileService(
    SiteRepository sites,
    this._profile, {
    this.pendingProfileFuture,
  }) : super(
          sites: sites,
          keepAlive: KeepAliveWorker(sites),
          reauthRunner: HttpFormReauthRunner(
            sites: sites,
            circuitBreaker: CircuitBreaker(),
          ),
        );

  final SpadaUserProfile? _profile;
  final Future<SpadaUserProfile?>? pendingProfileFuture;

  @override
  Future<SpadaUserProfile?> fetchProfile(
    SiteProfile site, {
    bool allowReauth = true,
  }) async =>
      pendingProfileFuture != null ? await pendingProfileFuture : _profile;
}

void _expectNoYellowUnderlineInOverlay(WidgetTester tester) {
  final overlay = find.byKey(const ValueKey<String>('tutorial_callout_card'));
  if (overlay.evaluate().isEmpty) return;

  final materialAncestors = find.ancestor(
    of: overlay,
    matching: find.byType(Material),
  );
  expect(materialAncestors, findsWidgets);

  for (final e in find
      .descendant(of: overlay, matching: find.byType(RichText))
      .evaluate()) {
    final rt = e.widget as RichText;
    void checkSpan(InlineSpan span) {
      if (span is TextSpan) {
        final dec = span.style?.decoration;
        expect(dec, isNot(TextDecoration.underline));
        expect(dec, isNot(TextDecoration.combine([TextDecoration.underline])));
        if (span.children != null) {
          for (final child in span.children!) {
            checkSpan(child);
          }
        }
      }
    }

    checkSpan(rt.text);
  }
}

Future<void> _pumpFrames(
  WidgetTester tester, [
  Duration total = const Duration(milliseconds: 520),
]) async {
  const step = Duration(milliseconds: 65);
  var elapsed = Duration.zero;
  while (elapsed < total) {
    await tester.pump(step);
    elapsed += step;
  }
}

void main() {
  final site = SpadaPreset.createProfile(id: 'spada-tutorial-test');
  final now = DateTime.now().millisecondsSinceEpoch;
  final course = SiteCourse(
    id: 'c1',
    siteId: site.id,
    remoteCourseId: 101,
    shortname: 'IF-261-IMK',
    fullname: 'Interaksi Manusia dan Komputer',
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
      title: 'Worksheet Kelompok',
      itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=5001',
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
  final session = AttendanceSessionWithCourse(
    course: course,
    session: AttendanceSession(
      id: 'att-1',
      siteId: site.id,
      courseId: course.id,
      cmid: '888',
      startAt: now - 1800000,
      endAt: now + 1800000,
      description: 'Pertemuan 5',
      statusText: 'Present',
      canSubmitNow: false,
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
      endMinute: 9 * 60 + 40,
      leadMinutes: 5,
    ),
  );
  const profileDetails = SpadaUserProfile(
    fullName: 'Nandito Setyawan',
    fields: <SpadaProfileField>[
      SpadaProfileField(
        key: 'email',
        label: 'Email',
        value: '124240083@student.upnyk.ac.id',
        section: SpadaProfileSection.identity,
      ),
    ],
  );

  ProviderScope buildFullApp({
    required _MemVaultService vault,
    required bool loggedIn,
    bool withSavedCredential = true,
    bool initialAutoSyncRunning = false,
    ValueChanged<bool>? onAutoSyncChanged,
    Future<SpadaUserProfile?>? pendingProfileFuture,
  }) {
    final activeSite = site.copyWith(
      authStatus: loggedIn ? AuthStatus.active : AuthStatus.unknown,
    );
    final repo = _MemSiteRepo(
      vault,
      seedCredentials: withSavedCredential
          ? <SiteCredentials>[
              SiteCredentials(
                username: '124240083',
                password: 'secret-password',
                displayName: 'Nandito Setyawan',
                updatedAt: now,
              ),
            ]
          : null,
    );
    final account = SpadaAccountSnapshot(
      site: activeSite,
      isLoggedIn: loggedIn,
      username: loggedIn ? '124240083' : null,
      displayName: loggedIn ? 'Nandito Setyawan' : null,
      profileDetails: loggedIn ? profileDetails : null,
      hasSavedCredentials: loggedIn && withSavedCredential,
    );

    return ProviderScope(
      key: UniqueKey(),
      overrides: [
        startupSplashEnabledProvider.overrideWithValue(false),
        powerSnapshotLifecycleProvider.overrideWithValue(null),
        secureVaultProvider.overrideWithValue(vault),
        screenSecurityChannelProvider.overrideWithValue(_NoopScreenSecurity()),
        biometricGateProvider.overrideWithValue(_StubBiometricGate()),
        customSoundChannelProvider.overrideWithValue(_FakeCustomSoundChannel()),
        academicRepositoryProvider.overrideWithValue(_MemAcademicRepo()),
        siteRepositoryProvider.overrideWithValue(repo),
        spadaProfileServiceProvider.overrideWithValue(
          _StubProfileService(
            repo,
            profileDetails,
            pendingProfileFuture: pendingProfileFuture,
          ),
        ),
        serviceStatusProvider.overrideWith(
          () => _StubServiceStatusNotifier(
            initialAutoSyncRunning,
            onAutoSyncChanged,
          ),
        ),
        siteListProvider.overrideWith(() => _StubSiteListNotifier(activeSite)),
        spadaSiteProvider.overrideWith((ref) async => activeSite),
        spadaAccountProvider.overrideWith((ref) async => account),
        courseSummariesProvider.overrideWith(
          (ref, arg) async =>
              loggedIn ? <CourseSummary>[summary] : const <CourseSummary>[],
        ),
        siteTasksProvider.overrideWith(
          (ref, arg) async =>
              loggedIn ? <CourseTaskWithCourse>[task] : const [],
        ),
        siteSchedulesProvider.overrideWith(
          (ref, id) async =>
              loggedIn ? <AttendanceScheduleWithCourse>[schedule] : const [],
        ),
        siteAttendanceSessionsProvider.overrideWith(
          (ref, id) async =>
              loggedIn ? <AttendanceSessionWithCourse>[session] : const [],
        ),
        unreadInboxCountProvider.overrideWith((ref, id) async => 0),
        notificationInboxProvider.overrideWith((ref, id) async => const []),
        courseDetailProvider.overrideWith(
          (ref, id) async => CourseDetailData(
            course: course,
            items: <CourseItem>[task.item],
            sessions: <AttendanceSession>[session.session],
            schedules: <AttendanceSchedule>[schedule.schedule],
          ),
        ),
      ],
      child: const WebVaultApp(),
    );
  }

  test('AppSecurityConfig default gagal-tertutup dan round-trip S&K + tutorial', () {
    const def = AppSecurityConfig();
    expect(def.termsAccepted, isFalse);
    expect(def.termsAcceptedAt, 0);
    expect(def.preLoginTutorialDone, isFalse);
    expect(def.postLoginTutorialDone, isFalse);
    expect(def.autoSyncConfigured, isFalse);

    final parsedMissing = AppSecurityConfig.fromMap(const <String, dynamic>{});
    expect(parsedMissing.termsAccepted, isFalse);
    expect(parsedMissing.preLoginTutorialDone, isFalse);
    expect(parsedMissing.postLoginTutorialDone, isFalse);
    expect(parsedMissing.autoSyncConfigured, isFalse);

    final parsedLegacyCompleted = AppSecurityConfig.fromMap(
      const <String, dynamic>{'postLoginTutorialDone': true},
    );
    expect(parsedLegacyCompleted.autoSyncConfigured, isTrue);

    final updated = def.copyWith(
      termsAccepted: true,
      termsAcceptedAt: 1700000000000,
      preLoginTutorialDone: true,
      postLoginTutorialDone: true,
      autoSyncConfigured: true,
    );
    final roundTrip = AppSecurityConfig.fromMap(updated.toMap());
    expect(roundTrip.termsAccepted, isTrue);
    expect(roundTrip.termsAcceptedAt, 1700000000000);
    expect(roundTrip.preLoginTutorialDone, isTrue);
    expect(roundTrip.postLoginTutorialDone, isTrue);
    expect(roundTrip.autoSyncConfigured, isTrue);
  });

  testWidgets(
    'Setting menampilkan baris S&K tanpa subjudul di bawah Log Sesi, dan TermsScreen mengunci centang tanpa versi APK',
    (tester) async {
      final vault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: true,
          termsAcceptedAt: 1700000000000,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(vault),
            serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: SettingsScreen(site: site),
          ),
        ),
      );
      await _pumpFrames(tester);

      final settingsScroll = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('S&K'),
        180,
        scrollable: settingsScroll.first,
      );

      final logSesiFinder = find.text('Log Sesi');
      final skFinder = find.text('S&K');
      expect(logSesiFinder, findsOneWidget);
      expect(skFinder, findsOneWidget);
      expect(find.text('Tentang Aplikasi'), findsNothing);
      expect(
        tester.getTopLeft(skFinder).dy,
        greaterThan(tester.getTopLeft(logSesiFinder).dy),
      );

      await tester.ensureVisible(skFinder);
      await _pumpFrames(tester, const Duration(milliseconds: 200));
      await tester.tap(skFinder);
      await _pumpFrames(tester);

      expect(find.byType(TermsScreen), findsOneWidget);
      expect(find.text('SPADA UPNYK (Unofficial)'), findsOneWidget);
      expect(find.text('Dikembangkan oleh Nandito Setyawan'), findsOneWidget);
      expect(find.text('github.com/nanditosetyawan'), findsOneWidget);
      expect(find.text('Salin'), findsNothing);
      expect(
        find.textContaining('0.1.0'),
        findsNothing,
      );

      // Mengetuk baris GitHub tetap menyalin URL walau label "Salin" dihapus.
      String? copiedUrl;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedUrl = (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.text('github.com/nanditosetyawan'));
      await _pumpFrames(tester, const Duration(milliseconds: 200));
      expect(copiedUrl, 'https://github.com/nanditosetyawan');
      expect(find.text('Tautan GitHub disalin ke papan klip.'), findsOneWidget);
      ScaffoldMessenger.of(
        tester.element(find.byType(TermsScreen)),
      ).clearSnackBars();
      await _pumpFrames(tester, const Duration(milliseconds: 120));

      // Ikon SPADA berada di sebelah kiri SPADA UPNYK (Unofficial) dengan padding simetris.
      final titleText = find.text('SPADA UPNYK (Unofficial)');
      final appIconImg = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName ==
                'assets/images/app_icons/app_icon_default.png',
      );
      expect(appIconImg, findsOneWidget);
      expect(
        tester.getTopRight(appIconImg).dx,
        lessThanOrEqualTo(tester.getTopLeft(titleText).dx),
      );

      // Kotak centang terkunci berada di dalam card Ketentuan Penggunaan & tidak dapat di-uncheck.
      final lockedBox = find.byKey(
        const ValueKey<String>('terms_locked_checkbox'),
      );
      expect(lockedBox, findsOneWidget);
      await tester.ensureVisible(lockedBox);
      await _pumpFrames(tester, const Duration(milliseconds: 200));
      final semBefore = tester.getSemantics(lockedBox);
      expect(semBefore.flagsCollection.isChecked, ui.CheckedState.isTrue);
      await tester.tap(lockedBox);
      await _pumpFrames(tester, const Duration(milliseconds: 200));
      final semAfter = tester.getSemantics(lockedBox);
      expect(semAfter.flagsCollection.isChecked, ui.CheckedState.isTrue);
    },
  );

  testWidgets(
    'Peluncuran pertama memunculkan S&K gate gagal-tertutup, layout rata kiri, layer rapi, & animasi morph biru -> loading -> centang hijau',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final vault = _MemVaultService(
        const AppSecurityConfig(
          biometricEnabled: false,
          termsAccepted: false,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
        ),
      );

      await tester.pumpWidget(
        buildFullApp(vault: vault, loggedIn: false),
      );
      await _pumpFrames(tester);

      expect(find.byType(TermsScreen), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);
      expect(tester.takeException(), isNull);

      // Judul dan subjudul rata kiri (bukan center), dan ikon SPADA di kiri SPADA UPNYK.
      final gateTitle = find.text('Syarat & Ketentuan');
      final gateSub = find.text('Baca & setujui sebelum melanjutkan');
      expect(tester.getTopLeft(gateTitle).dx, lessThanOrEqualTo(24.0));
      expect(tester.getTopLeft(gateSub).dx, lessThanOrEqualTo(24.0));
      final iconImg = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName ==
                'assets/images/app_icons/app_icon_default.png',
      );
      expect(iconImg, findsOneWidget);
      expect(
        tester.getTopRight(iconImg).dx,
        lessThanOrEqualTo(
          tester.getTopLeft(find.text('SPADA UPNYK (Unofficial)')).dx,
        ),
      );

      // Checkbox berada satu layer di dalam card Ketentuan Penggunaan, bukan kotak putih bawah terpisah.
      final termsCard = find
          .ancestor(
            of: find.text('Ketentuan Penggunaan'),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).color ==
                      AppColors.surfaceCard,
            ),
          )
          .first;
      expect(
        find.descendant(
          of: termsCard,
          matching: find.byKey(const ValueKey<String>('terms_gate_checkbox')),
        ),
        findsOneWidget,
      );
      // Tombol Setuju & Lanjutkan berada di atas canvas bgCanvas tanpa slab latar putih sendiri.
      final continueBtn = find.byKey(
        const ValueKey<String>('terms_continue_button'),
      );
      expect(
        find.ancestor(
          of: continueBtn,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).color == AppColors.surfaceCard,
          ),
        ),
        findsNothing,
      );

      // Upaya Android Back tidak dapat mem-bypass gate.
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, const Duration(milliseconds: 200));
      expect(find.byType(TermsScreen), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);

      // Tombol Setuju & Lanjutkan sebelum dicentang tidak membuka aplikasi.
      await tester.tap(continueBtn);
      await _pumpFrames(tester, const Duration(milliseconds: 200));
      expect(vault.config.termsAccepted, isFalse);
      expect(find.byType(AppShell), findsNothing);

      // Centang -> warna kotak menjadi accentBlue (bukan hitam inkDark).
      final gateCheckbox = find.byKey(
        const ValueKey<String>('terms_gate_checkbox'),
      );
      await tester.ensureVisible(gateCheckbox);
      await _pumpFrames(tester, const Duration(milliseconds: 120));
      await tester.tap(gateCheckbox);
      await _pumpFrames(tester, const Duration(milliseconds: 220));
      final blueCheckFill = find.descendant(
        of: gateCheckbox,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == AppColors.accentBlue,
        ),
      );
      expect(blueCheckFill, findsOneWidget);
      final blackCheckFill = find.descendant(
        of: gateCheckbox,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == AppColors.inkDark,
        ),
      );
      expect(blackCheckFill, findsNothing);

      // Ketuk Lanjutkan -> menyusut ke kanan menjadi lingkaran biru + spinner (belum langsung pindah).
      await tester.tap(continueBtn);
      await _pumpFrames(tester, const Duration(milliseconds: 290));
      expect(find.byType(TermsScreen), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);
      final spinnerFinder = find.byKey(
        const ValueKey<String>('terms_btn_loading_spinner'),
      );
      expect(spinnerFinder, findsOneWidget);
      final shrinkingCircle = find.descendant(
        of: continueBtn,
        matching: find.byType(AnimatedContainer),
      );
      expect(tester.getSize(shrinkingCircle).width, lessThan(60.0));
      expect(tester.getSize(shrinkingCircle).height, closeTo(48.0, 2.0));

      // Berlanjut menjadi lingkaran hijau tua (deadlineSuccessText) + centang putih.
      await _pumpFrames(tester, const Duration(milliseconds: 240));
      expect(
        find.byKey(const ValueKey<String>('terms_btn_success_check')),
        findsOneWidget,
      );
      final greenCircle = find.descendant(
        of: continueBtn,
        matching: find.byWidgetPredicate(
          (w) =>
              w is AnimatedContainer &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color ==
                  AppColors.deadlineSuccessText,
        ),
      );
      expect(greenCircle, findsOneWidget);

      // Setelah animasi centang selesai, masuk mulus ke AppShell.
      await _pumpFrames(tester, const Duration(milliseconds: 900));
      expect(vault.config.termsAccepted, isTrue);
      expect(vault.config.termsAcceptedAt, greaterThan(0));
      expect(find.byType(AppShell), findsOneWidget);
    },
  );

  testWidgets(
    'Tutorial Fase 1 (sebelum login): memblokir klik di luar area, SKIP berfungsi, dan memandu 4 navbar -> Portal Home',
    (tester) async {
      // Uji alur lengkap 6 langkah pra-login.
      final vault = _MemVaultService(
        const AppSecurityConfig(
          biometricEnabled: false,
          termsAccepted: true,
          preLoginTutorialDone: false,
          postLoginTutorialDone: true,
        ),
      );
      await tester.pumpWidget(
        buildFullApp(vault: vault, loggedIn: false),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      expect(find.text('1/6'), findsNothing);
      expect(find.text('Ketuk'), findsNothing);
      _expectNoYellowUnderlineInOverlay(tester);
      final skipBtn = find.byKey(const ValueKey<String>('tutorial_skip_button'));
      expect(skipBtn, findsOneWidget);
      expect(find.descendant(of: skipBtn, matching: find.text('SKIP')), findsOneWidget);
      expect(
        find.descendant(
          of: skipBtn,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Text &&
                w.style?.fontFamily == AppTextStyles.brandFontFamily &&
                w.style?.decoration == TextDecoration.none,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: skipBtn,
          matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString().contains('AppSvgIcon') || w is Icon,
          ),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: skipBtn,
          matching: find.byType(DecoratedBox),
        ),
        findsNothing,
      );
      expect(
        find.text('Ketuk menu Home untuk ringkasan tugas & matkul.'),
        findsOneWidget,
      );
      // Kartu redundan 'Hubungkan akun SPADA Anda' telah dihapus di beranda.
      expect(find.text('Hubungkan akun SPADA Anda'), findsNothing);
      expect(find.text('Masuk ke Portal SPADA'), findsNothing);

      // Klik di luar area sorotan (kanvas kosong) tidak memicu apa pun & tetap di langkah Home.
      await tester.tapAt(const Offset(30, 140));
      await _pumpFrames(tester, const Duration(milliseconds: 250));
      expect(
        find.text('Ketuk menu Home untuk ringkasan tugas & matkul.'),
        findsOneWidget,
      );

      // Langkah 1: Home -> Langkah 2: Presensi
      await tester.tap(find.byKey(TutorialTargets.keyOf(TutorialTargetId.navHome)));
      await _pumpFrames(tester);
      expect(
        find.text('Ketuk Presensi untuk cek absensi aktif & jadwal.'),
        findsOneWidget,
      );

      // Langkah 2: Presensi -> pindah tab 1 -> Langkah 3: Layanan
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.navAttendance)),
      );
      await _pumpFrames(tester);
      expect(find.byType(AttendanceHubScreen), findsOneWidget);
      expect(
        find.text('Ketuk Layanan untuk memantau baterai & perangkat.'),
        findsOneWidget,
      );

      // Langkah 3: Layanan -> pindah tab 2 -> Langkah 4: Login/Akun
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.navServices)),
      );
      await _pumpFrames(tester);
      expect(find.byType(ServicesHubScreen), findsOneWidget);
      expect(
        find.text('Ketuk Akun untuk masuk, kredensial, dan setelan.'),
        findsOneWidget,
      );

      // Langkah 4: Login/Akun -> pindah tab 3 -> Langkah 5: Kembali ke Beranda
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.navProfile)),
      );
      await _pumpFrames(tester);
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(
        find.text('Ketuk Home untuk membuka pintu masuk SPADA.'),
        findsOneWidget,
      );

      // Langkah 5: Kembali ke Beranda -> pindah tab 0 -> Langkah 6: Portal SPADA
      await tester.tap(find.byKey(TutorialTargets.keyOf(TutorialTargetId.navHome)));
      await _pumpFrames(tester);
      expect(find.text('Portal SPADA'), findsOneWidget);
      expect(
        find.text('Ketuk portal ini untuk masuk ke akun SPADA dulu.'),
        findsOneWidget,
      );

      // Ketuk Portal Website -> preLoginTutorialDone tersimpan & overlay selesai.
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.homePortalCard)),
      );
      await _pumpFrames(tester);
      expect(vault.config.preLoginTutorialDone, isTrue);
      expect(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
        findsNothing,
      );

      // Uji tombol Skip pada sesi terpisah.
      final skipVault = _MemVaultService(
        const AppSecurityConfig(
          biometricEnabled: false,
          termsAccepted: true,
          preLoginTutorialDone: false,
          postLoginTutorialDone: true,
        ),
      );
      await tester.pumpWidget(
        buildFullApp(vault: skipVault, loggedIn: false),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      expect(
        find.text('Ketuk menu Home untuk ringkasan tugas & matkul.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
      );
      await _pumpFrames(tester);
      expect(skipVault.config.preLoginTutorialDone, isTrue);
      expect(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Tutorial Fase 2 (sesudah login) pada layar sempit 300x640 melewati seluruh 17 langkah Profil -> Setting -> Notifikasi -> Data Diri -> Presensi -> Home (tahan deadline -> matkul) tanpa overflow',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final vault = _MemVaultService(
        const AppSecurityConfig(
          biometricEnabled: false,
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: false,
        ),
      );

      await tester.pumpWidget(
        buildFullApp(
          vault: vault,
          loggedIn: true,
          withSavedCredential: true,
          initialAutoSyncRunning: false,
        ),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      // Langkah 1: Navbar Profile (tanpa label nomor langkah 1/17)
      expect(find.text('1/17'), findsNothing);
      expect(find.text('Menu Profil'), findsOneWidget);
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.navProfile)),
      );
      await _pumpFrames(tester);
      expect(find.byType(ProfileScreen), findsOneWidget);

      // Langkah 2: Kredensial row
      expect(find.text('Kredensial'), findsWidgets);
      expect(
        find.text('Ketuk Kredensial untuk kelola akun anti logout.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileCredentialsRow)),
      );
      await _pumpFrames(tester);
      expect(find.byType(CredentialsScreen), findsOneWidget);

      // Langkah 3: Short-tap kartu kredensial dicegah, lalu tekan tahan membuka fokus edit
      expect(find.text('Tekan & Tahan Kartu'), findsOneWidget);
      final credTile = find.byKey(
        TutorialTargets.keyOf(TutorialTargetId.credentialsItemTarget),
      );
      await tester.tap(credTile);
      await _pumpFrames(tester, const Duration(milliseconds: 250));
      expect(find.text('Tekan & Tahan Kartu'), findsOneWidget);
      await tester.longPress(credTile);
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey<String>('credential-fly-edit-button')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('credential-blur-backdrop')),
      );
      await _pumpFrames(tester);

      // Langkah 4: Kembali dari Kredensial
      expect(
        find.text('Ketuk tombol kembali menuju menu Profil.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.credentialsBackBtn)),
      );
      await _pumpFrames(tester);

      // Langkah 5: Setting row
      expect(
        find.text('Ketuk Setting untuk mesin latar dan notifikasi.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileSettingsRow)),
      );
      await _pumpFrames(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);

      // Langkah 6: Auto-Cek Latar awal OFF (Mesin tersembunyi), diketuk -> ON & Mesin turun mulus
      expect(find.text('6/17'), findsNothing);
      expect(
        find.text('Ketuk sakelar untuk menyalakan cek otomatis di latar.'),
        findsOneWidget,
      );
      expect(find.text('Mesin'), findsNothing);
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.settingsAutoSyncSwitch)),
      );
      await _pumpFrames(tester);

      // Langkah 7: Mesin
      expect(find.text('Mesin Pemindai'), findsOneWidget);
      expect(find.text('Mesin'), findsOneWidget);
      await tester.tap(find.text('Sedang'));
      await _pumpFrames(tester);

      // Langkah 8: Notifikasi row
      expect(
        find.text('Ketuk Notifikasi untuk lihat contoh setelan suara.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.settingsNotifRow)),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      // Langkah 9: Contoh kategori di dalam sheet Notifikasi
      expect(find.text('Contoh Kategori'), findsOneWidget);
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.notifCategoryExample)),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      // Langkah 10: SoundPickerSheet terbuka bebas tanpa paksa ubah nada -> tutup langsung kembali ke Settings Back!
      expect(find.text('Pilih File Audio (MP3/WAV)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('tutorial_sound_sheet_close')),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      // Langkah 11: Otomatis kembali ke Settings & sorot Back
      expect(find.text('Kembali ke Profil'), findsOneWidget);
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.settingsBackBtn)),
      );
      await _pumpFrames(tester);

      // Langkah 12: Ketuk Kartu Profil -> Data Diri
      expect(
        find.text('Ketuk kartu profil ini untuk lihat data diri Anda.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileDataCard)),
      );
      await _pumpFrames(tester);
      expect(find.byType(ProfileDetailScreen), findsOneWidget);

      // Langkah 13: Kembali dari Data Diri
      expect(
        find.text('Data Diri lengkap ada di sini. Ketuk kembali.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileDetailBackBtn)),
      );
      await _pumpFrames(tester);

      // Langkah 14: Ketuk Presensi
      expect(
        find.text('Ketuk Presensi untuk melihat sesi & jadwal aktif.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.navAttendance)),
      );
      await _pumpFrames(tester);
      expect(find.byType(AttendanceHubScreen), findsOneWidget);

      // Langkah 15: Kembali ke Home
      expect(
        find.text('Kembali ke Home untuk cek deadline & matkul.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.navHome)),
      );
      await _pumpFrames(tester);

      // Langkah 16: Short-tap Deadline dicegah -> Long-press membuka Mark Done overlay
      expect(find.text('Mark Done Deadline'), findsOneWidget);
      final deadlineCard = find.byKey(
        TutorialTargets.keyOf(TutorialTargetId.homeDeadlineTarget),
      );
      await tester.tap(deadlineCard);
      await _pumpFrames(tester, const Duration(milliseconds: 250));
      expect(find.text('Mark Done Deadline'), findsOneWidget);
      await tester.longPress(deadlineCard);
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey<String>('deadline-blur-backdrop')),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(150, 32));
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      // Langkah 17: Card Mata Kuliah -> membuka CourseDetailScreen & tutorial tuntas!
      expect(
        find.text('Ketuk kartu matkul untuk materi, tugas, nilai, & peserta.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.homeCourseTarget)),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      expect(find.byType(CourseDetailScreen), findsOneWidget);
      expect(vault.config.postLoginTutorialDone, isTrue);
      expect(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Instalasi pertama menonaktifkan Kunci biometrik / PIN sampai user menyalakan sendiri',
    (tester) async {
      expect(AppConstants.defaultBiometricEnabled, isFalse);
      expect(const AppSecurityConfig().biometricEnabled, isFalse);

      final vault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
        ),
      );
      await tester.pumpWidget(buildFullApp(vault: vault, loggedIn: true));
      await _pumpFrames(tester);

      // Langsung masuk ke AppShell tanpa layar kunci biometrik.
      expect(find.byType(AppShell), findsOneWidget);

      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.navProfile)),
      );
      await _pumpFrames(tester);

      final keamanan = find.text('Keamanan');
      await tester.ensureVisible(keamanan);
      await _pumpFrames(tester, const Duration(milliseconds: 200));
      await tester.tap(keamanan);
      await _pumpFrames(tester);

      final switchFinder = find.widgetWithText(
        SwitchListTile,
        'Kunci biometrik / PIN',
      );
      await tester.ensureVisible(switchFinder);
      await _pumpFrames(tester, const Duration(milliseconds: 200));
      expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);

      // User menyalakan sendiri -> tersimpan true di Keystore.
      await tester.tap(switchFinder);
      await _pumpFrames(tester);
      expect(vault.config.biometricEnabled, isTrue);
    },
  );

  testWidgets(
    'Anti-bocor & Force-Stop: Phase 1 selesai/skip tanpa login -> tutup paksa -> buka ulang tidak mengulang Phase 1, lalu login -> Phase 2 muncul dan hanya sekali seumur hidup',
    (tester) async {
      // 1. Buka pertama setelah setuju S&K (belum login): Phase 1 muncul -> SKIP.
      var autoSyncRunning = false;
      final vault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: false,
          postLoginTutorialDone: false,
        ),
      );
      await tester.pumpWidget(
        buildFullApp(
          vault: vault,
          loggedIn: false,
          initialAutoSyncRunning: false,
          onAutoSyncChanged: (v) => autoSyncRunning = v,
        ),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      expect(
        find.text('Ketuk menu Home untuk ringkasan tugas & matkul.'),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
      );
      await _pumpFrames(tester);
      expect(vault.config.preLoginTutorialDone, isTrue);
      expect(vault.config.postLoginTutorialDone, isFalse);

      // 2. Simulasi paksa berhenti & buka ulang aplikasi TANPA login:
      //    Phase 1 TIDAK boleh muncul lagi.
      await tester.pumpWidget(
        buildFullApp(
          vault: vault,
          loggedIn: false,
          initialAutoSyncRunning: false,
          onAutoSyncChanged: (v) => autoSyncRunning = v,
        ),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      expect(
        find.text('Ketuk menu Home untuk ringkasan tugas & matkul.'),
        findsNothing,
      );
      expect(find.text('Menu Profil'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
        findsNothing,
      );

      // 3. Simulasi paksa berhenti lalu login pertama kali:
      //    Phase 2 wajib tetap muncul walau Phase 1 tadi di-SKIP.
      await tester.pumpWidget(
        buildFullApp(
          vault: vault,
          loggedIn: true,
          initialAutoSyncRunning: false,
          onAutoSyncChanged: (v) => autoSyncRunning = v,
        ),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      expect(find.text('Menu Profil'), findsOneWidget);
      expect(autoSyncRunning, isFalse);

      // SKIP Phase 2 -> postLoginTutorialDone tersimpan true & Auto-Cek Latar otomatis ON!
      await tester.tap(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
      );
      await _pumpFrames(tester);
      expect(vault.config.postLoginTutorialDone, isTrue);
      expect(autoSyncRunning, isTrue);
      expect(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
        findsNothing,
      );

      // 4. Logout & login ulang sesudahnya tidak pernah memicu tutorial lagi.
      await tester.pumpWidget(buildFullApp(vault: vault, loggedIn: false));
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      expect(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
        findsNothing,
      );

      await tester.pumpWidget(buildFullApp(vault: vault, loggedIn: true));
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      expect(
        find.byKey(const ValueKey<String>('tutorial_skip_button')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Auto-Cek Latar OFF menyembunyikan Mesin secara smooth & mematikannya saat tutorial melompati Mesin ke Notifikasi',
    (tester) async {
      final vault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            secureVaultProvider.overrideWithValue(vault),
            serviceStatusProvider.overrideWith(
              () => _StubServiceStatusNotifier(false),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: SettingsScreen(site: site),
          ),
        ),
      );
      await _pumpFrames(tester);

      // Awalnya OFF -> dropdown Mesin tersembunyi.
      expect(find.text('Auto-Cek Latar'), findsOneWidget);
      expect(find.text('Mesin'), findsNothing);
      expect(find.text('Sedang'), findsNothing);

      // Nyalakan -> dropdown Mesin terbuka ke bawah.
      await tester.tap(find.text('Auto-Cek Latar'));
      await _pumpFrames(tester);
      expect(find.text('Mesin'), findsOneWidget);
      expect(find.text('Sedang'), findsOneWidget);

      // Matikan kembali -> dropdown Mesin naik ke atas dan hilang.
      await tester.tap(find.text('Auto-Cek Latar'));
      await _pumpFrames(tester);
      expect(find.text('Mesin'), findsNothing);
      expect(find.text('Sedang'), findsNothing);

      // Dalam tutorial: Auto-Cek Latar wajib dipaksa ON agar bisa lanjut ke Mesin.
      // Jika sempat berawal ON lalu dimatikan, tutorial tetap menahan di Auto-Cek Latar
      // hingga dinyalakan ON kembali, lalu lanjut ke Mesin Pemindai.
      final tutVault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: false,
        ),
      );
      await tester.pumpWidget(
        buildFullApp(
          vault: tutVault,
          loggedIn: true,
          initialAutoSyncRunning: true,
        ),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.navProfile)),
      );
      await _pumpFrames(tester);
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileCredentialsRow)),
      );
      await _pumpFrames(tester);
      await tester.longPress(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.credentialsItemTarget)),
      );
      await _pumpFrames(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('credential-blur-backdrop')),
      );
      await _pumpFrames(tester);
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.credentialsBackBtn)),
      );
      await _pumpFrames(tester);
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileSettingsRow)),
      );
      await _pumpFrames(tester);

      expect(
        find.text('Ketuk sakelar untuk menyalakan cek otomatis di latar.'),
        findsOneWidget,
      );
      expect(find.text('Mesin'), findsOneWidget);
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.settingsAutoSyncSwitch)),
      );
      await _pumpFrames(tester);
      expect(find.text('Mesin'), findsNothing);
      // Tetap di langkah Auto-Cek Latar sampai sakelar dinyalakan ON kembali.
      expect(
        find.text('Ketuk sakelar untuk menyalakan cek otomatis di latar.'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.settingsAutoSyncSwitch)),
      );
      await _pumpFrames(tester);
      expect(find.text('Mesin'), findsOneWidget);
      expect(find.text('Mesin Pemindai'), findsOneWidget);
    },
  );

  testWidgets(
    'Data Diri menunda tutorial saat masih loading, muncul setelah selesai load, dan tutup dini melanjutkan ke Presensi tanpa macet',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Future<void> advanceToProfileDataStep() async {
        await tester.tap(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.navProfile)),
        );
        await _pumpFrames(tester);
        await tester.tap(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileCredentialsRow)),
        );
        await _pumpFrames(tester);
        await tester.longPress(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.credentialsItemTarget)),
        );
        await _pumpFrames(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('credential-blur-backdrop')),
        );
        await _pumpFrames(tester);
        await tester.tap(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.credentialsBackBtn)),
        );
        await _pumpFrames(tester);
        await tester.tap(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileSettingsRow)),
        );
        await _pumpFrames(tester);
        await tester.tap(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.settingsAutoSyncSwitch)),
        );
        await _pumpFrames(tester);
        await tester.tap(find.text('Sedang'));
        await _pumpFrames(tester);
        await tester.tap(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.settingsNotifRow)),
        );
        await _pumpFrames(tester, const Duration(milliseconds: 700));
        await tester.tap(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.notifCategoryExample)),
        );
        await _pumpFrames(tester, const Duration(milliseconds: 700));
        await tester.tap(
          find.byKey(const ValueKey<String>('tutorial_sound_sheet_close')),
        );
        await _pumpFrames(tester, const Duration(milliseconds: 700));
        await tester.tap(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.settingsBackBtn)),
        );
        await _pumpFrames(tester);
      }

      // Bagian A: Menunggu loading selesai + jeda singkat sebelum spotlight Kembali muncul.
      final completer = Completer<SpadaUserProfile?>();
      final vault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: false,
        ),
      );
      await tester.pumpWidget(
        buildFullApp(
          vault: vault,
          loggedIn: true,
          pendingProfileFuture: completer.future,
        ),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      await advanceToProfileDataStep();

      // Masuk ke Data Diri saat fetchProfile masih loading -> spotlight Kembali BELUM muncul.
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileDataCard)),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 900));
      expect(find.byType(ProfileDetailScreen), findsOneWidget);
      expect(
        find.text('Data Diri lengkap ada di sini. Ketuk kembali.'),
        findsNothing,
      );

      // Selesaikan loading -> tunggu >320ms agar jeda setelah selesai muat terlewati -> spotlight muncul!
      completer.complete(profileDetails);
      await _pumpFrames(tester, const Duration(milliseconds: 520));
      expect(
        find.text('Data Diri lengkap ada di sini. Ketuk kembali.'),
        findsOneWidget,
      );

      // Bagian B: User menutup Data Diri SEBELUM loading selesai -> lanjut mulus ke Presensi.
      final earlyCompleter = Completer<SpadaUserProfile?>();
      final earlyVault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: false,
        ),
      );
      await tester.pumpWidget(
        buildFullApp(
          vault: earlyVault,
          loggedIn: true,
          pendingProfileFuture: earlyCompleter.future,
        ),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 700));

      await advanceToProfileDataStep();
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.profileDataCard)),
      );
      await _pumpFrames(tester, const Duration(milliseconds: 300));
      expect(find.byType(ProfileDetailScreen), findsOneWidget);
      expect(
        find.text('Data Diri lengkap ada di sini. Ketuk kembali.'),
        findsNothing,
      );

      // Tekan Back Android lebih cepat dari selesainya loading.
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester);
      expect(find.byType(ProfileDetailScreen), findsNothing);
      expect(
        find.text('Ketuk Presensi untuk melihat sesi & jadwal aktif.'),
        findsOneWidget,
      );
    },
  );

  test('SiteListNotifier.add tidak memaksa autoSyncConfigured aktif pada instalasi awal', () async {
    final vault = _MemVaultService(const AppSecurityConfig(autoSyncConfigured: false));
    final repo = _MemSiteRepo(vault);
    final container = ProviderContainer(
      overrides: [
        secureVaultProvider.overrideWithValue(vault),
        siteRepositoryProvider.overrideWithValue(repo),
        serviceStatusProvider.overrideWith(() => _StubServiceStatusNotifier(false)),
      ],
    );
    addTearDown(container.dispose);

    await container.read(siteListProvider.future);
    await container
        .read(siteListProvider.notifier)
        .add(SpadaPreset.createProfile(id: 'spada-add-test'));
    expect(vault.config.autoSyncConfigured, isFalse);
  });

  testWidgets(
    'Force-Stop di tengah Phase 1 dan di tengah Phase 2 dianggap belum selesai sehingga tutorial diminta ulang saat dibuka lagi',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final vault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: false,
          postLoginTutorialDone: false,
        ),
      );
      await tester.pumpWidget(buildFullApp(vault: vault, loggedIn: false));
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      await tester.tap(find.byKey(TutorialTargets.keyOf(TutorialTargetId.navHome)));
      await _pumpFrames(tester);
      expect(
        find.text('Ketuk Presensi untuk cek absensi aktif & jadwal.'),
        findsOneWidget,
      );
      // Keluar paksa di tengah Phase 1 (belum SKIP / selesai).
      expect(vault.config.preLoginTutorialDone, isFalse);

      await tester.pumpWidget(buildFullApp(vault: vault, loggedIn: false));
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      expect(
        find.text('Ketuk menu Home untuk ringkasan tugas & matkul.'),
        findsOneWidget,
      );

      // Login, jalankan Phase 2 sampai Kredensial lalu keluar paksa sebelum selesai/SKIP.
      await tester.pumpWidget(buildFullApp(vault: vault, loggedIn: true));
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      await tester.tap(
        find.byKey(TutorialTargets.keyOf(TutorialTargetId.navProfile)),
      );
      await _pumpFrames(tester);
      expect(
        find.text('Ketuk Kredensial untuk kelola akun anti logout.'),
        findsOneWidget,
      );
      expect(vault.config.postLoginTutorialDone, isFalse);

      // Buka ulang sesudah paksa berhenti -> Phase 2 wajib diminta ulang sejak awal!
      await tester.pumpWidget(buildFullApp(vault: vault, loggedIn: true));
      await _pumpFrames(tester, const Duration(milliseconds: 700));
      expect(find.text('Menu Profil'), findsOneWidget);
      expect(vault.config.postLoginTutorialDone, isFalse);
    },
  );

  testWidgets(
    'TermsScreen onboarding & Setting S&K tetap rapi tanpa overflow pada layar sempit 300x640',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(300, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final vault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: false,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
        ),
      );
      await tester.pumpWidget(buildFullApp(vault: vault, loggedIn: false));
      await _pumpFrames(tester);
      expect(find.byType(TermsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      final lockedVault = _MemVaultService(
        const AppSecurityConfig(
          termsAccepted: true,
          termsAcceptedAt: 1700000000000,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            secureVaultProvider.overrideWithValue(lockedVault),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const TermsScreen(isOnboardingGate: false),
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('S&K'), findsOneWidget);
      expect(find.text('Ketentuan Penggunaan'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
