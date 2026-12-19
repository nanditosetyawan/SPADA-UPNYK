import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import 'soft_components.dart';

/// Kilau shimmer diagonal lembut bergaya Soft-UI Porcelain untuk seluruh kartu
/// loading data SPADA.
///
/// Hemat baterai & aman uji otomatis:
/// - Memakai satu `AnimationController` bersama untuk seluruh blok skeleton di
///   dalamnya (meluncur halus 1450ms per sapuan).
/// - Otomatis berhenti pada `MediaQuery.maybeDisableAnimationsOf(context) == true`.
/// - Otomatis membeku saat aplikasi masuk latar belakang (`TickerMode` di `app.dart`).
class SpadaShimmer extends StatefulWidget {
  const SpadaShimmer({
    super.key,
    required this.child,
    this.semanticLabel = 'Memuat data SPADA',
  });

  final Widget child;
  final String semanticLabel;

  @override
  State<SpadaShimmer> createState() => _SpadaShimmerState();
}

class _SpadaShimmerState extends State<SpadaShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reducedMotion) {
      _ctrl.stop();
      _ctrl.value = 0.5;
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Semantics(
      label: widget.semanticLabel,
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: reducedMotion
              ? widget.child
              : AnimatedBuilder(
                  animation: _ctrl,
                  builder: (context, child) {
                    final slide = -1.35 + (_ctrl.value * 2.7);
                    return ShaderMask(
                      blendMode: BlendMode.srcATop,
                      shaderCallback: (bounds) => LinearGradient(
                        begin: Alignment(slide - 0.55, -0.35),
                        end: Alignment(slide + 0.55, 0.35),
                        colors: <Color>[
                          p.surfaceCard.withValues(alpha: 0.0),
                          p.skeletonHighlight.withValues(alpha: 0.68),
                          p.isDark
                              ? p.skeletonHighlight
                              : p.surfaceCard.withValues(alpha: 0.91),
                          p.skeletonHighlight.withValues(alpha: 0.68),
                          p.surfaceCard.withValues(alpha: 0.0),
                        ],
                        stops: const <double>[0.0, 0.34, 0.5, 0.66, 1.0],
                      ).createShader(bounds),
                      child: child,
                    );
                  },
                  child: widget.child,
                ),
        ),
      ),
    );
  }
}

/// Animasi masuk halus satu kali (fade + glide naik 10px, 240ms) untuk kartu
/// yang baru selesai dipindai saat live streaming 1-per-1 agar transisi dari
/// skeleton ke data terasa mengalir lembut tanpa loop baterai.
class LiveRevealItem extends StatelessWidget {
  const LiveRevealItem({
    super.key,
    required this.child,
    this.animate = true,
  });

  final Widget child;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!animate || reducedMotion) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      builder: (context, t, inner) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1.0 - t) * 10.0),
          child: inner,
        ),
      ),
      child: child,
    );
  }
}

/// Blok bentuk dasar skeleton (kotak membulat atau lingkaran).
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8.0,
    this.soft = false,
    this.circle = false,
  });

  final double? width;
  final double height;
  final double radius;
  final bool soft;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: circle ? height : width,
      height: height,
      decoration: BoxDecoration(
        color: soft ? p.skeletonSoft : p.skeletonBase,
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(radius),
      ),
    );
  }
}

/// Skeleton kartu `Deadline Prioritas` yang mengikuti anatomi `PriorityDeadlineCard`.
class DeadlineCardSkeleton extends StatelessWidget {
  const DeadlineCardSkeleton({
    super.key,
    this.compact = false,
  });

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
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
          padding: EdgeInsets.fromLTRB(
            compact ? 18 : 20,
            compact ? 16 : 18,
            compact ? 18 : 20,
            compact ? 16 : 18,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: const [
                  SkeletonBox(width: 4, height: 13, radius: 99),
                  SizedBox(width: 8),
                  SkeletonBox(width: 112, height: 11, radius: 6),
                  Spacer(),
                  SkeletonBox(height: 20, circle: true, soft: true),
                ],
              ),
              SizedBox(height: compact ? 16 : 26),
              const SkeletonBox(width: 210, height: 15, radius: 7),
              const SizedBox(height: 8),
              const SkeletonBox(width: 148, height: 12, radius: 6, soft: true),
              const SizedBox(height: 10),
              const SkeletonBox(width: 118, height: 11, radius: 6, soft: true),
            ],
          ),
        ),
      ),
    );
  }
}

