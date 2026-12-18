import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_tokens.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/spada_calendar_event.dart';
import '../../data/repositories/academic_repository.dart';
import '../../engine/moodle/academic_calendar_aggregator.dart';
import '../providers/academic_provider.dart';
import '../providers/spada_session_provider.dart';
import '../screens/course_detail_screen.dart';
import 'app_icon.dart';
import 'priority_deadline_card.dart';
import 'soft_bounce_refresh.dart';
import 'task_manual_done_button.dart';

/// Tampilan **Kalender Akademik** di dalam layar Deadline Prioritas.
/// Menggabungkan jadwal kuliah, sesi presensi, deadline tugas/kuis, serta
/// agenda bulanan SPADA dengan desain Soft-UI tenang dan terstruktur.
class AcademicCalendarView extends ConsumerStatefulWidget {
  const AcademicCalendarView({
    super.key,
    required this.site,
    required this.tasks,
    required this.nowMs,
    required this.onRefreshAll,
    required this.onOpenUrl,
    required this.onLongPressTask,
  });

  final SiteProfile site;
  final List<CourseTaskWithCourse> tasks;
  final int nowMs;
  final Future<void> Function() onRefreshAll;
  final Future<void> Function(String url, {String? courseId}) onOpenUrl;
  final void Function(CourseTaskWithCourse entry, Rect cardRect)
      onLongPressTask;

  @override
  ConsumerState<AcademicCalendarView> createState() =>
      _AcademicCalendarViewState();
}

class _AcademicCalendarViewState extends ConsumerState<AcademicCalendarView> {
  late DateTime _displayedMonth;
  late DateTime _selectedDate;

  @override
  void initState() {
    super.initState();
    final today = _dateOnly(DateTime.fromMillisecondsSinceEpoch(widget.nowMs));
    _displayedMonth = DateTime(today.year, today.month);
    _selectedDate = today;
  }

  Future<void> _handleRefresh() async {
    ref.invalidate(
      calendarMonthEventsProvider((
        site: widget.site,
        year: _displayedMonth.year,
        month: _displayedMonth.month,
      )),
    );
    await widget.onRefreshAll();
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  void _stepMonth(int delta) {
    final nextMonth = DateTime(
      _displayedMonth.year,
      _displayedMonth.month + delta,
    );
    final today = _dateOnly(DateTime.fromMillisecondsSinceEpoch(widget.nowMs));
    final nextSelected =
        (nextMonth.year == today.year && nextMonth.month == today.month)
            ? today
            : DateTime(nextMonth.year, nextMonth.month, 1);
    setState(() {
      _displayedMonth = nextMonth;
      _selectedDate = nextSelected;
    });
  }

  void _jumpToToday() {
    final today = _dateOnly(DateTime.fromMillisecondsSinceEpoch(widget.nowMs));
    setState(() {
      _displayedMonth = DateTime(today.year, today.month);
      _selectedDate = today;
    });
  }

  @override
  Widget build(BuildContext context) {
    final schedulesAsync = ref.watch(siteSchedulesProvider(widget.site.id));
    final sessionsAsync =
        ref.watch(siteAttendanceSessionsProvider(widget.site.id));
    final remoteAsync = ref.watch(
      calendarMonthEventsProvider((
        site: widget.site,
        year: _displayedMonth.year,
        month: _displayedMonth.month,
      )),
    );

    final schedules =
        schedulesAsync.asData?.value ?? const <AttendanceScheduleWithCourse>[];
    final sessions =
        sessionsAsync.asData?.value ?? const <AttendanceSessionWithCourse>[];
    final remoteResult = remoteAsync.asData?.value;
    final remoteEvents = (remoteResult != null && remoteResult.ok)
        ? remoteResult.events
        : const <SpadaCalendarEvent>[];

    final monthMap = AcademicCalendarAggregator.buildMonthMap(
      year: _displayedMonth.year,
      month: _displayedMonth.month,
      tasks: widget.tasks,
      schedules: schedules,
      attendanceSessions: sessions,
      spadaEvents: remoteEvents,
      nowMs: widget.nowMs,
    );

    final selectedDaySummary = monthMap[_selectedDate.day];
    final selectedEntries =
        selectedDaySummary?.entries ?? const <CalendarAgendaEntry>[];
    final today = _dateOnly(DateTime.fromMillisecondsSinceEpoch(widget.nowMs));
    final isCurrentMonth =
        _displayedMonth.year == today.year && _displayedMonth.month == today.month;

    final remoteFailed = remoteAsync.hasError ||
        (remoteResult != null && !remoteResult.ok);

    return SoftBounceRefreshScrollView(
      handoffToHeaderSpinner: true,
      onRefresh: _handleRefresh,
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.subPageBottomPadding(context),
      ),
      children: [
        _MonthlyGridCard(
          displayedMonth: _displayedMonth,
          selectedDate: _selectedDate,
          today: today,
          isCurrentMonth: isCurrentMonth,
          monthMap: monthMap,
          loadingRemote: remoteAsync.isLoading,
          remoteFailed: remoteFailed,
          authExpired: remoteResult?.authExpired ?? false,
          onPrevMonth: () => _stepMonth(-1),
          onNextMonth: () => _stepMonth(1),
          onJumpToday: _jumpToToday,
          onSelectDay: (day) => setState(() {
            _selectedDate = DateTime(
              _displayedMonth.year,
              _displayedMonth.month,
              day,
            );
          }),
          onRetryRemote: () => ref.invalidate(
            calendarMonthEventsProvider((
              site: widget.site,
              year: _displayedMonth.year,
              month: _displayedMonth.month,
            )),
          ),
        ),
        const SizedBox(height: 14),
        _AgendaSectionHeader(
          selectedDate: _selectedDate,
          today: today,
        ),
        const SizedBox(height: 8),
        if (selectedEntries.isEmpty)
          _EmptyDayAgendaCard(date: _selectedDate)
        else
          for (final entry in selectedEntries) _buildAgendaEntryWidget(entry),
      ],
    );
  }

