import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../data/repositories/academic_repository.dart';
import '../screens/courses_screen.dart';
import 'app_icon.dart';

/// Kartu `Deadline Prioritas` spesial (non-monoton, penuh-lebar sejajar kartu
/// lain, tanpa bayangan, tanpa badge pil):
/// - Sudut kanan atas menampilkan ikon segitiga peringatan polos (tanpa kotak
///   atau lingkaran) di atas pendar sudut hangat + dua busur suar tipis.
/// - Sisi kiri atas menampilkan status batas waktu (`Sudah lewat`, hitungan
///   mundur) dengan penanda vertikal `3px` semantik.
/// - Judul tugas & nama mata kuliah diturunkan mendekati tanggal tenggat di
///   sisi bawah kartu sambil mempertahankan tinggi lega kartu (`minHeight: 158`).
class PriorityDeadlineCard extends StatefulWidget {
  const PriorityDeadlineCard({
    super.key,
    required this.entry,
    required this.nowMs,
    required this.onTap,
  });

  final CourseTaskWithCourse entry;
  final int nowMs;
  final VoidCallback onTap;

  @override
  State<PriorityDeadlineCard> createState() => _PriorityDeadlineCardState();
}

class _PriorityDeadlineCardState extends State<PriorityDeadlineCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glintController;

  @override
  void initState() {
    super.initState();
    _glintController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reducedMotion) {
      _glintController.stop();
    } else if (!_glintController.isAnimating) {
      _glintController.repeat();
    }
  }

  @override
  void dispose() {
    _glintController.dispose();
    super.dispose();
  }

  double? _resolveCornerGlint(double phase) {
    const sweepWindow = 0.24;
    if (phase > sweepWindow) return null;
    return Curves.easeInOutCubic.transform(phase / sweepWindow);
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final item = widget.entry.item;
    final due = item.dueAt;
    final isUrgent = !item.isSubmitted &&
        due != null &&
        due > widget.nowMs &&
        (due - widget.nowMs) <= const Duration(hours: 5).inMilliseconds;
    final isOverdue = !item.isSubmitted && due != null && due <= widget.nowMs;

    final Color borderColor;
    final Color cornerWashPrimary;
    final Color cornerWashSecondary;
    final Color accentColor;
    final Color statusColor;
    final String cornerIcon;
    if (item.isSubmitted) {
      borderColor = AppColors.portalBannerBorder;
      cornerWashPrimary = AppColors.deadlineWashSuccess;
      cornerWashSecondary = AppColors.deadlineWashInfo;
      accentColor = AppColors.successFg;
      statusColor = AppColors.successFg;
      cornerIcon = AppIcons.assignmentDone;
    } else if (isUrgent) {
      borderColor = AppColors.deadlineBorderUrgent;
      cornerWashPrimary = AppColors.deadlineWashCoral;
      cornerWashSecondary = AppColors.deadlineWashAmber;
      accentColor = AppColors.dangerFg;
      statusColor = AppColors.dangerFg;
      cornerIcon = AppIcons.warning;
    } else if (isOverdue) {
      borderColor = AppColors.deadlineBorderWarm;
      cornerWashPrimary = AppColors.deadlineWashAmber;
      cornerWashSecondary = AppColors.deadlineWashCoral;
      accentColor = AppColors.deadlineWarningIcon;
      statusColor = AppColors.warningFg;
      cornerIcon = AppIcons.warning;
    } else {
      borderColor = AppColors.portalBannerBorder;
      cornerWashPrimary = AppColors.deadlineWashAmber;
      cornerWashSecondary = AppColors.deadlineWashInfo;
      accentColor = AppColors.deadlineWarningIcon;
      statusColor = AppColors.infoFg;
      cornerIcon = AppIcons.warning;
    }

    final topStatusLabel = due == null
        ? (item.submissionStatus ?? 'Tanpa tenggat')
        : formatCountdown(due, widget.nowMs, isSubmitted: item.isSubmitted);
    final bottomDeadlineDate =
        due == null ? 'Belum ada batas waktu' : formatEpochReadable(due);
    final radius = BorderRadius.circular(AppRadii.cardRound);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SizedBox(
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.surfaceCard,
            borderRadius: radius,
            border: Border.all(
              color: borderColor,
              width: 1,
            ),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onTap,
                borderRadius: radius,
                splashColor: accentColor.withValues(alpha: 0.06),
                highlightColor: cornerWashPrimary.withValues(alpha: 0.24),
                child: Stack(
                  children: [
                    // Aksen warna spesial sudut kanan atas (spotlight lembut +
                    // dua busur suar tipis) agar berbeda dari kanopi atas lain.
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _PriorityCornerBeaconPainter(
                            primaryWash: cornerWashPrimary,
                            secondaryWash: cornerWashSecondary,
                            arcTint: accentColor,
                          ),
                        ),
                      ),
                    ),

                    // Ikon segitiga polos di sudut kanan atas (tanpa kotak/bulat)
                    // dengan kilau cahaya diagonal berkala seperti perisai portal.
                    Positioned(
                      top: 18,
                      right: 20,
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: _glintController,
                          builder: (context, child) {
                            final glint = reducedMotion
                                ? null
                                : _resolveCornerGlint(_glintController.value);
                            if (glint == null) return child!;
                            final center = -0.5 + glint * 2.0;
                            return ShaderMask(
                              blendMode: BlendMode.srcATop,
                              shaderCallback: (bounds) => LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                stops: <double>[
                                  (center - 0.34).clamp(0.0, 1.0),
                                  (center - 0.12).clamp(0.0, 1.0),
                                  center.clamp(0.0, 1.0),
                                  (center + 0.12).clamp(0.0, 1.0),
                                  (center + 0.34).clamp(0.0, 1.0),
                                ],
                                colors: <Color>[
                                  AppColors.surfaceCard.withValues(alpha: 0.0),
                                  AppColors.surfaceCard.withValues(alpha: 0.56),
                                  AppColors.surfaceCard,
                                  AppColors.surfaceCard.withValues(alpha: 0.56),
                                  AppColors.surfaceCard.withValues(alpha: 0.0),
                                ],
                              ).createShader(bounds),
                              child: child,
                            );
                          },
                          child: AppSvgIcon(
                            cornerIcon,
                            size: 18,
                            color: accentColor,
                          ),
                        ),
                      ),
                    ),

                    // Konten utama penuh-lebar: status di atas, lalu judul +
                    // matkul dirapatkan turun mendekati tanggal di sisi bawah.
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: double.infinity,
                        minHeight: 158,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            // Baris kiri atas: penanda prioritas + status waktu
                            Padding(
                              padding: const EdgeInsets.only(right: 34),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 3,
                                    height: 13,
                                    decoration: BoxDecoration(
                                      color: accentColor,
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  AppSvgIcon(
                                    AppIcons.clock,
                                    size: 11.5,
                                    color: statusColor,
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      topStatusLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.caption.copyWith(
                                        fontSize: 10.5,
                                        height: 1.2,
                                        fontWeight: FontWeight.w600,
                                        color: statusColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(height: 26),

                            // Blok bawah: judul tugas + nama matkul turun
                            // mendekati tanggal tenggat di paling bawah.
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: Text(
                                    item.title,
                                    softWrap: true,
                                    style: AppTextStyles.cardTitle.copyWith(
                                      fontSize: 16,
                                      height: 1.24,
                                      letterSpacing: -0.2,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  widget.entry.course.fullname,
                                  softWrap: true,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.bodyMedium.copyWith(
                                    fontSize: 12.5,
                                    height: 1.3,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  bottomDeadlineDate,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.caption.copyWith(
                                    fontSize: 12,
                                    height: 1.25,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PriorityCornerBeaconPainter extends CustomPainter {
  const _PriorityCornerBeaconPainter({
    required this.primaryWash,
    required this.secondaryWash,
    required this.arcTint,
  });

  final Color primaryWash;
  final Color secondaryWash;
  final Color arcTint;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;

    canvas.drawRect(rect, Paint()..color = AppColors.surfaceCard);

    final cornerCenter = Offset(w * 0.96, h * 0.08);
    final primaryRadius = w * 0.44;
    canvas.drawCircle(
      cornerCenter,
      primaryRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            primaryWash.withValues(alpha: 0.72),
            primaryWash.withValues(alpha: 0.30),
            primaryWash.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.52, 1.0],
        ).createShader(
          Rect.fromCircle(center: cornerCenter, radius: primaryRadius),
        ),
    );

    final secondaryCenter = Offset(w * 0.80, h * 0.02);
    final secondaryRadius = w * 0.34;
    canvas.drawCircle(
      secondaryCenter,
      secondaryRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            secondaryWash.withValues(alpha: 0.44),
            secondaryWash.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 1.0],
        ).createShader(
          Rect.fromCircle(center: secondaryCenter, radius: secondaryRadius),
        ),
    );

    final beaconOrigin = Offset(w - 29, 27);
    canvas.drawCircle(
      beaconOrigin,
      36,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = arcTint.withValues(alpha: 0.13),
    );
    canvas.drawCircle(
      beaconOrigin,
      62,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = arcTint.withValues(alpha: 0.075),
    );
  }

  @override
  bool shouldRepaint(covariant _PriorityCornerBeaconPainter oldDelegate) {
    return oldDelegate.primaryWash != primaryWash ||
        oldDelegate.secondaryWash != secondaryWash ||
        oldDelegate.arcTint != arcTint;
  }
}
