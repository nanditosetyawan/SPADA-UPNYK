package com.webvault.app

import android.app.Application
import android.os.Build
import android.os.FileObserver
import android.os.Handler
import android.os.Looper
import com.webvault.app.widgets.SpadaWidgetRenderer
import com.webvault.app.widgets.SpadaWidgetStore

/**
 * Mengawasi pembaruan atomik `spada_widget_snapshot.json` dari isolate layanan
 * latar belakang (`WatchdogService`) saat Activity utama sedang tertutup agar
 * Home Screen Widget tetap diperbarui seketika.
 */
class WebVaultApplication : Application() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var snapshotObserver: FileObserver? = null
    private val debouncedRefresh = Runnable {
        if (SpadaWidgetStore.hasAnyInstalledWidgets(applicationContext)) {
            SpadaWidgetRenderer.refreshIfSnapshotChanged(applicationContext)
        }
    }

    override fun onCreate() {
        super.onCreate()
        startSnapshotObserver()
    }

    private fun startSnapshotObserver() {
        try {
            val dbDir = getDatabasePath("webvault.db").parentFile ?: return
            if (!dbDir.exists()) dbDir.mkdirs()
            val mask = FileObserver.MOVED_TO or FileObserver.CLOSE_WRITE
            val obs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                object : FileObserver(dbDir, mask) {
                    override fun onEvent(event: Int, path: String?) {
                        if (path == SNAPSHOT_FILE) scheduleWidgetRefresh()
                    }
                }
            } else {
                @Suppress("DEPRECATION")
                object : FileObserver(dbDir.absolutePath, mask) {
                    override fun onEvent(event: Int, path: String?) {
                        if (path == SNAPSHOT_FILE) scheduleWidgetRefresh()
                    }
                }
            }
            obs.startWatching()
            snapshotObserver = obs
        } catch (_: Throwable) {
        }
    }

    private fun scheduleWidgetRefresh() {
        mainHandler.removeCallbacks(debouncedRefresh)
        mainHandler.postDelayed(debouncedRefresh, 250L)
    }

    companion object {
        private const val SNAPSHOT_FILE = "spada_widget_snapshot.json"
    }
}
