import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/security/biometric_gate.dart';
import '../../engine/background/watchdog_service.dart';
import '../../core/security/screen_security_channel.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/telemetry/chipset_image_cache.dart';
import '../../core/telemetry/chipset_visual_resolver.dart';
import '../../core/telemetry/power_metrics_channel.dart';
import '../../core/theme/theme_channel.dart';
import '../../core/utils/app_icon_channel.dart';
import '../../core/utils/speech_search_channel.dart';
import '../../core/utils/widget_bridge_channel.dart';
import '../../data/models/power_telemetry.dart';
import '../../data/repositories/academic_repository.dart';
import '../../data/repositories/notification_inbox_repository.dart';
import '../../data/repositories/notification_log_repository.dart';
import '../../data/repositories/notification_rule_repository.dart';
import '../../data/repositories/power_telemetry_repository.dart';
import '../../data/repositories/session_log_repository.dart';
import '../../data/repositories/site_repository.dart';
import '../../engine/notifications/local_notification_service.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final academicRepositoryProvider = Provider<AcademicRepository>(
  (ref) => AcademicRepository(ref.watch(appDatabaseProvider)),
);

final secureVaultProvider = Provider<SecureVaultService>(
  (ref) => SecureVaultService(),
);

final biometricGateProvider = Provider<BiometricGate>((ref) => BiometricGate());

final screenSecurityChannelProvider = Provider<ScreenSecurityChannel>(
  (ref) => ScreenSecurityChannel(),
);

final speechSearchChannelProvider = Provider<SpeechSearchChannel>(
  (ref) => const SpeechSearchChannel(),
);

final appIconChannelProvider = Provider<AppIconChannel>(
  (ref) => const AppIconChannel(),
);

final themeChannelProvider = Provider<ThemeChannel>(
  (ref) => const ThemeChannel(),
);

/// Konfigurasi keamanan awal yang dibaca sebelum `runApp()` agar tema gelap
/// dan gerbang S&K aktif sejak frame pertama tanpa kilatan layar putih.
final initialSecurityConfigProvider = Provider<AppSecurityConfig?>(
  (_) => null,
);

final localNotificationServiceProvider = Provider<LocalNotificationService>(
  (ref) => LocalNotificationService.instance,
);

final siteRepositoryProvider = Provider<SiteRepository>(
  (ref) => SiteRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(secureVaultProvider),
  ),
);

final notificationRuleRepositoryProvider = Provider<NotificationRuleRepository>(
  (ref) {
    final notif = ref.watch(localNotificationServiceProvider);
    return NotificationRuleRepository(
      ref.watch(appDatabaseProvider),
      deleteChannel: notif.deleteChannel,
      registerChannel: notif.registerChannelForRule,
    );
  },
);

final notificationLogRepositoryProvider = Provider<NotificationLogRepository>(
  (ref) => NotificationLogRepository(ref.watch(appDatabaseProvider)),
);

final notificationInboxRepositoryProvider =
    Provider<NotificationInboxRepository>(
  (ref) => NotificationInboxRepository(ref.watch(appDatabaseProvider)),
);

final sessionLogRepositoryProvider = Provider<SessionLogRepository>(
  (ref) => SessionLogRepository(ref.watch(appDatabaseProvider)),
);

final powerMetricsChannelProvider = Provider<PowerMetricsChannel>(
  (ref) => PowerMetricsChannel(),
);

final powerTelemetryRepositoryProvider = Provider<PowerTelemetryRepository>(
  (ref) => PowerTelemetryRepository(ref.watch(appDatabaseProvider)),
);

/// Pengamat lifecycle untuk merekam snapshot CPU, trafik UID, dan baterai ke SQLite.
final powerSnapshotLifecycleProvider = Provider<void>((ref) {
  final repo = ref.watch(powerTelemetryRepositoryProvider);
  final channel = ref.watch(powerMetricsChannelProvider);
  unawaited(repo.captureAndSaveSnapshot(channel));

  final observer = _PowerLifecycleObserver(
    onEvent: (force) => unawaited(repo.captureAndSaveSnapshot(channel, force: force)),
  );
  WidgetsBinding.instance.addObserver(observer);
  ref.onDispose(() => WidgetsBinding.instance.removeObserver(observer));
});

