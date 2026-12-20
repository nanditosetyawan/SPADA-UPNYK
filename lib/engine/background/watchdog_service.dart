import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';

import '../../core/constants/app_constants.dart';
import '../../core/constants/notification_channels.dart';
import '../../core/database/app_database.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/security/circuit_breaker.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/utils/jitter_calculator.dart';
import '../../data/models/power_telemetry.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../../data/repositories/notification_inbox_repository.dart';
import '../../data/repositories/notification_log_repository.dart';
import '../../data/repositories/notification_rule_repository.dart';
import '../../data/repositories/power_telemetry_repository.dart';
import '../../data/repositories/session_log_repository.dart';
import '../../data/repositories/site_repository.dart';
import '../moodle/academic_reminder_evaluator.dart';
import '../moodle/moodle_mobile_ws_client.dart';
import '../moodle/spada_parser.dart';
import '../moodle/spada_sync_service.dart';
import '../notifications/local_notification_service.dart';
import '../notifications/notification_router.dart';
import '../notifications/spada_notification_combiner.dart';
import '../webview/cookie_sync_manager.dart';
import '../webview/headless_reauth_runner.dart';
import 'http_form_reauth_runner.dart';
import 'keep_alive_worker.dart';
import 'network_switch_monitor.dart';
import 'notification_poller.dart';

/// Layanan latar belakang Android Foreground Service (`dataSync`).
///
/// Menjaga sesi tetap aktif via [KeepAliveWorker] ber-jitter, memantau
/// notifikasi via [NotificationPoller], dan memulihkan sesi terputus lewat
/// [HeadlessReauthRunner] serta [NetworkSwitchMonitor].
@pragma('vm:entry-point')
class WatchdogService {
  WatchdogService._();

  static const String eventStatusUpdate = 'statusUpdate';
  static const String eventAcademicUpdated = 'academicUpdated';
  static const String cmdStopService = 'stopService';
  static const String cmdReloadSites = 'reloadSites';
  static const String cmdResetCircuitBreaker = 'resetCircuitBreaker';
  static const String cmdSyncAcademic = 'syncAcademic';

  static Future<void> configure({bool autoStartOnBoot = true}) async {
    try {
      await LocalNotificationService.instance.ensureBaseChannels();
    } catch (_) {}
    try {
      final service = FlutterBackgroundService();
      await service.configure(
        androidConfiguration: AndroidConfiguration(
          onStart: onStart,
          autoStart: false,
          autoStartOnBoot: autoStartOnBoot,
          isForegroundMode: true,
          notificationChannelId: NotificationChannels.serviceChannelId,
          initialNotificationTitle: AppStrings.current.bgServiceActiveTitle,
          initialNotificationContent: AppStrings.current.bgServicePreparing,
          foregroundServiceNotificationId:
              NotificationChannels.serviceNotificationId,
          foregroundServiceTypes: const <AndroidForegroundType>[
            AndroidForegroundType.dataSync,
          ],
        ),
        iosConfiguration: IosConfiguration(
          autoStart: false,
          onForeground: onStart,
          onBackground: _onIosBackground,
        ),
      );
    } catch (_) {
      // Abaikan pada lingkungan tanpa plugin (unit test / non-mobile).
    }
  }

  static Future<bool> start() async {
    try {
      await LocalNotificationService.instance.ensureBaseChannels();
    } catch (_) {}
    try {
      return await FlutterBackgroundService().startService();
    } catch (_) {
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      FlutterBackgroundService().invoke(cmdStopService);
    } catch (_) {}
  }

  static Future<void> reloadSites() async {
    try {
      FlutterBackgroundService().invoke(cmdReloadSites);
    } catch (_) {}
  }

  static Future<void> resetCircuitBreaker(String siteId) async {
    try {
      FlutterBackgroundService().invoke(
        cmdResetCircuitBreaker,
        <String, dynamic>{'siteId': siteId},
      );
    } catch (_) {}
  }

  static Future<void> syncAcademic([String? siteId]) async {
    try {
      FlutterBackgroundService().invoke(
        cmdSyncAcademic,
        <String, dynamic>{if (siteId != null) 'siteId': siteId},
      );
    } catch (_) {}
  }

  static Future<bool> isRunning() async {
    try {
      return await FlutterBackgroundService().isRunning();
    } catch (e, st) {
      debugPrint('WatchdogService.start err: $e\n$st');
      return false;
    }
  }

  /// Jam hening malam (23:00 - 05:30) untuk melonggarkan polling latar belakang.
  static bool isQuietNight(DateTime now) =>
      now.hour >= 23 || now.hour < 5 || (now.hour == 5 && now.minute < 30);

