import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/course_summary.dart';
import '../../data/models/site_course.dart';
import '../screens/courses_screen.dart';
import 'app_icon.dart';
import 'soft_components.dart';

/// Kartu mata kuliah editorial untuk Beranda (`HomeScreen`):
/// - Bagian atas menampilkan gambar banner mata kuliah asli dari SPADA (bila
///   dosen mengunggahnya) atau ilustrasi geometris Soft-UI yang tenang.
/// - Transisi antara gambar atas dan latar putih kartu meluruh mulus lewat
///   scrim gradasi multi-stop tanpa garis batas tajam.
/// - Judul mata kuliah membungkus turun (hingga 3 baris, tanpa terpotong 1 baris)
///   dengan tinggi minimum bodi yang diselaraskan agar variasi baris terasa
///   rapi dan seimbang secara optik saat digulir.
class CourseBannerCard extends StatelessWidget {
  const CourseBannerCard({
    super.key,
    required this.summary,
    required this.accentColor,
    required this.nowMs,
    required this.onTap,
    this.showSemesterTag = false,
  });

  static const double bannerHeight = 114.0;
  static const double minBodyHeight = 114.0;

  final CourseSummary summary;
  final Color accentColor;
  final int nowMs;
  final VoidCallback onTap;
  final bool showSemesterTag;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final c = summary.course;
    final doneTasks =
        (summary.totalTasks - summary.pendingTasks).clamp(0, summary.totalTasks);

    final bool hasSyncedBaseline = c.baselineSyncedAt != null;
    final double progress;
    final bool showPercent;
    if (summary.totalTasks > 0) {
      progress = (doneTasks / summary.totalTasks).clamp(0.0, 1.0);
      showPercent = true;
    } else if (hasSyncedBaseline) {
      progress = 1.0;
      showPercent = true;
    } else {
      progress = 0.0;
      showPercent = false;
    }