/// Skeleton kartu `Mata Kuliah Aktif` yang mengikuti anatomi `CourseBannerCard`.
class CourseBannerCardSkeleton extends StatelessWidget {
  const CourseBannerCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.surfaceCard,
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          border: Border.all(
            color: p.portalBannerBorder,
            width: 1,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 62,
                color: p.skeletonSoft,
                padding: const EdgeInsets.fromLTRB(18, 12, 16, 12),
                alignment: Alignment.topRight,
                child: const SkeletonBox(
                  width: 112,
                  height: 22,
                  radius: AppRadii.pill,
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 220, height: 16, radius: 7),
                    SizedBox(height: 8),
                    SkeletonBox(width: 126, height: 12, radius: 6, soft: true),
                    SizedBox(height: 6),
                    SkeletonBox(width: 158, height: 11, radius: 6, soft: true),
                    SizedBox(height: 16),
                    Row(
                      children: [
                        SkeletonBox(width: 72, height: 12, radius: 6, soft: true),
                        SizedBox(width: 14),
                        SkeletonBox(width: 66, height: 12, radius: 6, soft: true),
                        Spacer(),
                        SkeletonBox(width: 32, height: 12, radius: 6),
                      ],
                    ),
                    SizedBox(height: 8),
                    SkeletonBox(
                      width: double.infinity,
                      height: 5,
                      radius: AppRadii.pill,
                      soft: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Skeleton kartu donat `Riwayat Presensi` (`SegmentedDonutCard`).
class AttendanceDonutSkeleton extends StatelessWidget {
  const AttendanceDonutSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SkeletonBox(width: 132, height: 16, radius: 7),
          const SizedBox(height: 20),
          Center(
            child: Container(
              width: 138,
              height: 138,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: p.skeletonBase,
                  width: 14,
                ),
              ),
              alignment: Alignment.center,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SkeletonBox(width: 54, height: 22, radius: 8),
                  SizedBox(height: 6),
                  SkeletonBox(width: 74, height: 10, radius: 5, soft: true),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, constraints) {
              const tileA = _LegendTileSkeleton();
              const tileB = _LegendTileSkeleton();
              if (constraints.maxWidth < 250) {
                return const Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    tileA,
                    SizedBox(height: 10),
                    tileB,
                  ],
                );
              }
              return const Row(
                children: [
                  Expanded(child: tileA),
                  SizedBox(width: 12),
                  Expanded(child: tileB),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          const SkeletonBox(width: 186, height: 11, radius: 6, soft: true),
        ],
      ),
    );
  }
}

class _LegendTileSkeleton extends StatelessWidget {
  const _LegendTileSkeleton();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.bgCanvas,
        borderRadius: BorderRadius.circular(AppRadii.thumb),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonBox(width: 78, height: 10, radius: 5, soft: true),
          SizedBox(height: 8),
          SkeletonBox(width: 58, height: 15, radius: 6),
        ],
      ),
    );
  }
}

/// Skeleton kartu `Jadwal Pengingat` terpadu di halaman Presensi.
class AttendanceScheduleCardSkeleton extends StatelessWidget {
  const AttendanceScheduleCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SoftCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SkeletonBox(width: 44, height: 44, radius: 12),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(width: 174, height: 14, radius: 6),
                      SizedBox(height: 6),
                      SkeletonBox(width: 96, height: 11, radius: 5, soft: true),
                      SizedBox(height: 5),
                      SkeletonBox(width: 132, height: 10, radius: 5, soft: true),
                    ],
                  ),
                ),
                SizedBox(width: 8),
                SkeletonBox(height: 22, circle: true, soft: true),
              ],
            ),
            SizedBox(height: 12),
            Row(
              children: [
                SkeletonBox(width: 96, height: 11, radius: 5, soft: true),
                Spacer(),
                SkeletonBox(width: 30, height: 11, radius: 5),
              ],
            ),
            SizedBox(height: 6),
            SkeletonBox(
              width: double.infinity,
              height: 5,
              radius: AppRadii.pill,
              soft: true,
            ),
          ],
        ),
      ),
    );
  }
}