  /// Jeda minimal ketat antar-siklus jaringan latar ke SPADA agar "Terakhir akses"
  /// tidak pernah bocor lebih cepat dari angka pilihan pengguna:
  /// - Hemat (30 mnt)   -> minimal 28 mnt
  /// - Sedang (15 mnt)  -> minimal 14 mnt
  /// - Cepat (10 mnt)   -> minimal 9 mnt 45 dtk
  /// - Agresif (5 mnt)  -> minimal 4 mnt 45 dtk
  static Duration resolveStrictCooldown(WatchdogBatteryMode mode) {
    switch (mode) {
      case WatchdogBatteryMode.saver:
        return const Duration(minutes: 28);
      case WatchdogBatteryMode.balanced:
        return const Duration(minutes: 14);
      case WatchdogBatteryMode.fast10m:
        return const Duration(minutes: 9, seconds: 45);
      case WatchdogBatteryMode.realtime:
        return const Duration(minutes: 4, seconds: 45);
    }
  }

  /// Interval siklus jaringan gabungan sesuai mode yang dipilih pengguna.
  static Duration resolveCycleInterval(
    WatchdogBatteryMode mode, {
    bool quietNight = false,
  }) {
    switch (mode) {
      case WatchdogBatteryMode.saver:
        return Duration(minutes: quietNight ? 60 : 30);
      case WatchdogBatteryMode.balanced:
        return Duration(minutes: quietNight ? 30 : 15);
      case WatchdogBatteryMode.fast10m:
        return Duration(minutes: quietNight ? 20 : 10);
      case WatchdogBatteryMode.realtime:
        return Duration(minutes: quietNight ? 10 : 5);
    }
  }

  /// Menentukan interval keep-alive berdasarkan [mode] baterai & jam malam.
  /// Selalu selaras dengan interval pilihan (30/15/10/5 menit) agar tidak bocor.
  static Duration resolveKeepAliveInterval(
    int profileSec,
    WatchdogBatteryMode mode, {
    bool quietNight = false,
  }) =>
      resolveCycleInterval(mode, quietNight: quietNight);

  /// Menentukan interval REST notification poll berdasarkan [mode] baterai.
  /// Diselaraskan dengan siklus utama agar tidak membangunkan radio lebih cepat
  /// dari pilihan pengguna (30/15/10/5 menit).
  static Duration resolveRestPollInterval(
    int profileSec,
    WatchdogBatteryMode mode, {
    bool quietNight = false,
  }) =>
      resolveCycleInterval(mode, quietNight: quietNight);

  /// Interval Android `JobScheduler` (minimal 15 menit pada Android API 26+).
  static int resolveEcoJobIntervalMinutes(WatchdogBatteryMode mode) {
    switch (mode) {
      case WatchdogBatteryMode.saver:
        return AppConstants.defaultEcoJobIntervalMinutes;
      case WatchdogBatteryMode.balanced:
      case WatchdogBatteryMode.fast10m:
      case WatchdogBatteryMode.realtime:
        return 15;
    }
  }

  /// Menentukan interval scan HTML mata kuliah SPADA berdasarkan [mode] baterai.
  static Duration resolveAcademicSyncInterval(
    WatchdogBatteryMode mode, {
    bool quietNight = false,
  }) =>
      resolveCycleInterval(mode, quietNight: quietNight);

  /// Menentukan jeda maksimum antar full scan seluruh mata kuliah (untuk
  /// menangkap perubahan acak dosen tanpa event kalender, mis. sesi presensi
  /// tambahan di luar hari terjadwal atau materi/tugas baru).
  static Duration resolveFullCourseScanInterval(
    WatchdogBatteryMode mode, {
    bool quietNight = false,
  }) {
    switch (mode) {
      case WatchdogBatteryMode.saver:
        return Duration(minutes: quietNight ? 120 : 60);
      case WatchdogBatteryMode.balanced:
        return Duration(minutes: quietNight ? 90 : 45);
      case WatchdogBatteryMode.fast10m:
        return Duration(minutes: quietNight ? 60 : 30);
      case WatchdogBatteryMode.realtime:
        return Duration(minutes: quietNight ? 30 : 15);
    }
  }

