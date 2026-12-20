import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
import '../../data/models/course_item.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/spada_session_provider.dart';
import '../widgets/academic_calendar_view.dart';
import '../widgets/app_icon.dart';
import '../widgets/priority_deadline_card.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_auth_dialogs.dart';
import '../widgets/spada_skeleton.dart';
import '../widgets/spada_sync_dialog.dart';
import '../widgets/task_manual_done_button.dart';
import 'browser_screen.dart';

/// Mode tampilan di dalam layar **Deadline Prioritas**.
enum _DeadlineViewMode { list, calendar }

/// Mode pengurutan daftar **Deadline Prioritas** pada [CoursesScreen].
enum DeadlineSortMode {
  titleAsc,
  titleDesc,
  newestFirst,
  oldestFirst,
}

/// Layar khusus **Deadline Prioritas** untuk seluruh tugas & kuis semester
/// aktif beserta tab **Kalender Akademik** terintegrasi.
class CoursesScreen extends ConsumerStatefulWidget {
  const CoursesScreen({
    super.key,
    required this.site,
    this.initialTab = 0,
    this.initialCalendar = false,
  });

  final SiteProfile site;
  final int initialTab;
  final bool initialCalendar;

  @override
  ConsumerState<CoursesScreen> createState() => _CoursesScreenState();
}

