package com.webvault.app

import android.app.job.JobParameters
import android.app.job.JobService
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin
import com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin
import com.tekartik.sqflite.SqflitePlugin
import dev.fluttercommunity.plus.connectivity.ConnectivityPlugin
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

/**
 * JobService sementara yang membangunkan FlutterEngine singkat untuk 1 siklus
 * sinkronisasi (keep-alive, poll notifikasi, delta SPADA, alarm presensi)
 * lalu segera menghancurkan engine agar CPU & RAM kembali tidur penuh.
 */
class WebVaultJobService : JobService() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val completed = AtomicBoolean(false)
    private var engine: FlutterEngine? = null
    private var timeoutRunnable: Runnable? = null
    private var startedAtMs: Long = 0L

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

        completed.set(false)
        startedAtMs = System.currentTimeMillis()
        isRunningNow = true

        mainHandler.post {
            launchEphemeralSyncEngine(params)
        }
        return true // Tugas selesai asinkron lewat jobFinished()
    }

    private fun launchEphemeralSyncEngine(params: JobParameters) {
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
            engine = created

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

            val isForcedJob = params.extras.getBoolean("force", false)
            MethodChannel(messenger, JOB_WORKER_CHANNEL)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getJobConfig" -> {
                            result.success(mapOf("forceNetwork" to isForcedJob))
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
                            finishCleanly(params, summary, needsReschedule = false)
                        }
                        else -> result.notImplemented()
                    }
                }

            val guard = Runnable {
                finishCleanly(
                    params,
                    "Timeout 45 detik",
                    needsReschedule = false,
                )
            }
            timeoutRunnable = guard
            mainHandler.postDelayed(guard, MAX_JOB_RUNTIME_MS)

            val entrypoint = DartExecutor.DartEntrypoint(
                loader.findAppBundlePath(),
                "runScheduledPowerSync",
            )
            created.dartExecutor.executeDartEntrypoint(entrypoint)
        } catch (t: Throwable) {
            Log.w(TAG, "Gagal menjalankan WebVaultJobService: ${t.message}")
            finishCleanly(params, "Gagal: ${t.message ?: "error"}", needsReschedule = false)
        }
    }

    private fun finishCleanly(
        params: JobParameters,
        summary: String,
        needsReschedule: Boolean,
    ) {
        if (!completed.compareAndSet(false, true)) return
        isRunningNow = false
        timeoutRunnable?.let(mainHandler::removeCallbacks)
        timeoutRunnable = null

        val duration = (System.currentTimeMillis() - startedAtMs).coerceAtLeast(0L)
        WebVaultScheduler.recordRunResult(applicationContext, duration, summary)

        try {
            engine?.destroy()
        } catch (_: Throwable) {
        }
        engine = null

        jobFinished(params, needsReschedule)
    }

    override fun onStopJob(params: JobParameters?): Boolean {
        if (!completed.compareAndSet(false, true)) return false
        isRunningNow = false
        timeoutRunnable?.let(mainHandler::removeCallbacks)
        timeoutRunnable = null
        try {
            engine?.destroy()
        } catch (_: Throwable) {
        }
        engine = null
        // Jangan kembalikan true untuk job periodik agar Android tidak memicu
        // backoff retry agresif di sela interval 15/30 menit.
        return false
    }

    companion object {
        private const val TAG = "WebVaultJobService"
        private const val JOB_WORKER_CHANNEL = "webvault/job_worker"
        private const val MAX_JOB_RUNTIME_MS = 45_000L

        @Volatile
        var isRunningNow: Boolean = false
            private set
    }
}
