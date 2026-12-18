import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/secure_vault_service.dart';
import '../../core/telemetry/scheduler_channel.dart';
import '../../data/models/site_credentials.dart';
import '../../data/models/site_profile.dart';
import '../../engine/background/watchdog_service.dart';
import 'app_providers.dart';
import 'service_status_provider.dart';

/// Daftar situs beserta status autentikasi terkini.
class SiteListNotifier extends AsyncNotifier<List<SiteProfile>> {
  @override
  Future<List<SiteProfile>> build() =>
      ref.watch(siteRepositoryProvider).getAll();

  Future<void> refresh() async {
    state = await AsyncValue.guard(
      () => ref.read(siteRepositoryProvider).getAll(),
    );
  }

  Future<void> _reloadWatchdog() async {
    try {
      final cfg = await ref.read(secureVaultProvider).readSecurityConfig();
      if (cfg.engineMode == WatchdogEngineMode.ecoSleep) {
        final activeSites = await ref.read(siteRepositoryProvider).getActive();
        final scheduler = SchedulerChannel();
        if (activeSites.isEmpty) {
          await scheduler.cancelPeriodic();
        } else {
          final status = await scheduler.getStatus();
          // Jangan pernah menyalakan Auto-Cek Latar sebelum user menyalakannya
          // sendiri di Setting atau menekan Skip pada tutorial.
          if (cfg.autoSyncConfigured && !status.explicitlyStopped) {
            await scheduler.schedulePeriodic(
              intervalMinutes: WatchdogService.resolveEcoJobIntervalMinutes(
                cfg.batteryMode,
              ),
              wifiOnly: false,
            );
            await scheduler.triggerImmediate();
          }
        }
        await ref.read(serviceStatusProvider.notifier).refresh();
        return;
      }
    } catch (_) {}

    if (await WatchdogService.isRunning()) {
      await WatchdogService.reloadSites();
    }
  }

  Future<void> add(SiteProfile profile, {SiteCredentials? credentials}) async {
    await ref.read(siteRepositoryProvider).create(profile, credentials: credentials);
    await refresh();
    await _reloadWatchdog();
  }

  Future<void> edit(SiteProfile profile, {SiteCredentials? credentials}) async {
    await ref.read(siteRepositoryProvider).update(profile, credentials: credentials);
    await refresh();
    await _reloadWatchdog();
  }

  Future<void> remove(String id) async {
    await ref.read(siteRepositoryProvider).delete(id);
    await refresh();
    await _reloadWatchdog();
  }

  Future<void> setAuthStatus(String id, AuthStatus status) async {
    await ref.read(siteRepositoryProvider).updateAuthStatus(id, status);
    await refresh();
  }

  Future<void> setActive(String id, bool active) async {
    await ref.read(siteRepositoryProvider).setActive(id, active);
    await refresh();
    await _reloadWatchdog();
  }
}

final siteListProvider =
    AsyncNotifierProvider<SiteListNotifier, List<SiteProfile>>(
  SiteListNotifier.new,
);

