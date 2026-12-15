import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/secure_vault_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/attendance_schedule.dart';
import '../../data/models/course_item.dart';
import '../../data/models/course_summary.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/spada_session_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/notification_sound_sheet.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_auth_dialogs.dart';
import '../widgets/spada_sync_dialog.dart';
import 'browser_screen.dart';
import 'course_detail_screen.dart';

/// Layar pemantauan mata kuliah aktif semester, seluruh semester lampau,
/// daftar & hitung mundur deadline tugas, serta jadwal presensi.
class CoursesScreen extends ConsumerStatefulWidget {
  const CoursesScreen({
    super.key,
    required this.site,
    this.initialTab = 0,
  });

  final SiteProfile site;
  final int initialTab;

  @override
  ConsumerState<CoursesScreen> createState() => _CoursesScreenState();
}

class _CoursesScreenState extends ConsumerState<CoursesScreen> {
  bool _syncing = false;
  bool _autoSyncAttempted = false;
  bool _initialCheckDone = false;
  bool _pastLoadedOnce = false;
  String? _selectedSemesterCode;

  bool get _showAllSemesters =>
      ref.read(appSecurityConfigProvider).value?.showAllSemesters ??
      false;

  @override
  void initState() {
    super.initState();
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
    final pastCourses = existing.where((c) => !c.isCurrentSemester).toList();
    if (pastCourses.isNotEmpty &&
        pastCourses.every((c) => c.baselineSyncedAt != null)) {
      _pastLoadedOnce = true;
    }
    _initialCheckDone = true;
    final isLoggedIn = ref.read(spadaAccountProvider).asData?.value.isLoggedIn ??
        (widget.site.authStatus == AuthStatus.active);
    if (!isLoggedIn) return;
    if (existing.isEmpty && !_autoSyncAttempted) {
      _autoSyncAttempted = true;
      await _syncNow(
        silentOnAuthError: true,
        includePastSemesters: config.showAllSemesters,
      );
    } else if (config.showAllSemesters && !_pastLoadedOnce) {
      await _ensurePastLoaded();
    }
  }

  Future<void> _ensurePastLoaded() async {
    if (_pastLoadedOnce || _syncing) return;
    await _syncNow(
      silentOnAuthError: true,
      forceFullScan: false,
      includePastSemesters: true,
    );
    _pastLoadedOnce = true;
  }

