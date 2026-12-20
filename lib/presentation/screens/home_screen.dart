import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
import '../../data/models/course_item.dart';
import '../../data/models/course_summary.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/spada_session_provider.dart';
import '../providers/tutorial_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/course_banner_card.dart';
import '../widgets/priority_deadline_card.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_auth_dialogs.dart';
import '../widgets/spada_portal_banner_card.dart';
import '../widgets/spada_skeleton.dart';
import '../widgets/spada_sync_dialog.dart';
import '../widgets/task_manual_done_button.dart';
import '../widgets/voice_search_sheet.dart';
import 'browser_screen.dart';
import 'course_detail_screen.dart';
import 'courses_screen.dart';
import 'notification_inbox_screen.dart';

/// Halaman Beranda utama (`Menu 1: Home`) bergaya Clean Soft-UI Minimalist.
/// Tanpa tombol burger menu kiri atas maupun foto avatar profil kanan atas
/// sesuai instruksi override `design.md`.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final FocusNode _searchFocusNode = FocusNode();
  bool _wasSearchFocused = false;
  Timer? _snackAutoHideTimer;
  String _query = '';
  bool _syncing = false;
  bool _voiceListening = false;
  final Set<String> _togglingTaskIds = <String>{};

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_onSearchFocusChanged);
  }

  void _onSearchFocusChanged() {
    final focused = _searchFocusNode.hasFocus;
    if (focused != _wasSearchFocused && mounted) {
      setState(() => _wasSearchFocused = focused);
    }
  }

  void _exitSearchMode() {
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
    if (_query.isNotEmpty || _searchCtrl.text.isNotEmpty) {
      setState(() {
        _searchCtrl.clear();
        _query = '';
      });
    }
    if (_scrollCtrl.hasClients && _scrollCtrl.offset > 0) {
      final reducedMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reducedMotion) {
        _scrollCtrl.jumpTo(0);
      } else {
        unawaited(
          _scrollCtrl.animateTo(
            0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    }
  }

  Future<DeadlineToggleActionResult> _executeToggleTaskDone(
    SiteProfile site,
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
          .toggleTaskManualCompletion(site, item, completed: completed);
      if (!mounted) return res;
      if (res.ok) {
        _invalidateAcademic(site.id);
        ref.invalidate(courseDetailProvider(item.courseId));
      }
      return res;
    } finally {
      if (mounted) {
        setState(() => _togglingTaskIds.remove(item.id));
      }
    }
  }

  void _showToggleSuccessSnackBar(
    SiteProfile site,
    CourseItem item, {
    required bool completed,
    required bool isLoggedIn,
  }) {
    final l10n = context.l10n;
    _snackAutoHideTimer?.cancel();
    _snackAutoHideTimer = showAutoDismissSnackBar(
      ScaffoldMessenger.maybeOf(context),
      duration: const Duration(seconds: 7),
      snackBar: SnackBar(
        content: Text(
          completed
              ? l10n.snackTaskMarkedDone(item.title)
              : l10n.snackTaskUnmarked(item.title),
        ),
        action: completed
            ? SnackBarAction(
                label: l10n.undo,
                textColor: context.palette.snackBarActionFg,
                onPressed: () => unawaited(
                  _toggleTaskDone(
                    site,
                    item.copyWith(manualCompleted: true),
                    completed: false,
                    isLoggedIn: isLoggedIn,
                  ),
                ),
              )
            : null,
      ),
    );
  }

  Future<void> _openDeadlineFocusOverlay(
    SiteProfile site,
    CourseTaskWithCourse entry, {
    required int nowMs,
    required Rect cardRect,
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
    if (_togglingTaskIds.contains(entry.item.id)) return;
    final tutorial = ref.read(tutorialProvider.notifier);
    final wasLongPressStep =
        ref.read(tutorialProvider).step == TutorialStep.postHomeDeadlineLongPress;
    if (wasLongPressStep) {
      tutorial.setPausedForModal(true);
    }
    final nextCompleted = !entry.item.manualCompleted;
    final bool? confirmed;
    try {
      confirmed = await showDeadlineFocusActionOverlay(
        context: context,
        entry: entry,
        nowMs: nowMs,
        cardRect: cardRect,
        onConfirmToggle: () => _executeToggleTaskDone(
          site,
          entry.item,
          completed: nextCompleted,
        ),
      );
    } finally {
      if (mounted && wasLongPressStep) {
        tutorial.setPausedForModal(false);
        tutorial.completeStep(TutorialStep.postHomeDeadlineLongPress);
      }
    }
    if (!mounted || confirmed != true) return;
    _showToggleSuccessSnackBar(
      site,
      entry.item,
      completed: nextCompleted,
      isLoggedIn: isLoggedIn,
    );
  }

  Future<void> _toggleTaskDone(
    SiteProfile site,
    CourseItem item, {
    required bool completed,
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
    final res = await _executeToggleTaskDone(
      site,
      item,
      completed: completed,
    );
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (res.ok) {
      _showToggleSuccessSnackBar(
        site,
        item,
        completed: completed,
        isLoggedIn: isLoggedIn,
      );
    } else if (res.authExpired) {
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(context.l10n.sessionExpiredRelogin),
        ),
      );
    } else {
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            res.errorMessage ?? context.l10n.failedToggleDone,
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _snackAutoHideTimer?.cancel();
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _startVoiceSearch() async {
    if (_voiceListening) return;
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
    final channel = ref.read(speechSearchChannelProvider);
    final messenger = ScaffoldMessenger.of(context);

    setState(() => _voiceListening = true);
    try {
      final streamAvailable = await channel.isStreamAvailable();
      if (!mounted) return;

      if (streamAvailable) {
        PermissionStatus micStatus;
        try {
          micStatus = await Permission.microphone.status;
          if (!micStatus.isGranted) {
            micStatus = await Permission.microphone.request();
          }
        } catch (_) {
          micStatus = PermissionStatus.denied;
        }
        if (!mounted) return;

        if (!micStatus.isGranted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(context.l10n.micPermissionNeeded),
              action: micStatus.isPermanentlyDenied
                  ? SnackBarAction(
                      label: context.l10n.openSettings,
                      onPressed: openAppSettings,
                    )
                  : null,
            ),
          );
          return;
        }

        final spoken = await showVoiceSearchSheet(
          context: context,
          channel: channel,
        );
        if (!mounted) return;
        if (spoken != null && spoken.trim().isNotEmpty) {
          final clean = spoken.trim();
          _searchCtrl.value = TextEditingValue(
            text: clean,
            selection: TextSelection.collapsed(offset: clean.length),
          );
          setState(() => _query = clean);
        }
        return;
      }

      // Fallback bila perangkat tidak memiliki RecognitionService tetapi punya Intent suara.
      final outcome = await channel.listen(
        prompt: context.l10n.voicePromptHint,
      );
      if (!mounted) return;
      if (outcome.hasText) {
        final spoken = outcome.text!.trim();
        _searchCtrl.value = TextEditingValue(
          text: spoken,
          selection: TextSelection.collapsed(offset: spoken.length),
        );
        setState(() => _query = spoken);
      } else if (outcome.errorMessage != null &&
          outcome.errorMessage!.isNotEmpty) {
        messenger.showSnackBar(
          SnackBar(content: Text(outcome.errorMessage!)),
        );
      }
    } finally {
      if (mounted) setState(() => _voiceListening = false);
    }
  }

  void _invalidateAcademic(String siteId) =>
      invalidateSpadaAcademicProviders(ref, siteId);

  Future<void> _syncNow(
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
    setState(() => _syncing = true);
    try {
      await runSpadaSyncWithDialog(
        context: context,
        ref: ref,
        site: site,
        forceFullScan: true,
        onLoginPressed: () => startSpadaLoginFlow(
          context: context,
          ref: ref,
          site: site,
        ),
        onOpenBrowser: () => _openBrowser(site),
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openBrowser(
    SiteProfile site, {
    String? url,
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

  Future<void> _openCourses(
    SiteProfile site, {
    required bool isLoggedIn,
    int initialTab = 0,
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
        builder: (_) => CoursesScreen(site: site, initialTab: initialTab),
      ),
    );
    if (mounted) _invalidateAcademic(site.id);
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
    ref
        .read(tutorialProvider.notifier)
        .completeStep(TutorialStep.postHomeCourseCard);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CourseDetailScreen(
          site: site,
          courseId: courseId,
          accentColor: accentColor,
        ),
      ),
    );
    if (mounted) _invalidateAcademic(site.id);
  }

  @override
  Widget build(BuildContext context) {
    final accountAsync = ref.watch(spadaAccountProvider);

    return SkeletonCascadeSwitcher(
      isLoading: accountAsync.isLoading && !accountAsync.hasValue,
      skeleton: const HomePageSkeleton(),
      child: accountAsync.when(
        skipLoadingOnReload: true,
        loading: () => const SizedBox.shrink(),
        error: (e, _) => StaggerCascadeItem(
          index: 0,
          child: _HomeErrorView(
            message: LogSanitizer.sanitizeError(e),
            onRetry: () async {
              await ref.read(appDatabaseProvider).reopen();
              ref.invalidate(spadaSiteProvider);
              ref.invalidate(spadaAccountProvider);
            },
          ),
        ),
        data: (account) => _buildBody(context, account),
      ),
    );
  }

  Widget _buildBody(BuildContext context, SpadaAccountSnapshot account) {
    ref.listen<TutorialState>(tutorialProvider, (prev, next) {
      if (next.step == TutorialStep.postHomeCourseCard &&
          prev?.step != TutorialStep.postHomeCourseCard) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (TutorialTargets.keyOf(TutorialTargetId.homeCourseTarget)
                      .currentContext ==
                  null &&
              _scrollCtrl.hasClients) {
            final targetOffset = math.min(
              _scrollCtrl.position.maxScrollExtent,
              _scrollCtrl.offset + 380.0,
            );
            unawaited(
              _scrollCtrl.animateTo(
                targetOffset,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
              ),
            );
          }
        });
      }
    });
    final site = account.site;
    final showAllSemesters =
        ref.watch(appSecurityConfigProvider).value?.showAllSemesters ??
            false;
    final summariesAsync = ref.watch(
      courseSummariesProvider(
        (siteId: site.id, currentOnly: !showAllSemesters),
      ),
    );
    final tasksAsync = ref.watch(
      siteTasksProvider((siteId: site.id, currentOnly: true)),
    );
    final q = _query.trim().toLowerCase();
    final isSearching = q.isNotEmpty;
    final searchTasksAsync = (isSearching && showAllSemesters)
        ? ref.watch(siteTasksProvider((siteId: site.id, currentOnly: false)))
        : tasksAsync;

    final courses = summariesAsync.asData?.value ?? const <CourseSummary>[];
    final tasks = (isSearching
            ? searchTasksAsync.asData?.value
            : tasksAsync.asData?.value) ??
        const <CourseTaskWithCourse>[];

    final nowMs = DateTime.now().millisecondsSinceEpoch;

    final filteredCourses = q.isEmpty
        ? courses
        : courses
            .where(
              (c) =>
                  c.course.fullname.toLowerCase().contains(q) ||
                  c.course.shortname.toLowerCase().contains(q) ||
                  (c.nextDueTitle?.toLowerCase().contains(q) ?? false),
            )
            .toList(growable: false);

    final sortedTasks = List<CourseTaskWithCourse>.of(
      q.isEmpty
          ? tasks
          : tasks.where(
              (t) =>
                  t.item.title.toLowerCase().contains(q) ||
                  t.course.fullname.toLowerCase().contains(q),
            ),
    )..sort((a, b) {
        int rank(CourseTaskWithCourse t) {
          if (!t.item.isCompleted &&
              t.item.dueAt != null &&
              t.item.dueAt! >= nowMs) {
            return 0;
          }
          if (!t.item.isCompleted && t.item.dueAt != null) return 1;
          if (!t.item.isCompleted) return 2;
          return 3;
        }

        final r = rank(a).compareTo(rank(b));
        if (r != 0) return r;
        return (a.item.dueAt ?? 0).compareTo(b.item.dueAt ?? 0);
      });

    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final collapseDuration = reducedMotion
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 260);
    final switchDuration =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 180);

    final semCode = courses
            .where((c) => c.course.isCurrentSemester)
            .map((c) => c.course.semesterCode)
            .firstWhere((c) => c != null && c.isNotEmpty, orElse: () => null) ??
        courses
            .map((c) => c.course.semesterCode)
            .firstWhere((c) => c != null && c.isNotEmpty, orElse: () => null);
    final l10n = context.l10n;
    final headerSubtitle = semCode != null
        ? SiteCourse.formatSemesterYearLabel(semCode, l10n)
        : (account.isLoggedIn
            ? account.profileDisplayName
            : l10n.homeSubtitle);

    final onHomeTab = ref.watch(spadaTabProvider) == 0;
    final canPopFromHome =
        !onHomeTab || (!isSearching && !_searchFocusNode.hasFocus);

    return PopScope(
      canPop: canPopFromHome,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && onHomeTab && (isSearching || _searchFocusNode.hasFocus)) {
          _exitSearchMode();
        }
      },
      child: SoftBounceRefreshScrollView(
        controller: _scrollCtrl,
        handoffToHeaderSpinner: true,
      onRefresh: () => _syncNow(site, isLoggedIn: account.isLoggedIn),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        MediaQuery.paddingOf(context).top + 24,
        AppSpacing.lg,
        AppSpacing.navbarClearance(context),
      ),
      children: [
        // Header bersih tanpa burger button & tanpa avatar (`design.md` override).
        StaggerCascadeItem(
          index: 0,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'SPADA UPNYK',
                      maxLines: 1,
                      softWrap: false,
                      style: AppTextStyles.homeBrandTitle.copyWith(
                        color: context.palette.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    headerSubtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: context.palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Consumer(
              builder: (context, ref, _) {
                final unread = ref
                        .watch(unreadInboxCountProvider(site.id))
                        .asData
                        ?.value ??
                    0;
                return SoftCircleIconButton(
                  key: const ValueKey<String>('home_notif_inbox_btn'),
                  icon: AppIcons.bellOutline,
                  tooltip: unread > 0
                      ? l10n.notifInboxUnreadLabel(unread)
                      : l10n.notifInboxLabel,
                  showBadgeDot: unread > 0,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => NotificationInboxScreen(site: site),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        ),

          const SizedBox(height: 24),

          // Search Bar "05 GLOW" (5-Layer Optical Bloom) dengan ruang bebas
          // pendar di sekeliling kapsul tanpa terpotong.
          StaggerCascadeItem(
            index: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: PillSearchBar(
              key: const ValueKey<String>('home-pill-search-bar'),
              controller: _searchCtrl,
              focusNode: _searchFocusNode,
              hintText: l10n.searchBarHint,
              voiceListening: _voiceListening,
              onVoiceSearch: _startVoiceSearch,
              onChanged: (v) => setState(() => _query = v),
              onClear: () => setState(() {
                if (_searchCtrl.text.isNotEmpty) {
                  _searchCtrl.value = const TextEditingValue(
                    text: '',
                    selection: TextSelection.collapsed(offset: 0),
                    composing: TextRange.empty,
                  );
                }
                _query = '';
              }),
            ),
          ),
          ),
          const SizedBox(height: 10),

          // Saat pengguna mencari mata kuliah, elemen akses cepat & ringkasan tenggat
          // menutup halus sehingga daftar hasil pencarian langsung naik tepat di bawah
          // kolom pencarian.
          AnimatedSize(
            duration: collapseDuration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            clipBehavior: Clip.hardEdge,
            child: AnimatedSwitcher(
              duration: switchDuration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: isSearching
                  ? const SizedBox.shrink(
                      key: ValueKey<String>('home-search-collapsed'),
                    )
                  : Column(
                      key: const ValueKey<String>('home-browse-sections'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 18),

                        // Banner Portal Website SPADA penuh-lebar dengan aksen
                        // pastel lembut bergerak di sisi kanan.
                        StaggerCascadeItem(
                          index: 2,
                          child: SpadaPortalBannerCard(
                          key: TutorialTargets.keyOf(
                            TutorialTargetId.homePortalCard,
                          ),
                          onTap: () {
                            ref
                                .read(tutorialProvider.notifier)
                                .completeStep(TutorialStep.prePortalWeb);
                            if (account.isLoggedIn) {
                              unawaited(_openBrowser(site));
                            } else {
                              unawaited(
                                showSpadaLoginRequiredDialog(
                                  context: context,
                                  ref: ref,
                                  site: site,
                                  targetUrl: site.baseUrl,
                                  openTargetAfterLogin: true,
                                ),
                              );
                            }
                          },
                        ),
                        ),

                        const SizedBox(height: 22),

                        // Seksi Deadline Prioritas di luar kartu, sejajar gaya Mata Kuliah Aktif.
                        SectionHeadingRow(
                          title: l10n.priorityDeadlines,
                          actionLabel: l10n.seeAll,
                          onAction: () => _openCourses(
                            site,
                            isLoggedIn: account.isLoggedIn,
                            initialTab: 1,
                          ),
                        ),
                        const SizedBox(height: 6),
                        ListenableBuilder(
                          listenable: Listenable.merge(<Listenable>[
                            SpadaSyncSessionManager.isRunning,
                            SpadaSyncSessionManager.isQuietSyncing,
                          ]),
                          builder: (context, _) {
                            final syncingNow = _syncing ||
                                SpadaSyncSessionManager.isRunning.value ||
                                SpadaSyncSessionManager.isQuietSyncing.value;
                            final pendingTasks = sortedTasks
                                .where((t) => !t.item.isCompleted)
                                .toList(growable: false);
                            final visiblePending =
                                pendingTasks.take(2).toList(growable: false);
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (!mounted) return;
                              ref
                                  .read(tutorialProvider.notifier)
                                  .updateHomeContext(
                                    hasPendingDeadline:
                                        visiblePending.isNotEmpty,
                                  );
                            });

                            if (tasksAsync.hasError && sortedTasks.isEmpty) {
                              return SoftCard(
                                radius: AppRadii.cardRound,
                                padding: const EdgeInsets.all(16),
                                child: _InlineRetryBox(
                                  message: l10n.failedLoadTasks,
                                  onRetry: () async {
                                    await ref
                                        .read(appDatabaseProvider)
                                        .reopen();
                                    _invalidateAcademic(site.id);
                                  },
                                ),
                              );
                            }

                            final showInitialDeadlineSkeleton =
                                !syncingNow &&
                                    tasksAsync.isLoading &&
                                    sortedTasks.isEmpty;
                            final showStreamingSkeleton =
                                syncingNow && visiblePending.length < 2;

                            if (visiblePending.isEmpty &&
                                !showStreamingSkeleton &&
                                !showInitialDeadlineSkeleton) {
                              return StaggerCascadeItem(
                                index: 3,
                                child: KeyedSubtree(
                                  key: TutorialTargets.keyOf(
                                    TutorialTargetId.homeDeadlineTarget,
                                  ),
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => ref
                                        .read(tutorialProvider.notifier)
                                        .completeStep(
                                          TutorialStep.postHomeDeadlineLongPress,
                                        ),
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: context.palette.surfaceCard,
                                          borderRadius: BorderRadius.circular(
                                            AppRadii.cardRound,
                                          ),
                                          border: Border.all(
                                            color: context
                                                .palette.portalBannerBorder,
                                            width: 1,
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.all(18),
                                          child: Text(
                                            sortedTasks.isEmpty
                                                ? l10n.noTasksPullRefresh
                                                : l10n.allTasksCompletedThisTerm,
                                            style: AppTextStyles.body.copyWith(
                                              color:
                                                  context.palette.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }

                            return StaggerCascadeItem(
                              index: 3,
                              child: SkeletonCascadeSwitcher(
                                isLoading: showInitialDeadlineSkeleton,
                                skeleton: const SpadaShimmer(
                                  key: ValueKey<String>('home-deadline-skeleton'),
                                  child: DeadlineCardSkeleton(),
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (var i = 0;
                                        i < visiblePending.length;
                                        i++)
                                      Builder(
                                        builder: (context) {
                                          final t = visiblePending[i];
                                          return StaggerCascadeItem(
                                            index: i,
                                            child: LiveRevealItem(
                                              key: ValueKey<String>(
                                                'home_deadline_reveal_${t.item.id}',
                                              ),
                                              animate: syncingNow,
                                              child: KeyedSubtree(
                                                key: i == 0
                                                    ? TutorialTargets.keyOf(
                                                        TutorialTargetId
                                                            .homeDeadlineTarget,
                                                      )
                                                    : null,
                                                child: PriorityDeadlineCard(
                                                  key: ValueKey<String>(
                                                    'home_deadline_card_${t.item.id}',
                                                  ),
                                                  entry: t,
                                                  nowMs: nowMs,
                                                  onLongPress:
                                                      canShowManualDoneToggle(
                                                    t.item,
                                                  )
                                                          ? (cardRect) =>
                                                              unawaited(
                                                                _openDeadlineFocusOverlay(
                                                                  site,
                                                                  t,
                                                                  nowMs: nowMs,
                                                                  cardRect:
                                                                      cardRect,
                                                                  isLoggedIn:
                                                                      account
                                                                          .isLoggedIn,
                                                                ),
                                                              )
                                                          : null,
                                                  onTap: () {
                                                    if (ref
                                                            .read(
                                                              tutorialProvider,
                                                            )
                                                            .step ==
                                                        TutorialStep
                                                            .postHomeDeadlineLongPress) {
                                                      ScaffoldMessenger.maybeOf(
                                                        context,
                                                      )?.showSnackBar(
                                                        SnackBar(
                                                          content: Text(
                                                            l10n.longPressDeadlineHint,
                                                          ),
                                                        ),
                                                      );
                                                      return;
                                                    }
                                                    if (account.isLoggedIn) {
                                                      unawaited(
                                                        _openBrowser(
                                                          site,
                                                          url: t.item.itemUrl ??
                                                              t.course.viewUrl,
                                                          courseId: t.course.id,
                                                        ),
                                                      );
                                                    } else {
                                                      unawaited(
                                                        showSpadaLoginRequiredDialog(
                                                          context: context,
                                                          ref: ref,
                                                          site: site,
                                                          targetUrl:
                                                              t.item.itemUrl ??
                                                                  t.course
                                                                      .viewUrl,
                                                          openTargetAfterLogin:
                                                              true,
                                                        ),
                                                      );
                                                    }
                                                  },
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    if (showStreamingSkeleton)
                                      const SpadaShimmer(
                                        key: ValueKey<String>(
                                          'home-deadline-skeleton',
                                        ),
                                        child: DeadlineCardSkeleton(),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
            ),
          ),

          const SizedBox(height: 18),

          // Daftar Progress Matkul & Hasil Pencarian langsung di atas `--bg-canvas`.
          if (!isSearching) ...[
            ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[
                SpadaSyncSessionManager.isRunning,
                SpadaSyncSessionManager.isQuietSyncing,
              ]),
              builder: (context, _) {
                final syncingNow = _syncing ||
                    SpadaSyncSessionManager.isRunning.value ||
                    SpadaSyncSessionManager.isQuietSyncing.value;
                final readyCourses = syncingNow
                    ? filteredCourses
                        .where((c) => c.course.baselineSyncedAt != null)
                        .toList(growable: false)
                    : filteredCourses;
                final hasPendingCourses = syncingNow &&
                    (filteredCourses.isEmpty ||
                        readyCourses.length < filteredCourses.length);
                final showInitialSkeleton =
                    !syncingNow && summariesAsync.isLoading && courses.isEmpty;
                final shownCount =
                    syncingNow ? readyCourses.length : courses.length;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  ref
                      .read(tutorialProvider.notifier)
                      .updateHomeContext(hasCourseCard: readyCourses.isNotEmpty);
                });

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionHeadingRow(
                      title: showAllSemesters
                          ? l10n.allCoursesTitle
                          : l10n.activeCoursesTitle,
                      trailingText: shownCount > 0
                          ? l10n.coursesAvailableCount(shownCount)
                          : null,
                      trailingAccent: true,
                    ),
                    const SizedBox(height: 14),
                    if (summariesAsync.hasError && courses.isEmpty)
                      _InlineRetryBox(
                        message: l10n.failedLoadCoursesDb,
                        onRetry: () async {
                          await ref.read(appDatabaseProvider).reopen();
                          _invalidateAcademic(site.id);
                        },
                      )
                    else if (readyCourses.isEmpty &&
                        !hasPendingCourses &&
                        !showInitialSkeleton)
                      SoftCard(
                        key: TutorialTargets.keyOf(
                          TutorialTargetId.homeCourseTarget,
                        ),
                        onTap: () => ref
                            .read(tutorialProvider.notifier)
                            .completeStep(TutorialStep.postHomeCourseCard),
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.noSyncedDataTitle,
                              style: AppTextStyles.cardTitle.copyWith(
                                color: context.palette.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              l10n.noSyncedDataDesc,
                              style: AppTextStyles.body.copyWith(
                                color: context.palette.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 14),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final openBtn = OutlinedButton(
                                  onPressed: () => account.isLoggedIn
                                      ? _openBrowser(site)
                                      : startSpadaLoginFlow(
                                          context: context,
                                          ref: ref,
                                          site: site,
                                          targetUrl: site.baseUrl,
                                          openTargetAfterLogin: true,
                                        ),
                                  child: Text(
                                    l10n.openSpada,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                );
                                final syncBtn = FilledButton(
                                  onPressed: _syncing
                                      ? null
                                      : () => _syncNow(
                                            site,
                                            isLoggedIn: account.isLoggedIn,
                                          ),
                                  child: Text(
                                    l10n.syncNow,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                );
                                if (constraints.maxWidth < 250) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      openBtn,
                                      const SizedBox(height: 8),
                                      syncBtn,
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    Expanded(child: openBtn),
                                    const SizedBox(width: 10),
                                    Expanded(child: syncBtn),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      )
                    else
                      SkeletonCascadeSwitcher(
                        isLoading: showInitialSkeleton,
                        skeleton: const SpadaShimmer(
                          key: ValueKey<String>('home-courses-skeleton'),
                          child: CourseBannerCardSkeleton(),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < readyCourses.length; i++)
                              StaggerCascadeItem(
                                index: i,
                                child: LiveRevealItem(
                                  key: ValueKey<String>(
                                    'home_course_reveal_${readyCourses[i].course.id}',
                                  ),
                                  animate: syncingNow,
                                  child: KeyedSubtree(
                                    key: i == 0
                                        ? TutorialTargets.keyOf(
                                            TutorialTargetId.homeCourseTarget,
                                          )
                                        : null,
                                    child: _buildCourseProgressRow(
                                      context,
                                      site: site,
                                      summary: readyCourses[i],
                                      index: i,
                                      nowMs: nowMs,
                                      isLoggedIn: account.isLoggedIn,
                                      showSemesterTag: showAllSemesters,
                                    ),
                                  ),
                                ),
                              ),
                            if (hasPendingCourses)
                              const SpadaShimmer(
                                key: ValueKey<String>('home-courses-skeleton'),
                                child: CourseBannerCardSkeleton(),
                              ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ] else ...[
            if (filteredCourses.isEmpty && sortedTasks.isEmpty) ...[
              SectionHeadingRow(
                title: l10n.searchResultsCount(0),
                actionLabel: l10n.reset,
                onAction: _exitSearchMode,
              ),
              const SizedBox(height: 6),
              SoftCard(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.noSearchMatches(q),
                      style: AppTextStyles.cardTitle.copyWith(
                        color: context.palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.tryAnotherKeyword,
                      style: AppTextStyles.body.copyWith(
                        color: context.palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              if (filteredCourses.isNotEmpty) ...[
                SectionHeadingRow(
                  title: l10n.searchResultsCount(filteredCourses.length),
                  actionLabel: l10n.reset,
                  onAction: _exitSearchMode,
                ),
                const SizedBox(height: 6),
                for (var i = 0; i < filteredCourses.length; i++)
                  _buildCourseProgressRow(
                    context,
                    site: site,
                    summary: filteredCourses[i],
                    index: i,
                    nowMs: nowMs,
                    isLoggedIn: account.isLoggedIn,
                    showSemesterTag: showAllSemesters,
                  ),
              ],
              if (sortedTasks.isNotEmpty) ...[
                if (filteredCourses.isNotEmpty) const SizedBox(height: 18),
                SectionHeadingRow(
                  title: filteredCourses.isEmpty
                      ? l10n.relatedTasksCount(sortedTasks.length)
                      : l10n.relatedTasksTitle,
                  actionLabel: filteredCourses.isEmpty ? l10n.reset : null,
                  onAction: filteredCourses.isEmpty ? _exitSearchMode : null,
                  trailingText: filteredCourses.isNotEmpty
                      ? l10n.coursesAvailableCount(sortedTasks.length)
                      : null,
                  trailingAccent: true,
                ),
                const SizedBox(height: 10),
                for (var i = 0; i < sortedTasks.length; i++)
                  PriorityDeadlineCard(
                    key: ValueKey<String>(
                      'home_search_task_card_${sortedTasks[i].item.id}',
                    ),
                    entry: sortedTasks[i],
                    nowMs: nowMs,
                    compact: true,
                    showCourseName: true,
                    onTap: () => account.isLoggedIn
                        ? _openBrowser(
                            site,
                            url: sortedTasks[i].item.itemUrl ??
                                sortedTasks[i].course.viewUrl,
                            courseId: sortedTasks[i].course.id,
                          )
                        : showSpadaLoginRequiredDialog(
                            context: context,
                            ref: ref,
                            site: site,
                            targetUrl: sortedTasks[i].item.itemUrl ??
                                sortedTasks[i].course.viewUrl,
                            openTargetAfterLogin: true,
                          ),
                    onLongPress: canShowManualDoneToggle(sortedTasks[i].item)
                        ? (rect) => unawaited(
                              _openDeadlineFocusOverlay(
                                site,
                                sortedTasks[i],
                                nowMs: nowMs,
                                cardRect: rect,
                                isLoggedIn: account.isLoggedIn,
                              ),
                            )
                        : null,
                  ),
              ],
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildCourseProgressRow(
    BuildContext context, {
    required SiteProfile site,
    required CourseSummary summary,
    required int index,
    required int nowMs,
    required bool isLoggedIn,
    required bool showSemesterTag,
  }) {
    final c = summary.course;
    final cardAccent = resolveCourseAccentColor(summary, index);
    return CourseBannerCard(
      summary: summary,
      accentColor: cardAccent,
      nowMs: nowMs,
      showSemesterTag: showSemesterTag,
      onTap: () => _openCourseDetail(
        site,
        c.id,
        isLoggedIn: isLoggedIn,
        accentColor: cardAccent,
      ),
    );
  }
}

class _InlineRetryBox extends StatelessWidget {
  const _InlineRetryBox({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.dangerBg,
        borderRadius: BorderRadius.circular(AppRadii.thumb),
      ),
      child: Row(
        children: [
          AppSvgIcon(
            AppIcons.warning,
            size: 18,
            color: p.dangerFg,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: AppTextStyles.body.copyWith(color: p.dangerFg),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: Text(context.l10n.retry),
          ),
        ],
      ),
    );
  }
}

class _HomeErrorView extends StatelessWidget {
  const _HomeErrorView({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SoftCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CategoryBadge(
                icon: AppIcons.warning,
                color: p.accentPink,
                size: 48,
                iconSize: 22,
              ),
              const SizedBox(height: 12),
              Text(
                context.l10n.reloadingLocalDb,
                style: AppTextStyles.cardTitle.copyWith(color: p.textPrimary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                message,
                style: AppTextStyles.body.copyWith(color: p.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              PrimaryGradientButton(
                label: context.l10n.reloadTitle,
                icon: AppIcons.sync,
                onPressed: onRetry,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

