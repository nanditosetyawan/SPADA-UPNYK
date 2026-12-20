import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
import '../../data/models/attendance_schedule.dart';
import '../../data/models/attendance_session.dart';
import '../../data/models/course_summary.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/spada_session_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_auth_dialogs.dart';
import '../widgets/spada_skeleton.dart';
import '../widgets/spada_sync_dialog.dart';
import 'browser_screen.dart';
import 'course_detail_screen.dart';
import 'courses_screen.dart';

/// Halaman `Menu 2: Presensi` yang mengumpulkan statistik kehadiran
/// (`SegmentedDonutCard`), sesi presensi yang sedang dibuka, serta daftar
/// terpadu `Jadwal Pengingat` beserta progres sesi hadir tiap mata kuliah.
class AttendanceHubScreen extends ConsumerStatefulWidget {
  const AttendanceHubScreen({super.key});

  @override
  ConsumerState<AttendanceHubScreen> createState() =>
      _AttendanceHubScreenState();
}

class _AttendanceHubScreenState extends ConsumerState<AttendanceHubScreen> {
  bool _syncing = false;

  void _invalidateAll(String siteId) =>
      invalidateSpadaAcademicProviders(ref, siteId);

  Future<void> _syncAttendance(
    SiteProfile site, {
    required bool isLoggedIn,
  }) async {
    if (!isLoggedIn) {
      await showSpadaLoginRequiredDialog(
        context: context,
        ref: ref,
        site: site,
      );
      return;
    }
    if (SpadaSyncSessionManager.hasActiveSync) {
      await reopenActiveSpadaSyncDialog(context);
      return;
    }
    if (_syncing) return;
    final showAll =
        ref.read(appSecurityConfigProvider).value?.showAllSemesters ?? false;
    setState(() => _syncing = true);
    try {
      await runSpadaSyncWithDialog(
        context: context,
        ref: ref,
        site: site,
        forceFullScan: true,
        triggerReason: showAll
            ? context.l10n.syncAttendanceAllDesc
            : context.l10n.syncAttendanceActiveDesc,
        onLoginPressed: () => startSpadaLoginFlow(
          context: context,
          ref: ref,
          site: site,
        ),
        onOpenBrowser: () => _openUrl(site, site.baseUrl),
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openUrl(
    SiteProfile site,
    String url, {
    String? courseId,
  }) async {
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: site, initialUrl: url),
      ),
    );
    if (!mounted) return;
    await syncIfMissingAfterBrowserReturn(
      context: context,
      ref: ref,
      site: site,
      authenticated: authenticated ?? false,
      targetCourseId: courseId,
    );
  }

  Future<void> _openCourseDetail(
    SiteProfile site,
    String courseId, {
    required bool isLoggedIn,
    Color? accentColor,
  }) async {
    if (!isLoggedIn) {
      await showSpadaLoginRequiredDialog(
        context: context,
        ref: ref,
        site: site,
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CourseDetailScreen(
          site: site,
          courseId: courseId,
          accentColor: accentColor,
        ),
      ),
    );
    if (mounted) _invalidateAll(site.id);
  }

  static bool _isPresentPositive(AttendanceSession s) => s.isCountedAsPresent;

