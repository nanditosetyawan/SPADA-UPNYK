package com.webvault.app

import android.app.job.JobParameters
import android.app.job.JobService
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin
import com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin
import com.tekartik.sqflite.SqflitePlugin
import com.webvault.app.widgets.SpadaWidgetRenderer
import com.webvault.app.widgets.SpadaWidgetStore
import dev.fluttercommunity.plus.connectivity.ConnectivityPlugin
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * JobService sementara yang membangunkan FlutterEngine singkat untuk 1 siklus
 * sinkronisasi (keep-alive, poll notifikasi, delta SPADA, alarm presensi)
 * lalu segera menghancurkan engine agar CPU & RAM kembali tidur penuh.
 */
class WebVaultJobService : JobService() {
    private class ActiveJobState(
        val params: JobParameters,
        val isForced: Boolean,
        val startedAtMs: Long,
        val completed: AtomicBoolean = AtomicBoolean(false),
        val spinClearScheduled: AtomicBoolean = AtomicBoolean(false),
        var engine: FlutterEngine? = null,
        var timeoutRunnable: Runnable? = null,
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val activeJobs = ConcurrentHashMap<Int, ActiveJobState>()

    override fun onStartJob(params: JobParameters?): Boolean {
        if (params == null) return false

        val nowMs = System.currentTimeMillis()
        val nextWakeMs = WebVaultScheduler.nextLocalWakeMs(applicationContext)
        val noNearLocalAlarm = nextWakeMs == 0L || nextWakeMs > nowMs + 15 * 60_000L

        // Native Pre-Flight Gate 1: bila jaringan belum tervalidasi (offline/captive
        // atau mode Wi-Fi saja saat seluler) dan tidak ada alarm lokal dalam 15m,
        // lewati boot FlutterEngine agar hemat 100% RAM/CPU Dart VM.
        if (params.jobId == WebVaultScheduler.JOB_ID_PERIODIC &&
            !WebVaultScheduler.hasValidatedUsableNetwork(applicationContext) &&
            noNearLocalAlarm
        ) {
            WebVaultScheduler.recordRunResult(
                applicationContext,
                1L,
                "Offline/Wi-Fi belum siap, lewati siklus",
            )
            return false
        }

        // Native Pre-Flight Gate 2 (Cooldown Ketat): bila interval pilihan user
        // (mis. 30 mnt / 15 mnt) belum lewat dari sinkronisasi jaringan terakhir
        // dan tidak ada alarm lokal dekat, lewati boot Dart VM sepenuhnya agar
        // SPADA tidak pernah diakses lebih cepat dari angka pilihan.
        if (params.jobId == WebVaultScheduler.JOB_ID_PERIODIC &&
            WebVaultScheduler.isWithinNetworkCooldown(applicationContext, nowMs) &&
            noNearLocalAlarm
        ) {
            val mins = WebVaultScheduler.configuredIntervalMinutes(applicationContext)
            val remainMin = WebVaultScheduler.remainingCooldownMinutes(applicationContext, nowMs)
            WebVaultScheduler.recordRunResult(
                applicationContext,
                1L,
                "Aman · jeda ${mins}m aktif (~${remainMin} mnt lagi)",
            )
            return false
        }

        // Bersihkan sisa state dengan jobId sama bila JobScheduler me-replace job aktif.
        activeJobs.remove(params.jobId)?.let { stale ->
            if (stale.completed.compareAndSet(false, true)) {
                stale.timeoutRunnable?.let(mainHandler::removeCallbacks)
                try {
                    stale.engine?.destroy()
                } catch (_: Throwable) {
                }
            }
        }

        val isForcedJob = params.extras.getBoolean("force", false)
        val state = ActiveJobState(
            params = params,
            isForced = isForcedJob,
            startedAtMs = System.currentTimeMillis(),
        )
        activeJobs[params.jobId] = state
        isRunningNow = activeJobs.isNotEmpty()

        mainHandler.post {
            launchEphemeralSyncEngine(state)
        }
        return true // Tugas selesai asinkron lewat jobFinished()
    }

    private fun launchEphemeralSyncEngine(state: ActiveJobState) {
        if (state.completed.get()) return
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            if (!loader.initialized()) {
                loader.startInitialization(applicationContext)
            }
            loader.ensureInitializationComplete(applicationContext, null)

            // Bangun engine tanpa autostart plugin UI/WebView/Biometrik agar hanya
            // modul jaringan, SQLite, brankas, dan notifikasi lokal yang dimuat.
            val created = FlutterEngine(applicationContext, null, false)
            created.plugins.add(ConnectivityPlugin())
            created.plugins.add(FlutterLocalNotificationsPlugin())
            created.plugins.add(FlutterSecureStoragePlugin())
            created.plugins.add(SqflitePlugin())
            state.engine = created

            val messenger = created.dartExecutor.binaryMessenger
            MethodChannel(messenger, MainActivity.APP_ICON_CHANNEL)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getActiveIcon" -> {
                            result.success(AppIconManager.getActiveIcon(applicationContext))
                        }
                        "getNotificationIconPath" -> {
                            val requestedId = call.argument<String>("iconId")
                            result.success(
                                AppIconManager.getNotificationIconPath(
                                    applicationContext,
                                    requestedId,
                                ),
                            )
                        }
                        else -> result.notImplemented()
                    }
                }

            MethodChannel(messenger, MainActivity.POWER_CHANNEL)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getSnapshot" -> {
                            PowerTelemetryReader.collectAsync(
                                applicationContext,
                                onSuccess = { snapshot ->
                                    try {
                                        result.success(snapshot)
                                    } catch (_: Throwable) {
                                    }
                                },
                                onError = { t ->
                                    try {
                                        result.error(
                                            "TELEMETRY_ERR",
                                            t.message ?: "Gagal membaca metrik daya.",
                                            null,
                                        )
                                    } catch (_: Throwable) {
                                    }
                                },
                            )
                        }
                        else -> result.notImplemented()
                    }
                }

            MethodChannel(messenger, MainActivity.SOUND_CHANNEL)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "canOverrideUrgentVolume" -> {
                            result.success(UrgentVolumeManager.hasPolicyAccess(applicationContext))
                        }
                        "boostUrgentVolume" -> {
                            val allowDnd = call.argument<Boolean>("allowDndBypass") ?: true
                            result.success(
                                UrgentVolumeManager.boostForUrgentPlayback(
                                    applicationContext,
                                    allowDndBypass = allowDnd,
                                ),
                            )
                        }
                        else -> result.notImplemented()
                    }
                }

            MethodChannel(messenger, MainActivity.WIDGET_CHANNEL)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "updateSnapshot" -> {
                            val rawJson = call.argument<String>("json")
                            if (rawJson != null) {
                                SpadaWidgetStore.saveSnapshotJson(applicationContext, rawJson)
                            }
                            if (state.isForced) {
                                clearForcedSpinCleanly(state, refreshBeforeClear = true)
                            } else {
                                SpadaWidgetRenderer.refreshAll(applicationContext)
                            }
                            result.success(true)
                        }
                        "refreshWidgets" -> {
                            SpadaWidgetRenderer.refreshAll(applicationContext)
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                }

            MethodChannel(messenger, JOB_WORKER_CHANNEL)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getJobConfig" -> {
                            result.success(mapOf("forceNetwork" to state.isForced))
                        }
                        "jobComplete" -> {
                            val summary = call.argument<String>("summary") ?: "Sinkronisasi selesai"
                            val nextWakeAtMs = (call.argument<Number>("nextWakeAtMs"))?.toLong() ?: 0L
                            val didNetworkSync = call.argument<Boolean>("didNetworkSync") ?: false
                            WebVaultScheduler.recordNextLocalWake(applicationContext, nextWakeAtMs)
                            if (didNetworkSync) {
                                WebVaultScheduler.recordNetworkSyncAt(applicationContext)
                            }
                            result.success(true)
                            finishCleanly(state, summary, needsReschedule = false)
                        }
                        else -> result.notImplemented()
                    }
                }

            val guard = Runnable {
                finishCleanly(
                    state,
                    if (state.isForced) "Timeout 22 detik" else "Timeout 45 detik",
                    needsReschedule = false,
                )
            }
            state.timeoutRunnable = guard
            mainHandler.postDelayed(
                guard,
                if (state.isForced) MAX_FORCED_RUNTIME_MS else MAX_JOB_RUNTIME_MS,
            )

            val entrypoint = DartExecutor.DartEntrypoint(
                loader.findAppBundlePath(),
                "runScheduledPowerSync",
            )
            created.dartExecutor.executeDartEntrypoint(entrypoint)
        } catch (t: Throwable) {
            Log.w(TAG, "Gagal menjalankan WebVaultJobService: ${t.message}")
            finishCleanly(state, "Gagal: ${t.message ?: "error"}", needsReschedule = false)
        }
    }

    private fun finishCleanly(
        state: ActiveJobState,
        summary: String,
        needsReschedule: Boolean,
    ) {
        if (!state.completed.compareAndSet(false, true)) return
        activeJobs.remove(state.params.jobId, state)
        isRunningNow = activeJobs.isNotEmpty()
        state.timeoutRunnable?.let(mainHandler::removeCallbacks)
        state.timeoutRunnable = null

        val duration = (System.currentTimeMillis() - state.startedAtMs).coerceAtLeast(0L)
        WebVaultScheduler.recordRunResult(applicationContext, duration, summary)

        clearForcedSpinCleanly(state, refreshBeforeClear = true, forceImmediateClear = true)

        try {
            state.engine?.destroy()
        } catch (_: Throwable) {
        }
        state.engine = null

        jobFinished(state.params, needsReschedule)
    }

    override fun onStopJob(params: JobParameters?): Boolean {
        val id = params?.jobId ?: return false
        val state = activeJobs.remove(id) ?: return false
        if (!state.completed.compareAndSet(false, true)) return false
        isRunningNow = activeJobs.isNotEmpty()
        state.timeoutRunnable?.let(mainHandler::removeCallbacks)
        state.timeoutRunnable = null
        clearForcedSpinCleanly(state, refreshBeforeClear = false, forceImmediateClear = true)
        try {
            state.engine?.destroy()
        } catch (_: Throwable) {
        }
        state.engine = null
        // Jangan kembalikan true untuk job periodik agar Android tidak memicu
        // backoff retry agresif di sela interval 15/30 menit.
        return false
    }

    private fun clearForcedSpinCleanly(
        state: ActiveJobState,
        refreshBeforeClear: Boolean,
        forceImmediateClear: Boolean = false,
    ) {
        if (!state.isForced) return
        if (forceImmediateClear) {
            if (SpadaWidgetStore.isSyncing(applicationContext) || refreshBeforeClear) {
                SpadaWidgetStore.setSyncingUntil(applicationContext, 0L)
                try {
                    SpadaWidgetRenderer.refreshAll(applicationContext)
                } catch (_: Throwable) {
                }
            }
            return
        }
        if (!state.spinClearScheduled.compareAndSet(false, true)) return
        if (!SpadaWidgetStore.isSyncing(applicationContext)) return
        val rem = SpadaWidgetStore.minSpinRemainingMs(applicationContext)
        if (rem > 40L && refreshBeforeClear) {
            try {
                SpadaWidgetRenderer.refreshAll(applicationContext)
            } catch (_: Throwable) {
            }
        } else {
            SpadaWidgetStore.setSyncingUntil(applicationContext, 0L)
            try {
                SpadaWidgetRenderer.refreshAll(applicationContext)
            } catch (_: Throwable) {
            }
        }
    }

    companion object {
        private const val TAG = "WebVaultJobService"
        private const val JOB_WORKER_CHANNEL = "webvault/job_worker"
        private const val MAX_JOB_RUNTIME_MS = 45_000L
        private const val MAX_FORCED_RUNTIME_MS = 22_000L

        @Volatile
        var isRunningNow: Boolean = false
            private set
    }
}
