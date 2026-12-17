import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_tokens.dart';
import '../../data/models/course_grade_item.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../providers/academic_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_skeleton.dart';
import 'browser_screen.dart';

/// Halaman laporan nilai mata kuliah SPADA (`/grade/report/user/index.php`)
/// bergaya Soft-UI Editorial (anti-slop) dengan rincian seluruh kolom resmi
/// Moodle: item nilai, bobot hitung, nilai, rentang, persentase, kontribusi
/// terhadap total mata kuliah, dan sorotan feedback dosen (teks maupun gambar).
class CourseGradesScreen extends ConsumerStatefulWidget {
  const CourseGradesScreen({
    super.key,
    required this.site,
    required this.course,
  });

  final SiteProfile site;
  final SiteCourse course;

  @override
  ConsumerState<CourseGradesScreen> createState() => _CourseGradesScreenState();
}

class _CourseGradesScreenState extends ConsumerState<CourseGradesScreen> {
  bool _refreshing = false;

  ({SiteProfile site, int remoteCourseId, String courseName}) get _providerKey =>
      (
        site: widget.site,
        remoteCourseId: widget.course.remoteCourseId,
        courseName: widget.course.fullname,
      );

  String get _gradesWebUrl {
    final uri = Uri.tryParse(widget.site.baseUrl);
    if (uri == null || !uri.hasAuthority) return widget.course.viewUrl;
    return '${uri.scheme}://${uri.authority}/grade/report/user/index.php?id=${widget.course.remoteCourseId}';
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      ref.invalidate(courseGradesProvider(_providerKey));
      await ref.read(courseGradesProvider(_providerKey).future);
    } catch (_) {
      // Kesalahan ditangani oleh tampilan AsyncValue di build().
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _openBrowser(String url, {bool refreshAfter = false}) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: widget.site, initialUrl: url),
      ),
    );
    BrowserScreen.takeLastVisitedUrls(widget.site.id);
    if (mounted && refreshAfter) {
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final gradesAsync = ref.watch(courseGradesProvider(_providerKey));
    final isLoading = gradesAsync.isLoading || _refreshing;

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: 'Nilai Mata Kuliah',
            subtitle: widget.course.fullname,
            trailing: SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: 'Muat ulang nilai dari SPADA',
              busy: isLoading,
              spinWhenBusy: true,
              onPressed: isLoading ? null : _refresh,
            ),
          ),
          Expanded(
            child: gradesAsync.when(
              loading: () => const _GradesLoadingSkeleton(),
              error: (err, _) => _GradesStateView(
                icon: AppIcons.info,
                iconBg: AppColors.dangerBg,
                iconFg: AppColors.dangerFg,
                title: 'Gagal memuat nilai',
                message: '$err',
                primaryLabel: 'Coba lagi',
                onPrimary: _refresh,
              ),
              data: (res) {
                if (res.authExpired) {
                  return _GradesStateView(
                    icon: AppIcons.lock,
                    iconBg: AppColors.warningBg,
                    iconFg: AppColors.warningFg,
                    title: 'Sesi SPADA kedaluwarsa',
                    message: res.errorMessage ??
                        'Silakan masuk kembali ke SPADA untuk melihat laporan nilai.',
                    primaryLabel: 'Buka SPADA',
                    onPrimary: () =>
                        _openBrowser(_gradesWebUrl, refreshAfter: true),
                  );
                }
                if (!res.ok || res.report == null) {
                  return _GradesStateView(
                    icon: AppIcons.info,
                    iconBg: AppColors.dangerBg,
                    iconFg: AppColors.dangerFg,
                    title: 'Laporan nilai belum dapat dimuat',
                    message:
                        res.errorMessage ?? 'Terjadi gangguan saat membaca SPADA.',
                    primaryLabel: 'Coba lagi',
                    onPrimary: _refresh,
                    secondaryLabel: 'Buka di Portal SPADA',
                    onSecondary: () => _openBrowser(_gradesWebUrl),
                  );
                }
                final report = res.report!;
                final displayRows = report.rows.where((r) {
                  if (r.kind == CourseGradeRowKind.courseTotal) return false;
                  if (r.kind == CourseGradeRowKind.category && r.level <= 1) {
                    return false;
                  }
                  return true;
                }).toList(growable: false);

                if (displayRows.isEmpty && report.courseTotal == null) {
                  return SoftBounceRefreshScrollView(
                    handoffToHeaderSpinner: true,
                    onRefresh: _refresh,
                    padding: EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.xs,
                      AppSpacing.lg,
                      AppSpacing.subPageBottomPadding(context),
                    ),
                    children: [
                      _GradesEmptyCard(
                        onOpenWeb: () => _openBrowser(_gradesWebUrl),
                      ),
                    ],
                  );
                }

                return SoftBounceRefreshScrollView(
                  handoffToHeaderSpinner: true,
                  onRefresh: _refresh,
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xs,
                    AppSpacing.lg,
                    AppSpacing.subPageBottomPadding(context),
                  ),
                  children: [
                    _CourseTotalHeroCard(
                      site: widget.site,
                      course: widget.course,
                      report: report,
                    ),
                    const SizedBox(height: 18),
                    SectionHeadingRow(
                      title: 'Rincian Penilaian',
                      metaText: report.gradeItems.isEmpty
                          ? null
                          : '(${report.gradeItems.length})',
                    ),
                    const SizedBox(height: 10),
                    if (displayRows.isEmpty)
                      _GradesEmptyCard(
                        onOpenWeb: () => _openBrowser(_gradesWebUrl),
                      )
                    else
                      for (final row in displayRows) ...[
                        if (row.kind == CourseGradeRowKind.category)
                          Padding(
                            padding: const EdgeInsets.only(top: 6, bottom: 8),
                            child: Text(
                              row.title,
                              style: AppTextStyles.caption.copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textOnInput,
                                letterSpacing: 0.2,
                              ),
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _GradeItemCard(
                              site: widget.site,
                              row: row,
                              onOpenUrl: row.itemUrl == null
                                  ? null
                                  : () => _openBrowser(row.itemUrl!),
                            ),
                          ),
                      ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _GradeSurfaceCard extends StatelessWidget {
  const _GradeSurfaceCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadii.cardRound);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: radius,
        border: Border.all(color: AppColors.portalBannerBorder, width: 1),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? Padding(padding: padding, child: child)
            : InkWell(
                onTap: onTap,
                borderRadius: radius,
                child: Padding(padding: padding, child: child),
              ),
      ),
    );
  }
}

