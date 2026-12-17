import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/security/log_sanitizer.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/course_item.dart';
import '../../data/models/course_summary.dart';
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
import '../widgets/spada_portal_banner_card.dart';
import '../widgets/spada_sync_dialog.dart';
import '../widgets/task_manual_done_button.dart';
import '../widgets/voice_search_sheet.dart';
import 'browser_screen.dart';
import 'course_detail_screen.dart';
import 'courses_screen.dart';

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
  String _query = '';
  bool _syncing = false;
  bool _voiceListening = false;
  final Set<String> _togglingTaskIds = <String>{};

  Future<DeadlineToggleActionResult> _executeToggleTaskDone(
    SiteProfile site,
    CourseItem item, {
    required bool completed,
  }) async {
    if (_togglingTaskIds.contains(item.id)) {
      return (
        ok: false,
        authExpired: false,
        errorMessage: 'Sedang memproses perubahan status...',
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
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          completed
              ? '"${item.title}" ditandai selesai di SPADA.'
              : 'Tanda selesai "${item.title}" dibatalkan.',
        ),
        action: completed
            ? SnackBarAction(
                label: 'Urungkan',
                textColor: AppColors.accentSky,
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
    final nextCompleted = !entry.item.manualCompleted;
    final confirmed = await showDeadlineFocusActionOverlay(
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
        const SnackBar(
          content: Text('Sesi SPADA habis. Silakan masuk kembali dulu.'),
        ),
      );
    } else {
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            res.errorMessage ?? 'Gagal mengubah status selesai di SPADA.',
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _startVoiceSearch() async {
    if (_voiceListening) return;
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
              content: const Text(
                'Izin mikrofon diperlukan untuk pencarian suara.',
              ),
              action: micStatus.isPermanentlyDenied
                  ? const SnackBarAction(
                      label: 'Pengaturan',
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
        prompt: 'Sebutkan nama mata kuliah atau tugas',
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
        builder: (_) => CourseDetailScreen(site: site, courseId: courseId),
      ),
    );
    if (mounted) _invalidateAcademic(site.id);
  }

  @override
  Widget build(BuildContext context) {
    final accountAsync = ref.watch(spadaAccountProvider);

    return accountAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _HomeErrorView(
        message: LogSanitizer.sanitizeError(e),
        onRetry: () async {
          await ref.read(appDatabaseProvider).reopen();
          ref.invalidate(spadaSiteProvider);
          ref.invalidate(spadaAccountProvider);
        },
      ),
      data: (account) => _buildBody(context, account),
    );
  }

  Widget _buildBody(BuildContext context, SpadaAccountSnapshot account) {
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

    final courses = summariesAsync.asData?.value ?? const <CourseSummary>[];
    final tasks = tasksAsync.asData?.value ?? const <CourseTaskWithCourse>[];

    final nowMs = DateTime.now().millisecondsSinceEpoch;

    final q = _query.trim().toLowerCase();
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

    final isSearching = q.isNotEmpty;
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
    final headerSubtitle = semCode != null
        ? SiteCourse.formatSemesterYearLabel(semCode)
        : (account.isLoggedIn
            ? account.profileDisplayName
            : 'Portal akademik mahasiswa UPNVYK');

    return SoftBounceRefreshScrollView(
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
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'SPADA UPNYK',
                      maxLines: 1,
                      softWrap: false,
                      style: AppTextStyles.homeBrandTitle,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    headerSubtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.bodyMedium,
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
                final globalSyncing = SpadaSyncSessionManager.isRunning.value;
                final quietSyncing =
                    SpadaSyncSessionManager.isQuietSyncing.value;
                final busy = _syncing || globalSyncing || quietSyncing;
                return SoftCircleIconButton(
                  icon: AppIcons.sync,
                  tooltip: globalSyncing
                      ? 'Lihat progres sinkronisasi SPADA'
                      : 'Sinkronkan data SPADA',
                  busy: busy,
                  spinWhenBusy: true,
                  onBusyPressed: globalSyncing
                      ? () => reopenActiveSpadaSyncDialog(context)
                      : null,
                  onPressed: () =>
                      _syncNow(site, isLoggedIn: account.isLoggedIn),
                );
              },
            ),
          ],
        ),

          const SizedBox(height: 24),

          // Search Bar "05 GLOW" (5-Layer Optical Bloom) dengan ruang bebas
          // pendar di sekeliling kapsul tanpa terpotong.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: PillSearchBar(
              controller: _searchCtrl,
              hintText: 'Cari mata kuliah atau tugas...',
              voiceListening: _voiceListening,
              onVoiceSearch: _startVoiceSearch,
              onChanged: (v) => setState(() => _query = v),
              onClear: () => setState(() {
                _searchCtrl.clear();
                _query = '';
              }),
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
                        if (!account.isLoggedIn ||
                            site.authStatus ==
                                AuthStatus.manualActionRequired) ...[
                          const SizedBox(height: 16),
                          SoftCard(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const CategoryBadge(
                                      icon: AppIcons.lock,
                                      color: AppColors.accentBlue,
                                      size: 36,
                                      iconSize: 17,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            (account.hasSavedCredentials &&
                                                    site.authStatus ==
                                                        AuthStatus
                                                            .manualActionRequired)
                                                ? 'Perlu masuk ulang ke SPADA'
                                                : 'Hubungkan akun SPADA Anda',
                                            style: AppTextStyles.cardTitle,
                                          ),
                                          const SizedBox(height: 2),
                                          const Text(
                                            'Masuk sekali di portal agar tugas, materi, dan presensi tersinkron otomatis.',
                                            style: AppTextStyles.caption,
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
                                    label: 'Masuk ke Portal SPADA',
                                    icon: AppIcons.external,
                                    onPressed: () => startSpadaLoginFlow(
                                      context: context,
                                      ref: ref,
                                      site: site,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        const SizedBox(height: 18),

                        // Banner Portal Website SPADA penuh-lebar dengan aksen
                        // pastel lembut bergerak di sisi kanan.
                        SpadaPortalBannerCard(
                          onTap: () => account.isLoggedIn
                              ? _openBrowser(site)
                              : showSpadaLoginRequiredDialog(
                                  context: context,
                                  ref: ref,
                                  site: site,
                                ),
                        ),

                        const SizedBox(height: 22),

                        // Seksi Deadline Prioritas di luar kartu, sejajar gaya Mata Kuliah Aktif.
                        SectionHeadingRow(
                          title: 'Deadline Prioritas',
                          actionLabel: 'Lihat',
                          onAction: () => _openCourses(
                            site,
                            isLoggedIn: account.isLoggedIn,
                            initialTab: 1,
                          ),
                        ),
                        const SizedBox(height: 6),
                        if (tasksAsync.isLoading && sortedTasks.isEmpty)
                          const SoftCard(
                            radius: AppRadii.cardRound,
                            padding: EdgeInsets.symmetric(vertical: 28),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (tasksAsync.hasError && sortedTasks.isEmpty)
                          SoftCard(
                            radius: AppRadii.cardRound,
                            padding: const EdgeInsets.all(16),
                            child: _InlineRetryBox(
                              message: 'Gagal memuat daftar tugas.',
                              onRetry: () async {
                                await ref.read(appDatabaseProvider).reopen();
                                _invalidateAcademic(site.id);
                              },
                            ),
                          )
                        else if (sortedTasks.where((t) => !t.item.isCompleted).isEmpty)
                          SizedBox(
                            width: double.infinity,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: AppColors.surfaceCard,
                                borderRadius:
                                    BorderRadius.circular(AppRadii.cardRound),
                                border: Border.all(
                                  color: AppColors.portalBannerBorder,
                                  width: 1,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(18),
                                child: Text(
                                  sortedTasks.isEmpty
                                      ? 'Belum ada tugas terdeteksi. Tarik ke bawah untuk sinkronisasi SPADA.'
                                      : 'Semua tugas semester ini sudah selesai atau ditutup.',
                                  style: AppTextStyles.body,
                                ),
                              ),
                            ),
                          )
                        else
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final t in sortedTasks
                                  .where((t) => !t.item.isCompleted)
                                  .take(2))
                                PriorityDeadlineCard(
                                  key: ValueKey<String>(
                                    'home_deadline_card_${t.item.id}',
                                  ),
                                  entry: t,
                                  nowMs: nowMs,
                                  onLongPress: canShowManualDoneToggle(t.item)
                                      ? (cardRect) => unawaited(
                                            _openDeadlineFocusOverlay(
                                              site,
                                              t,
                                              nowMs: nowMs,
                                              cardRect: cardRect,
                                              isLoggedIn: account.isLoggedIn,
                                            ),
                                          )
                                      : null,
                                  onTap: () => account.isLoggedIn
                                      ? _openBrowser(
                                          site,
                                          url: t.item.itemUrl ??
                                              t.course.viewUrl,
                                          courseId: t.course.id,
                                        )
                                      : showSpadaLoginRequiredDialog(
                                          context: context,
                                          ref: ref,
                                          site: site,
                                        ),
                                ),
                            ],
                          ),
                      ],
                    ),
            ),
          ),

          const SizedBox(height: 18),

          // Daftar Progress Matkul langsung di atas `--bg-canvas` (`design.md` 6E).
          SectionHeadingRow(
            title: isSearching
                ? 'Hasil Pencarian (${filteredCourses.length})'
                : (showAllSemesters
                    ? 'Semua Mata Kuliah'
                    : 'Mata Kuliah Aktif'),
            actionLabel: isSearching ? 'Reset' : null,
            onAction: isSearching
                ? () => setState(() {
                      _searchCtrl.clear();
                      _query = '';
                    })
                : null,
            trailingText: (!isSearching && courses.isNotEmpty)
                ? '${courses.length} Tersedia'
                : null,
            trailingAccent: true,
          ),
          const SizedBox(height: 6),

          if (summariesAsync.isLoading && courses.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (summariesAsync.hasError && courses.isEmpty)
            _InlineRetryBox(
              message: 'Gagal memuat mata kuliah dari database lokal.',
              onRetry: () async {
                await ref.read(appDatabaseProvider).reopen();
                _invalidateAcademic(site.id);
              },
            )
          else if (filteredCourses.isEmpty)
            SoftCard(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    q.isNotEmpty
                        ? 'Tidak ada yang cocok dengan "$q".'
                        : 'Belum ada data tersinkron.',
                    style: AppTextStyles.cardTitle,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    q.isNotEmpty
                        ? 'Ubah kata kunci pencarian untuk mencoba lagi.'
                        : 'Masuk lewat portal SPADA atau ketuk Sinkronkan untuk mengambil mata kuliah semester ini.',
                    style: AppTextStyles.body,
                  ),
                  if (q.isEmpty) ...[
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
                                ),
                          child: const Text(
                            'Buka SPADA',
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
                          child: const Text(
                            'Sinkronkan',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                        if (constraints.maxWidth < 250) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                ],
              ),
            )
          else ...[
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
          if (isSearching && sortedTasks.isNotEmpty) ...[
            const SizedBox(height: 16),
            SoftCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Tugas Terkait (${sortedTasks.length})',
                    style: AppTextStyles.sectionHeading,
                  ),
                  const SizedBox(height: 8),
                  for (final t in sortedTasks.take(5))
                    _ActivityTaskRow(
                      entry: t,
                      nowMs: nowMs,
                      onTap: () => account.isLoggedIn
                          ? _openBrowser(
                              site,
                              url: t.item.itemUrl ?? t.course.viewUrl,
                              courseId: t.course.id,
                            )
                          : showSpadaLoginRequiredDialog(
                              context: context,
                              ref: ref,
                              site: site,
                            ),
                    ),
                ],
              ),
            ),
          ],
        ],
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
    return CourseBannerCard(
      summary: summary,
      accentColor: summary.openAttendanceSession != null
          ? AppColors.accentPink
          : AppColors.categoryAt(index),
      nowMs: nowMs,
      showSemesterTag: showSemesterTag,
      onTap: () => _openCourseDetail(site, c.id, isLoggedIn: isLoggedIn),
    );
  }
}

