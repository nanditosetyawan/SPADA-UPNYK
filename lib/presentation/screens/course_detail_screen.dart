import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
import '../../data/models/attendance_session.dart';
import '../../data/models/course_item.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/spada_session_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/course_banner_card.dart';
import '../widgets/priority_deadline_card.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_auth_dialogs.dart';
import '../widgets/spada_skeleton.dart';
import '../widgets/spada_sync_dialog.dart';
import '../widgets/task_manual_done_button.dart';
import 'browser_screen.dart';
import 'course_forum_screen.dart';
import 'course_grades_screen.dart';
import 'course_participants_screen.dart';
import 'courses_screen.dart';

/// Detail satu mata kuliah bergaya Soft-UI Editorial (anti-slop):
/// - Header sub-halaman konsisten (`SoftSubPageHeader`) dengan tarik-segarkan
///   memantul (`SoftBounceRefreshScrollView`).
/// - Hero kartu mata kuliah dengan kanopi cover lembut + dok aksi datar terukur.
/// - Akordeon sesi presensi kustom (`AnimatedSize` + `AnimatedRotation`).
/// - Tugas & Kuis sebagai kartu individual tanpa tombol fisik (tekan lama
///   membuka sorotan blur untuk `Tandai selesai` / `Batal tandai selesai`).
/// - Indeks Materi Kuliah berpemisah hairline dengan label tipe alami.
class CourseDetailScreen extends ConsumerStatefulWidget {
  const CourseDetailScreen({
    super.key,
    required this.site,
    required this.courseId,
    this.accentColor,
  });

  final SiteProfile site;
  final String courseId;
  final Color? accentColor;

  @override
  ConsumerState<CourseDetailScreen> createState() => _CourseDetailScreenState();
}

class _CourseDetailScreenState extends ConsumerState<CourseDetailScreen> {
  bool _syncing = false;
  bool _autoSynced = false;
  Timer? _snackAutoHideTimer;
  final Set<String> _togglingTaskIds = <String>{};

  @override
  void dispose() {
    _snackAutoHideTimer?.cancel();
    super.dispose();
  }

  Future<DeadlineToggleActionResult> _executeManualDoneToggle(
    CourseItem item, {
    required bool completed,
  }) async {
    if (_togglingTaskIds.contains(item.id)) {
      return (
        ok: false,
        authExpired: false,
        errorMessage: context.l10n.processingChange,
      );
    }
    setState(() => _togglingTaskIds.add(item.id));
    try {
      final res = await ref
          .read(spadaSyncServiceProvider)
          .toggleTaskManualCompletion(
            _liveSite,
            item,
            completed: completed,
          );
      if (!mounted) return res;
      if (res.ok) {
        ref.invalidate(courseDetailProvider(widget.courseId));
        invalidateSpadaAcademicProviders(ref, _liveSite.id);
      }
      return res;
    } finally {
      if (mounted) setState(() => _togglingTaskIds.remove(item.id));
    }
  }

  Future<void> _openTaskFocusOverlay(
    SiteCourse course,
    CourseItem item, {
    required int pendingCount,
    required int nowMs,
    required Rect cardRect,
  }) async {
    if (_togglingTaskIds.contains(item.id)) return;
    final nextCompleted = !item.manualCompleted;
    final confirmed = await showDeadlineFocusActionOverlay(
      context: context,
      entry: CourseTaskWithCourse(
        course: course,
        item: item,
        pendingCountInCourse: pendingCount,
      ),
      nowMs: nowMs,
      cardRect: cardRect,
      showCourseName: false,
      compact: true,
      onConfirmToggle: () => _executeManualDoneToggle(
        item,
        completed: nextCompleted,
      ),
    );
    if (!mounted || confirmed != true) return;
    final l10n = context.l10n;
    _snackAutoHideTimer?.cancel();
    _snackAutoHideTimer = showAutoDismissSnackBar(
      ScaffoldMessenger.maybeOf(context),
      duration: const Duration(seconds: 7),
      snackBar: SnackBar(
        content: Text(
          nextCompleted
              ? l10n.snackTaskMarkedDone(item.title)
              : l10n.snackTaskUnmarked(item.title),
        ),
      ),
    );
  }

