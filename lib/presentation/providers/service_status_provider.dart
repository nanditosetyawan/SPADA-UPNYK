import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/security/secure_vault_service.dart';
import '../../core/telemetry/power_metrics_channel.dart';
import '../../core/telemetry/scheduler_channel.dart';
import '../../engine/background/watchdog_service.dart';
import '../widgets/spada_sync_dialog.dart';
import 'app_providers.dart';

/// Status runtime layanan latar belakang dan izin terkait.
class ServiceStatusState {
  const ServiceStatusState({
    this.isRunning = false,
    this.isBusy = false,
    this.activeSiteCount = 0,
    this.lastMessage,
    this.lastUpdateAt,
    this.notificationGranted = true,
    this.batteryOptimizationIgnored = true,
    this.exactAlarmGranted = true,
    this.engineMode = WatchdogEngineMode.ecoSleep,
    this.batteryMode = WatchdogBatteryMode.saver,
    this.ecoStatus = const EcoSchedulerStatus(),
    this.wifiOnlySync = false,
  });

  final bool isRunning;
  final bool isBusy;
  final int activeSiteCount;
  final String? lastMessage;
  final DateTime? lastUpdateAt;
  final bool notificationGranted;
  final bool batteryOptimizationIgnored;
  final bool exactAlarmGranted;
  final WatchdogEngineMode engineMode;
  final WatchdogBatteryMode batteryMode;
  final EcoSchedulerStatus ecoStatus;
  final bool wifiOnlySync;

  BackgroundCheckPreset get checkPreset =>
      BackgroundCheckPreset.fromConfig(engineMode, batteryMode);

  bool get hasPermissionWarning =>
      !notificationGranted ||
      (engineMode == WatchdogEngineMode.foreground &&
          !batteryOptimizationIgnored);

  ServiceStatusState copyWith({
    bool? isRunning,
    bool? isBusy,
    int? activeSiteCount,
    Object? lastMessage = _unset,
    Object? lastUpdateAt = _unset,
    bool? notificationGranted,
    bool? batteryOptimizationIgnored,
    bool? exactAlarmGranted,
    WatchdogEngineMode? engineMode,
    WatchdogBatteryMode? batteryMode,
    EcoSchedulerStatus? ecoStatus,
    bool? wifiOnlySync,
  }) {
    return ServiceStatusState(
      isRunning: isRunning ?? this.isRunning,
      isBusy: isBusy ?? this.isBusy,
      activeSiteCount: activeSiteCount ?? this.activeSiteCount,
      lastMessage: identical(lastMessage, _unset)
          ? this.lastMessage
          : lastMessage as String?,
      lastUpdateAt: identical(lastUpdateAt, _unset)
          ? this.lastUpdateAt
          : lastUpdateAt as DateTime?,
      notificationGranted: notificationGranted ?? this.notificationGranted,
      batteryOptimizationIgnored:
          batteryOptimizationIgnored ?? this.batteryOptimizationIgnored,
      exactAlarmGranted: exactAlarmGranted ?? this.exactAlarmGranted,
      engineMode: engineMode ?? this.engineMode,
      batteryMode: batteryMode ?? this.batteryMode,
      ecoStatus: ecoStatus ?? this.ecoStatus,
      wifiOnlySync: wifiOnlySync ?? this.wifiOnlySync,
    );
  }
}

const Object _unset = Object();

class ServiceStatusNotifier extends Notifier<ServiceStatusState> {
  StreamSubscription<Map<String, dynamic>?>? _sub;
  StreamSubscription<Map<String, dynamic>?>? _academicSub;
  final SchedulerChannel _scheduler = SchedulerChannel();
  SecureVaultService get _vault => ref.read(secureVaultProvider);

