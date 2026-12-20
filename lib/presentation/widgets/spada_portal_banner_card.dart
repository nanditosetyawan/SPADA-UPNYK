import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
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
    this.title,
    this.subtitle,
    @visibleForTesting this.debugPhase,
  });

  final VoidCallback onTap;
  final String? title;
  final String? subtitle;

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
  late final AnimationController _colorController;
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
      duration: const Duration(seconds: 54),
      value: widget.debugPhase ?? 0.0,
    );
    _colorController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 38),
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
      final locked = widget.debugPhase!.clamp(0.0, 1.0);
      _ambientController.stop();
      _ambientController.value = locked;
      _colorController.stop();
      _colorController.value = locked;
      return;
    }
    if (reducedMotion) {
      _ambientController.stop();
      _colorController.stop();
      return;
    }
    if (!_ambientController.isAnimating) {
      _ambientController.repeat();
    }
    if (!_colorController.isAnimating) {
      _colorController.repeat();
    }
  }

  @override
  void dispose() {
    _liquidShader?.dispose();
    _liquidShader = null;
    _ambientController.dispose();
    _colorController.dispose();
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
  /// dari siklus 54 detik: 10 lintasan kilau (~5.4s sekali, durasi ~1.2s).
  double? _resolveShieldGlint(double phase, double pressAmount) {
    if (pressAmount > 0.05) {
      return (pressAmount * 0.95).clamp(0.0, 1.0);
    }
    final sub = (phase * 10.0) % 1.0; // 10 kali per 54 detik (~5.4s sekali)
    const sweepWindow = 0.22; // ~1.2 detik melintas mulus
    if (sub > sweepWindow) return null;
    return Curves.easeInOutCubic.transform(sub / sweepWindow);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final resolvedTitle = widget.title ?? l10n.spadaPortalTitle;
    final resolvedSubtitle = widget.subtitle ?? l10n.spadaPortalSubtitle;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final radius = BorderRadius.circular(AppRadii.cardRound);
    final scale = _pressed && !reducedMotion ? 0.985 : 1.0;

    return Semantics(
      button: true,
      label: '$resolvedTitle, $resolvedSubtitle',
      child: LayoutBuilder(
        builder: (context, constraints) => AnimatedScale(
          scale: scale,
          duration: reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.surfaceCard,
              borderRadius: radius,
              border: Border.all(
                color: p.portalBannerBorder,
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
                  splashColor: p.accentBlue.withValues(alpha: 0.08),
                  highlightColor: p.portalIconBg.withValues(alpha: 0.28),
                  child: Stack(
                    children: [
                      // Kanopi warna pastel harmonis lebih dalam di sisi atas
                      // + garis sutra & bentuk geometris lembut bergerak pelan.
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: AnimatedBuilder(
                            animation: Listenable.merge(<Listenable>[
                              _ambientController,
                              _colorController,
                              _pressController,
                            ]),
                            builder: (context, _) => CustomPaint(
                              painter: _PortalBannerTopAmbientPainter(
                                palette: p,
                                phase: _ambientController.value,
                                colorPhase: _colorController.value,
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
                          child: RepaintBoundary(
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
                                    Colors.white.withValues(alpha: 0.0),
                                    Colors.white.withValues(alpha: 0.65),
                                    Colors.white,
                                    Colors.white.withValues(alpha: 0.65),
                                    Colors.white.withValues(alpha: 0.0),
                                  ],
                                ).createShader(bounds),
                                child: child,
                              );
                            },
                            child: AppSvgIcon(
                              AppIcons.shieldPlain,
                              size: 15.5,
                              color: p.textOnInput.withValues(alpha: 0.86),
                            ),
                          ),
                        ),
                      ),
                      ),

                      // Blok teks rata kiri di sisi bawah di atas area bersih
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
                                  resolvedTitle,
                                  softWrap: true,
                                  style: AppTextStyles.cardTitle.copyWith(
                                    fontSize: 18.5,
                                    fontWeight: FontWeight.w700,
                                    height: 1.24,
                                    letterSpacing: -0.3,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  resolvedSubtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.bodyMedium.copyWith(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w400,
                                    height: 1.25,
                                    letterSpacing: 0.1,
                                    color: p.textSecondary,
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
    required this.palette,
    required this.phase,
    required this.colorPhase,
    required this.pressAmount,
    required this.touchXFraction,
    required this.liquidShader,
  });

  final AppPalette palette;
  final double phase;
  final double colorPhase;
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
    shader.setFloat(2, colorPhase);
    shader.setFloat(3, pressAmount);
    shader.setFloat(4, touchXFraction);
    setColor(5, palette.portalTopBase);
    setColor(8, palette.portalWashSky);
    setColor(11, palette.portalWashPeriwinkle);
    setColor(14, palette.portalWashApricot);
    setColor(17, palette.portalWashBlueGlow);
    setColor(20, palette.surfaceCard);

    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, colorZoneBottom),
      Paint()..shader = shader,
    );
  }

  /// Fallback cat air lembut pada frame awal sebelum GLSL shader selesai dimuat.
  void _paintFallbackWatercolor(
    Canvas canvas,
    double w,
    double colorZoneBottom,
    double angle,
  ) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, colorZoneBottom),
      Paint()
        ..shader = LinearGradient(
          begin: const Alignment(-0.9, -0.4),
          end: const Alignment(0.9, 0.4),
          colors: <Color>[
            palette.portalWashSky,
            palette.portalWashPeriwinkle,
            palette.portalWashSky,
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, colorZoneBottom)),
    );

    final ox = 0.50 +
        0.31 * math.cos(angle) +
        0.13 * math.sin(2.0 * angle + 1.15) +
        0.045 * math.cos(3.0 * angle - 0.70);
    final oy = 0.46 +
        0.17 * math.sin(2.0 * angle + 0.45) +
        0.09 * math.cos(angle - 0.80) +
        0.05 * math.sin(3.0 * angle + 1.85);
    final orangeCenter = Offset(w * ox, colorZoneBottom * oy);
    final orangeRadius = math.max(w * 0.36, colorZoneBottom * 1.05);
    canvas.drawCircle(
      orangeCenter,
      orangeRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            palette.portalWashApricot.withValues(alpha: 0.92),
            palette.portalWashApricot.withValues(alpha: 0.55),
            palette.portalWashApricot.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.52, 1.0],
        ).createShader(
          Rect.fromCircle(center: orangeCenter, radius: orangeRadius),
        ),
    );

    if (pressAmount > 0.01) {
      final center = Offset(w * touchXFraction, colorZoneBottom * 0.38);
      final radius = math.max(w * 0.32, colorZoneBottom * 0.90);
      final alpha = 0.28 * pressAmount;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: <Color>[
              palette.portalWashBlueGlow.withValues(alpha: alpha),
              palette.portalWashBlueGlow.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
  }
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;

    final colorZoneBottom = h * 0.64;

    canvas.drawRect(rect, Paint()..color = palette.surfaceCard);

    final angle = colorPhase * 2 * math.pi;
    final shapeAngle = phase * 4 * math.pi;
    final sx = math.sin(shapeAngle);
    final cx = math.cos(shapeAngle);
    final s2 = math.sin(shapeAngle * 2 + 0.85);
    final c2 = math.cos(shapeAngle * 2 - 0.65);
    final s3 = math.sin(shapeAngle * 3 + 1.4);
    final c3 = math.cos(shapeAngle * 3 - 0.9);

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, w, colorZoneBottom));

    final activeShader = liquidShader;
    if (activeShader != null) {
      _paintFluidShader(canvas, w, colorZoneBottom, activeShader);
    } else {
      _paintFallbackWatercolor(canvas, w, colorZoneBottom, angle);
    }

    final highlightAlphaScale = palette.isDark ? 0.55 : 1.0;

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
        ..color = Colors.white.withValues(alpha: 0.62 * highlightAlphaScale),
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
        ..color = Colors.white.withValues(alpha: 0.46 * highlightAlphaScale),
    );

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
      Paint()..color = Colors.white.withValues(alpha: 0.23 * highlightAlphaScale),
    );
    canvas.drawRRect(
      pillRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..color = Colors.white.withValues(alpha: 0.66 * highlightAlphaScale),
    );
    canvas.restore();

    final haloCenter = Offset(
      w * (0.60 - 0.27 * sx + 0.06 * c3),
      colorZoneBottom * (0.44 + 0.20 * c2 + 0.05 * sx),
    );
    canvas.drawCircle(
      haloCenter,
      19,
      Paint()..color = Colors.white.withValues(alpha: 0.16 * highlightAlphaScale),
    );
    canvas.drawCircle(
      haloCenter,
      19,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = Colors.white.withValues(alpha: 0.58 * highlightAlphaScale),
    );
    canvas.drawCircle(
      Offset(haloCenter.dx + 6.5 * cx, haloCenter.dy + 5.0 * s2),
      3.8,
      Paint()..color = Colors.white.withValues(alpha: 0.58 * highlightAlphaScale),
    );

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
      Paint()..color = Colors.white.withValues(alpha: 0.21 * highlightAlphaScale),
    );
    canvas.drawPath(
      triPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.64 * highlightAlphaScale),
    );
    canvas.restore();

    if (activeShader == null) {
      final scrimPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const <double>[0.0, 0.34, 0.58, 0.80, 0.94, 1.0],
          colors: <Color>[
            palette.surfaceCard.withValues(alpha: 0.0),
            palette.surfaceCard.withValues(alpha: 0.02),
            palette.surfaceCard.withValues(alpha: 0.28),
            palette.surfaceCard.withValues(alpha: 0.76),
            palette.surfaceCard.withValues(alpha: 0.97),
            palette.surfaceCard,
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, colorZoneBottom));
      canvas.drawRect(Rect.fromLTWH(0, 0, w, colorZoneBottom), scrimPaint);
    }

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
    return oldDelegate.palette != palette ||
        oldDelegate.phase != phase ||
        oldDelegate.colorPhase != colorPhase ||
        oldDelegate.pressAmount != pressAmount ||
        oldDelegate.touchXFraction != touchXFraction ||
        oldDelegate.liquidShader != liquidShader;
  }
}