  SiteProfile get _liveSite =>
      ref.read(spadaAccountProvider).asData?.value.site ?? widget.site;

  bool get _isLoggedIn {
    final account = ref.read(spadaAccountProvider).asData?.value;
    if (account != null) return account.isLoggedIn;
    return _liveSite.authStatus == AuthStatus.active;
  }

  bool _canInteractiveNavigate(SpadaAccountSnapshot? account, SiteProfile site) {
    if (account != null) return account.isLoggedIn;
    return site.authStatus != AuthStatus.expired &&
        site.authStatus != AuthStatus.manualActionRequired;
  }

  Future<void> _syncCourse({bool silentOnAuthError = false}) async {
    final site = _liveSite;
    if (!_isLoggedIn) {
      if (!silentOnAuthError && mounted) {
        await showSpadaLoginRequiredDialog(
          context: context,
          ref: ref,
          site: site,
        );
      }
      return;
    }
    if (_syncing) return;
    setState(() => _syncing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await ref
          .read(spadaSyncServiceProvider)
          .syncCourseOnDemand(site, widget.courseId);
      ref.invalidate(courseDetailProvider(widget.courseId));
      invalidateSpadaAcademicProviders(ref, site.id);
      if (!mounted) return;
      if (res.authExpired && !silentOnAuthError) {
        await showSpadaLoginRequiredDialog(
          context: context,
          ref: ref,
          site: site,
        );
      } else if (!res.ok && !silentOnAuthError) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              res.errorMessage ?? context.l10n.failedLoadCourseContent,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openBrowser(BuildContext context, String url) async {
    final account = ref.read(spadaAccountProvider).asData?.value;
    final site = account?.site ?? _liveSite;
    if (!_canInteractiveNavigate(account, site)) {
      await showSpadaLoginRequiredDialog(
        context: context,
        ref: ref,
        site: site,
        targetUrl: url,
        openTargetAfterLogin: true,
      );
      return;
    }
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: site, initialUrl: url),
      ),
    );
    final visited = BrowserScreen.takeLastVisitedUrls(site.id);
    if (!mounted) return;
    ref.read(secureVaultProvider).invalidateSiteCache(site.id);
    SiteProfile latestSite = site;
    try {
      latestSite = await ref.read(siteRepositoryProvider).getById(site.id) ??
          site;
    } catch (_) {}
    if (!mounted) return;
    await syncIfMissingAfterBrowserReturn(
      context: context,
      ref: ref,
      site: latestSite,
      authenticated: authenticated ?? false,
      targetCourseId: widget.courseId,
      visitedUrls: visited,
    );
    if (mounted) {
      ref.invalidate(courseDetailProvider(widget.courseId));
      invalidateSpadaAcademicProviders(ref, site.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(spadaAccountProvider).asData?.value;
    final activeSite = account?.site ?? widget.site;
    final isLoggedIn = _canInteractiveNavigate(account, activeSite);
    final p = context.palette;
    final l10n = context.l10n;
    final detailAsync = ref.watch(courseDetailProvider(widget.courseId));
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: l10n.courseDetailTitle,
            trailing: SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: l10n.syncThisCourseTooltip,
              busy: _syncing,
              spinWhenBusy: true,
              onPressed: _syncing ? null : () => _syncCourse(),
            ),
          ),
          Expanded(
            child: SkeletonCascadeSwitcher(
              isLoading: detailAsync.isLoading && !detailAsync.hasValue,
              skeleton: const CourseDetailPageSkeleton(),
              child: detailAsync.when(
                skipLoadingOnReload: true,
                loading: () => const SizedBox.shrink(),
                error: (e, _) => StaggerCascadeItem(
                  index: 0,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: _EditorialSurfaceCard(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              l10n.failedLoadWithErr(e),
                              textAlign: TextAlign.center,
                              style: AppTextStyles.body.copyWith(
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 14),
                            _CourseActionButton(
                              label: l10n.retry,
                              icon: AppIcons.sync,
                              primary: true,
                              onTap: () async {
                                await ref.read(appDatabaseProvider).reopen();
                                ref.invalidate(
                                  courseDetailProvider(widget.courseId),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                data: (data) {
                  if (data == null) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: Center(
                        child: Text(
                          l10n.courseNotFound,
                          style: AppTextStyles.body.copyWith(
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                    );
                  }
                final c = data.course;
                if (c.baselineSyncedAt == null && !_autoSynced) {
                  _autoSynced = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) unawaited(_syncCourse(silentOnAuthError: true));
                  });
                }
                final tasks = data.items
                    .where((i) => i.category == CourseItemCategory.task)
                    .toList(growable: false);
                final pendingTasks =
                    tasks.where((t) => !t.isCompleted).length;
                final materials = data.items
                    .where((i) => i.category == CourseItemCategory.material)
                    .toList(growable: false);
                final showAllSemesters =
                    ref.watch(appSecurityConfigProvider).value?.showAllSemesters ??
                        false;
                final summaries = widget.accentColor != null
                    ? null
                    : (ref
                            .watch(
                              courseSummariesProvider(
                                (
                                  siteId: activeSite.id,
                                  currentOnly: !showAllSemesters,
                                ),
                              ),
                            )
                            .asData
                            ?.value ??
                        ref
                            .watch(
                              courseSummariesProvider(
                                (siteId: activeSite.id, currentOnly: false),
                              ),
                            )
                            .asData
                            ?.value);
                final resolvedAccent = widget.accentColor ??
                    resolveCourseAccentFromSummaries(c, summaries);

                return SoftBounceRefreshScrollView(
                  handoffToHeaderSpinner: true,
                  onRefresh: () => _syncCourse(),
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xs,
                    AppSpacing.lg,
                    AppSpacing.subPageBottomPadding(context),
                  ),
                  children: [
                    StaggerCascadeItem(
                      index: 0,
                      child: _CourseHeroCard(
                        course: c,
                        accentColor: resolvedAccent,
                        onOpenCourse: () => _openBrowser(context, c.viewUrl),
                        onOpenAttendance: c.attendanceUrl == null
                            ? null
                            : () => _openBrowser(context, c.attendanceUrl!),
                        onOpenGrades: () {
                        if (!isLoggedIn) {
                          unawaited(
                            showSpadaLoginRequiredDialog(
                              context: context,
                              ref: ref,
                              site: activeSite,
                            ),
                          );
                          return;
                        }
                        Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => CourseGradesScreen(
                              site: activeSite,
                              course: c,
                              accentColor: resolvedAccent,
                            ),
                          ),
                        );
                      },
                      onOpenParticipants: () {
                        if (!isLoggedIn) {
                          unawaited(
                            showSpadaLoginRequiredDialog(
                              context: context,
                              ref: ref,
                              site: activeSite,
                            ),
                          );
                          return;
                        }
                        Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => CourseParticipantsScreen(
                              site: activeSite,
                              course: c,
                            ),
                          ),
                        );
                      },
                      onOpenForum: () {
                        if (!isLoggedIn) {
                          unawaited(
                            showSpadaLoginRequiredDialog(
                              context: context,
                              ref: ref,
                              site: activeSite,
                            ),
                          );
                          return;
                        }
                        Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => CourseForumScreen(
                              site: activeSite,
                              course: c,
                            ),
                          ),
                        );
                      },
                    ),
                    ),
                    if (_syncing &&
                        data.items.isEmpty &&
                        data.sessions.isEmpty)
                      const CourseDetailContentSkeleton()
                    else ...[
                      if (data.sessions.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        StaggerCascadeItem(
                          key: const ValueKey<String>(
                            'course_detail_sessions_cascade',
                          ),
                          index: 1,
                          child: _DetectedSessionsCard(
                            sessions: data.sessions,
                            onOpenSessionUrl: (url) =>
                                _openBrowser(context, url),
                          ),
                        ),
                      ],
                      const SizedBox(height: 22),
                      StaggerCascadeItem(
                        key: const ValueKey<String>(
                          'course_detail_tasks_heading_cascade',
                        ),
                        index: 2,
                        child: SectionHeadingRow(
                          title: l10n.tasksAndQuizzes,
                          metaText: pendingTasks > 0
                              ? l10n.pendingTasksMeta(pendingTasks)
                              : null,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (tasks.isEmpty)
                        StaggerCascadeItem(
                          key: const ValueKey<String>(
                            'course_detail_empty_tasks_cascade',
                          ),
                          index: 3,
                          child: _EditorialSurfaceCard(
                            padding: const EdgeInsets.all(18),
                            child: Text(
                              l10n.noTasksOrQuizzes,
                              style: AppTextStyles.body.copyWith(
                                color: p.textPrimary,
                              ),
                            ),
                          ),
                        )
                      else
                        for (var ti = 0; ti < tasks.length; ti++)
                          StaggerCascadeItem(
                            key: ValueKey<String>(
                              'detail_task_cascade_${tasks[ti].id}',
                            ),
                            index: 3 + ti,
                            child: PriorityDeadlineCard(
                              key: ValueKey<String>(
                                'detail_task_card_${tasks[ti].id}',
                              ),
                              entry: CourseTaskWithCourse(
                                course: c,
                                item: tasks[ti],
                                pendingCountInCourse: pendingTasks,
                              ),
                              nowMs: nowMs,
                              showCourseName: false,
                              compact: true,
                              onTap: () => _openBrowser(
                                context,
                                tasks[ti].itemUrl ?? c.viewUrl,
                              ),
                              onLongPress: canShowManualDoneToggle(tasks[ti])
                                  ? (cardRect) => isLoggedIn
                                      ? unawaited(
                                          _openTaskFocusOverlay(
                                            c,
                                            tasks[ti],
                                            pendingCount: pendingTasks,
                                            nowMs: nowMs,
                                            cardRect: cardRect,
                                          ),
                                        )
                                      : unawaited(
                                          showSpadaLoginRequiredDialog(
                                            context: context,
                                            ref: ref,
                                            site: activeSite,
                                          ),
                                        )
                                  : null,
                            ),
                          ),
                      const SizedBox(height: 20),
                      StaggerCascadeItem(
                        key: const ValueKey<String>(
                          'course_detail_materials_heading_cascade',
                        ),
                        index: 3 + tasks.length.clamp(1, 2),
                        child: SectionHeadingRow(
                          title: l10n.courseMaterialsTitle,
                          metaText: materials.isEmpty
                              ? null
                              : '(${materials.length})',
                        ),
                      ),
                      const SizedBox(height: 8),
                      StaggerCascadeItem(
                        key: const ValueKey<String>(
                          'course_detail_materials_list_cascade',
                        ),
                        index: 4 + tasks.length.clamp(1, 2),
                        child: _MaterialsList(
                          materials: materials,
                          onOpenMaterial: (it) =>
                              _openBrowser(context, it.itemUrl ?? c.viewUrl),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Permukaan kartu putih bersih ber-hairline border konsisten tanpa bayangan
/// berlebih agar konten menjadi pusat perhatian.
class _EditorialSurfaceCard extends StatelessWidget {
  const _EditorialSurfaceCard({
    required this.child,
    this.padding = EdgeInsets.zero,
    this.boxShadow,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final List<BoxShadow>? boxShadow;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(AppRadii.cardRound);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surfaceCard,
        borderRadius: radius,
        border: p.isDark
            ? null
            : Border.all(
                color: p.portalBannerBorder,
                width: 1,
              ),
        boxShadow: boxShadow ?? (p.isDark ? p.cardShadow : null),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Padding(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

class _CourseHeroCard extends StatelessWidget {
  const _CourseHeroCard({
    required this.course,
    required this.accentColor,
    required this.onOpenCourse,
    required this.onOpenGrades,
    required this.onOpenParticipants,
    required this.onOpenForum,
    this.onOpenAttendance,
  });

  final SiteCourse course;
  final Color accentColor;
  final VoidCallback onOpenCourse;
  final VoidCallback onOpenGrades;
  final VoidCallback onOpenParticipants;
  final VoidCallback onOpenForum;
  final VoidCallback? onOpenAttendance;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final semesterYear =
        course.semesterCode != null && course.semesterCode!.trim().isNotEmpty
            ? SiteCourse.formatSemesterYearLabel(course.semesterCode!, l10n)
            : null;
    final shortname = course.shortname.trim();

    return _EditorialSurfaceCard(
      boxShadow: p.isDark ? p.cardShadow : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 78,
            child: CourseCoverCanopy(
              course: course,
              accentColor: accentColor,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  course.fullname,
                  style: AppTextStyles.sectionHeading.copyWith(
                    fontSize: 19,
                    height: 1.24,
                    letterSpacing: -0.35,
                    color: p.textPrimary,
                  ),
                ),
                if (shortname.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    shortname,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 12,
                      color: p.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
                if (semesterYear != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    semesterYear,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.textOnInput,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final l10n = context.l10n;
                    final hasAttendance = onOpenAttendance != null;
                    final courseBtn = _CourseActionButton(
                      label: l10n.courseWebPageBtn,
                      icon: AppIcons.bookOpen,
                      primary: !hasAttendance,
                      onTap: onOpenCourse,
                    );
                    if (!hasAttendance) return courseBtn;
                    final attendanceBtn = _CourseActionButton(
                      label: l10n.openAttendanceBtn,
                      icon: AppIcons.attendance,
                      primary: true,
                      onTap: onOpenAttendance!,
                    );
                    final stackButtons = constraints.maxWidth < 252 ||
                        MediaQuery.textScalerOf(context).scale(1) > 1.3;
                    if (stackButtons) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          attendanceBtn,
                          const SizedBox(height: 8),
                          courseBtn,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: courseBtn),
                        const SizedBox(width: 10),
                        Expanded(child: attendanceBtn),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            thickness: 1,
            color: p.dividerSoft,
          ),
          _HeroQuickAccessStrip(
            onOpenGrades: onOpenGrades,
            onOpenParticipants: onOpenParticipants,
            onOpenForum: onOpenForum,
          ),
        ],
      ),
    );
  }
}

/// Bilah akses cepat tenang di kaki hero kartu untuk membuka `Nilai`,
/// `Partisipan`, dan `Forum` tanpa memadatkan tombol aksi utama.
class _HeroQuickAccessStrip extends StatelessWidget {
  const _HeroQuickAccessStrip({
    required this.onOpenGrades,
    required this.onOpenParticipants,
    required this.onOpenForum,
  });

  final VoidCallback onOpenGrades;
  final VoidCallback onOpenParticipants;
  final VoidCallback onOpenForum;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 310;
        final stack = constraints.maxWidth < 252 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.35;
        final gradesItem = _HeroQuickAccessCell(
          key: const ValueKey<String>('course_detail_grades_btn'),
          label: l10n.courseGradesBtn,
          icon: AppIcons.award,
          iconColor: p.isDark ? p.accentBlueFg : p.accentBlue,
          compact: narrow && !stack,
          onTap: onOpenGrades,
        );
        final participantsItem = _HeroQuickAccessCell(
          key: const ValueKey<String>('course_detail_participants_btn'),
          label: l10n.courseParticipantsBtn,
          icon: AppIcons.usersGroup,
          iconColor: p.isDark
              ? p.resolveCategoryFg(p.accentPurple)
              : p.accentPurple,
          compact: narrow && !stack,
          onTap: onOpenParticipants,
        );
        final forumItem = _HeroQuickAccessCell(
          key: const ValueKey<String>('course_detail_forum_btn'),
          label: l10n.courseForumBtn,
          icon: AppIcons.feedback,
          iconColor: p.isDark
              ? p.resolveCategoryFg(p.accentOrange)
              : p.accentOrange,
          compact: false,
          onTap: onOpenForum,
        );
        if (stack) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              gradesItem,
              Divider(
                height: 1,
                thickness: 1,
                color: p.dividerSoft,
              ),
              participantsItem,
              Divider(
                height: 1,
                thickness: 1,
                color: p.dividerSoft,
              ),
              forumItem,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: gradesItem),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    indent: 10,
                    endIndent: 10,
                    color: p.dividerSoft,
                  ),
                  Expanded(child: participantsItem),
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: p.dividerSoft,
            ),
            forumItem,
          ],
        );
      },
    );
  }
}

class _HeroQuickAccessCell extends StatelessWidget {
  const _HeroQuickAccessCell({
    super.key,
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.onTap,
    this.compact = false,
  });