  Future<void> _waitUntilForegroundStopped() async {
    for (var i = 0; i < 6; i++) {
      if (!await WatchdogService.isRunning()) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  @override
  ServiceStatusState build() {
    _listenServiceEvents();
    unawaited(refresh());
    return const ServiceStatusState();
  }

  void _listenServiceEvents() {
    try {
      _sub?.cancel();
      _academicSub?.cancel();
      _sub = FlutterBackgroundService()
          .on(WatchdogService.eventStatusUpdate)
          .listen((event) {
        if (event == null) return;
        if (state.engineMode != WatchdogEngineMode.foreground) return;
        final running = event['running'] as bool? ?? state.isRunning;
        final count =
            (event['activeSiteCount'] as num?)?.toInt() ?? state.activeSiteCount;
        final msg = event['message'] as String?;
        final ts = (event['timestamp'] as num?)?.toInt();
        state = state.copyWith(
          isRunning: running,
          activeSiteCount: count,
          lastMessage: msg,
          lastUpdateAt:
              ts != null ? DateTime.fromMillisecondsSinceEpoch(ts) : null,
        );
      });
      _academicSub = FlutterBackgroundService()
          .on(WatchdogService.eventAcademicUpdated)
          .listen((event) {
        final siteId = event?['siteId'] as String?;
        if (siteId == null || siteId.isEmpty) return;
        invalidateSpadaAcademicProvidersWithContainer(
          ref.container,
          siteId,
          includeAccount: false,
        );
        SpadaSyncSessionManager.notifyDataChanged();
      });
      ref.onDispose(() {
        _sub?.cancel();
        _academicSub?.cancel();
      });
    } catch (_) {
      // Lingkungan uji tanpa platform channel.
    }
  }

  Future<void> refresh() async {
    AppSecurityConfig cfg = const AppSecurityConfig();
    try {
      cfg = await _vault.readSecurityConfig();
    } catch (_) {}

    var fgRunning = await WatchdogService.isRunning();
    var ecoStatus = await _scheduler.getStatus();
    var activeCount = state.activeSiteCount;
    try {
      activeCount = (await ref.read(siteRepositoryProvider).getActive()).length;
    } catch (_) {}

    // Migrasi halus dari Foreground Service lama ke Mode Hening default, atau
    // aktifkan kembali Mode Hening bila situs aktif & user sudah men-setelnya.
    if (cfg.engineMode == WatchdogEngineMode.ecoSleep && fgRunning) {
      await WatchdogService.stop();
      await _waitUntilForegroundStopped();
      if (cfg.autoSyncConfigured && activeCount > 0) {
        final intervalMin = WatchdogService.resolveEcoJobIntervalMinutes(
          cfg.batteryMode,
        );
        await _scheduler.schedulePeriodic(
          intervalMinutes: intervalMin,
          wifiOnly: false,
        );
      }
      fgRunning = await WatchdogService.isRunning();
      ecoStatus = await _scheduler.getStatus();
    } else if (cfg.engineMode == WatchdogEngineMode.ecoSleep &&
        cfg.autoSyncConfigured &&
        activeCount > 0 &&
        !ecoStatus.scheduled &&
        !ecoStatus.explicitlyStopped) {
      final intervalMin = WatchdogService.resolveEcoJobIntervalMinutes(
        cfg.batteryMode,
      );
      await _scheduler.schedulePeriodic(
        intervalMinutes: intervalMin,
        wifiOnly: false,
      );
      ecoStatus = await _scheduler.getStatus();
    }

    final notif = await _isGranted(Permission.notification);
    final battery = await _isGranted(Permission.ignoreBatteryOptimizations);
    final exactAlarm = await _isGranted(Permission.scheduleExactAlarm);
    final running = cfg.engineMode == WatchdogEngineMode.ecoSleep
        ? ecoStatus.isActive
        : fgRunning;

    state = state.copyWith(
      isRunning: running,
      activeSiteCount: activeCount,
      notificationGranted: notif,
      batteryOptimizationIgnored: battery,
      exactAlarmGranted: exactAlarm,
      engineMode: cfg.engineMode,
      batteryMode: cfg.batteryMode,
      ecoStatus: ecoStatus,
      wifiOnlySync: false,
    );
  }

  Future<bool> start() => _startInternal(requestPermission: true);

  /// Menyalakan layanan latar tanpa memicu prompt izin baru ketika user
  /// menekan tombol Skip di tutorial pasca-login.
  Future<bool> startFromTutorialSkip() =>
      _startInternal(requestPermission: false);

  Future<bool> _startInternal({required bool requestPermission}) async {
    final prevRunning = state.isRunning;
    state = state.copyWith(isBusy: true, isRunning: true);
    if (requestPermission) {
      final notif = await _isGranted(Permission.notification);
      if (!notif) {
        await requestNotificationPermission();
      }
    }
    AppSecurityConfig cfg = const AppSecurityConfig();
    try {
      cfg = await _vault.updateSecurityConfig(
        (cur) => cur.autoSyncConfigured
            ? cur
            : cur.copyWith(autoSyncConfigured: true),
      );
      ref.invalidate(appSecurityConfigProvider);
    } catch (_) {}

    bool running = prevRunning;
    EcoSchedulerStatus ecoStatus = const EcoSchedulerStatus();
    if (cfg.engineMode == WatchdogEngineMode.ecoSleep) {
      await WatchdogService.stop();
      await _waitUntilForegroundStopped();
      final intervalMin = WatchdogService.resolveEcoJobIntervalMinutes(
        cfg.batteryMode,
      );
      final scheduledOk = await _scheduler.schedulePeriodic(
        intervalMinutes: intervalMin,
        wifiOnly: false,
      );
      await _scheduler.triggerImmediate();
      ecoStatus = await _scheduler.getStatus();
      running = ecoStatus.isActive || scheduledOk;
    } else {
      await _scheduler.cancelPeriodic();
      await WatchdogService.configure();
      final started = await WatchdogService.start();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      running = started || await WatchdogService.isRunning();
    }

    final battery = await _isGranted(Permission.ignoreBatteryOptimizations);
    final notifNow = await _isGranted(Permission.notification);
    final exactAlarm = await _isGranted(Permission.scheduleExactAlarm);
    state = state.copyWith(
      isBusy: false,
      isRunning: running,
      notificationGranted: notifNow,
      batteryOptimizationIgnored: battery,
      exactAlarmGranted: exactAlarm,
      engineMode: cfg.engineMode,
      batteryMode: cfg.batteryMode,
      ecoStatus: ecoStatus,
      wifiOnlySync: false,
    );
    return running;
  }

  Future<void> stop() async {
    state = state.copyWith(isBusy: true, isRunning: false);
    await _scheduler.cancelPeriodic();
    await WatchdogService.stop();
    await _waitUntilForegroundStopped();
    try {
      await _vault.updateSecurityConfig(
        (cfg) => cfg.autoSyncConfigured
            ? cfg
            : cfg.copyWith(autoSyncConfigured: true),
      );
      ref.invalidate(appSecurityConfigProvider);
    } catch (_) {}
    final ecoStatus = await _scheduler.getStatus();
    final fgRunning = await WatchdogService.isRunning();
    state = state.copyWith(
      isBusy: false,
      isRunning: state.engineMode == WatchdogEngineMode.ecoSleep
          ? ecoStatus.isActive
          : fgRunning,
      ecoStatus: ecoStatus,
    );
  }

  Future<void> toggle() async {
    if (state.isRunning) {
      await stop();
    } else {
      await start();
    }
  }

  Future<void> triggerEcoSyncNow() async {
    final beforeRunAt = state.ecoStatus.lastRunAtMs;
    await _scheduler.triggerImmediate(force: true);
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final latest = await _scheduler.getStatus();
      if (latest.lastRunAtMs > beforeRunAt) break;
    }
    await refresh();
  }

  Future<void> applyEngineSettings(AppSecurityConfig updated) async {
    final wasRunning = state.isRunning;
    final effective = updated.wifiOnlySync
        ? updated.copyWith(wifiOnlySync: false)
        : updated;
    if (updated.wifiOnlySync) {
      await _vault.updateSecurityConfig(
        (cur) => cur.copyWith(wifiOnlySync: false),
      );
      ref.invalidate(appSecurityConfigProvider);
    }
    state = state.copyWith(
      engineMode: effective.engineMode,
      batteryMode: effective.batteryMode,
      wifiOnlySync: false,
    );
    if (!wasRunning) {
      await refresh();
      return;
    }
    if (effective.engineMode == WatchdogEngineMode.ecoSleep) {
      await WatchdogService.stop();
      await _waitUntilForegroundStopped();
      await _scheduler.schedulePeriodic(
        intervalMinutes: WatchdogService.resolveEcoJobIntervalMinutes(
          effective.batteryMode,
        ),
        wifiOnly: false,
      );
      // Cooldown-gated: tidak menembak SPADA bila baru saja sync.
      await _scheduler.triggerImmediate();
    } else {
      await _scheduler.cancelPeriodic();
      await WatchdogService.configure();
      final fgRunning = await WatchdogService.isRunning();
      if (!fgRunning) {
        await WatchdogService.start();
      } else {
        await WatchdogService.reloadSites();
      }
    }
    await refresh();
  }

  /// Menerapkan pilihan kecepatan cek latar (30 mnt / 15 mnt / 10 mnt / 5 mnt)
  /// dan otomatis menyalakan layanan bila masih mati.
  Future<void> applyCheckPreset(BackgroundCheckPreset preset) async {
    state = state.copyWith(isBusy: true);
    try {
      final updated = await _vault.updateSecurityConfig(
        (cur) => cur.copyWith(
          engineMode: preset.engineMode,
          batteryMode: preset.batteryMode,
          wifiOnlySync: false,
          autoSyncConfigured: true,
        ),
      );
      ref.invalidate(appSecurityConfigProvider);
      if (state.isRunning) {
        await applyEngineSettings(updated);
      } else {
        await start();
      }
    } finally {
      state = state.copyWith(isBusy: false);
    }
  }

  Future<void> reloadSitesIfRunning() async {
    if (state.engineMode == WatchdogEngineMode.ecoSleep) {
      if (state.ecoStatus.isActive) {
        await _scheduler.triggerImmediate();
      }
      return;
    }
    if (await WatchdogService.isRunning()) {
      await WatchdogService.reloadSites();
    }
  }

  Future<bool> requestExactAlarmPermission() async {
    try {
      final sdkInt = await PowerMetricsChannel().getAndroidSdkInt();
      if (sdkInt != null && sdkInt < 31) {
        state = state.copyWith(exactAlarmGranted: true);
        return true;
      }
      final result = await Permission.scheduleExactAlarm.request();
      final granted = result.isGranted;
      state = state.copyWith(exactAlarmGranted: granted);
      return granted;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> requestNotificationPermission({
    bool openSettingsIfPermanent = false,
  }) async {
    try {
      final before = await Permission.notification.status;
      if (before.isGranted) {
        state = state.copyWith(notificationGranted: true);
        return true;
      }
      if (openSettingsIfPermanent && before.isPermanentlyDenied) {
        await openAppSettings();
        final after = await _isGranted(Permission.notification);
        state = state.copyWith(notificationGranted: after);
        return after;
      }
      final result = await Permission.notification.request();
      final granted = result.isGranted;
      state = state.copyWith(notificationGranted: granted);
      if (!granted && openSettingsIfPermanent && result.isPermanentlyDenied) {
        await openAppSettings();
      }
      return granted;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// Meminta izin notifikasi, pengecualian baterai, & alarm tepat waktu
  /// secara berurutan tepat satu kali saat aplikasi pertama kali dibuka.
  Future<void> requestStartupPermissionsIfNeeded() async {
    final sdkInt = await PowerMetricsChannel().getAndroidSdkInt();
    // Jika plugin native tidak tersedia (mis. lingkungan test/desktop), lewati.
    if (sdkInt == null) return;

    AppSecurityConfig cfg;
    try {
      cfg = await _vault.readSecurityConfig();
    } catch (_) {
      return;
    }
    if (cfg.startupPermissionsPrompted) return;

    // Tandai langsung sebelum dialog OS tampil agar tidak pernah loop saat
    // pengguna kembali dari pengaturan sistem atau menolak izin.
    try {
      await _vault.updateSecurityConfig(
        (cur) => cur.copyWith(startupPermissionsPrompted: true),
      );
      ref.invalidate(appSecurityConfigProvider);
    } catch (_) {}

    // 1. Notifikasi (Android 13+ pakai pop-up runtime OS; Android 8-12 aman cek status).
    if (sdkInt >= 33 && !await _isGranted(Permission.notification)) {
      await requestNotificationPermission();
      await _waitUntilAppResumed();
    }

    // 2. Izin latar belakang / abaikan optimasi baterai (Android 8-16).
    if (!await _isGranted(Permission.ignoreBatteryOptimizations)) {
      await requestIgnoreBatteryOptimization();
      await _waitUntilAppResumed();
    }

    // 3. Alarm & pengingat tepat waktu (Android 12+ / API 31-36; otomatis aktif di Android 8-11).
    if (sdkInt >= 31 && !await _isGranted(Permission.scheduleExactAlarm)) {
      await requestExactAlarmPermission();
      await _waitUntilAppResumed();
    }

    await refresh();
  }

  Future<void> _waitUntilAppResumed() async {
    await Future<void>.delayed(const Duration(milliseconds: 220));
    final binding = WidgetsBinding.instance;
    if (binding.lifecycleState == AppLifecycleState.resumed) return;
    final completer = Completer<void>();
    final observer = _ResumeWaitObserver(() {
      if (!completer.isCompleted) completer.complete();
    });
    binding.addObserver(observer);
    try {
      await completer.future.timeout(
        const Duration(seconds: 6),
        onTimeout: () {},
      );
    } finally {
      binding.removeObserver(observer);
    }
  }

  Future<bool> requestIgnoreBatteryOptimization() async {
    try {
      final result = await Permission.ignoreBatteryOptimizations.request();
      final granted = result.isGranted;
      state = state.copyWith(batteryOptimizationIgnored: granted);
      return granted;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> _isGranted(Permission p) async {
    try {
      return await p.isGranted;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }
}

final serviceStatusProvider =
    NotifierProvider<ServiceStatusNotifier, ServiceStatusState>(
  ServiceStatusNotifier.new,
);

class _ResumeWaitObserver with WidgetsBindingObserver {
  _ResumeWaitObserver(this._onResumed);
  final VoidCallback _onResumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onResumed();
    }
  }
}