/// Skeleton kartu identitas profil (avatar lingkaran + nama + NIM).
class ProfileIdentityCardSkeleton extends StatelessWidget {
  const ProfileIdentityCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const SoftCard(
      elevated: true,
      radius: AppRadii.cardExtraLarge,
      padding: EdgeInsets.fromLTRB(20, 26, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SkeletonBox(height: 84, circle: true),
          SizedBox(height: 14),
          SkeletonBox(width: 168, height: 18, radius: 8),
          SizedBox(height: 8),
          SkeletonBox(width: 96, height: 12, radius: 6, soft: true),
        ],
      ),
    );
  }
}

/// Skeleton halaman penuh untuk Beranda (`HomeScreen`) saat inisialisasi awal.
class HomePageSkeleton extends StatelessWidget {
  const HomePageSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SpadaShimmer(
      key: const ValueKey<String>('home-page-skeleton'),
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          MediaQuery.paddingOf(context).top + 24,
          AppSpacing.lg,
          AppSpacing.navbarClearance(context),
        ),
        children: [
          const Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 176, height: 24, radius: 8),
                    SizedBox(height: 8),
                    SkeletonBox(width: 124, height: 13, radius: 6, soft: true),
                  ],
                ),
              ),
              SizedBox(width: 12),
              SkeletonBox(height: 44, circle: true),
            ],
          ),
          const SizedBox(height: 24),
          const SkeletonBox(
            width: double.infinity,
            height: 52,
            radius: AppRadii.pill,
          ),
          const SizedBox(height: 20),
          Builder(
            builder: (context) {
              final p = context.palette;
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: p.surfaceCard,
                  borderRadius: BorderRadius.circular(AppRadii.cardRound),
                  border: Border.all(color: p.portalBannerBorder),
                ),
                child: const SizedBox(
                  height: 152,
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(width: 196, height: 16, radius: 7),
                        SizedBox(height: 8),
                        SkeletonBox(width: 94, height: 11, radius: 5, soft: true),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 22),
          const Row(
            children: [
              SkeletonBox(width: 146, height: 18, radius: 7),
              Spacer(),
              SkeletonBox(width: 44, height: 14, radius: 6, soft: true),
            ],
          ),
          const SizedBox(height: 12),
          const DeadlineCardSkeleton(),
          const SizedBox(height: 12),
          const Row(
            children: [
              SkeletonBox(width: 154, height: 18, radius: 7),
              Spacer(),
              SkeletonBox(width: 72, height: 14, radius: 6, soft: true),
            ],
          ),
          const SizedBox(height: 14),
          const CourseBannerCardSkeleton(),
          const CourseBannerCardSkeleton(),
        ],
      ),
    );
  }
}

/// Skeleton halaman penuh untuk Presensi (`AttendanceHubScreen`).
class AttendancePageSkeleton extends StatelessWidget {
  const AttendancePageSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SpadaShimmer(
      key: const ValueKey<String>('attendance-page-skeleton'),
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          MediaQuery.paddingOf(context).top + 24,
          AppSpacing.lg,
          AppSpacing.navbarClearance(context),
        ),
        children: const [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 184, height: 24, radius: 8),
                    SizedBox(height: 8),
                    SkeletonBox(width: 156, height: 13, radius: 6, soft: true),
                  ],
                ),
              ),
              SizedBox(width: 12),
              SkeletonBox(height: 44, circle: true),
            ],
          ),
          SizedBox(height: 20),
          AttendanceDonutSkeleton(),
          SizedBox(height: 22),
          Row(
            children: [
              SkeletonBox(width: 146, height: 18, radius: 7),
              Spacer(),
              SkeletonBox(width: 56, height: 13, radius: 6, soft: true),
            ],
          ),
          SizedBox(height: 10),
          AttendanceScheduleCardSkeleton(),
          AttendanceScheduleCardSkeleton(),
        ],
      ),
    );
  }
}

/// Skeleton halaman penuh untuk Profil (`ProfileScreen`).
class ProfilePageSkeleton extends StatelessWidget {
  const ProfilePageSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SpadaShimmer(
      key: const ValueKey<String>('profile-page-skeleton'),
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          MediaQuery.paddingOf(context).top + 24,
          AppSpacing.lg,
          AppSpacing.navbarClearance(context),
        ),
        children: const [
          SkeletonBox(width: 148, height: 24, radius: 8),
          SizedBox(height: 8),
          SkeletonBox(width: 176, height: 13, radius: 6, soft: true),
          SizedBox(height: 20),
          ProfileIdentityCardSkeleton(),
          SizedBox(height: 18),
          _ProfileRowCardSkeleton(),
          SizedBox(height: 16),
          _ProfileRowCardSkeleton(),
          SizedBox(height: 16),
          _ProfileRowCardSkeleton(),
        ],
      ),
    );
  }
}

