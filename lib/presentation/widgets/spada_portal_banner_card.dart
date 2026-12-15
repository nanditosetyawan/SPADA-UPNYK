import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import 'app_icon.dart';

/// Banner portal website berlebar penuh & proporsi lapang untuk Beranda:
/// - Tanpa bayangan (flat matte `#FFFFFF` dengan garis rambut ultra-halus),
///   tanpa ikon kiri, dan tinggi lega (`minHeight: 184dp`).
/// - Separuh atas menampilkan kanopi warna pastel lembut harmonis (biru langit,
///   periwinkle, dan aprikot hangat selaras `design.md`) dengan garis sutra +
///   bentuk geometris tipis (prisma kaca & cincin halo) yang mengalir tenang
///   sejak halaman dibuka, lalu meluruh mulus ke area putih bersih di bawah.
/// - Judul `SPADA UPN Veteran Yogyakarta` & subjudul tipis `Portal website`
///   rata kiri di sisi bawah dengan padding lega.
/// - Ikon perisai polos Coolicons di sudut kanan atas diam di tempat namun
///   memantulkan kilau cahaya diagonal tipis berkala (*specular light sweep*).
class SpadaPortalBannerCard extends StatefulWidget {
  const SpadaPortalBannerCard({
    super.key,
    required this.onTap,
    this.title = 'SPADA UPN Veteran Yogyakarta',
    this.subtitle = 'Portal website',
    @visibleForTesting this.debugPhase,
  });

  final VoidCallback onTap;
  final String title;
  final String subtitle;

  /// Fase statis [0..1] khusus pengujian & pratinjau deterministik.
  final double? debugPhase;

  @override
  State<SpadaPortalBannerCard> createState() => _SpadaPortalBannerCardState();
}

