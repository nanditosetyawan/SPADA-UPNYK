package com.webvault.app.widgets

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import com.webvault.app.WebVaultScheduler

class DeadlineWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        SpadaWidgetRenderer.refreshProvider(context, DeadlineWidgetProvider::class.java, appWidgetIds)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        SpadaWidgetRenderer.refreshProvider(
            context,
            DeadlineWidgetProvider::class.java,
            intArrayOf(appWidgetId),
        )
    }

    override fun onEnabled(context: Context) {
        SpadaWidgetStore.syncMidnightAlarm(context)
    }

    override fun onDisabled(context: Context) {
        SpadaWidgetStore.syncMidnightAlarm(context)
    }
}

class ScheduleAttendanceWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        SpadaWidgetRenderer.refreshProvider(
            context,
            ScheduleAttendanceWidgetProvider::class.java,
            appWidgetIds,
        )
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        SpadaWidgetRenderer.refreshProvider(
            context,
            ScheduleAttendanceWidgetProvider::class.java,
            intArrayOf(appWidgetId),
        )
    }

    override fun onEnabled(context: Context) {
        SpadaWidgetStore.syncMidnightAlarm(context)
    }

    override fun onDisabled(context: Context) {
        SpadaWidgetStore.syncMidnightAlarm(context)
    }
}

class SummaryCompactWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        SpadaWidgetRenderer.refreshProvider(
            context,
            SummaryCompactWidgetProvider::class.java,
            appWidgetIds,
        )
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        SpadaWidgetRenderer.refreshProvider(
            context,
            SummaryCompactWidgetProvider::class.java,
            intArrayOf(appWidgetId),
        )
    }

    override fun onEnabled(context: Context) {
        SpadaWidgetStore.syncMidnightAlarm(context)
    }

    override fun onDisabled(context: Context) {
        SpadaWidgetStore.syncMidnightAlarm(context)
    }
}

class WidgetMidnightReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        val appCtx = context.applicationContext
        if (action == SpadaWidgetStore.ACTION_REFRESH) {
            handleManualReload(appCtx)
            return
        }
        if (action == SpadaWidgetStore.ACTION_MIDNIGHT ||
            action == SpadaWidgetStore.ACTION_SCHEDULE_TICK ||
            action == Intent.ACTION_DATE_CHANGED ||
            action == Intent.ACTION_TIME_CHANGED ||
            action == Intent.ACTION_TIMEZONE_CHANGED ||
            action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            SpadaWidgetRenderer.refreshAll(appCtx)
        }
    }

    private fun handleManualReload(context: Context) {
        val snap = SpadaWidgetStore.loadSnapshot(context)
        if (snap == null || !snap.termsAccepted || !snap.isLoggedIn) {
            SpadaWidgetStore.setSyncingUntil(context, 0L)
            SpadaWidgetRenderer.refreshAll(context)
            return
        }

        if (SpadaWidgetStore.isSyncing(context)) {
            return
        }

        val now = System.currentTimeMillis()
        if (!WebVaultScheduler.hasAnyValidatedInternet(context)) {
            SpadaWidgetStore.setSyncingUntil(context, now + 1_200L, minSpinUntilMs = now + 850L)
            SpadaWidgetRenderer.refreshAll(context)
            val pending = goAsync()
            Handler(Looper.getMainLooper()).postDelayed(
                {
                    try {
                        SpadaWidgetStore.setSyncingUntil(context, 0L)
                        SpadaWidgetRenderer.refreshAll(context)
                    } finally {
                        pending.finish()
                    }
                },
                850L,
            )
            return
        }

        SpadaWidgetStore.setSyncingUntil(context, now + 22_000L, minSpinUntilMs = now + 700L)
        SpadaWidgetRenderer.refreshAll(context)
        val scheduled = WebVaultScheduler.triggerImmediate(context, force = true)
        if (!scheduled) {
            SpadaWidgetStore.setSyncingUntil(context, 0L)
            SpadaWidgetRenderer.refreshAll(context)
        }
    }
}