  @pragma('vm:entry-point')
  static Future<bool> _onIosBackground(ServiceInstance service) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    return true;
  }

  @pragma('vm:entry-point')
  static Future<void> onStart(ServiceInstance service) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();

    final db = AppDatabase();
    final vault = SecureVaultService();
    var earlyStopRequested = false;
    var disposed = false;

    service.on(cmdStopService).listen((_) async {
      earlyStopRequested = true;
      if (disposed) {
        await service.stopSelf();
      }
    });

    // Penjaga Ganda Anti-Bocor Mesin: bila konfigurasi saat ini bukan
    // foreground (Hemat/Sedang) atau sakelar Auto-Cek Latar sudah OFF, segera
    // matikan Foreground Service agar tidak pernah berjalan diam-diam.
    try {
      vault.clearMemoryCache();
      final bootSec = await vault.readSecurityConfig();
      if (bootSec.engineMode != WatchdogEngineMode.foreground ||
          !bootSec.isAutoSyncEnabled ||
          earlyStopRequested) {
        disposed = true;
        await service.stopSelf();
        return;
      }
    } catch (_) {}

    final sitesRepo = SiteRepository(db, vault);
    final academicRepo = AcademicRepository(db);
    final ruleRepo = NotificationRuleRepository(db);
    final notifLogRepo = NotificationLogRepository(db);
    final notifInboxRepo = NotificationInboxRepository(db);
    final sessionLogRepo = SessionLogRepository(db);
    final telemetryRepo = PowerTelemetryRepository(db);
    final notifService = LocalNotificationService()
      ..configureUrgentSettingsReader(() async {
        final s = await vault.readSecurityConfig();
        return (
          forceMaxVolume: s.urgentForceMaxVolume,
          cachedDndGranted: s.urgentDndPolicyGrantedCached,
        );
      });
    try {
      await notifService.initialize();
      final cfg = await vault.readSecurityConfig();
      await notifService.refreshAppIcon(iconId: cfg.appIconId);
    } catch (_) {}

    final router = NotificationRouter(
      notificationLogs: notifLogRepo,
      rules: ruleRepo,
      dispatcher: notifService,
      notificationInbox: notifInboxRepo,
      sessionLogs: sessionLogRepo,
      defaultFallbackSound: () async =>
          (await vault.readSecurityConfig()).resolveGeneralSound(),
    );
    final combiner = SpadaNotificationCombiner(
      sites: sitesRepo,
      academicRepo: academicRepo,
      inboxRepo: notifInboxRepo,
      router: router,
      readSoundConfig: vault.readSecurityConfig,
    );
    final reminderEvaluator = AcademicReminderEvaluator(
      academicRepo: academicRepo,
      notificationService: notifService,
      notificationInbox: notifInboxRepo,
      sessionLogs: sessionLogRepo,
      readSoundConfig: vault.readSecurityConfig,
    );
    final sharedDio = TlsTrustHelper.createConfiguredDio();
    final wsClient = MoodleMobileWsClient(
      sites: sitesRepo,
      sessionLogs: sessionLogRepo,
      dio: sharedDio,
    );
    final spadaSync = SpadaSyncService(
      sites: sitesRepo,
      academicRepo: academicRepo,
      router: router,
      evaluator: reminderEvaluator,
      notificationInbox: notifInboxRepo,
      notificationCombiner: combiner,
      sessionLogs: sessionLogRepo,
      localNotifs: notifService,
      wsClient: wsClient,
      dio: sharedDio,
      readSoundConfig: vault.readSecurityConfig,
    );
    final keepAlive =
        KeepAliveWorker(sitesRepo, dio: sharedDio, logs: sessionLogRepo);
    final poller = NotificationPoller(
      sites: sitesRepo,
      router: router,
      spadaCombiner: combiner,
      dio: sharedDio,
      wsClient: wsClient,
      enableUnreadCountGate: true,
    );
    final jitter = JitterCalculator(random: Random());
    final breaker = CircuitBreaker();
    final httpReauth = HttpFormReauthRunner(
      sites: sitesRepo,
      circuitBreaker: breaker,
      dio: sharedDio,
      logs: sessionLogRepo,
    );
    final headlessReauth = HeadlessReauthRunner(
      sites: sitesRepo,
      cookieSync: CookieSyncManager(vault),
      circuitBreaker: breaker,
      logs: sessionLogRepo,
    );
    final netMonitor = NetworkSwitchMonitor();

    final runners = <_SiteLoopRunner>[];
    final recovering = <String>{};
    var batteryMode = WatchdogBatteryMode.saver;
    var isOnMobileData = false;
    int? lastHeartbeatAt;

    bool detectMobile(List<ConnectivityResult> list) =>
        list.contains(ConnectivityResult.mobile) &&
        !list.contains(ConnectivityResult.wifi) &&
        !list.contains(ConnectivityResult.ethernet);

    try {
      final initialConn = await Connectivity().checkConnectivity();
      isOnMobileData = detectMobile(initialConn);
    } catch (_) {}

    Future<void> recordTelemetry({
      required PowerWorkType type,
      int httpReqs = 0,
      int rxBytes = 0,
      int txBytes = 0,
      int workMs = 0,
      bool countNetworkEvent = true,
    }) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final prev = lastHeartbeatAt;
      lastHeartbeatAt = nowMs;
      var heartbeatMs = 0;
      if (prev != null) {
        final dt = nowMs - prev;
        if (dt > 0 && dt <= const Duration(minutes: 45).inMilliseconds) {
          heartbeatMs = dt;
        }
      }
      try {
        await telemetryRepo.recordWorkEvent(
          type: type,
          httpReqs: httpReqs,
          rxBytes: rxBytes,
          txBytes: txBytes,
          workMs: workMs,
          onMobileData: isOnMobileData,
          countNetworkEvent: countNetworkEvent,
          heartbeatMs: heartbeatMs,
          batteryMode: batteryMode.value,
        );
      } catch (_) {}
    }

    void emitStatus(String message, {int? siteCount, bool allowStopped = false}) {
      if (disposed && !allowStopped) return;
      service.invoke(eventStatusUpdate, <String, dynamic>{
        'running': !disposed,
        'activeSiteCount': siteCount ?? runners.length,
        'message': LogSanitizer.sanitize(message),
        'timestamp': DateTime.now().millisecondsSinceEpoch,
      });
    }

    Future<void> updateForegroundText(String content) async {
      if (service is AndroidServiceInstance) {
        try {
          await service.setForegroundNotificationInfo(
            title: 'WebVault Watchdog',
            content: content,
          );
        } catch (_) {}
      }
    }

    Future<void> recoverSession(SiteProfile site) async {
      if (disposed || !recovering.add(site.id)) return;
      try {
        vault.clearMemoryCache();
        final latest = await sitesRepo.getById(site.id);
        if (latest == null || !latest.isActive) return;
        final initMeta = await sitesRepo.readSessionMeta(site.id);
        if (initMeta?['manualLogout'] == true) return;
        if (latest.authStatus == AuthStatus.manualActionRequired &&
            breaker.stateOf(site.id) == CircuitState.open) {
          return;
        }

        final startedAtMs = DateTime.now().millisecondsSinceEpoch;
        if (latest.authStatus == AuthStatus.active) {
          final pingCheck = await keepAlive.ping(latest);
          if (pingCheck.status == KeepAliveStatus.ok) {
            breaker.reset(site.id);
            try {
              await notifService.cancelManualActionRequired(site.id);
            } catch (_) {}
            return;
          }
        }

        emitStatus(AppStrings.current.bgSiteRestoring(latest.name));

        final sw = Stopwatch()..start();
        // Jalur utama: HTTP form reauth murni via Dio (aman tanpa Activity).
        final httpRes = await httpReauth.reauthenticate(latest);
        if (httpRes.isSuccess) {
          sw.stop();
          unawaited(
            recordTelemetry(
              type: PowerWorkType.reauth,
              httpReqs: 2,
              workMs: sw.elapsedMilliseconds,
            ),
          );
          try {
            await notifService.cancelManualActionRequired(latest.id);
          } catch (_) {}
          emitStatus(AppStrings.current.bgSiteRestored(latest.name));
          if (latest.notificationMode == NotificationMode.websocket) {
            poller.startWebSocket(latest);
          }
          return;
        }

        Future<bool> shouldSuppressManualAlert() async {
          vault.clearMemoryCache();
          final postMeta = await sitesRepo.readSessionMeta(latest.id);
          if (postMeta?['manualLogout'] == true) return true;
          final postSite = await sitesRepo.getById(latest.id);
          final fgRecovered = postSite?.authStatus == AuthStatus.active &&
              ((postMeta?['lastKeepAliveAt'] as num?)?.toInt() ?? 0) >=
                  startedAtMs;
          return fgRecovered;
        }

        // Fallback ke HeadlessWebView hanya jika form bukan HTML statis (SPA).
        if (httpRes.status == HttpFormReauthStatus.unsupportedForm) {
          final webRes = await headlessReauth.reauthenticate(latest);
          sw.stop();
          unawaited(
            recordTelemetry(
              type: PowerWorkType.reauth,
              httpReqs: 2,
              workMs: sw.elapsedMilliseconds,
            ),
          );
          if (webRes.isSuccess) {
            try {
              await notifService.cancelManualActionRequired(latest.id);
            } catch (_) {}
            emitStatus(AppStrings.current.bgSiteRestored(latest.name));
            if (latest.notificationMode == NotificationMode.websocket) {
              poller.startWebSocket(latest);
            }
            return;
          }
          if (await shouldSuppressManualAlert()) return;
          await notifService.showManualActionRequired(
            siteId: latest.id,
            siteName: latest.name,
            reason: webRes.status == HeadlessReauthStatus.circuitOpen
                ? AppStrings.current.bgAutoLoginLimit
                : webRes.message,
            targetUrl: latest.baseUrl,
          );
          emitStatus(AppStrings.current.bgSiteManualNeeded(latest.name));
          return;
        }

        if (await shouldSuppressManualAlert()) return;
        await notifService.showManualActionRequired(
          siteId: latest.id,
          siteName: latest.name,
          reason: httpRes.status == HttpFormReauthStatus.circuitOpen
              ? AppStrings.current.bgAutoLoginLimit
              : httpRes.message,
          targetUrl: latest.baseUrl,
        );
        emitStatus(AppStrings.current.bgSiteManualNeeded(latest.name));
      } finally {
        recovering.remove(site.id);
      }
    }

    Future<void> handleNetworkSwitch(List<ConnectivityResult> results) async {
      if (disposed) return;
      isOnMobileData = detectMobile(results);
      final label = results.map((r) => r.name).join('+');
      vault.clearMemoryCache();
      try {
        final curSec = await vault.readSecurityConfig();
        if (curSec.engineMode != WatchdogEngineMode.foreground) {
          disposed = true;
          await netMonitor.stop();
          await service.stopSelf();
          return;
        }
        batteryMode = curSec.batteryMode;
      } catch (_) {}
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final minGapMs =
          WatchdogService.resolveStrictCooldown(batteryMode).inMilliseconds;
      for (final runner in runners.toList()) {
        final s = runner.site;
        final meta = await sitesRepo.readSessionMeta(s.id);
        if (meta?['manualLogout'] == true) continue;
        final lastNetAt = max(
          (meta?['lastBgNetworkSyncAt'] as num?)?.toInt() ?? 0,
          (meta?['lastKeepAliveAt'] as num?)?.toInt() ?? 0,
        );
        if (lastNetAt > 0 && nowMs - lastNetAt < minGapMs) {
          // Masih dalam jendela cooldown mode pilihan: jangan bocor ping dini.
          continue;
        }
        emitStatus(AppStrings.current.bgNetworkChangedStatus(label));
        try {
          await sessionLogRepo.add(
            siteId: s.id,
            type: SessionEventType.networkChange,
            message: AppStrings.current.bgNetworkChangedLog(label),
          );
        } catch (_) {}
        final outcome = await keepAlive.ping(s);
        if (outcome.status == KeepAliveStatus.ok) {
          final latestMeta =
              await sitesRepo.readSessionMeta(s.id) ?? <String, dynamic>{};
          await sitesRepo.saveSessionMeta(s.id, <String, dynamic>{
            ...latestMeta,
            'lastKeepAliveAt': nowMs,
            'lastBgNetworkSyncAt': nowMs,
          });
        } else if (outcome.status == KeepAliveStatus.expired) {
          await recoverSession(s);
        }
      }
    }

    Future<void> startLoops() async {
      for (final r in runners) {
        await r.dispose();
      }
      runners.clear();
      if (disposed) return;

      // Wajib bersihkan cache Keystore lintas isolate agar perubahan mode
      // (Cepat <-> Agresif <-> Hemat) atau ganti akun langsung terbaca akurat.
      vault.clearMemoryCache();
      try {
        final sec = await vault.readSecurityConfig();
        AppStrings.setCurrent(sec.language);
        if (sec.engineMode != WatchdogEngineMode.foreground ||
            !sec.isAutoSyncEnabled ||
            earlyStopRequested) {
          disposed = true;
          await netMonitor.stop();
          await poller.dispose();
          sharedDio.close(force: true);
          emitStatus(
            AppStrings.current.bgSwitchedEco,
            siteCount: 0,
            allowStopped: true,
          );
          await service.stopSelf();
          return;
        }
        batteryMode = sec.batteryMode;
      } catch (_) {}

      List<SiteProfile> activeSites = const <SiteProfile>[];
      try {
        activeSites = await sitesRepo.getActive();
      } catch (e) {
        emitStatus(
          AppStrings.current.bgLoadProfileFailed(LogSanitizer.sanitizeError(e)),
        );
        return;
      }

      for (final site in activeSites) {
        final runner = _SiteLoopRunner(
          site: site,
          vault: vault,
          sitesRepo: sitesRepo,
          keepAlive: keepAlive,
          poller: poller,
          spadaSync: spadaSync,
          reminderEvaluator: reminderEvaluator,
          jitter: jitter,
          getBatteryMode: () => batteryMode,
          setBatteryMode: (m) => batteryMode = m,
          onSwitchedToEcoSleep: () async {
            if (disposed) return;
            disposed = true;
            await netMonitor.stop();
            for (final r in runners.toList()) {
              await r.dispose();
            }
            runners.clear();
            await poller.dispose();
            sharedDio.close(force: true);
            await service.stopSelf();
          },
          recordTelemetry: recordTelemetry,
          onExpired: recoverSession,
          onPingOk: (s) {
            final l10n = AppStrings.current;
            final modeLabel = l10n.isEn
                ? switch (batteryMode) {
                    WatchdogBatteryMode.saver => 'Eco (30m)',
                    WatchdogBatteryMode.balanced => 'Balanced (15m)',
                    WatchdogBatteryMode.fast10m => 'Fast (10m)',
                    WatchdogBatteryMode.realtime => 'Aggressive (5m)',
                  }
                : batteryMode.label;
            emitStatus(l10n.bgPingActive(s.name, modeLabel));
          },
          onAcademicSynced: (s) => service.invoke(
            eventAcademicUpdated,
            <String, dynamic>{
              'siteId': s.id,
              'timestamp': DateTime.now().millisecondsSinceEpoch,
            },
          ),
        );
        runners.add(runner);
        runner.start();
      }

      final l10n = AppStrings.current;
      final modeShort = l10n.isEn
          ? switch (batteryMode) {
              WatchdogBatteryMode.saver => 'Eco (30m)',
              WatchdogBatteryMode.balanced => 'Balanced (15m)',
              WatchdogBatteryMode.fast10m => 'Fast (10m)',
              WatchdogBatteryMode.realtime => 'Aggressive (5m)',
            }
          : batteryMode.label;
      final summary = activeSites.isEmpty
          ? l10n.bgNoActiveSites
          : l10n.bgMonitoringSites(activeSites.length, modeShort);
      await updateForegroundText(summary);
      emitStatus(summary, siteCount: activeSites.length);
    }

    if (service is AndroidServiceInstance) {
      unawaited(service.setAsForegroundService());
      service.on('setAsForeground').listen((_) => service.setAsForegroundService());
      service.on('setAsBackground').listen((_) => service.setAsBackgroundService());
    }

    service.on(cmdReloadSites).listen((_) => unawaited(startLoops()));

    service.on(cmdResetCircuitBreaker).listen((event) {
      final siteId = event?['siteId'] as String?;
      if (siteId == null || siteId.isEmpty) return;
      breaker.reset(siteId);
      unawaited(sitesRepo.updateAuthStatus(siteId, AuthStatus.active));
      emitStatus(AppStrings.current.bgCircuitBreakerReset);
    });

    service.on(cmdSyncAcademic).listen((event) {
      final targetSiteId = event?['siteId'] as String?;
      for (final r in runners.toList()) {
        if (targetSiteId != null && r.site.id != targetSiteId) continue;
        if (!SpadaParser.isMoodleSite(r.site)) continue;
        unawaited(r.triggerAcademicSyncNow());
      }
    });

    service.on(cmdStopService).listen((_) async {
      disposed = true;
      await netMonitor.stop();
      for (final r in runners) {
        await r.dispose();
      }
      runners.clear();
      await poller.dispose();
      sharedDio.close(force: true);
      // Jangan memanggil db.close() agar Main UI Isolate tidak terkena database_closed.
      emitStatus(
        AppStrings.current.bgServiceStopped,
        siteCount: 0,
        allowStopped: true,
      );
      await service.stopSelf();
    });

    if (earlyStopRequested) {
      disposed = true;
      sharedDio.close(force: true);
      await service.stopSelf();
      return;
    }

    await startLoops();
    if (disposed) return;
    await netMonitor.start(handleNetworkSwitch);
  }
}

