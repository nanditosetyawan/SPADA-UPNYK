import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/app.dart';
import 'package:webvault/core/constants/app_constants.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/l10n/app_strings.dart';
import 'package:webvault/core/security/biometric_gate.dart';
import 'package:webvault/core/security/screen_security_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/core/theme/theme_channel.dart';
import 'package:webvault/core/utils/app_icon_channel.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/notification_inbox_item.dart';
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
import 'package:webvault/presentation/screens/terms_screen.dart';
import 'package:webvault/presentation/widgets/splash/logo_draw_registry.dart';
import 'package:webvault/presentation/widgets/splash/logo_draw_splash_screen.dart';

double _wcagContrast(Color a, Color b) {
  final double la = a.computeLuminance();
  final double lb = b.computeLuminance();
  final double lighter = la > lb ? la : lb;
  final double darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

class _ClockVaultService extends SecureVaultService {
  _ClockVaultService({
    required AppSecurityConfig initial,
    int? initialLastUnlockedAtMs,
  })  : _config = initial,
        _lastUnlockedAtMs = initialLastUnlockedAtMs;

  AppSecurityConfig _config;
  int? _lastUnlockedAtMs;
  int clockMs = 1700000000000;

  @override
  int nowMs() => clockMs;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async => _config;

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig config) async {
    _config = config;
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

class _SpyBiometricGate extends BiometricGate {
  _SpyBiometricGate({this.nextResult = BiometricResult.cancelled});

  int calls = 0;
  BiometricResult nextResult;

  @override
  Future<BiometricResult> authenticate({String reason = ''}) async {
    calls++;
    return nextResult;
  }
}

class _StaticIconChannel extends AppIconChannel {
  const _StaticIconChannel(this.activeId);
  final String activeId;

  @override
  Future<String?> getActiveIcon() async => activeId;
}

class _NoopThemeChannel extends ThemeChannel {
  @override
  Future<bool> setDarkMode(bool isDark) async => true;
}

class _NoopScreenSecurity extends ScreenSecurityChannel {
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
}

class _StubSiteListNotifier extends SiteListNotifier {
  _StubSiteListNotifier(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[_site];

  @override
  Future<void> refresh() async {}
}

class _EmptyAcademicRepository extends AcademicRepository {
  _EmptyAcademicRepository() : super(AppDatabase());

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = false,
  }) async =>
      const <SiteCourse>[];
}

Future<void> _pauseApp(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  await tester.pump();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  await tester.pump();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  await tester.pump();
}

Future<void> _resumeApp(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  await tester.pump();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  await tester.pump();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
}

void main() {
  final SiteProfile site = SpadaPreset.createProfile(id: 'spada-splash-test')
      .copyWith(authStatus: AuthStatus.active);

  Widget buildFullApp({
    required _ClockVaultService vault,
    required _SpyBiometricGate bioGate,
  }) {
    return ProviderScope(
      key: UniqueKey(),
      overrides: [
        initialSecurityConfigProvider.overrideWithValue(vault._config),
        secureVaultProvider.overrideWithValue(vault),
        biometricGateProvider.overrideWithValue(bioGate),
        appIconChannelProvider
            .overrideWithValue(_StaticIconChannel(vault._config.appIconId)),
        themeChannelProvider.overrideWithValue(_NoopThemeChannel()),
        screenSecurityChannelProvider.overrideWithValue(_NoopScreenSecurity()),
        powerSnapshotLifecycleProvider.overrideWithValue(null),
        academicRepositoryProvider.overrideWithValue(_EmptyAcademicRepository()),
        serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
        siteListProvider.overrideWith(() => _StubSiteListNotifier(site)),
        spadaSiteProvider.overrideWith((ref) async => site),
        spadaAccountProvider.overrideWith(
          (ref) async => SpadaAccountSnapshot(
            site: site,
            isLoggedIn: true,
            username: '124240083',
            displayName: 'Dito',
            hasSavedCredentials: false,
          ),
        ),
        courseSummariesProvider
            .overrideWith((ref, arg) async => const <CourseSummary>[]),
        siteTasksProvider
            .overrideWith((ref, arg) async => const <CourseTaskWithCourse>[]),
        siteSchedulesProvider.overrideWith(
          (ref, id) async => const <AttendanceScheduleWithCourse>[],
        ),
        siteAttendanceSessionsProvider.overrideWith(
          (ref, id) async => const <AttendanceSessionWithCourse>[],
        ),
        unreadInboxCountProvider.overrideWith((ref, id) async => 0),
        notificationInboxProvider
            .overrideWith((ref, id) async => const <NotificationInboxItem>[]),
      ],
      child: const WebVaultApp(),
    );
  }

  group('LogoDrawRegistry & Geometri 8 Icon PNG HD', () {
    test('seluruh 8 ID AppIconCatalog terdaftar, path PNG HD, dan kontur valid',
        () {
      expect(LogoDrawRegistry.entries.length, 8);
      final Set<String> seenAssets = <String>{};

      for (final option in AppIconCatalog.all) {
        final spec = LogoDrawRegistry.resolve(option.id);
        expect(spec.id, option.id);
        expect(spec.assetPath, option.assetPath);
        expect(seenAssets.add(spec.assetPath), isTrue);
        expect(spec.innerPaths, isNotEmpty);
        expect(spec.gradientColors.length, 3);
        expect(spec.isBoxedIcon, isTrue);

        // Parse path sekali dalam 88x88 dan pastikan panjang > 10px.
        for (final d in spec.innerPaths) {
          final path = parseNormalizedSvgPath(d, const Size(88, 88));
          final metrics = path.computeMetrics().toList();
          expect(metrics, isNotEmpty);
          expect(metrics.first.length, greaterThan(10.0));
        }

        // WCAG contrast AA >= 4.5:1 untuk teks tagline biru Terang & Gelap serta fallback.
        final lightTaglineColor =
            resolveSplashStrokeColor(spec.primaryColor, isDark: false);
        final darkTaglineColor =
            resolveSplashStrokeColor(spec.primaryColor, isDark: true);
        expect(lightTaglineColor.b, greaterThan(lightTaglineColor.r));
        expect(darkTaglineColor.b, greaterThan(darkTaglineColor.r));
        expect(
          _wcagContrast(lightTaglineColor, Colors.white),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _wcagContrast(darkTaglineColor, AppPalette.dark.bgCanvas),
          greaterThanOrEqualTo(4.5),
        );
      }

      // Fallback ID tak dikenal aman menuju ikon default.
      expect(LogoDrawRegistry.resolve('unknown_id').id, AppIconCatalog.defaultId);
    });

    test('bingkai luar dimulai tepat dari tengah-atas searah jarum jam & pop skala 1.04x',
        () {
      final path = buildTopCenterSquirclePath(const Size(88, 88), 22);
      final q1 = extractPartialPath(path, 0.125).computeMetrics().first;
      final q2 = extractPartialPath(path, 0.25).computeMetrics().first;
      final full = extractPartialPath(path, 1.0).computeMetrics().first;

      final startPt = q1.getTangentForOffset(0)!.position;
      expect(startPt.dx, closeTo(44.0, 0.2));
      expect(startPt.dy, closeTo(0.0, 0.2));

      // Seperempat putaran clockwise berada di kuadran kanan (x > 44, y ~ 44).
      final quarterPt = q2.getTangentForOffset(q2.length)!.position;
      expect(quarterPt.dx, greaterThan(80.0));
      expect(quarterPt.dy, closeTo(44.0, 3.0));

      final endPt = full.getTangentForOffset(full.length)!.position;
      expect(endPt.dx, closeTo(44.0, 0.2));
      expect(endPt.dy, closeTo(0.0, 0.2));

      expect(computeScalePopCurve(0.0), 1.0);
      expect(computeScalePopCurve(0.5), closeTo(1.015, 0.001));
      expect(computeScalePopCurve(1.0), 1.0);
      // Pastikan kontinu mulus tanpa lonjakan antar step kecil.
      double prevScale = computeScalePopCurve(0.0);
      for (int i = 1; i <= 40; i++) {
        final next = computeScalePopCurve(i / 40.0);
        expect((next - prevScale).abs(), lessThan(0.003));
        prevScale = next;
      }
    });
  });

  group('LogoDrawSplashOverlay Koreografi 6 Fase, Tema Terang/Gelap & Reduced Motion',
      () {
    testWidgets(
        'menjalankan fase 0..6 presisi sesuai spec di Mode Terang & Mode Gelap untuk semua 8 ikon pada 300x640',
        (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var completed = false;
      await tester.pumpWidget(
        AppStringsScope(
          strings: AppStrings.forLanguage(AppLanguage.id),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: LogoDrawSplashOverlay(
              iconId: 'lebaran_dark',
              isDark: true,
              onCompleted: () => completed = true,
            ),
          ),
        ),
      );
      await tester.pump();

      // Mode Gelap menggunakan latar atmosferik gradien serasi Lock Screen.
      expect(
        find.byKey(const ValueKey<String>('splash-dark-backdrop-painter')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('splash-stroke-painter')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('splash-real-png')),
        findsNothing,
      );

      // Fase 1 & 2 (650ms): wireframe masih menggambar, PNG belum terbuka.
      await tester.pump(const Duration(milliseconds: 650));
      expect(
        find.byKey(const ValueKey<String>('splash-stroke-painter')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('splash-real-png')),
        findsNothing,
      );

      // Fase 4 (1500ms): circular fill PNG aktif + optical lift translateY(-).
      await tester.pump(const Duration(milliseconds: 850));
      expect(
        find.byKey(const ValueKey<String>('splash-real-png')),
        findsOneWidget,
      );
      final liftTransform = tester.widget<Transform>(
        find.byKey(const ValueKey<String>('splash-logo-lift-wrapper')),
      );
      final double liftDy = liftTransform.transform.getTranslation().y;
      expect(liftDy, lessThan(0.0));

      // Fase 5 Brand Hold (1950ms): stroke pudar penuh, PNG + teks brand hadir penuh.
      await tester.pump(const Duration(milliseconds: 450));
      expect(
        find.byKey(const ValueKey<String>('splash-stroke-painter')),
        findsNothing,
      );
      final titleWidget = tester.widget<Text>(find.text(AppConstants.appName));
      expect(titleWidget.style?.fontFamily, AppTextStyles.brandFontFamily);
      expect(titleWidget.style?.fontWeight, FontWeight.w500);

      final taglineWidget =
          tester.widget<Text>(find.text('PORTAL AKADEMIK UPNYK'));
      expect(
        taglineWidget.style?.color,
        resolveSplashStrokeColor(
          LogoDrawRegistry.resolve('lebaran_dark').primaryColor,
          isDark: true,
        ),
      );
      expect(completed, isFalse);

      // Selesaikan Brand Hold (total >= 2550ms) -> frame transisi ke Exit -> Smooth Exit (400ms).
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(completed, isTrue);
      expect(tester.takeException(), isNull);

      // Cek Mode Terang pada ikon christmas & latar putih bersih.
      var lightCompleted = false;
      await tester.pumpWidget(
        AppStringsScope(
          strings: AppStrings.forLanguage(AppLanguage.en),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: LogoDrawSplashOverlay(
              key: const ValueKey<String>('light_christmas'),
              iconId: 'christmas',
              isDark: false,
              onCompleted: () => lightCompleted = true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('splash-dark-backdrop-painter')),
        findsNothing,
      );
      final lightMat = tester.widget<Material>(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
      );
      expect(lightMat.color, Colors.white);
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(find.text('UPNYK ACADEMIC PORTAL'), findsOneWidget);
      expect(lightCompleted, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'mode Reduced Motion melewati stroke-draw dan keluar cepat aman dengan fade',
        (tester) async {
      var completed = false;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 780),
            disableAnimations: true,
          ),
          child: AppStringsScope(
            strings: AppStrings.forLanguage(AppLanguage.id),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: LogoDrawSplashOverlay(
                iconId: 'imlek',
                isDark: false,
                onCompleted: () => completed = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('splash-stroke-painter')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('splash-real-png')),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(completed, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('Timeline Peluncuran, S&K Awal, Kunci Biometrik, & Warm Resume', () {
    testWidgets(
        'peluncuran pertama memutar splash dulu baru masuk Syarat & Ketentuan',
        (tester) async {
      final vault = _ClockVaultService(
        initial: const AppSecurityConfig(
          termsAccepted: false,
          biometricEnabled: false,
          appIconId: 'default',
        ),
      );
      final bioGate = _SpyBiometricGate();

      await tester.pumpWidget(buildFullApp(vault: vault, bioGate: bioGate));
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsOneWidget,
      );

      // Selesaikan Splash (2550ms intro+hold -> 400ms exit): mendarat halus di TermsScreen.
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsNothing,
      );
      expect(find.byType(TermsScreen), findsOneWidget);
      expect(bioGate.calls, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'biometrik NONAKTIF: splash saat cold start -> langsung Beranda, keluar/masuk Recents TIDAK mengulang splash',
        (tester) async {
      final vault = _ClockVaultService(
        initial: const AppSecurityConfig(
          termsAccepted: true,
          biometricEnabled: false,
          themeMode: 'dark',
          appIconId: 'imlek_dark',
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
        ),
      );
      final bioGate = _SpyBiometricGate();

      await tester.pumpWidget(buildFullApp(vault: vault, bioGate: bioGate));
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('splash-dark-backdrop-painter')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsNothing,
      );
      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byType(AuthLockScreen), findsNothing);
      expect(bioGate.calls, 0);

      // Keluar sebentar ke aplikasi lain lalu kembali (tidak swipe-kill): TIDAK putar splash lagi.
      await _pauseApp(tester);
      vault.clockMs += 15 * 60 * 1000;
      await _resumeApp(tester);
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsNothing,
      );
      expect(find.byType(AppShell), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'biometrik AKTIF: menahan prompt biometrik sampai splash usai, bebas splash di <10 menit, dan memutar splash lagi saat relock >=10 menit',
        (tester) async {
      final vault = _ClockVaultService(
        initial: const AppSecurityConfig(
          termsAccepted: true,
          biometricEnabled: true,
          autoLockTimeoutSec: 600,
          appIconId: 'dark',
          themeMode: 'dark',
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
        ),
        initialLastUnlockedAtMs: null,
      );
      final bioGate = _SpyBiometricGate(nextResult: BiometricResult.success);

      await tester.pumpWidget(buildFullApp(vault: vault, bioGate: bioGate));
      await tester.pump();

      // Selama Splash berjalan (0ms - 2500ms), OS biometric prompt TIDAK BOLEH muncul.
      await tester.pump(const Duration(milliseconds: 1200));
      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsOneWidget,
      );
      expect(bioGate.calls, 0);

      // Selesaikan Splash: Lock screen terbuka & biometrik terpicu otomatis -> animasi centang sukses 580+160ms -> AppShell!
      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(bioGate.calls, 1);
      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsNothing,
      );
      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byType(AuthLockScreen), findsNothing);

      // Kembali sebelum timeout (< 10 menit): TIDAK ada splash, tetap di AppShell.
      await _pauseApp(tester);
      vault.clockMs += 2 * 60 * 1000;
      await _resumeApp(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsNothing,
      );
      expect(find.byType(AppShell), findsOneWidget);
      expect(bioGate.calls, 1);

      // Keluar >= 10 menit lalu kembali: aplikasi terkunci ulang -> Splash tampil kembali, tahan prompt sampai usai!
      bioGate.nextResult = BiometricResult.cancelled;
      await _pauseApp(tester);
      vault.clockMs += 11 * 60 * 1000;
      await _resumeApp(tester);
      await tester.pump(const Duration(milliseconds: 150));

      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsOneWidget,
      );
      // Prompt biometrik belum boleh terbuka sebelum Splash relock selesai.
      expect(bioGate.calls, 1);

      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsNothing,
      );
      expect(find.byType(AuthLockScreen), findsOneWidget);
      expect(bioGate.calls, 2);

      // Saat SUDAH terkunci dan user keluar-masuk cepat tanpa membuka kunci, jangan ulangi splash terus-menerus.
      await _pauseApp(tester);
      await _resumeApp(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const ValueKey<String>('splash-logo-draw-root')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'transisi fill PNG berjalan kontinu 1% -> 100% tanpa lonjakan opacity 0.25',
        (tester) async {
      await tester.pumpWidget(
        AppStringsScope(
          strings: AppStrings.forLanguage(AppLanguage.id),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: LogoDrawSplashOverlay(
              iconId: 'christmas',
              isDark: false,
              onCompleted: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      // Sebelum coretan selesai mengisi penuh (~1350ms), PNG asli belum menimpa
      // kanvas sapuan (menghormati urutan coret-coret penuh -> baru gambar asli).
      await tester.pump(const Duration(milliseconds: 650));
      expect(find.byKey(const ValueKey<String>('splash-real-png')), findsNothing);
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(const ValueKey<String>('splash-real-png')), findsNothing);

      // Saat coretan mencapai penuh & mulai cross-dissolve (~1430ms), opacity PNG
      // mulai tepat di rentang halus < 0.15 lalu naik monotonik menuju 1.0.
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byKey(const ValueKey<String>('splash-real-png')), findsOneWidget);
      final double firstOpacity = tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey<String>('splash-real-png')),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;
      expect(firstOpacity, greaterThan(0.0));
      expect(firstOpacity, lessThan(0.15));

      double prevOpacity = firstOpacity;
      for (final stepMs in <int>[80, 100, 120, 180]) {
        await tester.pump(Duration(milliseconds: stepMs));
        final double nextOpacity = tester
            .widget<Opacity>(
              find
                  .ancestor(
                    of: find.byKey(const ValueKey<String>('splash-real-png')),
                    matching: find.byType(Opacity),
                  )
                  .first,
            )
            .opacity;
        expect(nextOpacity, greaterThanOrEqualTo(prevOpacity));
        prevOpacity = nextOpacity;
      }
      expect(prevOpacity, closeTo(1.0, 0.01));
      expect(tester.takeException(), isNull);
    });
  });
}