class _CoursesScreenState extends ConsumerState<CoursesScreen> {
  late _DeadlineViewMode _viewMode;
  bool _syncing = false;
  bool _autoSyncAttempted = false;
  Timer? _snackAutoHideTimer;
  final Set<String> _togglingTaskIds = <String>{};
  final GlobalKey _sortButtonKey = GlobalKey();
  DeadlineSortMode? _sortMode;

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
            widget.site,
            item,
            completed: completed,
          );
      if (!mounted) return res;
      if (res.ok) {
        _invalidateProviders();
        ref.invalidate(courseDetailProvider(item.courseId));
      }
      return res;
    } finally {
      if (mounted) setState(() => _togglingTaskIds.remove(item.id));
    }
  }

  Future<void> _openDeadlineFocusOverlay(
    CourseTaskWithCourse entry, {
    required int nowMs,
    required Rect cardRect,
  }) async {
    if (_togglingTaskIds.contains(entry.item.id)) return;
    final nextCompleted = !entry.item.manualCompleted;
    final confirmed = await showDeadlineFocusActionOverlay(
      context: context,
      entry: entry,
      nowMs: nowMs,
      cardRect: cardRect,
      onConfirmToggle: () => _executeManualDoneToggle(
        entry.item,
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
              ? l10n.snackTaskMarkedDone(entry.item.title)
              : l10n.snackTaskUnmarked(entry.item.title),
        ),
      ),
    );
  }

  bool get _showAllSemesters =>
      ref.read(appSecurityConfigProvider).value?.showAllSemesters ?? false;

  @override
  void initState() {
    super.initState();
    _viewMode = widget.initialCalendar
        ? _DeadlineViewMode.calendar
        : _DeadlineViewMode.list;
    unawaited(_initialCheck());
  }

  Future<void> _initialCheck() async {
    final results = await Future.wait<Object>([
      ref
          .read(academicRepositoryProvider)
          .getCoursesBySite(widget.site.id, currentSemesterOnly: false),
      ref.read(appSecurityConfigProvider.future).catchError(
            (_) => const AppSecurityConfig(),
          ),
    ]);
    if (!mounted) return;
    final existing = results[0] as List<SiteCourse>;
    final config = results[1] as AppSecurityConfig;
    final isLoggedIn = ref.read(spadaAccountProvider).asData?.value.isLoggedIn ??
        (widget.site.authStatus == AuthStatus.active);
    if (!isLoggedIn) return;
    if (existing.isEmpty && !_autoSyncAttempted) {
      _autoSyncAttempted = true;
      await _syncNow(
        silentOnAuthError: true,
        includePastSemesters: config.showAllSemesters,
      );
    }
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

  Future<void> _syncNow({
    bool silentOnAuthError = false,
    bool forceFullScan = true,
    bool? includePastSemesters,
  }) async {
    final site = _liveSite;
    if (!_isLoggedIn) {
      if (!silentOnAuthError) {
        await showSpadaLoginRequiredDialog(
          context: context,
          ref: ref,
          site: site,
        );
      }
      return;
    }
    if (SpadaSyncSessionManager.hasActiveSync) {
      await reopenActiveSpadaSyncDialog(context);
      return;
    }
    if (_syncing) return;
    final fetchPast = includePastSemesters ?? _showAllSemesters;
    setState(() => _syncing = true);
    try {
      await runSpadaSyncWithDialog(
        context: context,
        ref: ref,
        site: site,
        forceFullScan: forceFullScan,
        includePastSemesters: fetchPast,
        silentOnAuthError: silentOnAuthError,
        triggerReason: fetchPast
            ? context.l10n.fetchingAllCourses
            : context.l10n.fetchingCurrentCourses,
        onLoginPressed: () => startSpadaLoginFlow(
          context: context,
          ref: ref,
          site: site,
        ),
        onOpenBrowser: () => _openUrl(site.baseUrl),
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _invalidateProviders() {
    invalidateSpadaAcademicProviders(ref, _liveSite.id);
  }

  Future<void> _openUrl(String url, {String? courseId}) async {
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
    if (!mounted) return;
    await syncIfMissingAfterBrowserReturn(
      context: context,
      ref: ref,
      site: site,
      authenticated: authenticated ?? false,
      targetCourseId: courseId,
    );
  }

  String get _activeSortIcon => switch (_sortMode) {
        DeadlineSortMode.titleAsc => AppIcons.sortAz,
        DeadlineSortMode.titleDesc => AppIcons.sortZa,
        DeadlineSortMode.newestFirst => AppIcons.sortDesc,
        DeadlineSortMode.oldestFirst => AppIcons.sortAsc,
        null => AppIcons.sortDesc,
      };

  Future<void> _openSortMenu() async {
    final renderObj = _sortButtonKey.currentContext?.findRenderObject();
    final RenderBox? buttonBox = renderObj is RenderBox ? renderObj : null;
    final media = MediaQuery.of(context);
    final screenSize = media.size;
    final topPad = media.padding.top;

    double anchorTop = topPad + 72.0;
    double anchorRight = AppSpacing.lg;
    if (buttonBox != null && buttonBox.hasSize) {
      final topLeft = buttonBox.localToGlobal(Offset.zero);
      anchorTop = topLeft.dy + buttonBox.size.height + 8.0;
      anchorRight =
          (screenSize.width - (topLeft.dx + buttonBox.size.width))
              .clamp(12.0, screenSize.width - 210.0);
    }

    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final barrierAlpha = context.isDarkMode ? 0.45 : 0.14;

    final result = await showGeneralDialog<({DeadlineSortMode? mode})>(
      context: context,
      barrierDismissible: true,
      barrierLabel: context.l10n.closeSortMenu,
      barrierColor: Colors.black.withValues(alpha: barrierAlpha),
      transitionDuration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 210),
      transitionBuilder: (ctx, animation, _, child) {
        if (reducedMotion) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.86, end: 1.0).animate(curved),
            alignment: Alignment.topRight,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.03, -0.05),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          ),
        );
      },
      pageBuilder: (dialogCtx, _, __) {
        return Stack(
          children: [
            Positioned(
              top: anchorTop,
              right: anchorRight,
              child: _DeadlineSortPopover(
                selected: _sortMode,
                onSelect: (mode) =>
                    Navigator.of(dialogCtx).pop((mode: mode)),
              ),
            ),
          ],
        );
      },
    );

    if (result != null && mounted) {
      setState(() => _sortMode = result.mode);
    }
  }

  List<CourseTaskWithCourse> _applySort(
    List<CourseTaskWithCourse> items,
    int nowMs,
  ) {
    final list = List<CourseTaskWithCourse>.of(items);
    final mode = _sortMode;
    if (mode == null) {
      list.sort((a, b) {
        int rank(CourseItem it) {
          // Mode default Prioritas: tugas belum selesai bertenggat paling awal/lama
          // lewat batas waktu berada paling atas (mis. tgl 10 di atas tgl 11),
          // disusul tanpa tenggat, lalu tugas selesai di bawah.
          if (!it.isCompleted && it.dueAt != null) return 0;
          if (!it.isCompleted) return 1;
          return 2;
        }

        final rCmp = rank(a.item).compareTo(rank(b.item));
        if (rCmp != 0) return rCmp;
        return (a.item.dueAt ?? 0).compareTo(b.item.dueAt ?? 0);
      });
      return list;
    }

    switch (mode) {
      case DeadlineSortMode.titleAsc:
        list.sort(
          (a, b) => a.item.title
              .trim()
              .toLowerCase()
              .compareTo(b.item.title.trim().toLowerCase()),
        );
      case DeadlineSortMode.titleDesc:
        list.sort(
          (a, b) => b.item.title
              .trim()
              .toLowerCase()
              .compareTo(a.item.title.trim().toLowerCase()),
        );
      case DeadlineSortMode.newestFirst:
        list.sort((a, b) {
          final da = a.item.dueAt;
          final db = b.item.dueAt;
          if (da == null && db == null) {
            return b.item.updatedAt.compareTo(a.item.updatedAt);
          }
          if (da == null) return 1;
          if (db == null) return -1;
          return db.compareTo(da);
        });
      case DeadlineSortMode.oldestFirst:
        list.sort((a, b) {
          final da = a.item.dueAt;
          final db = b.item.dueAt;
          if (da == null && db == null) {
            return a.item.updatedAt.compareTo(b.item.updatedAt);
          }
          if (da == null) return 1;
          if (db == null) return -1;
          return da.compareTo(db);
        });
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(spadaAccountProvider).asData?.value;
    final activeSite = account?.site ?? widget.site;
    final isLoggedIn = _canInteractiveNavigate(account, activeSite);
    // Daftar deadline selalu khusus semester aktif agar tugas semester lampau
    // atau yang sudah diarsipkan saat ganti semester tidak bocor.
    final tasksAsync = ref.watch(
      siteTasksProvider((siteId: activeSite.id, currentOnly: true)),
    );
    final p = context.palette;
    final l10n = context.l10n;
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: l10n.priorityDeadlines,
            trailing: _viewMode == _DeadlineViewMode.list
                ? _SortHeaderButton(
                    key: _sortButtonKey,
                    icon: _activeSortIcon,
                    active: _sortMode != null,
                    onPressed: _openSortMenu,
                  )
                : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              10,
            ),
            child: _DeadlineViewSegmentedBar(
              mode: _viewMode,
              onChanged: (next) => setState(() => _viewMode = next),
            ),
          ),
          Expanded(
            child: Builder(
              builder: (context) {
                final raw = tasksAsync.asData?.value;
                if (tasksAsync.hasError && raw == null) {
                  return _buildDbErrorView(tasksAsync.error!);
                }
                final filteredRaw = (raw ?? const <CourseTaskWithCourse>[])
                    .where((e) => e.course.isCurrentSemester)
                    .toList(growable: false);
                if (_viewMode == _DeadlineViewMode.calendar) {
                  return AcademicCalendarView(
                    site: activeSite,
                    tasks: filteredRaw,
                    nowMs: nowMs,
                    onRefreshAll: _syncNow,
                    onOpenUrl: _openUrl,
                    onLongPressTask: (entry, cardRect) => isLoggedIn
                        ? unawaited(
                            _openDeadlineFocusOverlay(
                              entry,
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
                          ),
                  );
                }
                final sorted = _applySort(filteredRaw, nowMs);

                return ListenableBuilder(
                  listenable: Listenable.merge(<Listenable>[
                    SpadaSyncSessionManager.isRunning,
                    SpadaSyncSessionManager.isQuietSyncing,
                  ]),
                  builder: (context, _) {
                    final syncingNow = _syncing ||
                        SpadaSyncSessionManager.isRunning.value ||
                        SpadaSyncSessionManager.isQuietSyncing.value;
                    final showInitialSkeleton =
                        !syncingNow && raw == null && tasksAsync.isLoading;
                    final showTrailingSkeleton = syncingNow;

                    return SkeletonCascadeSwitcher(
                      isLoading: showInitialSkeleton,
                      skeleton: const DeadlineListSkeleton(),
                      child: (sorted.isEmpty && !showTrailingSkeleton)
                          ? SoftBounceRefreshScrollView(
                              handoffToHeaderSpinner: true,
                              onRefresh: _syncNow,
                              padding: EdgeInsets.fromLTRB(
                                AppSpacing.lg,
                                AppSpacing.xs,
                                AppSpacing.lg,
                                AppSpacing.subPageBottomPadding(context),
                              ),
                              children: [
                                StaggerCascadeItem(
                                  index: 0,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: p.surfaceCard,
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.cardRound,
                                      ),
                                      border: Border.all(
                                        color: p.portalBannerBorder,
                                        width: 1,
                                      ),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(20),
                                      child: Text(
                                        context.l10n.noTasksPullRefresh,
                                        style: AppTextStyles.body.copyWith(
                                          color: p.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : SoftBounceRefreshScrollView(
                              handoffToHeaderSpinner: true,
                              onRefresh: _syncNow,
                              padding: EdgeInsets.fromLTRB(
                                AppSpacing.lg,
                                AppSpacing.xs,
                                AppSpacing.lg,
                                AppSpacing.subPageBottomPadding(context),
                              ),
                              children: [
                                for (var i = 0; i < sorted.length; i++)
                                  StaggerCascadeItem(
                                    key: ValueKey<String>(
                                      'deadline_tab_cascade_${sorted[i].item.id}',
                                    ),
                                    index: i,
                                    child: LiveRevealItem(
                                      key: ValueKey<String>(
                                        'deadline_tab_reveal_${sorted[i].item.id}',
                                      ),
                                      animate: syncingNow,
                                      child: PriorityDeadlineCard(
                                        key: ValueKey<String>(
                                          'deadline_tab_card_${sorted[i].item.id}',
                                        ),
                                        entry: sorted[i],
                                        nowMs: nowMs,
                                        onTap: () => _openUrl(
                                          sorted[i].item.itemUrl ??
                                              sorted[i].course.viewUrl,
                                          courseId: sorted[i].course.id,
                                        ),
                                        onLongPress:
                                            canShowManualDoneToggle(
                                          sorted[i].item,
                                        )
                                                ? (cardRect) => isLoggedIn
                                                    ? unawaited(
                                                        _openDeadlineFocusOverlay(
                                                          sorted[i],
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
                                  ),
                                if (showTrailingSkeleton)
                                  const SpadaShimmer(
                                    key: ValueKey<String>(
                                      'deadline-list-skeleton',
                                    ),
                                    child: DeadlineCardSkeleton(),
                                  ),
                              ],
                            ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDbErrorView(Object error) {
    final p = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.surfaceCard,
            borderRadius: BorderRadius.circular(AppRadii.cardRound),
            border: Border.all(
              color: p.portalBannerBorder,
              width: 1,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.l10n.failedLoadWithErr(error),
                  textAlign: TextAlign.center,
                  style: AppTextStyles.body.copyWith(color: p.textPrimary),
                ),
                const SizedBox(height: 12),
                PrimaryGradientButton(
                  label: context.l10n.retry,
                  onPressed: () async {
                    await ref.read(appDatabaseProvider).reopen();
                    _invalidateProviders();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String formatEpochReadable(int epochMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return '${dt.day.toString().padLeft(2, '0')}/'
      '${dt.month.toString().padLeft(2, '0')}/${dt.year} '
      '${dt.hour.toString().padLeft(2, '0')}:'
      '${dt.minute.toString().padLeft(2, '0')}';
}

class _SortHeaderButton extends StatelessWidget {
  const _SortHeaderButton({
    super.key,
    required this.icon,
    required this.active,
    required this.onPressed,
  });

  final String icon;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Tooltip(
      message: context.l10n.sortDeadlines,
      child: Material(
        color: active ? p.infoBg : p.surfaceCard,
        shape: CircleBorder(
          side: BorderSide(
            color: active
                ? p.portalIconRing
                : (p.isDark ? p.cardBorder : Colors.transparent),
            width: 1,
          ),
        ),
        elevation: 0,
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: (active || p.isDark) ? null : AppShadows.card,
          ),
          child: InkWell(
            key: const ValueKey<String>('deadline_sort_button'),
            onTap: onPressed,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: AppSvgIcon(
                  icon,
                  size: 20,
                  color: active
                      ? (p.isDark ? p.accentBlueFg : p.accentBlue)
                      : p.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DeadlineSortPopover extends StatelessWidget {
  const _DeadlineSortPopover({
    required this.selected,
    required this.onSelect,
  });

  final DeadlineSortMode? selected;
  final ValueChanged<DeadlineSortMode?> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final options = <({DeadlineSortMode mode, String label, String icon})>[
      (mode: DeadlineSortMode.titleAsc, label: l10n.sortAtoZ, icon: AppIcons.sortAz),
      (mode: DeadlineSortMode.titleDesc, label: l10n.sortZtoA, icon: AppIcons.sortZa),
      (mode: DeadlineSortMode.newestFirst, label: l10n.sortNewest, icon: AppIcons.sortDesc),
      (mode: DeadlineSortMode.oldestFirst, label: l10n.sortOldest, icon: AppIcons.sortAsc),
    ];
    final radius = BorderRadius.circular(18);
    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 208, maxWidth: 248),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.surfaceCard,
            borderRadius: radius,
            border: Border.all(color: p.portalBannerBorder, width: 1),
            boxShadow: p.isDark
                ? <BoxShadow>[
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.42),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : AppShadows.elevatedCard,
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final opt in options)
                    _SortOptionTile(
                      label: opt.label,
                      icon: opt.icon,
                      selected: selected == opt.mode,
                      onTap: () =>
                          onSelect(selected == opt.mode ? null : opt.mode),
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

class _SortOptionTile extends StatelessWidget {
  const _SortOptionTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(12);
    return Material(
      color: selected ? p.infoBg : Colors.transparent,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                AppSvgIcon(
                  icon,
                  size: 16,
                  color: selected ? p.infoFg : p.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? p.infoFg : p.textPrimary,
                    ),
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 8),
                  AppSvgIcon(
                    AppIcons.check,
                    size: 15,
                    color: p.infoFg,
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

class _DeadlineViewSegmentedBar extends StatelessWidget {
  const _DeadlineViewSegmentedBar({
    required this.mode,
    required this.onChanged,
  });

  final _DeadlineViewMode mode;
  final ValueChanged<_DeadlineViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xFF131926) : p.surfaceCanvasButton,
        borderRadius: BorderRadius.circular(14),
        border: p.isDark
            ? null
            : Border.all(color: p.portalBannerBorder, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            Expanded(
              child: _SegmentItem(
                key: const ValueKey<String>('deadline_view_list_btn'),
                label: context.l10n.viewList,
                selected: mode == _DeadlineViewMode.list,
                reducedMotion: reducedMotion,
                onTap: () => onChanged(_DeadlineViewMode.list),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _SegmentItem(
                key: const ValueKey<String>('deadline_view_calendar_btn'),
                label: context.l10n.viewCalendar,
                selected: mode == _DeadlineViewMode.calendar,
                reducedMotion: reducedMotion,
                onTap: () => onChanged(_DeadlineViewMode.calendar),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentItem extends StatelessWidget {
  const _SegmentItem({
    super.key,
    required this.label,
    required this.selected,
    required this.reducedMotion,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool reducedMotion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration:
              reducedMotion ? Duration.zero : const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: 40),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? (p.isDark ? const Color(0xFF222B3E) : p.surfaceCard)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: (!p.isDark && selected)
                ? Border.all(color: p.portalBannerBorder, width: 1)
                : null,
            boxShadow: selected && !p.isDark
                ? <BoxShadow>[
                    BoxShadow(
                      color: p.inkDark.withValues(alpha: 0.05),
                      offset: const Offset(0, 2),
                      blurRadius: 8,
                    ),
                  ]
                : null,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.caption.copyWith(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? p.textPrimary : p.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

String formatCountdown(
  int dueMs,
  int nowMs, {
  required bool isSubmitted,
  bool isManualDone = false,
  String? submissionStatus,
  AppStrings? l10n,
}) {
  final s = l10n ?? AppStrings.current;
  if (isSubmitted) {
    return submissionStatus == 'Ditutup' ? s.statusClosed : s.statusSubmitted;
  }
  if (isManualDone) return s.statusMarkedDone;
  final diff = dueMs - nowMs;
  if (diff <= 0) return s.statusOverdue;
  final hours = diff ~/ 3600000;
  final mins = (diff % 3600000) ~/ 60000;
  if (hours >= 24) {
    final days = hours ~/ 24;
    final remH = hours % 24;
    return s.countdownRemainingDays(days, remH);
  }
  if (hours > 0) return s.countdownRemainingHours(hours, mins);
  return s.countdownRemainingMins(mins);
}