class _SiteLoopRunner {
  _SiteLoopRunner({
    required this.site,
    required this.vault,
    required this.sitesRepo,
    required this.keepAlive,
    required this.poller,
    required this.spadaSync,
    required this.reminderEvaluator,
    required this.jitter,
    required this.getBatteryMode,
    required this.setBatteryMode,
    required this.onSwitchedToEcoSleep,
    required this.recordTelemetry,
    required this.onExpired,
    required this.onPingOk,
    required this.onAcademicSynced,
  });

  final SiteProfile site;
  final SecureVaultService vault;
  final SiteRepository sitesRepo;
  final KeepAliveWorker keepAlive;
  final NotificationPoller poller;
  final SpadaSyncService spadaSync;
  final AcademicReminderEvaluator reminderEvaluator;
  final JitterCalculator jitter;
  final WatchdogBatteryMode Function() getBatteryMode;
  final void Function(WatchdogBatteryMode mode) setBatteryMode;
  final Future<void> Function() onSwitchedToEcoSleep;
  final Future<void> Function({
    required PowerWorkType type,
    int httpReqs,
    int rxBytes,
    int txBytes,
    int workMs,
    bool countNetworkEvent,
  }) recordTelemetry;
  final Future<void> Function(SiteProfile site) onExpired;
  final void Function(SiteProfile site) onPingOk;
  final void Function(SiteProfile site) onAcademicSynced;

