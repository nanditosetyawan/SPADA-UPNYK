import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
import '../../data/models/course_grade_item.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../engine/moodle/spada_sync_service.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../widgets/app_icon.dart';
import '../widgets/course_banner_card.dart';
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
    this.accentColor,
  });

  final SiteProfile site;
  final SiteCourse course;
  final Color? accentColor;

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
      SpadaSyncService.clearAuthImageCacheForSite(widget.site.id);
      ref.invalidate(spadaAuthImageBytesProvider);
      final _ = await ref.refresh(courseGradesProvider(_providerKey).future);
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

  Future<void> _openGradeDetail(CourseGradeRow row) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _GradeDetailSheet(
        site: widget.site,
        row: row,
        onOpenWeb: row.itemUrl == null
            ? null
            : () {
                Navigator.of(sheetCtx).pop();
                _openBrowser(row.itemUrl!);
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final gradesAsync = ref.watch(courseGradesProvider(_providerKey));
    final isLoading = gradesAsync.isLoading || _refreshing;

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: context.l10n.gradesTitle,
            subtitle: _decodeCourseLabel(widget.course.fullname),
            trailing: SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: context.l10n.refreshGradesTooltip,
              busy: isLoading,
              spinWhenBusy: true,
              onPressed: isLoading ? null : _refresh,
            ),
          ),
          Expanded(
            child: SkeletonCascadeSwitcher(
              isLoading: gradesAsync.isLoading && !gradesAsync.hasValue,
              skeleton: const _GradesLoadingSkeleton(),
              child: gradesAsync.when(
                skipLoadingOnReload: true,
                loading: () => const SizedBox.shrink(),
                error: (err, _) => StaggerCascadeItem(
                  index: 0,
                  child: _GradesStateView(
                    icon: AppIcons.info,
                    iconBg: p.dangerBg,
                    iconFg: p.dangerFg,
                    title: context.l10n.failedLoadGradesTitle,
                    message: '$err',
                    primaryLabel: context.l10n.retry,
                    onPrimary: _refresh,
                  ),
                ),
                data: (res) {
                  if (res.authExpired) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: _GradesStateView(
                        icon: AppIcons.lock,
                        iconBg: p.warningBg,
                        iconFg: p.warningFg,
                        title: context.l10n.spadaSessionExpiredTitle,
                        message: res.errorMessage ??
                            context.l10n.reloginToViewGrades,
                        primaryLabel: context.l10n.openSpada,
                        onPrimary: () =>
                            _openBrowser(_gradesWebUrl, refreshAfter: true),
                      ),
                    );
                  }
                  if (!res.ok || res.report == null) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: _GradesStateView(
                        icon: AppIcons.info,
                        iconBg: p.dangerBg,
                        iconFg: p.dangerFg,
                        title: context.l10n.gradesUnavailableTitle,
                        message:
                            res.errorMessage ?? context.l10n.spadaReadError,
                        primaryLabel: context.l10n.retry,
                        onPrimary: _refresh,
                        secondaryLabel: context.l10n.openInSpadaPortal,
                        onSecondary: () => _openBrowser(_gradesWebUrl),
                      ),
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
                      StaggerCascadeItem(
                        index: 0,
                        child: _GradesEmptyCard(
                          onOpenWeb: () => _openBrowser(_gradesWebUrl),
                        ),
                      ),
                    ],
                  );
                }

                final showAllSemesters =
                    ref.watch(appSecurityConfigProvider).value?.showAllSemesters ??
                        false;
                final summaries = widget.accentColor != null
                    ? null
                    : (ref
                            .watch(
                              courseSummariesProvider(
                                (
                                  siteId: widget.site.id,
                                  currentOnly: !showAllSemesters,
                                ),
                              ),
                            )
                            .asData
                            ?.value ??
                        ref
                            .watch(
                              courseSummariesProvider(
                                (siteId: widget.site.id, currentOnly: false),
                              ),
                            )
                            .asData
                            ?.value);
                final resolvedAccent = widget.accentColor ??
                    resolveCourseAccentFromSummaries(widget.course, summaries);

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
                    StaggerCascadeItem(
                      index: 0,
                      child: _CourseTotalHeroCard(
                        site: widget.site,
                        course: widget.course,
                        report: report,
                        accentColor: resolvedAccent,
                      ),
                    ),
                    const SizedBox(height: 18),
                    StaggerCascadeItem(
                      index: 1,
                      child: SectionHeadingRow(
                        title: context.l10n.gradeBreakdownTitle,
                        metaText: report.gradeItems.isEmpty
                            ? null
                            : '(${report.gradeItems.length})',
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (displayRows.isEmpty)
                      StaggerCascadeItem(
                        index: 2,
                        child: _GradesEmptyCard(
                          onOpenWeb: () => _openBrowser(_gradesWebUrl),
                        ),
                      )
                    else
                      for (var ri = 0; ri < displayRows.length; ri++) ...[
                        if (displayRows[ri].kind == CourseGradeRowKind.category)
                          StaggerCascadeItem(
                            index: 2 + ri,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 6, bottom: 8),
                              child: Text(
                                displayRows[ri].title,
                                style: AppTextStyles.caption.copyWith(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: p.textOnInput,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ),
                          )
                        else
                          StaggerCascadeItem(
                            index: 2 + ri,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _GradeItemCard(
                                site: widget.site,
                                row: displayRows[ri],
                                accentColor: resolvedAccent,
                                onTap: () => _openGradeDetail(displayRows[ri]),
                              ),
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
    final p = context.palette;
    final radius = BorderRadius.circular(AppRadii.cardRound);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surfaceCard,
        borderRadius: radius,
        border: Border.all(color: p.portalBannerBorder, width: 1),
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
    required this.accentColor,
  });

  final SiteProfile site;
  final SiteCourse course;
  final CourseGradeReport report;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final total = report.courseTotal;
    final totalGrade = (total?.grade ?? '-').trim();
    final totalRange = total?.range;
    final totalPct = total?.percentage;
    final p = context.palette;
    final pctRatio = total?.percentageRatio;
    final itemCount = report.gradeItems.length;
    final gradedCount = report.gradedItemCount;
    final feedbackCount = report.feedbackCount;
    final accent = accentColor;
    final pctTextColor = p.resolveCategoryFg(accent);

    return _GradeSurfaceCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 4,
            color: (p.isDark ? pctTextColor : accent)
                .withValues(alpha: p.isDark ? 0.90 : 0.78),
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
                      context.l10n.courseTotalTitle,
                      style: AppTextStyles.caption.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textSecondary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: p.bgCanvas,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: p.dividerSoft,
                          width: 1,
                        ),
                      ),
                      child: Text(
                        context.l10n.gradedFraction(gradedCount, itemCount),
                        style: AppTextStyles.sectionMetaTag.copyWith(
                          fontSize: 11,
                          color: p.textOnInput,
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
                                  ? p.textPrimary
                                  : p.textMuted,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (totalRange != null && totalRange.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Text(
                                context.l10n.gradeRangeLabel(totalRange),
                                style: AppTextStyles.sectionMetaTag.copyWith(
                                  fontSize: 11.5,
                                  color: p.textSecondary,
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
                      Text(
                        totalPct,
                        key: const ValueKey<String>('grade_total_percentage_text'),
                        style: AppTextStyles.sectionMetaTag.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: pctTextColor,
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
                        backgroundColor: p.progressTrack,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          p.isDark ? pctTextColor : accent,
                        ),
                      ),
                    ),
                  ),
                ],
                if (total?.letterGrade != null &&
                    total!.letterGrade!.isNotEmpty &&
                    total.letterGrade != '-') ...[
                  const SizedBox(height: 10),
                  Text(
                    context.l10n.gradeLetterText('${total.letterGrade}'),
                    style: AppTextStyles.caption.copyWith(
                      fontWeight: FontWeight.w600,
                      color: p.textOnInput,
                    ),
                  ),
                ],
                if (feedbackCount > 0) ...[
                  const SizedBox(height: 12),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: p.dividerSoft,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      AppSvgIcon(
                        AppIcons.feedback,
                        size: 15,
                        color: pctTextColor,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          context.l10n.feedbackItemsCount(feedbackCount),
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: p.textOnInput,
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
    required this.accentColor,
    this.onTap,
  });

  final SiteProfile site;
  final CourseGradeRow row;
  final Color accentColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isSubTotal = row.kind == CourseGradeRowKind.categoryTotal;
    final (iconAsset, iconBg, iconFg) = _resolveModuleVisual(
      row.moduleType,
      isSubTotal: isSubTotal,
      palette: p,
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
      return row.weightIsEmpty ? context.l10n.emptyPlaceholderValue(w) : w;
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
      onTap: onTap,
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
                        color: p.textPrimary,
                      ),
                    ),
                    if (isSubTotal) ...[
                      const SizedBox(height: 2),
                      Text(
                        context.l10n.categorySummaryLabel,
                        style: AppTextStyles.caption.copyWith(
                          fontSize: 11.5,
                          color: p.textSecondary,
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
                      color: row.hasScore ? p.textPrimary : p.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    pctDisplay,
                    style: AppTextStyles.sectionMetaTag.copyWith(
                      fontSize: 11,
                      color: (pctDisplay != '-')
                          ? p.resolveCategoryFg(accentColor)
                          : p.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(
            height: 1,
            thickness: 1,
            color: p.dividerSoft,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _GradeMetricDatum(label: context.l10n.gradeWeightLabel, value: weightValue),
              _GradeMetricDatum(label: context.l10n.gradeRangeShortLabel, value: rangeValue),
              _GradeMetricDatum(label: context.l10n.gradeContributionLabel, value: contribValue),
              if (row.letterGrade != null &&
                  row.letterGrade!.isNotEmpty &&
                  row.letterGrade != '-')
                _GradeMetricDatum(label: context.l10n.gradeLetterShortLabel, value: row.letterGrade!),
              if (row.rank != null && row.rank!.isNotEmpty && row.rank != '-')
                _GradeMetricDatum(label: context.l10n.gradeRankLabel, value: row.rank!),
              if (row.average != null &&
                  row.average!.isNotEmpty &&
                  row.average != '-')
                _GradeMetricDatum(label: context.l10n.gradeAverageLabel, value: row.average!),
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
    required AppPalette palette,
  }) {
    if (palette.isDark) {
      if (isSubTotal) {
        return (AppIcons.award, palette.accentPurple, Colors.white);
      }
      switch (moduleType) {
        case 'assign':
          return (AppIcons.document, palette.accentBlue, Colors.white);
        case 'quiz':
          return (AppIcons.clock, palette.accentOrange, Colors.white);
        case 'attendance':
          return (
            AppIcons.attendance,
            const Color(0xFF047857),
            Colors.white,
          );
        default:
          return (AppIcons.award, palette.accentPurple, Colors.white);
      }
    }
    if (isSubTotal) {
      return (AppIcons.award, palette.portalIconBg, palette.accentBlue);
    }
    switch (moduleType) {
      case 'assign':
        return (AppIcons.document, palette.infoBg, palette.infoFg);
      case 'quiz':
        return (AppIcons.clock, palette.warningBg, palette.warningFg);
      case 'attendance':
        return (
          AppIcons.attendance,
          palette.successBg,
          palette.deadlineSuccessText,
        );
      default:
        return (AppIcons.award, palette.portalIconBg, palette.accentBlue);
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
    final p = context.palette;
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
            color: p.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: AppTextStyles.sectionMetaTag.copyWith(
            fontSize: 12,
            color: isMuted ? p.textMuted : p.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _FeedbackBannerBox extends ConsumerStatefulWidget {
  const _FeedbackBannerBox({
    required this.site,
    required this.row,
    this.expandable = true,
  });

  final SiteProfile site;
  final CourseGradeRow row;
  final bool expandable;

  @override
  ConsumerState<_FeedbackBannerBox> createState() => _FeedbackBannerBoxState();
}

class _FeedbackBannerBoxState extends ConsumerState<_FeedbackBannerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _expandCtrl;
  late final Animation<double> _expandCurve;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _expandCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      reverseDuration: const Duration(milliseconds: 280),
    );
    _expandCurve = CurvedAnimation(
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

  void _toggleExpand(bool reducedMotion) {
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
    final p = context.palette;
    final text = widget.row.feedback?.trim();
    final hasText = text != null && text.isNotEmpty;
    final hasImages = widget.row.feedbackImageUrls.isNotEmpty;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final bodyStyle = AppTextStyles.body.copyWith(
      fontSize: 13,
      height: 1.45,
      color: p.textPrimary,
    );

    return Container(
      key: ValueKey<String>('grade_feedback_box_${widget.row.id}'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: p.bgCanvas,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: p.progressTrack.withValues(alpha: 0.72),
          width: 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxTextWidth = constraints.hasBoundedWidth
                ? constraints.maxWidth.clamp(60.0, double.infinity)
                : 240.0;
            var overflowsTwoLines = false;
            var collapsedHeight = 0.0;
            var expandedHeight = 0.0;

            if (hasText && widget.expandable && constraints.hasBoundedWidth) {
              final textDirection = Directionality.of(context);
              final textScaler = MediaQuery.textScalerOf(context);
              final collapsedPainter = TextPainter(
                text: TextSpan(text: text, style: bodyStyle),
                maxLines: 2,
                ellipsis: '...',
                textDirection: textDirection,
                textScaler: textScaler,
              )..layout(maxWidth: maxTextWidth);
              overflowsTwoLines = collapsedPainter.didExceedMaxLines;
              collapsedHeight = collapsedPainter.height;
              collapsedPainter.dispose();

              if (overflowsTwoLines) {
                final fullPainter = TextPainter(
                  text: TextSpan(text: text, style: bodyStyle),
                  textDirection: textDirection,
                  textScaler: textScaler,
                )..layout(maxWidth: maxTextWidth);
                expandedHeight = fullPainter.height;
                fullPainter.dispose();
              }
            }

            final canToggle = widget.expandable && overflowsTwoLines;

            Widget buildTextWidget() {
              if (!hasText) return const SizedBox.shrink();
              if (!canToggle) {
                return Text(text, style: bodyStyle);
              }
              return AnimatedBuilder(
                animation: _expandCurve,
                builder: (context, _) {
                  final t = _expandCurve.value;
                  if (t <= 0.001) {
                    return Text(
                      text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: bodyStyle,
                    );
                  }
                  if (t >= 0.999) {
                    return Text(text, style: bodyStyle);
                  }
                  final currentHeight =
                      (collapsedHeight + (expandedHeight - collapsedHeight) * t)
                          .clamp(0.0, double.infinity);
                  return ClipRect(
                    child: SizedBox(
                      width: maxTextWidth,
                      height: currentHeight,
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: maxTextWidth,
                        maxWidth: maxTextWidth,
                        minHeight: 0,
                        maxHeight: double.infinity,
                        child: Text(text, style: bodyStyle),
                      ),
                    ),
                  );
                },
              );
            }

            final inner = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    AppSvgIcon(
                      AppIcons.feedback,
                      size: 14,
                      color: p.isDark ? p.accentBlueFg : p.accentBlue,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        context.l10n.lecturerFeedbackLabel,
                        style: AppTextStyles.caption.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: p.textOnInput,
                        ),
                      ),
                    ),
                    if (canToggle)
                      RotationTransition(
                        turns: Tween<double>(begin: 0.25, end: 0.75)
                            .animate(_expandCurve),
                        child: AppSvgIcon(
                          AppIcons.chevronRight,
                          size: 13,
                          color: p.textSecondary,
                        ),
                      ),
                  ],
                ),
                if (hasText) ...[
                  const SizedBox(height: 6),
                  buildTextWidget(),
                ],
                if (hasImages) ...[
                  const SizedBox(height: 8),
                  for (final url in widget.row.feedbackImageUrls)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: _AuthenticatedFeedbackImage(
                        site: widget.site,
                        url: url,
                        compactFrame: widget.expandable,
                      ),
                    ),
                ],
              ],
            );

            if (canToggle) {
              return Semantics(
                button: true,
                expanded: _expanded,
                label: context.l10n.lecturerFeedbackLabel,
                child: GestureDetector(
                  key: ValueKey<String>('grade_feedback_toggle_${widget.row.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _toggleExpand(reducedMotion),
                  child: inner,
                ),
              );
            }

            if (hasImages && widget.expandable) {
              final firstUrl = widget.row.feedbackImageUrls.first;
              final firstBytes = ref
                  .watch(
                    spadaAuthImageBytesProvider(
                      (site: widget.site, url: firstUrl),
                    ),
                  )
                  .value;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (firstBytes != null && firstBytes.isNotEmpty) {
                    _AuthenticatedFeedbackImage._showFeedbackImageLightbox(
                      context,
                      Uint8List.fromList(firstBytes),
                    );
                  }
                },
                child: inner,
              );
            }

            return inner;
          },
        ),
      ),
    );
  }
}

