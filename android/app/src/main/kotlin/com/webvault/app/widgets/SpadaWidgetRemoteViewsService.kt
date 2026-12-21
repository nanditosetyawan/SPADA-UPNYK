package com.webvault.app.widgets

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import com.webvault.app.R

class DeadlineRemoteViewsService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        DeadlineRemoteViewsFactory(applicationContext)
}

class ScheduleRemoteViewsService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        ScheduleRemoteViewsFactory(applicationContext)
}

private class DeadlineRemoteViewsFactory(
    private val context: Context,
) : RemoteViewsService.RemoteViewsFactory {
    private val lock = Any()
    private var items: List<WidgetDeadlineItem> = emptyList()
    private var isEn: Boolean = false
    private var palette: WidgetPalette = SpadaWidgetRenderer.palette(false)

    override fun onCreate() {
        onDataSetChanged()
    }

    override fun onDataSetChanged() {
        val snap = SpadaWidgetStore.loadSnapshot(context)
        val isDark = SpadaWidgetStore.isDarkMode(context)
        val ready = snap != null && snap.termsAccepted && snap.isLoggedIn
        synchronized(lock) {
            palette = SpadaWidgetRenderer.palette(isDark)
            isEn = snap?.isEn == true
            items = if (ready) snap!!.deadlines else emptyList()
        }
    }

    override fun onDestroy() {
        synchronized(lock) {
            items = emptyList()
        }
    }

    override fun getCount(): Int = synchronized(lock) { items.size }

    override fun getViewAt(position: Int): RemoteViews {
        val localItem: WidgetDeadlineItem
        val p: WidgetPalette
        val en: Boolean
        synchronized(lock) {
            p = palette
            en = isEn
            if (position < 0 || position >= items.size) {
                return buildLoadingRow(p)
            }
            localItem = items[position]
        }

        val nowMs = System.currentTimeMillis()
        val dueAt = localItem.dueAtMs
        val diffHours = if (dueAt != null && dueAt > 0L) (dueAt - nowMs) / 3_600_000L else Long.MAX_VALUE
        val isUrgent = dueAt != null && dueAt > nowMs && (dueAt - nowMs) <= 5L * 3_600_000L
        val isWarm = !isUrgent && dueAt != null && dueAt > 0L && (dueAt <= nowMs || diffHours < 48L)

        val cardBgRes: Int
        val accentColor: Int
        val iconColor: Int
        val washPrimary: Int
        val washSecondary: Int
        val showCornerWarning: Boolean
        when {
            isUrgent -> {
                cardBgRes = p.dlCardUrgentBgRes
                accentColor = p.urgentFg
                iconColor = p.urgentFg
                washPrimary = p.dlWashUrgent
                washSecondary = p.dlWashWarm
                showCornerWarning = true
            }
            isWarm -> {
                cardBgRes = p.dlCardWarmBgRes
                accentColor = p.warningFg
                iconColor = p.warningIconFg
                washPrimary = p.dlWashWarm
                washSecondary = p.dlWashUrgent
                showCornerWarning = true
            }
            else -> {
                cardBgRes = p.dlCardInfoBgRes
                accentColor = p.infoFg
                iconColor = p.infoFg
                washPrimary = p.dlWashInfo
                washSecondary = p.dlWashWarm
                showCornerWarning = false
            }
        }

        val row = RemoteViews(context.packageName, R.layout.widget_deadline_item)
        row.setInt(R.id.deadline_item_root, "setBackgroundResource", cardBgRes)
        row.setImageViewBitmap(
            R.id.deadline_item_corner_wash,
            SpadaWidgetRenderer.getOrBuildDeadlineCornerBitmap(
                washPrimary = washPrimary,
                washSecondary = washSecondary,
                arcTint = iconColor,
                isDark = p.isDark,
            ),
        )
        row.setViewVisibility(
            R.id.deadline_item_corner_icon,
            if (showCornerWarning) View.VISIBLE else View.GONE,
        )
        row.setInt(R.id.deadline_item_corner_icon, "setColorFilter", iconColor)

        row.setInt(R.id.deadline_item_bar, "setColorFilter", iconColor)
        row.setInt(R.id.deadline_item_clock, "setColorFilter", iconColor)
        row.setTextColor(R.id.deadline_item_time, accentColor)
        row.setTextViewText(
            R.id.deadline_item_time,
            SpadaWidgetRenderer.formatDeadlineTimeOnly(dueAt, nowMs, en),
        )

        row.setTextColor(R.id.deadline_item_title, p.textPrimary)
        row.setTextViewText(R.id.deadline_item_title, localItem.title)

        row.setTextColor(R.id.deadline_item_course, p.textSecondary)
        row.setTextViewText(
            R.id.deadline_item_course,
            SpadaWidgetRenderer.cleanCourseName(localItem.courseName),
        )

        val fillIn = Intent().apply {
            putExtra(
                SpadaWidgetStore.EXTRA_ACTION,
                if (localItem.courseId.isNotBlank()) "open_course" else "open_deadlines",
            )
            if (localItem.courseId.isNotBlank()) {
                putExtra(SpadaWidgetStore.EXTRA_COURSE_ID, localItem.courseId)
            }
        }
        row.setOnClickFillInIntent(R.id.deadline_item_root, fillIn)
        return row
    }

    override fun getLoadingView(): RemoteViews {
        val (p, en) = synchronized(lock) { palette to isEn }
        return buildLoadingRow(p, en)
    }

    private fun buildLoadingRow(p: WidgetPalette, en: Boolean = false): RemoteViews {
        return RemoteViews(context.packageName, R.layout.widget_deadline_loading).apply {
            setInt(R.id.deadline_loading_root, "setBackgroundResource", p.dlCardInfoBgRes)
            setTextColor(R.id.deadline_loading_text, p.textSecondary)
            setTextViewText(R.id.deadline_loading_text, if (en) "Loading..." else "Memuat...")
        }
    }

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = false
}