  bool _stopped = false;
  Timer? _networkCycleTimer;
  Timer? _reminderTimer;

  /// Membaca ulang kondisi sesi & konfigurasi segar dari brankas (bebas cache
  /// basi lintas isolate) sebelum tiap siklus jaringan berjalan.
  Future<bool> _canRunNetworkNow() async {
    vault.clearMemoryCache();
    try {
      final sec = await vault.readSecurityConfig();
      if (sec.engineMode != WatchdogEngineMode.foreground ||
          !sec.isAutoSyncEnabled) {
        await onSwitchedToEcoSleep();
        return false;
      }
      setBatteryMode(sec.batteryMode);
    } catch (_) {}

    try {
      final latestSite = await sitesRepo.getById(site.id) ?? site;
      final curCreds = await sitesRepo.readCredentials(site.id);
      final curCookies = await sitesRepo.readCookies(site.id);
      final curMeta = await sitesRepo.readSessionMeta(site.id);
      if (curMeta?['manualLogout'] == true) return false;
      final hasCookies = curCookies != null && curCookies.cookies.isNotEmpty;
      final hasWsToken =
          (curMeta?['wsToken']?.toString().trim() ?? '').isNotEmpty;
      final hasCreds = curCreds != null &&
          curCreds.username.trim().isNotEmpty &&
          curCreds.password.isNotEmpty;
      return hasCookies ||
          hasWsToken ||
          latestSite.authStatus == AuthStatus.active ||
          hasCreds;
    } catch (e, st) {
      debugPrint('WatchdogService.start err: $e\n$st');
      return false;
    }
  }