  Future<void> _syncNow({
    bool silentOnAuthError = false,
    bool forceFullScan = true,
    bool? includePastSemesters,
  }) async {
    if (SpadaSyncSessionManager.hasActiveSync) {
      await reopenActiveSpadaSyncDialog(context);
      return;
    }
    if (_syncing) return;
    final fetchPast = includePastSemesters ?? _showAllSemesters;
    setState(() => _syncing = true);
    try {
      final res = await runSpadaSyncWithDialog(
        context: context,
        ref: ref,
        site: widget.site,
        forceFullScan: forceFullScan,
        includePastSemesters: fetchPast,
        silentOnAuthError: silentOnAuthError,
        triggerReason: fetchPast
            ? 'Mengambil semua mata kuliah dan arsip semester...'
            : 'Mengambil mata kuliah semester aktif...',
        onLoginPressed: () => startSpadaLoginFlow(
          context: context,
          ref: ref,
          site: widget.site,
        ),
        onOpenBrowser: () => _openUrl(widget.site.baseUrl),
      );
      if (res != null && res.ok && fetchPast) _pastLoadedOnce = true;
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _invalidateProviders() {
    invalidateSpadaAcademicProviders(ref, widget.site.id);
  }

  Future<void> _openUrl(String url) async {
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: widget.site, initialUrl: url),
      ),
    );
    if (!mounted) return;
    await syncIfMissingAfterBrowserReturn(
      context: context,
      ref: ref,
      site: widget.site,
      authenticated: authenticated ?? false,
    );
  }

  Future<void> _openDetail(String courseId) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CourseDetailScreen(
          site: widget.site,
          courseId: courseId,
        ),
      ),
    );
    if (mounted) _invalidateProviders();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<AppSecurityConfig>>(
      appSecurityConfigProvider,
      (prev, next) {
        if (prev == null || !prev.hasValue || !next.hasValue) return;
        final prevAll = prev.value!.showAllSemesters;
        final nextAll = next.value!.showAllSemesters;
        if (!nextAll && _selectedSemesterCode != null) {
          setState(() => _selectedSemesterCode = null);
        }
        if (_initialCheckDone &&
            nextAll &&
            !prevAll &&
            !_pastLoadedOnce &&
            !_syncing) {
          final isLoggedIn =
              ref.read(spadaAccountProvider).asData?.value.isLoggedIn ??
                  (widget.site.authStatus == AuthStatus.active);
          if (isLoggedIn) {
            unawaited(_ensurePastLoaded());
          }
        }
      },
    );

    final showAllSemesters =
        ref.watch(appSecurityConfigProvider).value?.showAllSemesters ??
            false;
    final currentOnly = !showAllSemesters;
    final key = (siteId: widget.site.id, currentOnly: currentOnly);
    final summariesAsync = ref.watch(courseSummariesProvider(key));
    // Daftar deadline selalu khusus semester aktif agar tugas semester lampau
    // atau yang sudah diarsipkan saat ganti semester tidak bocor.
    final tasksAsync = ref.watch(
      siteTasksProvider((siteId: widget.site.id, currentOnly: true)),
    );
    final schedulesAsync = ref.watch(siteSchedulesProvider(widget.site.id));

    return DefaultTabController(
      length: 3,
      initialIndex: widget.initialTab.clamp(0, 2),
      child: Scaffold(
        backgroundColor: AppColors.bgCanvas,
        appBar: AppBar(
          backgroundColor: AppColors.bgCanvas,
          leading: IconButton(
            tooltip: 'Kembali',
            icon: const AppSvgIcon(AppIcons.back, size: 22),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          title: const Text(
            'Matkul & Tugas',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              tooltip: 'Pengaturan notifikasi',
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  showNotificationSoundSettingsSheet(context, ref, widget.site),
              icon: const AppSvgIcon(AppIcons.bellRing, size: 20),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: SpadaSyncSessionManager.isRunning,
              builder: (context, globalSyncing, _) {
                final busy = _syncing || globalSyncing;
                return IconButton(
                  tooltip: busy
                      ? 'Lihat progres sinkronisasi SPADA'
                      : 'Sinkron sekarang',
                  visualDensity: VisualDensity.compact,
                  onPressed: busy
                      ? () => reopenActiveSpadaSyncDialog(context)
                      : () => _syncNow(),
                  icon: busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const AppSvgIcon(AppIcons.sync, size: 20),
                );
              },
            ),
          ],
          bottom: const TabBar(
            indicatorColor: AppColors.accentBlue,
            labelColor: AppColors.accentBlue,
            unselectedLabelColor: AppColors.textSecondary,
            dividerColor: AppColors.dividerSoft,
            tabs: [
              Tab(text: 'Mata Kuliah'),
              Tab(text: 'Deadline'),
              Tab(text: 'Presensi'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (_syncing)
              const LinearProgressIndicator(
                minHeight: 2,
                color: AppColors.accentBlue,
                backgroundColor: AppColors.trackEmpty,
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildCoursesTab(summariesAsync, currentOnly: currentOnly),
                  _buildDeadlinesTab(tasksAsync),
                  _buildSchedulesTab(schedulesAsync),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDbErrorView(Object error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SoftCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Gagal memuat: $error', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  await ref.read(appDatabaseProvider).reopen();
                  _invalidateProviders();
                },
                child: const Text('Coba lagi'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCoursesTab(
    AsyncValue<List<CourseSummary>> async, {
    required bool currentOnly,
  }) {
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _buildDbErrorView(e),
      data: (list) {
        if (list.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: SoftCard(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CategoryBadge(
                      icon: AppIcons.book,
                      color: AppColors.accentBlue,
                      size: 48,
                      iconSize: 22,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Belum ada data mata kuliah tersinkron.\n'
                      'Pastikan Anda sudah login SPADA lalu ketuk Sinkron.',
                      textAlign: TextAlign.center,
                      style: AppTextStyles.body,
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      children: [
                        OutlinedButton(
                          onPressed: () => _openUrl(widget.site.baseUrl),
                          child: const Text('Buka SPADA'),
                        ),
                        FilledButton(
                          onPressed: _syncing ? null : () => _syncNow(),
                          child: const Text('Sinkron sekarang'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final discoveredSemesters = <String>{
          for (final s in list)
            if (s.course.semesterCode != null &&
                s.course.semesterCode!.isNotEmpty)
              s.course.semesterCode!,
        }.toList()
          ..sort((a, b) => b.compareTo(a));
        final activeFilterCode = !currentOnly &&
                _selectedSemesterCode != null &&
                discoveredSemesters.contains(_selectedSemesterCode)
            ? _selectedSemesterCode
            : null;
        final filtered = activeFilterCode == null
            ? list
            : list
                .where((s) => s.course.semesterCode == activeFilterCode)
                .toList(growable: false);

        final semCode = filtered
            .map((e) => e.course.semesterCode)
            .firstWhere((c) => c != null && c.isNotEmpty, orElse: () => null);
        final totalPending =
            filtered.fold<int>(0, (acc, e) => acc + e.pendingTasks);

        return RefreshIndicator(
          onRefresh: _syncNow,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              14,
              16,
              AppSpacing.subPageBottomPadding(context),
            ),
            itemCount: filtered.length + 1,
            itemBuilder: (context, idx) {
              if (idx == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          StatusPill(
                            icon: AppIcons.book,
                            label: !currentOnly && activeFilterCode == null
                                ? '${discoveredSemesters.length} semester · ${filtered.length} matkul'
                                : '${semCode != null ? SiteCourse.formatSemesterLabel(semCode) : 'Aktif'} · ${filtered.length} matkul',
                            tone: StatusTone.info,
                          ),
                          StatusPill(
                            icon: AppIcons.assignment,
                            label: '$totalPending tugas belum selesai',
                            tone: totalPending > 0
                                ? StatusTone.warning
                                : StatusTone.success,
                          ),
                        ],
                      ),
                      if (!currentOnly && discoveredSemesters.length > 1) ...[
                        const SizedBox(height: 10),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text('Semua (${list.length})'),
                                  selected: activeFilterCode == null,
                                  side: BorderSide.none,
                                  backgroundColor: AppColors.surfaceInput,
                                  selectedColor: AppColors.infoBg,
                                  onSelected: (_) => setState(
                                    () => _selectedSemesterCode = null,
                                  ),
                                ),
                              ),
                              for (final code in discoveredSemesters)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    label: Text(
                                      SiteCourse.formatSemesterLabel(code),
                                    ),
                                    selected: activeFilterCode == code,
                                    side: BorderSide.none,
                                    backgroundColor: AppColors.surfaceInput,
                                    selectedColor: AppColors.infoBg,
                                    onSelected: (_) => setState(
                                      () => _selectedSemesterCode = code,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }
              final item = filtered[idx - 1];
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _CourseCard(
                  summary: item,
                  badgeColor: AppColors.categoryAt(idx - 1),
                  showSemesterBadge: !currentOnly,
                  onTap: () => _openDetail(item.course.id),
                  onToggleMonitor: (val) async {
                    await ref
                        .read(academicRepositoryProvider)
                        .setCourseMonitorEnabled(item.course.id, val);
                    _invalidateProviders();
                  },
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildDeadlinesTab(AsyncValue<List<CourseTaskWithCourse>> async) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _buildDbErrorView(e),
      data: (raw) {
        final filteredRaw = raw
            .where((e) => e.course.isCurrentSemester)
            .toList(growable: false);
        if (filteredRaw.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Belum ada daftar tugas terdeteksi.',
                style: AppTextStyles.body,
              ),
            ),
          );
        }
        final sorted = List<CourseTaskWithCourse>.of(filteredRaw)
          ..sort((a, b) {
            int rank(CourseItem it) {
              if (!it.isSubmitted && it.dueAt != null && it.dueAt! >= nowMs) {
                return 0;
              }
              if (!it.isSubmitted && it.dueAt != null) return 1;
              if (!it.isSubmitted) return 2;
              return 3;
            }

            final rCmp = rank(a.item).compareTo(rank(b.item));
            if (rCmp != 0) return rCmp;
            return (a.item.dueAt ?? 0).compareTo(b.item.dueAt ?? 0);
          });

        return RefreshIndicator(
          onRefresh: _syncNow,
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              14,
              16,
              AppSpacing.subPageBottomPadding(context),
            ),
            itemCount: sorted.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              final entry = sorted[i];
              final it = entry.item;
              final due = it.dueAt;
              final isWithin5h = !it.isSubmitted &&
                  due != null &&
                  due > nowMs &&
                  (due - nowMs) <= const Duration(hours: 5).inMilliseconds;
              final isOverdue = !it.isSubmitted && due != null && due <= nowMs;

              final badgeColor = it.isSubmitted
                  ? AppColors.accentBlue
                  : isWithin5h
                      ? AppColors.accentPink
                      : isOverdue
                          ? AppColors.accentOrange
                          : AppColors.accentPurple;

              final iconAsset = it.isSubmitted
                  ? AppIcons.assignmentDone
                  : isWithin5h
                      ? AppIcons.clock
                      : AppIcons.assignment;

              final pill = it.isSubmitted
                  ? const StatusPill(label: 'Selesai', tone: StatusTone.success)
                  : isWithin5h
                      ? const StatusPill(
                          label: '< 5 jam', tone: StatusTone.danger)
                      : isOverdue
                          ? const StatusPill(
                              label: 'Lewat', tone: StatusTone.warning)
                          : const StatusPill(
                              label: 'Aktif', tone: StatusTone.info);

              return SoftCard(
                padding: const EdgeInsets.all(14),
                onTap: () => _openUrl(it.itemUrl ?? entry.course.viewUrl),
                child: Row(
                  children: [
                    CategoryBadge(
                      icon: iconAsset,
                      color: badgeColor,
                      size: 40,
                      iconSize: 18,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            it.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.cardTitle.copyWith(fontSize: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${entry.course.fullname} · ${entry.pendingCountInCourse} blm selesai',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            due == null
                                ? (it.submissionStatus ?? 'Tanpa batas waktu')
                                : '${formatEpochReadable(due)} · ${formatCountdown(due, nowMs, isSubmitted: it.isSubmitted)}',
                            style: AppTextStyles.caption.copyWith(
                              fontWeight:
                                  isWithin5h ? FontWeight.w700 : FontWeight.w500,
                              color: isWithin5h
                                  ? AppColors.dangerFg
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    pill,
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildSchedulesTab(
    AsyncValue<List<AttendanceScheduleWithCourse>> async,
  ) {
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _buildDbErrorView(e),
      data: (list) {
        if (list.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Belum ada jadwal presensi aktif.\n'
                'Buka salah satu mata kuliah untuk mengatur jam presensi independen.',
                textAlign: TextAlign.center,
                style: AppTextStyles.body,
              ),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: _syncNow,
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              14,
              16,
              AppSpacing.subPageBottomPadding(context),
            ),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              final entry = list[i];
              final s = entry.schedule;
              return SoftCard(
                padding: const EdgeInsets.all(14),
                onTap: () => _openDetail(entry.course.id),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppColors.infoBg,
                        borderRadius: BorderRadius.circular(AppRadii.thumb),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        AttendanceSchedule.weekdayLabel(s.weekday)
                            .substring(0, 3)
                            .toUpperCase(),
                        style: const TextStyle(
                          fontFamily: AppTextStyles.fontFamily,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.infoFg,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.course.fullname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.cardTitle.copyWith(fontSize: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${s.weekdayName}, ${s.timeRangeLabel} · Ingat ${s.leadMinutes}m sebelumnya',
                            style: AppTextStyles.caption,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Buka halaman presensi',
                      icon: const AppSvgIcon(
                        AppIcons.external,
                        size: 18,
                        color: AppColors.accentBlue,
                      ),
                      onPressed: () => _openUrl(
                        entry.course.attendanceUrl ?? entry.course.viewUrl,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({
    required this.summary,
    required this.badgeColor,
    required this.showSemesterBadge,
    required this.onTap,
    required this.onToggleMonitor,
  });

  final CourseSummary summary;
  final Color badgeColor;
  final bool showSemesterBadge;
  final VoidCallback onTap;
  final ValueChanged<bool> onToggleMonitor;

  @override
  Widget build(BuildContext context) {
    final c = summary.course;
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    return SoftCard(
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CategoryBadge(
                icon: AppIcons.book,
                color: badgeColor,
                size: 40,
                iconSize: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.fullname,
                      style: AppTextStyles.cardTitle,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      c.shortname,
                      style: AppTextStyles.caption,
                    ),
                  ],
                ),
              ),
              Switch(
                value: c.monitorEnabled,
                activeThumbColor: Colors.white,
                activeTrackColor: AppColors.accentBlue,
                onChanged: onToggleMonitor,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (!c.isCurrentSemester || showSemesterBadge)
                StatusPill(
                  label: c.semesterCode != null
                      ? SiteCourse.formatSemesterLabel(c.semesterCode!)
                      : (c.isCurrentSemester
                          ? 'Semester ini'
                          : 'Semester lalu'),
                  tone: StatusTone.neutral,
                ),
              if (!c.isCurrentSemester && c.baselineSyncedAt == null)
                const StatusPill(
                  label: 'Ketuk untuk muat isi',
                  tone: StatusTone.info,
                )
              else ...[
                StatusPill(
                  icon: AppIcons.assignment,
                  label:
                      '${summary.totalTasks} tugas (${summary.pendingTasks} belum)',
                  tone: summary.pendingTasks > 0
                      ? StatusTone.warning
                      : StatusTone.success,
                ),
                StatusPill(
                  icon: AppIcons.document,
                  label: '${summary.materialCount} materi',
                  tone: StatusTone.neutral,
                ),
              ],
              StatusPill(
                icon: AppIcons.clock,
                label: '${summary.scheduleCount} jadwal',
                tone: StatusTone.neutral,
              ),
              if (summary.openAttendanceSession != null)
                const StatusPill(
                  icon: AppIcons.attendance,
                  label: 'Presensi terbuka',
                  tone: StatusTone.success,
                ),
            ],
          ),
          if (summary.nextDueAt != null && summary.nextDueTitle != null) ...[
            const SizedBox(height: 8),
            Text(
              'Deadline terdekat: ${summary.nextDueTitle} (${formatCountdown(summary.nextDueAt!, nowMs, isSubmitted: false)})',
              style: AppTextStyles.caption.copyWith(
                color: (summary.nextDueAt! - nowMs) <=
                        const Duration(hours: 5).inMilliseconds
                    ? AppColors.dangerFg
                    : AppColors.warningFg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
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

String formatCountdown(
  int dueMs,
  int nowMs, {
  required bool isSubmitted,
}) {
  if (isSubmitted) return 'Sudah dikumpulkan';
  final diff = dueMs - nowMs;
  if (diff <= 0) return 'Sudah lewat batas waktu';
  final hours = diff ~/ 3600000;
  final mins = (diff % 3600000) ~/ 60000;
  if (hours >= 24) {
    final days = hours ~/ 24;
    final remH = hours % 24;
    return 'Sisa ${days}h ${remH}j';
  }
  if (hours > 0) return 'Sisa ${hours}j ${mins}m';
  return 'Sisa ${mins}m';
}
