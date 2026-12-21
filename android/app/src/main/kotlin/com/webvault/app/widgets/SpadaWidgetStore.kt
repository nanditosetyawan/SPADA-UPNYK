package com.webvault.app.widgets

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import com.webvault.app.MainActivity
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Calendar

data class WidgetOpenAttendance(
    val courseId: String,
    val courseName: String,
    val sessionTitle: String,
    val startAtMs: Long,
    val endAtMs: Long,
)

data class WidgetDeadlineItem(
    val itemId: String,
    val courseId: String,
    val title: String,
    val courseName: String,
    val dueAtMs: Long?,
)

data class WidgetScheduleItem(
    val courseId: String,
    val weekday: Int,
    val startMinute: Int,
    val endMinute: Int,
    val courseName: String,
    val attendedCount: Int,
    val totalSessions: Int,
    val doneToday: Boolean = false,
    val hasSpadaSessions: Boolean = false,
    val accentArgb: Int = 0xFF1464FF.toInt(),
)

data class WidgetSessionItem(
    val courseId: String,
    val courseName: String,
    val startAtMs: Long,
    val endAtMs: Long,
    val done: Boolean = false,
    val openNow: Boolean = false,
    val accentArgb: Int = 0xFF1464FF.toInt(),
)

data class WidgetSnapshot(
    val isLoggedIn: Boolean,
    val termsAccepted: Boolean,
    val languageCode: String,
    val updatedAtMs: Long,
    val attendancePercent: Int,
    val presentSessions: Int,
    val totalElapsedSessions: Int,
    val pendingTasksCount: Int,
    val unreadInboxCount: Int,
    val openAttendance: WidgetOpenAttendance?,
    val deadlines: List<WidgetDeadlineItem>,
    val schedules: List<WidgetScheduleItem>,
    val sessions: List<WidgetSessionItem> = emptyList(),
) {
    val isEn: Boolean get() = languageCode.equals("en", ignoreCase = true)
}

object SpadaWidgetStore {
    private const val PREFS_NAME = "spada_widget_snapshot"
    private const val KEY_JSON = "snapshot_json"
    private const val KEY_SYNCING_UNTIL_MS = "widget_syncing_until_ms"
    private const val KEY_MIN_SPIN_UNTIL_MS = "widget_min_spin_until_ms"
    private const val SNAPSHOT_FILE_NAME = "spada_widget_snapshot.json"

    const val ACTION_REFRESH = "com.webvault.app.ACTION_WIDGET_REFRESH"
    const val ACTION_MIDNIGHT = "com.webvault.app.ACTION_WIDGET_MIDNIGHT"
    const val ACTION_SCHEDULE_TICK = "com.webvault.app.ACTION_WIDGET_SCHEDULE_TICK"
    const val EXTRA_ACTION = "extra_widget_action"
    const val EXTRA_COURSE_ID = "extra_widget_course_id"

    fun isDarkMode(context: Context): Boolean {
        return try {
            context.getSharedPreferences(MainActivity.THEME_PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(MainActivity.THEME_DARK_KEY, false)
        } catch (_: Throwable) {
            false
        }
    }

    fun isSyncing(context: Context, nowMs: Long = System.currentTimeMillis()): Boolean {
        return try {
            val until = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getLong(KEY_SYNCING_UNTIL_MS, 0L)
            until > nowMs
        } catch (_: Throwable) {
            false
        }
    }

    fun setSyncingUntil(context: Context, untilMs: Long, minSpinUntilMs: Long? = null) {
        try {
            val editor = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putLong(KEY_SYNCING_UNTIL_MS, untilMs.coerceAtLeast(0L))
            if (minSpinUntilMs != null) {
                editor.putLong(KEY_MIN_SPIN_UNTIL_MS, minSpinUntilMs.coerceAtLeast(0L))
            } else if (untilMs <= 0L) {
                editor.putLong(KEY_MIN_SPIN_UNTIL_MS, 0L)
            }
            editor.commit()
        } catch (_: Throwable) {
        }
    }

    fun minSpinRemainingMs(context: Context, nowMs: Long = System.currentTimeMillis()): Long {
        return try {
            val minUntil = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getLong(KEY_MIN_SPIN_UNTIL_MS, 0L)
            (minUntil - nowMs).coerceAtLeast(0L)
        } catch (_: Throwable) {
            0L
        }
    }

    fun saveSnapshotJson(context: Context, rawJson: String) {
        try {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_JSON, rawJson)
                .commit()
        } catch (_: Throwable) {
        }
    }