class _SpadaPortalBannerCardState extends State<SpadaPortalBannerCard>
    with TickerProviderStateMixin {
  static const String _liquidShaderAsset = 'shaders/portal_liquid_canopy.frag';
  static ui.FragmentProgram? _cachedLiquidProgram;

  late final AnimationController _ambientController;
  late final AnimationController _pressController;
  ui.FragmentShader? _liquidShader;
  bool _pressed = false;
  double _touchXFraction = 0.5;

  static Future<ui.FragmentProgram?> _loadLiquidProgram() async {
    final cached = _cachedLiquidProgram;
    if (cached != null) return cached;
    try {
      final loaded = await ui.FragmentProgram.fromAsset(_liquidShaderAsset);
      _cachedLiquidProgram = loaded;
      return loaded;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 33),
      value: widget.debugPhase ?? 0.0,
    );
    _pressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _initLiquidShader();
  }

  Future<void> _initLiquidShader() async {
    final program = await _loadLiquidProgram();
    if (!mounted || program == null) return;
    final shader = program.fragmentShader();
    setState(() {
      _liquidShader?.dispose();
      _liquidShader = shader;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAmbientLoop();
  }

  @override
  void didUpdateWidget(covariant SpadaPortalBannerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.debugPhase != widget.debugPhase) {
      _syncAmbientLoop();
    }
  }

  void _syncAmbientLoop() {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.debugPhase != null) {
      _ambientController.stop();
      _ambientController.value = widget.debugPhase!.clamp(0.0, 1.0);
      return;
    }
    if (reducedMotion) {
      _ambientController.stop();
      return;
    }
    if (!_ambientController.isAnimating) {
      _ambientController.repeat();
    }
  }

  @override
  void dispose() {
    _liquidShader?.dispose();
    _liquidShader = null;
    _ambientController.dispose();
    _pressController.dispose();
    super.dispose();
  }

  void _handleTapDown(TapDownDetails details, BoxConstraints constraints) {
    final w = constraints.maxWidth;
    if (w > 0) {
      _touchXFraction = (details.localPosition.dx / w).clamp(0.12, 0.88);
    }
    if (!_pressed) {
      setState(() => _pressed = true);
      _pressController.forward();
    }
  }

  void _handleTapRelease() {
    if (_pressed) {
      setState(() => _pressed = false);
      _pressController.reverse();
    }
  }

  /// Menghitung progres kilau diagonal [0..1] (atau null saat jeda tenang)
  /// dari siklus 33 detik: 6 lintasan kilau (~5.5s sekali, durasi ~1.2s).
  double? _resolveShieldGlint(double phase, double pressAmount) {
    if (pressAmount > 0.05) {
      return (pressAmount * 0.95).clamp(0.0, 1.0);
    }
    final sub = (phase * 6.0) % 1.0; // 6 kali per 33 detik (~5.5s sekali)
    const sweepWindow = 0.22; // ~1.2 detik melintas mulus
    if (sub > sweepWindow) return null;
    return Curves.easeInOutCubic.transform(sub / sweepWindow);
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final radius = BorderRadius.circular(AppRadii.cardRound);
    final scale = _pressed && !reducedMotion ? 0.985 : 1.0;

    return Semantics(
      button: true,
      label: '${widget.title}, ${widget.subtitle}',
      child: LayoutBuilder(
        builder: (context, constraints) => AnimatedScale(
          scale: scale,
          duration: reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.surfaceCard,
              borderRadius: radius,
              border: Border.all(
                color: AppColors.portalBannerBorder,
                width: 1,
              ),
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: widget.onTap,
                  onTapDown: (d) => _handleTapDown(d, constraints),
                  onTapUp: (_) => _handleTapRelease(),
                  onTapCancel: _handleTapRelease,
                  borderRadius: radius,
                  splashColor: AppColors.accentBlue.withValues(alpha: 0.05),
                  highlightColor: AppColors.portalIconBg.withValues(alpha: 0.28),
                  child: Stack(
                    children: [
                      // Kanopi warna pastel harmonis lebih dalam di sisi atas
                      // + garis sutra & bentuk geometris lembut bergerak pelan.
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: AnimatedBuilder(
                            animation: Listenable.merge(<Listenable>[
                              _ambientController,
                              _pressController,
                            ]),
                            builder: (context, _) => CustomPaint(
                              painter: _PortalBannerTopAmbientPainter(
                                phase: _ambientController.value,
                                pressAmount: _pressController.value,
                                touchXFraction: _touchXFraction,
                                liquidShader: _liquidShader,
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Ikon perisai polos kanan atas: posisi diam tenang,
                      // memantulkan kilau cahaya diagonal tipis ("slit-slit").
                      Positioned(
                        top: 18,
                        right: 20,
                        child: IgnorePointer(
                          child: AnimatedBuilder(
                            animation: Listenable.merge(<Listenable>[
                              _ambientController,
                              _pressController,
                            ]),
                            builder: (context, child) {
                              final glint = reducedMotion
                                  ? null
                                  : _resolveShieldGlint(
                                      _ambientController.value,
                                      _pressController.value,
                                    );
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
                                    AppColors.surfaceCard
                                        .withValues(alpha: 0.52),
                                    AppColors.surfaceCard,
                                    AppColors.surfaceCard
                                        .withValues(alpha: 0.52),
                                    AppColors.surfaceCard.withValues(alpha: 0.0),
                                  ],
                                ).createShader(bounds),
                                child: child,
                              );
                            },
                            child: AppSvgIcon(
                              AppIcons.shieldPlain,
                              size: 15.5,
                              color: AppColors.textOnInput
                                  .withValues(alpha: 0.86),
                            ),
                          ),
                        ),
                      ),

                      // Blok teks rata kiri di sisi bawah di atas area putih
                      // (non-positioned agar kartu otomatis tumbuh rapi bila
                      // judul turun baris atau ukuran font OS diperbesar).
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 184),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(22, 94, 22, 28),
                          child: Align(
                            alignment: Alignment.bottomLeft,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.title,
                                  softWrap: true,
                                  style: AppTextStyles.cardTitle.copyWith(
                                    fontSize: 18.5,
                                    fontWeight: FontWeight.w700,
                                    height: 1.24,
                                    letterSpacing: -0.3,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  widget.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.bodyMedium.copyWith(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w400,
                                    height: 1.25,
                                    letterSpacing: 0.1,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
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
      ),
    );
  }
}

class _PortalBannerTopAmbientPainter extends CustomPainter {
  const _PortalBannerTopAmbientPainter({
    required this.phase,
    required this.pressAmount,
    required this.touchXFraction,
    required this.liquidShader,
  });

  final double phase;
  final double pressAmount;
  final double touchXFraction;
  final ui.FragmentShader? liquidShader;

  void _paintFluidShader(
    Canvas canvas,
    double w,
    double colorZoneBottom,
    ui.FragmentShader shader,
  ) {
    void setColor(int startIndex, Color color) {
      shader.setFloat(startIndex, color.r);
      shader.setFloat(startIndex + 1, color.g);
      shader.setFloat(startIndex + 2, color.b);
    }

    shader.setFloat(0, w);
    shader.setFloat(1, colorZoneBottom);
    shader.setFloat(2, phase);
    shader.setFloat(3, pressAmount);
    shader.setFloat(4, touchXFraction);
    setColor(5, AppColors.portalTopBase);
    setColor(8, AppColors.portalWashSky);
    setColor(11, AppColors.portalWashPeriwinkle);
    setColor(14, AppColors.portalWashApricot);
    setColor(17, AppColors.portalWashBlueGlow);
    setColor(20, AppColors.surfaceCard);

    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, colorZoneBottom),
      Paint()..shader = shader,
    );
  }

  /// Fallback cat air lembut (bernapas membesar-kecil, bukan balok bergeser)
  /// pada frame awal sebelum GLSL shader selesai dimuat atau saat headless test.
  void _paintFallbackWatercolor(
    Canvas canvas,
    double w,
    double colorZoneBottom,
    double angle,
  ) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, colorZoneBottom),
      Paint()..color = AppColors.portalTopBase,
    );

    void drawGaussianBloom(
      Offset center,
      double radius,
      Color color,
      double alpha,
    ) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            color.withValues(alpha: alpha),
            color.withValues(alpha: alpha * 0.78),
            color.withValues(alpha: alpha * 0.42),
            color.withValues(alpha: alpha * 0.12),
            color.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.28, 0.56, 0.80, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    final theta = angle + 0.5235987756;
    const off120 = 2.09439510239;
    const off240 = 4.18879020479;
    final apriBreath = 0.5 + 0.5 * math.sin(angle + 0.35);
    final skyBreath = 0.5 + 0.5 * math.sin(angle + off120 + 0.35);
    final periBreath = 0.5 + 0.5 * math.sin(angle + off240 + 0.35);
    final boost = 1.0 + pressAmount * 0.12;
    final baseR = math.max(w * 0.42, colorZoneBottom * 1.15);

    drawGaussianBloom(
      Offset(
        w * (0.50 + 0.40 * math.cos(theta + off120)),
        colorZoneBottom * (0.30 + 0.12 * math.sin(theta + off120)),
      ),
      baseR * (0.80 + 0.34 * skyBreath),
      AppColors.portalWashSky,
      (0.80 * boost).clamp(0.0, 0.95),
    );
    drawGaussianBloom(
      Offset(
        w * (0.50 + 0.40 * math.cos(theta + off240)),
        colorZoneBottom * (0.30 + 0.12 * math.sin(theta + off240)),
      ),
      baseR * (0.78 + 0.32 * periBreath),
      AppColors.portalWashPeriwinkle,
      (0.76 * boost).clamp(0.0, 0.92),
    );
    drawGaussianBloom(
      Offset(
        w * (0.50 + 0.40 * math.cos(theta)),
        colorZoneBottom * (0.30 + 0.12 * math.sin(theta)),
      ),
      baseR * (0.80 + 0.34 * apriBreath),
      AppColors.portalWashApricot,
      (0.82 * boost).clamp(0.0, 0.95),
    );

    if (pressAmount > 0.01) {
      drawGaussianBloom(
        Offset(w * touchXFraction, colorZoneBottom * 0.38),
        math.max(w * 0.32, colorZoneBottom * 0.90),
        AppColors.portalWashBlueGlow,
        0.28 * pressAmount,
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;

    // Batas ketat zona warna atas: 0.0..0.60 tinggi kartu.
    // Zona putih teks (0.60..1.00) 100% dilindungi agar warna maupun 3 bentuk
    // yang bergerak tidak pernah menyeberang ke bidang putih.
    final colorZoneBottom = h * 0.60;

    // 1. Dasar putih murni di seluruh banner.
    canvas.drawRect(rect, Paint()..color = AppColors.surfaceCard);

    final angle = phase * 2 * math.pi;
    final sx = math.sin(angle);
    final cx = math.cos(angle);
    final s2 = math.sin(angle * 2 + 0.85);
    final c2 = math.cos(angle * 2 - 0.65);
    final s3 = math.sin(angle * 3 + 1.4);
    final c3 = math.cos(angle * 3 - 0.9);

    // Klip ketat seluruh kanopi warna + elemen gerak agar berhenti bersih
    // sebelum masuk ke area putih bawah.
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, w, colorZoneBottom));

    // 2. Kanopi cairan pastel GLSL per-piksel (domain-warped fluid yang
    //    membesar-kecil seperti air & melebur mulus tanpa tepi balok),
    //    dengan fallback cat air bernapas sebelum shader selesai dimuat.
    final activeShader = liquidShader;
    if (activeShader != null) {
      _paintFluidShader(canvas, w, colorZoneBottom, activeShader);
    } else {
      _paintFallbackWatercolor(canvas, w, colorZoneBottom, angle);
    }

    // 3. Dua lengkung cahaya sutra lembut di dalam zona warna atas.
    final ribbon1 = Path()
      ..moveTo(-w * 0.06, colorZoneBottom * (0.68 + 0.08 * sx))
      ..quadraticBezierTo(
        w * (0.38 + 0.10 * cx),
        colorZoneBottom * (0.16 + 0.12 * s2),
        w * 1.06,
        colorZoneBottom * (0.58 + 0.10 * c2),
      );
    canvas.drawPath(
      ribbon1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = AppColors.surfaceCard.withValues(alpha: 0.62),
    );

    final ribbon2 = Path()
      ..moveTo(-w * 0.04, colorZoneBottom * (0.30 + 0.10 * cx))
      ..quadraticBezierTo(
        w * (0.62 - 0.11 * sx),
        colorZoneBottom * (0.76 - 0.10 * c2),
        w * 1.06,
        colorZoneBottom * (0.24 + 0.08 * sx),
      );
    canvas.drawPath(
      ribbon2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = AppColors.surfaceCard.withValues(alpha: 0.46),
    );

    // 4. Tiga bentuk geometris tipis bergerak dengan lintasan abstrak luas
    //    (Lissajous mulus tak-berulang secara visual namun 100% seamless)
    //    terbatas di dalam zona warna atas:
    //    (a) Lonjong / pil kaca miring melintas lebar kiri <-> tengah-kanan.
    canvas.save();
    final pillCenter = Offset(
      w * (0.38 + 0.28 * cx + 0.07 * s3),
      colorZoneBottom * (0.40 + 0.22 * s2 - 0.05 * cx),
    );
    canvas.translate(pillCenter.dx, pillCenter.dy);
    canvas.rotate(-0.24 + 0.22 * sx + 0.08 * c2);
    final pillRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: 46, height: 24),
      const Radius.circular(12),
    );
    canvas.drawRRect(
      pillRect,
      Paint()..color = AppColors.surfaceCard.withValues(alpha: 0.23),
    );
    canvas.drawRRect(
      pillRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..color = AppColors.surfaceCard.withValues(alpha: 0.66),
    );
    canvas.restore();

    //    (b) Lingkaran halo konsentris + titik cahaya mengorbit luas kanan <-> kiri.
    final haloCenter = Offset(
      w * (0.60 - 0.27 * sx + 0.06 * c3),
      colorZoneBottom * (0.44 + 0.20 * c2 + 0.05 * sx),
    );
    canvas.drawCircle(
      haloCenter,
      19,
      Paint()..color = AppColors.surfaceCard.withValues(alpha: 0.16),
    );
    canvas.drawCircle(
      haloCenter,
      19,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = AppColors.surfaceCard.withValues(alpha: 0.58),
    );
    canvas.drawCircle(
      Offset(haloCenter.dx + 6.5 * cx, haloCenter.dy + 5.0 * s2),
      3.8,
      Paint()..color = AppColors.surfaceCard.withValues(alpha: 0.58),
    );

    //    (c) Segitiga bersudut membulat lembut melayang menyilang bebas di
    //        seluruh bentang kanopi atas tanpa menyentuh bidang putih.
    canvas.save();
    final triCenter = Offset(
      w * (0.48 + 0.30 * s2 - 0.08 * cx),
      colorZoneBottom * (0.36 - 0.20 * sx + 0.06 * c3),
    );
    canvas.translate(triCenter.dx, triCenter.dy);
    canvas.rotate(0.32 + 0.35 * c2 - 0.12 * sx);
    final triPath = _buildRoundedTrianglePath(radius: 17.5, cornerRadius: 4.5);
    canvas.drawPath(
      triPath,
      Paint()..color = AppColors.surfaceCard.withValues(alpha: 0.21),
    );
    canvas.drawPath(
      triPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..strokeJoin = StrokeJoin.round
        ..color = AppColors.surfaceCard.withValues(alpha: 0.64),
    );
    canvas.restore();

    // 5. Scrim putih vertikal di ujung bawah zona warna agar 2 garis sutra
    //    dan 3 bentuk tipis (serta fallback cat air) meluruh mulus ke bidang
    //    putih bawah tanpa pernah terpotong tajam di batas kanopi.
    final scrimPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: activeShader != null
            ? const <double>[0.0, 0.78, 0.91, 1.0]
            : const <double>[0.0, 0.64, 0.85, 1.0],
        colors: <Color>[
          AppColors.surfaceCard.withValues(alpha: 0.0),
          AppColors.surfaceCard.withValues(
            alpha: activeShader != null ? 0.0 : 0.04,
          ),
          AppColors.surfaceCard.withValues(
            alpha: activeShader != null ? 0.56 : 0.68,
          ),
          AppColors.surfaceCard,
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, colorZoneBottom));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, colorZoneBottom), scrimPaint);

    canvas.restore();
  }

  /// Membuat path segitiga sama sisi bersudut tumpul halus di sekitar titik (0,0).
  static Path _buildRoundedTrianglePath({
    required double radius,
    required double cornerRadius,
  }) {
    final pts = <Offset>[
      for (var i = 0; i < 3; i++)
        Offset(
          radius * math.cos(-math.pi / 2 + i * 2 * math.pi / 3),
          radius * math.sin(-math.pi / 2 + i * 2 * math.pi / 3),
        ),
    ];
    final path = Path();
    for (var i = 0; i < 3; i++) {
      final prev = pts[(i + 2) % 3];
      final curr = pts[i];
      final next = pts[(i + 1) % 3];
      final v1 = prev - curr;
      final v2 = next - curr;
      final d1 = v1.distance;
      final d2 = v2.distance;
      final cr = math.min(cornerRadius, math.min(d1, d2) * 0.35);
      final pStart = curr + v1 * (cr / d1);
      final pEnd = curr + v2 * (cr / d2);
      if (i == 0) {
        path.moveTo(pStart.dx, pStart.dy);
      } else {
        path.lineTo(pStart.dx, pStart.dy);
      }
      path.quadraticBezierTo(curr.dx, curr.dy, pEnd.dx, pEnd.dy);
    }
    path.close();
    return path;
  }

  @override
  bool shouldRepaint(covariant _PortalBannerTopAmbientPainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.pressAmount != pressAmount ||
        oldDelegate.touchXFraction != touchXFraction ||
        oldDelegate.liquidShader != liquidShader;
  }
}