    final semesterTag = _resolveSemesterTag(c);
    final category = _cleanCategory(c);
    final courseCode = _cleanShortname(c);
    final deadlineCue = _resolveDeadlineCue(p, l10n);
    final hasOpenAttendance = summary.openAttendanceSession != null;
    final hasMetaBlock = category != null || courseCode != null;
    final radius = BorderRadius.circular(AppRadii.cardRound);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.surfaceCard,
          borderRadius: radius,
          border: (!p.isDark && p.cardBorder != Colors.transparent)
              ? Border.all(color: p.cardBorder)
              : null,
          boxShadow: p.cardShadow,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: bannerHeight,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CourseCoverCanopy(
                          course: c,
                          accentColor: accentColor,
                        ),
                        if (semesterTag != null || hasOpenAttendance)
                          Positioned(
                            top: 12,
                            left: 14,
                            right: 14,
                            child: Row(
                              children: [
                                if (hasOpenAttendance)
                                  StatusPill(
                                    label: l10n.attendanceOpenBadge,
                                    tone: StatusTone.success,
                                  ),
                                if (hasOpenAttendance && semesterTag != null)
                                  const SizedBox(width: 8),
                                if (semesterTag != null)
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.centerRight,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: p.surfaceElevated
                                              .withValues(alpha: 0.92),
                                          borderRadius: BorderRadius.circular(
                                            AppRadii.pill,
                                          ),
                                          border: p.isDark
                                              ? Border.all(
                                                  color: p.borderSubtle,
                                                )
                                              : null,
                                          boxShadow: p.cardShadow,
                                        ),
                                        child: Text(
                                          semesterTag,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyles.caption.copyWith(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: p.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: minBodyHeight),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 2, 18, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                c.fullname,
                                maxLines: 3,
                                softWrap: true,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.cardTitle.copyWith(
                                  fontSize: 15.5,
                                  height: 1.30,
                                  letterSpacing: -0.2,
                                  color: p.textPrimary,
                                ),
                              ),
                              if (category != null) ...[
                                const SizedBox(height: 5),
                                Text(
                                  category,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.caption.copyWith(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ],
                              if (courseCode != null) ...[
                                SizedBox(height: category != null ? 2 : 5),
                                Text(
                                  courseCode,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.caption.copyWith(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: p.textOnInput,
                                    letterSpacing: 0.15,
                                  ),
                                ),
                              ],
                              if (deadlineCue != null) ...[
                                SizedBox(height: hasMetaBlock ? 8 : 6),
                                Row(
                                  children: [
                                    AppSvgIcon(
                                      AppIcons.clock,
                                      size: 13.5,
                                      color: deadlineCue.color,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        deadlineCue.text,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.caption.copyWith(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: deadlineCue.color,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Wrap(
                                        spacing: 12,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          _MetaMetric(
                                            icon: AppIcons.assignment,
                                            iconColor: p.isDark
                                                ? p.resolveCategoryFg(accentColor)
                                                : accentColor,
                                            label: summary.totalTasks > 0
                                                ? l10n.courseTasksFraction(
                                                    doneTasks,
                                                    summary.totalTasks,
                                                  )
                                                : l10n.noTasksYet,
                                          ),
                                          if (summary.materialCount > 0)
                                            _MetaMetric(
                                              icon: AppIcons.document,
                                              iconColor: p.textSecondary,
                                              label: l10n.courseMaterialsCount(
                                                summary.materialCount,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (showPercent) ...[
                                      const SizedBox(width: 8),
                                      Text(
                                        '${(progress * 100).round()}%',
                                        style: AppTextStyles.caption.copyWith(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius:
                                      BorderRadius.circular(AppRadii.pill),
                                  child: LinearProgressIndicator(
                                    value: progress.clamp(0.0, 1.0),
                                    minHeight: 4.5,
                                    backgroundColor: p.progressTrack,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      accentColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              Positioned.fill(
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onTap,
                    borderRadius: radius,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _resolveSemesterTag(SiteCourse c) {
    if (!showSemesterTag) return null;
    final code = c.semesterCode?.trim();
    if (code == null || code.isEmpty) return null;
    return SiteCourse.formatSemesterLabel(code);
  }

  String? _cleanCategory(SiteCourse c) {
    final cat = c.courseCategory?.trim();
    if (cat == null || cat.isEmpty) return null;
    if (cat.toLowerCase() == c.fullname.trim().toLowerCase()) return null;
    return cat;
  }

  String? _cleanShortname(SiteCourse c) {
    final short = c.shortname.trim();
    if (short.isEmpty) return null;
    final lower = short.toLowerCase();
    if (lower == c.fullname.trim().toLowerCase()) return null;
    if (c.courseCategory != null &&
        lower == c.courseCategory!.trim().toLowerCase()) {
      return null;
    }
    return short;
  }

  ({String text, Color color})? _resolveDeadlineCue(
    AppPalette p,
    AppStrings l10n,
  ) {
    final due = summary.nextDueAt;
    if (due == null) return null;
    final countdown = formatCountdown(due, nowMs, isSubmitted: false, l10n: l10n);
    final rawTitle = summary.nextDueTitle?.trim();
    final label = (rawTitle != null && rawTitle.isNotEmpty)
        ? '$rawTitle · $countdown'
        : l10n.taskDuePrefix(countdown);
    final diffMs = due - nowMs;
    final color = diffMs <= const Duration(hours: 5).inMilliseconds
        ? p.dangerFg
        : diffMs <= const Duration(hours: 24).inMilliseconds
            ? p.warningFg
            : p.textSecondary;
    return (text: label, color: color);
  }
}

class _MetaMetric extends StatelessWidget {
  const _MetaMetric({
    required this.icon,
    required this.iconColor,
    required this.label,
  });

  final String icon;
  final Color iconColor;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSvgIcon(icon, size: 13.5, color: iconColor),
        const SizedBox(width: 5),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.caption.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: p.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// Kanopi cover mata kuliah yang dapat dipakai ulang pada `CourseBannerCard`
/// maupun hero `CourseDetailScreen`: menampilkan gambar asli dari SPADA bila
/// ada atau ilustrasi geometris Soft-UI yang meluruh mulus ke dasar putih.
class CourseCoverCanopy extends StatelessWidget {
  const CourseCoverCanopy({
    super.key,
    required this.course,
    required this.accentColor,
  });

  final SiteCourse course;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Stack(
      fit: StackFit.expand,
      children: [
        _CourseCoverHeader(
          course: course,
          accentColor: accentColor,
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const <double>[
                0.0,
                0.34,
                0.54,
                0.72,
                0.86,
                0.95,
                1.0,
              ],
              colors: <Color>[
                p.surfaceCard.withValues(alpha: 0.0),
                p.surfaceCard.withValues(alpha: 0.0),
                p.surfaceCard.withValues(alpha: 0.14),
                p.surfaceCard.withValues(alpha: 0.48),
                p.surfaceCard.withValues(alpha: 0.84),
                p.surfaceCard.withValues(alpha: 0.97),
                p.surfaceCard,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CourseCoverHeader extends StatelessWidget {
  const _CourseCoverHeader({
    required this.course,
    required this.accentColor,
  });

  final SiteCourse course;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fallback = RepaintBoundary(
      child: CustomPaint(
        painter: _CourseCoverFallbackPainter(
          seed: course.remoteCourseId,
          accentColor: accentColor,
          palette: p,
        ),
        child: const SizedBox.expand(),
      ),
    );

    final path = course.courseImagePath?.trim();
    if (path == null || path.isEmpty) return fallback;

    return Image.file(
      File(path),
      fit: BoxFit.cover,
      alignment: Alignment.center,
      cacheWidth: 720,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

/// Cover geometris Soft-UI ringan dan tenang saat dosen belum mengunggah
/// gambar mata kuliah di SPADA. Pola bervariasi halus berdasarkan `seed`
/// (`remoteCourseId`) agar tiap kartu tidak terasa seragam kaku.
class _CourseCoverFallbackPainter extends CustomPainter {
  const _CourseCoverFallbackPainter({
    required this.seed,
    required this.accentColor,
    required this.palette,
  });

  final int seed;
  final Color accentColor;
  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final tintAccent =
        palette.isDark ? palette.resolveCategoryFg(accentColor) : accentColor;
    final baseTop = Color.lerp(
      palette.surfaceCard,
      tintAccent,
      palette.isDark ? 0.34 : 0.22,
    )!;
    final baseMid = Color.lerp(
      palette.surfaceCard,
      tintAccent,
      palette.isDark ? 0.18 : 0.12,
    )!;
    final companion = Color.lerp(
          tintAccent,
          palette.isDark ? palette.accentSkyFg : palette.accentSky,
          0.35,
        ) ??
        tintAccent;

    final bgPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[baseTop, baseMid, palette.surfaceCard],
        stops: const <double>[0.0, 0.62, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bgPaint);

    // Wash cahaya lembut sisi kiri-atas agar komposisi tidak terasa kosong.
    final ambientGlow = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.78, -0.45),
        radius: 1.05,
        colors: <Color>[
          companion.withValues(alpha: palette.isDark ? 0.22 : 0.14),
          companion.withValues(alpha: 0.0),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, ambientGlow);

    final variant = seed.abs() % 4;
    final softFill = Paint()
      ..color = tintAccent.withValues(alpha: palette.isDark ? 0.22 : 0.15);
    final subtleFill = Paint()
      ..color = companion.withValues(alpha: palette.isDark ? 0.14 : 0.09);
    final mistFill = Paint()
      ..color = tintAccent.withValues(alpha: palette.isDark ? 0.11 : 0.07);
    final hairline = Paint()
      ..color = tintAccent.withValues(alpha: palette.isDark ? 0.30 : 0.21)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.45;
    final faintHairline = Paint()
      ..color = companion.withValues(alpha: palette.isDark ? 0.22 : 0.15)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15;

    switch (variant) {
      case 0:
        // Orbital lembut seimbang kanan-kiri dengan blob organik halus.
        final leftBlob = Path()
          ..moveTo(0, 0)
          ..lineTo(size.width * 0.34, 0)
          ..quadraticBezierTo(
            size.width * 0.26,
            size.height * 0.56,
            0,
            size.height * 0.68,
          )
          ..close();
        canvas.drawPath(leftBlob, mistFill);
        canvas.drawCircle(
          Offset(size.width * 0.88, size.height * 0.20),
          size.height * 0.62,
          softFill,
        );
        canvas.drawCircle(
          Offset(size.width * 0.68, size.height * 0.46),
          size.height * 0.38,
          subtleFill,
        );
        canvas.drawCircle(
          Offset(size.width * 0.88, size.height * 0.20),
          size.height * 0.42,
          hairline,
        );
        canvas.drawCircle(
          Offset(size.width * 0.16, size.height * 0.28),
          size.height * 0.19,
          faintHairline,
        );
      case 1:
        // Pita sutera miring + kapsul mengambang di kiri.
        final leftPill = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            size.width * 0.05,
            size.height * 0.18,
            size.width * 0.22,
            size.height * 0.34,
          ),
          Radius.circular(size.height * 0.20),
        );
        canvas.drawRRect(leftPill, mistFill);
        canvas.drawRRect(leftPill, faintHairline);

        final ribbonA = Path()
          ..moveTo(size.width * 0.40, 0)
          ..lineTo(size.width * 0.72, 0)
          ..lineTo(size.width * 0.50, size.height)
          ..lineTo(size.width * 0.18, size.height)
          ..close();
        final ribbonB = Path()
          ..moveTo(size.width * 0.68, 0)
          ..lineTo(size.width, 0)
          ..lineTo(size.width, size.height * 0.64)
          ..lineTo(size.width * 0.54, size.height)
          ..close();
        canvas.drawPath(ribbonA, subtleFill);
        canvas.drawPath(ribbonB, softFill);
        canvas.drawLine(
          Offset(size.width * 0.36, 0),
          Offset(size.width * 0.14, size.height),
          faintHairline,
        );
      case 2:
        // Lengkung kapsul berlapis + kuadran halus di kiri.
        canvas.drawCircle(
          Offset(size.width * 0.08, size.height * 0.14),
          size.height * 0.42,
          mistFill,
        );
        final archLeft = RRect.fromRectAndCorners(
          Rect.fromLTWH(
            size.width * 0.14,
            size.height * 0.24,
            size.width * 0.18,
            size.height * 0.68,
          ),
          topLeft: Radius.circular(size.height * 0.35),
          topRight: Radius.circular(size.height * 0.35),
        );
        canvas.drawRRect(archLeft, subtleFill);
        final arch = RRect.fromRectAndCorners(
          Rect.fromLTWH(
            size.width * 0.58,
            size.height * 0.14,
            size.width * 0.34,
            size.height * 0.88,
          ),
          topLeft: Radius.circular(size.height * 0.45),
          topRight: Radius.circular(size.height * 0.45),
        );
        canvas.drawRRect(arch, softFill);
        canvas.drawRRect(arch.deflate(9), hairline);
        for (var i = 0; i < 3; i++) {
          canvas.drawCircle(
            Offset(size.width * (0.40 + i * 0.048), size.height * 0.32),
            3.2,
            softFill,
          );
        }
      default:
        // Gelombang ganda lembut + busur sudut kanan atas.
        final waveTop = Path()
          ..moveTo(0, size.height * 0.38)
          ..quadraticBezierTo(
            size.width * 0.32,
            size.height * 0.08,
            size.width * 0.66,
            size.height * 0.34,
          )
          ..quadraticBezierTo(
            size.width * 0.84,
            size.height * 0.46,
            size.width,
            size.height * 0.18,
          )
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
        final waveBottom = Path()
          ..moveTo(0, size.height * 0.62)
          ..quadraticBezierTo(
            size.width * 0.28,
            size.height * 0.26,
            size.width * 0.64,
            size.height * 0.52,
          )
          ..quadraticBezierTo(
            size.width * 0.84,
            size.height * 0.66,
            size.width,
            size.height * 0.32,
          )
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
        canvas.drawPath(waveTop, mistFill);
        canvas.drawPath(waveBottom, subtleFill);
        final arcRect = Rect.fromCircle(
          center: Offset(size.width * 0.86, size.height * 0.22),
          radius: size.height * 0.46,
        );
        canvas.drawArc(arcRect, math.pi * 0.5, math.pi * 1.15, false, hairline);
        canvas.drawCircle(
          Offset(size.width * 0.16, size.height * 0.24),
          3.5,
          softFill,
        );
        canvas.drawCircle(
          Offset(size.width * 0.21, size.height * 0.30),
          2.2,
          subtleFill,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _CourseCoverFallbackPainter oldDelegate) =>
      oldDelegate.seed != seed ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.palette != palette;
}

/// Menyelaraskan warna tema kartu mata kuliah di beranda, detail matkul, dan nilai.
Color resolveCourseAccentColor(CourseSummary summary, int index) {
  return summary.openAttendanceSession != null
      ? AppColors.accentPink
      : AppColors.categoryAt(index);
}

Color resolveCourseAccentFromSummaries(
  SiteCourse course,
  List<CourseSummary>? summaries,
) {
  if (summaries != null) {
    for (var i = 0; i < summaries.length; i++) {
      if (summaries[i].course.id == course.id) {
        return resolveCourseAccentColor(summaries[i], i);
      }
    }
  }
  return AppColors.categoryAt(course.remoteCourseId);
}