private class ScheduleRemoteViewsFactory(
    private val context: Context,
) : RemoteViewsService.RemoteViewsFactory {
    private val lock = Any()
    private var rows: List<ScheduleRowModel> = emptyList()
    private var isEn: Boolean = false
    private var palette: WidgetPalette = SpadaWidgetRenderer.palette(false)

    override fun onCreate() {
        onDataSetChanged()
    }

    override fun onDataSetChanged() {
        val snap = SpadaWidgetStore.loadSnapshot(context)
        val isDark = SpadaWidgetStore.isDarkMode(context)
        val ready = snap != null && snap.termsAccepted && snap.isLoggedIn
        synchronized(lock) {
            palette = SpadaWidgetRenderer.palette(isDark)
            isEn = snap?.isEn == true
            rows = if (ready) SpadaWidgetRenderer.buildTodayScheduleRows(snap!!) else emptyList()
        }
    }

    override fun onDestroy() {
        synchronized(lock) {
            rows = emptyList()
        }
    }

    // Include 1 trailing transparent spacer footer when >= 2 rows so auto-scroll can push even the last active row cleanly to the top.
    override fun getCount(): Int = synchronized(lock) {
        if (rows.size >= 2) rows.size + 1 else rows.size
    }

    override fun getViewTypeCount(): Int = 2

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = false

    override fun getViewAt(position: Int): RemoteViews {
        val model: ScheduleRowModel
        val p: WidgetPalette
        val en: Boolean
        val isSpacer: Boolean
        synchronized(lock) {
            p = palette
            en = isEn
            isSpacer = rows.size >= 2 && position == rows.size
            if (isSpacer) {
                return RemoteViews(context.packageName, R.layout.widget_schedule_spacer).apply {
                    setOnClickFillInIntent(R.id.schedule_spacer_root, Intent())
                }
            }
            if (position < 0 || position >= rows.size) {
                return buildLoadingRow(p)
            }
            model = rows[position]
        }

        val item = model.item
        val row = RemoteViews(context.packageName, R.layout.widget_schedule_item)
        // Strictly keep row background transparent (no full-card highlight flood)
        row.setInt(R.id.schedule_item_root, "setBackgroundColor", Color.TRANSPARENT)

        val courseAccent = SpadaWidgetRenderer.resolveCourseAccent(item.accentArgb, p.isDark)
        val activeColor = when {
            model.isLit && model.isOpen -> p.successFg
            model.isLit -> courseAccent
            model.isPast || model.isDoneToday -> p.textMuted
            else -> courseAccent
        }

        val railTopColor = when {
            model.isLit -> SpadaWidgetRenderer.withAlpha(activeColor, if (p.isDark) 155 else 130)
            else -> p.railNeutral
        }
        val railBottomColor = when {
            model.isLit -> SpadaWidgetRenderer.withAlpha(activeColor, if (p.isDark) 125 else 100)
            else -> p.railNeutral
        }

        row.setViewVisibility(R.id.schedule_rail_top, if (model.isFirst) View.INVISIBLE else View.VISIBLE)
        row.setInt(R.id.schedule_rail_top, "setBackgroundColor", railTopColor)
        row.setViewVisibility(R.id.schedule_rail_bottom, if (model.isLast) View.INVISIBLE else View.VISIBLE)
        row.setInt(R.id.schedule_rail_bottom, "setBackgroundColor", railBottomColor)

        val nodeFilled = model.isLit
        val nodeHalo = model.isLit
        val nodeBmp = SpadaWidgetRenderer.getOrBuildTimelineNodeBitmap(
            dotColor = activeColor,
            filled = nodeFilled,
            halo = nodeHalo,
            holeColor = p.cardSurfaceColor,
        )
        row.setImageViewBitmap(R.id.schedule_item_node, nodeBmp)

        val startTimeColor = when {
            model.isLit && model.isOpen -> p.successFg
            model.isLit -> courseAccent
            model.isPast || model.isDoneToday -> p.textMuted
            else -> p.textPrimary
        }
        row.setTextColor(R.id.schedule_item_time_start, startTimeColor)
        row.setTextViewText(R.id.schedule_item_time_start, SpadaWidgetRenderer.formatMinute(item.startMinute))

        row.setTextColor(R.id.schedule_item_time_end, p.textMuted)
        row.setTextViewText(R.id.schedule_item_time_end, SpadaWidgetRenderer.formatMinute(item.endMinute))

        val titleColor = if (!model.isLit && (model.isPast || model.isDoneToday)) p.textSecondary else p.textPrimary
        row.setTextColor(R.id.schedule_item_title, titleColor)
        row.setTextViewText(
            R.id.schedule_item_title,
            SpadaWidgetRenderer.cleanCourseName(item.courseName),
        )

        val subText: String?
        val subColor: Int
        if (model.isLit) {
            when {
                model.isOpen -> {
                    subText = if (en) "Attendance open now" else "Presensi dibuka sekarang"
                    subColor = p.successFg
                }
                model.isDoneToday -> {
                    subText = if (en) "Attendance recorded" else "Kehadiran tercatat"
                    subColor = courseAccent
                }
                else -> {
                    subText = if (en) "Class in progress" else "Sedang berlangsung"
                    subColor = courseAccent
                }
            }
        } else {
            subText = null
            subColor = p.textSecondary
        }

        if (subText != null) {
            row.setViewVisibility(R.id.schedule_item_sub, View.VISIBLE)
            row.setTextColor(R.id.schedule_item_sub, subColor)
            row.setTextViewText(R.id.schedule_item_sub, subText)
        } else {
            row.setViewVisibility(R.id.schedule_item_sub, View.GONE)
        }

        // Right edge: show ONLY "Presensi" CTA button when open; zero "Hadir ✓" pill & zero ">" chevron.
        if (model.isOpen) {
            row.setViewVisibility(R.id.schedule_item_cta_open, View.VISIBLE)
            row.setInt(R.id.schedule_item_cta_open, "setBackgroundResource", p.ctaSuccessBgRes)
            row.setTextColor(R.id.schedule_item_cta_open, p.ctaSuccessFg)
            row.setTextViewText(R.id.schedule_item_cta_open, if (en) "Attend" else "Presensi")
        } else {
            row.setViewVisibility(R.id.schedule_item_cta_open, View.GONE)
        }

        val fillIn = Intent().apply {
            putExtra(
                SpadaWidgetStore.EXTRA_ACTION,
                if (item.courseId.isNotBlank()) "open_course" else "open_attendance",
            )
            if (item.courseId.isNotBlank()) {
                putExtra(SpadaWidgetStore.EXTRA_COURSE_ID, item.courseId)
            }
        }
        row.setOnClickFillInIntent(R.id.schedule_item_root, fillIn)
        return row
    }

    override fun getLoadingView(): RemoteViews {
        val (p, en) = synchronized(lock) { palette to isEn }
        return buildLoadingRow(p, en)
    }

    private fun buildLoadingRow(p: WidgetPalette, en: Boolean = false): RemoteViews {
        return RemoteViews(context.packageName, R.layout.widget_schedule_loading).apply {
            setInt(R.id.schedule_loading_root, "setBackgroundColor", Color.TRANSPARENT)
            setTextColor(R.id.schedule_loading_text, p.textSecondary)
            setTextViewText(R.id.schedule_loading_text, if (en) "Loading..." else "Memuat...")
        }
    }
}