class _ActivityTaskRow extends StatelessWidget {
  const _ActivityTaskRow({
    required this.entry,
    required this.nowMs,
    required this.onTap,
  });

  final CourseTaskWithCourse entry;
  final int nowMs;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final item = entry.item;
    final due = item.dueAt;
    final done = item.isCompleted;
    final isUrgent = !done &&
        due != null &&
        due > nowMs &&
        (due - nowMs) <= const Duration(hours: 5).inMilliseconds;
    final isOverdue = !done && due != null && due <= nowMs;

    final Color badgeColor;
    final String badgeIcon;
    final StatusPill statusPill;
    if (done) {
      badgeColor = AppColors.accentBlue;
      badgeIcon = AppIcons.assignmentDone;
      statusPill = StatusPill(
        label: item.isMarkedDoneOnly ? 'Ditandai' : 'Selesai',
        tone: StatusTone.success,
      );
    } else if (isUrgent) {
      badgeColor = AppColors.accentPink;
      badgeIcon = AppIcons.clock;
      statusPill = const StatusPill(label: '< 5 jam', tone: StatusTone.danger);
    } else if (isOverdue) {
      badgeColor = AppColors.accentOrange;
      badgeIcon = AppIcons.warning;
      statusPill = const StatusPill(label: 'Lewat', tone: StatusTone.warning);
    } else {
      badgeColor = AppColors.accentPurple;
      badgeIcon = AppIcons.assignment;
      statusPill = const StatusPill(label: 'Aktif', tone: StatusTone.info);
    }

