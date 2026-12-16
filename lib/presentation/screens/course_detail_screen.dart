import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_tokens.dart';
import '../../data/models/attendance_session.dart';
import '../../data/models/course_item.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_sync_dialog.dart';
import '../widgets/task_manual_done_button.dart';
import 'browser_screen.dart';
import 'courses_screen.dart';

/// Detail satu mata kuliah: tautan halaman SPADA, riwayat sesi presensi
/// terdeteksi, daftar tugas & deadline, serta daftar materi kuliah.
/// Pengaturan notifikasi dan suara terpusat di halaman Setting Profil.
class CourseDetailScreen extends ConsumerStatefulWidget {
  const CourseDetailScreen({
    super.key,
    required this.site,
    required this.courseId,
  });

  final SiteProfile site;
  final String courseId;

  @override
  ConsumerState<CourseDetailScreen> createState() => _CourseDetailScreenState();
}

class _CourseDetailScreenState extends ConsumerState<CourseDetailScreen> {
  bool _syncing = false;
  bool _autoSynced = false;
  final Set<String> _togglingTaskIds = <String>{};

  Future<void> _toggleManualDone(CourseItem item) async {
    if (_togglingTaskIds.contains(item.id)) return;
    final nextCompleted = !item.manualCompleted;
    setState(() => _togglingTaskIds.add(item.id));
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final res = await ref
          .read(spadaSyncServiceProvider)
          .toggleTaskManualCompletion(
            widget.site,
            item,
            completed: nextCompleted,
          );
      if (!mounted) return;
      if (res.ok) {
        ref.invalidate(courseDetailProvider(widget.courseId));
        invalidateSpadaAcademicProviders(ref, widget.site.id);
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              nextCompleted
                  ? '"${item.title}" ditandai selesai di SPADA.'
                  : 'Tanda selesai "${item.title}" dibatalkan.',
            ),
          ),
        );
      } else {
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              res.authExpired
                  ? 'Sesi SPADA habis. Silakan buka SPADA untuk masuk.'
                  : (res.errorMessage ??
                      'Gagal mengubah status selesai di SPADA.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _togglingTaskIds.remove(item.id));
    }
  }

  Future<void> _syncCourse({bool silentOnAuthError = false}) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await ref
          .read(spadaSyncServiceProvider)
          .syncCourseOnDemand(widget.site, widget.courseId);
      ref.invalidate(courseDetailProvider(widget.courseId));
      invalidateSpadaAcademicProviders(ref, widget.site.id);
      if (!mounted) return;
      if (res.authExpired && !silentOnAuthError) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Sesi SPADA habis. Silakan buka SPADA untuk masuk.'),
          ),
        );
      } else if (!res.ok && !silentOnAuthError) {
        messenger.showSnackBar(
          SnackBar(content: Text(res.errorMessage ?? 'Gagal memuat isi matkul.')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openBrowser(BuildContext context, String url) async {
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: widget.site, initialUrl: url),
      ),
    );
    BrowserScreen.takeLastVisitedUrls(widget.site.id);
    if (!mounted) return;
    ref.read(secureVaultProvider).invalidateSiteCache(widget.site.id);
    if ((authenticated ?? false) ||
        widget.site.authStatus == AuthStatus.active) {
      await _syncCourse(silentOnAuthError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(courseDetailProvider(widget.courseId));
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: AppBar(
        backgroundColor: AppColors.bgCanvas,
        leading: IconButton(
          tooltip: 'Kembali',
          icon: const AppSvgIcon(AppIcons.back, size: 22),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('Detail Mata Kuliah'),
        actions: [
          IconButton(
            tooltip: 'Muat materi & tugas matkul ini',
            onPressed: _syncing ? null : () => _syncCourse(),
            icon: _syncing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const AppSvgIcon(AppIcons.sync, size: 20),
          ),
        ],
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
            child: detailAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Gagal memuat: $e', textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () async {
                          await ref.read(appDatabaseProvider).reopen();
                          ref.invalidate(courseDetailProvider(widget.courseId));
                        },
                        icon: const AppSvgIcon(
                          AppIcons.sync,
                          size: 18,
                          color: Colors.white,
                        ),
                        label: const Text('Coba lagi'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (data) {
                if (data == null) {
                  return const Center(
                    child: Text('Mata kuliah tidak ditemukan.'),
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
                    .toList();
                final materials = data.items
                    .where((i) => i.category == CourseItemCategory.material)
                    .toList();

                return RefreshIndicator(
                  onRefresh: () => _syncCourse(),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      14,
                      14,
                      14,
                      AppSpacing.subPageBottomPadding(context),
                    ),
                    children: [
                      _CourseHeaderCard(
                        course: c,
                        onOpenCourse: () => _openBrowser(context, c.viewUrl),
                        onOpenAttendance: c.attendanceUrl == null
                            ? null
                            : () => _openBrowser(context, c.attendanceUrl!),
                      ),
                      if (data.sessions.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _DetectedSessionsCard(
                          sessions: data.sessions,
                          onOpenSessionUrl: (url) => _openBrowser(context, url),
                        ),
                      ],
                      const SizedBox(height: 12),
                      _TasksCard(
                        tasks: tasks,
                        nowMs: nowMs,
                        togglingTaskIds: _togglingTaskIds,
                        onOpenTask: (it) =>
                            _openBrowser(context, it.itemUrl ?? c.viewUrl),
                        onToggleManualDone: _toggleManualDone,
                      ),
                      const SizedBox(height: 12),
                      _MaterialsCard(
                        materials: materials,
                        onOpenMaterial: (it) =>
                            _openBrowser(context, it.itemUrl ?? c.viewUrl),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CourseHeaderCard extends StatelessWidget {
  const _CourseHeaderCard({
    required this.course,
    required this.onOpenCourse,
    this.onOpenAttendance,
  });

  final SiteCourse course;
  final VoidCallback onOpenCourse;
  final VoidCallback? onOpenAttendance;

  @override
  Widget build(BuildContext context) {
    final semesterYear =
        course.semesterCode != null && course.semesterCode!.trim().isNotEmpty
            ? SiteCourse.formatSemesterYearLabel(course.semesterCode!)
            : null;

    return SoftCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            course.fullname,
            style: AppTextStyles.sectionHeading,
          ),
          if (course.shortname.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              course.shortname.trim(),
              style: AppTextStyles.caption,
            ),
          ],
          if (semesterYear != null) ...[
            const SizedBox(height: 2),
            Text(
              semesterYear,
              style: AppTextStyles.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.textOnInput,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: onOpenCourse,
                icon: const AppSvgIcon(AppIcons.external, size: 17),
                label: const Text('Halaman Matkul'),
              ),
              if (onOpenAttendance != null)
                FilledButton.icon(
                  onPressed: onOpenAttendance,
                  icon: const AppSvgIcon(
                    AppIcons.attendance,
                    size: 17,
                    color: Colors.white,
                  ),
                  label: const Text('Buka Presensi'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DetectedSessionsCard extends StatelessWidget {
  const _DetectedSessionsCard({
    required this.sessions,
    required this.onOpenSessionUrl,
  });

  final List<AttendanceSession> sessions;
  final ValueChanged<String> onOpenSessionUrl;

  @override
  Widget build(BuildContext context) {
    return SoftCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(
          'Sesi Presensi SPADA (${sessions.length})',
          style: AppTextStyles.sectionHeading.copyWith(fontSize: 16),
        ),
        children: [
          for (final s in sessions.take(12))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(formatEpochReadable(s.startAt)),
              subtitle: Text(
                '${s.description} · Status: ${s.statusText ?? '-'}',
                style: AppTextStyles.caption,
              ),
              trailing: s.canSubmitNow && s.submitUrl != null
                  ? TextButton(
                      onPressed: () => onOpenSessionUrl(s.submitUrl!),
                      child: const Text('Isi Sekarang'),
                    )
                  : null,
            ),
        ],
      ),
    );
  }
}

class _TasksCard extends StatelessWidget {
  const _TasksCard({
    required this.tasks,
    required this.nowMs,
    required this.togglingTaskIds,
    required this.onOpenTask,
    required this.onToggleManualDone,
  });

  final List<CourseItem> tasks;
  final int nowMs;
  final Set<String> togglingTaskIds;
  final ValueChanged<CourseItem> onOpenTask;
  final ValueChanged<CourseItem> onToggleManualDone;

  @override
  Widget build(BuildContext context) {
    final pending = tasks.where((t) => !t.isCompleted).length;
    return SoftCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Tugas & Kuis (${tasks.length} total · $pending belum selesai)',
            style: AppTextStyles.sectionHeading,
          ),
          const SizedBox(height: 10),
          if (tasks.isEmpty)
            const Text(
              'Belum ada tugas atau kuis pada mata kuliah ini.',
              style: AppTextStyles.body,
            )
          else
            for (final t in tasks)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      onTap: () => onOpenTask(t),
                      leading: CategoryBadge(
                        icon: t.isCompleted
                            ? AppIcons.assignmentDone
                            : AppIcons.assignment,
                        color: t.isCompleted
                            ? AppColors.accentBlue
                            : AppColors.accentOrange,
                        size: 36,
                        iconSize: 17,
                      ),
                      title: Text(t.title, style: AppTextStyles.cardTitle),
                      subtitle: Text(
                        [
                          if (t.dueAt != null)
                            'Deadline: ${formatEpochReadable(t.dueAt!)} (${formatCountdown(t.dueAt!, nowMs, isSubmitted: t.isSubmitted, isManualDone: t.isMarkedDoneOnly)})',
                          if (t.isMarkedDoneOnly)
                            'Status: Ditandai selesai'
                          else if (t.submissionStatus != null)
                            'Status: ${t.submissionStatus}',
                          if (t.reminded5hAt != null) 'Pengingat H-5j terkirim',
                          if (t.remindedClosedAt != null && !t.isCompleted)
                            (t.dueAt != null && t.remindedClosedAt! > t.dueAt!)
                                ? 'Notif tutup terkirim'
                                : 'Lewat sebelum dipantau',
                        ].join('\n'),
                        style: AppTextStyles.caption,
                      ),
                    ),
                    if (canShowManualDoneToggle(t))
                      Padding(
                        padding: const EdgeInsets.only(left: 48),
                        child: TaskManualDoneButton(
                          key: ValueKey<String>('detail_mark_done_${t.id}'),
                          completed: t.manualCompleted,
                          busy: togglingTaskIds.contains(t.id),
                          completedLabel: 'Ditandai selesai · Batal',
                          onPressed: () => onToggleManualDone(t),
                        ),
                      ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _MaterialsCard extends StatelessWidget {
  const _MaterialsCard({
    required this.materials,
    required this.onOpenMaterial,
  });

  final List<CourseItem> materials;
  final ValueChanged<CourseItem> onOpenMaterial;

  @override
  Widget build(BuildContext context) {
    return SoftCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Materi Kuliah (${materials.length})',
            style: AppTextStyles.sectionHeading,
          ),
          const SizedBox(height: 10),
          if (materials.isEmpty)
            const Text(
              'Belum ada materi terdeteksi.',
              style: AppTextStyles.body,
            )
          else
            for (final m in materials)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                onTap: () => onOpenMaterial(m),
                leading: const CategoryBadge(
                  icon: AppIcons.document,
                  color: AppColors.accentPurple,
                  size: 34,
                  iconSize: 16,
                ),
                title: Text(
                  m.title,
                  style: AppTextStyles.cardTitle.copyWith(fontSize: 14),
                ),
                subtitle: m.sectionName == null
                    ? Text(
                        m.moduleType.toUpperCase(),
                        style: AppTextStyles.caption,
                      )
                    : Text(
                        '${m.sectionName} · ${m.moduleType.toUpperCase()}',
                        style: AppTextStyles.caption,
                      ),
              ),
        ],
      ),
    );
  }
}