/// Laporan konsumsi daya 24 jam beserta snapshot perangkat terkini.
final powerReport24hProvider =
    FutureProvider.autoDispose<PowerReport24h>((ref) async {
  final repo = ref.watch(powerTelemetryRepositoryProvider);
  final channel = ref.watch(powerMetricsChannelProvider);
  final live = await repo.captureAndSaveSnapshot(channel);
  return repo.loadReport24h(liveSnapshot: live);
});

final chipsetImageCacheProvider = Provider<ChipsetImageCache>(
  (ref) => ChipsetImageCache(),
);

/// Mengambil 1 gambar PNG/WebP resmi khusus chipset perangkat ini dari cache
/// lokal atau CDN resmi vendor (fallback otomatis ke `.webp` offline bila null).
final chipsetOnlineImageProvider = FutureProvider.autoDispose
    .family<Uint8List?, ChipsetVisualProfile>((ref, profile) {
  return ref.watch(chipsetImageCacheProvider).loadForProfile(profile);
});

/// Konfigurasi keamanan global. Panggil `ref.invalidate` setelah menyimpan.
final appSecurityConfigProvider = FutureProvider<AppSecurityConfig>(
  (ref) => ref.watch(secureVaultProvider).readSecurityConfig(),
);

/// Pengelola state ikon peluncur aplikasi yang menyinkronkan `AppIconChannel`
/// (Android PackageManager + SharedPreferences) dengan `SecureVaultService`
/// sehingga pilihan pengguna tidak pernah kembali ke default sendiri.
class ActiveAppIconNotifier extends AsyncNotifier<String> {
  @override
  Future<String> build() async {
    final channel = ref.watch(appIconChannelProvider);
    final vault = ref.watch(secureVaultProvider);

    final nativeId = await channel.getActiveIcon();
    final config = await vault.readSecurityConfig();
    final vaultId = AppIconCatalog.normalizeId(config.appIconId);

    if (nativeId != null && AppIconCatalog.isValidId(nativeId)) {
      if (nativeId == AppIconCatalog.defaultId &&
          vaultId != AppIconCatalog.defaultId) {
        // Pulihkan bila penyimpanan native sempat tereset namun vault
        // masih menyimpan pilihan non-default milik pengguna.
        await channel.setActiveIcon(vaultId);
        unawaited(
          ref
              .read(localNotificationServiceProvider)
              .refreshAppIcon(iconId: vaultId),
        );
        return vaultId;
      }
      if (nativeId != vaultId) {
        await vault.updateSecurityConfig((c) => c.copyWith(appIconId: nativeId));
      }
      unawaited(
        ref
            .read(localNotificationServiceProvider)
            .refreshAppIcon(iconId: nativeId),
      );
      return nativeId;
    }

    unawaited(
      ref
          .read(localNotificationServiceProvider)
          .refreshAppIcon(iconId: vaultId),
    );
    return vaultId;
  }

  /// Menerapkan dan menyimpan pilihan ikon baru secara atomik.
  Future<bool> selectIcon(String iconId) async {
    final targetId = AppIconCatalog.normalizeId(iconId);
    final previousId = state.value ?? AppIconCatalog.defaultId;
    if (previousId == targetId) return true;

    final channel = ref.read(appIconChannelProvider);
    final vault = ref.read(secureVaultProvider);

    state = AsyncData<String>(targetId);
    await vault.updateSecurityConfig((c) => c.copyWith(appIconId: targetId));

    final nativeResult = await channel.setActiveIcon(targetId);
    if (nativeResult == false) {
      await vault.updateSecurityConfig((c) => c.copyWith(appIconId: previousId));
      state = AsyncData<String>(previousId);
      ref.invalidate(appSecurityConfigProvider);
      return false;
    }

    await ref
        .read(localNotificationServiceProvider)
        .refreshAppIcon(iconId: targetId);
    ref.invalidate(appSecurityConfigProvider);
    return true;
  }
}

final activeAppIconProvider =
    AsyncNotifierProvider<ActiveAppIconNotifier, String>(
  ActiveAppIconNotifier.new,
);