    fun loadSnapshot(context: Context): WidgetSnapshot? {
        val prefRaw = try {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(KEY_JSON, null)
        } catch (_: Throwable) {
            null
        }
        val diskRaw = try {
            val dbDir = context.getDatabasePath("webvault.db").parentFile
            if (dbDir != null) {
                val f = File(dbDir, SNAPSHOT_FILE_NAME)
                if (f.exists() && f.length() in 2..131072) f.readText() else null
            } else {
                null
            }
        } catch (_: Throwable) {
            null
        }

        val prefParsed = prefRaw?.let(::parseSnapshot)
        val diskParsed = diskRaw?.let(::parseSnapshot)
        return when {
            prefParsed != null && diskParsed != null -> {
                if (diskParsed.updatedAtMs > prefParsed.updatedAtMs) {
                    diskRaw?.let { saveSnapshotJson(context, it) }
                    diskParsed
                } else {
                    prefParsed
                }
            }
            diskParsed != null -> {
                diskRaw?.let { saveSnapshotJson(context, it) }
                diskParsed
            }
            else -> prefParsed
        }
    }

    fun parseSnapshot(rawJson: String): WidgetSnapshot? {
        return try {
            val obj = JSONObject(rawJson)
            val openObj = obj.optJSONObject("openAttendance")
            val openAtt = if (openObj != null) {
                WidgetOpenAttendance(
                    courseId = openObj.optString("courseId", ""),
                    courseName = openObj.optString("courseName", ""),
                    sessionTitle = openObj.optString("sessionTitle", ""),
                    startAtMs = openObj.optLong("startAtMs", 0L),
                    endAtMs = openObj.optLong("endAtMs", 0L),
                )
            } else {
                null
            }

            val deadlinesArr = obj.optJSONArray("deadlines") ?: JSONArray()
            val deadlines = ArrayList<WidgetDeadlineItem>(deadlinesArr.length())
            for (i in 0 until deadlinesArr.length()) {
                val d = deadlinesArr.optJSONObject(i) ?: continue
                val due = if (d.has("dueAtMs") && !d.isNull("dueAtMs")) d.optLong("dueAtMs", 0L) else null
                deadlines.add(
                    WidgetDeadlineItem(
                        itemId = d.optString("itemId", ""),
                        courseId = d.optString("courseId", ""),
                        title = d.optString("title", ""),
                        courseName = d.optString("courseName", ""),
                        dueAtMs = due,
                    ),
                )
            }

            val schedArr = obj.optJSONArray("schedules") ?: JSONArray()
            val schedules = ArrayList<WidgetScheduleItem>(schedArr.length())
            for (i in 0 until schedArr.length()) {
                val s = schedArr.optJSONObject(i) ?: continue
                schedules.add(
                    WidgetScheduleItem(
                        courseId = s.optString("courseId", ""),
                        weekday = s.optInt("weekday", 0),
                        startMinute = s.optInt("startMinute", 0),
                        endMinute = s.optInt("endMinute", 0),
                        courseName = s.optString("courseName", ""),
                        attendedCount = s.optInt("attendedCount", 0),
                        totalSessions = s.optInt("totalSessions", 0),
                        doneToday = s.optBoolean("doneToday", false),
                        hasSpadaSessions = s.optBoolean("hasSpadaSessions", false),
                        accentArgb = s.optInt("accentArgb", 0xFF1464FF.toInt()),
                    ),
                )
            }

            val sessArr = obj.optJSONArray("sessions") ?: JSONArray()
            val sessions = ArrayList<WidgetSessionItem>(sessArr.length())
            for (i in 0 until sessArr.length()) {
                val se = sessArr.optJSONObject(i) ?: continue
                sessions.add(
                    WidgetSessionItem(
                        courseId = se.optString("courseId", ""),
                        courseName = se.optString("courseName", ""),
                        startAtMs = se.optLong("startAtMs", 0L),
                        endAtMs = se.optLong("endAtMs", 0L),
                        done = se.optBoolean("done", false),
                        openNow = se.optBoolean("openNow", false),
                        accentArgb = se.optInt("accentArgb", 0xFF1464FF.toInt()),
                    ),
                )
            }

            WidgetSnapshot(
                isLoggedIn = obj.optBoolean("isLoggedIn", false),
                termsAccepted = obj.optBoolean("termsAccepted", false),
                languageCode = obj.optString("languageCode", "id"),
                updatedAtMs = obj.optLong("updatedAtMs", 0L),
                attendancePercent = obj.optInt("attendancePercent", 0),
                presentSessions = obj.optInt("presentSessions", 0),
                totalElapsedSessions = obj.optInt("totalElapsedSessions", 0),
                pendingTasksCount = obj.optInt("pendingTasksCount", 0),
                unreadInboxCount = obj.optInt("unreadInboxCount", 0),
                openAttendance = openAtt,
                deadlines = deadlines,
                schedules = schedules,
                sessions = sessions,
            )
        } catch (_: Throwable) {
            null
        }
    }