  Widget _buildAgendaEntryWidget(CalendarAgendaEntry entry) {
    if (entry.kind == CalendarAgendaKind.deadlineTask &&
        entry.taskWithCourse != null) {
      final taskEntry = entry.taskWithCourse!;
      return PriorityDeadlineCard(
        key: ValueKey<String>('cal_task_card_${taskEntry.item.id}'),
        entry: taskEntry,
        nowMs: widget.nowMs,
        onTap: () => widget.onOpenUrl(
          taskEntry.item.itemUrl ?? taskEntry.course.viewUrl,
          courseId: taskEntry.course.id,
        ),
        onLongPress: canShowManualDoneToggle(taskEntry.item)
            ? (cardRect) => widget.onLongPressTask(taskEntry, cardRect)
            : null,
      );
    }

    if (entry.kind == CalendarAgendaKind.calendarEvent &&
        entry.remoteEvent != null &&
        entry.remoteEvent!.isTaskEvent) {
      return _CalendarTaskEventCard(
        entry: entry,
        onTap: () {
          final url = entry.targetUrl;
          if (url != null && url.isNotEmpty) {
            widget.onOpenUrl(url);
          }
        },
      );
    }

    return _CalendarScheduleCard(
      entry: entry,
      onTap: () async {
        if (entry.course != null &&
            entry.kind == CalendarAgendaKind.recurringSchedule) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => CourseDetailScreen(
                site: widget.site,
                courseId: entry.course!.id,
              ),
            ),
          );
          if (mounted) {
            ref.invalidate(siteSchedulesProvider(widget.site.id));
            ref.invalidate(siteAttendanceSessionsProvider(widget.site.id));
            ref.invalidate(
              siteTasksProvider((siteId: widget.site.id, currentOnly: true)),
            );
            ref.invalidate(calendarMonthEventsProvider);
          }
          return;
        }
        final url = entry.targetUrl;
        if (url != null && url.isNotEmpty) {
          await widget.onOpenUrl(url, courseId: entry.course?.id);
        }
      },
    );
  }
}

class _MonthlyGridCard extends StatelessWidget {
  const _MonthlyGridCard({
    required this.displayedMonth,
    required this.selectedDate,
    required this.today,
    required this.isCurrentMonth,
    required this.monthMap,
    required this.loadingRemote,
    required this.remoteFailed,
    required this.authExpired,
    required this.onPrevMonth,
    required this.onNextMonth,
    required this.onJumpToday,
    required this.onSelectDay,
    required this.onRetryRemote,
  });