  void start() {
    if (site.notificationMode == NotificationMode.websocket) {
      poller.startWebSocket(site);
    }
    unawaited(_scheduleInitialNetworkCycle());
    if (SpadaParser.isMoodleSite(site)) {
      _scheduleReminderCheck(const Duration(seconds: 12));
    }
  }

  Future<void> _scheduleInitialNetworkCycle() async {
    if (_stopped) return;
    var initialDelay = const Duration(seconds: 5);
    try {
      final meta = await sitesRepo.readSessionMeta(site.id);
      final lastNetAt = max(
        (meta?['lastBgNetworkSyncAt'] as num?)?.toInt() ?? 0,
        (meta?['lastKeepAliveAt'] as num?)?.toInt() ?? 0,
      );
      if (lastNetAt > 0) {
        final mode = getBatteryMode();
        final targetMs = WatchdogService.resolveCycleInterval(
          mode,
          quietNight: WatchdogService.isQuietNight(DateTime.now()),
        ).inMilliseconds;
        final elapsed = DateTime.now().millisecondsSinceEpoch - lastNetAt;
        if (elapsed >= 0 && elapsed < targetMs) {
          initialDelay = Duration(milliseconds: targetMs - elapsed);
        }
      }
    } catch (_) {}
    if (!_stopped) {
      _scheduleNetworkCycle(initialDelay);
    }
  }