  final String label;
  final String icon;
  final Color iconColor;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 46),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 12,
              vertical: 11,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AppSvgIcon(icon, size: 15, color: iconColor),
                SizedBox(width: compact ? 5 : 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 3),
                  AppSvgIcon(
                    AppIcons.chevronRight,
                    size: 13,
                    color: p.textMuted,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tombol aksi terukur ber-radius tersarang (`14px` di dalam kartu `24px`),
/// target sentuh minimal `44px`, tanpa bayangan glow atau gaya bawaan Material.
class _CourseActionButton extends StatelessWidget {
  const _CourseActionButton({
    required this.label,
    required this.icon,
    required this.primary,
    required this.onTap,
  });

  final String label;
  final String icon;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(14);
    final bgColor = primary
        ? p.accentBlue
        : (p.isDark ? p.surfaceElevated : p.infoBg);
    final iconColor = primary
        ? p.onAccentWhite
        : (p.isDark ? p.accentBlueFg : p.infoFg);
    final labelColor = primary
        ? p.onAccentWhite
        : (p.isDark ? p.textPrimary : p.infoFg);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: (p.isDark && primary) ? null : bgColor,
        gradient: (p.isDark && primary)
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  p.accentBlueLight,
                  p.accentBlueDark,
                ],
              )
            : null,
        borderRadius: radius,
        border: p.isDark
            ? Border.all(
                color: primary
                    ? const Color(0x3D93C5FD)
                    : const Color(0xFF33415C),
                width: 1,
              )
            : (primary
                ? null
                : Border.all(
                    color: p.portalIconRing,
                    width: 1,
                  )),
        boxShadow: (p.isDark && primary)
            ? const <BoxShadow>[
                BoxShadow(
                  color: Color(0x3D2563EB),
                  offset: Offset(0, 4),
                  blurRadius: 12,
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          splashColor: labelColor.withValues(alpha: 0.08),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AppSvgIcon(icon, size: 17, color: iconColor),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: labelColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetectedSessionsCard extends StatefulWidget {
  const _DetectedSessionsCard({
    required this.sessions,
    required this.onOpenSessionUrl,
  });

  final List<AttendanceSession> sessions;
  final ValueChanged<String> onOpenSessionUrl;

  @override
  State<_DetectedSessionsCard> createState() => _DetectedSessionsCardState();
}

class _DetectedSessionsCardState extends State<_DetectedSessionsCard>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  late final AnimationController _expandCtrl;
  late final Animation<double> _expandAnim;

  @override
  void initState() {
    super.initState();
    _expandCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      reverseDuration: const Duration(milliseconds: 240),
    );
    _expandAnim = CurvedAnimation(
      parent: _expandCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInOutCubic,
    );
  }

  @override
  void dispose() {
    _expandCtrl.dispose();
    super.dispose();
  }

  void _toggleExpanded() {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    setState(() => _expanded = !_expanded);
    if (reducedMotion) {
      _expandCtrl.value = _expanded ? 1.0 : 0.0;
    } else if (_expanded) {
      _expandCtrl.forward();
    } else {
      _expandCtrl.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessions = widget.sessions;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final elapsedCount =
        sessions.where((s) => s.isElapsedForPercentage(nowMs)).length;
    final presentCount = sessions.where((s) => s.isCountedAsPresent).length;
    final denom = elapsedCount > 0 ? elapsedCount : sessions.length;
    final openCount =
        sessions.where((s) => s.canSubmitNow && !s.isRecordedPresent).length;

    final p = context.palette;
    final l10n = context.l10n;
    final sessionList = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(
          height: 1,
          thickness: 1,
          color: p.dividerSoft,
        ),
        for (var i = 0; i < sessions.length; i++) ...[
          if (i > 0)
            Divider(
              height: 1,
              thickness: 1,
              indent: 18,
              endIndent: 18,
              color: p.dividerSoft,
            ),
          _SessionLedgerRow(
            session: sessions[i],
            onOpenSessionUrl: widget.onOpenSessionUrl,
          ),
        ],
      ],
    );

    return _EditorialSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _expanded,
            label: l10n.attendanceSessionsTitle,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _toggleExpanded,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.attendanceSessionsTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.cardTitle.copyWith(
                                fontSize: 15,
                                height: 1.25,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              openCount > 0
                                  ? l10n.attendanceSessionsSummaryOpen(
                                      presentCount,
                                      denom,
                                      openCount,
                                    )
                                  : l10n.attendanceSessionsSummary(
                                      presentCount,
                                      denom,
                                    ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.caption.copyWith(
                                fontSize: 12,
                                color: openCount > 0
                                    ? p.dangerFg
                                    : p.textSecondary,
                                fontWeight: openCount > 0
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: p.bgCanvas,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: p.dividerSoft,
                            width: 1,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: RotationTransition(
                          turns: Tween<double>(begin: 0.0, end: 0.25)
                              .animate(_expandAnim),
                          child: AppSvgIcon(
                            AppIcons.chevronRight,
                            size: 16,
                            color: p.textOnInput,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          ClipRect(
            child: AnimatedBuilder(
              animation: _expandAnim,
              builder: (context, child) {
                final v = _expandAnim.value;
                if (v <= 0.001) return const SizedBox.shrink();
                return Align(
                  alignment: Alignment.topCenter,
                  heightFactor: v,
                  child: Opacity(
                    opacity: Curves.easeOut.transform(v).clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(0, (1.0 - v) * -10.0),
                      child: child,
                    ),
                  ),
                );
              },
              child: sessionList,
            ),
          ),
        ],
      ),
    );
  }
}

bool _isSessionPresent(AttendanceSession s) => s.isCountedAsPresent;

class _SessionLedgerRow extends StatelessWidget {
  const _SessionLedgerRow({
    required this.session,
    required this.onOpenSessionUrl,
  });

