import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/app.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/utils/speech_search_channel.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/power_telemetry.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/screens/services_hub_screen.dart';
import 'package:webvault/presentation/widgets/spada_portal_banner_card.dart';
import 'package:webvault/presentation/widgets/voice_search_sheet.dart';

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

class _StubSiteListNotifier extends SiteListNotifier {
  _StubSiteListNotifier(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[_site];
}

class _StubSecureVault extends SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig(biometricEnabled: false);
}

class _FakeSpeechChannel extends SpeechSearchChannel {
  _FakeSpeechChannel() : super();

  final StreamController<SpeechStreamEvent> _ctrl =
      StreamController<SpeechStreamEvent>.broadcast();
  int cancelCalls = 0;

  @override
  Stream<SpeechStreamEvent> get events => _ctrl.stream;

  @override
  Future<bool> startStream({String locale = 'id-ID'}) async {
    _ctrl.add(const SpeechStreamEvent(type: SpeechStreamEventType.ready));
    return true;
  }

  @override
  Future<void> cancelStream() async {
    cancelCalls++;
  }

  Future<void> close() => _ctrl.close();
}

void main() {
  testWidgets(
    'WebVaultApp membekukan semua Ticker/animasi saat Recents (inactive), latar belakang (hidden/paused), dan tutup total (detached), serta mengisolasi tab tidak aktif',
    (tester) async {
      final site = SpadaPreset.createProfile(id: 'spada-freeze-test')
          .copyWith(authStatus: AuthStatus.active);
      final account = SpadaAccountSnapshot(
        site: site,
        isLoggedIn: true,
        username: '124240083',
        displayName: 'Mahasiswa Uji',
        hasSavedCredentials: true,
      );

      var powerFetchCount = 0;
      const sampleReport = PowerReport24h(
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
      );

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            startupSplashEnabledProvider.overrideWithValue(false),
            secureVaultProvider.overrideWithValue(_StubSecureVault()),
            powerSnapshotLifecycleProvider.overrideWithValue(null),
            serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
            siteListProvider.overrideWith(() => _StubSiteListNotifier(site)),
            spadaSiteProvider.overrideWith((ref) async => site),
            spadaAccountProvider.overrideWith((ref) async => account),
            appSecurityConfigProvider.overrideWith(
              (ref) async => const AppSecurityConfig(
                termsAccepted: true,
                preLoginTutorialDone: true,
                postLoginTutorialDone: true,
              ),
            ),
            courseSummariesProvider.overrideWith(
              (ref, arg) async => const <CourseSummary>[],
            ),
            siteTasksProvider.overrideWith(
              (ref, arg) async => const <CourseTaskWithCourse>[],
            ),
            siteSchedulesProvider.overrideWith(
              (ref, id) async => const <AttendanceScheduleWithCourse>[],
            ),
            siteAttendanceSessionsProvider.overrideWith(
              (ref, id) async => const <AttendanceSessionWithCourse>[],
            ),
            powerReport24hProvider.overrideWith((ref) async {
              powerFetchCount++;
              return sampleReport;
            }),
          ],
          child: const WebVaultApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      BuildContext homeCtx() =>
          tester.element(find.byType(SpadaPortalBannerCard));
      BuildContext servicesCtx() =>
          tester.element(find.byType(ServicesHubScreen, skipOffstage: false));

      // 1. Saat aktif di tab Home: Ticker Home aktif, Ticker tab Layanan beku.
      expect(TickerMode.of(homeCtx()), isTrue);
      expect(TickerMode.of(servicesCtx()), isFalse);

      // 2. Tekan tombol Recents Android (inactive) -> semua animasi langsung stop.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(TickerMode.of(homeCtx()), isFalse);
      expect(TickerMode.of(servicesCtx()), isFalse);

      // 3. Kembali ke foreground (resumed) -> animasi tab aktif hidup kembali.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(TickerMode.of(homeCtx()), isTrue);
      expect(TickerMode.of(servicesCtx()), isFalse);

      // 4. Pindah ke tab Layanan: Home langsung dibekukan, Layanan aktif & polling.
      await tester.tap(find.text('Layanan'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        TickerMode.of(tester.element(find.byType(HomeScreen, skipOffstage: false))),
        isFalse,
      );
      expect(TickerMode.of(servicesCtx()), isTrue);

      final countBeforeBg = powerFetchCount;
      // 5. Masuk ke Recents / latar belakang (inactive -> hidden -> paused):
      //    animasi stop DAN timer polling 10 detik berhenti 100% (0 panggilan selama 35 detik).
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      expect(TickerMode.of(servicesCtx()), isFalse);
      await tester.pump(const Duration(seconds: 35));
      expect(powerFetchCount, countBeforeBg);

      // 6. Tutup total dari Recents (detached): tetap beku & bebas exception.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      await tester.pump();
      expect(TickerMode.of(servicesCtx()), isFalse);

      // 7. Dibuka kembali (resumed): hidup kembali & menyegarkan laporan 1x.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(TickerMode.of(servicesCtx()), isTrue);
      expect(powerFetchCount, greaterThan(countBeforeBg));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'VoiceSearchSheet langsung mematikan stream mikrofon saat aplikasi masuk latar belakang (paused)',
    (tester) async {
      final channel = _FakeSpeechChannel();
      addTearDown(channel.close);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VoiceSearchSheet(channel: channel),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(channel.cancelCalls, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      expect(channel.cancelCalls, 1);
      expect(find.text('Coba Lagi'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