    final dueMeta = due == null
        ? (item.isMarkedDoneOnly
            ? 'Ditandai selesai'
            : (item.submissionStatus ?? 'Tanpa tenggat'))
        : '${formatCountdown(due, nowMs, isSubmitted: item.isSubmitted, isManualDone: item.isMarkedDoneOnly)} · ${formatEpochReadable(due)}';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.thumb),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CategoryBadge(
              icon: badgeIcon,
              color: badgeColor,
              size: 36,
              iconSize: 17,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    softWrap: true,
                    style: AppTextStyles.cardTitle.copyWith(
                      fontSize: 13.5,
                      height: 1.22,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    entry.course.fullname,
                    softWrap: true,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption.copyWith(fontSize: 11.5),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    dueMeta,
                    softWrap: true,
                    style: AppTextStyles.caption.copyWith(fontSize: 11.5),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            statusPill,
          ],
        ),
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
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.dangerBg,
        borderRadius: BorderRadius.circular(AppRadii.thumb),
      ),
      child: Row(
        children: [
          const AppSvgIcon(
            AppIcons.warning,
            size: 18,
            color: AppColors.dangerFg,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: AppTextStyles.body.copyWith(color: AppColors.dangerFg),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: const Text('Coba lagi'),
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
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SoftCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CategoryBadge(
                icon: AppIcons.warning,
                color: AppColors.accentPink,
                size: 48,
                iconSize: 22,
              ),
              const SizedBox(height: 12),
              const Text(
                'Database lokal sedang dimuat ulang',
                style: AppTextStyles.cardTitle,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                message,
                style: AppTextStyles.body,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              PrimaryGradientButton(
                label: 'Muat Ulang',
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

