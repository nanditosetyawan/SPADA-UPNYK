package com.webvault.app

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.PersistableBundle

/**
 * Pengelola penjadwalan hemat baterai berbasis Android JobScheduler.
 *
 * Menggantikan Foreground Service 24 jam penuh dengan bangun singkat berkala
 * lalu masuk kembali ke Deep Sleep (tanpa PARTIAL_WAKE_LOCK permanen dan tanpa
 * notifikasi persisten "berjalan di latar belakang").
 */
object WebVaultScheduler {
    private const val PREFS_NAME = "webvault_scheduler"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_USER_STOPPED = "explicitly_stopped"
    private const val KEY_INTERVAL_MIN = "interval_min"
    private const val KEY_WIFI_ONLY = "wifi_only"
    private const val KEY_LAST_RUN_AT = "last_run_at"
    private const val KEY_LAST_NETWORK_SYNC_AT = "last_network_sync_at"
    private const val KEY_LAST_DURATION_MS = "last_duration_ms"
    private const val KEY_LAST_RESULT = "last_result"
    private const val KEY_NEXT_LOCAL_WAKE_MS = "next_local_wake_ms"

    const val JOB_ID_PERIODIC = 7701
    const val JOB_ID_IMMEDIATE = 7702
    // Estimasi kuota 1 burst delta terkompresi gzip (~24 KB unduh / ~4 KB unggah)
    // agar JobScheduler Android 9+ (API 28+) dapat menggabungkan burst radio efisien.
    const val ESTIMATED_DOWNLOAD_BYTES = 24_000L
    const val ESTIMATED_UPLOAD_BYTES = 4_000L

    fun schedulePeriodic(
        context: Context,
        intervalMinutes: Int,
        wifiOnly: Boolean,
        requireBatteryNotLow: Boolean = false,
    ): Boolean {
        val appCtx = context.applicationContext
        val safeMinutes = intervalMinutes.coerceIn(15, 360)
        val intervalMs = safeMinutes * 60_000L
        // Gunakan jendela flex minimum Android (5 menit) agar ritme bangun
        // sedekat mungkin dengan interval pilihan (mis. 30 mnt atau 15 mnt).
        val flexMs = 5 * 60_000L

        val scheduler = appCtx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            ?: return false
        val service = ComponentName(appCtx, WebVaultJobService::class.java)
        val builder = JobInfo.Builder(JOB_ID_PERIODIC, service)
            .setPeriodic(intervalMs, flexMs)
            .setPersisted(true)
            .setRequiredNetworkType(
                if (wifiOnly) JobInfo.NETWORK_TYPE_UNMETERED else JobInfo.NETWORK_TYPE_ANY
            )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            builder.setRequiresBatteryNotLow(requireBatteryNotLow)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            builder.setEstimatedNetworkBytes(
                ESTIMATED_DOWNLOAD_BYTES,
                ESTIMATED_UPLOAD_BYTES,
            )
        }

