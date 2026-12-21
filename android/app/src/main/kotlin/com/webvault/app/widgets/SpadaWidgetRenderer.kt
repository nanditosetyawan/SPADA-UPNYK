package com.webvault.app.widgets

import android.app.ActivityOptions
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import android.util.SizeF
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.res.ResourcesCompat
import com.webvault.app.AppIconManager
import com.webvault.app.MainActivity
import com.webvault.app.R
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal data class WidgetPalette(
    val isDark: Boolean,
    val cardBgRes: Int,
    val scheduleCardBgRes: Int,
    val summaryCardBgRes: Int,
    val emptyCardBgRes: Int,
    val dlCardUrgentBgRes: Int,
    val dlCardWarmBgRes: Int,
    val dlCardInfoBgRes: Int,
    val ctaSuccessBgRes: Int,
    val ctaSuccessFg: Int,
    val textPrimary: Int,
    val textSecondary: Int,
    val textMuted: Int,
    val cardSurfaceColor: Int,
    val accentBlue: Int,
    val infoFg: Int,
    val urgentFg: Int,
    val warningFg: Int,
    val warningIconFg: Int,
    val successFg: Int,
    val dlWashUrgent: Int,
    val dlWashWarm: Int,
    val dlWashInfo: Int,
    val railNeutral: Int,
    val orbitalTrackOuter: Int,
    val orbitalTrackDash: Int,
)

internal data class ScheduleRowModel(
    val item: WidgetScheduleItem,
    val isOpen: Boolean,
    val isDoneToday: Boolean,
    val isOngoing: Boolean,
    val isPast: Boolean,
    val isLit: Boolean,
    val isFirst: Boolean,
    val isLast: Boolean,
)

object SpadaWidgetRenderer {
    private val bitmapCache = LruCache<String, Bitmap>(40)
    private val typefaceCache = HashMap<Int, Typeface>(6)
    private val scrollHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var lastRenderFingerprint: String? = null

    fun refreshIfSnapshotChanged(context: Context) {
        val fp = buildRenderFingerprint(context)
        if (fp == lastRenderFingerprint) return
        refreshAll(context)
    }

    private fun buildRenderFingerprint(context: Context): String {
        val snap = SpadaWidgetStore.loadSnapshot(context)
        val isDark = SpadaWidgetStore.isDarkMode(context)
        val syncing = SpadaWidgetStore.isSyncing(context)
        return "${snap?.updatedAtMs ?: 0L}_${snap?.languageCode}_${snap?.isLoggedIn}_${isDark}_${syncing}"
    }

    internal fun palette(isDark: Boolean): WidgetPalette {
        return if (isDark) {
            WidgetPalette(
                isDark = true,
                cardBgRes = R.drawable.widget_card_bg_dark,
                scheduleCardBgRes = R.drawable.widget_schedule_bg_dark,
                summaryCardBgRes = R.drawable.widget_summary_bg_dark,
                emptyCardBgRes = R.drawable.widget_dl_card_info_dark,
                dlCardUrgentBgRes = R.drawable.widget_dl_card_urgent_dark,
                dlCardWarmBgRes = R.drawable.widget_dl_card_warm_dark,
                dlCardInfoBgRes = R.drawable.widget_dl_card_info_dark,
                ctaSuccessBgRes = R.drawable.widget_cta_emerald_dark,
                ctaSuccessFg = Color.parseColor("#0F172A"),
                textPrimary = Color.parseColor("#F1F5F9"),
                textSecondary = Color.parseColor("#94A3B8"),
                textMuted = Color.parseColor("#8494AA"),
                cardSurfaceColor = Color.parseColor("#161B26"),
                accentBlue = Color.parseColor("#60A5FA"),
                infoFg = Color.parseColor("#60A5FA"),
                urgentFg = Color.parseColor("#FB7185"),
                warningFg = Color.parseColor("#FBBF24"),
                warningIconFg = Color.parseColor("#FFAA4C"),
                successFg = Color.parseColor("#34D399"),
                dlWashUrgent = Color.parseColor("#6E1E34"),
                dlWashWarm = Color.parseColor("#6B3309"),
                dlWashInfo = Color.parseColor("#204888"),
                railNeutral = Color.parseColor("#283347"),
                orbitalTrackOuter = Color.parseColor("#232D3F"),
                orbitalTrackDash = Color.parseColor("#475569"),
            )
        } else {
            WidgetPalette(
                isDark = false,
                cardBgRes = R.drawable.widget_card_bg_light,
                scheduleCardBgRes = R.drawable.widget_schedule_bg_light,
                summaryCardBgRes = R.drawable.widget_summary_bg_light,
                emptyCardBgRes = R.drawable.widget_dl_card_info_light,
                dlCardUrgentBgRes = R.drawable.widget_dl_card_urgent_light,
                dlCardWarmBgRes = R.drawable.widget_dl_card_warm_light,
                dlCardInfoBgRes = R.drawable.widget_dl_card_info_light,
                ctaSuccessBgRes = R.drawable.widget_cta_emerald_light,
                ctaSuccessFg = Color.parseColor("#FFFFFF"),
                textPrimary = Color.parseColor("#1E293B"),
                textSecondary = Color.parseColor("#64748B"),
                textMuted = Color.parseColor("#64748B"),
                cardSurfaceColor = Color.parseColor("#FFFFFF"),
                accentBlue = Color.parseColor("#1464FF"),
                infoFg = Color.parseColor("#1D4ED8"),
                urgentFg = Color.parseColor("#BE123C"),
                warningFg = Color.parseColor("#B45309"),
                warningIconFg = Color.parseColor("#EA580C"),
                successFg = Color.parseColor("#047857"),
                dlWashUrgent = Color.parseColor("#FECDD3"),
                dlWashWarm = Color.parseColor("#FED7AA"),
                dlWashInfo = Color.parseColor("#DBEAFE"),
                railNeutral = Color.parseColor("#E2E8F0"),
                orbitalTrackOuter = Color.parseColor("#EEF2F6"),
                orbitalTrackDash = Color.parseColor("#BDC8D4"),
            )
        }
    }

    fun refreshAll(context: Context) {
        val mgr = AppWidgetManager.getInstance(context)
        val snap = SpadaWidgetStore.loadSnapshot(context)
        val isDark = SpadaWidgetStore.isDarkMode(context)
        val p = palette(isDark)
        val syncing = SpadaWidgetStore.isSyncing(context)
        lastRenderFingerprint = "${snap?.updatedAtMs ?: 0L}_${snap?.languageCode}_${snap?.isLoggedIn}_${isDark}_${syncing}"

        val deadlineIds = mgr.getAppWidgetIds(
            ComponentName(context, DeadlineWidgetProvider::class.java),
        )
        for (id in deadlineIds) {
            mgr.updateAppWidget(id, buildDeadlineViews(context, id, snap, p, syncing))
            mgr.notifyAppWidgetViewDataChanged(id, R.id.deadline_list_view)
        }

        val scheduleIds = mgr.getAppWidgetIds(
            ComponentName(context, ScheduleAttendanceWidgetProvider::class.java),
        )
        for (id in scheduleIds) {
            updateScheduleWidgetWithScroll(context, mgr, id, snap, p, syncing)
        }

        val summaryIds = mgr.getAppWidgetIds(
            ComponentName(context, SummaryCompactWidgetProvider::class.java),
        )
        for (id in summaryIds) {
            mgr.updateAppWidget(id, buildSummaryViews(context, id, snap, p, syncing))
        }

        SpadaWidgetStore.syncMidnightAlarm(context)
    }

