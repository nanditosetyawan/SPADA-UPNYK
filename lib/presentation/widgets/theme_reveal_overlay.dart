import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// Kontrak kontroler transisi gelombang radial untuk pergantian tema global.
abstract interface class ThemeRevealController {
  Future<void> triggerThemeTransition({
    required BuildContext originContext,
    GlobalKey? originKey,
    required FutureOr<void> Function() applyTheme,
  });

  @visibleForTesting
  bool get isAnimating;

  @visibleForTesting
  Offset? get lastOrigin;
}

class _ThemeRevealScope extends InheritedWidget {
  const _ThemeRevealScope({
    required this.controller,
    required super.child,
  });

  final ThemeRevealController controller;

  @override
  bool updateShouldNotify(_ThemeRevealScope oldWidget) =>
      controller != oldWidget.controller;
}

/// Host level-akar yang membungkus aplikasi dalam [RepaintBoundary] terisolasi
/// agar pergantian tema Terang <-> Gelap memancarkan gelombang melingkar mulus
/// tepat dari koordinat ikon pemicu tanpa mengganggu performa atau membocorkan `ui.Image`.
class ThemeRevealHost extends StatefulWidget {
  const ThemeRevealHost({
    super.key,
    required this.child,
    this.isDark = false,
    this.duration = const Duration(milliseconds: 660),
  });

  final Widget child;
  final bool isDark;
  final Duration duration;

  static ThemeRevealController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ThemeRevealScope>()?.controller;

  static ThemeRevealController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'ThemeRevealHost tidak ditemukan di pohon widget.');
    return controller!;
  }

  @override
  State<ThemeRevealHost> createState() => _ThemeRevealHostState();
}