class _ProfileRowCardSkeleton extends StatelessWidget {
  const _ProfileRowCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return const SoftCard(
      radius: AppRadii.cardRound,
      padding: EdgeInsets.all(18),
      child: Row(
        children: [
          SkeletonBox(height: 42, circle: true),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 110, height: 15, radius: 6),
                SizedBox(height: 6),
                SkeletonBox(width: 164, height: 11, radius: 5, soft: true),
              ],
            ),
          ),
          SkeletonBox(width: 16, height: 16, radius: 4, soft: true),
        ],
      ),
    );
  }
}

/// Skeleton daftar tugas untuk layar `Deadline Prioritas` (`CoursesScreen`).
class DeadlineListSkeleton extends StatelessWidget {
  const DeadlineListSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SpadaShimmer(
      key: const ValueKey<String>('deadline-list-skeleton'),
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.subPageBottomPadding(context),
        ),
        children: const [
          DeadlineCardSkeleton(),
          DeadlineCardSkeleton(),
          DeadlineCardSkeleton(),
          DeadlineCardSkeleton(),
        ],
      ),
    );
  }
}

/// Skeleton bagian isi detail matkul (presensi + tugas + materi) saat sinkron awal.
class CourseDetailContentSkeleton extends StatelessWidget {
  const CourseDetailContentSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SpadaShimmer(
      key: const ValueKey<String>('course-detail-content-skeleton'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 14),
          DecoratedBox(
            decoration: BoxDecoration(
              color: p.surfaceCard,
              borderRadius: BorderRadius.circular(AppRadii.cardRound),
              border: Border.all(color: p.portalBannerBorder),
            ),
            child: const Padding(
              padding: EdgeInsets.fromLTRB(18, 16, 16, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(width: 152, height: 15, radius: 6),
                        SizedBox(height: 6),
                        SkeletonBox(width: 116, height: 11, radius: 5, soft: true),
                      ],
                    ),
                  ),
                  SkeletonBox(height: 32, circle: true, soft: true),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          const SkeletonBox(width: 168, height: 18, radius: 7),
          const SizedBox(height: 10),
          const DeadlineCardSkeleton(compact: true),
          const DeadlineCardSkeleton(compact: true),
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              color: p.surfaceCard,
              borderRadius: BorderRadius.circular(AppRadii.cardRound),
              border: Border.all(color: p.portalBannerBorder),
            ),
            child: const Padding(
              padding: EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(width: 128, height: 16, radius: 7),
                  SizedBox(height: 14),
                  SkeletonBox(width: double.infinity, height: 13, radius: 6, soft: true),
                  SizedBox(height: 12),
                  SkeletonBox(width: 220, height: 13, radius: 6, soft: true),
                  SizedBox(height: 12),
                  SkeletonBox(width: 196, height: 13, radius: 6, soft: true),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Skeleton halaman penuh `Detail Mata Kuliah` (`CourseDetailScreen`).
class CourseDetailPageSkeleton extends StatelessWidget {
  const CourseDetailPageSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.subPageBottomPadding(context),
      ),
      children: [
        SpadaShimmer(
          key: const ValueKey<String>('course-detail-hero-skeleton'),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.surfaceCard,
              borderRadius: BorderRadius.circular(AppRadii.cardRound),
              border: Border.all(color: p.portalBannerBorder),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.cardRound),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(height: 78, color: p.skeletonSoft),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(18, 14, 18, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(width: 220, height: 19, radius: 8),
                        SizedBox(height: 8),
                        SkeletonBox(width: 142, height: 12, radius: 6, soft: true),
                        SizedBox(height: 6),
                        SkeletonBox(width: 110, height: 12, radius: 6, soft: true),
                        SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: SkeletonBox(height: 46, radius: 14),
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: SkeletonBox(height: 46, radius: 14, soft: true),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const CourseDetailContentSkeleton(),
      ],
    );
  }
}