/// Pengelola tema antarmuka global (Terang / Gelap).
/// Membaca konfigurasi awal secara sinkron sebelum frame pertama dan
/// menyinkronkan perubahan ke `SecureVaultService` serta `SharedPreferences` native.
class ThemeModeNotifier extends Notifier<ThemeMode> {
  bool _userChangedThisSession = false;
  bool? _lastNativeSyncedDark;

  @override
  ThemeMode build() {
    final initial = ref.watch(initialSecurityConfigProvider);
    _lastNativeSyncedDark = initial?.isDarkMode;
    return (initial?.isDarkMode ?? false) ? ThemeMode.dark : ThemeMode.light;
  }

  /// Sinkronisasi pasif saat konfigurasi vault selesai dimuat jika belum diubah manual.
  void syncFromConfig(AppSecurityConfig config) {
    if (_userChangedThisSession) return;
    final desired = config.isDarkMode ? ThemeMode.dark : ThemeMode.light;
    if (state != desired) {
      state = desired;
    }
    if (_lastNativeSyncedDark != config.isDarkMode) {
      _lastNativeSyncedDark = config.isDarkMode;
      unawaited(ref.read(themeChannelProvider).setDarkMode(config.isDarkMode));
    }
  }

  Future<void> setDarkMode(bool isDark) async {
    _userChangedThisSession = true;
    _lastNativeSyncedDark = isDark;
    final next = isDark ? ThemeMode.dark : ThemeMode.light;
    if (state != next) {
      state = next;
    }
    final vault = ref.read(secureVaultProvider);
    final channel = ref.read(themeChannelProvider);
    try {
      await Future.wait<void>([
        channel.setDarkMode(isDark),
        vault.updateSecurityConfig(
          (current) => current.copyWith(themeMode: isDark ? 'dark' : 'light'),
        ),
      ]);
    } catch (e) {
      debugPrint('Gagal menyimpan preferensi tema: $e');
    }
  }

  Future<void> toggle() => setDarkMode(state != ThemeMode.dark);
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

/// Pengelola bahasa antarmuka aplikasi (`Indonesia` / `Inggris`).
/// Dibaca sinkron sebelum frame pertama dan tersimpan persisten di brankas.
class AppLanguageNotifier extends Notifier<AppLanguage> {
  bool _userChangedThisSession = false;

  @override
  AppLanguage build() {
    final initial = ref.watch(initialSecurityConfigProvider);
    final lang = initial?.language ?? AppLanguage.id;
    AppStrings.setCurrent(lang);
    return lang;
  }

  void syncFromConfig(AppSecurityConfig config) {
    if (_userChangedThisSession) return;
    final desired = config.language;
    AppStrings.setCurrent(desired);
    if (state != desired) {
      state = desired;
    }
  }

  Future<void> setLanguage(AppLanguage next) async {
    _userChangedThisSession = true;
    AppStrings.setCurrent(next);
    if (state != next) {
      state = next;
    }
    final vault = ref.read(secureVaultProvider);
    try {
      await vault.updateSecurityConfig(
        (current) => current.copyWith(languageCode: next.code),
      );
      unawaited(WatchdogService.reloadSites());
      unawaited(
        WidgetBridgeChannel.instance.syncFromRepositories(
          sites: ref.read(siteRepositoryProvider),
          academic: ref.read(academicRepositoryProvider),
          inbox: ref.read(notificationInboxRepositoryProvider),
          readSecurityConfig: vault.readSecurityConfig,
        ),
      );
    } catch (e) {
      debugPrint('Gagal menyimpan preferensi bahasa: $e');
    }
  }
}

final appLanguageProvider = NotifierProvider<AppLanguageNotifier, AppLanguage>(
  AppLanguageNotifier.new,
);

class _PowerLifecycleObserver with WidgetsBindingObserver {
  _PowerLifecycleObserver({required this.onEvent});

  final void Function(bool force) onEvent;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.paused) {
      onEvent(false);
    }
  }
}

/// Penanda apakah overlay Splash Screen **02 Logo Draw** aktif di `WebVaultApp`.
/// Pengujian widget non-splash dapat meng-override ke `false`.
final startupSplashEnabledProvider = Provider<bool>((_) => true);

final widgetBridgeProvider = Provider<WidgetBridgeChannel>(
  (_) => WidgetBridgeChannel.instance,
);


