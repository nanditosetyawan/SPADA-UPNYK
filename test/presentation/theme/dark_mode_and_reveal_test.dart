import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/app.dart';
import 'package:webvault/core/constants/app_constants.dart';
import 'package:webvault/core/constants/notification_channels.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/notifications/custom_sound_channel.dart';
import 'package:webvault/core/security/biometric_gate.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/security/screen_security_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/telemetry/chipset_image_cache.dart';
import 'package:webvault/core/telemetry/chipset_visual_resolver.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/core/theme/theme_channel.dart';
import 'package:webvault/core/utils/app_icon_channel.dart';
import 'package:webvault/core/utils/speech_search_channel.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_forum.dart';
import 'package:webvault/data/models/course_grade_item.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_participant.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/custom_sound.dart';
import 'package:webvault/data/models/notification_inbox_item.dart';
import 'package:webvault/data/models/notification_rule.dart';
import 'package:webvault/data/models/power_telemetry.dart';
import 'package:webvault/data/models/session_log_entry.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/spada_calendar_event.dart';
import 'package:webvault/data/models/spada_user_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_rule_repository.dart';
import 'package:webvault/data/repositories/power_telemetry_repository.dart';
import 'package:webvault/data/repositories/session_log_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/http_form_reauth_runner.dart';
import 'package:webvault/engine/background/keep_alive_worker.dart';
import 'package:webvault/engine/moodle/spada_profile_service.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/providers/tutorial_provider.dart';
import 'package:webvault/presentation/screens/app_icon_picker_screen.dart';
import 'package:webvault/presentation/screens/attendance_hub_screen.dart';
import 'package:webvault/presentation/screens/auth_lock_screen.dart';
import 'package:webvault/presentation/screens/course_detail_screen.dart';
import 'package:webvault/presentation/screens/course_forum_screen.dart';
import 'package:webvault/presentation/screens/course_grades_screen.dart';
import 'package:webvault/presentation/screens/course_participants_screen.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';
import 'package:webvault/presentation/screens/credentials_screen.dart';
import 'package:webvault/presentation/screens/device_specs_screen.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/screens/notification_inbox_screen.dart';
import 'package:webvault/presentation/screens/notification_rules_screen.dart';
import 'package:webvault/presentation/screens/permissions_onboarding_screen.dart';
import 'package:webvault/presentation/screens/profile_detail_screen.dart';
import 'package:webvault/presentation/screens/profile_screen.dart';
import 'package:webvault/presentation/screens/services_hub_screen.dart';
import 'package:webvault/presentation/screens/session_logs_screen.dart';
import 'package:webvault/presentation/screens/settings_screen.dart';
import 'package:webvault/presentation/screens/terms_screen.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/course_banner_card.dart';
import 'package:webvault/presentation/widgets/glow_search_bar.dart';
import 'package:webvault/presentation/widgets/notification_sound_sheet.dart';
import 'package:webvault/presentation/widgets/soft_components.dart';
import 'package:webvault/presentation/widgets/sound_picker_sheet.dart';
import 'package:webvault/presentation/widgets/spada_sync_dialog.dart';
import 'package:webvault/presentation/widgets/theme_reveal_overlay.dart';
import 'package:webvault/presentation/widgets/voice_search_sheet.dart';