    fun hasAnyInstalledWidgets(context: Context): Boolean {
        return try {
            val mgr = AppWidgetManager.getInstance(context)
            mgr.getAppWidgetIds(ComponentName(context, DeadlineWidgetProvider::class.java)).isNotEmpty() ||
                mgr.getAppWidgetIds(ComponentName(context, ScheduleAttendanceWidgetProvider::class.java)).isNotEmpty() ||
                mgr.getAppWidgetIds(ComponentName(context, SummaryCompactWidgetProvider::class.java)).isNotEmpty()
        } catch (_: Throwable) {
            false
        }
    }

    fun hasScheduleWidgets(context: Context): Boolean {
        return try {
            AppWidgetManager.getInstance(context)
                .getAppWidgetIds(ComponentName(context, ScheduleAttendanceWidgetProvider::class.java))
                .isNotEmpty()
        } catch (_: Throwable) {
            false
        }
    }

    fun syncMidnightAlarm(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val midnightIntent = Intent(context, WidgetMidnightReceiver::class.java).apply {
            action = ACTION_MIDNIGHT
        }
        val midnightPi = PendingIntent.getBroadcast(
            context,
            95001,
            midnightIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        if (!hasAnyInstalledWidgets(context)) {
            am.cancel(midnightPi)
            cancelScheduleTickAlarms(context, am, 0)
            return
        }
        val cal = Calendar.getInstance().apply {
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 1)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        am.set(AlarmManager.RTC, cal.timeInMillis, midnightPi)
        syncScheduleBoundaryAlarms(context, am)
    }

    private fun syncScheduleBoundaryAlarms(context: Context, am: AlarmManager) {
        if (!hasScheduleWidgets(context)) {
            cancelScheduleTickAlarms(context, am, 0)
            return
        }
        val snap = loadSnapshot(context)
        if (snap == null || !snap.termsAccepted || !snap.isLoggedIn) {
            cancelScheduleTickAlarms(context, am, 0)
            return
        }
        val nowMs = System.currentTimeMillis()
        val nowMin = currentMinuteOfDay()
        val dayBaseCal = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 5)
            set(Calendar.MILLISECOND, 0)
        }
        val dayStartMs = dayBaseCal.timeInMillis
        val candidateTimes = sortedSetOf<Long>()
        val todayRows = SpadaWidgetRenderer.buildTodayScheduleRows(snap)
        for (row in todayRows) {
            val item = row.item
            if (item.startMinute > nowMin && item.startMinute in 0..1439) {
                candidateTimes.add(dayStartMs + item.startMinute * 60_000L)
            }
            if (item.endMinute > nowMin && item.endMinute in 1..1440) {
                candidateTimes.add(dayStartMs + item.endMinute * 60_000L)
            }
        }
        val openEnd = snap.openAttendance?.endAtMs ?: 0L
        if (openEnd > nowMs + 2_000L) {
            candidateTimes.add(openEnd + 2_000L)
        }

        val capped = candidateTimes.filter { it > nowMs + 1_000L }.take(8)
        for ((idx, triggerAtMs) in capped.withIndex()) {
            val pi = scheduleTickPendingIntent(context, idx)
            am.set(AlarmManager.RTC, triggerAtMs, pi)
        }
        cancelScheduleTickAlarms(context, am, capped.size)
    }

    private fun cancelScheduleTickAlarms(context: Context, am: AlarmManager, startIndex: Int) {
        for (idx in startIndex until 8) {
            am.cancel(scheduleTickPendingIntent(context, idx))
        }
    }

    private fun scheduleTickPendingIntent(context: Context, slot: Int): PendingIntent {
        val intent = Intent(context, WidgetMidnightReceiver::class.java).apply {
            action = ACTION_SCHEDULE_TICK
        }
        return PendingIntent.getBroadcast(
            context,
            95100 + slot,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun isoWeekdayToday(): Int {
        return when (Calendar.getInstance().get(Calendar.DAY_OF_WEEK)) {
            Calendar.MONDAY -> 1
            Calendar.TUESDAY -> 2
            Calendar.WEDNESDAY -> 3
            Calendar.THURSDAY -> 4
            Calendar.FRIDAY -> 5
            Calendar.SATURDAY -> 6
            else -> 7
        }
    }

    fun currentMinuteOfDay(): Int {
        val cal = Calendar.getInstance()
        return cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)
    }
}