class _CourseTotalHeroCard extends StatelessWidget {
  const _CourseTotalHeroCard({
    required this.site,
    required this.course,
    required this.report,
  });

  final SiteProfile site;
  final SiteCourse course;
  final CourseGradeReport report;

  @override
  Widget build(BuildContext context) {
    final total = report.courseTotal;
    final totalGrade = (total?.grade ?? '-').trim();
    final totalRange = total?.range;
    final totalPct = total?.percentage;
    final pctRatio = total?.percentageRatio;
    final itemCount = report.gradeItems.length;
    final gradedCount = report.gradedItemCount;
    final feedbackCount = report.feedbackCount;
    final accent = AppColors.categoryAt(course.remoteCourseId);

    return _GradeSurfaceCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 4,
            color: accent.withValues(alpha: 0.78),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Total Nilai Mata Kuliah',
                      style: AppTextStyles.caption.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.bgCanvas,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppColors.dividerSoft,
                          width: 1,
                        ),
                      ),
                      child: Text(
                        '$gradedCount/$itemCount dinilai',
                        style: AppTextStyles.sectionMetaTag.copyWith(
                          fontSize: 11,
                          color: AppColors.textOnInput,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.end,
                        children: [
                          Text(
                            totalGrade.isEmpty ? '-' : totalGrade,
                            style: AppTextStyles.displayTitle.copyWith(
                              fontSize: 30,
                              height: 1.05,
                              color: (total?.hasScore ?? false)
                                  ? AppColors.textPrimary
                                  : AppColors.textMuted,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (totalRange != null && totalRange.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Text(
                                'Rentang $totalRange',
                                style: AppTextStyles.sectionMetaTag.copyWith(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (totalPct != null &&
                        totalPct.isNotEmpty &&
                        totalPct != '-') ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.infoBg,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          totalPct,
                          style: AppTextStyles.sectionMetaTag.copyWith(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.infoFg,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (pctRatio != null) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    child: SizedBox(
                      height: 6,
                      child: LinearProgressIndicator(
                        value: pctRatio,
                        backgroundColor: AppColors.progressTrack,
                        valueColor: AlwaysStoppedAnimation<Color>(accent),
                      ),
                    ),
                  ),
                ],
                if (total?.letterGrade != null &&
                    total!.letterGrade!.isNotEmpty &&
                    total.letterGrade != '-') ...[
                  const SizedBox(height: 10),
                  Text(
                    'Nilai huruf: ${total.letterGrade}',
                    style: AppTextStyles.caption.copyWith(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textOnInput,
                    ),
                  ),
                ],
                if (feedbackCount > 0) ...[
                  const SizedBox(height: 12),
                  const Divider(
                    height: 1,
                    thickness: 1,
                    color: AppColors.dividerSoft,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const AppSvgIcon(
                        AppIcons.feedback,
                        size: 15,
                        color: AppColors.infoFg,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          '$feedbackCount item memiliki feedback dosen',
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.infoFg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (total != null && total.hasFeedback) ...[
                  const SizedBox(height: 12),
                  _FeedbackBannerBox(site: site, row: total),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GradeItemCard extends StatelessWidget {
  const _GradeItemCard({
    required this.site,
    required this.row,
    this.onOpenUrl,
  });

  final SiteProfile site;
  final CourseGradeRow row;
  final VoidCallback? onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final isSubTotal = row.kind == CourseGradeRowKind.categoryTotal;
    final (iconAsset, iconBg, iconFg) = _resolveModuleVisual(
      row.moduleType,
      isSubTotal: isSubTotal,
    );
    final gradeDisplay = (row.grade == null || row.grade!.trim().isEmpty)
        ? '-'
        : row.grade!.trim();
    final pctDisplay =
        (row.percentage == null || row.percentage!.trim().isEmpty)
            ? '-'
            : row.percentage!.trim();

    final weightValue = () {
      final w = row.calculatedWeight?.trim();
      if (w == null || w.isEmpty) return '-';
      return row.weightIsEmpty ? '$w (Kosong)' : w;
    }();
    final rangeValue = (row.range == null || row.range!.trim().isEmpty)
        ? '-'
        : row.range!.trim();
    final contribValue = (row.contributionToCourseTotal == null ||
            row.contributionToCourseTotal!.trim().isEmpty)
        ? '-'
        : row.contributionToCourseTotal!.trim();

    return _GradeSurfaceCard(
      padding: const EdgeInsets.all(15),
      onTap: onOpenUrl,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: AppSvgIcon(iconAsset, size: 17, color: iconFg),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.cardTitle.copyWith(
                        fontSize: 14.5,
                        height: 1.28,
                      ),
                    ),
                    if (isSubTotal) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Ringkasan kategori',
                        style: AppTextStyles.caption.copyWith(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    gradeDisplay,
                    style: AppTextStyles.cardTitle.copyWith(
                      fontFamily: AppTextStyles.metaTagFamily,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: row.hasScore
                          ? AppColors.textPrimary
                          : AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    pctDisplay,
                    style: AppTextStyles.sectionMetaTag.copyWith(
                      fontSize: 11,
                      color: (pctDisplay != '-')
                          ? AppColors.accentBlue
                          : AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(
            height: 1,
            thickness: 1,
            color: AppColors.dividerSoft,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _GradeMetricDatum(label: 'Bobot', value: weightValue),
              _GradeMetricDatum(label: 'Rentang', value: rangeValue),
              _GradeMetricDatum(label: 'Kontribusi', value: contribValue),
              if (row.letterGrade != null &&
                  row.letterGrade!.isNotEmpty &&
                  row.letterGrade != '-')
                _GradeMetricDatum(label: 'Huruf', value: row.letterGrade!),
              if (row.rank != null && row.rank!.isNotEmpty && row.rank != '-')
                _GradeMetricDatum(label: 'Peringkat', value: row.rank!),
              if (row.average != null &&
                  row.average!.isNotEmpty &&
                  row.average != '-')
                _GradeMetricDatum(label: 'Rata-rata', value: row.average!),
            ],
          ),
          if (row.hasFeedback) ...[
            const SizedBox(height: 12),
            _FeedbackBannerBox(site: site, row: row),
          ],
        ],
      ),
    );
  }

  static (String, Color, Color) _resolveModuleVisual(
    String? moduleType, {
    required bool isSubTotal,
  }) {
    if (isSubTotal) {
      return (AppIcons.award, AppColors.portalIconBg, AppColors.accentBlue);
    }
    switch (moduleType) {
      case 'assign':
        return (AppIcons.document, AppColors.infoBg, AppColors.infoFg);
      case 'quiz':
        return (AppIcons.clock, AppColors.warningBg, AppColors.warningFg);
      case 'attendance':
        return (
          AppIcons.attendance,
          AppColors.successBg,
          AppColors.deadlineSuccessText,
        );
      default:
        return (AppIcons.award, AppColors.portalIconBg, AppColors.accentBlue);
    }
  }
}

class _GradeMetricDatum extends StatelessWidget {
  const _GradeMetricDatum({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final isMuted = value == '-';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: AppTextStyles.caption.copyWith(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: AppTextStyles.sectionMetaTag.copyWith(
            fontSize: 12,
            color: isMuted ? AppColors.textMuted : AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _FeedbackBannerBox extends ConsumerWidget {
  const _FeedbackBannerBox({
    required this.site,
    required this.row,
  });

  final SiteProfile site;
  final CourseGradeRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = row.feedback?.trim();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.infoBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.portalIconRing, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AppSvgIcon(
                AppIcons.feedback,
                size: 14,
                color: AppColors.infoFg,
              ),
              const SizedBox(width: 6),
              Text(
                'Feedback Dosen',
                style: AppTextStyles.caption.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.infoFg,
                ),
              ),
            ],
          ),
          if (text != null && text.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              text,
              style: AppTextStyles.body.copyWith(
                fontSize: 13,
                height: 1.45,
                color: AppColors.textPrimary,
              ),
            ),
          ],
          if (row.feedbackImageUrls.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final url in row.feedbackImageUrls)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: _AuthenticatedFeedbackImage(site: site, url: url),
              ),
          ],
        ],
      ),
    );
  }
}

class _AuthenticatedFeedbackImage extends ConsumerWidget {
  const _AuthenticatedFeedbackImage({
    required this.site,
    required this.url,
  });

  final SiteProfile site;
  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytesAsync =
        ref.watch(spadaAuthImageBytesProvider((site: site, url: url)));
    return bytesAsync.when(
      loading: () => const SpadaShimmer(
        child: SkeletonBox(width: double.infinity, height: 120, radius: 10),
      ),
      error: (_, __) => Text(
        'Lampiran gambar feedback tersedia di portal SPADA.',
        style: AppTextStyles.caption.copyWith(color: AppColors.infoFg),
      ),
      data: (bytes) {
        if (bytes == null || bytes.isEmpty) {
          return Text(
            'Lampiran gambar feedback tersedia di portal SPADA.',
            style: AppTextStyles.caption.copyWith(color: AppColors.infoFg),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.memory(
            Uint8List.fromList(bytes),
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => Text(
              'Lampiran gambar feedback tersedia di portal SPADA.',
              style: AppTextStyles.caption.copyWith(color: AppColors.infoFg),
            ),
          ),
        );
      },
    );
  }
}

class _GradesEmptyCard extends StatelessWidget {
  const _GradesEmptyCard({required this.onOpenWeb});

  final VoidCallback onOpenWeb;

  @override
  Widget build(BuildContext context) {
    return _GradeSurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              AppSvgIcon(AppIcons.award, size: 18, color: AppColors.textSecondary),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Belum ada rincian nilai',
                  style: AppTextStyles.cardTitle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Dosen belum mempublikasikan item penilaian pada mata kuliah ini.',
            style: AppTextStyles.body,
          ),
          const SizedBox(height: 14),
          TextButton(
            onPressed: onOpenWeb,
            child: const Text('Buka di Portal SPADA'),
          ),
        ],
      ),
    );
  }
}