  @override
  Widget build(BuildContext context) {
    final accountAsync = ref.watch(spadaAccountProvider);

    return SkeletonCascadeSwitcher(
      isLoading: accountAsync.isLoading && !accountAsync.hasValue,
      skeleton: const AttendancePageSkeleton(),
      child: accountAsync.when(
        skipLoadingOnReload: true,
        loading: () => const SizedBox.shrink(),
        error: (e, _) => StaggerCascadeItem(
          index: 0,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                context.l10n.failedLoadAttendance(LogSanitizer.sanitizeError(e)),
              ),
            ),
          ),
        ),
        data: (account) {
        final site = account.site;
        final isLoggedIn = account.isLoggedIn;
        final showAllSemesters =
            ref.watch(appSecurityConfigProvider).value?.showAllSemesters ??
                false;
        final sessionsAsync = ref.watch(siteAttendanceSessionsProvider(site.id));
        final schedulesAsync = ref.watch(siteSchedulesProvider(site.id));
        final summariesAsync = ref.watch(
          courseSummariesProvider(
            (siteId: site.id, currentOnly: !showAllSemesters),
          ),
        );

        final sessions =
            sessionsAsync.asData?.value ?? const <AttendanceSessionWithCourse>[];
        final schedules =
            schedulesAsync.asData?.value ?? const <AttendanceScheduleWithCourse>[];
        final summaries =
            summariesAsync.asData?.value ?? const <CourseSummary>[];

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final openNow = sessions
            .where((e) => e.session.canSubmitNow || e.session.isOpenAt(nowMs))
            .where((e) => !e.session.isRecordedPresent)
            .toList(growable: false);
        final openCourseIds = <String>{
          for (final e in openNow) e.course.id,
        };

        final elapsedSessions = sessions
            .where((e) => e.session.isElapsedForPercentage(nowMs))
            .toList(growable: false);
        final upcomingTotal = sessions.length - elapsedSessions.length;
        final totalSessions = elapsedSessions.length;
        final presentCount =
            elapsedSessions.where((e) => _isPresentPositive(e.session)).length;
        final unrecordedOrOther =
            (totalSessions - presentCount).clamp(0, totalSessions);
        final ratio = totalSessions > 0 ? presentCount / totalSessions : 0.0;
        final pctLabel =
            totalSessions > 0 ? '${(ratio * 100).round()}%' : '0%';

        final coursesWithSessions = <String>{
          for (final s in sessions) s.course.id,
        };

        final sessionsByCourse = <String, List<AttendanceSession>>{};
        for (final entry in sessions) {
          sessionsByCourse
              .putIfAbsent(entry.course.id, () => <AttendanceSession>[])
              .add(entry.session);
        }
        final summaryByCourse = <String, CourseSummary>{
          for (final sum in summaries) sum.course.id: sum,
        };

        // Pisahkan daftar presensi semester aktif (`Jadwal Pengingat`) dan
        // riwayat mata kuliah semester lampau (`Rekam Jejak`) saat mode Semua
        // Semester aktif agar tampilan tetap rapi dan mudah dipindai.
        final scheduledCourseIds = <String>{
          for (final entry in schedules) entry.course.id,
        };
        final activeEntries = <_UnifiedScheduleEntry>[
          for (final entry in schedules)
            if (entry.course.isCurrentSemester)
              _UnifiedScheduleEntry(
                course: entry.course,
                schedule: entry.schedule,
                sessions: sessionsByCourse[entry.course.id] ??
                    const <AttendanceSession>[],
                hasOpenSession: openCourseIds.contains(entry.course.id) ||
                    summaryByCourse[entry.course.id]?.openAttendanceSession !=
                        null,
              ),
          for (final sum in summaries)
            if (sum.course.isCurrentSemester &&
                !scheduledCourseIds.contains(sum.course.id))
              _UnifiedScheduleEntry(
                course: sum.course,
                schedule: null,
                sessions: sessionsByCourse[sum.course.id] ??
                    const <AttendanceSession>[],
                hasOpenSession: openCourseIds.contains(sum.course.id) ||
                    sum.openAttendanceSession != null,
              ),
        ];
        final pastEntries = <_UnifiedScheduleEntry>[
          if (showAllSemesters) ...[
            for (final entry in schedules)
              if (!entry.course.isCurrentSemester)
                _UnifiedScheduleEntry(
                  course: entry.course,
                  schedule: entry.schedule,
                  sessions: sessionsByCourse[entry.course.id] ??
                      const <AttendanceSession>[],
                  hasOpenSession: openCourseIds.contains(entry.course.id) ||
                      summaryByCourse[entry.course.id]?.openAttendanceSession !=
                          null,
                ),
            for (final sum in summaries)
              if (!sum.course.isCurrentSemester &&
                  !scheduledCourseIds.contains(sum.course.id))
                _UnifiedScheduleEntry(
                  course: sum.course,
                  schedule: null,
                  sessions: sessionsByCourse[sum.course.id] ??
                      const <AttendanceSession>[],
                  hasOpenSession: openCourseIds.contains(sum.course.id) ||
                      sum.openAttendanceSession != null,
                ),
          ],
        ];

        final l10n = context.l10n;
        final activeSchedulesCount =
            schedules.where((s) => s.course.isCurrentSemester).length;
        final scheduleActionLabel = activeSchedulesCount > 0
            ? l10n.activeSchedulesCount(activeSchedulesCount)
            : (activeEntries.isNotEmpty
                ? l10n.activeCoursesMeta(activeEntries.length)
                : null);

        return SoftBounceRefreshScrollView(
          handoffToHeaderSpinner: true,
          onRefresh: () => _syncAttendance(site, isLoggedIn: isLoggedIn),
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            MediaQuery.paddingOf(context).top + 24,
            AppSpacing.lg,
            AppSpacing.navbarClearance(context),
          ),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.attendanceTitle,
                        style: AppTextStyles.homeBrandTitle.copyWith(
                          color: context.palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.attendanceSubtitle,
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: context.palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                ListenableBuilder(
                  listenable: Listenable.merge(<Listenable>[
                    SpadaSyncSessionManager.isRunning,
                    SpadaSyncSessionManager.isQuietSyncing,
                  ]),
                  builder: (context, _) {
                    final globalSyncing =
                        SpadaSyncSessionManager.isRunning.value;
                    final quietSyncing =
                        SpadaSyncSessionManager.isQuietSyncing.value;
                    final busy = _syncing || globalSyncing || quietSyncing;
                    return SoftCircleIconButton(
                      icon: AppIcons.sync,
                      tooltip: globalSyncing
                          ? l10n.viewSyncProgressTooltip
                          : l10n.refreshAttendanceTooltip,
                      busy: busy,
                      spinWhenBusy: true,
                      onBusyPressed: globalSyncing
                          ? () => reopenActiveSpadaSyncDialog(context)
                          : null,
                      onPressed: () =>
                          _syncAttendance(site, isLoggedIn: isLoggedIn),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[
                SpadaSyncSessionManager.isRunning,
                SpadaSyncSessionManager.isQuietSyncing,
              ]),
              builder: (context, _) {
                final syncingNow = _syncing ||
                    SpadaSyncSessionManager.isRunning.value ||
                    SpadaSyncSessionManager.isQuietSyncing.value;
                final donutLoading =
                    (sessionsAsync.isLoading || syncingNow) && sessions.isEmpty;
                return SkeletonCascadeSwitcher(
                  isLoading: donutLoading,
                  skeleton: const SpadaShimmer(
                    key: ValueKey<String>('attendance-donut-skeleton'),
                    child: AttendanceDonutSkeleton(),
                  ),
                  child: (sessionsAsync.hasError && sessions.isEmpty)
                      ? StaggerCascadeItem(
                          index: 0,
                          child: SoftCard(
                            child: Row(
                              children: [
                                AppSvgIcon(
                                  AppIcons.warning,
                                  size: 20,
                                  color: context.palette.dangerFg,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    l10n.failedLoadLocalAttendance(''),
                                    style: AppTextStyles.body.copyWith(
                                      color: context.palette.textPrimary,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    await ref
                                        .read(appDatabaseProvider)
                                        .reopen();
                                    _invalidateAll(site.id);
                                  },
                                  child: Text(l10n.retry),
                                ),
                              ],
                            ),
                          ),
                        )
                      : StaggerCascadeItem(
                          index: 0,
                          child: SegmentedDonutCard(
                            title: l10n.attendanceHistoryTitle,
                            centerValue: pctLabel,
                            centerLabel: totalSessions > 0
                                ? l10n.attendanceRecorded
                                : l10n.noSessionsYet,
                            ratio: ratio,
                            primaryLabel: l10n.presentCountLabel,
                            primaryValue: l10n.sessionCountUnit(presentCount),
                            secondaryLabel: l10n.unrecordedOrOtherLabel,
                            secondaryValue:
                                l10n.sessionCountUnit(unrecordedOrOther),
                            footnote: totalSessions > 0
                                ? l10n.attendanceStatsSummary(
                                    coursesWithSessions.length,
                                    upcomingTotal,
                                  )
                                : l10n.attendanceUpcomingOnly(upcomingTotal),
                          ),
                        ),
                );
              },
            ),
            if (openNow.isNotEmpty) ...[
              const SizedBox(height: 20),
              SectionHeadingRow(title: l10n.openAttendanceNowTitle),
              const SizedBox(height: 8),
              for (final entry in openNow)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SoftCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CategoryBadge(
                              icon: AppIcons.attendance,
                              color: context.palette.accentPink,
                              size: 38,
                              iconSize: 18,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    entry.course.fullname,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.cardTitle.copyWith(
                                      color: context.palette.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${formatEpochReadable(entry.session.startAt)} · ${entry.session.description}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.caption.copyWith(
                                      color: context.palette.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: PrimaryGradientButton(
                            label: l10n.fillAttendanceNowBtn,
                            icon: AppIcons.external,
                            onPressed: () => isLoggedIn
                                ? _openUrl(
                                    site,
                                    entry.session.submitUrl ??
                                        entry.course.attendanceUrl ??
                                        entry.course.viewUrl,
                                    courseId: entry.course.id,
                                  )
                                : showSpadaLoginRequiredDialog(
                                    context: context,
                                    ref: ref,
                                    site: site,
                                    targetUrl: entry.session.submitUrl ??
                                        entry.course.attendanceUrl ??
                                        entry.course.viewUrl,
                                    openTargetAfterLogin: true,
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 22),
            SectionHeadingRow(
              title: l10n.reminderSchedulesTitle,
              trailingText: scheduleActionLabel,
            ),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[
                SpadaSyncSessionManager.isRunning,
                SpadaSyncSessionManager.isQuietSyncing,
              ]),
              builder: (context, _) {
                final syncingNow = _syncing ||
                    SpadaSyncSessionManager.isRunning.value ||
                    SpadaSyncSessionManager.isQuietSyncing.value;

                bool isEntryReady(_UnifiedScheduleEntry e) =>
                    e.course.baselineSyncedAt != null ||
                    e.schedule != null ||
                    e.sessions.isNotEmpty;

                final readyActive = syncingNow
                    ? activeEntries.where(isEntryReady).toList(growable: false)
                    : activeEntries;
                final hasPendingActive = syncingNow &&
                    (activeEntries.isEmpty ||
                        readyActive.length < activeEntries.length);

                final readyPast = syncingNow
                    ? pastEntries.where(isEntryReady).toList(growable: false)
                    : pastEntries;
                final hasPendingPast = showAllSemesters &&
                    syncingNow &&
                    pastEntries.isNotEmpty &&
                    readyPast.length < pastEntries.length;

                final showInitialSkeleton = !syncingNow &&
                    (schedulesAsync.isLoading || summariesAsync.isLoading) &&
                    activeEntries.isEmpty &&
                    pastEntries.isEmpty;

                if (readyActive.isEmpty &&
                    readyPast.isEmpty &&
                    !hasPendingActive &&
                    !hasPendingPast &&
                    !showInitialSkeleton) {
                  return SoftCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.noAttendanceSchedulesYet,
                          style: AppTextStyles.cardTitle.copyWith(
                            color: context.palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          l10n.syncSpadaForSchedulesDesc,
                          style: AppTextStyles.body.copyWith(
                            color: context.palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  );
                }

                Widget buildEntryCard(_UnifiedScheduleEntry entry, int index) {
                  final cardAccent = entry.hasOpenSession
                      ? AppColors.accentPink
                      : AppColors.categoryAt(index);
                  return LiveRevealItem(
                    key: ValueKey<String>(
                      'attendance_sched_reveal_${entry.course.id}',
                    ),
                    animate: syncingNow,
                    child: _UnifiedAttendanceCard(
                      entry: entry,
                      nowMs: nowMs,
                      accentColor: cardAccent,
                      onTap: () => _openCourseDetail(
                        site,
                        entry.course.id,
                        isLoggedIn: isLoggedIn,
                        accentColor: cardAccent,
                      ),
                      onOpenWeb: () => isLoggedIn
                          ? _openUrl(
                              site,
                              entry.course.attendanceUrl ??
                                  entry.course.viewUrl,
                              courseId: entry.course.id,
                            )
                          : showSpadaLoginRequiredDialog(
                              context: context,
                              ref: ref,
                              site: site,
                              targetUrl: entry.course.attendanceUrl ??
                                  entry.course.viewUrl,
                              openTargetAfterLogin: true,
                            ),
                    ),
                  );
                }

                final showRekamJejak = showAllSemesters &&
                    (readyPast.isNotEmpty || hasPendingPast);
                final rekamJejakCount =
                    syncingNow ? readyPast.length : pastEntries.length;

                return SkeletonCascadeSwitcher(
                  isLoading: showInitialSkeleton,
                  skeleton: const SpadaShimmer(
                    key: ValueKey<String>('attendance-schedules-skeleton'),
                    child: AttendanceScheduleCardSkeleton(),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (readyActive.isEmpty && !hasPendingActive)
                        StaggerCascadeItem(
                          index: 0,
                          child: SoftCard(
                            child: Text(
                              l10n.noActiveTermSchedules,
                              style: AppTextStyles.body.copyWith(
                                color: context.palette.textSecondary,
                              ),
                            ),
                          ),
                        )
                      else ...[
                        for (var i = 0; i < readyActive.length; i++)
                          StaggerCascadeItem(
                            index: i,
                            child: buildEntryCard(readyActive[i], i),
                          ),
                        if (hasPendingActive)
                          const SpadaShimmer(
                            key: ValueKey<String>(
                              'attendance-schedules-skeleton',
                            ),
                            child: AttendanceScheduleCardSkeleton(),
                          ),
                      ],
                      if (showRekamJejak) ...[
                        const SizedBox(height: 26),
                        StaggerCascadeItem(
                          index: readyActive.length,
                          child: SectionHeadingRow(
                            title: l10n.pastTermsHistoryTitle,
                            trailingText: rekamJejakCount > 0
                                ? l10n.totalCountLabel(rekamJejakCount)
                                : null,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (var i = 0; i < readyPast.length; i++)
                          StaggerCascadeItem(
                            index: readyActive.length + 1 + i,
                            child: buildEntryCard(
                              readyPast[i],
                              i + readyActive.length,
                            ),
                          ),
                        if (hasPendingPast)
                          const SpadaShimmer(
                            key: ValueKey<String>(
                              'attendance-past-schedules-skeleton',
                            ),
                            child: AttendanceScheduleCardSkeleton(),
                          ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        );
        },
      ),
    );
  }
}

class _UnifiedScheduleEntry {
  const _UnifiedScheduleEntry({
    required this.course,
    required this.schedule,
    required this.sessions,
    required this.hasOpenSession,
  });

  final SiteCourse course;
  final AttendanceSchedule? schedule;
  final List<AttendanceSession> sessions;
  final bool hasOpenSession;
}

class _UnifiedAttendanceCard extends StatelessWidget {
  const _UnifiedAttendanceCard({
    required this.entry,
    required this.nowMs,
    required this.accentColor,
    required this.onTap,
    required this.onOpenWeb,
  });

  final _UnifiedScheduleEntry entry;
  final int nowMs;
  final Color accentColor;
  final VoidCallback onTap;
  final VoidCallback onOpenWeb;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final course = entry.course;
    final s = entry.schedule;
    final elapsed = entry.sessions
        .where((sess) => sess.isElapsedForPercentage(nowMs))
        .toList(growable: false);
    final upcoming = entry.sessions.length - elapsed.length;
    final total = elapsed.length;
    final presentCount = elapsed.where((sess) => sess.isCountedAsPresent).length;
    final progress = total > 0 ? presentCount / total : 0.0;
    final pct = total > 0 ? (progress * 100).round() : 0;

    final attendanceMeta = l10n.coursePresentSummary(
      presentCount,
      total,
      upcoming,
    );

    final unscheduledLabel =
        (!course.isCurrentSemester && (course.semesterCode ?? '').isNotEmpty)
            ? SiteCourse.formatSemesterYearLabel(course.semesterCode!, l10n)
            : l10n.noWeeklyScheduleDetected;

    final dayShort = s != null
        ? l10n.shortWeekday(s.weekday).toUpperCase()
        : null;
    final dayBoxTint = p.resolveCategoryFg(accentColor);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SoftCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: dayBoxTint.withValues(alpha: p.isDark ? 0.28 : 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: dayBoxTint.withValues(alpha: p.isDark ? 0.54 : 0.24),
                      width: p.isDark ? 1.1 : 1,
                    ),
                    boxShadow: p.isDark
                        ? <BoxShadow>[
                            BoxShadow(
                              color: dayBoxTint.withValues(alpha: 0.14),
                              blurRadius: 10,
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: dayShort != null
                      ? Text(
                          dayShort,
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: AppTextStyles.fontFamily,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                            height: 1.1,
                            color: p.isDark ? const Color(0xFFF8FAFC) : p.textPrimary,
                          ),
                        )
                      : AppSvgIcon(
                          AppIcons.attendance,
                          size: 19,
                          color: p.isDark ? dayBoxTint : accentColor,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        course.fullname,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.cardTitle.copyWith(
                          fontSize: 14.5,
                          height: 1.25,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      if (s != null) ...[
                        Text(
                          s.timeRangeLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 12.5,
                            color: p.textOnInput,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          l10n.remindBeforeMinutes(s.leadMinutes),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 11.5,
                            color: p.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ] else
                        Text(
                          unscheduledLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 12,
                            color: p.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: l10n.openAttendanceInSpadaTooltip,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  onPressed: onOpenWeb,
                  icon: AppSvgIcon(
                    AppIcons.external,
                    size: 18,
                    color: p.accentBlueFg,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          attendanceMeta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 12,
                            color: p.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (total > 0) ...[
                        const SizedBox(width: 8),
                        Text(
                          '$pct%',
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 12,
                            color: p.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    child: LinearProgressIndicator(
                      value: progress.clamp(0.0, 1.0),
                      minHeight: 5,
                      backgroundColor: p.progressTrack,
                      valueColor: AlwaysStoppedAnimation<Color>(accentColor),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