  Future<void> triggerAcademicSyncNow() async {
    if (_stopped) return;
    final sw = Stopwatch()..start();
    final res = await spadaSync.syncSite(site);
    sw.stop();
    if (_stopped) return;
    unawaited(
      recordTelemetry(
        type: PowerWorkType.academicSync,
        httpReqs: res.httpRequests,
        rxBytes: res.rxBytes,
        txBytes: res.txBytes,
        workMs: sw.elapsedMilliseconds,
        countNetworkEvent: res.httpRequests > 0,
      ),
    );
    if (res.authExpired) {
      await onExpired(site);
    } else if (res.ok) {
      if (res.httpRequests > 0) onAcademicSynced(site);
      unawaited(_rescheduleReminderAfterSync());
    }
  }

  Future<void> _rescheduleReminderAfterSync() async {
    if (_stopped) return;
    try {
      final next = await reminderEvaluator.nextWakeDelay(site);
      if (!_stopped) _scheduleReminderCheck(next);
    } catch (_) {}
  }

  /// Siklus jaringan gabungan tunggal (keep-alive + REST poll + delta SPADA)
  /// yang berjalan tepat sesuai angka interval pilihan (10 menit / 5 menit)
  /// tanpa timer terpisah yang membocorkan akses lebih cepat.
  void _scheduleNetworkCycle(Duration delay) {
    if (_stopped) return;
    _networkCycleTimer?.cancel();
    _networkCycleTimer = Timer(delay, () async {
      if (_stopped) return;
      final canRun = await _canRunNetworkNow();
      if (_stopped) return;
      final now = DateTime.now();
      final quiet = WatchdogService.isQuietNight(now);
      final mode = getBatteryMode();
      if (canRun) {
        final nowMs = now.millisecondsSinceEpoch;
        var didNetworkHit = false;
        var sessionExpired = false;

        // 1. Keep-alive ringkas.
        final kaSw = Stopwatch()..start();
        final kaOut = await keepAlive.ping(site);
        kaSw.stop();
        if (_stopped) return;
        didNetworkHit = true;
        unawaited(
          recordTelemetry(
            type: PowerWorkType.keepAlive,
            httpReqs: 1,
            rxBytes: kaOut.rxBytes,
            txBytes: kaOut.txBytes,
            workMs: kaSw.elapsedMilliseconds,
          ),
        );
        if (kaOut.status == KeepAliveStatus.expired) {
          sessionExpired = true;
          await onExpired(site);
        } else if (kaOut.status == KeepAliveStatus.ok) {
          onPingOk(site);
        }

        // 2. Polling notifikasi REST dalam burst yang sama.
        if (!_stopped &&
            !sessionExpired &&
            site.notificationMode == NotificationMode.restPoll) {
          final pollSw = Stopwatch()..start();
          final pollOut = await poller.pollRest(site);
          pollSw.stop();
          if (_stopped) return;
          if (pollOut.didHttpRequest) {
            didNetworkHit = true;
            unawaited(
              recordTelemetry(
                type: PowerWorkType.restPoll,
                httpReqs: 1,
                rxBytes: pollOut.rxBytes,
                txBytes: pollOut.txBytes,
                workMs: pollSw.elapsedMilliseconds,
              ),
            );
          }
          if (pollOut.authExpired) {
            sessionExpired = true;
            await onExpired(site);
          }
        }

        // 3. Delta Academic Sync dalam burst yang sama.
        if (!_stopped && !sessionExpired && SpadaParser.isMoodleSite(site)) {
          final syncSw = Stopwatch()..start();
          final res = await spadaSync.syncSite(
            site,
            forceFullScan: false,
            fullScanMinAge: WatchdogService.resolveFullCourseScanInterval(
              mode,
              quietNight: quiet,
            ),
          );
          syncSw.stop();
          if (_stopped) return;
          if (res.httpRequests > 0) didNetworkHit = true;
          unawaited(
            recordTelemetry(
              type: PowerWorkType.academicSync,
              httpReqs: res.httpRequests,
              rxBytes: res.rxBytes,
              txBytes: res.txBytes,
              workMs: syncSw.elapsedMilliseconds,
              countNetworkEvent: res.httpRequests > 0,
            ),
          );
          if (res.authExpired) {
            await onExpired(site);
          } else if (res.ok) {
            if (res.httpRequests > 0) onAcademicSynced(site);
            unawaited(_rescheduleReminderAfterSync());
          }
        }

        if (didNetworkHit) {
          try {
            final curMeta =
                await sitesRepo.readSessionMeta(site.id) ?? <String, dynamic>{};
            await sitesRepo.saveSessionMeta(site.id, <String, dynamic>{
              ...curMeta,
              'lastKeepAliveAt': nowMs,
              'lastBgNetworkSyncAt': nowMs,
            });
          } catch (_) {}
        }
      }

      if (_stopped) return;
      final base = WatchdogService.resolveCycleInterval(
        mode,
        quietNight: WatchdogService.isQuietNight(DateTime.now()),
      );
      // Tambahkan jeda kecil positif (0..10 dtk) agar tidak pernah lebih cepat
      // dari angka pilihan pengguna (tepat >= 10 mnt atau >= 5 mnt).
      final jittered = jitter.nextDelay(
        base,
        ratio: 0.03,
        min: base,
      );
      _scheduleNetworkCycle(jittered);
    });
  }

  void _scheduleReminderCheck(Duration delay) {
    if (_stopped) return;
    _reminderTimer?.cancel();
    _reminderTimer = Timer(delay, () async {
      if (_stopped) return;
      var next = AppConstants.academicReminderMaxIdleInterval;
      final sw = Stopwatch()..start();
      try {
        await reminderEvaluator.evaluateSite(site);
        next = await reminderEvaluator.nextWakeDelay(site);
      } catch (_) {}
      sw.stop();
      if (_stopped) return;
      unawaited(
        recordTelemetry(
          type: PowerWorkType.reminderEval,
          workMs: sw.elapsedMilliseconds,
          countNetworkEvent: false,
        ),
      );
      _scheduleReminderCheck(next);
    });
  }

  Future<void> dispose() async {
    _stopped = true;
    _networkCycleTimer?.cancel();
    _reminderTimer?.cancel();
    if (site.notificationMode == NotificationMode.websocket) {
      await poller.stopWebSocket(site.id);
    }
  }
}