class _GradesStateView extends StatelessWidget {
  const _GradesStateView({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  });

  final String icon;
  final Color iconBg;
  final Color iconFg;
  final String title;
  final String message;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: _GradeSurfaceCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconBg,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: AppSvgIcon(icon, size: 20, color: iconFg),
              ),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: AppTextStyles.cardTitle,
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppTextStyles.body,
              ),
              const SizedBox(height: 16),
              PrimaryGradientButton(
                label: primaryLabel,
                onPressed: onPrimary,
              ),
              if (secondaryLabel != null && onSecondary != null) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: onSecondary,
                  child: Text(secondaryLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _GradesLoadingSkeleton extends StatelessWidget {
  const _GradesLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return SpadaShimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.subPageBottomPadding(context),
        ),
        children: const [
          _GradeSurfaceCard(
            padding: EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 140, height: 12, radius: 6),
                SizedBox(height: 14),
                SkeletonBox(width: 96, height: 28, radius: 8),
                SizedBox(height: 12),
                SkeletonBox(width: double.infinity, height: 6, radius: 99),
              ],
            ),
          ),
          SizedBox(height: 18),
          SkeletonBox(width: 150, height: 16, radius: 6),
          SizedBox(height: 10),
          _GradeItemSkeleton(),
          SizedBox(height: 10),
          _GradeItemSkeleton(),
          SizedBox(height: 10),
          _GradeItemSkeleton(),
        ],
      ),
    );
  }
}

class _GradeItemSkeleton extends StatelessWidget {
  const _GradeItemSkeleton();

  @override
  Widget build(BuildContext context) {
    return const _GradeSurfaceCard(
      padding: EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SkeletonBox(width: 34, height: 34, radius: 10),
              SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 160, height: 13, radius: 6),
                    SizedBox(height: 6),
                    SkeletonBox(width: 90, height: 10, radius: 5, soft: true),
                  ],
                ),
              ),
              SizedBox(width: 10),
              SkeletonBox(width: 44, height: 18, radius: 6),
            ],
          ),
          SizedBox(height: 14),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              SkeletonBox(width: 60, height: 22, radius: 6, soft: true),
              SkeletonBox(width: 60, height: 22, radius: 6, soft: true),
              SkeletonBox(width: 60, height: 22, radius: 6, soft: true),
            ],
          ),
        ],
      ),
    );
  }
}
