package com.webvault.app

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings

/**
 * Mengatur penguatan volume sementara ke 100% untuk notifikasi berkategori
 * Mendesak (`notif_urgent`) secara resmi dan aman tanpa memotong mode Senyap
 * pengguna kecuali izin Akses Jangan Ganggu (`ACCESS_NOTIFICATION_POLICY`) aktif.
 */
object UrgentVolumeManager {
    private const val RESTORE_DELAY_MS = 5_500L
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingRestore: Runnable? = null
    private var activeSavedNotifVol: Int? = null
    private var activeSavedNotifMax: Int? = null
    private var activeSavedAlarmVol: Int? = null
    private var activeSavedAlarmMax: Int? = null

    fun hasPolicyAccess(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.isNotificationPolicyAccessGranted == true
        } catch (_: Throwable) {
            false
        }
    }

    fun openPolicyAccessSettings(context: Context): Boolean {
        val candidates = listOf(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS)
            } else {
                null
            },
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.fromParts("package", context.packageName, null)
            },
        )
        for (intent in candidates) {
            if (intent == null) continue
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
                return true
            } catch (_: Throwable) {
            }
        }
        return false
    }

    @Synchronized
    fun boostForUrgentPlayback(
        context: Context,
        allowDndBypass: Boolean = true,
    ): Map<String, Any> {
        val policyGranted = hasPolicyAccess(context)
        val am = try {
            context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        } catch (_: Throwable) {
            null
        }
        if (am == null) {
            return mapOf(
                "boosted" to false,
                "policyGranted" to policyGranted,
                "ringerMode" to AudioManager.RINGER_MODE_NORMAL,
            )
        }

        val ringerMode = try {
            am.ringerMode
        } catch (_: Throwable) {
            AudioManager.RINGER_MODE_NORMAL
        }

        val canBoostStream =
            (ringerMode == AudioManager.RINGER_MODE_NORMAL) ||
                (allowDndBypass && policyGranted)
        if (!canBoostStream) {
            return mapOf(
                "boosted" to false,
                "policyGranted" to policyGranted,
                "ringerMode" to ringerMode,
            )
        }

        val prevNotif = safeGetVol(am, AudioManager.STREAM_NOTIFICATION)
        val maxNotif = safeGetMaxVol(am, AudioManager.STREAM_NOTIFICATION)
        val prevAlarm = safeGetVol(am, AudioManager.STREAM_ALARM)
        val maxAlarm = safeGetMaxVol(am, AudioManager.STREAM_ALARM)

        var boostedNotif = false
        var boostedAlarm = false

        if (prevNotif >= 0 && maxNotif > 0 && prevNotif < maxNotif) {
            boostedNotif = safeSetVol(am, AudioManager.STREAM_NOTIFICATION, maxNotif)
            if (boostedNotif && activeSavedNotifVol == null) {
                activeSavedNotifVol = prevNotif
                activeSavedNotifMax = maxNotif
            }
        }
        if (allowDndBypass && policyGranted && prevAlarm >= 0 && maxAlarm > 0 && prevAlarm < maxAlarm) {
            boostedAlarm = safeSetVol(am, AudioManager.STREAM_ALARM, maxAlarm)
            if (boostedAlarm && activeSavedAlarmVol == null) {
                activeSavedAlarmVol = prevAlarm
                activeSavedAlarmMax = maxAlarm
            }
        }

        val hasPendingSaved = activeSavedNotifVol != null || activeSavedAlarmVol != null
        if (boostedNotif || boostedAlarm || hasPendingSaved) {
            val appCtx = context.applicationContext
            pendingRestore?.let { mainHandler.removeCallbacks(it) }
            val restoreTask = Runnable { restoreSavedVolumes(appCtx) }
            pendingRestore = restoreTask
            mainHandler.postDelayed(restoreTask, RESTORE_DELAY_MS)
        }

        return mapOf(
            "boosted" to (boostedNotif || boostedAlarm || hasPendingSaved),
            "policyGranted" to policyGranted,
            "ringerMode" to ringerMode,
        )
    }

    @Synchronized
    private fun restoreSavedVolumes(appCtx: Context) {
        pendingRestore = null
        val savedNotif = activeSavedNotifVol
        val savedNotifMax = activeSavedNotifMax
        val savedAlarm = activeSavedAlarmVol
        val savedAlarmMax = activeSavedAlarmMax
        activeSavedNotifVol = null
        activeSavedNotifMax = null
        activeSavedAlarmVol = null
        activeSavedAlarmMax = null

        try {
            val audio = appCtx.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                ?: return
            if (savedNotif != null &&
                savedNotifMax != null &&
                safeGetVol(audio, AudioManager.STREAM_NOTIFICATION) == savedNotifMax
            ) {
                safeSetVol(audio, AudioManager.STREAM_NOTIFICATION, savedNotif)
            }
            if (savedAlarm != null &&
                savedAlarmMax != null &&
                safeGetVol(audio, AudioManager.STREAM_ALARM) == savedAlarmMax
            ) {
                safeSetVol(audio, AudioManager.STREAM_ALARM, savedAlarm)
            }
        } catch (_: Throwable) {
        }
    }

    private fun safeGetVol(am: AudioManager, stream: Int): Int = try {
        am.getStreamVolume(stream)
    } catch (_: Throwable) {
        -1
    }

    private fun safeGetMaxVol(am: AudioManager, stream: Int): Int = try {
        am.getStreamMaxVolume(stream)
    } catch (_: Throwable) {
        -1
    }

    private fun safeSetVol(am: AudioManager, stream: Int, value: Int): Boolean = try {
        am.setStreamVolume(stream, value, 0)
        true
    } catch (_: Throwable) {
        false
    }
}
