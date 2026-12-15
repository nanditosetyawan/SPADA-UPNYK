import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/watchdog_service.dart';
import 'package:webvault/engine/moodle/account_session_cleaner.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';

/// Storage in-memory bersama untuk mensimulasikan dua isolate (UI & Background)
/// yang sama-sama membaca/menulis Android Keystore dengan cache memori terpisah.
class _SharedMemStorage extends FlutterSecureStorage {
  final Map<String, String> backing = <String, String>{};

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      backing.remove(key);
    } else {
      backing[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      backing[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    backing.remove(key);
  }
}

class _NoopLocalNotif extends LocalNotificationService {
  @override
  Future<void> cancelAllNotifications() async {}
}

void main() {
  test(
    'Transisi Cepat (10m) -> Agresif (5m) -> Sedang (15m) -> Hemat (30m) lintas isolate tidak pernah bocor cache settingan',
    () async {
      final sharedStorage = _SharedMemStorage();
      var fakeClock = 1000;
      final uiVault = SecureVaultService(
        storage: sharedStorage,
        cacheTtl: const Duration(seconds: 60),
        clock: () => fakeClock,
      );
      final bgVault = SecureVaultService(
        storage: sharedStorage,
        cacheTtl: const Duration(seconds: 60),
        clock: () => fakeClock,
      );

      // 1. User setel Cepat (10 menit) di UI; Background Isolate membacanya.
      await uiVault.writeSecurityConfig(
        const AppSecurityConfig(
          engineMode: WatchdogEngineMode.foreground,
          batteryMode: WatchdogBatteryMode.fast10m,
        ),
      );
      var bgCfg = await bgVault.readSecurityConfig();
      expect(
        BackgroundCheckPreset.fromConfig(bgCfg.engineMode, bgCfg.batteryMode),
        BackgroundCheckPreset.fast10m,
      );
      expect(
        WatchdogService.resolveCycleInterval(bgCfg.batteryMode),
        const Duration(minutes: 10),
      );
      expect(
        WatchdogService.resolveStrictCooldown(bgCfg.batteryMode),
        const Duration(minutes: 9, seconds: 45),
      );

      // 2. 100ms kemudian (masih di dalam TTL cache 60s!), user ganti Cepat -> Agresif (5 menit).
      fakeClock += 100;
      await uiVault.writeSecurityConfig(
        const AppSecurityConfig(
          engineMode: WatchdogEngineMode.foreground,
          batteryMode: WatchdogBatteryMode.realtime,
        ),
      );
      // Background Isolate wajib membersihkan cache memorinya saat reload/siklus baru.
      bgVault.clearMemoryCache();
      bgCfg = await bgVault.readSecurityConfig();
      expect(
        BackgroundCheckPreset.fromConfig(bgCfg.engineMode, bgCfg.batteryMode),
        BackgroundCheckPreset.aggressive5m,
      );
      expect(
        WatchdogService.resolveCycleInterval(bgCfg.batteryMode),
        const Duration(minutes: 5),
      );
      expect(
        WatchdogService.resolveStrictCooldown(bgCfg.batteryMode),
        const Duration(minutes: 4, seconds: 45),
      );

      // 3. User ganti Agresif (5m) -> Sedang (15m / ecoSleep).
      fakeClock += 100;
      await uiVault.writeSecurityConfig(
        const AppSecurityConfig(
          engineMode: WatchdogEngineMode.ecoSleep,
          batteryMode: WatchdogBatteryMode.balanced,
        ),
      );
      bgVault.clearMemoryCache();
      bgCfg = await bgVault.readSecurityConfig();
      expect(bgCfg.engineMode, WatchdogEngineMode.ecoSleep);
      expect(
        BackgroundCheckPreset.fromConfig(bgCfg.engineMode, bgCfg.batteryMode),
        BackgroundCheckPreset.eco15m,
      );
      expect(
        WatchdogService.resolveEcoJobIntervalMinutes(bgCfg.batteryMode),
        15,
      );
      expect(
        WatchdogService.resolveStrictCooldown(bgCfg.batteryMode),
        const Duration(minutes: 14),
      );

      // 4. User ganti Sedang (15m) -> Hemat (30m / ecoSleep).
      fakeClock += 100;
      await uiVault.writeSecurityConfig(
        const AppSecurityConfig(
          engineMode: WatchdogEngineMode.ecoSleep,
          batteryMode: WatchdogBatteryMode.saver,
        ),
      );
      bgVault.clearMemoryCache();
      bgCfg = await bgVault.readSecurityConfig();
      expect(bgCfg.engineMode, WatchdogEngineMode.ecoSleep);
      expect(
        BackgroundCheckPreset.fromConfig(bgCfg.engineMode, bgCfg.batteryMode),
        BackgroundCheckPreset.eco30m,
      );
      expect(
        WatchdogService.resolveEcoJobIntervalMinutes(bgCfg.batteryMode),
        30,
      );
      expect(
        WatchdogService.resolveStrictCooldown(bgCfg.batteryMode),
        const Duration(minutes: 28),
      );
    },
  );

  test(
    'Pindah akun (124240083 -> 124240018) sambil ganti mode (Cepat -> Hemat) menjaga settingan akurat & nol kebocoran akun lama',
    () async {
      final sharedStorage = _SharedMemStorage();
      final vault = SecureVaultService(storage: sharedStorage);
      final bgVault = SecureVaultService(storage: sharedStorage);
      final site = SpadaPreset.createProfile(id: 'spada-switch-mode');
      final repo = SiteRepository(AppDatabase(), vault);
      final bgRepo = SiteRepository(AppDatabase(), bgVault);

      // Kondisi awal: akun 124240083 aktif pada mode Cepat (10m).
      await vault.writeSecurityConfig(
        const AppSecurityConfig(
          engineMode: WatchdogEngineMode.foreground,
          batteryMode: WatchdogBatteryMode.fast10m,
        ),
      );
      await repo.upsertCredentialAccount(
        site.id,
        const SiteCredentials(
          username: '124240083',
          password: 'pw1',
          displayName: 'SULTANNANG NANDITO SETIYAWAN',
          updatedAt: 1,
        ),
        makeDefault: true,
      );
      await repo.upsertCredentialAccount(
        site.id,
        const SiteCredentials(
          username: '124240018',
          password: 'pw2',
          updatedAt: 2,
        ),
      );
      await repo.saveSessionMeta(site.id, const <String, dynamic>{
        'username': '124240083',
        'displayName': 'SULTANNANG NANDITO SETIYAWAN',
        'wsToken': 'tok_83',
      });

      // Background Isolate membaca state awal (membuat cache in-memory untuk akun 83 & Cepat 10m).
      expect((await bgRepo.readSessionMeta(site.id))?['username'], '124240083');
      expect((await bgVault.readSecurityConfig()).batteryMode, WatchdogBatteryMode.fast10m);

      // User pindah akun ke 124240018 dan ganti mode ke Hemat (30m).
      await AccountSessionCleaner.clearAccountData(
        site: site,
        sites: repo,
        vault: vault,
        localNotifications: _NoopLocalNotif(),
        clearCookies: true,
        clearWebViewCookies: false,
        nextUsername: '124240018',
      );
      await repo.setDefaultCredential(site.id, '124240018');
      await vault.writeSecurityConfig(
        const AppSecurityConfig(
          engineMode: WatchdogEngineMode.ecoSleep,
          batteryMode: WatchdogBatteryMode.saver,
        ),
      );

      // Setelah clearMemoryCache di Background Isolate:
      // 1) Engine harus Hemat (ecoSleep + saver = 30m), bukan Cepat 10m lagi.
      // 2) Pemilik sesi & Default harus 124240018, token & nama akun 83 sudah hilang.
      // 3) Kredensial kedua akun tetap tersimpan utuh.
      bgVault.clearMemoryCache();
      final bgCfg = await bgVault.readSecurityConfig();
      expect(bgCfg.engineMode, WatchdogEngineMode.ecoSleep);
      expect(bgCfg.batteryMode, WatchdogBatteryMode.saver);
      expect(
        BackgroundCheckPreset.fromConfig(bgCfg.engineMode, bgCfg.batteryMode),
        BackgroundCheckPreset.eco30m,
      );
      final bgMeta = await bgRepo.readSessionMeta(site.id);
      expect(bgMeta?['username'], '124240018');
      expect(bgMeta?['displayName'], isNull);
      expect(bgMeta?['wsToken'], isNull);
      final bgCreds = await bgRepo.readCredentials(site.id);
      expect(bgCreds?.username, '124240018');
      final bgBook = await bgRepo.readCredentialsBook(site.id);
      expect(bgBook.items.length, 2);
      expect(bgBook.defaultUsername, '124240018');
    },
  );
}