        val scheduled = scheduler.schedule(builder.build()) == JobScheduler.RESULT_SUCCESS
        if (scheduled) {
            prefs(appCtx).edit()
                .putBoolean(KEY_ENABLED, true)
                .putBoolean(KEY_USER_STOPPED, false)
                .putInt(KEY_INTERVAL_MIN, safeMinutes)
                .putBoolean(KEY_WIFI_ONLY, wifiOnly)
                .apply()
        }
        return scheduled
    }

    fun triggerImmediate(context: Context, force: Boolean = false): Boolean {
        val appCtx = context.applicationContext
        if (!force && isWithinNetworkCooldown(appCtx)) {
            return false
        }
        val scheduler = appCtx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            ?: return false
        val service = ComponentName(appCtx, WebVaultJobService::class.java)
        val extras = PersistableBundle().apply {
            putBoolean("force", force)
        }
        fun buildJob(expedited: Boolean): JobInfo {
            val b = JobInfo.Builder(JOB_ID_IMMEDIATE, service)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setExtras(extras)
            if (expedited && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                b.setExpedited(true)
            } else {
                b.setMinimumLatency(if (force) 10L else 500L)
                b.setOverrideDeadline(if (force) 1_500L else 3_000L)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                b.setEstimatedNetworkBytes(
                    ESTIMATED_DOWNLOAD_BYTES,
                    ESTIMATED_UPLOAD_BYTES,
                )
            }
            return b.build()
        }
        if (force && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                if (scheduler.schedule(buildJob(expedited = true)) == JobScheduler.RESULT_SUCCESS) {
                    return true
                }
            } catch (_: Throwable) {
            }
        }
        return scheduler.schedule(buildJob(expedited = false)) == JobScheduler.RESULT_SUCCESS
    }

    fun cancel(context: Context) {
        val appCtx = context.applicationContext
        val scheduler = appCtx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
        scheduler?.cancel(JOB_ID_PERIODIC)
        scheduler?.cancel(JOB_ID_IMMEDIATE)
        prefs(appCtx).edit()
            .putBoolean(KEY_ENABLED, false)
            .putBoolean(KEY_USER_STOPPED, true)
            .apply()
    }

    /**
     * Sabuk pengaman tanpa beban saat Activity masuk latar belakang / ditutup:
     * tidak mereset jadwal yang sudah terdaftar, hanya mendaftar ulang bila
     * OS/OEM sempat membuang job periodik padahal mode Hemat/Sedang aktif.
     */
    fun ensureScheduledIfActive(context: Context) {
        val appCtx = context.applicationContext
        val p = prefs(appCtx)
        val enabled = p.getBoolean(KEY_ENABLED, false)
        val stopped = p.getBoolean(KEY_USER_STOPPED, false)
        if (!enabled || stopped) return
        val scheduler = appCtx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            ?: return
        val alreadyPending = scheduler.allPendingJobs.any { it.id == JOB_ID_PERIODIC }
        if (alreadyPending) return
        schedulePeriodic(
            appCtx,
            intervalMinutes = configuredIntervalMinutes(appCtx),
            wifiOnly = p.getBoolean(KEY_WIFI_ONLY, false),
            requireBatteryNotLow = false,
        )
    }

    fun recordRunResult(
        context: Context,
        durationMs: Long,
        resultSummary: String,
    ) {
        prefs(context.applicationContext).edit()
            .putLong(KEY_LAST_RUN_AT, System.currentTimeMillis())
            .putLong(KEY_LAST_DURATION_MS, durationMs)
            .putString(KEY_LAST_RESULT, resultSummary)
            .apply()
    }

    fun recordNetworkSyncAt(context: Context, timeMs: Long = System.currentTimeMillis()) {
        prefs(context.applicationContext).edit()
            .putLong(KEY_LAST_NETWORK_SYNC_AT, timeMs.coerceAtLeast(0L))
            .apply()
    }

    fun lastNetworkSyncAtMs(context: Context): Long =
        prefs(context.applicationContext).getLong(KEY_LAST_NETWORK_SYNC_AT, 0L)

    fun configuredIntervalMinutes(context: Context): Int =
        prefs(context.applicationContext).getInt(KEY_INTERVAL_MIN, 30).coerceIn(15, 360)

    /**
     * Jeda minimal ketat sebelum mengizinkan siklus jaringan berikutnya ke SPADA:
     * - 30 mnt -> 28 mnt (toleransi flex OS 2 mnt, tidak pernah bocor ke 10-25 mnt)
     * - 15 mnt -> 14 mnt
     */
    fun strictCooldownMs(intervalMinutes: Int): Long {
        val safeMin = intervalMinutes.coerceIn(15, 360)
        val toleranceMs = if (safeMin >= 30) 2 * 60_000L else 60_000L
        return (safeMin * 60_000L - toleranceMs).coerceAtLeast(60_000L)
    }

    fun isWithinNetworkCooldown(
        context: Context,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean {
        val lastNet = lastNetworkSyncAtMs(context)
        if (lastNet <= 0L) return false
        val intervalMin = configuredIntervalMinutes(context)
        val elapsed = nowMs - lastNet
        return elapsed in 0 until strictCooldownMs(intervalMin)
    }

    fun remainingCooldownMinutes(
        context: Context,
        nowMs: Long = System.currentTimeMillis(),
    ): Int {
        val lastNet = lastNetworkSyncAtMs(context)
        if (lastNet <= 0L) return 0
        val intervalMin = configuredIntervalMinutes(context)
        val remainMs = strictCooldownMs(intervalMin) - (nowMs - lastNet)
        if (remainMs <= 0L) return 0
        return ((remainMs + 59_999L) / 60_000L).toInt().coerceAtLeast(1)
    }

    fun recordNextLocalWake(context: Context, wakeAtMs: Long) {
        prefs(context.applicationContext).edit()
            .putLong(KEY_NEXT_LOCAL_WAKE_MS, wakeAtMs.coerceAtLeast(0L))
            .apply()
    }

    fun nextLocalWakeMs(context: Context): Long =
        prefs(context.applicationContext).getLong(KEY_NEXT_LOCAL_WAKE_MS, 0L)

    fun hasValidatedUsableNetwork(context: Context): Boolean {
        val appCtx = context.applicationContext
        val cm = appCtx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return false
        val net = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(net) ?: return false
        val hasNet = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        if (!hasNet) return false
        val wifiOnly = prefs(appCtx).getBoolean(KEY_WIFI_ONLY, false)
        if (!wifiOnly) return true
        return caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }

    /** Memeriksa akses internet tervalidasi tanpa batasan Wi-Fi (untuk refresh manual widget). */
    fun hasAnyValidatedInternet(context: Context): Boolean {
        val appCtx = context.applicationContext
        val cm = appCtx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return false
        val net = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(net) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    }

    fun getStatus(context: Context): Map<String, Any?> {
        val appCtx = context.applicationContext
        val scheduler = appCtx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
        val pendingJobs = scheduler?.allPendingJobs.orEmpty()
        val periodicScheduled = pendingJobs.any { it.id == JOB_ID_PERIODIC }
        val p = prefs(appCtx)
        return mapOf(
            "scheduled" to periodicScheduled,
            "enabledPref" to p.getBoolean(KEY_ENABLED, false),
            "explicitlyStopped" to p.getBoolean(KEY_USER_STOPPED, false),
            "intervalMinutes" to p.getInt(KEY_INTERVAL_MIN, 30),
            "wifiOnly" to p.getBoolean(KEY_WIFI_ONLY, false),
            "lastRunAtMs" to p.getLong(KEY_LAST_RUN_AT, 0L),
            "lastDurationMs" to p.getLong(KEY_LAST_DURATION_MS, 0L),
            "lastResult" to p.getString(KEY_LAST_RESULT, null),
            "jobRunning" to WebVaultJobService.isRunningNow,
        )
    }

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
}
