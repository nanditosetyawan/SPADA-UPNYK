import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/constants/app_constants.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/telemetry/scheduler_channel.dart';
import 'package:webvault/engine/background/watchdog_service.dart';

void main() {
  group('AppSecurityConfig & Watchdog battery profile', () {
    test('default autoLockTimeoutSec 10 menit (600s) & mode baterai saver', () {
      const cfg = AppSecurityConfig();
      expect(cfg.autoLockTimeoutSec, 600);
      expect(AppConstants.defaultAutoLockTimeoutSec, 600);
      expect(cfg.batteryMode, WatchdogBatteryMode.saver);

      final parsedOldJson = AppSecurityConfig.fromMap(const <String, dynamic>{
        'biometricEnabled': true,
      });
      expect(parsedOldJson.autoLockTimeoutSec, 600);
      expect(parsedOldJson.batteryMode, WatchdogBatteryMode.saver);

      final roundtrip = AppSecurityConfig.fromMap(
        cfg
            .copyWith(
              batteryMode: WatchdogBatteryMode.balanced,
              engineMode: WatchdogEngineMode.foreground,
              wifiOnlySync: true,
            )
            .toMap(),
      );
      expect(roundtrip.batteryMode, WatchdogBatteryMode.balanced);
      expect(roundtrip.engineMode, WatchdogEngineMode.foreground);
      expect(roundtrip.wifiOnlySync, isTrue);
      expect(roundtrip.autoLockTimeoutSec, 600);
      expect(cfg.engineMode, WatchdogEngineMode.ecoSleep);
      expect(WatchdogService.resolveEcoJobIntervalMinutes(WatchdogBatteryMode.saver), 30);
      expect(WatchdogService.resolveEcoJobIntervalMinutes(WatchdogBatteryMode.balanced), 15);
    });

    test('resolveKeepAliveInterval, resolveRestPollInterval & resolveStrictCooldown sesuai 4 mode (30/15/10/5 mnt)', () {
      expect(
        WatchdogService.resolveKeepAliveInterval(
          480,
          WatchdogBatteryMode.saver,
          quietNight: false,
        ),
        const Duration(minutes: 30),
      );
      expect(
        WatchdogService.resolveKeepAliveInterval(
          480,
          WatchdogBatteryMode.saver,
          quietNight: true,
        ),
        const Duration(minutes: 60),
      );
      expect(
        WatchdogService.resolveKeepAliveInterval(
          480,
          WatchdogBatteryMode.balanced,
          quietNight: false,
        ),
        const Duration(minutes: 15),
      );
      expect(
        WatchdogService.resolveKeepAliveInterval(
          480,
          WatchdogBatteryMode.fast10m,
          quietNight: false,
        ),
        const Duration(minutes: 10),
      );
      expect(
        WatchdogService.resolveKeepAliveInterval(
          480,
          WatchdogBatteryMode.realtime,
          quietNight: false,
        ),
        const Duration(minutes: 5),
      );
      expect(
        WatchdogService.resolveKeepAliveInterval(
          480,
          WatchdogBatteryMode.realtime,
          quietNight: true,
        ),
        const Duration(minutes: 10),
      );

      // REST poll & academic sync selaras penuh dengan interval pilihan (tidak bocor).
      expect(
        WatchdogService.resolveRestPollInterval(
          45,
          WatchdogBatteryMode.saver,
          quietNight: false,
        ),
        const Duration(minutes: 30),
      );
      expect(
        WatchdogService.resolveRestPollInterval(
          45,
          WatchdogBatteryMode.fast10m,
          quietNight: false,
        ),
        const Duration(minutes: 10),
      );
      expect(
        WatchdogService.resolveRestPollInterval(
          45,
          WatchdogBatteryMode.realtime,
          quietNight: false,
        ),
        const Duration(minutes: 5),
      );
      expect(
        WatchdogService.resolveAcademicSyncInterval(
          WatchdogBatteryMode.saver,
          quietNight: true,
        ),
        const Duration(minutes: 60),
      );
      expect(
        WatchdogService.resolveAcademicSyncInterval(
          WatchdogBatteryMode.fast10m,
          quietNight: false,
        ),
        const Duration(minutes: 10),
      );

      // Cooldown ketat mencegah request lebih awal dari pilihan.
      expect(
        WatchdogService.resolveStrictCooldown(WatchdogBatteryMode.saver),
        const Duration(minutes: 28),
      );
      expect(
        WatchdogService.resolveStrictCooldown(WatchdogBatteryMode.balanced),
        const Duration(minutes: 14),
      );
      expect(
        WatchdogService.resolveStrictCooldown(WatchdogBatteryMode.fast10m),
        const Duration(minutes: 9, seconds: 45),
      );
      expect(
        WatchdogService.resolveStrictCooldown(WatchdogBatteryMode.realtime),
        const Duration(minutes: 4, seconds: 45),
      );
    });

    test('isQuietNight aktif hanya pada 23:00 - 05:29', () {
      expect(WatchdogService.isQuietNight(DateTime(2026, 12, 13, 22, 59)), isFalse);
      expect(WatchdogService.isQuietNight(DateTime(2026, 12, 13, 23, 0)), isTrue);
      expect(WatchdogService.isQuietNight(DateTime(2026, 12, 14, 5, 29)), isTrue);
      expect(WatchdogService.isQuietNight(DateTime(2026, 12, 14, 5, 30)), isFalse);
    });

    test('EcoSchedulerStatus memetakan explicitlyStopped & interval default 30m', () {
      const def = EcoSchedulerStatus();
      expect(def.intervalMinutes, 30);
      expect(def.explicitlyStopped, isFalse);

      final stopped = EcoSchedulerStatus.fromMap(const <Object?, Object?>{
        'scheduled': false,
        'enabledPref': false,
        'explicitlyStopped': true,
        'intervalMinutes': 30,
      });
      expect(stopped.explicitlyStopped, isTrue);
      expect(stopped.isActive, isFalse);
    });

    test('BackgroundCheckPreset memetakan pilihan 30m, 15m, Cepat 10m, dan Agresif 5m', () {
      expect(
        BackgroundCheckPreset.fromConfig(
          WatchdogEngineMode.ecoSleep,
          WatchdogBatteryMode.saver,
        ),
        BackgroundCheckPreset.eco30m,
      );
      expect(
        BackgroundCheckPreset.fromConfig(
          WatchdogEngineMode.ecoSleep,
          WatchdogBatteryMode.balanced,
        ),
        BackgroundCheckPreset.eco15m,
      );
      expect(
        BackgroundCheckPreset.fromConfig(
          WatchdogEngineMode.foreground,
          WatchdogBatteryMode.fast10m,
        ),
        BackgroundCheckPreset.fast10m,
      );
      expect(
        BackgroundCheckPreset.fromConfig(
          WatchdogEngineMode.foreground,
          WatchdogBatteryMode.realtime,
        ),
        BackgroundCheckPreset.aggressive5m,
      );
      expect(
        WatchdogService.resolveAcademicSyncInterval(
          WatchdogBatteryMode.fast10m,
        ),
        const Duration(minutes: 10),
      );
      expect(
        WatchdogService.resolveAcademicSyncInterval(
          WatchdogBatteryMode.realtime,
        ),
        const Duration(minutes: 5),
      );
      expect(
        WatchdogService.resolveRestPollInterval(
          120,
          WatchdogBatteryMode.realtime,
        ),
        const Duration(minutes: 5),
      );
      expect(
        WatchdogService.resolveFullCourseScanInterval(
          WatchdogBatteryMode.saver,
        ),
        const Duration(minutes: 60),
      );
      expect(
        WatchdogService.resolveFullCourseScanInterval(
          WatchdogBatteryMode.saver,
          quietNight: true,
        ),
        const Duration(minutes: 120),
      );
      expect(
        WatchdogService.resolveFullCourseScanInterval(
          WatchdogBatteryMode.balanced,
        ),
        const Duration(minutes: 45),
      );
      expect(
        WatchdogService.resolveFullCourseScanInterval(
          WatchdogBatteryMode.fast10m,
        ),
        const Duration(minutes: 30),
      );
      expect(
        WatchdogService.resolveFullCourseScanInterval(
          WatchdogBatteryMode.realtime,
        ),
        const Duration(minutes: 15),
      );
      expect(
        WatchdogService.resolveFullCourseScanInterval(
          WatchdogBatteryMode.realtime,
          quietNight: true,
        ),
        const Duration(minutes: 30),
      );
    });
  });
}