  final AttendanceSession session;
  final ValueChanged<String> onOpenSessionUrl;

  @override
  Widget build(BuildContext context) {
    final present = _isSessionPresent(session);
    final rawStatus = (session.statusText ?? '').trim();
    final lower = rawStatus.toLowerCase();
    final isOpen = session.canSubmitNow && session.submitUrl != null;
    final isAbsent = !present &&
        (lower.contains('absent') ||
            lower.contains('absen') ||
            lower.contains('alpha') ||
            lower.contains('alpa'));
    final isWarning = !present &&
        !isAbsent &&
        (lower.contains('late') ||
            lower.contains('terlambat') ||
            lower.contains('excused') ||
            lower.contains('izin') ||
            lower.contains('ijin') ||
            lower.contains('sakit'));

    final p = context.palette;
    final l10n = context.l10n;
    final String statusIcon;
    final Color iconColor;
    final Color tagBg;
    final Color tagFg;
    final String statusLabel;
    if (present) {
      statusIcon = AppIcons.wavyCheck;
      iconColor = p.deadlineSuccessIcon;
      tagBg = p.successBg;
      tagFg = p.deadlineSuccessText;
      statusLabel = rawStatus.isEmpty ? l10n.statusPresentFallback : rawStatus;
    } else if (isOpen) {
      statusIcon = AppIcons.attendance;
      iconColor = p.isDark ? p.accentBlueFg : p.accentBlue;
      tagBg = p.infoBg;
      tagFg = p.infoFg;
      statusLabel = l10n.statusOpenFallback;
    } else if (isAbsent) {
      statusIcon = AppIcons.circleClose;
      iconColor = p.dangerFg;
      tagBg = p.dangerBg;
      tagFg = p.dangerFg;
      statusLabel = rawStatus;
    } else if (isWarning) {
      statusIcon = AppIcons.clock;
      iconColor = p.warningFg;
      tagBg = p.warningBg;
      tagFg = p.warningFg;
      statusLabel = rawStatus;
    } else {
      statusIcon = AppIcons.clock;
      iconColor = p.textSecondary;
      tagBg = p.bgCanvas;
      tagFg = p.textOnInput;
      statusLabel =
          (rawStatus.isEmpty || rawStatus == '?' || rawStatus == '-')
              ? l10n.statusPendingFallback
              : rawStatus;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          AppSvgIcon(
            statusIcon,
            size: 18,
            color: iconColor,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatEpochReadable(session.startAt),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.cardTitle.copyWith(
                    fontSize: 13,
                    height: 1.25,
                    color: p.textPrimary,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                if (session.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    session.description.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 12,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (isOpen)
            Material(
              color: p.accentBlue,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onOpenSessionUrl(session.submitUrl!),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Center(
                      child: Text(
                        l10n.fillNowBtn,
                        style: AppTextStyles.caption.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: p.onAccentWhite,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: tagBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                statusLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.caption.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: tagFg,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MaterialsList extends StatelessWidget {
  const _MaterialsList({
    required this.materials,
    required this.onOpenMaterial,
  });

  final List<CourseItem> materials;
  final ValueChanged<CourseItem> onOpenMaterial;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (materials.isEmpty) {
      return _EditorialSurfaceCard(
        padding: const EdgeInsets.all(18),
        child: Text(
          context.l10n.noMaterialsDetected,
          style: AppTextStyles.body.copyWith(color: p.textPrimary),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < materials.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          _MaterialItemCard(
            key: ValueKey<String>('detail_material_card_${materials[i].id}'),
            material: materials[i],
            onTap: () => onOpenMaterial(materials[i]),
          ),
        ],
      ],
    );
  }
}

/// Kartu individual per materi kuliah tanpa tambahan teks atau lencana baru.
class _MaterialItemCard extends StatelessWidget {
  const _MaterialItemCard({
    super.key,
    required this.material,
    required this.onTap,
  });

  final CourseItem material;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final section = material.sectionName?.trim();
    final hasSection = section != null && section.isNotEmpty;
    final radius = BorderRadius.circular(AppRadii.card);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surfaceCard,
        borderRadius: radius,
        border: Border.all(
          color: p.portalBannerBorder,
          width: 1,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  CategoryBadge(
                    icon: AppIcons.document,
                    color: p.accentPurple,
                    size: 34,
                    iconSize: 16,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          material.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.cardTitle.copyWith(
                            fontSize: 14,
                            color: p.textPrimary,
                          ),
                        ),
                        if (hasSection) ...[
                          const SizedBox(height: 2),
                          Text(
                            section,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption.copyWith(
                              color: p.textSecondary,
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
      ),
    );
  }
}