class _AuthenticatedFeedbackImage extends ConsumerWidget {
  const _AuthenticatedFeedbackImage({
    required this.site,
    required this.url,
    this.compactFrame = true,
  });

  final SiteProfile site;
  final String url;
  final bool compactFrame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final bytesAsync =
        ref.watch(spadaAuthImageBytesProvider((site: site, url: url)));
    final loadingHeight = compactFrame ? 80.0 : 160.0;
    return bytesAsync.when(
      loading: () => SpadaShimmer(
        child: SkeletonBox(
          width: double.infinity,
          height: loadingHeight,
          radius: 10,
        ),
      ),
      error: (_, __) => Text(
        context.l10n.failedLoadFeedbackImage,
        style: AppTextStyles.caption.copyWith(color: p.textSecondary),
      ),
      data: (bytes) {
        if (bytes == null || bytes.isEmpty) {
          return Text(
            context.l10n.failedLoadFeedbackImage,
            style: AppTextStyles.caption.copyWith(color: p.textSecondary),
          );
        }
        final rawBytes = Uint8List.fromList(bytes);
        return Semantics(
          button: true,
          label: context.l10n.zoomFeedbackImage,
          child: GestureDetector(
            key: ValueKey<String>('grade_feedback_image_${url.hashCode}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _showFeedbackImageLightbox(context, rawBytes),
            child: Container(
              width: double.infinity,
              constraints: BoxConstraints(
                minHeight: compactFrame ? 72.0 : 110.0,
                maxHeight: compactFrame ? 92.0 : 220.0,
              ),
              padding: EdgeInsets.all(compactFrame ? 6 : 8),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.mediaPlateBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: p.progressTrack.withValues(alpha: 0.8),
                  width: 1,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.memory(
                rawBytes,
                width: double.infinity,
                fit: BoxFit.contain,
                alignment: Alignment.center,
                errorBuilder: (_, __, ___) => Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(
                    context.l10n.failedLoadFeedbackImage,
                    style: AppTextStyles.caption.copyWith(
                      color: p.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  static Future<void> _showFeedbackImageLightbox(
    BuildContext context,
    Uint8List bytes,
  ) async {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: context.l10n.closeFeedbackPreview,
      barrierColor: Colors.black.withValues(alpha: 0.86),
      transitionDuration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 210),
      transitionBuilder: (ctx, anim, _, child) {
        if (reducedMotion) return child;
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (dialogCtx, _, __) {
        return SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(dialogCtx).pop(),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: GestureDetector(
                        onTap: () {},
                        child: InteractiveViewer(
                          minScale: 1.0,
                          maxScale: 5.0,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: ColoredBox(
                              color: dialogCtx.palette.mediaPlateBg,
                              child: Image.memory(
                                bytes,
                                key: const ValueKey<String>(
                                  'grade_feedback_lightbox_image',
                                ),
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 16,
                child: Material(
                  color: Colors.black.withValues(alpha: 0.48),
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey<String>(
                      'grade_feedback_lightbox_close',
                    ),
                    onTap: () => Navigator.of(dialogCtx).pop(),
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: AppSvgIcon(
                          AppIcons.close,
                          size: 20,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Lembar detail nilai & feedback agar ketukan pada item nilai menampilkan
/// rincian lengkap + feedback dosen (teks & gambar) sebelum membuka web SPADA.
class _GradeDetailSheet extends StatelessWidget {
  const _GradeDetailSheet({
    required this.site,
    required this.row,
    this.onOpenWeb,
  });

  final SiteProfile site;
  final CourseGradeRow row;
  final VoidCallback? onOpenWeb;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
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
      return row.weightIsEmpty ? context.l10n.emptyPlaceholderValue(w) : w;
    }();
    final rangeValue = (row.range == null || row.range!.trim().isEmpty)
        ? '-'
        : row.range!.trim();
    final contribValue = (row.contributionToCourseTotal == null ||
            row.contributionToCourseTotal!.trim().isEmpty)
        ? '-'
        : row.contributionToCourseTotal!.trim();

    return Container(
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, bottomInset + 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.progressTrack,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      row.title,
                      style: AppTextStyles.sectionHeading.copyWith(
                        fontSize: 17,
                        height: 1.28,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: p.bgCanvas,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: Center(
                          child: AppSvgIcon(
                            AppIcons.close,
                            size: 16,
                            color: p.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.bgCanvas,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: p.portalBannerBorder,
                    width: 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          gradeDisplay,
                          style: AppTextStyles.displayTitle.copyWith(
                            fontFamily: AppTextStyles.metaTagFamily,
                            fontSize: 26,
                            height: 1.05,
                            color: row.hasScore ? p.textPrimary : p.textMuted,
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (pctDisplay != '-')
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              pctDisplay,
                              style: AppTextStyles.sectionMetaTag.copyWith(
                                fontSize: 13,
                                color: p.accentBlueFg,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 18,
                      runSpacing: 10,
                      children: [
                        _GradeMetricDatum(label: context.l10n.gradeWeightLabel, value: weightValue),
                        _GradeMetricDatum(label: context.l10n.gradeRangeShortLabel, value: rangeValue),
                        _GradeMetricDatum(
                          label: context.l10n.gradeContributionLabel,
                          value: contribValue,
                        ),
                        if (row.letterGrade != null &&
                            row.letterGrade!.isNotEmpty &&
                            row.letterGrade != '-')
                          _GradeMetricDatum(
                            label: context.l10n.gradeLetterShortLabel,
                            value: row.letterGrade!,
                          ),
                        if (row.rank != null &&
                            row.rank!.isNotEmpty &&
                            row.rank != '-')
                          _GradeMetricDatum(label: context.l10n.gradeRankLabel, value: row.rank!),
                        if (row.average != null &&
                            row.average!.isNotEmpty &&
                            row.average != '-')
                          _GradeMetricDatum(
                            label: context.l10n.gradeAverageLabel,
                            value: row.average!,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (row.hasFeedback)
                _FeedbackBannerBox(site: site, row: row, expandable: false)
              else
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.bgCanvas,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.dividerSoft, width: 1),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: AppSvgIcon(
                          AppIcons.feedback,
                          size: 15,
                          color: p.textMuted,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          context.l10n.noFeedbackYet,
                          style: AppTextStyles.body.copyWith(
                            fontSize: 13,
                            color: p.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (onOpenWeb != null) ...[
                const SizedBox(height: 16),
                PrimaryGradientButton(
                  label: context.l10n.openActivityInSpada,
                  icon: AppIcons.external,
                  onPressed: onOpenWeb,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _decodeCourseLabel(String raw) {
  return raw
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

class _GradesEmptyCard extends StatelessWidget {
  const _GradesEmptyCard({required this.onOpenWeb});

  final VoidCallback onOpenWeb;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return _GradeSurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppSvgIcon(AppIcons.award, size: 18, color: p.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.noGradesTitle,
                  style: AppTextStyles.cardTitle.copyWith(color: p.textPrimary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.noGradesDesc,
            style: AppTextStyles.body.copyWith(color: p.textPrimary),
          ),
          const SizedBox(height: 14),
          TextButton(
            onPressed: onOpenWeb,
            child: Text(context.l10n.openInSpadaPortal),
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
    final p = context.palette;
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
                style: AppTextStyles.cardTitle.copyWith(color: p.textPrimary),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppTextStyles.body.copyWith(color: p.textSecondary),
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
