import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_tokens.dart';
import 'logo_draw_registry.dart';

/// Mengomunikasikan status aktif Splash Screen dari `WebVaultApp` ke
/// subtree (`AuthLockScreen`, `AppShell`) tanpa memengaruhi widget yang
/// di-render terpisah pada pengujian unit/widget.
class SplashSessionScope extends InheritedWidget {
  const SplashSessionScope({
    super.key,
    required this.active,
    required this.exiting,
    required super.child,
  });

  final bool active;
  final bool exiting;

  static SplashSessionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SplashSessionScope>();

  static SplashSessionScope? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SplashSessionScope>();

  static bool isActive(BuildContext context) =>
      maybeOf(context)?.active ?? false;

  static bool isExiting(BuildContext context) =>
      maybeOf(context)?.exiting ?? false;

  @override
  bool updateShouldNotify(SplashSessionScope oldWidget) =>
      oldWidget.active != active || oldWidget.exiting != exiting;
}

/// Mengubah string path SVG ringan (`M`, `L`, `Q`, `Z` pada ruang `0..100`)
/// hasil `tools/trace_icons.py` menjadi [Path] Flutter tanpa dependensi luar.
///
/// Wajib dipanggil sekali di `initState` / `didUpdateWidget`, bukan di `paint()`.
Path parseNormalizedSvgPath(String d, Size size) {
  final Path path = Path();
  final double sx = size.width / 100.0;
  final double sy = size.height / 100.0;
  final List<String> tokens = d.trim().split(RegExp(r'\s+'));
  int i = 0;

  while (i < tokens.length) {
    final String cmd = tokens[i++];
    if (cmd == 'M' && i + 1 < tokens.length) {
      final double x = double.parse(tokens[i++]) * sx;
      final double y = double.parse(tokens[i++]) * sy;
      path.moveTo(x, y);
    } else if (cmd == 'L' && i + 1 < tokens.length) {
      final double x = double.parse(tokens[i++]) * sx;
      final double y = double.parse(tokens[i++]) * sy;
      path.lineTo(x, y);
    } else if (cmd == 'Q' && i + 3 < tokens.length) {
      final double cx = double.parse(tokens[i++]) * sx;
      final double cy = double.parse(tokens[i++]) * sy;
      final double x = double.parse(tokens[i++]) * sx;
      final double y = double.parse(tokens[i++]) * sy;
      path.quadraticBezierTo(cx, cy, x, y);
    } else if (cmd == 'Z') {
      path.close();
    }
  }
  return path;
}

/// Membangun kontur squircle luar dimulai persis dari titik tengah atas
/// (jam 12) searah jarum jam dan menutup rapat kembali di titik tengah atas.
Path buildTopCenterSquirclePath(Size size, double radius) {
  final double w = size.width;
  final double h = size.height;
  final double r = radius.clamp(0.0, math.min(w, h) / 2.0);
  return Path()
    ..moveTo(w / 2.0, 0.0)
    ..lineTo(w - r, 0.0)
    ..arcToPoint(
      Offset(w, r),
      radius: Radius.circular(r),
      clockwise: true,
    )
    ..lineTo(w, h - r)
    ..arcToPoint(
      Offset(w - r, h),
      radius: Radius.circular(r),
      clockwise: true,
    )
    ..lineTo(r, h)
    ..arcToPoint(
      Offset(0.0, h - r),
      radius: Radius.circular(r),
      clockwise: true,
    )
    ..lineTo(0.0, r)
    ..arcToPoint(
      Offset(r, 0.0),
      radius: Radius.circular(r),
      clockwise: true,
    )
    ..lineTo(w / 2.0, 0.0);
}

/// Mengambil sub-path parsial berdasarkan progres `0.0..1.0` untuk efek stroke
/// menggambar dirinya sendiri.
Path extractPartialPath(Path original, double progress) {
  final double clamped = progress.clamp(0.0, 1.0);
  if (clamped <= 0.0) return Path();
  if (clamped >= 1.0) return original;
  final Path result = Path();
  for (final ui.PathMetric metric in original.computeMetrics()) {
    result.addPath(
      metric.extractPath(0.0, metric.length * clamped),
      Offset.zero,
    );
  }
  return result;
}