  final DateTime displayedMonth;
  final DateTime selectedDate;
  final DateTime today;
  final bool isCurrentMonth;
  final Map<int, CalendarDaySummary> monthMap;
  final bool loadingRemote;
  final bool remoteFailed;
  final bool authExpired;
  final VoidCallback onPrevMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onJumpToday;
  final ValueChanged<int> onSelectDay;
  final VoidCallback onRetryRemote;

  static const List<String> _dayHeaders = <String>[
    'Sen',
    'Sel',
    'Rab',
    'Kam',
    'Jum',
    'Sab',
    'Min',
  ];

  @override
  Widget build(BuildContext context) {
    final firstWeekday =
        DateTime(displayedMonth.year, displayedMonth.month, 1).weekday;
    final leadingBlanks = firstWeekday - 1;
    final daysInMonth =
        DateTime(displayedMonth.year, displayedMonth.month + 1, 0).day;
    final totalCells = ((leadingBlanks + daysInMonth + 6) ~/ 7) * 7;
    final rowCount = totalCells ~/ 7;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(AppRadii.cardRound),
        border: Border.all(
          color: AppColors.portalBannerBorder,
          width: 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _MonthStepButton(
                  key: const ValueKey<String>('calendar_prev_month_btn'),
                  icon: AppIcons.back,
                  tooltip: 'Bulan sebelumnya',
                  onPressed: onPrevMonth,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AcademicCalendarAggregator.formatMonthYear(
                      displayedMonth.year,
                      displayedMonth.month,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.cardTitle.copyWith(fontSize: 16),
                  ),
                ),
                if (!isCurrentMonth || selectedDate != today)
                  TextButton(
                    key: const ValueKey<String>('calendar_today_btn'),
                    onPressed: onJumpToday,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 36),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      backgroundColor: AppColors.infoBg,
                      foregroundColor: AppColors.infoFg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                      textStyle: AppTextStyles.caption.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: const Text('Hari ini'),
                  ),
                const SizedBox(width: 6),
                _MonthStepButton(
                  key: const ValueKey<String>('calendar_next_month_btn'),
                  icon: AppIcons.chevronRight,
                  tooltip: 'Bulan berikutnya',
                  onPressed: onNextMonth,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                for (var i = 0; i < _dayHeaders.length; i++)
                  Expanded(
                    child: Center(
                      child: Text(
                        _dayHeaders[i],
                        style: AppTextStyles.caption.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: i >= 5
                              ? AppColors.textMuted
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            for (var r = 0; r < rowCount; r++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    for (var c = 0; c < 7; c++)
                      Expanded(
                        child: _buildCell(
                          cellIndex: r * 7 + c,
                          leadingBlanks: leadingBlanks,
                          daysInMonth: daysInMonth,
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.only(top: 10),
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: AppColors.dividerSoft, width: 1),
                ),
              ),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceEvenly,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: const [
                    _DotLegend(
                      color: AppColors.accentBlue,
                      label: 'Kuliah',
                    ),
                    _DotLegend(
                      color: AppColors.accentOrange,
                      label: 'Deadline',
                    ),
                    _DotLegend(
                      color: AppColors.deadlineSuccessIcon,
                      label: 'Selesai',
                    ),
                  ],
                ),
              ),
            ),
            if (loadingRemote || remoteFailed) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      loadingRemote
                          ? 'Memuat agenda SPADA bulan ini...'
                          : (authExpired
                              ? 'Sesi SPADA perlu disegarkan; menampilkan data lokal.'
                              : 'Menampilkan jadwal & deadline lokal (offline).'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption.copyWith(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  if (remoteFailed && !loadingRemote)
                    TextButton(
                      onPressed: onRetryRemote,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        textStyle: AppTextStyles.caption.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: const Text('Muat ulang'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCell({
    required int cellIndex,
    required int leadingBlanks,
    required int daysInMonth,
  }) {
    final dayNumber = cellIndex - leadingBlanks + 1;
    if (dayNumber < 1 || dayNumber > daysInMonth) {
      return const SizedBox(height: 44);
    }

    final summary = monthMap[dayNumber];
    final date = DateTime(displayedMonth.year, displayedMonth.month, dayNumber);
    final isToday = date == today;
    final isSelected = date == selectedDate;

    final dots = <Color>[
      if (summary?.hasClassOrAttendance == true) AppColors.accentBlue,
      if (summary?.hasPendingDeadline == true) AppColors.accentOrange,
      if (summary?.hasCompletedActivity == true) AppColors.deadlineSuccessIcon,
    ];

    final bgColor = isSelected
        ? AppColors.accentBlue
        : (isToday ? AppColors.infoBg : Colors.transparent);
    final textColor = isSelected
        ? Colors.white
        : (isToday ? AppColors.infoFg : AppColors.textPrimary);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey<String>('calendar_day_$dayNumber'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => onSelectDay(dayNumber),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$dayNumber',
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 13,
                      fontWeight: (isSelected || isToday)
                          ? FontWeight.w700
                          : FontWeight.w600,
                      color: textColor,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                SizedBox(
                  height: 5,
                  child: dots.isEmpty
                      ? null
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < dots.length; i++) ...[
                              if (i > 0) const SizedBox(width: 2.5),
                              Container(
                                width: 4.5,
                                height: 4.5,
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? Colors.white.withValues(alpha: 0.9)
                                      : dots[i],
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MonthStepButton extends StatelessWidget {
  const _MonthStepButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: AppSvgIcon(
                icon,
                size: 18,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DotLegend extends StatelessWidget {
  const _DotLegend({
    required this.color,
    required this.label,
  });

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: AppTextStyles.caption.copyWith(
            fontSize: 11.5,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _AgendaSectionHeader extends StatelessWidget {
  const _AgendaSectionHeader({
    required this.selectedDate,
    required this.today,
  });

  final DateTime selectedDate;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final label = selectedDate == today
        ? 'Hari ini · ${AcademicCalendarAggregator.formatFullDay(selectedDate)}'
        : AcademicCalendarAggregator.formatFullDay(selectedDate);
    return Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyles.sectionHeading.copyWith(fontSize: 15.5),
    );
  }
}

class _EmptyDayAgendaCard extends StatelessWidget {
  const _EmptyDayAgendaCard({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(AppRadii.cardRound),
        border: Border.all(color: AppColors.portalBannerBorder, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppColors.bgCanvas,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Center(
                child: AppSvgIcon(
                  AppIcons.attendance,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                'Tidak ada jadwal kuliah atau deadline pada tanggal ${date.day}.',
                style: AppTextStyles.body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CalendarScheduleCard extends StatelessWidget {
  const _CalendarScheduleCard({
    required this.entry,
    required this.onTap,
  });

  final CalendarAgendaEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accentColor = entry.isCompleted
        ? AppColors.deadlineSuccessIcon
        : (entry.isOpenNow
            ? AppColors.deadlineWarningIcon
            : AppColors.accentBlue);
    final normalizedTitle = entry.title.trim().toLowerCase();
    final showSubtitle = entry.title.trim().isNotEmpty &&
        normalizedTitle != 'jadwal kuliah' &&
        normalizedTitle != 'sesi presensi' &&
        normalizedTitle != entry.courseName.trim().toLowerCase();

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          side: const BorderSide(
            color: AppColors.portalBannerBorder,
            width: 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 3,
                  height: showSubtitle ? 42 : 34,
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.timeLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.sectionMetaTag.copyWith(
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (entry.statusLabel != null &&
                              entry.statusLabel!.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              entry.statusLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.caption.copyWith(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: accentColor,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        entry.courseName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.cardTitle.copyWith(fontSize: 14),
                      ),
                      if (showSubtitle) ...[
                        const SizedBox(height: 2),
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const AppSvgIcon(
                  AppIcons.chevronRight,
                  size: 16,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CalendarTaskEventCard extends StatelessWidget {
  const _CalendarTaskEventCard({
    required this.entry,
    required this.onTap,
  });

  final CalendarAgendaEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final borderColor = entry.isCompleted
        ? AppColors.deadlineBorderSuccess
        : AppColors.deadlineBorderWarm;
    final accentColor = entry.isCompleted
        ? AppColors.deadlineSuccessIcon
        : AppColors.deadlineWarningIcon;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          side: BorderSide(color: borderColor, width: 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 3,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.courseName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.caption.copyWith(
                          color: accentColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.cardTitle.copyWith(fontSize: 14),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        entry.statusLabel != null &&
                                entry.statusLabel!.isNotEmpty
                            ? '${entry.timeLabel} · ${entry.statusLabel}'
                            : entry.timeLabel,
                        style: AppTextStyles.sectionMetaTag,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AppSvgIcon(
                  entry.isCompleted ? AppIcons.checkCircle : AppIcons.clock,
                  size: 18,
                  color: accentColor,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