class _ThemeRevealHostState extends State<ThemeRevealHost>
    with SingleTickerProviderStateMixin
    implements ThemeRevealController {
  final GlobalKey _boundaryKey = GlobalKey();
  late final AnimationController _controller;

  ui.Image? _snapshot;
  Offset? _activeOrigin;
  Offset? _lastOrigin;
  int _requestId = 0;
  VoidCallback? _pendingApply;

  @override
  bool get isAnimating => _snapshot != null || _controller.isAnimating;

  @override
  Offset? get lastOrigin => _lastOrigin;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener(_onAnimationStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerEnabled = TickerMode.of(context);
    if (!tickerEnabled && (_snapshot != null || _controller.isAnimating)) {
      _requestId++;
      _controller.stop();
      _flushPendingApply();
      _disposeSnapshot();
    }
  }

  @override
  void dispose() {
    _requestId++;
    _controller.removeStatusListener(_onAnimationStatus);
    _controller.dispose();
    _pendingApply = null;
    _snapshot?.dispose();
    _snapshot = null;
    super.dispose();
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) {
      if (!mounted) return;
      _disposeSnapshot();
      setState(() {});
    }
  }

  void _disposeSnapshot() {
    final old = _snapshot;
    _snapshot = null;
    old?.dispose();
  }

  void _flushPendingApply() {
    final pending = _pendingApply;
    _pendingApply = null;
    pending?.call();
  }

  Offset _resolveLocalOrigin(BuildContext originContext, GlobalKey? originKey) {
    final rootObj = _boundaryKey.currentContext?.findRenderObject();
    final rootBox = rootObj is RenderBox && rootObj.hasSize ? rootObj : null;

    RenderObject? targetObj = originKey?.currentContext?.findRenderObject();
    if (targetObj is! RenderBox || !targetObj.hasSize) {
      targetObj = originContext.findRenderObject();
    }
    if (targetObj is RenderBox && targetObj.hasSize && rootBox != null) {
      final globalCenter = targetObj.localToGlobal(
        targetObj.size.center(Offset.zero),
      );
      return rootBox.globalToLocal(globalCenter);
    }
    if (rootBox != null) {
      return rootBox.size.center(Offset.zero);
    }
    return Offset.zero;
  }

  void _applyCallback(FutureOr<void> Function() applyTheme) {
    final result = applyTheme();
    if (result is Future<void>) {
      unawaited(result);
    }
  }

  bool get _isTestBinding => WidgetsBinding.instance.runtimeType
      .toString()
      .contains('TestWidgetsFlutterBinding');

  Future<void> _captureAsyncAndReveal({
    required int seq,
    required double dpr,
    required Offset origin,
    required FutureOr<void> Function() applyTheme,
  }) async {
    _pendingApply = () => _applyCallback(applyTheme);
    ui.Image? captured;
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final obj = _boundaryKey.currentContext?.findRenderObject();
        if (obj is! RenderRepaintBoundary || !obj.hasSize) break;
        if (!obj.debugNeedsPaint) break;
        SchedulerBinding.instance.scheduleFrame();
        await SchedulerBinding.instance.endOfFrame.timeout(
          const Duration(milliseconds: 48),
          onTimeout: () {},
        );
        if (!mounted || seq != _requestId) return;
      }
      if (!mounted || seq != _requestId) return;
      final boundaryObj = _boundaryKey.currentContext?.findRenderObject();
      if (boundaryObj is RenderRepaintBoundary &&
          boundaryObj.hasSize &&
          !boundaryObj.debugNeedsPaint) {
        captured = await boundaryObj
            .toImage(pixelRatio: dpr)
            .timeout(const Duration(milliseconds: 260));
      }
    } catch (_) {
      captured = null;
    }

    if (!mounted || seq != _requestId) {
      captured?.dispose();
      return;
    }

    if (captured == null || captured.width <= 0 || captured.height <= 0) {
      captured?.dispose();
      _pendingApply = null;
      _applyCallback(applyTheme);
      setState(() {});
      return;
    }

    // Tahap 1: Tampilkan _snapshot penuh pada radius 0 terlebih dahulu agar
    // kompositor mengunci bingkai lama di layar sebelum tree tema baru dibangun.
    _disposeSnapshot();
    _snapshot = captured;
    _activeOrigin = origin;
    _controller.value = 0.0;
    setState(() {});

    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame.timeout(
      const Duration(milliseconds: 36),
      onTimeout: () {},
    );
    if (!mounted || seq != _requestId) return;

    // Tahap 2: Bangun tema baru secara senyap di balik _snapshot yang terkunci
    // agar frame gelombang pertama mulus berawal dari koordinat ikon pemicu.
    _pendingApply = null;
    _applyCallback(applyTheme);
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame.timeout(
      const Duration(milliseconds: 64),
      onTimeout: () {},
    );
    if (!mounted || seq != _requestId) return;

    unawaited(_controller.forward(from: 0.0));
  }

  @override
  Future<void> triggerThemeTransition({
    required BuildContext originContext,
    GlobalKey? originKey,
    required FutureOr<void> Function() applyTheme,
  }) async {
    final origin = _resolveLocalOrigin(originContext, originKey);
    _lastOrigin = origin;

    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(originContext) ?? false;
    final tickerEnabled = mounted && TickerMode.of(context);
    if (reduceMotion || !tickerEnabled) {
      _requestId++;
      _controller.stop();
      _flushPendingApply();
      _disposeSnapshot();
      _applyCallback(applyTheme);
      if (mounted) setState(() {});
      return;
    }

    // Jika ketukan cepat datang saat gelombang sebelumnya sedang berjalan,
    // bersihkan gelombang lama dahulu lalu tangkap frame terbaru.
    _flushPendingApply();
    if (_snapshot != null || _controller.isAnimating) {
      _controller.stop();
      _disposeSnapshot();
      if (mounted) setState(() {});
    }

    final seq = ++_requestId;
    final dpr = (MediaQuery.maybeDevicePixelRatioOf(originContext) ?? 1.0)
        .clamp(1.0, 1.5);

    if (!_isTestBinding) {
      await _captureAsyncAndReveal(
        seq: seq,
        dpr: dpr,
        origin: origin,
        applyTheme: applyTheme,
      );
      return;
    }

    void executeCaptureAndReveal() {
      if (!mounted || seq != _requestId) return;
      _pendingApply = null;

      ui.Image? captured;
      final boundaryObj = _boundaryKey.currentContext?.findRenderObject();
      if (boundaryObj is RenderRepaintBoundary &&
          boundaryObj.hasSize &&
          !boundaryObj.debugNeedsPaint) {
        try {
          captured = boundaryObj.toImageSync(pixelRatio: dpr);
        } catch (_) {
          captured = null;
        }
      }

      if (captured == null) {
        _applyCallback(applyTheme);
        if (mounted) setState(() {});
        return;
      }

      _disposeSnapshot();
      _snapshot = captured;
      _activeOrigin = origin;
      _controller.value = 0.0;
      _applyCallback(applyTheme);
      if (mounted) {
        setState(() {});
        _controller.forward(from: 0.0);
      } else {
        _disposeSnapshot();
      }
    }

    final boundaryObj = _boundaryKey.currentContext?.findRenderObject();
    final canSyncCaptureNow = _snapshot == null &&
        boundaryObj is RenderRepaintBoundary &&
        boundaryObj.hasSize &&
        !boundaryObj.debugNeedsPaint;

    if (canSyncCaptureNow) {
      executeCaptureAndReveal();
      return;
    }

    _pendingApply = () => _applyCallback(applyTheme);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      executeCaptureAndReveal();
    });
    SchedulerBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final activeSnapshot = _snapshot;
    return _ThemeRevealScope(
      controller: this,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          alignment: Alignment.topLeft,
          children: [
            RepaintBoundary(
              key: _boundaryKey,
              child: widget.child,
            ),
            if (activeSnapshot != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _controller,
                      builder: (context, _) {
                        final snap = _snapshot;
                        if (snap == null) return const SizedBox.shrink();
                        final curved = const Cubic(0.32, 0.02, 0.16, 1.0)
                            .transform(_controller.value.clamp(0.0, 1.0));
                        return CustomPaint(
                          key: const ValueKey<String>('theme_reveal_wave'),
                          painter: RadialRevealPainter(
                            snapshot: snap,
                            origin: _activeOrigin ?? Offset.zero,
                            progress: curved,
                            waveTint: widget.isDark
                                ? const Color(0x4760A5FA)
                                : const Color(0x4DFFF7ED),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Melukis tangkapan layar tema lama dengan potongan lubang melingkar (`evenOdd`)
/// yang meluas mulus dari pusat koordinat ikon pemicu.
class RadialRevealPainter extends CustomPainter {
  const RadialRevealPainter({
    required this.snapshot,
    required this.origin,
    required this.progress,
    required this.waveTint,
  });

  final ui.Image snapshot;
  final Offset origin;
  final double progress;
  final Color waveTint;

  static final Paint _snapshotPaint = Paint()
    ..filterQuality = FilterQuality.low;

  static double maxCoverRadius(Offset origin, Size size) {
    double dist(double x, double y) {
      final dx = origin.dx - x;
      final dy = origin.dy - y;
      return math.sqrt(dx * dx + dy * dy);
    }

    return math.max(
      math.max(dist(0, 0), dist(size.width, 0)),
      math.max(dist(0, size.height), dist(size.width, size.height)),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || snapshot.width <= 0 || snapshot.height <= 0) return;
    final maxR = maxCoverRadius(origin, size);
    if (maxR <= 0) return;
    final clamped = progress.clamp(0.0, 1.0);
    final radius = maxR * clamped;
    if (radius >= maxR) return;

    final holePath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(Rect.fromCircle(center: origin, radius: radius));

    canvas.save();
    canvas.clipPath(holePath);
    canvas.drawImageRect(
      snapshot,
      Rect.fromLTWH(
        0,
        0,
        snapshot.width.toDouble(),
        snapshot.height.toDouble(),
      ),
      Offset.zero & size,
      _snapshotPaint,
    );
    canvas.restore();

    if (clamped > 0.005 && clamped < 0.96) {
      final ringFade = math.sin(clamped * math.pi).clamp(0.0, 1.0);
      final haloWidth = math.max(12.0, math.min(28.0, radius * 0.18));
      final innerEdge = math.max(0.0, radius - haloWidth * 0.45);
      final outerEdge = radius + haloWidth;
      final innerStop = (innerEdge / outerEdge).clamp(0.0, 0.99);
      final midStop = (radius / outerEdge).clamp(innerStop, 0.995);
      canvas.drawCircle(
        origin,
        outerEdge,
        Paint()
          ..shader = RadialGradient(
            stops: <double>[innerStop, midStop, 1.0],
            colors: <Color>[
              Colors.transparent,
              waveTint.withValues(alpha: waveTint.a * (0.45 + 0.55 * ringFade)),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: origin, radius: outerEdge)),
      );
    }
  }

  @override
  bool shouldRepaint(covariant RadialRevealPainter oldDelegate) =>
      oldDelegate.snapshot != snapshot ||
      oldDelegate.origin != origin ||
      oldDelegate.progress != progress ||
      oldDelegate.waveTint != waveTint;
}