/// Menjamin warna kontras tagline / fallback tetap memenuhi rasio WCAG AA.
Color resolveSplashStrokeColor(Color baseColor, {required bool isDark}) {
  final hsl = HSLColor.fromColor(baseColor);
  if (isDark) {
    final targetLightness = hsl.lightness < 0.65 ? 0.65 : hsl.lightness;
    final targetSat = hsl.saturation.clamp(0.60, 0.92);
    return hsl
        .withLightness(targetLightness)
        .withSaturation(targetSat)
        .toColor();
  }
  var cur = hsl;
  final bgLum = Colors.white.computeLuminance();
  while (((bgLum + 0.05) / (cur.toColor().computeLuminance() + 0.05)) < 4.5 &&
      cur.lightness > 0.20) {
    cur = cur.withLightness((cur.lightness - 0.04).clamp(0.20, 1.0));
  }
  return cur.toColor();
}

/// Kurva micro-scale settle halus `1.00 -> 1.015 -> 1.00` berbasis setengah
/// gelombang sinus (`C¹` mulus tanpa puncak tajam maupun efek kejut cepluk).
double computeScalePopCurve(double t) {
  final double c = t.clamp(0.0, 1.0);
  if (c <= 0.0 || c >= 1.0) return 1.0;
  return 1.0 + 0.015 * math.sin(math.pi * c);
}

/// Komponen Splash Screen varian **02 Logo Draw** yang dinamis membaca pilihan
/// ikon peluncur aktif pengguna dari [LogoDrawRegistry] dan menggambar goresan
/// langsung menggunakan piksel PNG asli (`ImageShader`) sesuai gaya tiap ikon.
class LogoDrawSplashOverlay extends StatefulWidget {
  const LogoDrawSplashOverlay({
    super.key,
    required this.iconId,
    required this.isDark,
    this.prepareAppBeforeExit,
    this.onExitProgressChanged,
    required this.onCompleted,
  });

  final String iconId;
  final bool isDark;

  /// Callback opsional yang ditunggu selama fase Brand Hold (`1750ms - 2550ms`),
  /// misalnya untuk memeriksa grace window kunci biometrik sebelum splash keluar.
  final Future<void> Function()? prepareAppBeforeExit;

  /// Mengirim progres transisi keluar (`0.0` diam -> `1.0` selesai keluar) agar
  /// layar tujuan di bawah dapat masuk lembut (`opacity: 0 -> 1, y: +10 -> 0`).
  final ValueChanged<double>? onExitProgressChanged;

  /// Dipanggil tepat setelah exit cross-fade selesai dan overlay siap dilepas.
  final VoidCallback onCompleted;

  static const double stageDimension = 88.0;
  static const double squircleRadius = 22.0;

  @override
  State<LogoDrawSplashOverlay> createState() => _LogoDrawSplashOverlayState();
}