double _relativeLuminance(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _contrastRatio(Color a, Color b) {
  final la = _relativeLuminance(a);
  final lb = _relativeLuminance(b);
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

class _MemVault extends SecureVaultService {
  _MemVault([this.config = const AppSecurityConfig()]);

  AppSecurityConfig config;
  int? lastUnlockedAtMs;
  int writes = 0;
  bool throwOnWrite = false;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async => config;

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig next) async {
    if (throwOnWrite) {
      throw PlatformException(code: 'vault-io', message: 'simulated failure');
    }
    config = next;
    writes++;
  }

  @override
  Future<int?> readLastUnlockedAtMs() async => lastUnlockedAtMs;

  @override
  Future<void> writeLastUnlockedAtMs(int timestampMs) async {
    lastUnlockedAtMs = timestampMs;
  }

  @override
  Future<void> clearLastUnlockedAtMs() async {
    lastUnlockedAtMs = null;
  }
}

class _RecordingThemeChannel extends ThemeChannel {
  final List<bool> calls = <bool>[];
  bool shouldThrow = false;

  @override
  Future<bool> setDarkMode(bool isDark) async {
    calls.add(isDark);
    if (shouldThrow) return false;
    return true;
  }
}

class _NoopScreenSecurity extends ScreenSecurityChannel {
  @override
  Future<bool> enable() async => true;

  @override
  Future<bool> restore({required bool globalFlagSecure}) async => true;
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

  @override
  Future<void> refresh() async {}
}

class _StubSiteListNotifier extends SiteListNotifier {
  _StubSiteListNotifier(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[_site];
}

class _FakeBiometricGate extends BiometricGate {
  @override
  Future<BiometricResult> authenticate({
    String reason = 'Verifikasi identitas untuk membuka SPADA UPNYK',
  }) async =>
      BiometricResult.cancelled;
}

class _StubSiteRepo extends SiteRepository {
  _StubSiteRepo(super.db, super.vault, this._creds);
  final List<SiteCredentials> _creds;

  @override
  Future<SavedCredentialsBook> readCredentialsBook(String siteId) async =>
      SavedCredentialsBook(
        items: _creds,
        defaultUsername: _creds.isEmpty ? null : _creds.first.username,
      );
}

final Uint8List _tinyPng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _FakeAppIconChannel extends AppIconChannel {
  const _FakeAppIconChannel();

  @override
  Future<String?> getActiveIcon() async => AppIconCatalog.defaultId;

  @override
  Future<bool> setActiveIcon(String iconId) async => true;
}

class _FakeCustomSoundChannel extends CustomSoundChannel {
  @override
  Stream<String> get onPreviewCompleted => const Stream<String>.empty();

  @override
  Future<bool?> probeUrgentVolumePolicyAccess() async => true;

  @override
  Future<bool> canOverrideUrgentVolume() async => true;

  @override
  Future<bool> previewSound(String sound) async => true;

  @override
  Future<void> stopPreview() async {}
}

class _StubAcademicRepo extends AcademicRepository {
  _StubAcademicRepo(
    super.db, {
    this.courses = const <SiteCourse>[],
    this.sounds = const <CustomSound>[],
  });
  final List<SiteCourse> courses;
  final List<CustomSound> sounds;

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      courses;

  @override
  Future<List<CustomSound>> getCustomSounds() async => sounds;
}

class _StubNotificationRuleRepo extends NotificationRuleRepository {
  _StubNotificationRuleRepo(super.db, [this._rules = const <NotificationRule>[]]);
  final List<NotificationRule> _rules;

  @override
  Future<List<NotificationRule>> getBySite(String siteId) async => _rules;
}

class _StubSessionLogRepo extends SessionLogRepository {
  _StubSessionLogRepo(super.db, [this._entries = const <SessionLogEntry>[]]);
  final List<SessionLogEntry> _entries;

  @override
  Future<List<SessionLogEntry>> getPage(
    String siteId, {
    int page = 0,
    int pageSize = AppConstants.logPageSize,
  }) async =>
      page == 0 ? _entries : const <SessionLogEntry>[];
}

class _NoopPowerTelemetryRepo extends PowerTelemetryRepository {
  _NoopPowerTelemetryRepo(super.db);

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
}

class _FakeChipsetImageCache extends ChipsetImageCache {
  @override
  Future<Uint8List?> loadForProfile(ChipsetVisualProfile profile) async => null;
}

class _NoopLocalNotificationService extends LocalNotificationService {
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
  Future<void> refreshAppIcon({String? iconId}) async {}
}

class _StubSpadaProfileService extends SpadaProfileService {
  _StubSpadaProfileService({
    required super.sites,
    required super.keepAlive,
    required super.reauthRunner,
    required this.profile,
  });

  final SpadaUserProfile profile;

  @override
  Future<SpadaUserProfile?> fetchProfile(
    SiteProfile site, {
    bool allowReauth = true,
  }) async =>
      profile;
}

class _StubSpadaSyncService extends SpadaSyncService {
  _StubSpadaSyncService({
    required super.sites,
    required super.academicRepo,
    required this.completer,
    super.localNotifs,
  });

  final Completer<SpadaSyncOutcome> completer;

  @override
  Future<SpadaSyncOutcome> syncSite(
    SiteProfile site, {
    bool forceFullScan = true,
    Duration fullScanMinAge = AppConstants.fullCourseScanInterval,
    bool includePastSemesters = false,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) =>
      completer.future;
}

class _FakeSpeechSearchChannel extends SpeechSearchChannel {
  const _FakeSpeechSearchChannel(this._stream);
  final Stream<SpeechStreamEvent> _stream;

  @override
  Stream<SpeechStreamEvent> get events => _stream;

  @override
  Future<bool> isStreamAvailable() async => true;

  @override
  Future<bool> startStream({String locale = 'id-ID'}) async => true;

  @override
  Future<void> stopStream() async {}

  @override
  Future<void> cancelStream() async {}
}

void main() {
  group('AppPalette.dark layered elevation & WCAG AA contrast', () {
    const p = AppPalette.dark;

    test('permukaan gelap bertingkat (tidak pure black) & pelat PNG terang', () {
      expect(p.isDark, isTrue);
      expect(p.bgCanvas, isNot(Colors.black));
      expect(p.surfaceCard, isNot(p.bgCanvas));
      expect(p.surfaceElevated, isNot(p.surfaceCard));
      expect(p.surfaceInput, isNot(p.surfaceCard));
      expect(p.mediaPlateBg.computeLuminance(), greaterThan(0.7));
      expect(AppTheme.dark().brightness, Brightness.dark);
      expect(AppTheme.dark().scaffoldBackgroundColor, p.bgCanvas);
      expect(AppTheme.dark().extension<AppPalette>(), p);
    });

    test('seluruh pasangan teks & lencana semantik Mode Gelap lulus AA >= 4.5:1', () {
      expect(_contrastRatio(p.textPrimary, p.bgCanvas), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.textPrimary, p.surfaceCard), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.textPrimary, p.surfaceElevated), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.textOnInput, p.surfaceInput), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.textSecondary, p.bgCanvas), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.textSecondary, p.surfaceCard), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.textSecondary, p.surfaceInput), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.textMuted, p.bgCanvas), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.textMuted, p.surfaceCard), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.accentBlueFg, p.surfaceCard), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.accentBlueFg, p.infoBg), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.onAccentWhite, p.accentBlue), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.successFg, p.successBg), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.warningFg, p.warningBg), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.dangerFg, p.dangerBg), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.infoFg, p.infoBg), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.deadlineSuccessText, p.surfaceCard), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(p.deadlineWarningIcon, p.deadlineWashAmber), greaterThanOrEqualTo(4.5));

      for (final rawAccent in <Color>[
        AppColors.accentBlue,
        AppColors.accentPurple,
        AppColors.accentPink,
        AppColors.accentOrange,
        AppColors.accentSky,
      ]) {
        expect(
          _contrastRatio(p.resolveCategoryFg(rawAccent), p.surfaceCard),
          greaterThanOrEqualTo(4.5),
          reason: 'resolveCategoryFg($rawAccent) contrast on dark card',
        );
      }
    });
  });

  group('Persistence & zero-flash Frame-1 startup', () {
    test('AppSecurityConfig serialisasi themeMode & normalisasi nilai tidak dikenal', () {
      const def = AppSecurityConfig();
      expect(def.themeMode, 'light');
      expect(def.isDarkMode, isFalse);

      final dark = AppSecurityConfig.fromMap(const <String, dynamic>{
        'themeMode': 'DARK',
        'termsAccepted': true,
      });
      expect(dark.themeMode, 'dark');
      expect(dark.isDarkMode, isTrue);
      expect(dark.toMap()['themeMode'], 'dark');

      final fallback = AppSecurityConfig.fromMap(const <String, dynamic>{
        'themeMode': 'sepia',
      });
      expect(fallback.themeMode, 'light');
      expect(fallback.isDarkMode, isFalse);
    });

    test('ThemeChannel menangani MissingPluginException tanpa crash', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const ch = MethodChannel('webvault/theme_missing_test');
      const bridge = ThemeChannel(channel: ch);
      expect(await bridge.setDarkMode(true), isFalse);
    });

    testWidgets(
      'WebVaultApp me-render Frame 1 langsung Gelap bila initialSecurityConfigProvider bertema dark (tanpa flash putih)',
      (tester) async {
        final vault = _MemVault(
          const AppSecurityConfig(
            termsAccepted: true,
            themeMode: 'dark',
            preLoginTutorialDone: true,
            postLoginTutorialDone: true,
          ),
        );
        final channel = _RecordingThemeChannel();
        final site = SpadaPreset.createProfile(id: 'spada-frame1-dark')
            .copyWith(authStatus: AuthStatus.active);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              powerSnapshotLifecycleProvider.overrideWithValue(null),
              initialSecurityConfigProvider.overrideWithValue(vault.config),
              secureVaultProvider.overrideWithValue(vault),
              themeChannelProvider.overrideWithValue(channel),
              screenSecurityChannelProvider
                  .overrideWithValue(_NoopScreenSecurity()),
              serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
              siteListProvider.overrideWith(() => _StubSiteListNotifier(site)),
              spadaSiteProvider.overrideWith((ref) async => site),
              spadaAccountProvider.overrideWith(
                (ref) async => SpadaAccountSnapshot(
                  site: site,
                  isLoggedIn: true,
                  username: '124240083',
                  displayName: 'Nandito Setyawan',
                  hasSavedCredentials: true,
                ),
              ),
            ],
            child: const WebVaultApp(),
          ),
        );

        // Periksa tepat pada frame ke-1 (sebelum animasi shader selesai).
        final matApp = tester.widget<MaterialApp>(
          find.byKey(const ValueKey<String>('main_app')),
        );
        expect(matApp.themeMode, ThemeMode.dark);
        expect(matApp.themeAnimationDuration, Duration.zero);

        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
        final scaffoldFinder = find.byType(Scaffold).first;
        final resolvedTheme = Theme.of(tester.element(scaffoldFinder));
        expect(resolvedTheme.brightness, Brightness.dark);
        expect(resolvedTheme.scaffoldBackgroundColor, AppPalette.dark.bgCanvas);
      },
    );
  });

  group('SettingsScreen toggle & ThemeRevealHost radial wave', () {
    Widget buildSettingsTestApp({
      required _MemVault vault,
      required _RecordingThemeChannel channel,
      required SiteProfile site,
      bool disableAnimations = false,
      Duration revealDuration = const Duration(milliseconds: 540),
    }) {
      return ProviderScope(
        overrides: [
          initialSecurityConfigProvider.overrideWithValue(vault.config),
          secureVaultProvider.overrideWithValue(vault),
          themeChannelProvider.overrideWithValue(channel),
          serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
          spadaAccountProvider.overrideWith(
            (ref) async => SpadaAccountSnapshot(
              site: site,
              isLoggedIn: false,
            ),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final mode = ref.watch(themeModeProvider);
            final activeTheme =
                mode == ThemeMode.dark ? AppTheme.dark() : AppTheme.light();
            return MediaQuery(
              data: MediaQueryData(
                size: const Size(390, 844),
                disableAnimations: disableAnimations,
              ),
              child: ThemeRevealHost(
                isDark: mode == ThemeMode.dark,
                duration: revealDuration,
                child: MaterialApp(
                  theme: AppTheme.light(),
                  darkTheme: AppTheme.dark(),
                  themeMode: mode,
                  themeAnimationDuration: Duration.zero,
                  home: Theme(
                    data: activeTheme,
                    child: SettingsScreen(site: site),
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    testWidgets(
      'Penempatan tepat di bawah Icon Aplikasi, Terang+Sun <-> Gelap+Moon di kanan teks, klik area penuh & keyboard, plus gelombang radial tepat dari pusat ikon',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final vault = _MemVault(const AppSecurityConfig(themeMode: 'light'));
        final channel = _RecordingThemeChannel();
        final site = SpadaPreset.createProfile(id: 'spada-settings-toggle');

        await tester.pumpWidget(
          buildSettingsTestApp(vault: vault, channel: channel, site: site),
        );
        await tester.pumpAndSettle();

        final iconAplikasiFinder = find.text('Icon Aplikasi');
        final toggleFinder =
            find.byKey(const ValueKey<String>('settings_theme_toggle'));
        expect(iconAplikasiFinder, findsOneWidget);
        expect(toggleFinder, findsOneWidget);
        expect(find.text('Tema'), findsNothing);
        expect(find.text('Terang'), findsOneWidget);
        expect(find.text('Gelap'), findsNothing);

        final iconRowTop = tester.getTopLeft(iconAplikasiFinder).dy;
        final toggleRect = tester.getRect(toggleFinder);
        expect(toggleRect.top, greaterThan(iconRowTop));

        final sunFinder = find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.sun,
        );
        expect(sunFinder, findsOneWidget);
        final terangRight = tester.getTopRight(find.text('Terang')).dx;
        final sunCenter = tester.getCenter(sunFinder);
        expect(sunCenter.dx, greaterThanOrEqualTo(terangRight));

        // Pastikan ikon matahari tidak dibungkus Container lingkaran berwarna (tanpa background).
        final coloredCircleAncestor = find.ancestor(
          of: sunFinder,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).shape == BoxShape.circle &&
                (w.decoration! as BoxDecoration).color != null,
          ),
        );
        expect(coloredCircleAncestor, findsNothing);

        // Pastikan InkWell toggle tidak menimbulkan blok/percikan gelap saat ditekan.
        final toggleInk = tester.widget<InkWell>(toggleFinder);
        expect(toggleInk.splashFactory, NoSplash.splashFactory);
        expect(toggleInk.highlightColor, Colors.transparent);
        expect(toggleInk.hoverColor, Colors.transparent);
        expect(toggleInk.splashColor, Colors.transparent);

        // Ketuk sisi teks kiri ("Terang") — bukan hanya ikon — memicu gelombang dari koordinat ikon.
        await tester.tapAt(Offset(toggleRect.left + 12, toggleRect.center.dy));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));

        final revealHost = ThemeRevealHost.of(tester.element(toggleFinder));
        expect(revealHost.lastOrigin, isNotNull);
        expect((revealHost.lastOrigin!.dx - sunCenter.dx).abs(), lessThan(2.0));
        expect((revealHost.lastOrigin!.dy - sunCenter.dy).abs(), lessThan(2.0));
        expect(
          find.byKey(const ValueKey<String>('theme_reveal_wave')),
          findsOneWidget,
        );

        await tester.pump(const Duration(milliseconds: 180));
        expect(find.text('Gelap'), findsOneWidget);
        expect(find.text('Terang'), findsNothing);
        expect(
          find.byWidgetPredicate(
            (w) => w is AppSvgIcon && w.asset == AppIcons.moon,
          ),
          findsOneWidget,
        );

        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('theme_reveal_wave')),
          findsNothing,
        );
        expect(vault.config.themeMode, 'dark');
        expect(channel.calls, <bool>[true]);

        // Rapid repeated taps: 3x ketukan cepat tidak macet atau leak ui.Image.
        for (var i = 0; i < 3; i++) {
          await tester.tap(toggleFinder);
          await tester.pump(const Duration(milliseconds: 45));
        }
        await tester.pumpAndSettle();
        expect(vault.config.themeMode, 'light');
        expect(
          find.byKey(const ValueKey<String>('theme_reveal_wave')),
          findsNothing,
        );

        // Uji aktivasi keyboard (fokus InkWell lalu tekan Enter).
        final inkFocus = Focus.of(tester.element(find.text('Terang')));
        inkFocus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(vault.config.themeMode, 'dark');
        expect(find.text('Gelap'), findsOneWidget);
      },
    );

    testWidgets(
      'Reduced motion (disableAnimations: true) beralih seketika tanpa CustomPaint gelombang radial',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final vault = _MemVault(const AppSecurityConfig(themeMode: 'light'));
        final channel = _RecordingThemeChannel();
        final site = SpadaPreset.createProfile(id: 'spada-reduce-motion');

        await tester.pumpWidget(
          buildSettingsTestApp(
            vault: vault,
            channel: channel,
            site: site,
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey<String>('settings_theme_toggle')));
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('theme_reveal_wave')),
          findsNothing,
        );
        expect(find.text('Gelap'), findsOneWidget);
        expect(vault.config.themeMode, 'dark');
      },
    );

    testWidgets(
      'Menonaktifkan TickerMode saat gelombang radial aktif menghentikan animasi & melepas snapshot',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final vault = _MemVault(const AppSecurityConfig(themeMode: 'light'));
        final channel = _RecordingThemeChannel();
        final site = SpadaPreset.createProfile(id: 'spada-ticker-mode');
        final tickerEnabled = ValueNotifier<bool>(true);
        addTearDown(tickerEnabled.dispose);

        await tester.pumpWidget(
          ValueListenableBuilder<bool>(
            valueListenable: tickerEnabled,
            builder: (_, enabled, __) => TickerMode(
              enabled: enabled,
              child: buildSettingsTestApp(
                vault: vault,
                channel: channel,
                site: site,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final toggleFinder =
            find.byKey(const ValueKey<String>('settings_theme_toggle'));
        await tester.tap(toggleFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));

        final revealHost = ThemeRevealHost.of(tester.element(toggleFinder));
        expect(revealHost.isAnimating, isTrue);
        expect(
          find.byKey(const ValueKey<String>('theme_reveal_wave')),
          findsOneWidget,
        );

        // Simulasikan halaman masuk latar (TickerMode -> false).
        tickerEnabled.value = false;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));

        expect(revealHost.isAnimating, isFalse);
        expect(
          find.byKey(const ValueKey<String>('theme_reveal_wave')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Error penyimpanan vault tidak mematahkan perubahan tema UI saat ini',
      (tester) async {
        final vault = _MemVault()..throwOnWrite = true;
        final channel = _RecordingThemeChannel()..shouldThrow = true;
        final container = ProviderContainer(
          overrides: [
            initialSecurityConfigProvider.overrideWithValue(vault.config),
            secureVaultProvider.overrideWithValue(vault),
            themeChannelProvider.overrideWithValue(channel),
          ],
        );
        addTearDown(container.dispose);

        await container.read(themeModeProvider.notifier).toggle();
        expect(container.read(themeModeProvider), ThemeMode.dark);
        expect(channel.calls, <bool>[true]);
      },
    );
  });

  group('Multi-screen & subpage Dark Mode rendering (300x640 narrow & 390x844)', () {
    for (final size in <Size>[const Size(300, 640), const Size(390, 844)]) {
      testWidgets(
        'Seluruh halaman utama & sub-halaman merender bersih di Mode Gelap pada ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final now = DateTime.now().millisecondsSinceEpoch;
          final site = SpadaPreset.createProfile(id: 'spada-dark-smoke')
              .copyWith(authStatus: AuthStatus.active);
          final vault = _MemVault(
            const AppSecurityConfig(
              termsAccepted: true,
              themeMode: 'dark',
              preLoginTutorialDone: true,
              postLoginTutorialDone: true,
            ),
          );
          final course = SiteCourse(
            id: 'spada-dark-smoke:101',
            siteId: site.id,
            remoteCourseId: 101,
            shortname: '26121124124210403SI-A',
            fullname: 'Desain Pengalaman Pengguna SI-B (20261)',
            semesterCode: '20261',
            viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=101',
            attendanceUrl: 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=9',
            baselineSyncedAt: now,
          );
          final taskItem = CourseItem(
            id: 't1',
            siteId: site.id,
            courseId: course.id,
            remoteCmid: '9001',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'Evaluasi Heuristik',
            dueAt: now + const Duration(hours: 3).inMilliseconds,
            firstSeenAt: now - 3600000,
            updatedAt: now,
          );
          final matItem = CourseItem(
            id: 'm1',
            siteId: site.id,
            courseId: course.id,
            remoteCmid: '9002',
            moduleType: 'resource',
            category: CourseItemCategory.material,
            title: 'Slide Pertemuan 1',
            sectionName: 'Pertemuan 1',
            firstSeenAt: now - 7200000,
            updatedAt: now,
          );
          final taskWithCourse = CourseTaskWithCourse(
            course: course,
            pendingCountInCourse: 1,
            item: taskItem,
          );
          final summary = CourseSummary(
            course: course,
            totalTasks: 1,
            pendingTasks: 1,
            materialCount: 1,
            scheduleCount: 1,
            nextDueAt: taskItem.dueAt,
            nextDueTitle: taskItem.title,
          );
          final attSession = AttendanceSession(
            id: 's1',
            siteId: site.id,
            courseId: course.id,
            cmid: '9',
            startAt: now - 900000,
            endAt: now + 3600000,
            description: 'Pertemuan 1',
            statusText: 'Dibuka',
            canSubmitNow: true,
          );
          final sessionWithCourse = AttendanceSessionWithCourse(
            course: course,
            session: attSession,
          );
          final scheduleWithCourse = AttendanceScheduleWithCourse(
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
          final detailData = CourseDetailData(
            course: course,
            items: <CourseItem>[taskItem, matItem],
            sessions: <AttendanceSession>[attSession],
            schedules: <AttendanceSchedule>[scheduleWithCourse.schedule],
          );
          final gradeReport = CourseGradeReport(
            courseId: 101,
            courseName: 'Desain Pengalaman Pengguna SI-B (20261)',
            fetchedAt: now,
            courseTotal: const CourseGradeRow(
              id: 'tot',
              title: 'Course total',
              kind: CourseGradeRowKind.courseTotal,
              level: 1,
              grade: '92.00',
              range: '0 - 100',
              percentage: '92.00 %',
            ),
            rows: const <CourseGradeRow>[
              CourseGradeRow(
                id: 'r1',
                title: 'Tugas Individu',
                kind: CourseGradeRowKind.item,
                level: 2,
                moduleType: 'assign',
                calculatedWeight: '30.00 %',
                grade: '92.00',
                range: '0 - 100',
                percentage: '92.00 %',
                feedback: 'Struktur sudah sangat baik dan jelas.',
                feedbackImageUrls: <String>['https://spada.upnyk.ac.id/fb.png'],
                contributionToCourseTotal: '27.60 %',
              ),
            ],
          );
          final participantsReport = CourseParticipantsReport(
            courseId: 101,
            courseName: course.fullname,
            totalFound: 2,
            fetchedAt: now,
            participants: const <CourseParticipant>[
              CourseParticipant(
                userId: 1,
                rawName: 'Dosen Pengampu',
                displayName: 'Dosen Pengampu',
                roles: <String>['Teacher'],
                groups: <String>['SI-B'],
                lastAccess: '5 mins 12 secs',
              ),
              CourseParticipant(
                userId: 2,
                rawName: 'Mahasiswa Uji',
                displayName: 'Mahasiswa Uji',
                roles: <String>['Student'],
                groups: <String>['Kelompok 1'],
                lastAccess: '3 days 2 hours',
              ),
            ],
          );

          Future<void> pumpDarkScreen(
            Widget screen, {
            bool wrapInScaffold = false,
          }) async {
            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  powerSnapshotLifecycleProvider.overrideWithValue(null),
                  initialSecurityConfigProvider.overrideWithValue(vault.config),
                  secureVaultProvider.overrideWithValue(vault),
                  biometricGateProvider.overrideWithValue(_FakeBiometricGate()),
                  screenSecurityChannelProvider
                      .overrideWithValue(_NoopScreenSecurity()),
                  serviceStatusProvider
                      .overrideWith(_StubServiceStatusNotifier.new),
                  siteListProvider.overrideWith(() => _StubSiteListNotifier(site)),
                  siteRepositoryProvider.overrideWithValue(
                    _StubSiteRepo(
                      AppDatabase(),
                      vault,
                      <SiteCredentials>[
                        SiteCredentials(
                          username: '124240083',
                          password: 'secret',
                          displayName: 'Nandito',
                          updatedAt: now,
                        ),
                      ],
                    ),
                  ),
                  spadaSiteProvider.overrideWith((ref) async => site),
                  courseSummariesProvider
                      .overrideWith((ref, arg) async => <CourseSummary>[summary]),
                  siteTasksProvider.overrideWith(
                    (ref, arg) async => <CourseTaskWithCourse>[taskWithCourse],
                  ),
                  siteSchedulesProvider.overrideWith(
                    (ref, id) async =>
                        <AttendanceScheduleWithCourse>[scheduleWithCourse],
                  ),
                  siteAttendanceSessionsProvider.overrideWith(
                    (ref, id) async =>
                        <AttendanceSessionWithCourse>[sessionWithCourse],
                  ),
                  powerReport24hProvider.overrideWith(
                    (ref) async => const PowerReport24h(
                      observedHours: 2.0,
                      totalEstimatedMah: 1.45,
                      estimatedBatteryPct: 0.03,
                      batteryCapacityMah: 5000,
                      capacityIsMeasured: true,
                      projected24hMah: 17.4,
                      projected24hPct: 0.35,
                      cpuMah: 0.4,
                      radioMah: 0.9,
                      wakeLockFloorMah: 0.0,
                      keepAliveReqs: 4,
                      restPollReqs: 4,
                      academicSyncCycles: 2,
                      academicHttpReqs: 6,
                      reminderEvals: 2,
                      reauthReqs: 0,
                      watchdogActiveHours: 0.0,
                      wifiEvents: 6,
                      mobileEvents: 0,
                      effectiveCpuMs: 2500,
                      kernelDeltaCpuMs: 2500,
                      appRxBytes: 24000,
                      appTxBytes: 4000,
                      kernelDeltaRxBytes: 24000,
                      kernelDeltaTxBytes: 4000,
                      deviceDischargePct: 2.0,
                      deviceDischargeMah: 100.0,
                      observedDischargeHours: 2.0,
                      hourlySeries: <HourlyPowerPoint>[],
                      liveSnapshot: null,
                    ),
                  ),
                  courseDetailProvider(course.id)
                      .overrideWith((ref) async => detailData),
                  courseGradesProvider((
                    site: site,
                    remoteCourseId: course.remoteCourseId,
                    courseName: course.fullname,
                  )).overrideWith(
                    (ref) async => CourseGradeFetchResult(
                      ok: true,
                      report: gradeReport,
                    ),
                  ),
                  spadaAuthImageBytesProvider((
                    site: site,
                    url: 'https://spada.upnyk.ac.id/fb.png',
                  )).overrideWith((ref) async => _tinyPng),
                  courseParticipantsProvider((
                    site: site,
                    remoteCourseId: course.remoteCourseId,
                    courseName: course.fullname,
                  )).overrideWith(
                    (ref) async => CourseParticipantsFetchResult(
                      ok: true,
                      report: participantsReport,
                    ),
                  ),
                  courseForumsProvider((
                    site: site,
                    remoteCourseId: course.remoteCourseId,
                    courseName: course.fullname,
                  )).overrideWith(
                    (ref) async => CourseForumIndexFetchResult(
                      ok: true,
                      report: CourseForumIndexReport(
                        remoteCourseId: 101,
                        courseName: course.fullname,
                        forums: const <CourseForumInfo>[],
                        fetchedAt: now,
                      ),
                    ),
                  ),
                  notificationInboxProvider(site.id).overrideWith(
                    (ref) async => <NotificationInboxItem>[
                      NotificationInboxItem(
                        id: 'inbox-1',
                        siteId: site.id,
                        origin: NotificationOrigin.appReminder,
                        category: NotificationCategory.task,
                        externalId: 'n1',
                        courseName: course.fullname,
                        title: 'Deadline Mendekat',
                        body: 'Evaluasi Heuristik dalam 3 jam.',
                        createdAt: now,
                        receivedAt: now,
                        expiresAt: now + 86400000,
                      ),
                    ],
                  ),
                  tutorialProvider.overrideWith(TutorialNotifier.new),
                  spadaAccountProvider.overrideWith(
                    (ref) async => SpadaAccountSnapshot(
                      site: site,
                      isLoggedIn: true,
                      username: '124240083',
                      displayName: 'Nandito',
                      hasSavedCredentials: true,
                    ),
                  ),
                ],
                child: MaterialApp(
                  theme: AppTheme.light(),
                  darkTheme: AppTheme.dark(),
                  themeMode: ThemeMode.dark,
                  home: wrapInScaffold
                      ? Builder(
                          builder: (ctx) => Scaffold(
                            backgroundColor: ctx.palette.bgCanvas,
                            body: screen,
                          ),
                        )
                      : screen,
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 220));
            expect(tester.takeException(), isNull);
          }

          await pumpDarkScreen(const HomeScreen(), wrapInScaffold: true);
          expect(
            tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
            AppPalette.dark.bgCanvas,
          );

          await pumpDarkScreen(const AttendanceHubScreen(), wrapInScaffold: true);
          await pumpDarkScreen(const ServicesHubScreen(), wrapInScaffold: true);
          await pumpDarkScreen(const ProfileScreen(), wrapInScaffold: true);
          await pumpDarkScreen(SettingsScreen(site: site));
          expect(
            tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
            AppPalette.dark.bgCanvas,
          );
          await pumpDarkScreen(CourseDetailScreen(site: site, courseId: course.id));
          await pumpDarkScreen(CourseGradesScreen(site: site, course: course));

          final imgContainerFinder = find.descendant(
            of: find.byKey(
              ValueKey<String>(
                'grade_feedback_image_${'https://spada.upnyk.ac.id/fb.png'.hashCode}',
              ),
            ),
            matching: find.byType(Container),
          );
          expect(imgContainerFinder, findsOneWidget);
          final plateContainer = tester.widget<Container>(imgContainerFinder);
          expect(
            (plateContainer.decoration! as BoxDecoration).color,
            AppPalette.dark.mediaPlateBg,
          );

          final fbBox = tester.widget<Container>(
            find.byKey(const ValueKey<String>('grade_feedback_box_r1')),
          );
          expect(
            (fbBox.decoration! as BoxDecoration).color,
            AppPalette.dark.bgCanvas,
          );

          await pumpDarkScreen(CourseParticipantsScreen(site: site, course: course));
          await pumpDarkScreen(CourseForumScreen(site: site, course: course));
          await pumpDarkScreen(CredentialsScreen(site: site));
          await pumpDarkScreen(NotificationInboxScreen(site: site));
          await pumpDarkScreen(const TermsScreen(isOnboardingGate: false));
          await pumpDarkScreen(const AuthLockScreen());
        },
      );
    }
  });

  group('QA audit & remaining Dark Mode screens, modals & contrast checks', () {
    testWidgets(
      'CategoryBadge & PrimaryGradientButton mempertahankan kontras AA >= 4.5:1 di Mode Gelap',
      (tester) async {
        const darkPalette = AppPalette.dark;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              backgroundColor: darkPalette.bgCanvas,
              body: Column(
                children: [
                  CategoryBadge(
                    icon: AppIcons.attendance,
                    color: darkPalette.accentSkyFg,
                  ),
                  CategoryBadge(
                    icon: AppIcons.clock,
                    color: darkPalette.accentOrangeFg,
                  ),
                  CategoryBadge(
                    icon: AppIcons.book,
                    color: darkPalette.accentPinkFg,
                  ),
                  CategoryBadge(
                    icon: AppIcons.usersGroup,
                    color: darkPalette.accentPurpleFg,
                  ),
                  CategoryBadge(
                    icon: AppIcons.document,
                    color: darkPalette.accentBlue,
                  ),
                  PrimaryGradientButton(
                    label: 'Simpan Perubahan',
                    onPressed: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        final badges = tester.widgetList<CategoryBadge>(
          find.byType(CategoryBadge),
        );
        for (final badge in badges) {
          final svg = tester.widget<AppSvgIcon>(
            find.descendant(
              of: find.byWidget(badge),
              matching: find.byType(AppSvgIcon),
            ),
          );
          final expectedColor = badge.color.computeLuminance() > 0.20
              ? const Color(0xFF0D1117)
              : Colors.white;
          expect(svg.color, expectedColor);
          expect(
            _contrastRatio(svg.color!, badge.color),
            greaterThanOrEqualTo(4.5),
            reason: 'CategoryBadge(${badge.color}) dark contrast check',
          );
        }

        final gradientContainer = tester.widget<Container>(
          find.descendant(
            of: find.byType(PrimaryGradientButton),
            matching: find.byType(Container),
          ).first,
        );
        final dec = gradientContainer.decoration! as BoxDecoration;
        final grad = dec.gradient! as LinearGradient;
        expect(grad.colors, <Color>[
          darkPalette.accentBlue,
          darkPalette.accentBlueDark,
        ]);
        for (final stop in grad.colors) {
          expect(
            _contrastRatio(darkPalette.onAccentWhite, stop),
            greaterThanOrEqualTo(4.5),
          );
        }
      },
    );

    testWidgets(
      '_GradesStateView (authExpired & error) di Mode Gelap memakai p.textPrimary / p.textSecondary (>= 4.5:1)',
      (tester) async {
        final site = SpadaPreset.createProfile(id: 'spada-grades-neg');
        final now = DateTime.now().millisecondsSinceEpoch;
        final course = SiteCourse(
          id: 'spada-grades-neg:101',
          siteId: site.id,
          remoteCourseId: 101,
          shortname: '26121124124210403SI-A',
          fullname: 'Audit TI SI-A (20261)',
          semesterCode: '20261',
          viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=101',
          baselineSyncedAt: now,
        );

        for (final res in const <CourseGradeFetchResult>[
          CourseGradeFetchResult(ok: false, authExpired: true),
          CourseGradeFetchResult(ok: false, errorMessage: 'Jaringan gagal'),
        ]) {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                courseGradesProvider((
                  site: site,
                  remoteCourseId: course.remoteCourseId,
                  courseName: course.fullname,
                )).overrideWith((ref) async => res),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                darkTheme: AppTheme.dark(),
                themeMode: ThemeMode.dark,
                home: CourseGradesScreen(site: site, course: course),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 220));
          expect(tester.takeException(), isNull);

          final texts = tester.widgetList<Text>(
            find.descendant(
              of: find.byType(CourseGradesScreen),
              matching: find.byType(Text),
            ),
          );
          expect(texts.length, greaterThanOrEqualTo(2));
          for (final t in texts) {
            final c = t.style?.color;
            if (c != null) {
              expect(c, isNot(AppColors.textPrimary));
              expect(c, isNot(AppColors.textSecondary));
              if (c != AppPalette.dark.accentBlueFg &&
                  c != AppPalette.dark.onAccentWhite &&
                  c != AppPalette.dark.dangerFg) {
                expect(
                  _contrastRatio(c, AppPalette.dark.surfaceCard),
                  greaterThanOrEqualTo(4.5),
                  reason: 'Text "${t.data}" color $c on dark surface',
                );
              }
            }
          }
        }
      },
    );

    for (final size in <Size>[const Size(300, 640), const Size(390, 844)]) {
      testWidgets(
        'Seluruh layar & sheet tambahan (Courses, Calendar, Rules, Specs, IconPicker, ProfileDetail, Logs, Permissions, Sound, Search, SyncModal) bersih pada ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final now = DateTime.now().millisecondsSinceEpoch;
          final site = SpadaPreset.createProfile(id: 'spada-extra-dark')
              .copyWith(authStatus: AuthStatus.active);
          final vault = _MemVault(
            const AppSecurityConfig(
              termsAccepted: true,
              themeMode: 'dark',
              preLoginTutorialDone: true,
              postLoginTutorialDone: true,
            ),
          );
          final db = AppDatabase();
          final siteRepo = _StubSiteRepo(db, vault, const <SiteCredentials>[]);
          final course = SiteCourse(
            id: 'spada-extra-dark:101',
            siteId: site.id,
            remoteCourseId: 101,
            shortname: '26121124124210403SI-A',
            fullname: 'Audit TI SI-A (20261)',
            semesterCode: '20261',
            viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=101',
            baselineSyncedAt: now,
          );
          final academicRepo = _StubAcademicRepo(
            db,
            courses: <SiteCourse>[course],
            sounds: <CustomSound>[
              CustomSound(
                id: 'cs1',
                title: 'Nada Kampus Custom',
                uri: 'content://media/external/audio/1',
                createdAt: now,
              ),
            ],
          );
          final taskItem = CourseItem(
            id: 't1',
            siteId: site.id,
            courseId: course.id,
            remoteCmid: '9001',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'Audit Sistem Informasi',
            dueAt: now + const Duration(hours: 4).inMilliseconds,
            firstSeenAt: now - 3600000,
            updatedAt: now,
          );
          final taskWithCourse = CourseTaskWithCourse(
            course: course,
            pendingCountInCourse: 1,
            item: taskItem,
          );
          final userProfile = SpadaUserProfile(
            fullName: 'Nandito Setyawan',
            username: '124240083',
            userid: '8801',
            email: '124240083@student.upnyk.ac.id',
            fetchedAtMs: now,
            fields: const <SpadaProfileField>[
              SpadaProfileField(
                key: 'prodi',
                label: 'Program Studi',
                value: 'Sistem Informasi',
                section: SpadaProfileSection.identity,
              ),
              SpadaProfileField(
                key: 'city',
                label: 'Kota',
                value: 'Yogyakarta',
                section: SpadaProfileSection.contact,
              ),
            ],
          );
          final speechCtrl = StreamController<SpeechStreamEvent>.broadcast();
          addTearDown(speechCtrl.close);
          final speechChannel = _FakeSpeechSearchChannel(speechCtrl.stream);
          final syncCompleter = Completer<SpadaSyncOutcome>();

          final baseOverrides = [
            powerSnapshotLifecycleProvider.overrideWithValue(null),
            initialSecurityConfigProvider.overrideWithValue(vault.config),
            secureVaultProvider.overrideWithValue(vault),
            appIconChannelProvider.overrideWithValue(const _FakeAppIconChannel()),
            customSoundChannelProvider.overrideWithValue(_FakeCustomSoundChannel()),
            chipsetImageCacheProvider.overrideWithValue(_FakeChipsetImageCache()),
            localNotificationServiceProvider
                .overrideWithValue(_NoopLocalNotificationService()),
            powerTelemetryRepositoryProvider
                .overrideWithValue(_NoopPowerTelemetryRepo(db)),
            academicRepositoryProvider.overrideWithValue(academicRepo),
            notificationRuleRepositoryProvider.overrideWithValue(
              _StubNotificationRuleRepo(
                db,
                <NotificationRule>[
                  NotificationRule(
                    id: 'rule1',
                    siteId: site.id,
                    ruleName: 'Tugas Mendesak',
                    keywordPattern: 'deadline',
                    channelBaseId: 'custom_rule_1',
                    soundResourceName: NotificationChannels.soundDefault,
                  ),
                ],
              ),
            ),
            sessionLogRepositoryProvider.overrideWithValue(
              _StubSessionLogRepo(
                db,
                <SessionLogEntry>[
                  SessionLogEntry(
                    id: 1,
                    siteId: site.id,
                    eventType: SessionEventType.keepAliveOk,
                    httpStatus: 200,
                    message: 'Ping sesi SPADA berhasil',
                    createdAt: now,
                  ),
                ],
              ),
            ),
            spadaProfileServiceProvider.overrideWithValue(
              _StubSpadaProfileService(
                sites: siteRepo,
                keepAlive: KeepAliveWorker(siteRepo),
                reauthRunner: HttpFormReauthRunner(
                  sites: siteRepo,
                  circuitBreaker: CircuitBreaker(),
                ),
                profile: userProfile,
              ),
            ),
            spadaSyncServiceProvider.overrideWithValue(
              _StubSpadaSyncService(
                sites: siteRepo,
                academicRepo: academicRepo,
                completer: syncCompleter,
                localNotifs: _NoopLocalNotificationService(),
              ),
            ),
            screenSecurityChannelProvider.overrideWithValue(_NoopScreenSecurity()),
            serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
            siteListProvider.overrideWith(() => _StubSiteListNotifier(site)),
            siteRepositoryProvider.overrideWithValue(siteRepo),
            spadaSiteProvider.overrideWith((ref) async => site),
            courseSummariesProvider.overrideWith((ref, arg) async => <CourseSummary>[]),
            siteTasksProvider.overrideWith(
              (ref, arg) async => <CourseTaskWithCourse>[taskWithCourse],
            ),
            siteSchedulesProvider.overrideWith(
              (ref, id) async => <AttendanceScheduleWithCourse>[],
            ),
            siteAttendanceSessionsProvider.overrideWith(
              (ref, id) async => <AttendanceSessionWithCourse>[],
            ),
            calendarMonthEventsProvider.overrideWith(
              (ref, arg) async => const SpadaCalendarFetchResult(ok: true),
            ),
            powerReport24hProvider.overrideWith(
              (ref) async => const PowerReport24h(
                observedHours: 1.0,
                totalEstimatedMah: 1.1,
                estimatedBatteryPct: 0.02,
                batteryCapacityMah: 5000,
                capacityIsMeasured: true,
                projected24hMah: 15.0,
                projected24hPct: 0.30,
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
                appTxBytes: 2000,
                kernelDeltaRxBytes: 12000,
                kernelDeltaTxBytes: 2000,
                deviceDischargePct: 1.0,
                deviceDischargeMah: 50.0,
                observedDischargeHours: 1.0,
                hourlySeries: <HourlyPowerPoint>[],
                liveSnapshot: PowerSnapshot(
                  recordedAt: 1700000000000,
                  bootElapsedMs: 120000,
                  procCpuMs: 1200,
                  uidRxBytes: 12000,
                  uidTxBytes: 2000,
                  batteryPct: 85,
                  isCharging: false,
                  chargeCounterUah: 4250000,
                  chipsetName: 'Snapdragon 8+ Gen 1',
                  chipsetManufacturer: 'Qualcomm',
                  chipsetModel: 'SM8475',
                  boardPlatform: 'taro',
                  deviceModel: 'Device Test',
                  cpuCores: 8,
                  abi: 'arm64-v8a',
                  totalRamMb: 8192,
                ),
              ),
            ),
            tutorialProvider.overrideWith(TutorialNotifier.new),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Nandito Setyawan',
                hasSavedCredentials: true,
                profileDetails: userProfile,
              ),
            ),
          ];

          Future<void> pumpExtraDark(Widget screen) async {
            await tester.pumpWidget(
              ProviderScope(
                overrides: baseOverrides,
                child: MaterialApp(
                  theme: AppTheme.light(),
                  darkTheme: AppTheme.dark(),
                  themeMode: ThemeMode.dark,
                  home: screen,
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 220));
            expect(tester.takeException(), isNull);
          }

          await pumpExtraDark(CoursesScreen(site: site));
          await pumpExtraDark(CoursesScreen(site: site, initialCalendar: true));
          await pumpExtraDark(const AppIconPickerScreen());
          await pumpExtraDark(NotificationRulesScreen(site: site));
          await pumpExtraDark(const DeviceSpecsScreen());
          await pumpExtraDark(
            ProfileDetailScreen(
              initialAccount: SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Nandito Setyawan',
                hasSavedCredentials: true,
                profileDetails: userProfile,
              ),
            ),
          );
          await pumpExtraDark(SessionLogsScreen(site: site));
          await pumpExtraDark(const PermissionsOnboardingScreen());

          // GlowSearchBar (fokus + tidak fokus) & VoiceSearchSheet
          final searchCtrl = TextEditingController();
          final searchFocus = FocusNode();
          addTearDown(() {
            searchCtrl.dispose();
            searchFocus.dispose();
          });
          await pumpExtraDark(
            Scaffold(
              backgroundColor: AppPalette.dark.bgCanvas,
              body: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: GlowSearchBar(
                      controller: searchCtrl,
                      focusNode: searchFocus,
                      hintText: 'Cari mata kuliah atau tugas',
                      onChanged: (_) {},
                      onVoiceSearch: () {},
                    ),
                  ),
                  Expanded(
                    child: VoiceSearchSheet(channel: speechChannel),
                  ),
                ],
              ),
            ),
          );
          searchFocus.requestFocus();
          await tester.pump(const Duration(milliseconds: 200));
          expect(tester.takeException(), isNull);

          // Bottom sheets: NotificationSoundSettingsSheet & CategorySoundPickerSheet
          await tester.pumpWidget(
            ProviderScope(
              overrides: baseOverrides,
              child: MaterialApp(
                theme: AppTheme.light(),
                darkTheme: AppTheme.dark(),
                themeMode: ThemeMode.dark,
                home: Scaffold(
                  backgroundColor: AppPalette.dark.bgCanvas,
                  body: Consumer(
                    builder: (ctx, ref, _) => Column(
                      children: [
                        ElevatedButton(
                          key: const ValueKey<String>('open_sound_settings'),
                          onPressed: () => showNotificationSoundSettingsSheet(
                            ctx,
                            ref,
                            site,
                          ),
                          child: const Text('SoundSettings'),
                        ),
                        ElevatedButton(
                          key: const ValueKey<String>('open_sound_picker'),
                          onPressed: () => showCategorySoundPickerSheet(
                            ctx,
                            ref,
                            currentSound: NotificationChannels.soundDefault,
                            allowReset: true,
                          ),
                          child: const Text('SoundPicker'),
                        ),
                        ElevatedButton(
                          key: const ValueKey<String>('open_sync_modal'),
                          onPressed: () => unawaited(
                            runSpadaSyncWithDialog(
                              context: ctx,
                              ref: ref,
                              site: site,
                            ),
                          ),
                          child: const Text('SyncModal'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          await tester.tap(find.byKey(const ValueKey<String>('open_sound_settings')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
          expect(find.byType(BottomSheet), findsOneWidget);
          Navigator.of(tester.element(find.byType(BottomSheet))).pop();
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey<String>('open_sound_picker')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
          expect(find.byType(BottomSheet), findsOneWidget);
          Navigator.of(tester.element(find.byType(BottomSheet))).pop();
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey<String>('open_sync_modal')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(tester.takeException(), isNull);
          expect(find.text('Memverifikasi sesi SPADA...'), findsOneWidget);
          syncCompleter.complete(
            const SpadaSyncOutcome(ok: true, courseCount: 3),
          );
          await tester.pump(const Duration(milliseconds: 250));
          expect(tester.takeException(), isNull);
        },
      );
    }

    test('SnackBarAction contrast AA >= 4.5:1 di Light & Dark + ThemeData cached + tidak meng-invalidate appSecurityConfigProvider', () async {
      expect(
        _contrastRatio(AppPalette.light.snackBarActionFg, AppPalette.light.snackBarBg),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppPalette.dark.snackBarActionFg, AppPalette.dark.snackBarBg),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        AppTheme.light().snackBarTheme.actionTextColor,
        AppPalette.light.snackBarActionFg,
      );
      expect(
        AppTheme.dark().snackBarTheme.actionTextColor,
        AppPalette.dark.snackBarActionFg,
      );
      expect(identical(AppTheme.light(), AppTheme.light()), isTrue);
      expect(identical(AppTheme.dark(), AppTheme.dark()), isTrue);

      var securityReads = 0;
      final vault = _DelayedMemVault(onRead: () => securityReads++);
      final channel = _RecordingThemeChannel();
      final container = ProviderContainer(
        overrides: [
          initialSecurityConfigProvider.overrideWithValue(vault.config),
          secureVaultProvider.overrideWithValue(vault),
          themeChannelProvider.overrideWithValue(channel),
          appIconChannelProvider.overrideWithValue(const _FakeAppIconChannel()),
          localNotificationServiceProvider
              .overrideWithValue(_NoopLocalNotificationService()),
        ],
      );
      addTearDown(container.dispose);

      // Baca initial appSecurityConfigProvider sekali -> 1 kali read
      await container.read(appSecurityConfigProvider.future);
      expect(securityReads, 1);

      // syncFromConfig berulang tidak boleh mengirim panggilan ThemeChannel duplikat
      final themeNotifier = container.read(themeModeProvider.notifier);
      themeNotifier.syncFromConfig(const AppSecurityConfig(themeMode: 'light'));
      themeNotifier.syncFromConfig(const AppSecurityConfig(themeMode: 'light'));
      expect(channel.calls, isEmpty);

      // Konkurensi: toggle themeMode + ubah icon bersamaan lewat serialisasi updateSecurityConfig
      await Future.wait<void>([
        themeNotifier.setDarkMode(true),
        container.read(activeAppIconProvider.notifier).selectIcon('dark'),
      ]);
      expect(vault.config.themeMode, 'dark');
      expect(vault.config.appIconId, 'dark');
      expect(channel.calls, <bool>[true]);

      // Toggle tema kedua tidak memicu invalidasi/query ulang appSecurityConfigProvider
      final readsBeforeToggle = securityReads;
      await themeNotifier.setDarkMode(false);
      expect(securityReads, readsBeforeToggle + 1); // hanya read internal updateSecurityConfig, bukan invalidate provider
      expect(vault.config.themeMode, 'light');
    });

    testWidgets('SoftCard(elevated: true) memakai surfaceElevated di Mode Gelap', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: SoftCard(
              elevated: true,
              child: Text('Elevated Dialog Card'),
            ),
          ),
        ),
      );
      await tester.pump();
      final box = tester.widget<Container>(
        find.descendant(
          of: find.byType(SoftCard),
          matching: find.byType(Container),
        ).first,
      );
      expect(
        (box.decoration! as BoxDecoration).color,
        AppPalette.dark.surfaceElevated,
      );
    });

    testWidgets(
      'End-to-end WebVaultApp -> Profile (Keamanan tanpa flash) -> Setting (no splash + Terang/Gelap toggle penuh & kembali)',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final vault = _MemVault(
          const AppSecurityConfig(
            termsAccepted: true,
            themeMode: 'light',
            preLoginTutorialDone: true,
            postLoginTutorialDone: true,
          ),
        );
        final channel = _RecordingThemeChannel();
        final site = SpadaPreset.createProfile(id: 'spada-full-nav-toggle')
            .copyWith(authStatus: AuthStatus.active);
        final db = AppDatabase();
        final siteRepo = _StubSiteRepo(db, vault, const <SiteCredentials>[]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              powerSnapshotLifecycleProvider.overrideWithValue(null),
              initialSecurityConfigProvider.overrideWithValue(vault.config),
              secureVaultProvider.overrideWithValue(vault),
              themeChannelProvider.overrideWithValue(channel),
              appIconChannelProvider
                  .overrideWithValue(const _FakeAppIconChannel()),
              localNotificationServiceProvider
                  .overrideWithValue(_NoopLocalNotificationService()),
              screenSecurityChannelProvider
                  .overrideWithValue(_NoopScreenSecurity()),
              serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
              siteListProvider.overrideWith(() => _StubSiteListNotifier(site)),
              siteRepositoryProvider.overrideWithValue(siteRepo),
              spadaSiteProvider.overrideWith((ref) async => site),
              courseSummariesProvider
                  .overrideWith((ref, arg) async => <CourseSummary>[]),
              siteTasksProvider.overrideWith(
                (ref, arg) async => <CourseTaskWithCourse>[],
              ),
              siteSchedulesProvider.overrideWith(
                (ref, id) async => <AttendanceScheduleWithCourse>[],
              ),
              siteAttendanceSessionsProvider.overrideWith(
                (ref, id) async => <AttendanceSessionWithCourse>[],
              ),
              unreadInboxCountProvider.overrideWith((ref, id) async => 0),
              tutorialProvider.overrideWith(TutorialNotifier.new),
              spadaAccountProvider.overrideWith(
                (ref) async => SpadaAccountSnapshot(
                  site: site,
                  isLoggedIn: true,
                  username: '124240083',
                  displayName: 'Nandito',
                  hasSavedCredentials: true,
                ),
              ),
            ],
            child: const WebVaultApp(),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        // 1. Pindah ke tab Profile -> cek dropdown Keamanan tanpa splash/highlight kotak.
        await tester.tap(
          find.byKey(TutorialTargets.keyOf(TutorialTargetId.navProfile)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        await tester.scrollUntilVisible(find.text('Keamanan'), 200);
        await tester.tap(find.text('Keamanan'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));

        final bioSwitch = find.widgetWithText(
          SwitchListTile,
          'Kunci biometrik / PIN',
        );
        final blockScreenSwitch = find.widgetWithText(
          SwitchListTile,
          'Blokir tangkapan layar',
        );
        expect(bioSwitch, findsOneWidget);
        expect(blockScreenSwitch, findsOneWidget);
        final bioTheme = Theme.of(tester.element(bioSwitch));
        expect(bioTheme.splashFactory, NoSplash.splashFactory);
        expect(bioTheme.highlightColor, Colors.transparent);
        expect(bioTheme.splashColor, Colors.transparent);
        expect(bioTheme.hoverColor, Colors.transparent);

        final blockTheme = Theme.of(tester.element(blockScreenSwitch));
        expect(blockTheme.splashFactory, NoSplash.splashFactory);
        expect(blockTheme.highlightColor, Colors.transparent);

        // Tekan tahan area kiri kotak Kunci biometrik / PIN -> pastikan tanpa ubah state atau blok highlight.
        final bioBoxLeft = tester.getTopLeft(find.text('Kunci biometrik / PIN'));
        final holdBio = await tester.startGesture(bioBoxLeft);
        await tester.pump(const Duration(milliseconds: 300));
        await holdBio.cancel();
        await tester.pump();
        expect(vault.config.biometricEnabled, isFalse);

        // 2. Buka halaman Setting -> cek Auto-Cek Latar, Akademik, & seluruh baris Setting bebas highlight kotak.
        await tester.scrollUntilVisible(
          find.text('Setting'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Setting'));
        await tester.pumpAndSettle();

        expect(find.byType(SettingsScreen), findsOneWidget);
        final autoSyncSwitch = find.widgetWithText(
          SwitchListTile,
          'Auto-Cek Latar',
        );
        final autoSyncTheme = Theme.of(tester.element(autoSyncSwitch));
        expect(autoSyncTheme.splashFactory, NoSplash.splashFactory);
        expect(autoSyncTheme.highlightColor, Colors.transparent);

        await tester.tap(find.text('Akademik'));
        await tester.pumpAndSettle();
        final semOptionInk = tester.widget<InkWell>(
          find.ancestor(
            of: find.text('Semester Ini'),
            matching: find.byType(InkWell),
          ).first,
        );
        expect(semOptionInk.splashFactory, NoSplash.splashFactory);
        expect(semOptionInk.highlightColor, Colors.transparent);
        expect(
          semOptionInk.overlayColor?.resolve(<WidgetState>{WidgetState.pressed}),
          Colors.transparent,
        );

        for (final label in const <String>[
          'Icon Aplikasi',
          'Notifikasi',
          'Izin Sistem',
          'Log Sesi',
          'S&K',
        ]) {
          await tester.scrollUntilVisible(
            find.text(label),
            120,
            scrollable: find.byType(Scrollable).first,
          );
          final rowInk = tester.widget<InkWell>(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(InkWell),
            ).first,
          );
          expect(rowInk.splashFactory, NoSplash.splashFactory, reason: label);
          expect(rowInk.highlightColor, Colors.transparent, reason: label);
          expect(
            rowInk.overlayColor?.resolve(<WidgetState>{WidgetState.pressed}),
            Colors.transparent,
            reason: label,
          );
        }

        // 3. Ketuk tombol Terang (tanpa label 'Tema', tanpa background ikon) -> masuk Gelap -> kembali Terang.
        final toggleFinder =
            find.byKey(const ValueKey<String>('settings_theme_toggle'));
        await tester.scrollUntilVisible(
          toggleFinder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Terang'), findsOneWidget);

        await tester.tap(toggleFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(
          find.byKey(const ValueKey<String>('theme_reveal_wave')),
          findsOneWidget,
        );

        await tester.pumpAndSettle();
        expect(find.text('Gelap'), findsOneWidget);
        expect(find.text('Terang'), findsNothing);
        expect(vault.config.themeMode, 'dark');
        expect(
          tester.widget<MaterialApp>(find.byKey(const ValueKey<String>('main_app'))).themeMode,
          ThemeMode.dark,
        );

        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        expect(find.text('Terang'), findsOneWidget);
        expect(vault.config.themeMode, 'light');
      },
    );

    for (final size in <Size>[const Size(300, 640), const Size(390, 844)]) {
      testWidgets(
        'Kotak Notifikasi empty state terpusat di tengah layar sebenarnya (Semua & Resmi SPADA) pada ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final now = DateTime.now().millisecondsSinceEpoch;
          final site = SpadaPreset.createProfile(id: 'spada-inbox-center');
          // Beri 1 pengingat lokal agar menguji kasus tab Resmi SPADA kosong sementara tab Pengingat ada isi!
          final localReminder = NotificationInboxItem(
            id: 'loc-1',
            siteId: site.id,
            origin: NotificationOrigin.appReminder,
            category: NotificationCategory.task,
            externalId: 'ext-loc-1',
            title: 'Deadline Tugas',
            body: 'Deadline 3 jam lagi',
            createdAt: now,
            receivedAt: now,
            expiresAt: now + 86400000,
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                notificationInboxProvider(site.id).overrideWith(
                  (ref) async => <NotificationInboxItem>[localReminder],
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: NotificationInboxScreen(site: site),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Tab "Resmi SPADA" kosong meski tab "Pengingat" punya item unread.
          await tester.tap(find.byKey(const ValueKey<String>('inbox_filter_official')));
          await tester.pumpAndSettle();

          expect(find.text('1 belum dibaca'), findsNothing);
          final emptyMsgFinder = find.textContaining('Belum ada notifikasi resmi SPADA');
          expect(emptyMsgFinder, findsOneWidget);
          final bellFinder = find.byWidgetPredicate(
            (w) => w is AppSvgIcon && w.asset == AppIcons.bellOutline,
          );
          expect(bellFinder, findsOneWidget);

          final bellTop = tester.getTopLeft(bellFinder).dy;
          final textBottom = tester.getBottomLeft(emptyMsgFinder).dy;
          final emptyBlockCenterY = (bellTop + textBottom) / 2.0;
          final screenCenterY = size.height / 2.0;
          expect((emptyBlockCenterY - screenCenterY).abs(), lessThan(26.0));
        },
      );
    }

    testWidgets(
      'Dark Mode badge putih bersih, Logout segar, Navbar kontras, & Presensi aman Senin-Minggu tanpa ubah Mode Terang',
      (tester) async {
        const dark = AppPalette.dark;
        const light = AppPalette.light;

        // 1. Light Mode tidak berubah sama sekali.
        expect(light.bgCanvas, AppColors.bgCanvas);
        expect(light.surfaceCard, AppColors.surfaceCard);
        expect(light.accentOrange, AppColors.accentOrange);
        expect(light.accentPurple, AppColors.accentPurple);
        expect(light.accentPink, AppColors.accentPink);
        expect(light.accentSky, AppColors.accentSky);

        // 2. Semua badge Dark Mode (termasuk raw AppColors.categoryAt) wajib memakai ikon putih AA >= 4.5:1.
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              backgroundColor: dark.bgCanvas,
              body: Column(
                children: [
                  CategoryBadge(icon: AppIcons.key, color: dark.accentOrange),
                  CategoryBadge(icon: AppIcons.shieldLock, color: dark.accentPurple),
                  CategoryBadge(icon: AppIcons.bellRing, color: dark.accentPink),
                  CategoryBadge(icon: AppIcons.attendance, color: dark.accentSky),
                  CategoryBadge(icon: AppIcons.checkCircle, color: dark.accentBlue),
                  for (var i = 0; i < 5; i++)
                    CategoryBadge(
                      icon: AppIcons.document,
                      color: AppColors.categoryAt(i),
                    ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        for (final badge in tester.widgetList<CategoryBadge>(
          find.byType(CategoryBadge),
        )) {
          final svg = tester.widget<AppSvgIcon>(
            find.descendant(
              of: find.byWidget(badge),
              matching: find.byType(AppSvgIcon),
            ),
          );
          final resolvedBg = dark.resolveBadgeColor(badge.color);
          expect(svg.color, Colors.white, reason: 'Dark badge ${badge.color}');
          expect(
            _contrastRatio(Colors.white, resolvedBg),
            greaterThanOrEqualTo(4.5),
          );
        }

        // 3. Logout Mode Gelap & Navbar Pill lulus AA >= 4.5:1.
        expect(
          _contrastRatio(const Color(0xFFFF7593), const Color(0xFF1B2230)),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(Colors.white, dark.navbarActiveOrangeStart),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(Colors.white, dark.navbarActiveOrangeEnd),
          greaterThanOrEqualTo(4.5),
        );

        // 4. SegmentedDonutCard di Mode Gelap pakai biru & abu kontras UI (>= 3.0 / >= 4.5).
        expect(
          _contrastRatio(const Color(0xFF4F92FF), dark.surfaceCard),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(const Color(0xFF5B6D8C), dark.surfaceCard),
          greaterThanOrEqualTo(3.0),
        );

        // 5. Tab Presensi aman merender 7 jadwal (Senin..Minggu) secara dinamis di Dark & Light.
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final site = SpadaPreset.createProfile(id: 'spada-7day-sched')
            .copyWith(authStatus: AuthStatus.active);
        final courses = <CourseSummary>[
          for (var d = 1; d <= 7; d++)
            CourseSummary(
              course: SiteCourse(
                id: 'c-$d',
                siteId: site.id,
                remoteCourseId: 200 + d,
                shortname: 'MK-$d',
                fullname: 'Mata Kuliah Hari $d',
                semesterCode: '20261',
                viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=${200 + d}',
                isCurrentSemester: true,
              ),
              pendingTasks: 0,
              totalTasks: 0,
              materialCount: 0,
              scheduleCount: 1,
            ),
        ];
        final schedules = <AttendanceScheduleWithCourse>[
          for (var d = 1; d <= 7; d++)
            AttendanceScheduleWithCourse(
              course: courses[d - 1].course,
              schedule: AttendanceSchedule(
                id: 'sch-$d',
                siteId: site.id,
                courseId: 'c-$d',
                weekday: d,
                startMinute: 480 + (d * 30),
                endMinute: 580 + (d * 30),
              ),
            ),
        ];

        for (final mode in const <ThemeMode>[ThemeMode.dark, ThemeMode.light]) {
          final vault = _MemVault(
            AppSecurityConfig(
              termsAccepted: true,
              themeMode: mode == ThemeMode.dark ? 'dark' : 'light',
            ),
          );
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                initialSecurityConfigProvider.overrideWithValue(vault.config),
                secureVaultProvider.overrideWithValue(vault),
                spadaAccountProvider.overrideWith(
                  (ref) async => SpadaAccountSnapshot(
                    site: site,
                    isLoggedIn: true,
                    username: '124240083',
                    displayName: 'Nandito',
                    hasSavedCredentials: true,
                  ),
                ),
                siteAttendanceSessionsProvider.overrideWith(
                  (ref, id) async => <AttendanceSessionWithCourse>[],
                ),
                siteSchedulesProvider.overrideWith((ref, id) async => schedules),
                courseSummariesProvider.overrideWith(
                  (ref, arg) async => courses,
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                darkTheme: AppTheme.dark(),
                themeMode: mode,
                home: const Scaffold(body: AttendanceHubScreen()),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          for (final tag in const <String>[
            'SEN',
            'SEL',
            'RAB',
            'KAM',
            'JUM',
            'SAB',
            'MIN',
          ]) {
            await tester.scrollUntilVisible(
              find.text(tag),
              120,
              scrollable: find.byType(Scrollable).first,
            );
            expect(find.text(tag), findsOneWidget);
          }
        }
      },
    );

    testWidgets(
      'Settings Light <-> Dark mempertahankan koordinat vertikal 0.000dp di semua card & toggle (tanpa geser)',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final vault = _MemVault(
          const AppSecurityConfig(
            termsAccepted: true,
            themeMode: 'light',
            preLoginTutorialDone: true,
            postLoginTutorialDone: true,
          ),
        );
        final channel = _RecordingThemeChannel();
        final site = SpadaPreset.createProfile(id: 'spada-zero-shift')
            .copyWith(authStatus: AuthStatus.active);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              initialSecurityConfigProvider.overrideWithValue(vault.config),
              secureVaultProvider.overrideWithValue(vault),
              themeChannelProvider.overrideWithValue(channel),
              appIconChannelProvider
                  .overrideWithValue(const _FakeAppIconChannel()),
              localNotificationServiceProvider
                  .overrideWithValue(_NoopLocalNotificationService()),
              serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
              tutorialProvider.overrideWith(TutorialNotifier.new),
              spadaAccountProvider.overrideWith(
                (ref) async => SpadaAccountSnapshot(
                  site: site,
                  isLoggedIn: true,
                  username: '124240083',
                  displayName: 'Nandito',
                  hasSavedCredentials: true,
                ),
              ),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                final mode = ref.watch(themeModeProvider);
                final activeTheme =
                    mode == ThemeMode.dark ? AppTheme.dark() : AppTheme.light();
                return ThemeRevealHost(
                  isDark: mode == ThemeMode.dark,
                  child: MaterialApp(
                    theme: AppTheme.light(),
                    darkTheme: AppTheme.dark(),
                    themeMode: mode,
                    themeAnimationDuration: Duration.zero,
                    home: Theme(
                      data: activeTheme,
                      child: SettingsScreen(site: site),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final lightCardRects = tester
            .widgetList<SoftCard>(find.byType(SoftCard))
            .map((w) => tester.getRect(find.byWidget(w)))
            .toList(growable: false);
        final lightToggleRect = tester.getRect(
          find.byKey(const ValueKey<String>('settings_theme_toggle')),
        );
        final lightSkRect = tester.getRect(find.text('S&K'));

        // Switch ke Mode Gelap lalu ukur koordinat ulang.
        await tester.tap(
          find.byKey(const ValueKey<String>('settings_theme_toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Gelap'), findsOneWidget);

        final darkCardRects = tester
            .widgetList<SoftCard>(find.byType(SoftCard))
            .map((w) => tester.getRect(find.byWidget(w)))
            .toList(growable: false);
        final darkToggleRect = tester.getRect(
          find.byKey(const ValueKey<String>('settings_theme_toggle')),
        );
        final darkSkRect = tester.getRect(find.text('S&K'));

        expect(darkCardRects.length, lightCardRects.length);
        for (var i = 0; i < lightCardRects.length; i++) {
          expect(
            (darkCardRects[i].top - lightCardRects[i].top).abs(),
            lessThan(0.001),
            reason: 'SoftCard #$i top Y tidak boleh bergeser',
          );
          expect(
            (darkCardRects[i].height - lightCardRects[i].height).abs(),
            lessThan(0.001),
            reason: 'SoftCard #$i height tidak boleh berubah',
          );
        }
        expect(
          (darkToggleRect.top - lightToggleRect.top).abs(),
          lessThan(0.001),
          reason: 'Baris Terang/Gelap tidak boleh naik/turun saat toggle',
        );
        expect(
          (darkSkRect.top - lightSkRect.top).abs(),
          lessThan(0.001),
          reason: 'Baris bawah S&K tidak boleh bergeser vertikal',
        );
      },
    );

    testWidgets(
      'Dark Mode avatar Profil/Data Diri bebas border hitam, kartu matkul bebas outline berwarna, & Partisipan/Forum/Kalender bersih',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.now().millisecondsSinceEpoch;
        final vault = _MemVault(
          const AppSecurityConfig(
            termsAccepted: true,
            themeMode: 'dark',
            preLoginTutorialDone: true,
            postLoginTutorialDone: true,
          ),
        );
        final site = SpadaPreset.createProfile(id: 'spada-phase2-checks')
            .copyWith(authStatus: AuthStatus.active);
        final account = SpadaAccountSnapshot(
          site: site,
          isLoggedIn: true,
          username: '124240083',
          displayName: 'Nandito Setyawan',
          hasSavedCredentials: true,
        );
        final course = SiteCourse(
          id: 'c-orange',
          siteId: site.id,
          remoteCourseId: 401,
          shortname: '26121124124210633SI-A',
          fullname: 'Integrasi Aplikasi Korporasi SI-A (20261)',
          semesterCode: '20261',
          viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=401',
          baselineSyncedAt: now,
        );

        // 1. Profil & Data Diri: wrapper avatar di Mode Gelap bebas bgCanvas hitam & border hitam.
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('phase2_profile_scope'),
            overrides: [
              initialSecurityConfigProvider.overrideWithValue(vault.config),
              secureVaultProvider.overrideWithValue(vault),
              localNotificationServiceProvider
                  .overrideWithValue(_NoopLocalNotificationService()),
              spadaAccountProvider.overrideWith((ref) async => account),
              unreadInboxCountProvider.overrideWith((ref, id) async => 0),
              tutorialProvider.overrideWith(TutorialNotifier.new),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              themeMode: ThemeMode.dark,
              home: const Scaffold(body: ProfileScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final profileAvatarRing = tester.widgetList<Container>(
          find.byWidgetPredicate((w) {
            if (w is! Container) return false;
            final dec = w.decoration;
            return dec is BoxDecoration &&
                dec.shape == BoxShape.circle &&
                w.constraints?.maxWidth == 96;
          }),
        );
        expect(profileAvatarRing, isNotEmpty);
        for (final c in profileAvatarRing) {
          final dec = c.decoration! as BoxDecoration;
          expect(dec.color, Colors.transparent);
          expect(dec.border, isNull);
          expect(dec.boxShadow, isNull);
        }

        // Data Diri avatar check
        final profileRepo =
            _StubSiteRepo(AppDatabase(), vault, const <SiteCredentials>[]);
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('phase2_profile_detail_scope'),
            overrides: [
              initialSecurityConfigProvider.overrideWithValue(vault.config),
              secureVaultProvider.overrideWithValue(vault),
              spadaProfileServiceProvider.overrideWithValue(
                _StubSpadaProfileService(
                  sites: profileRepo,
                  keepAlive: KeepAliveWorker(profileRepo),
                  reauthRunner: HttpFormReauthRunner(
                    sites: profileRepo,
                    circuitBreaker: CircuitBreaker(),
                  ),
                  profile: SpadaUserProfile(
                    fullName: 'Nandito Setyawan',
                    username: '124240083',
                    userid: '8801',
                    email: '124240083@student.upnyk.ac.id',
                    fetchedAtMs: now,
                    fields: const <SpadaProfileField>[],
                  ),
                ),
              ),
              spadaAccountProvider.overrideWith((ref) async => account),
              tutorialProvider.overrideWith(TutorialNotifier.new),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              themeMode: ThemeMode.dark,
              home: ProfileDetailScreen(initialAccount: account),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 120));
        final detailAvatarRing = tester.widgetList<Container>(
          find.byWidgetPredicate((w) {
            if (w is! Container) return false;
            final dec = w.decoration;
            return dec is BoxDecoration &&
                dec.shape == BoxShape.circle &&
                w.constraints?.maxWidth == 84;
          }),
        );
        expect(detailAvatarRing, isNotEmpty);
        for (final c in detailAvatarRing) {
          final dec = c.decoration! as BoxDecoration;
          expect(dec.color, Colors.transparent);
          expect(dec.border, isNull);
          expect(dec.boxShadow, isNull);
        }

        // 2. Home CourseBannerCard di Mode Gelap memakai border netral (bukan outline berwarna) & tanpa glow shadow bawah berwarna.
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: ThemeMode.dark,
            home: Scaffold(
              body: CourseBannerCard(
                summary: CourseSummary(
                  course: course,
                  totalTasks: 1,
                  pendingTasks: 0,
                  materialCount: 0,
                  scheduleCount: 0,
                ),
                accentColor: AppColors.accentOrange,
                nowMs: now,
                onTap: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        final courseCardBox = tester.widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(CourseBannerCard),
            matching: find.byType(DecoratedBox),
          ),
        ).first;
        final courseDec = courseCardBox.decoration as BoxDecoration;
        expect(
          (courseDec.border! as Border).bottom.color,
          AppPalette.dark.cardBorder,
        );
        expect(courseDec.boxShadow, AppPalette.dark.cardShadow);

        // 3. Partisipan & Forum & Kalender di Mode Gelap bebas outline AI slop & merender bersih.
        final participantsReport = CourseParticipantsReport(
          courseId: course.remoteCourseId,
          courseName: course.fullname,
          totalFound: 2,
          fetchedAt: now,
          participants: const <CourseParticipant>[
            CourseParticipant(
              userId: 11,
              rawName: 'Andrey Ferriyan',
              displayName: 'Andrey Ferriyan',
              roles: <String>['Teacher'],
              groups: <String>[],
              lastAccess: '2 days 1 hour',
            ),
            CourseParticipant(
              userId: 12,
              rawName: 'Ardi Gunawan',
              displayName: 'Ardi Gunawan',
              roles: <String>['Student'],
              groups: <String>[],
              lastAccess: '16 hours 44 mins',
            ),
          ],
        );
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('phase2_participants_scope'),
            overrides: [
              courseParticipantsProvider((
                site: site,
                remoteCourseId: course.remoteCourseId,
                courseName: course.fullname,
              )).overrideWith(
                (ref) async => CourseParticipantsFetchResult(
                  ok: true,
                  report: participantsReport,
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              themeMode: ThemeMode.dark,
              home: CourseParticipantsScreen(site: site, course: course),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Dosen'), findsNWidgets(2));
        expect(find.text('Mahasiswa'), findsNWidgets(2));

        // 4. Forum & Thread View: topik + utas + tombol SPADA tonal bersih.
        final forumDisc = CourseForumDiscussion(
          discussionId: 101,
          forumId: 1,
          subject: 'Kuliah Week 1',
          url: 'https://spada.upnyk.ac.id/mod/forum/discuss.php?d=101',
          authorName: 'Andrey Ferriyan',
          lastPostLabel: '21 Aug 2026',
          createdLabel: 'Friday, 21 August 2026, 6:53 AM',
          replyCount: 0,
        );
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('phase2_forum_scope'),
            overrides: [
              courseForumsProvider((
                site: site,
                remoteCourseId: course.remoteCourseId,
                courseName: course.fullname,
              )).overrideWith(
                (ref) async => CourseForumIndexFetchResult(
                  ok: true,
                  report: CourseForumIndexReport(
                    remoteCourseId: course.remoteCourseId,
                    courseName: course.fullname,
                    fetchedAt: now,
                    forums: const <CourseForumInfo>[
                      CourseForumInfo(
                        forumId: 1,
                        name: 'Pengumuman',
                        url: 'https://spada.upnyk.ac.id/mod/forum/view.php?id=1',
                        isAnnouncementForum: true,
                      ),
                    ],
                  ),
                ),
              ),
              forumDiscussionsProvider((
                site: site,
                forumId: 1,
                forumUrl: 'https://spada.upnyk.ac.id/mod/forum/view.php?id=1',
                forumName: 'Pengumuman',
              )).overrideWith(
                (ref) async => CourseForumDiscussionsFetchResult(
                  ok: true,
                  report: CourseForumDiscussionsReport(
                    forumId: 1,
                    forumName: 'Pengumuman',
                    fetchedAt: now,
                    discussions: <CourseForumDiscussion>[forumDisc],
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              themeMode: ThemeMode.dark,
              home: CourseForumScreen(site: site, course: course),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('0 balasan'), findsOneWidget);

        // 5. Kalender Akademik (Deadline Prioritas -> Kalender) & kosong tanpa card-in-card.
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('phase2_calendar_scope'),
            overrides: [
              initialSecurityConfigProvider.overrideWithValue(vault.config),
              secureVaultProvider.overrideWithValue(vault),
              academicRepositoryProvider.overrideWithValue(
                _StubAcademicRepo(AppDatabase(), courses: <SiteCourse>[course]),
              ),
              spadaAccountProvider.overrideWith((ref) async => account),
              siteTasksProvider.overrideWith((ref, arg) async => const []),
              siteSchedulesProvider.overrideWith((ref, id) async => const []),
              siteAttendanceSessionsProvider.overrideWith((ref, id) async => const []),
              calendarMonthEventsProvider.overrideWith(
                (ref, arg) async => SpadaCalendarFetchResult(
                  ok: true,
                  events: const <SpadaCalendarEvent>[],
                  fetchedAt: now,
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              themeMode: ThemeMode.dark,
              home: CoursesScreen(site: site, initialCalendar: true),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Daftar'), findsOneWidget);
        expect(find.text('Kalender'), findsOneWidget);
        expect(
          find.textContaining('Tidak ada jadwal kuliah atau deadline pada tanggal'),
          findsOneWidget,
        );

        // 6. AuthLockScreen ilustrasi gembok hidup di Mode Gelap bebas exception & animasi aktif.
        final lockVault = _MemVault(
          const AppSecurityConfig(
            biometricEnabled: true,
            autoLockTimeoutSec: 600,
            termsAccepted: true,
            themeMode: 'dark',
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('phase2_authlock_scope'),
            overrides: [
              initialSecurityConfigProvider.overrideWithValue(lockVault.config),
              secureVaultProvider.overrideWithValue(lockVault),
              biometricGateProvider.overrideWithValue(_FakeBiometricGate()),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              themeMode: ThemeMode.dark,
              home: const AuthLockScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('auth-lock-crest-painter')),
          findsOneWidget,
        );
      },
    );
  });
}

class _DelayedMemVault extends _MemVault {
  _DelayedMemVault({this.onRead});
  final VoidCallback? onRead;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async {
    onRead?.call();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return config;
  }

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig next) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await super.writeSecurityConfig(next);
  }
}