    fun refreshProvider(context: Context, providerClass: Class<*>, appWidgetIds: IntArray) {
        val mgr = AppWidgetManager.getInstance(context)
        val snap = SpadaWidgetStore.loadSnapshot(context)
        val p = palette(SpadaWidgetStore.isDarkMode(context))
        val syncing = SpadaWidgetStore.isSyncing(context)

        for (id in appWidgetIds) {
            when (providerClass) {
                DeadlineWidgetProvider::class.java -> {
                    mgr.updateAppWidget(id, buildDeadlineViews(context, id, snap, p, syncing))
                    mgr.notifyAppWidgetViewDataChanged(id, R.id.deadline_list_view)
                }
                ScheduleAttendanceWidgetProvider::class.java -> {
                    updateScheduleWidgetWithScroll(context, mgr, id, snap, p, syncing)
                }
                else -> {
                    mgr.updateAppWidget(id, buildSummaryViews(context, id, snap, p, syncing))
                }
            }
        }
        SpadaWidgetStore.syncMidnightAlarm(context)
    }

    private fun updateScheduleWidgetWithScroll(
        context: Context,
        mgr: AppWidgetManager,
        appWidgetId: Int,
        snap: WidgetSnapshot?,
        p: WidgetPalette,
        isSyncing: Boolean,
    ) {
        val (views, focusIdx) = buildScheduleViewsPair(context, appWidgetId, snap, p, isSyncing)
        mgr.updateAppWidget(appWidgetId, views)
        mgr.notifyAppWidgetViewDataChanged(appWidgetId, R.id.schedule_list_view)
        if (focusIdx != null) {
            scrollHandler.postDelayed(
                {
                    try {
                        val partial = RemoteViews(context.packageName, R.layout.widget_schedule)
                        partial.setScrollPosition(R.id.schedule_list_view, focusIdx)
                        mgr.partiallyUpdateAppWidget(appWidgetId, partial)
                    } catch (_: Throwable) {
                    }
                },
                240L,
            )
        }
    }