class _LogoDrawSplashOverlayState extends State<LogoDrawSplashOverlay>
    with TickerProviderStateMixin {
  late LogoDrawSpec _spec;
  late ImageProvider<Object> _pngProvider;
  late Path _outerSquircleStrokePath;
  late List<Path> _cachedInnerPaths;

  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  ImageInfo? _heldImageInfo;
  ui.ImageShader? _pngStrokeShader;

  late final AnimationController _drawCtrl;
  late final AnimationController _exitCtrl;
  late final Animation<double> _outerDraw;
  late final Animation<double> _innerDraw;
  late final Animation<double> _inkBloom;
  late final Animation<double> _fillReveal;
  late final Animation<double> _strokeFadeOut;
  late final Animation<double> _scalePopProgress;
  late final Animation<double> _logoLift;
  late final Animation<double> _textReveal;
  late final Animation<double> _exitCurve;

  bool _reducedMotion = false;
  bool _sequenceStarted = false;
  bool _disposed = false;
  double _reducedOpacity = 0.0;

  @override
  void initState() {
    super.initState();
    _initSpecGeometry(widget.iconId);

    // Koreografi menyatu tanpa jeda berhenti (`no stop fill drawing`):
    // bingkai (25..816ms) & ornamen (76..1122ms) terus melaju sambil tinta
    // PNG mekar langsung keluar dari goresan (_inkBloom 306..1734ms) hingga
    // menutup bidang, lalu larut halus ke PNG HD asli (1402..1900ms).
    _drawCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2550),
    );
    _exitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );

    _outerDraw = CurvedAnimation(
      parent: _drawCtrl,
      curve: const Interval(0.010, 0.320, curve: Curves.linearToEaseOut),
    );
    _innerDraw = CurvedAnimation(
      parent: _drawCtrl,
      curve: const Interval(0.030, 0.440, curve: Curves.easeOutCubic),
    );
    _inkBloom = CurvedAnimation(
      parent: _drawCtrl,
      curve: const Interval(0.120, 0.680, curve: Curves.easeInOutSine),
    );
    _fillReveal = CurvedAnimation(
      parent: _drawCtrl,
      curve: const Interval(0.550, 0.745, curve: Curves.easeInOutSine),
    );
    _strokeFadeOut = CurvedAnimation(
      parent: _drawCtrl,
      curve: const Interval(0.540, 0.740, curve: Curves.easeInOutSine),
    );
    _scalePopProgress = CurvedAnimation(
      parent: _drawCtrl,
      curve: const Interval(0.420, 0.750, curve: Curves.linear),
    );
    _logoLift = CurvedAnimation(
      parent: _drawCtrl,
      curve: const Interval(0.480, 0.750, curve: Curves.easeInOutCubic),
    );
    _textReveal = CurvedAnimation(
      parent: _drawCtrl,
      curve: const Interval(0.550, 0.760, curve: Curves.easeOutCubic),
    );
    _exitCurve = CurvedAnimation(
      parent: _exitCtrl,
      curve: Curves.easeInOutCubic,
    )..addListener(() {
        widget.onExitProgressChanged?.call(_exitCurve.value);
      });
  }

  void _initSpecGeometry(String iconId) {
    _spec = LogoDrawRegistry.resolve(iconId);
    _pngProvider = ResizeImage.resizeIfNeeded(
      352,
      352,
      AssetImage(_spec.assetPath),
    );
    const double strokeHalf = 1.4;
    final Path rawSquircle = buildTopCenterSquirclePath(
      const Size(
        LogoDrawSplashOverlay.stageDimension - strokeHalf * 2,
        LogoDrawSplashOverlay.stageDimension - strokeHalf * 2,
      ),
      LogoDrawSplashOverlay.squircleRadius - strokeHalf,
    );
    _outerSquircleStrokePath =
        rawSquircle.shift(const Offset(strokeHalf, strokeHalf));

    const Size stageSize = Size(
      LogoDrawSplashOverlay.stageDimension,
      LogoDrawSplashOverlay.stageDimension,
    );
    _cachedInnerPaths = _spec.innerPaths
        .map((String d) => parseNormalizedSvgPath(d, stageSize))
        .toList(growable: false);
  }

  void _subscribePngShader(BuildContext context) {
    _detachImageStream();
    try {
      final ImageStream stream =
          _pngProvider.resolve(createLocalImageConfiguration(context));
      final ImageStreamListener listener = ImageStreamListener(
        (ImageInfo info, bool _) {
          if (_disposed || !mounted) return;
          final ImageInfo cloned = info.clone();
          final ui.Image img = cloned.image;
          final Matrix4 scaleMatrix = Matrix4.diagonal3Values(
            LogoDrawSplashOverlay.stageDimension / math.max(1, img.width),
            LogoDrawSplashOverlay.stageDimension / math.max(1, img.height),
            1.0,
          );
          final ui.ImageShader nextShader = ui.ImageShader(
            img,
            TileMode.clamp,
            TileMode.clamp,
            scaleMatrix.storage,
            filterQuality: FilterQuality.medium,
          );
          _heldImageInfo?.dispose();
          _heldImageInfo = cloned;
          setState(() => _pngStrokeShader = nextShader);
        },
        onError: (_, _) {},
      );
      _imageStream = stream;
      _imageListener = listener;
      stream.addListener(listener);
    } catch (_) {}
  }

  void _detachImageStream() {
    if (_imageStream != null && _imageListener != null) {
      _imageStream!.removeListener(_imageListener!);
    }
    _imageStream = null;
    _imageListener = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_imageStream == null) {
      _subscribePngShader(context);
    }
    if (!_sequenceStarted) {
      _sequenceStarted = true;
      unawaited(precacheImage(_pngProvider, context).catchError((_) {}));
      unawaited(_runSequence());
    }
  }

  @override
  void didUpdateWidget(covariant LogoDrawSplashOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.iconId != oldWidget.iconId &&
        (_drawCtrl.value <= 0.04 || _reducedMotion)) {
      _initSpecGeometry(widget.iconId);
      _pngStrokeShader = null;
      _subscribePngShader(context);
      unawaited(precacheImage(_pngProvider, context).catchError((_) {}));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _detachImageStream();
    _heldImageInfo?.dispose();
    _heldImageInfo = null;
    _drawCtrl.dispose();
    _exitCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSequence() async {
    final Future<void> prepareFuture =
        widget.prepareAppBeforeExit?.call() ?? Future<void>.value();

    if (_reducedMotion) {
      _drawCtrl.duration = const Duration(milliseconds: 260);
      _exitCtrl.duration = const Duration(milliseconds: 240);
      if (mounted) {
        setState(() => _reducedOpacity = 1.0);
      }
      await Future.wait<void>(<Future<void>>[
        _drawCtrl.forward(from: 0.0),
        prepareFuture,
      ]);
      if (!mounted || _disposed) return;
      await _exitCtrl.forward(from: 0.0);
      if (!mounted || _disposed) return;
      widget.onCompleted();
      return;
    }

    await Future.wait<void>(<Future<void>>[
      _drawCtrl.forward(from: 0.0),
      prepareFuture,
    ]);
    if (!mounted || _disposed) return;

    await _exitCtrl.forward(from: 0.0);
    if (!mounted || _disposed) return;
    widget.onCompleted();
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = widget.isDark;
    final AppPalette palette = isDark ? AppPalette.dark : AppPalette.light;
    final String tagline = context.l10n.splashTagline;
    final Color titleColor =
        isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final Color taglineColor =
        resolveSplashStrokeColor(_spec.primaryColor, isDark: isDark);

    return IgnorePointer(
      ignoring: _exitCtrl.isAnimating || _exitCtrl.isCompleted,
      child: AnimatedBuilder(
        animation: Listenable.merge(<Listenable>[_drawCtrl, _exitCtrl]),
        builder: (context, _) {
          final double exitT = _exitCurve.value;
          final double screenOpacity = (1.0 - exitT).clamp(0.0, 1.0);
          final double screenScale = 1.0 - (0.03 * exitT);

          final double revealT = _reducedMotion ? 1.0 : _fillReveal.value;
          final double inkBloomT = _reducedMotion ? 1.0 : _inkBloom.value;
          final double strokeOpacity =
              _reducedMotion ? 0.0 : (1.0 - _strokeFadeOut.value).clamp(0.0, 1.0);
          final double scalePop =
              _reducedMotion ? 1.0 : computeScalePopCurve(_scalePopProgress.value);
          final double liftY = _reducedMotion ? 0.0 : (-10.0 * _logoLift.value);
          final double textProgress = _reducedMotion ? 1.0 : _textReveal.value;
          // Mulai benar-benar dari 0.00 setelah coretan mengisi bidang penuh,
          // sehingga wujud berubah mulus menjadi PNG asli tanpa efek cepluk.
          final double pngOpacity = _reducedMotion
              ? _reducedOpacity
              : Curves.easeInOutSine.transform(revealT.clamp(0.0, 1.0));
          final double brandTextOpacity =
              _reducedMotion ? _reducedOpacity : textProgress.clamp(0.0, 1.0);

          return Semantics(
            container: true,
            label: AppConstants.appName,
            child: Opacity(
              opacity: screenOpacity,
              child: Transform.scale(
                scale: screenScale,
                child: Material(
                  key: const ValueKey<String>('splash-logo-draw-root'),
                  color: isDark ? palette.bgCanvas : Colors.white,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      if (isDark)
                        RepaintBoundary(
                          child: CustomPaint(
                            key: const ValueKey<String>(
                              'splash-dark-backdrop-painter',
                            ),
                            painter: _DarkSplashAtmosphericPainter(
                              palette: palette,
                            ),
                          ),
                        ),
                      SafeArea(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final double stageWidth =
                                constraints.maxWidth < 200
                                    ? 72.0
                                    : LogoDrawSplashOverlay.stageDimension;
                            return Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.xl,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Transform.translate(
                                      key: const ValueKey<String>(
                                        'splash-logo-lift-wrapper',
                                      ),
                                      offset: Offset(0.0, liftY),
                                      child: Transform.scale(
                                        scale: scalePop,
                                        child: SizedBox.square(
                                          key: const ValueKey<String>(
                                            'splash-logo-stage',
                                          ),
                                          dimension: stageWidth,
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: <Widget>[
                                              if (strokeOpacity > 0.0)
                                                Opacity(
                                                  opacity: strokeOpacity,
                                                  child: _buildStrokeLayer(
                                                    stageWidth: stageWidth,
                                                    inkBloomProgress: inkBloomT,
                                                    revealProgress: revealT,
                                                    isDark: isDark,
                                                  ),
                                                ),
                                              if (pngOpacity > 0.0)
                                                Opacity(
                                                  opacity: pngOpacity,
                                                  child: _buildPngLayer(
                                                    stageWidth: stageWidth,
                                                    palette: palette,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 12.0),
                                    AnimatedOpacity(
                                      duration: _reducedMotion
                                          ? const Duration(milliseconds: 220)
                                          : Duration.zero,
                                      opacity: brandTextOpacity,
                                      child: Transform.translate(
                                        key: const ValueKey<String>(
                                          'splash-brand-text',
                                        ),
                                        offset: Offset(
                                          0.0,
                                          _reducedMotion
                                              ? 0.0
                                              : 12.0 * (1.0 - textProgress),
                                        ),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Text(
                                              AppConstants.appName,
                                              textAlign: TextAlign.center,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppTextStyles
                                                  .homeBrandTitle
                                                  .copyWith(
                                                fontSize: 26.0,
                                                fontWeight: FontWeight.w500,
                                                letterSpacing: 0.5,
                                                height: 1.18,
                                                color: titleColor,
                                              ),
                                            ),
                                            const SizedBox(height: 4.0),
                                            Text(
                                              tagline,
                                              textAlign: TextAlign.center,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppTextStyles.caption
                                                  .copyWith(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w600,
                                                letterSpacing: 1.4,
                                                color: taglineColor,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPngLayer({
    required double stageWidth,
    required AppPalette palette,
  }) {
    final BorderRadius radius =
        BorderRadius.circular(LogoDrawSplashOverlay.squircleRadius);
    final Widget imageWidget = Image(
      key: const ValueKey<String>('splash-real-png'),
      image: _pngProvider,
      fit: _spec.isBoxedIcon ? BoxFit.cover : BoxFit.contain,
      gaplessPlayback: true,
      filterQuality: FilterQuality.high,
      errorBuilder: (_, _, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surfaceElevated,
          borderRadius: radius,
        ),
      ),
    );

    return _spec.isBoxedIcon
        ? ClipRRect(borderRadius: radius, child: imageWidget)
        : Container(
            padding: EdgeInsets.all(stageWidth * 0.12),
            decoration: BoxDecoration(
              color: palette.surfaceCard,
              borderRadius: radius,
            ),
            child: imageWidget,
          );
  }

  Widget _buildStrokeLayer({
    required double stageWidth,
    required double inkBloomProgress,
    required double revealProgress,
    required bool isDark,
  }) {
    final double scaleFactor =
        stageWidth / LogoDrawSplashOverlay.stageDimension;
    return RepaintBoundary(
      child: CustomPaint(
        key: const ValueKey<String>('splash-stroke-painter'),
        painter: _LogoDrawWireframePainter(
          outerPath: _outerSquircleStrokePath,
          innerPaths: _cachedInnerPaths,
          outerProgress: _outerDraw.value,
          innerProgress: _innerDraw.value,
          inkBloomProgress: inkBloomProgress,
          fillProgress: revealProgress,
          pngShader: _pngStrokeShader,
          fallbackGradientColors: _spec.gradientColors,
          isDark: isDark,
          scaleFactor: scaleFactor,
        ),
      ),
    );
  }
}

class _LogoDrawWireframePainter extends CustomPainter {
  const _LogoDrawWireframePainter({
    required this.outerPath,
    required this.innerPaths,
    required this.outerProgress,
    required this.innerProgress,
    required this.inkBloomProgress,
    required this.fillProgress,
    required this.pngShader,
    required this.fallbackGradientColors,
    required this.isDark,
    required this.scaleFactor,
  });

  final Path outerPath;
  final List<Path> innerPaths;
  final double outerProgress;
  final double innerProgress;
  final double inkBloomProgress;
  final double fillProgress;
  final ui.ImageShader? pngShader;
  final List<Color> fallbackGradientColors;
  final bool isDark;
  final double scaleFactor;

  Shader _resolveStrokeShader() {
    if (pngShader != null) return pngShader!;
    final List<Color> colors = fallbackGradientColors.length >= 2
        ? fallbackGradientColors
        : const <Color>[
            Color(0xFFA1D7F9),
            Color(0xFF1466EB),
            Color(0xFFF3C5BB),
          ];
    return ui.Gradient.linear(
      const Offset(0.0, 0.0),
      const Offset(
        LogoDrawSplashOverlay.stageDimension,
        LogoDrawSplashOverlay.stageDimension,
      ),
      colors,
      colors.length == 3 ? const <double>[0.0, 0.52, 1.0] : null,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if ((scaleFactor - 1.0).abs() > 0.001) {
      canvas.save();
      canvas.scale(scaleFactor, scaleFactor);
    }

    final Shader activeShader = _resolveStrokeShader();

    final Path? partialOuter = outerProgress > 0.0
        ? extractPartialPath(outerPath, outerProgress)
        : null;

    final List<Path> partialInner = <Path>[];
    if (innerProgress > 0.0 && innerPaths.isNotEmpty) {
      final int count = innerPaths.length;
      final double staggerStep = count > 1 ? (0.28 / (count - 1)) : 0.0;
      final double drawWindow =
          (1.0 - staggerStep * (count - 1)).clamp(0.45, 1.0);
      for (int idx = 0; idx < count; idx++) {
        final double start = staggerStep * idx;
        final double localProgress =
            ((innerProgress - start) / drawWindow).clamp(0.0, 1.0);
        if (localProgress <= 0.0) continue;
        partialInner.add(extractPartialPath(innerPaths[idx], localProgress));
      }
    }

    // 1. Mekar tinta langsung di sepanjang garis yang sedang tergambar
    //    (_inkBloom): warna PNG mengalir keluar dari huruf S, topi Santa, pohon,
    //    barongsai, lampion, ketupat, serta tepi squircle tanpa berhenti dan
    //    tanpa sapuan terpisah dari pojok kiri atas.
    if (inkBloomProgress > 0.0 &&
        (partialOuter != null || partialInner.isNotEmpty)) {
      const Rect stageRect = Rect.fromLTWH(
        0.0,
        0.0,
        LogoDrawSplashOverlay.stageDimension,
        LogoDrawSplashOverlay.stageDimension,
      );
      final RRect squircleClip = RRect.fromRectAndRadius(
        stageRect,
        const Radius.circular(LogoDrawSplashOverlay.squircleRadius),
      );
      if (inkBloomProgress >= 0.995) {
        canvas.drawRRect(squircleClip, Paint()..shader = activeShader);
      } else {
        final double t = inkBloomProgress.clamp(0.0, 1.0);
        final double spread = math.pow(t, 1.32).toDouble();
        final double blurSigma = 0.5 + 9.0 * t;
        final ui.MaskFilter softBlur =
            ui.MaskFilter.blur(ui.BlurStyle.normal, blurSigma);
        canvas.save();
        canvas.clipRRect(squircleClip);
        canvas.saveLayer(stageRect, Paint());
        if (partialOuter != null) {
          canvas.drawPath(
            partialOuter,
            Paint()
              ..color = Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.15 + 36.0 * spread
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..maskFilter = softBlur,
          );
        }
        if (partialInner.isNotEmpty) {
          final Paint bloomInnerPaint = Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0 + 48.0 * spread
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..maskFilter = softBlur;
          for (final Path p in partialInner) {
            canvas.drawPath(p, bloomInnerPaint);
          }
        }
        canvas.drawRect(
          stageRect,
          Paint()
            ..blendMode = BlendMode.srcIn
            ..shader = activeShader,
        );
        canvas.restore();
        canvas.restore();
      }
    }

    // 2. Tepi bingkai luar squircle memancar memakai piksel tepi PNG asli + garis
    //    kaca netral tipis agar bentuk kotak ikon tetap terasa halus.
    if (partialOuter != null) {
      canvas.drawPath(
        partialOuter,
        Paint()
          ..shader = activeShader
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.15
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        partialOuter,
        Paint()
          ..color = isDark
              ? Colors.white.withValues(alpha: 0.14)
              : const Color(0xFF0F172A).withValues(alpha: 0.07)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 3. Kontur dalam & detail ornamen (S, topi Santa, pohon cemara, lampion,
    //    barongsai, ketupat) tetap tajam di atas mekar tinta sampai larut mulus.
    if (partialInner.isNotEmpty) {
      final double widthBoost =
          fillProgress > 0.0 ? (0.35 * fillProgress) : 0.0;
      final Paint innerPaint = Paint()
        ..shader = activeShader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.95 + widthBoost
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      for (final Path p in partialInner) {
        canvas.drawPath(p, innerPaint);
      }
    }

    if ((scaleFactor - 1.0).abs() > 0.001) {
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _LogoDrawWireframePainter oldDelegate) =>
      oldDelegate.outerProgress != outerProgress ||
      oldDelegate.innerProgress != innerProgress ||
      oldDelegate.inkBloomProgress != inkBloomProgress ||
      oldDelegate.fillProgress != fillProgress ||
      oldDelegate.pngShader != pngShader ||
      oldDelegate.outerPath != outerPath ||
      oldDelegate.innerPaths != innerPaths ||
      oldDelegate.isDark != isDark ||
      oldDelegate.scaleFactor != scaleFactor;
}

/// Latar gradien atmosfer gelap yang serasi dengan layar kunci (`AuthLockScreen`),
/// memakai dasar `#0D1117` dengan sapuan radial lembut di sudut agar logo menjadi
/// titik fokus tunggal tanpa noise visual berlebih.
class _DarkSplashAtmosphericPainter extends CustomPainter {
  const _DarkSplashAtmosphericPainter({required this.palette});

  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;

    final Rect rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFF0E1420),
            Color(0xFF0D1117),
            Color(0xFF0B0E14),
          ],
          stops: <double>[0.0, 0.56, 1.0],
        ).createShader(rect),
    );

    final Offset skyCenter = Offset(w * 0.14, h * 0.14);
    final double skyRadius = w * 0.72;
    canvas.drawCircle(
      skyCenter,
      skyRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            palette.portalWashSky.withValues(alpha: 0.25),
            palette.portalWashSky.withValues(alpha: 0.06),
            palette.bgCanvas.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.52, 1.0],
        ).createShader(Rect.fromCircle(center: skyCenter, radius: skyRadius)),
    );

    final Offset periCenter = Offset(w * 0.88, h * 0.24);
    final double periRadius = w * 0.62;
    canvas.drawCircle(
      periCenter,
      periRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            palette.portalWashPeriwinkle.withValues(alpha: 0.20),
            palette.bgCanvas.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 1.0],
        ).createShader(Rect.fromCircle(center: periCenter, radius: periRadius)),
    );

    final Offset apricotCenter = Offset(w * 0.82, h * 0.78);
    final double apricotRadius = w * 0.56;
    canvas.drawCircle(
      apricotCenter,
      apricotRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            palette.portalWashApricot.withValues(alpha: 0.15),
            palette.bgCanvas.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 1.0],
        ).createShader(
          Rect.fromCircle(center: apricotCenter, radius: apricotRadius),
        ),
    );
  }

  @override
  bool shouldRepaint(covariant _DarkSplashAtmosphericPainter oldDelegate) =>
      oldDelegate.palette != palette;
}
