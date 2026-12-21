import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../../core/database/app_database.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/security/circuit_breaker.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/telemetry/power_metrics_channel.dart';
import '../../core/utils/widget_bridge_channel.dart';
import '../../data/models/power_telemetry.dart';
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
import 'http_form_reauth_runner.dart';
import 'keep_alive_worker.dart';
import 'notification_poller.dart';
import 'watchdog_service.dart';

/// Menjalankan tepat satu siklus sinkronisasi hening tanpa memegang WakeLock 24 jam.
///
/// Dipanggil dari [WebVaultJobService] lewat `@pragma('vm:entry-point')` agar CPU
/// dan RAM bebas masuk Deep Sleep penuh di antara interval JobScheduler.
class BackgroundSyncRunner {
  BackgroundSyncRunner._();

  static Future<String> runOnce() async => (await runWithMeta()).summary;

  static Future<({String summary, int nextWakeAtMs, bool didNetworkSync})>
      runWithMeta({bool forceNetwork = false}) async {
    final db = AppDatabase();
    final vault = SecureVaultService();
    final sitesRepo = SiteRepository(db, vault);
    final academicRepo = AcademicRepository(db);
    final ruleRepo = NotificationRuleRepository(db);
    final notifLogRepo = NotificationLogRepository(db);
    final notifInboxRepo = NotificationInboxRepository(db);
    final sessionLogRepo = SessionLogRepository(db);
    final telemetryRepo = PowerTelemetryRepository(db);
    final metricsChannel = PowerMetricsChannel();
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
    final evaluator = AcademicReminderEvaluator(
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
      evaluator: evaluator,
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
    final breaker = CircuitBreaker();
    final httpReauth = HttpFormReauthRunner(
      sites: sitesRepo,
      circuitBreaker: breaker,
      dio: sharedDio,
      logs: sessionLogRepo,
    );

    try {
      await telemetryRepo.captureAndSaveSnapshot(metricsChannel);

      vault.clearMemoryCache();
      final config = await vault.readSecurityConfig();
      AppStrings.setCurrent(config.language);
      if (!forceNetwork &&
          (config.engineMode != WatchdogEngineMode.ecoSleep ||
              !config.isAutoSyncEnabled)) {
        // Penjaga Ganda Anti-Bocor Mesin: saat pengguna memilih Cepat (10m)
        // / Agresif (5m) atau mematikan Auto-Cek Latar, JobScheduler berkala
        // tidak boleh menembak SPADA; muat ulang manual widget tetap diizinkan.
        return (
          summary: AppStrings.current.bgJobSkippedActiveMode,
          nextWakeAtMs: 0,
          didNetworkSync: false,
        );
      }
      var onMobileData = false;
      try {
        final conn = await Connectivity().checkConnectivity();
        onMobileData = conn.contains(ConnectivityResult.mobile) &&
            !conn.contains(ConnectivityResult.wifi) &&
            !conn.contains(ConnectivityResult.ethernet);
      } catch (_) {}

      final activeSites = await sitesRepo.getActive();
      if (activeSites.isEmpty) {
        return (
          summary: AppStrings.current.bgNoActiveSites,
          nextWakeAtMs: 0,
          didNetworkSync: false,
        );
      }

      final quietNight = WatchdogService.isQuietNight(DateTime.now());
      final fullScanAge = WatchdogService.resolveFullCourseScanInterval(
        config.batteryMode,
        quietNight: quietNight,
      );

      var totalReqs = 0;
      var totalNotifs = 0;
      var earliestNextWakeMs = 0;

      for (final site in activeSites) {
        Future<void> runLocalEvalAndWake({required bool evaluateNow}) async {
          final evalSw = Stopwatch()..start();
          try {
            if (evaluateNow) {
              totalNotifs += await evaluator.evaluateSite(site);
              await evaluator.syncBackupDeadlineAlarms(site);
            }
            final delay = await evaluator.nextWakeDelay(
              site,
              maxDelay: const Duration(hours: 24),
            );
            final candidateWakeMs =
                DateTime.now().millisecondsSinceEpoch + delay.inMilliseconds;
            if (earliestNextWakeMs == 0 ||
                candidateWakeMs < earliestNextWakeMs) {
              earliestNextWakeMs = candidateWakeMs;
            }
          } catch (_) {}
          evalSw.stop();
          if (evaluateNow) {
            try {
              await telemetryRepo.recordWorkEvent(
                type: PowerWorkType.reminderEval,
                workMs: evalSw.elapsedMilliseconds,
                onMobileData: onMobileData,
                countNetworkEvent: false,
                batteryMode: config.batteryMode.value,
              );
            } catch (_) {}
          }
        }

        // Helper pemulihan sesi dengan CircuitBreaker persisten di sessionMeta
        // agar batas maks 2 upaya tetap dipatuhi lintas wake JobService.
        Future<bool> tryRecoverSession(SiteProfile targetSite) async {
          final latestSite = await sitesRepo.getById(targetSite.id) ?? targetSite;
          final curMeta =
              await sitesRepo.readSessionMeta(latestSite.id) ??
              <String, dynamic>{};
          if (curMeta['manualLogout'] == true) {
            return false;
          }
          if (latestSite.authStatus == AuthStatus.manualActionRequired) {
            return false;
          }
          final nowCheck = DateTime.now().millisecondsSinceEpoch;
          // Bila sesi sebenarnya aktif (mis. baru login di foreground), jangan
          // pernah memicu reauth gagal atau notifikasi mendesak palsu.
          if (latestSite.authStatus == AuthStatus.active) {
            final probe = await keepAlive.ping(latestSite);
            totalReqs++;
            if (probe.status == KeepAliveStatus.ok) {
              final freshMeta =
                  await sitesRepo.readSessionMeta(latestSite.id) ??
                  <String, dynamic>{};
              await sitesRepo.saveSessionMeta(latestSite.id, <String, dynamic>{
                ...freshMeta,
                'reauthAttempts': <int>[],
                'lastKeepAliveAt': DateTime.now().millisecondsSinceEpoch,
              });
              try {
                await notifService.cancelManualActionRequired(latestSite.id);
              } catch (_) {}
              return true;
            }
          }

          final rawAttempts =
              (curMeta['reauthAttempts'] as List<dynamic>?) ??
              const <dynamic>[];
          final recentAttempts = rawAttempts
              .map((e) => (e as num?)?.toInt() ?? 0)
              .where(
                (t) =>
                    t > 0 &&
                    nowCheck - t <= const Duration(minutes: 10).inMilliseconds,
              )
              .toList();

          if (recentAttempts.length >= 2) {
            final latestCheck =
                await sitesRepo.readSessionMeta(latestSite.id) ??
                <String, dynamic>{};
            final fgLoginUpdated =
                ((latestCheck['lastKeepAliveAt'] as num?)?.toInt() ?? 0) >
                    nowCheck;
            if (latestCheck['manualLogout'] == true || fgLoginUpdated) {
              return false;
            }
            await sitesRepo.updateAuthStatus(
              latestSite.id,
              AuthStatus.manualActionRequired,
            );
            await notifService.showManualActionRequired(
              siteId: latestSite.id,
              siteName: latestSite.name,
              reason: AppStrings.current.bgAutoLoginLimit,
              targetUrl: latestSite.baseUrl,
            );
            return false;
          }

          recentAttempts.add(nowCheck);
          await sitesRepo.saveSessionMeta(latestSite.id, <String, dynamic>{
            ...curMeta,
            'reauthAttempts': recentAttempts,
          });

          final authSw = Stopwatch()..start();
          final reauthRes = await httpReauth.reauthenticate(latestSite);
          authSw.stop();
          totalReqs += 2;
          try {
            await telemetryRepo.recordWorkEvent(
              type: PowerWorkType.reauth,
              httpReqs: 2,
              workMs: authSw.elapsedMilliseconds,
              onMobileData: onMobileData,
              batteryMode: config.batteryMode.value,
            );
          } catch (_) {}

          if (reauthRes.isSuccess) {
            final okMeta =
                await sitesRepo.readSessionMeta(latestSite.id) ??
                <String, dynamic>{};
            await sitesRepo.saveSessionMeta(latestSite.id, <String, dynamic>{
              ...okMeta,
              'reauthAttempts': <int>[],
              'manualLogout': false,
              'lastKeepAliveAt': DateTime.now().millisecondsSinceEpoch,
            });
            try {
              await notifService.cancelManualActionRequired(latestSite.id);
            } catch (_) {}
            return true;
          }

          final postMeta = await sitesRepo.readSessionMeta(latestSite.id);
          final postSite = await sitesRepo.getById(latestSite.id);
          final loggedOutNow = postMeta?['manualLogout'] == true;
          final activeElsewhere = postSite?.authStatus == AuthStatus.active &&
              ((postMeta?['lastKeepAliveAt'] as num?)?.toInt() ?? 0) >= nowCheck;
          if (!loggedOutNow &&
              !activeElsewhere &&
              (reauthRes.status == HttpFormReauthStatus.circuitOpen ||
                  reauthRes.status == HttpFormReauthStatus.captchaRequired ||
                  reauthRes.status == HttpFormReauthStatus.noCredentials ||
                  reauthRes.status == HttpFormReauthStatus.unsupportedForm)) {
            await notifService.showManualActionRequired(
              siteId: latestSite.id,
              siteName: latestSite.name,
              reason: reauthRes.message,
              targetUrl: latestSite.baseUrl,
            );
          }
          return false;
        }

        // Lewati keep-alive, polling, & reauth bila user belum pernah masuk
        // atau baru menekan Keluar Sesi secara manual agar Log Sesi tetap bersih.
        final initCreds = await sitesRepo.readCredentials(site.id);
        final initCookies = await sitesRepo.readCookies(site.id);
        final initMeta = await sitesRepo.readSessionMeta(site.id);
        final hasInitCookies =
            initCookies != null && initCookies.cookies.isNotEmpty;
        final hasInitWsToken =
            (initMeta?['wsToken']?.toString().trim() ?? '').isNotEmpty;
        final hasInitCreds = initCreds != null &&
            initCreds.username.trim().isNotEmpty &&
            initCreds.password.isNotEmpty;
        final isManualLogout = initMeta?['manualLogout'] == true;
        final canRunNetwork = !isManualLogout &&
            (hasInitCookies ||
                hasInitWsToken ||
                site.authStatus == AuthStatus.active ||
                hasInitCreds);
        if (!canRunNetwork) {
          await runLocalEvalAndWake(evaluateNow: true);
          continue;
        }

        // Gerbang cooldown ketat: cegah seluruh request jaringan (keep-alive,
        // REST poll, dan delta academic sync) bila interval pilihan pengguna
        // (30 mnt / 15 mnt / 10 mnt / 5 mnt) belum lewat dari siklus terakhir.
        final meta = await sitesRepo.readSessionMeta(site.id);
        final lastPingAt = (meta?['lastKeepAliveAt'] as num?)?.toInt() ?? 0;
        final lastBgNetAt = (meta?['lastBgNetworkSyncAt'] as num?)?.toInt() ?? 0;
        final lastNetAt = max(lastPingAt, lastBgNetAt);
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final strictCooldownMs =
            WatchdogService.resolveStrictCooldown(config.batteryMode)
                .inMilliseconds;
        if (!forceNetwork &&
            lastNetAt > 0 &&
            nowMs - lastNetAt < strictCooldownMs) {
          await runLocalEvalAndWake(evaluateNow: true);
          continue;
        }

        // 1. Keep-alive ringkas (hanya ping penuh jika intervalnya sudah tiba).
        final keepAliveMinMs = WatchdogService.resolveKeepAliveInterval(
          site.keepAliveIntervalSec,
          config.batteryMode,
          quietNight: quietNight,
        ).inMilliseconds;

        final siteReqsBefore = totalReqs;
        var sessionExpired = false;
        if (forceNetwork || nowMs - lastPingAt >= keepAliveMinMs) {
          final pingSw = Stopwatch()..start();
          final outcome = await keepAlive.ping(site);
          pingSw.stop();
          totalReqs++;
          try {
            await telemetryRepo.recordWorkEvent(
              type: PowerWorkType.keepAlive,
              httpReqs: 1,
              rxBytes: outcome.rxBytes,
              txBytes: outcome.txBytes,
              workMs: pingSw.elapsedMilliseconds,
              onMobileData: onMobileData,
              batteryMode: config.batteryMode.value,
            );
          } catch (_) {}

          if (outcome.status == KeepAliveStatus.ok) {
            final curMeta =
                await sitesRepo.readSessionMeta(site.id) ?? <String, dynamic>{};
            await sitesRepo.saveSessionMeta(site.id, <String, dynamic>{
              ...curMeta,
              'reauthAttempts': <int>[],
              'lastKeepAliveAt': nowMs,
              'lastBgNetworkSyncAt': nowMs,
            });
          } else if (outcome.status == KeepAliveStatus.expired) {
            sessionExpired = true;
          }
        }

        if (sessionExpired) {
          final recovered = await tryRecoverSession(site);
          if (!recovered) {
            final wsTok = await wsClient.ensureToken(site, nowMs: nowMs);
            totalReqs += wsTok.httpRequests;
            if (wsTok.token == null || wsTok.token!.isEmpty) {
              await runLocalEvalAndWake(evaluateNow: true);
              continue;
            }
          }
        }

        var latest = await sitesRepo.getById(site.id) ?? site;

        // 2. Polling notifikasi REST dalam burst jaringan yang sama.
        if (latest.notificationMode == NotificationMode.restPoll) {
          final pollSw = Stopwatch()..start();
          var pollOutcome = await poller.pollRest(latest);
          pollSw.stop();
          var pollMs = pollSw.elapsedMilliseconds;
          if (pollOutcome.authExpired) {
            final recovered = await tryRecoverSession(latest);
            if (!recovered) {
              await runLocalEvalAndWake(evaluateNow: true);
              continue;
            }
            latest = await sitesRepo.getById(site.id) ?? latest;
            final retrySw = Stopwatch()..start();
            pollOutcome = await poller.pollRest(latest);
            retrySw.stop();
            pollMs += retrySw.elapsedMilliseconds;
          }
          if (pollOutcome.didHttpRequest) {
            totalReqs++;
            totalNotifs += pollOutcome.dispatchedCount;
            try {
              await telemetryRepo.recordWorkEvent(
                type: PowerWorkType.restPoll,
                httpReqs: 1,
                rxBytes: pollOutcome.rxBytes,
                txBytes: pollOutcome.txBytes,
                workMs: pollMs,
                onMobileData: onMobileData,
                batteryMode: config.batteryMode.value,
              );
            } catch (_) {}
          }
        }

        // 3. Delta Academic Sync (ringan 2 request kecuali waktunya full scan).
        if (SpadaParser.isMoodleSite(latest)) {
          final syncSw = Stopwatch()..start();
          Future<SpadaSyncOutcome> runWidgetOrPeriodicSync(SiteProfile target) {
            if (forceNetwork) {
              return spadaSync.syncSiteQuickRefresh(
                target,
                fullScanMinAge: fullScanAge,
                includePastSemesters: config.showAllSemesters,
              );
            }
            return spadaSync.syncSite(
              target,
              forceFullScan: false,
              fullScanMinAge: fullScanAge,
              includePastSemesters: config.showAllSemesters,
            );
          }

          var res = await runWidgetOrPeriodicSync(latest);
          syncSw.stop();
          var syncMs = syncSw.elapsedMilliseconds;
          var syncedMoodle = false;
          if (res.authExpired) {
            final recovered = await tryRecoverSession(latest);
            if (!recovered) {
              await runLocalEvalAndWake(evaluateNow: true);
              continue;
            }
            latest = await sitesRepo.getById(site.id) ?? latest;
            final retrySw = Stopwatch()..start();
            res = await runWidgetOrPeriodicSync(latest);
            retrySw.stop();
            syncMs += retrySw.elapsedMilliseconds;
            syncedMoodle = !res.authExpired && res.ok;
          } else {
            syncedMoodle = res.ok;
          }
          totalReqs += res.httpRequests;
          totalNotifs +=
              res.newMaterialCount + res.newTaskCount + res.remindersFired;
          if (res.httpRequests > 0) {
            try {
              await telemetryRepo.recordWorkEvent(
                type: PowerWorkType.academicSync,
                httpReqs: res.httpRequests,
                rxBytes: res.rxBytes,
                txBytes: res.txBytes,
                workMs: syncMs,
                onMobileData: onMobileData,
                batteryMode: config.batteryMode.value,
              );
            } catch (_) {}
          }
          await runLocalEvalAndWake(evaluateNow: !syncedMoodle);
        } else {
          await runLocalEvalAndWake(evaluateNow: true);
        }

        if (totalReqs > siteReqsBefore) {
          try {
            final postMeta =
                await sitesRepo.readSessionMeta(site.id) ?? <String, dynamic>{};
            await sitesRepo.saveSessionMeta(site.id, <String, dynamic>{
              ...postMeta,
              'lastBgNetworkSyncAt': nowMs,
            });
          } catch (_) {}
        }
      }

      await telemetryRepo.captureAndSaveSnapshot(metricsChannel, force: true);
      try {
        await WidgetBridgeChannel.instance.syncFromRepositories(
          sites: sitesRepo,
          academic: academicRepo,
          inbox: notifInboxRepo,
          readSecurityConfig: vault.readSecurityConfig,
          nowMs: DateTime.now().millisecondsSinceEpoch,
        );
      } catch (_) {}
      return (
        summary: AppStrings.current.bgSyncSummaryStats(
          activeSites.length,
          totalReqs,
          totalNotifs,
        ),
        nextWakeAtMs: earliestNextWakeMs,
        didNetworkSync: totalReqs > 0,
      );
    } catch (e) {
      return (
        summary: 'Error sync: ${LogSanitizer.sanitizeError(e)}'.substring(
          0,
          min(80, LogSanitizer.sanitizeError(e).length + 12),
        ),
        nextWakeAtMs: 0,
        didNetworkSync: false,
      );
    } finally {
      await poller.dispose();
      sharedDio.close(force: true);
      // Jangan memanggil db.close(): SqflitePlugin berbagi databaseId statis
      // dengan Main UI Isolate dalam proses Android yang sama.
    }
  }
}