    private fun creatorLaunchOptionsBundle(): Bundle? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return null
        return try {
            val opts = ActivityOptions.makeBasic()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                opts.setPendingIntentCreatorBackgroundActivityStartMode(
                    ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED,
                )
            } else {
                opts.setPendingIntentBackgroundActivityStartMode(
                    ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED,
                )
            }
            opts.toBundle()
        } catch (_: Throwable) {
            null
        }
    }

    private fun openAppIntent(
        context: Context,
        requestCode: Int,
        action: String,
        courseId: String? = null,
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            this.action = "com.webvault.app.WIDGET_LAUNCH_$requestCode"
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(SpadaWidgetStore.EXTRA_ACTION, action)
            if (!courseId.isNullOrBlank()) {
                putExtra(SpadaWidgetStore.EXTRA_COURSE_ID, courseId)
            }
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val opts = creatorLaunchOptionsBundle()
        return if (opts != null) {
            PendingIntent.getActivity(context, requestCode, intent, flags, opts)
        } else {
            PendingIntent.getActivity(context, requestCode, intent, flags)
        }
    }

    private fun listTemplatePendingIntent(
        context: Context,
        requestCode: Int,
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            this.action = "com.webvault.app.WIDGET_ITEM_$requestCode"
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val mutability = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_MUTABLE
        } else {
            0
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or mutability
        val opts = creatorLaunchOptionsBundle()
        return if (opts != null) {
            PendingIntent.getActivity(context, requestCode, intent, flags, opts)
        } else {
            PendingIntent.getActivity(context, requestCode, intent, flags)
        }
    }

    private fun refreshBroadcastIntent(context: Context, requestCode: Int): PendingIntent {
        val intent = Intent(context, WidgetMidnightReceiver::class.java).apply {
            action = SpadaWidgetStore.ACTION_REFRESH
        }
        return PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun applyHeader(
        context: Context,
        v: RemoteViews,
        p: WidgetPalette,
        title: String,
        isLoggedIn: Boolean,
        isSyncing: Boolean,
        refreshRequestCode: Int,
        brandClickAction: PendingIntent,
        countText: String? = null,
        cardBgOverrideRes: Int? = null,
        iconSizePx: Int = 96,
        bgTargetId: Int = R.id.widget_root,
        headerHeightDp: Float = 18f,
        headerTextRatio: Float = 0.72f,
        headerMaxWidthDp: Float = 190f,
    ) {
        v.setInt(bgTargetId, "setBackgroundResource", cardBgOverrideRes ?: p.cardBgRes)
        val iconBmp = AppIconManager.getWidgetHeaderBitmap(context, p.isDark, iconSizePx)
        if (iconBmp != null) {
            v.setImageViewBitmap(R.id.header_app_icon, iconBmp)
        } else {
            v.setImageViewResource(R.id.header_app_icon, R.drawable.widget_preview_app_icon)
        }

        v.setImageViewBitmap(
            R.id.header_title_img,
            getOrBuildLemonMilkHeaderBitmap(
                context = context,
                title = title,
                color = p.textPrimary,
                heightDp = headerHeightDp,
                textRatio = headerTextRatio,
                maxWidthDp = headerMaxWidthDp,
            ),
        )
        v.setContentDescription(R.id.header_title_img, title)

        if (countText != null) {
            v.setTextColor(R.id.header_count, p.textSecondary)
            v.setTextViewText(R.id.header_count, countText)
        }

        v.setOnClickPendingIntent(R.id.header_brand, brandClickAction)
        v.setInt(R.id.refresh_btn, "setColorFilter", p.textMuted)
        v.setViewVisibility(R.id.refresh_btn, if (isSyncing) View.INVISIBLE else View.VISIBLE)
        v.setViewVisibility(R.id.refresh_spinner, if (isSyncing) View.VISIBLE else View.GONE)

        val refreshAction = if (isLoggedIn) {
            refreshBroadcastIntent(context, refreshRequestCode)
        } else {
            openAppIntent(context, refreshRequestCode, "open_home")
        }
        v.setOnClickPendingIntent(R.id.refresh_container, refreshAction)
    }

    // -------------------------------------------------------------------------
    // Widget 1: Deadline Prioritas (4x2 Scrollable ListView)
    // -------------------------------------------------------------------------

    private fun buildDeadlineViews(
        context: Context,
        appWidgetId: Int,
        snap: WidgetSnapshot?,
        p: WidgetPalette,
        isSyncing: Boolean,
    ): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_deadline)
        val isEn = snap?.isEn == true
        val ready = snap != null && snap.termsAccepted && snap.isLoggedIn

        val pendingCount = if (ready) snap!!.pendingTasksCount else 0
        val countLabel = if (ready && pendingCount > 0) {
            if (isEn) "$pendingCount active" else "$pendingCount aktif"
        } else {
            ""
        }

        applyHeader(
            context = context,
            v = v,
            p = p,
            title = if (isEn) "PRIORITY DEADLINES" else "DEADLINE PRIORITAS",
            isLoggedIn = ready,
            isSyncing = isSyncing,
            refreshRequestCode = 9101,
            brandClickAction = openAppIntent(context, 9100, if (ready) "open_deadlines" else "open_home"),
            countText = countLabel,
            headerHeightDp = 19f,
            headerTextRatio = 0.67f,
            headerMaxWidthDp = 210f,
        )

        val itemsCount = if (ready) snap!!.deadlines.size else 0
        if (!ready || itemsCount == 0) {
            v.setViewVisibility(R.id.deadline_list_view, View.GONE)
            v.setViewVisibility(R.id.deadline_empty_view, View.VISIBLE)
            v.setInt(R.id.deadline_empty_view, "setBackgroundResource", p.emptyCardBgRes)
            v.setTextColor(R.id.deadline_empty_text, p.textSecondary)

            if (!ready) {
                v.setImageViewResource(R.id.deadline_empty_icon, R.drawable.ic_wd_log_in)
                v.setInt(R.id.deadline_empty_icon, "setColorFilter", p.accentBlue)
                v.setTextViewText(
                    R.id.deadline_empty_text,
                    if (snap == null) {
                        if (isEn) "Open SPADA to sync tasks" else "Buka SPADA untuk sinkronisasi tugas"
                    } else {
                        if (isEn) "Sign in to view deadlines" else "Masuk SPADA untuk melihat tugas"
                    },
                )
                v.setOnClickPendingIntent(
                    R.id.deadline_empty_view,
                    openAppIntent(context, 9102, "open_home"),
                )
            } else {
                v.setImageViewResource(R.id.deadline_empty_icon, R.drawable.ic_wd_circle_check)
                v.setInt(R.id.deadline_empty_icon, "setColorFilter", p.successFg)
                v.setTextViewText(
                    R.id.deadline_empty_text,
                    if (isEn) "All active tasks completed." else "Semua tugas aktif selesai.",
                )
                v.setOnClickPendingIntent(
                    R.id.deadline_empty_view,
                    openAppIntent(context, 9103, "open_deadlines"),
                )
            }
            return v
        }

        v.setViewVisibility(R.id.deadline_empty_view, View.GONE)
        v.setViewVisibility(R.id.deadline_list_view, View.VISIBLE)
        val adapterIntent = Intent(context, DeadlineRemoteViewsService::class.java).apply {
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
            data = Uri.parse("spada://widget/deadline/$appWidgetId")
        }
        v.setRemoteAdapter(R.id.deadline_list_view, adapterIntent)
        v.setEmptyView(R.id.deadline_list_view, R.id.deadline_empty_view)
        v.setPendingIntentTemplate(
            R.id.deadline_list_view,
            listTemplatePendingIntent(context, 9150),
        )
        return v
    }

    // -------------------------------------------------------------------------
    // Widget 2: Jadwal Harian (Konsep 02 Flowing Timeline Rail)
    // -------------------------------------------------------------------------

    internal fun buildTodayScheduleRows(snap: WidgetSnapshot): List<ScheduleRowModel> {
        val todayIso = SpadaWidgetStore.isoWeekdayToday()
        val nowMs = System.currentTimeMillis()
        val nowMin = SpadaWidgetStore.currentMinuteOfDay()

        val openAtt = snap.openAttendance?.takeIf { it.endAtMs <= 0L || it.endAtMs >= nowMs }
        val openCourseId = openAtt?.courseId ?: ""

        val todaySessions = snap.sessions.filter {
            it.startAtMs > 0L && isSameLocalDay(it.startAtMs, nowMs)
        }
        val todaySessionsByCourse = todaySessions.groupBy { it.courseId }

        val cal = java.util.Calendar.getInstance()
        val todayClasses = mutableListOf<WidgetScheduleItem>()
        val includedCourseIds = HashSet<String>()

        for (sched in snap.schedules.filter { it.weekday == todayIso }.sortedBy { it.startMinute }) {
            if (!sched.hasSpadaSessions) {
                todayClasses.add(sched)
                includedCourseIds.add(sched.courseId)
                continue
            }

            val courseTodaySessions = todaySessionsByCourse[sched.courseId].orEmpty()
            val hasOpenForCourse = openAtt != null && openCourseId == sched.courseId
            if (courseTodaySessions.isEmpty() && !hasOpenForCourse) {
                // Mata kuliah sudah menyelesaikan seluruh sesi presensi SPADA atau libur hari ini.
                continue
            }

            if (courseTodaySessions.isNotEmpty()) {
                for (sess in courseTodaySessions.sortedBy { it.startAtMs }) {
                    cal.timeInMillis = sess.startAtMs
                    val sMin = cal.get(java.util.Calendar.HOUR_OF_DAY) * 60 + cal.get(java.util.Calendar.MINUTE)
                    val eMin = if (sess.endAtMs > sess.startAtMs) {
                        cal.timeInMillis = sess.endAtMs
                        (cal.get(java.util.Calendar.HOUR_OF_DAY) * 60 + cal.get(java.util.Calendar.MINUTE))
                            .coerceAtLeast(sMin + 5)
                    } else {
                        sched.endMinute
                    }
                    todayClasses.add(
                        sched.copy(
                            startMinute = sMin,
                            endMinute = eMin,
                            doneToday = sched.doneToday || sess.done,
                        ),
                    )
                }
            } else {
                todayClasses.add(sched)
            }
            includedCourseIds.add(sched.courseId)
        }

        // Sertakan sesi SPADA hari ini dari matkul yang belum tercatat di schedules mingguan (mis. kelas pengganti).
        for (sess in todaySessions.sortedBy { it.startAtMs }) {
            if (includedCourseIds.contains(sess.courseId)) continue
            cal.timeInMillis = sess.startAtMs
            val sMin = cal.get(java.util.Calendar.HOUR_OF_DAY) * 60 + cal.get(java.util.Calendar.MINUTE)
            val eMin = if (sess.endAtMs > sess.startAtMs) {
                cal.timeInMillis = sess.endAtMs
                (cal.get(java.util.Calendar.HOUR_OF_DAY) * 60 + cal.get(java.util.Calendar.MINUTE))
                    .coerceAtLeast(sMin + 5)
            } else {
                (sMin + 60).coerceAtMost(1439)
            }
            todayClasses.add(
                WidgetScheduleItem(
                    courseId = sess.courseId,
                    weekday = todayIso,
                    startMinute = sMin,
                    endMinute = eMin,
                    courseName = sess.courseName,
                    attendedCount = 0,
                    totalSessions = 0,
                    doneToday = sess.done,
                    hasSpadaSessions = true,
                    accentArgb = sess.accentArgb,
                ),
            )
        }

        if (openAtt != null && openCourseId.isNotBlank() && todayClasses.none { it.courseId == openCourseId }) {
            val startMin = if (openAtt.startAtMs > 0L) {
                cal.timeInMillis = openAtt.startAtMs
                cal.get(java.util.Calendar.HOUR_OF_DAY) * 60 + cal.get(java.util.Calendar.MINUTE)
            } else {
                nowMin
            }
            val endMin = if (openAtt.endAtMs > openAtt.startAtMs) {
                cal.timeInMillis = openAtt.endAtMs
                (cal.get(java.util.Calendar.HOUR_OF_DAY) * 60 + cal.get(java.util.Calendar.MINUTE))
                    .coerceAtLeast(startMin + 15)
            } else {
                (startMin + 60).coerceAtMost(1439)
            }
            todayClasses.add(
                WidgetScheduleItem(
                    courseId = openCourseId,
                    weekday = todayIso,
                    startMinute = startMin,
                    endMinute = endMin,
                    courseName = openAtt.courseName,
                    attendedCount = 0,
                    totalSessions = 0,
                    doneToday = false,
                    hasSpadaSessions = true,
                    accentArgb = 0xFF10B981.toInt(),
                ),
            )
        }

        todayClasses.sortBy { it.startMinute }
        val dedupedClasses = todayClasses.distinctBy { "${it.courseId}:${it.startMinute}" }

        val snapshotIsToday = snap.updatedAtMs > 0L && isSameLocalDay(snap.updatedAtMs, nowMs)
        val rawStates = dedupedClasses.map { item ->
            val isOpen = openAtt != null && openCourseId.isNotBlank() && item.courseId == openCourseId
            val isDoneToday = !isOpen && snapshotIsToday && item.doneToday
            val isOngoing = nowMin in item.startMinute until item.endMinute
            val isPast = item.endMinute <= nowMin && !isOngoing && !isOpen
            Triple(item, isOpen, Pair(isDoneToday, isOngoing to isPast))
        }
        val activeLitIdx = run {
            val openIdx = rawStates.indexOfFirst { it.second }
            if (openIdx >= 0) openIdx else rawStates.indexOfFirst { it.third.second.first }
        }
        val lastIdx = rawStates.lastIndex
        return rawStates.mapIndexed { idx, entry ->
            ScheduleRowModel(
                item = entry.first,
                isOpen = entry.second,
                isDoneToday = entry.third.first,
                isOngoing = entry.third.second.first,
                isPast = entry.third.second.second,
                isLit = idx == activeLitIdx,
                isFirst = idx == 0,
                isLast = idx == lastIdx,
            )
        }
    }

    internal fun computeAutoFocusScheduleIndex(rows: List<ScheduleRowModel>, nowMin: Int): Int {
        if (rows.isEmpty()) return 0
        val litIdx = rows.indexOfFirst { it.isLit }
        if (litIdx >= 0) return litIdx
        val upcomingIdx = rows.indexOfFirst { it.item.endMinute > nowMin }
        if (upcomingIdx >= 0) return upcomingIdx
        return 0
    }

    private fun buildScheduleViewsPair(
        context: Context,
        appWidgetId: Int,
        snap: WidgetSnapshot?,
        p: WidgetPalette,
        isSyncing: Boolean,
    ): Pair<RemoteViews, Int?> {
        val v = RemoteViews(context.packageName, R.layout.widget_schedule)
        val isEn = snap?.isEn == true
        val ready = snap != null && snap.termsAccepted && snap.isLoggedIn
        val todayIso = SpadaWidgetStore.isoWeekdayToday()
        val dayName = weekdayName(todayIso, isEn)
        val rows = if (ready) buildTodayScheduleRows(snap!!) else emptyList()

        applyHeader(
            context = context,
            v = v,
            p = p,
            title = if (isEn) "${dayName.uppercase()} SCHEDULE" else "JADWAL ${dayName.uppercase()}",
            isLoggedIn = ready,
            isSyncing = isSyncing,
            refreshRequestCode = 9201,
            brandClickAction = openAppIntent(context, 9200, if (ready) "open_attendance" else "open_home"),
            countText = null,
            cardBgOverrideRes = p.scheduleCardBgRes,
            iconSizePx = 96,
            headerHeightDp = 16f,
            headerTextRatio = 0.78f,
            headerMaxWidthDp = 230f,
        )

        val litRow = rows.firstOrNull { it.isLit }
        val ambientRes = when {
            litRow?.isOpen == true ->
                if (p.isDark) R.drawable.widget_ambient_open_dark else R.drawable.widget_ambient_open_light
            litRow?.isDoneToday == true || litRow?.isOngoing == true ->
                if (p.isDark) R.drawable.widget_ambient_done_dark else R.drawable.widget_ambient_done_light
            else ->
                if (p.isDark) R.drawable.widget_ambient_idle_dark else R.drawable.widget_ambient_idle_light
        }
        v.setImageViewResource(R.id.schedule_ambient_glow, ambientRes)

        val hasOpen = litRow?.isOpen == true
        val enCourseNoun = if (rows.size == 1) "Course" else "Courses"
        val subtitle = when {
            !ready -> if (isEn) "Sign in to view today's schedule" else "Masuk untuk lihat jadwal hari ini"
            rows.isEmpty() -> if (isEn) "0 $enCourseNoun today" else "0 Mata Kuliah hari ini"
            hasOpen -> if (isEn) "${rows.size} $enCourseNoun · 1 attendance open" else "${rows.size} Mata Kuliah · 1 presensi dibuka"
            else -> if (isEn) "${rows.size} $enCourseNoun today" else "${rows.size} Mata Kuliah hari ini"
        }
        v.setTextColor(R.id.header_subtitle, if (hasOpen) p.successFg else p.textMuted)
        v.setTextViewText(R.id.header_subtitle, subtitle)

        if (!ready || rows.isEmpty()) {
            v.setViewVisibility(R.id.schedule_list_view, View.GONE)
            v.setViewVisibility(R.id.schedule_empty_view, View.VISIBLE)
            v.setTextColor(R.id.schedule_empty_text, p.textSecondary)
            if (ready) {
                v.setTextViewText(
                    R.id.schedule_empty_text,
                    if (isEn) "No active classes scheduled today" else "Tidak ada jadwal kuliah aktif hari ini",
                )
            } else {
                v.setTextViewText(
                    R.id.schedule_empty_text,
                    when {
                        snap == null -> if (isEn) "Open SPADA to sync schedule" else "Buka SPADA untuk sinkronisasi jadwal"
                        else -> if (isEn) "Sign in SPADA to unlock schedule" else "Masuk SPADA untuk melihat jadwal"
                    },
                )
            }
            v.setOnClickPendingIntent(
                R.id.schedule_empty_view,
                openAppIntent(context, if (ready) 9204 else 9202, if (ready) "open_attendance" else "open_home"),
            )
            return Pair(v, null)
        }

        v.setViewVisibility(R.id.schedule_empty_view, View.GONE)
        v.setViewVisibility(R.id.schedule_list_view, View.VISIBLE)
        val adapterIntent = Intent(context, ScheduleRemoteViewsService::class.java).apply {
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
            data = Uri.parse("spada://widget/schedule/$appWidgetId")
        }
        v.setRemoteAdapter(R.id.schedule_list_view, adapterIntent)
        v.setEmptyView(R.id.schedule_list_view, R.id.schedule_empty_view)
        v.setPendingIntentTemplate(
            R.id.schedule_list_view,
            listTemplatePendingIntent(context, 9250),
        )
        val focusIdx = computeAutoFocusScheduleIndex(rows, SpadaWidgetStore.currentMinuteOfDay())
        v.setScrollPosition(R.id.schedule_list_view, focusIdx)
        return Pair(v, focusIdx)
    }

    // -------------------------------------------------------------------------
    // Widget 3: Presensi (2x2 Orbital Ring + 5 Tiers + Solid Blunt Lightning)
    // -------------------------------------------------------------------------

    private data class PresensiTierSpec(
        val word: String,
        val primaryColor: Int,
        val deepColor: Int,
        val lightColor: Int,
        val shimmerColor: Int,
        val boltGlowStart: Int,
        val boltStartColor: Int,
        val boltMidColor: Int,
        val boltEndColor: Int,
        val pctTextColor: Int,
        val eyebrowColor: Int,
    )

    private fun resolvePresensiTier(pct: Int, isDark: Boolean): PresensiTierSpec {
        return when {
            pct >= 90 -> PresensiTierSpec(
                word = "PERFECT",
                primaryColor = Color.parseColor("#18B47E"),
                deepColor = Color.parseColor("#059669"),
                lightColor = Color.parseColor("#34D399"),
                shimmerColor = Color.parseColor("#A7F3D0"),
                boltGlowStart = Color.parseColor(if (isDark) "#A7F3D0" else "#6EE7B7"),
                boltStartColor = Color.parseColor(if (isDark) "#34D399" else "#18B47E"),
                boltMidColor = Color.parseColor(if (isDark) "#10B981" else "#059669"),
                boltEndColor = Color.parseColor(if (isDark) "#059669" else "#065F46"),
                pctTextColor = Color.parseColor(if (isDark) "#34D399" else "#047857"),
                eyebrowColor = Color.parseColor(if (isDark) "#94A3B8" else "#64748B"),
            )
            pct >= 75 -> PresensiTierSpec(
                word = "EXCELLENT",
                primaryColor = Color.parseColor("#18B47E"),
                deepColor = Color.parseColor("#059669"),
                lightColor = Color.parseColor("#34D399"),
                shimmerColor = Color.parseColor("#A7F3D0"),
                boltGlowStart = Color.parseColor(if (isDark) "#A7F3D0" else "#6EE7B7"),
                boltStartColor = Color.parseColor(if (isDark) "#34D399" else "#18B47E"),
                boltMidColor = Color.parseColor(if (isDark) "#10B981" else "#059669"),
                boltEndColor = Color.parseColor(if (isDark) "#059669" else "#065F46"),
                pctTextColor = Color.parseColor(if (isDark) "#34D399" else "#047857"),
                eyebrowColor = Color.parseColor(if (isDark) "#94A3B8" else "#64748B"),
            )
            pct >= 50 -> PresensiTierSpec(
                word = "WARNING",
                primaryColor = Color.parseColor("#F59E0B"),
                deepColor = Color.parseColor("#D97706"),
                lightColor = Color.parseColor("#FCD34D"),
                shimmerColor = Color.parseColor("#FDE68A"),
                boltGlowStart = Color.parseColor(if (isDark) "#FEF3C7" else "#FDE68A"),
                boltStartColor = Color.parseColor(if (isDark) "#FDE68A" else "#FBBF24"),
                boltMidColor = Color.parseColor(if (isDark) "#FBBF24" else "#F59E0B"),
                boltEndColor = Color.parseColor(if (isDark) "#D97706" else "#B45309"),
                pctTextColor = Color.parseColor(if (isDark) "#FBBF24" else "#B45309"),
                eyebrowColor = Color.parseColor(if (isDark) "#FBBF24" else "#B45309"),
            )
            pct >= 1 -> PresensiTierSpec(
                word = "POOR",
                primaryColor = Color.parseColor("#EF4444"),
                deepColor = Color.parseColor("#DC2626"),
                lightColor = Color.parseColor("#F87171"),
                shimmerColor = Color.parseColor("#FECACA"),
                boltGlowStart = Color.parseColor(if (isDark) "#FECACA" else "#FCA5A5"),
                boltStartColor = Color.parseColor(if (isDark) "#FCA5A5" else "#EF4444"),
                boltMidColor = Color.parseColor(if (isDark) "#F87171" else "#DC2626"),
                boltEndColor = Color.parseColor(if (isDark) "#DC2626" else "#991B1B"),
                pctTextColor = Color.parseColor(if (isDark) "#F87171" else "#DC2626"),
                eyebrowColor = Color.parseColor(if (isDark) "#F87171" else "#DC2626"),
            )
            else -> PresensiTierSpec(
                word = "CRITICAL",
                primaryColor = Color.parseColor("#EF4444"),
                deepColor = Color.parseColor("#DC2626"),
                lightColor = Color.parseColor("#F87171"),
                shimmerColor = Color.parseColor("#FECACA"),
                boltGlowStart = Color.parseColor(if (isDark) "#FECACA" else "#FCA5A5"),
                boltStartColor = Color.parseColor(if (isDark) "#FCA5A5" else "#EF4444"),
                boltMidColor = Color.parseColor(if (isDark) "#F87171" else "#DC2626"),
                boltEndColor = Color.parseColor(if (isDark) "#DC2626" else "#991B1B"),
                pctTextColor = Color.parseColor(if (isDark) "#F87171" else "#DC2626"),
                eyebrowColor = Color.parseColor(if (isDark) "#F87171" else "#DC2626"),
            )
        }
    }

    private fun resolveSummarySquareSideDp(context: Context, appWidgetId: Int): Float {
        if (appWidgetId <= 0) return 164f
        return try {
            val mgr = AppWidgetManager.getInstance(context)
            val opts = mgr.getAppWidgetOptions(appWidgetId)
            val isLand = context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                @Suppress("DEPRECATION")
                val sizes = opts.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
                if (!sizes.isNullOrEmpty()) {
                    val chosen = if (sizes.size == 1) {
                        sizes[0]
                    } else if (isLand) {
                        sizes.maxByOrNull { it.width } ?: sizes[0]
                    } else {
                        sizes.minByOrNull { it.width } ?: sizes[0]
                    }
                    if (chosen.width > 0f && chosen.height > 0f) {
                        return minOf(chosen.width, chosen.height).coerceIn(132f, 340f)
                    }
                }
            }
            val minW = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0).toFloat()
            val maxH = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0).toFloat()
            val maxW = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 0).toFloat()
            val minH = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0).toFloat()
            val w = if (isLand && maxW > 0f) maxW else minW
            val h = if (isLand && minH > 0f) minH else if (maxH > 0f) maxH else minH
            if (w > 0f && h > 0f) minOf(w, h).coerceIn(132f, 340f) else 164f
        } catch (_: Throwable) {
            164f
        }
    }

    private fun buildSummaryViews(
        context: Context,
        appWidgetId: Int,
        snap: WidgetSnapshot?,
        p: WidgetPalette,
        isSyncing: Boolean,
    ): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_summary)
        val isEn = snap?.isEn == true
        val ready = snap != null && snap.termsAccepted && snap.isLoggedIn
        val sideDp = resolveSummarySquareSideDp(context, appWidgetId)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            v.setViewLayoutWidth(R.id.summary_card_box, sideDp, TypedValue.COMPLEX_UNIT_DIP)
            v.setViewLayoutHeight(R.id.summary_card_box, sideDp, TypedValue.COMPLEX_UNIT_DIP)
        }

        val headerTitle = if (isEn) "ATTENDANCE" else "PRESENSI"
        applyHeader(
            context = context,
            v = v,
            p = p,
            title = headerTitle,
            isLoggedIn = ready,
            isSyncing = isSyncing,
            refreshRequestCode = 9301,
            brandClickAction = openAppIntent(context, 9300, if (ready) "open_attendance" else "open_home"),
            countText = null,
            cardBgOverrideRes = p.summaryCardBgRes,
            iconSizePx = 96,
            bgTargetId = R.id.summary_card_box,
            headerHeightDp = 15f,
            headerTextRatio = 0.75f,
            headerMaxWidthDp = (sideDp - 90f).coerceAtLeast(64f),
        )

        if (!ready) {
            v.setViewVisibility(R.id.summary_orbital_bg, View.GONE)
            v.setViewVisibility(R.id.summary_hero, View.GONE)
            v.setViewVisibility(R.id.summary_empty_view, View.VISIBLE)
            v.setInt(R.id.summary_empty_view, "setBackgroundResource", p.emptyCardBgRes)
            v.setInt(R.id.summary_empty_icon, "setColorFilter", p.accentBlue)
            v.setTextColor(R.id.summary_empty_text, p.textPrimary)
            v.setTextViewText(
                R.id.summary_empty_text,
                if (snap == null) {
                    if (isEn) "Open SPADA to sync" else "Buka untuk sync"
                } else {
                    if (isEn) "Sign in SPADA" else "Masuk SPADA"
                },
            )
            v.setTextColor(R.id.summary_empty_cta, p.accentBlue)
            v.setTextViewText(
                R.id.summary_empty_cta,
                if (isEn) "Open App" else "Buka Aplikasi",
            )
            v.setOnClickPendingIntent(
                R.id.summary_empty_view,
                openAppIntent(context, 9302, "open_home"),
            )
            return v
        }

        v.setViewVisibility(R.id.summary_empty_view, View.GONE)
        v.setViewVisibility(R.id.summary_hero, View.VISIBLE)
        v.setViewVisibility(R.id.summary_orbital_bg, View.VISIBLE)

        val totalElapsed = snap!!.totalElapsedSessions.coerceAtLeast(0)
        val present = snap.presentSessions.coerceAtLeast(0)
        val pct = if (totalElapsed <= 0 || present <= 0) 0 else snap.attendancePercent.coerceIn(0, 100)
        val tier = resolvePresensiTier(pct, p.isDark)
        val tallyText = if (totalElapsed > 0) {
            if (isEn) "$present/$totalElapsed present" else "$present/$totalElapsed hadir"
        } else {
            if (isEn) "No sessions yet" else "Belum ada sesi"
        }

        val orbitalHeroBmp = getOrBuildPresensiOrbitalHeroBitmap(
            context = context,
            pct = pct,
            tallyText = tallyText,
            tier = tier,
            p = p,
        )
        v.setImageViewBitmap(R.id.summary_orbital_bg, orbitalHeroBmp)
        v.setContentDescription(R.id.summary_hero, "$headerTitle ${tier.word} $pct% ($tallyText)")
        v.setOnClickPendingIntent(
            R.id.summary_hero,
            openAppIntent(context, 9303, "open_attendance"),
        )
        return v
    }

    // -------------------------------------------------------------------------
    // Canvas Bitmap Generators (Cached)
    // -------------------------------------------------------------------------

    private fun getCachedFont(context: Context, fontRes: Int, fallbackBold: Boolean): Typeface {
        typefaceCache[fontRes]?.let { return it }
        val loaded = try {
            ResourcesCompat.getFont(context, fontRes)
        } catch (_: Throwable) {
            null
        }
        val resolved = loaded ?: Typeface.create(
            Typeface.SANS_SERIF,
            if (fallbackBold) Typeface.BOLD else Typeface.NORMAL,
        )
        typefaceCache[fontRes] = resolved
        return resolved
    }

    internal fun getOrBuildLemonMilkHeaderBitmap(
        context: Context,
        title: String,
        color: Int,
        heightDp: Float,
        textRatio: Float,
        maxWidthDp: Float,
    ): Bitmap {
        val density = 2.5f
        val hPx = (heightDp * density).toInt().coerceAtLeast(22)
        val maxWPx = (maxWidthDp * density).toInt().coerceAtLeast(hPx)
        val key = "lm_${title}_${color}_${hPx}_${maxWPx}_${(textRatio * 100).toInt()}"
        bitmapCache.get(key)?.let { return it }

        val tf = getCachedFont(context, R.font.lemon_milk_medium, fallbackBold = true)
        var textPx = hPx * textRatio
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = tf
            this.color = color
            letterSpacing = 0.04f
            textSize = textPx
        }
        val textW = paint.measureText(title)
        val availW = (maxWPx - 6f).coerceAtLeast(20f)
        if (textW > availW) {
            textPx *= availW / textW
            paint.textSize = textPx
        }
        val finalW = (paint.measureText(title) + 6f).toInt().coerceIn(hPx, maxWPx)
        val bmp = Bitmap.createBitmap(finalW, hPx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val bounds = Rect()
        paint.getTextBounds(title, 0, title.length, bounds)
        val baseline = hPx / 2f - bounds.exactCenterY()
        canvas.drawText(title, 1f, baseline, paint)

        bitmapCache.put(key, bmp)
        return bmp
    }

    private fun getOrBuildPresensiOrbitalHeroBitmap(
        context: Context,
        pct: Int,
        tallyText: String,
        tier: PresensiTierSpec,
        p: WidgetPalette,
    ): Bitmap {
        // Square 440x440 matches 1:1 preview geometry while keeping uncompressed Binder IPC (~774 KB) well under 1 MB.
        val size = 440
        val bmpW = size
        val bmpH = size
        val key = "orb9_${p.isDark}_${pct}_${tallyText}_${tier.primaryColor}_${p.textPrimary}_$size"
        bitmapCache.get(key)?.let { return it }

        val bmp = Bitmap.createBitmap(bmpW, bmpH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val ref = size.toFloat()

        // Centered slightly past bottom-right corner; circles remain mathematically circular regardless of slot ratio.
        val cx = bmpW + ref * 0.02f
        val cy = bmpH - ref * 0.075f
        val rInner = ref * 0.406f
        val rDash = ref * 0.455f
        val rOuter = ref * 0.560f
        val strokeOuter = ref * 0.044f

        // 1A. Wide diagonal atmospheric fog spreading cleanly toward top-left
        val wideFogCx = bmpW - ref * 0.13f
        val wideFogCy = bmpH - ref * 0.19f
        val wideFogR = ref * 0.79f
        val wideFogPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = RadialGradient(
                wideFogCx,
                wideFogCy,
                wideFogR,
                intArrayOf(
                    withAlpha(tier.primaryColor, if (p.isDark) 42 else 36),
                    withAlpha(tier.primaryColor, if (p.isDark) 34 else 29),
                    withAlpha(tier.lightColor, if (p.isDark) 20 else 18),
                    withAlpha(tier.lightColor, if (p.isDark) 9 else 8),
                    withAlpha(tier.lightColor, if (p.isDark) 2 else 2),
                    Color.TRANSPARENT,
                ),
                floatArrayOf(0f, 0.28f, 0.50f, 0.72f, 0.88f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawCircle(wideFogCx, wideFogCy, wideFogR, wideFogPaint)

        // 1B. Soft arc-trail bloom diffusing gently around upper-left arc
        val arcBloomCx = bmpW - ref * 0.38f
        val arcBloomCy = bmpH - ref * 0.33f
        val arcBloomR = ref * 0.42f
        val arcBloomPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = RadialGradient(
                arcBloomCx,
                arcBloomCy,
                arcBloomR,
                intArrayOf(
                    withAlpha(tier.lightColor, if (p.isDark) 26 else 22),
                    withAlpha(tier.primaryColor, if (p.isDark) 10 else 9),
                    Color.TRANSPARENT,
                ),
                floatArrayOf(0f, 0.55f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawCircle(arcBloomCx, arcBloomCy, arcBloomR, arcBloomPaint)

        // 2. Sweeping rounded orbital track (175 deg bottom -> 269 deg right, empty cleanly when 0%)
        val arcRect = RectF(cx - rOuter, cy - rOuter, cx + rOuter, cy + rOuter)
        val startAngle = 175f
        val maxSweep = 94f
        val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = strokeOuter
            strokeCap = Paint.Cap.ROUND
            color = if (pct == 0) {
                withAlpha(p.orbitalTrackOuter, if (p.isDark) 235 else 210)
            } else {
                withAlpha(p.orbitalTrackOuter, if (p.isDark) 145 else 110)
            }
        }
        canvas.drawArc(arcRect, startAngle, maxSweep, false, trackPaint)

        // 3. Outer colored progress arc (0% = empty track; 95% fills cleanly upward-right)
        if (pct > 0) {
            val sweep = ((pct / 100f) * maxSweep).coerceIn(5f, maxSweep)
            val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = strokeOuter
                strokeCap = Paint.Cap.ROUND
                shader = LinearGradient(
                    cx - rOuter,
                    cy,
                    cx,
                    cy - rOuter,
                    intArrayOf(tier.deepColor, tier.primaryColor, tier.lightColor),
                    floatArrayOf(0f, 0.55f, 1f),
                    Shader.TileMode.CLAMP,
                )
            }
            canvas.drawArc(arcRect, startAngle, sweep, false, arcPaint)
        }

        // 4. Middle dashed ring (smooth quarter-arc alignment matching outer arc)
        val dashPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = ref * 0.0046f
            strokeCap = Paint.Cap.ROUND
            pathEffect = DashPathEffect(floatArrayOf(ref * 0.011f, ref * 0.023f), 0f)
            color = p.orbitalTrackDash
        }
        canvas.drawCircle(cx, cy, rDash, dashPaint)

        // 5. Inner continuous hairline ring (completely hollow so atmospheric fog flows seamlessly inside & out)
        val innerLinePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = ref * 0.0024f
            color = withAlpha(tier.primaryColor, if (p.isDark) 74 else 58)
        }
        canvas.drawCircle(cx, cy, rInner, innerLinePaint)

        // 6. TOPMOST Z-INDEX: Sculpted 3D Coolicons Blunt Zap (0 outline)
        val boltX = bmpW - ref * 0.188f
        val boltY = bmpH - ref * 0.220f
        val haloR = ref * 0.114f
        val spotlightPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = RadialGradient(
                boltX,
                boltY,
                haloR,
                intArrayOf(
                    withAlpha(if (p.isDark) tier.shimmerColor else tier.lightColor, if (p.isDark) 52 else 18),
                    withAlpha(tier.lightColor, if (p.isDark) 18 else 6),
                    Color.TRANSPARENT,
                ),
                floatArrayOf(0f, 0.48f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawCircle(boltX, boltY, haloR, spotlightPaint)

        val boltPath = buildCooliconsBluntZapPath(cx = boltX, cy = boltY, targetSize = ref * 0.158f)
        val boltShadowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = withAlpha(tier.boltEndColor, if (p.isDark) 82 else 66)
        }
        canvas.save()
        canvas.translate(ref * 0.0028f, ref * 0.0070f)
        canvas.drawPath(boltPath, boltShadowPaint)
        canvas.restore()

        val boltBasePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            shader = LinearGradient(
                boltX - ref * 0.052f,
                boltY - ref * 0.068f,
                boltX + ref * 0.052f,
                boltY + ref * 0.068f,
                intArrayOf(tier.boltGlowStart, tier.boltStartColor, tier.boltMidColor, tier.boltEndColor),
                floatArrayOf(0f, 0.28f, 0.68f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawPath(boltPath, boltBasePaint)

        canvas.save()
        canvas.clipPath(boltPath)
        val boltSheenPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            shader = RadialGradient(
                boltX - ref * 0.024f,
                boltY - ref * 0.036f,
                ref * 0.048f,
                intArrayOf(
                    withAlpha(Color.WHITE, if (p.isDark) 105 else 92),
                    withAlpha(tier.boltGlowStart, 36),
                    Color.TRANSPARENT,
                ),
                floatArrayOf(0f, 0.55f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawPath(boltPath, boltSheenPaint)

        val innerBevelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = ref * 0.006f
            shader = LinearGradient(
                boltX - ref * 0.052f,
                boltY - ref * 0.068f,
                boltX + ref * 0.015f,
                boltY + ref * 0.020f,
                intArrayOf(
                    withAlpha(Color.WHITE, if (p.isDark) 125 else 110),
                    Color.TRANSPARENT,
                ),
                floatArrayOf(0f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawPath(boltPath, innerBevelPaint)
        canvas.restore()

        // 7. Hero typography anchored cleanly below fixed XML header
        val tfBold = getCachedFont(context, R.font.plus_jakarta_sans_bold, fallbackBold = true)
        val tfExtraBold = getCachedFont(context, R.font.plus_jakarta_sans_extrabold, fallbackBold = true)
        val tfSemiBold = getCachedFont(context, R.font.plus_jakarta_sans_semibold, fallbackBold = false)

        val heroX = ref * 0.107f
        val maxHeroW = (bmpW - rOuter * 0.72f - heroX).coerceAtLeast(ref * 0.39f)
        val maxTallyW = (bmpW - rOuter * 0.78f - heroX).coerceAtLeast(ref * 0.34f)

        val eyebrowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = tfBold
            color = tier.eyebrowColor
            textSize = ref * 0.068f
            letterSpacing = 0.08f
        }
        val eyebrowTopY = bmpH * 0.352f
        val eyebrowBaseline = eyebrowTopY - eyebrowPaint.fontMetrics.ascent * 0.88f
        canvas.drawText(tier.word, heroX, eyebrowBaseline, eyebrowPaint)

        val numStr = pct.toString()
        val numSizeBase = if (pct >= 100) ref * 0.182f else ref * 0.222f
        val numPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = tfExtraBold
            color = p.textPrimary
            textSize = numSizeBase
            fontFeatureSettings = "tnum"
        }
        val pctPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = tfExtraBold
            color = tier.pctTextColor
            textSize = numSizeBase * 0.50f
            textSkewX = -0.20f
        }
        val totalPctW = numPaint.measureText(numStr) + ref * 0.012f + pctPaint.measureText("%")
        if (totalPctW > maxHeroW) {
            val scale = maxHeroW / totalPctW
            numPaint.textSize *= scale
            pctPaint.textSize *= scale
        }
        val numBaseline = eyebrowBaseline + ref * 0.030f - numPaint.fontMetrics.ascent * 0.82f
        canvas.drawText(numStr, heroX - ref * 0.006f, numBaseline, numPaint)

        val symX = (heroX - ref * 0.006f) + numPaint.measureText(numStr) + ref * 0.014f
        val symBaseline = numBaseline - ref * 0.012f
        canvas.drawText("%", symX, symBaseline, pctPaint)

        val tallyPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = tfSemiBold
            color = p.textSecondary
            textSize = ref * 0.049f
            fontFeatureSettings = "tnum"
        }
        val tallyW = tallyPaint.measureText(tallyText)
        if (tallyW > maxTallyW) {
            tallyPaint.textSize *= maxTallyW / tallyW
        }
        val tallyBaseline = numBaseline + ref * 0.072f
        canvas.drawText(tallyText, heroX, tallyBaseline, tallyPaint)

        bitmapCache.put(key, bmp)
        return bmp
    }

    /**
     * Exact Coolicons `fill/round/zap.svg` contour scaled cleanly around (`cx`, `cy`).
     */
    private fun buildCooliconsBluntZapPath(cx: Float, cy: Float, targetSize: Float): Path {
        val s = targetSize / 24f
        val ox = cx - targetSize / 2f
        val oy = cy - targetSize / 2f
        fun px(x: Float) = ox + x * s
        fun py(y: Float) = oy + y * s

        return Path().apply {
            moveTo(px(11.722f), py(3.943f))
            cubicTo(px(12.172f), py(3.377f), px(12.93f), py(3.158f), px(13.612f), py(3.397f))
            cubicTo(px(14.293f), py(3.635f), px(14.75f), py(4.278f), px(14.75f), py(5f))
            lineTo(px(14.75f), py(8f))
            cubicTo(px(14.75f), py(8.265f), px(14.855f), py(8.52f), px(15.043f), py(8.707f))
            cubicTo(px(15.23f), py(8.895f), px(15.485f), py(9f), px(15.75f), py(9f))
            lineTo(px(17f), py(9f))
            cubicTo(px(17.754f), py(9f), px(18.442f), py(9.432f), px(18.77f), py(10.111f))
            cubicTo(px(19.097f), py(10.79f), px(19.007f), py(11.597f), px(18.538f), py(12.188f))
            lineTo(px(12.278f), py(20.057f))
            cubicTo(px(11.828f), py(20.622f), px(11.07f), py(20.842f), px(10.388f), py(20.603f))
            cubicTo(px(9.707f), py(20.365f), px(9.25f), py(19.722f), px(9.25f), py(19f))
            lineTo(px(9.25f), py(16f))
            cubicTo(px(9.25f), py(15.735f), px(9.145f), py(15.48f), px(8.957f), py(15.293f))
            cubicTo(px(8.77f), py(15.105f), px(8.515f), py(15f), px(8.25f), py(15f))
            lineTo(px(7f), py(15f))
            cubicTo(px(6.246f), py(15f), px(5.558f), py(14.568f), px(5.23f), py(13.889f))
            cubicTo(px(4.903f), py(13.21f), px(4.993f), py(12.403f), px(5.462f), py(11.812f))
            close()
        }
    }

    internal fun getOrBuildTimelineNodeBitmap(
        dotColor: Int,
        filled: Boolean,
        halo: Boolean,
        holeColor: Int,
    ): Bitmap {
        val key = "node_${dotColor}_${filled}_${halo}_${holeColor}"
        bitmapCache.get(key)?.let { return it }

        val size = 48
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val cx = size / 2f
        val cy = size / 2f

        if (halo) {
            val haloPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = RadialGradient(
                    cx,
                    cy,
                    22f,
                    intArrayOf(withAlpha(dotColor, 76), Color.TRANSPARENT),
                    null,
                    Shader.TileMode.CLAMP,
                )
            }
            canvas.drawCircle(cx, cy, 22f, haloPaint)
        }

        // Separation gap matching card surface so vertical rail cleanly breaks around node
        val gapPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = holeColor
        }
        canvas.drawCircle(cx, cy, 14f, gapPaint)

        if (filled) {
            val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.FILL
                color = dotColor
            }
            canvas.drawCircle(cx, cy, 9.5f, fillPaint)
        } else {
            val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = 5f
                color = dotColor
            }
            canvas.drawCircle(cx, cy, 8.5f, ringPaint)
        }

        bitmapCache.put(key, bmp)
        return bmp
    }

    internal fun getOrBuildDeadlineCornerBitmap(
        washPrimary: Int,
        washSecondary: Int,
        arcTint: Int,
        isDark: Boolean,
    ): Bitmap {
        val key = "dlcorner3_${washPrimary}_${washSecondary}_${arcTint}_${isDark}"
        bitmapCache.get(key)?.let { return it }

        val w = 300
        val h = 100
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)

        val cornerCenterX = w * 0.96f
        val cornerCenterY = h * 0.08f
        val primaryRadius = w * 0.44f
        val primaryPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = RadialGradient(
                cornerCenterX,
                cornerCenterY,
                primaryRadius,
                intArrayOf(
                    withAlpha(washPrimary, if (isDark) 235 else 184),
                    withAlpha(washPrimary, if (isDark) 117 else 76),
                    Color.TRANSPARENT,
                ),
                floatArrayOf(0f, 0.52f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawCircle(cornerCenterX, cornerCenterY, primaryRadius, primaryPaint)

        val secondaryCenterX = w * 0.80f
        val secondaryCenterY = h * 0.02f
        val secondaryRadius = w * 0.34f
        val secondaryPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = RadialGradient(
                secondaryCenterX,
                secondaryCenterY,
                secondaryRadius,
                intArrayOf(
                    withAlpha(washSecondary, if (isDark) 158 else 112),
                    Color.TRANSPARENT,
                ),
                floatArrayOf(0f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawCircle(secondaryCenterX, secondaryCenterY, secondaryRadius, secondaryPaint)

        val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 1.4f
            color = withAlpha(arcTint, if (isDark) 58 else 36)
        }
        val bx = w - 23f
        val by = 22f
        canvas.drawCircle(bx, by, 28f, arcPaint)
        arcPaint.strokeWidth = 1.2f
        arcPaint.color = withAlpha(arcTint, if (isDark) 32 else 20)
        canvas.drawCircle(bx, by, 48f, arcPaint)

        bitmapCache.put(key, bmp)
        return bmp
    }

    internal fun resolveCourseAccent(rawArgb: Int, isDark: Boolean): Int {
        if (!isDark) {
            return when (rawArgb) {
                0xFF9D50FF.toInt() -> Color.parseColor("#7E22CE")
                0xFFFF3B7F.toInt() -> Color.parseColor("#BE123C")
                0xFFFF7A00.toInt() -> Color.parseColor("#C2410C")
                0xFF0084FF.toInt() -> Color.parseColor("#0369A1")
                else -> rawArgb
            }
        }
        return when (rawArgb) {
            0xFF1464FF.toInt() -> Color.parseColor("#60A5FA")
            0xFF9D50FF.toInt() -> Color.parseColor("#C084FC")
            0xFFFF3B7F.toInt() -> Color.parseColor("#FB7185")
            0xFFFF7A00.toInt() -> Color.parseColor("#FB923C")
            0xFF0084FF.toInt() -> Color.parseColor("#38BDF8")
            else -> {
                val r = ((Color.red(rawArgb) * 0.65f) + (255f * 0.35f)).toInt().coerceIn(0, 255)
                val g = ((Color.green(rawArgb) * 0.65f) + (255f * 0.35f)).toInt().coerceIn(0, 255)
                val b = ((Color.blue(rawArgb) * 0.65f) + (255f * 0.35f)).toInt().coerceIn(0, 255)
                Color.rgb(r, g, b)
            }
        }
    }

    internal fun isSameLocalDay(aMs: Long, bMs: Long): Boolean {
        val c1 = java.util.Calendar.getInstance().apply { timeInMillis = aMs }
        val c2 = java.util.Calendar.getInstance().apply { timeInMillis = bMs }
        return c1.get(java.util.Calendar.YEAR) == c2.get(java.util.Calendar.YEAR) &&
            c1.get(java.util.Calendar.DAY_OF_YEAR) == c2.get(java.util.Calendar.DAY_OF_YEAR)
    }

    internal fun withAlpha(color: Int, alpha: Int): Int {
        return Color.argb(alpha.coerceIn(0, 255), Color.red(color), Color.green(color), Color.blue(color))
    }

    internal fun cleanCourseName(raw: String): String {
        return raw.replace(Regex("\\s*\\(20\\d{3}\\)\\s*$"), "").trim().ifEmpty { raw }
    }

    internal fun formatDeadlineTimeOnly(dueAtMs: Long?, nowMs: Long, isEn: Boolean): String {
        if (dueAtMs == null || dueAtMs <= 0L) {
            return if (isEn) "Active in SPADA" else "Aktif di SPADA"
        }
        val formatted = formatDateShort(dueAtMs, isEn)
        if (dueAtMs < nowMs) {
            return if (isEn) "Overdue · $formatted" else "Terlewat · $formatted"
        }
        return formatted
    }

    internal fun formatDateShort(ms: Long, isEn: Boolean): String {
        val locale = if (isEn) Locale.ENGLISH else Locale("id", "ID")
        val dayMonth = SimpleDateFormat("d MMM", locale).format(Date(ms))
        val hm = SimpleDateFormat("HH:mm", Locale.US).format(Date(ms))
        return "$dayMonth · $hm"
    }

    internal fun formatMinute(minOfDay: Int): String {
        val m = minOfDay.coerceIn(0, 1439)
        return String.format(Locale.US, "%02d:%02d", m / 60, m % 60)
    }

    private fun weekdayName(iso: Int, isEn: Boolean): String {
        return if (isEn) {
            when (iso) {
                1 -> "Monday"
                2 -> "Tuesday"
                3 -> "Wednesday"
                4 -> "Thursday"
                5 -> "Friday"
                6 -> "Saturday"
                else -> "Sunday"
            }
        } else {
            when (iso) {
                1 -> "Senin"
                2 -> "Selasa"
                3 -> "Rabu"
                4 -> "Kamis"
                5 -> "Jumat"
                6 -> "Sabtu"
                else -> "Minggu"
            }
        }
    }
}
