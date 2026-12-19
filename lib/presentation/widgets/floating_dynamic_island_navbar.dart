import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/theme/app_tokens.dart';
import 'app_icon.dart';

/// Item definisi untuk satu tab pada [FloatingDynamicIslandNavbar].
class DynamicIslandNavItem {
  const DynamicIslandNavItem({
    required this.label,
    required this.outlineIcon,
    required this.fillIcon,
    this.semanticLabel,
    this.slotKey,
  });

  final String label;
  final String outlineIcon;
  final String fillIcon;
  final String? semanticLabel;
  final Key? slotKey;
}

/// Bilah navigasi mengambang berbentuk kapsul dengan highlight oranye `#FF7A00`,
/// radius konsentris (`R_outer 32 = R_inner 26 + padding 6`), transisi warna
/// ikon `#1E293B` <-> `#FFFFFF` halus, serta fisika karet (*rubber squash & stretch*).
class FloatingDynamicIslandNavbar extends StatefulWidget {
  const FloatingDynamicIslandNavbar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
  }) : assert(items.length >= 2);

  final List<DynamicIslandNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  State<FloatingDynamicIslandNavbar> createState() =>
      _FloatingDynamicIslandNavbarState();
}

class _FloatingDynamicIslandNavbarState
    extends State<FloatingDynamicIslandNavbar> with TickerProviderStateMixin {
  static const double _outerHeight = 64.0;
  static const double _padding = 6.0;
  static const double _innerHeight = _outerHeight - _padding * 2; // 52px -> R=26

  static const SpringDescription _edgeSpring = SpringDescription(
    mass: 0.9,
    stiffness: 420,
    damping: 18,
  );
  static const SpringDescription _middleSpring = SpringDescription(
    mass: 0.8,
    stiffness: 380,
    damping: 24,
  );

  late final AnimationController _posController;
  late final AnimationController _squashController;
  late final AnimationController _sameTabController;
  bool _targetIsEdge = false;
  int _travelDir = 0; // -1 kiri, +1 kanan, 0 diam
  int _sameTabIndex = 0;
  double _prevPulseDx = 0.0;
  double _prevPulseDy = 0.0;

  @override
  void initState() {
    super.initState();
    _posController = AnimationController.unbounded(
      vsync: this,
      value: widget.currentIndex.toDouble(),
    );
    _squashController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _sameTabController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    );
  }

  @override
  void didUpdateWidget(covariant FloatingDynamicIslandNavbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex) {
      _sameTabController.stop();
      _sameTabController.value = 0.0;
      _prevPulseDx = 0.0;
      _prevPulseDy = 0.0;
      _animateTo(widget.currentIndex, fromIndex: oldWidget.currentIndex);
    }
  }

  void _animateTo(int toIndex, {required int fromIndex}) {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final target = toIndex.toDouble();
    final isEdge = toIndex == 0 || toIndex == widget.items.length - 1;
    _targetIsEdge = isEdge;
    _travelDir = (toIndex - fromIndex).sign;

    if (reducedMotion || toIndex == fromIndex) {
      _posController.value = target;
      _squashController.value = 0;
      return;
    }

    final sim = SpringSimulation(
      isEdge ? _edgeSpring : _middleSpring,
      _posController.value,
      target,
      (_travelDir * (isEdge ? 2.4 : 1.5)),
    );
    _posController.animateWith(sim);
    _squashController.forward(from: 0.0);
  }

  void _triggerSameTabJelly(int index) {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reducedMotion) return;

    final (curDx, curDy) = _sameTabController.isAnimating
        ? _sameTabOffset(_sameTabController.value)
        : (0.0, 0.0);
    _prevPulseDx = curDx;
    _prevPulseDy = curDy;
    _sameTabIndex = index;
    _targetIsEdge = index == 0 || index == widget.items.length - 1;
    _travelDir = 0;
    _sameTabController.forward(from: 0.0);
  }

  @override
  void dispose() {
    _posController.dispose();
    _squashController.dispose();
    _sameTabController.dispose();
    super.dispose();
  }

  /// Gelombang harmoni teredam kontinu (`C^infty`) untuk animasi kenyal saat
  /// tab aktif ditekan ulang tanpa patah-patah meski ditekan berulang cepat.
  (double dx, double dy) _sameTabOffset(double t) {
    if (t <= 0.0 || t >= 1.0) return (0.0, 0.0);
    final wave = math.sin(t * 3.0 * math.pi) * math.exp(-2.8 * t);
    final carry =
        t < 0.22 ? (1.0 - Curves.easeOut.transform(t / 0.22)) : 0.0;
    final ampX = _targetIsEdge ? 0.18 : 0.16;
    final ampY = _targetIsEdge ? 0.15 : 0.14;
    return (
      ampX * wave + _prevPulseDx * carry,
      -ampY * wave + _prevPulseDy * carry,
    );
  }

  /// Menghitung (scaleX, scaleY, edgeImpactNudgeFactor) sesuai fase fisika karet.
  (double sx, double sy, double wallShift) _rubberDeform(double t) {
    if (t <= 0.0 || t >= 1.0) return (1.0, 1.0, 0.0);

    final launchSx = _targetIsEdge ? 1.25 : 1.15;
    final launchSy = _targetIsEdge ? 0.85 : 0.90;
    final impactSx = _targetIsEdge ? 0.72 : 0.88;
    final impactSy = _targetIsEdge ? 1.22 : 1.10;

    if (t < 0.38) {
      // Fase 1: Launch & horizontal stretch
      final p = Curves.easeOut.transform(t / 0.38);
      return (
        _lerp(1.0, launchSx, p),
        _lerp(1.0, launchSy, p),
        0.0,
      );
    }
    if (t < 0.70) {
      // Fase 2: Wall impact / overshoot squash
      final p = Curves.easeInOut.transform((t - 0.38) / 0.32);
      return (
        _lerp(launchSx, impactSx, p),
        _lerp(launchSy, impactSy, p),
        _targetIsEdge ? math.sin(p * math.pi) : 0.0,
      );
    }
    // Fase 3: Elastic rebound settle -> 1.0
    final p = Curves.easeOutBack.transform((t - 0.70) / 0.30);
    return (
      _lerp(impactSx, 1.0, p),
      _lerp(impactSy, 1.0, p),
      0.0,
    );
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final count = widget.items.length;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        0,
        18,
        math.max(18.0, bottomInset + 10.0),
      ),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            height: _outerHeight,
            decoration: BoxDecoration(
              color: p.navbarBg,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              border: p.isDark ? Border.all(color: p.navbarBorder) : null,
              boxShadow: p.floatingNavbarShadow,
            ),
            padding: const EdgeInsets.all(_padding),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final trackWidth = constraints.maxWidth;
                final slotWidth = trackWidth / count;

                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Indikator oranye dengan fisika karet squash & stretch.
                    AnimatedBuilder(
                      animation: Listenable.merge(<Listenable>[
                        _posController,
                        _squashController,
                        _sameTabController,
                      ]),
                      builder: (context, _) {
                        final maxPos = (count - 1).toDouble();
                        final pos = _posController.value.clamp(-0.08, maxPos + 0.08);
                        final (switchSx, switchSy, wallShift) =
                            _rubberDeform(_squashController.value);
                        final (pulseDx, pulseDy) =
                            _sameTabOffset(_sameTabController.value);
                        final sx = switchSx + pulseDx;
                        final sy = switchSy + pulseDy;
                        // Jaga agar efek wall impact tetap aman dalam batas padding 4px.
                        final rawLeft = pos * slotWidth + (_travelDir * wallShift * 2.0);
                        final maxLeft = trackWidth - slotWidth + 2.0;
                        final left = rawLeft.clamp(-2.0, maxLeft);

                        final Alignment scaleAlignment;
                        if (_travelDir != 0) {
                          scaleAlignment = _travelDir < 0 && _targetIsEdge
                              ? Alignment.centerLeft
                              : _travelDir > 0 && _targetIsEdge
                                  ? Alignment.centerRight
                                  : Alignment.center;
                        } else if (_sameTabIndex == 0) {
                          scaleAlignment = Alignment.centerLeft;
                        } else if (_sameTabIndex == count - 1) {
                          scaleAlignment = Alignment.centerRight;
                        } else {
                          scaleAlignment = Alignment.center;
                        }

                        return Positioned(
                          key: const ValueKey<String>(
                            'navbar-active-jelly-pill',
                          ),
                          left: left,
                          top: 0,
                          width: slotWidth,
                          height: _innerHeight,
                          child: Transform(
                            alignment: scaleAlignment,
                            transform: Matrix4.diagonal3Values(sx, sy, 1.0),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: p.isDark
                                    ? null
                                    : AppColors.accentOrange,
                                gradient: p.isDark
                                    ? LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: <Color>[
                                          p.navbarActiveOrangeStart,
                                          p.navbarActiveOrangeEnd,
                                        ],
                                      )
                                    : null,
                                border: p.isDark
                                    ? Border.all(
                                        color: const Color(0x3DFFB078),
                                        width: 0.9,
                                      )
                                    : null,
                                boxShadow: p.isDark
                                    ? const <BoxShadow>[
                                        BoxShadow(
                                          color: Color(0x47E85D04),
                                          offset: Offset(0, 4),
                                          blurRadius: 14,
                                        ),
                                      ]
                                    : null,
                                borderRadius: BorderRadius.circular(
                                  _innerHeight / 2,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),

                    // Baris 4 menu navigasi.
                    Row(
                      children: [
                        for (var i = 0; i < count; i++)
                          Expanded(
                            child: AnimatedBuilder(
                              animation: _sameTabController,
                              builder: (context, child) {
                                if (i != widget.currentIndex ||
                                    _sameTabController.value <= 0.0 ||
                                    _sameTabController.value >= 1.0) {
                                  return child!;
                                }
                                final (dx, dy) =
                                    _sameTabOffset(_sameTabController.value);
                                return Transform(
                                  alignment: Alignment.center,
                                  transform: Matrix4.diagonal3Values(
                                    1.0 + dx * 0.42,
                                    1.0 + dy * 0.42,
                                    1.0,
                                  ),
                                  child: child,
                                );
                              },
                              child: _NavSlotButton(
                                key: widget.items[i].slotKey,
                                item: widget.items[i],
                                selected: i == widget.currentIndex,
                                onTap: () {
                                  if (i == widget.currentIndex) {
                                    _triggerSameTabJelly(i);
                                  }
                                  widget.onTap(i);
                                },
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _NavSlotButton extends StatelessWidget {
  const _NavSlotButton({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final DynamicIslandNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final targetColor = selected ? Colors.white : p.textPrimary;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final colorDuration =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 250);

    return Semantics(
      button: true,
      selected: selected,
      label: item.semanticLabel ?? item.label,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          splashColor: p.accentOrange.withValues(alpha: 0.14),
          child: SizedBox(
            height: 52,
            child: TweenAnimationBuilder<Color?>(
              duration: colorDuration,
              curve: Curves.easeInOut,
              tween: ColorTween(end: targetColor),
              builder: (context, color, _) {
                final c = color ?? targetColor;
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppSvgIcon(
                      selected ? item.fillIcon : item.outlineIcon,
                      size: 20,
                      color: c,
                    ),
                    const SizedBox(height: 2),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: AppTextStyles.fontFamily,
                          fontSize: 10.5,
                          height: 1.1,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          color: c,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

