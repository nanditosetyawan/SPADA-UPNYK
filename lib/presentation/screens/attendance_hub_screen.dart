import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/log_sanitizer.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/attendance_session.dart';
import '../../data/models/course_summary.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/spada_session_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_auth_dialogs.dart';
import '../widgets/spada_sync_dialog.dart';
import 'browser_screen.dart';
import 'course_detail_screen.dart';
import 'courses_screen.dart';

/// Halaman `Menu 2: Presensi` yang mengumpulkan seluruh sesi presensi,
/// ringkasan rekam kehadiran (`SegmentedDonutCard`), jadwal mingguan independen,
/// dan status absen per mata kuliah aktif SPADA.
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
            ? 'Memperbarui presensi semua semester dari SPADA'
            : 'Memperbarui presensi semester aktif dari SPADA',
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

  Future<void> _openUrl(SiteProfile site, String url) async {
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
    );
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
    if (mounted) _invalidateAll(site.id);
  }

  static bool _isPresentPositive(AttendanceSession s) {
    final text = (s.statusText ?? '').trim().toLowerCase();
    return text == 'present' ||
        text == 'hadir' ||
        text == 'late' ||
        text == 'terlambat' ||
        text == 'excused' ||
        text == 'izin';
  }

  @override
  Widget build(BuildContext context) {
    final accountAsync = ref.watch(spadaAccountProvider);

    return accountAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Gagal memuat data presensi: ${LogSanitizer.sanitizeError(e)}'),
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

        final totalSessions = sessions.length;
        final presentCount =
            sessions.where((e) => _isPresentPositive(e.session)).length;
        final unrecordedOrOther = (totalSessions - presentCount).clamp(0, totalSessions);
        final ratio = totalSessions > 0 ? presentCount / totalSessions : 0.0;
        final pctLabel =
            totalSessions > 0 ? '${(ratio * 100).round()}%' : '0%';

        final coursesWithSessions = {
          for (final s in sessions) s.course.id,
        };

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
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Presensi Kuliah', style: AppTextStyles.displayTitle),
                      SizedBox(height: 4),
                      Text(
                        'Lihat statistik kehadiran anda',
                        style: AppTextStyles.bodyMedium,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                ValueListenableBuilder<bool>(
                  valueListenable: SpadaSyncSessionManager.isRunning,
                  builder: (context, globalSyncing, _) {
                    final busy = _syncing || globalSyncing;
                    return SoftCircleIconButton(
                      icon: AppIcons.sync,
                      tooltip: busy
                          ? 'Lihat progres sinkronisasi SPADA'
                          : 'Perbarui daftar presensi',
                      busy: busy,
                      spinWhenBusy: true,
                      onBusyPressed: () =>
                          reopenActiveSpadaSyncDialog(context),
                      onPressed: () =>
                          _syncAttendance(site, isLoggedIn: isLoggedIn),
                    );
                  },
                ),
              ],
            ),
              const SizedBox(height: 20),

              if (sessionsAsync.hasError && sessions.isEmpty)
                SoftCard(
                  child: Row(
                    children: [
                      const AppSvgIcon(
                        AppIcons.warning,
                        size: 20,
                        color: AppColors.dangerFg,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text('Gagal membaca riwayat presensi lokal.'),
                      ),
                      TextButton(
                        onPressed: () async {
                          await ref.read(appDatabaseProvider).reopen();
                          _invalidateAll(site.id);
                        },
                        child: const Text('Coba lagi'),
                      ),
                    ],
                  ),
                )
              else
                SegmentedDonutCard(
                  title: 'Riwayat Presensi',
                  centerValue: pctLabel,
                  centerLabel: totalSessions > 0
                      ? 'Kehadiran tercatat'
                      : 'Belum ada sesi',
                  ratio: ratio,
                  primaryLabel: 'Hadir tercatat',
                  primaryValue: '$presentCount sesi',
                  secondaryLabel: 'Belum / lainnya',
                  secondaryValue: '$unrecordedOrOther sesi',
                  footnote: totalSessions > 0
                      ? 'Terhimpun dari ${coursesWithSessions.length} mata kuliah aktif.'
                      : 'Masuk SPADA dan sinkronkan mata kuliah yang memakai modul Attendance untuk melacak kehadiran.',
                ),

              if (openNow.isNotEmpty) ...[
                const SizedBox(height: 20),
                const SectionHeadingRow(title: 'Presensi Dibuka Sekarang'),
                const SizedBox(height: 8),
                for (final entry in openNow)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SoftCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const CategoryBadge(
                                icon: AppIcons.attendance,
                                color: AppColors.accentPink,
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
                                      style: AppTextStyles.cardTitle,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${formatEpochReadable(entry.session.startAt)} · ${entry.session.description}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.caption,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              const StatusPill(
                                label: 'Dibuka',
                                tone: StatusTone.success,
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          SizedBox(
                            width: double.infinity,
                            child: PrimaryGradientButton(
                              label: 'Isi Presensi Sekarang',
                              icon: AppIcons.external,
                              onPressed: () => isLoggedIn
                                  ? _openUrl(
                                      site,
                                      entry.session.submitUrl ??
                                          entry.course.attendanceUrl ??
                                          entry.course.viewUrl,
                                    )
                                  : showSpadaLoginRequiredDialog(
                                      context: context,
                                      ref: ref,
                                      site: site,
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
                title: 'Jadwal Pengingat',
                actionLabel: '${schedules.length} aktif',
                onAction: summaries.isEmpty
                    ? null
                    : () => _openCourseDetail(
                          site,
                          summaries.first.course.id,
                          isLoggedIn: isLoggedIn,
                        ),
              ),
              const SizedBox(height: 6),

              if (schedulesAsync.isLoading && schedules.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (schedules.isEmpty)
                SoftCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Belum ada jadwal presensi mingguan',
                        style: AppTextStyles.cardTitle,
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Setiap mata kuliah dapat memiliki jam pengingat independen beserta nada notifikasi masing-masing.',
                        style: AppTextStyles.body,
                      ),
                      if (summaries.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: () => _openCourseDetail(
                            site,
                            summaries.first.course.id,
                            isLoggedIn: isLoggedIn,
                          ),
                          child: const Text('Atur dari Detail Matkul'),
                        ),
                      ],
                    ],
                  ),
                )
              else
                SoftCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < schedules.length; i++) ...[
                        if (i > 0) const Divider(),
                        _ScheduleRow(
                          entry: schedules[i],
                          badgeColor: AppColors.categoryAt(i),
                          onTap: () => _openCourseDetail(
                            site,
                            schedules[i].course.id,
                            isLoggedIn: isLoggedIn,
                          ),
                          onOpenWeb: () => isLoggedIn
                              ? _openUrl(
                                  site,
                                  schedules[i].course.attendanceUrl ??
                                      schedules[i].course.viewUrl,
                                )
                              : showSpadaLoginRequiredDialog(
                                  context: context,
                                  ref: ref,
                                  site: site,
                                ),
                        ),
                      ],
                    ],
                  ),
                ),

              const SizedBox(height: 22),
              const SectionHeadingRow(title: 'Presensi Per Mata Kuliah'),
              const SizedBox(height: 6),

              if (summaries.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Sinkronkan SPADA di halaman Home terlebih dahulu untuk melihat daftar mata kuliah.',
                    style: AppTextStyles.body,
                  ),
                )
              else
                for (var i = 0; i < summaries.length; i++)
                  _buildCourseAttendanceRow(
                    site,
                    summaries[i],
                    sessions
                        .where((s) => s.course.id == summaries[i].course.id)
                        .toList(growable: false),
                    index: i,
                    isLoggedIn: isLoggedIn,
                  ),
            ],
        );
      },
    );
  }

  Widget _buildCourseAttendanceRow(
    SiteProfile site,
    CourseSummary summary,
    List<AttendanceSessionWithCourse> courseSessions, {
    required int index,
    required bool isLoggedIn,
  }) {
    final c = summary.course;
    final total = courseSessions.length;
    final present =
        courseSessions.where((s) => _isPresentPositive(s.session)).length;
    final progress = total > 0 ? present / total : 0.0;

    return ProgressListRow(
      asCard: true,
      title: c.fullname,
      leftMeta: total > 0
          ? '$present/$total sesi hadir'
          : (c.attendanceUrl != null
              ? 'Belum ada sesi terbuka'
              : 'Belum terdeteksi modul presensi'),
      rightMeta: '',
      progress: progress,
      accentColor: summary.openAttendanceSession != null
          ? AppColors.accentPink
          : AppColors.categoryAt(index),
      icon: AppIcons.attendance,
      trailing: summary.openAttendanceSession != null
          ? const StatusPill(label: 'Dibuka', tone: StatusTone.success)
          : const AppSvgIcon(
              AppIcons.chevronRight,
              size: 18,
              color: AppColors.textSecondary,
            ),
      onTap: () => _openCourseDetail(site, c.id, isLoggedIn: isLoggedIn),
    );
  }
}

class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({
    required this.entry,
    required this.badgeColor,
    required this.onTap,
    required this.onOpenWeb,
  });

  final AttendanceScheduleWithCourse entry;
  final Color badgeColor;
  final VoidCallback onTap;
  final VoidCallback onOpenWeb;

  @override
  Widget build(BuildContext context) {
    final s = entry.schedule;
    final shortDay = s.weekdayName.substring(0, 3).toUpperCase();

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.thumb),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(AppRadii.thumb),
              ),
              alignment: Alignment.center,
              child: Text(
                shortDay,
                style: TextStyle(
                  fontFamily: AppTextStyles.fontFamily,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Buka presensi di browser',
              onPressed: onOpenWeb,
              icon: const AppSvgIcon(
                AppIcons.external,
                size: 18,
                color: AppColors.accentBlue,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
