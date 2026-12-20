import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../providers/tutorial_provider.dart';
import 'app_icon.dart';

/// Overlay tutorial interaktif dengan layar memutih semi-transparan yang
/// mengecualikan area target klik nyata, teks ringkas, dan tombol SKIP kecil.
class InteractiveTutorialOverlay extends ConsumerStatefulWidget {
  const InteractiveTutorialOverlay({super.key});

  @override
  ConsumerState<InteractiveTutorialOverlay> createState() =>
      _InteractiveTutorialOverlayState();
}

class _InteractiveTutorialOverlayState
    extends ConsumerState<InteractiveTutorialOverlay> {
  Rect? _targetRect;
  TutorialStep? _lastStep;
  Timer? _settleTimer;
  bool _ensureVisibleSentForStep = false;

  @override
  void dispose() {
    _settleTimer?.cancel();
    super.dispose();
  }

  void _syncStep(TutorialState state) {
    if (!state.isActive) {
      _settleTimer?.cancel();
      _settleTimer = null;
      _lastStep = null;
      _ensureVisibleSentForStep = false;
      if (_targetRect != null && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _targetRect = null);
        });
      }
      return;
    }

    final step = state.step!;
    final spec = state.spec!;
    if (_lastStep != step) {
      _lastStep = step;
      _ensureVisibleSentForStep = false;
      _targetRect = null;
      _startSettleProbe(spec);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureTarget(spec, scrollIfNeeded: !_ensureVisibleSentForStep);
    });
  }

  void _startSettleProbe(TutorialStepSpec spec) {
    _settleTimer?.cancel();
    var ticks = 0;
    _settleTimer = Timer.periodic(const Duration(milliseconds: 55), (t) {
      ticks++;
      if (!mounted || _lastStep == null) {
        t.cancel();
        return;
      }
      final currentSpec = ref.read(tutorialProvider).spec;
      if (currentSpec == null) {
        t.cancel();
        return;
      }
      _measureTarget(
        currentSpec,
        scrollIfNeeded: !_ensureVisibleSentForStep,
      );
      if (ticks >= 10) {
        t.cancel();
      }
    });
  }

  void _measureTarget(
    TutorialStepSpec spec, {
    required bool scrollIfNeeded,
  }) {
    final targetCtx = TutorialTargets.keyOf(spec.targetId).currentContext;
    if (targetCtx == null || !targetCtx.mounted) {
      if (_targetRect != null && mounted) {
        setState(() => _targetRect = null);
      }
      return;
    }

    if (scrollIfNeeded) {
      _ensureVisibleSentForStep = true;
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      unawaited(
        Scrollable.ensureVisible(
          targetCtx,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: 0.4,
        ).whenComplete(() {
          if (mounted) {
            final latest = ref.read(tutorialProvider).spec;
            if (latest != null) {
              _measureTarget(latest, scrollIfNeeded: false);
            }
          }
        }),
      );
    }

    final ro = targetCtx.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) return;
    final topLeft = ro.localToGlobal(Offset.zero);
    final rawRect = topLeft & ro.size;
    final padded = Rect.fromLTRB(
      rawRect.left - spec.cutoutPadding.left,
      rawRect.top - spec.cutoutPadding.top,
      rawRect.right + spec.cutoutPadding.right,
      rawRect.bottom + spec.cutoutPadding.bottom,
    );

    if (_targetRect == null ||
        (_targetRect!.left - padded.left).abs() > 0.5 ||
        (_targetRect!.top - padded.top).abs() > 0.5 ||
        (_targetRect!.width - padded.width).abs() > 0.5 ||
        (_targetRect!.height - padded.height).abs() > 0.5) {
      if (mounted) setState(() => _targetRect = padded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(tutorialProvider);
    _syncStep(state);

    if (!state.isActive) return const SizedBox.shrink();
    final baseSpec = state.spec;
    if (baseSpec == null) return const SizedBox.shrink();
    final spec = TutorialState.specFor(
      state.step!,
      hasSavedCredential: state.hasSavedCredential,
      hasPendingDeadline: state.hasPendingDeadline,
      hasCourseCard: state.hasCourseCard,
      l10n: context.l10n,
    );

    final media = MediaQuery.of(context);
    final size = media.size;
    final pad = media.padding;
    final reduceMotion = media.disableAnimations;

    final cutout = _targetRect;
    final skipTop = pad.top + 6;
    const skipWidth = 76.0;
    const skipHeight = 44.0;
    final defaultSkipRect = Rect.fromLTWH(
      size.width - 16 - skipWidth,
      skipTop,
      skipWidth,
      skipHeight,
    );
    final placeSkipOnLeft =
        cutout != null && cutout.inflate(8).overlaps(defaultSkipRect);

    // Posisi kartu keterangan berlawanan dengan area klik agar tidak menutupi target.
    final cardMaxWidth = math.min(size.width - 32, 336.0);
    final bool placeBelow;
    double cardTop;
    if (cutout == null) {
      placeBelow = true;
      cardTop = pad.top + 72;
    } else {
      final spaceAbove = cutout.top - (pad.top + 54);
      final spaceBelow = (size.height - pad.bottom - 18) - cutout.bottom;
      placeBelow = spaceBelow >= spaceAbove || spaceAbove < 118;
      if (placeBelow) {
        cardTop = cutout.bottom + 10;
      } else {
        cardTop = cutout.top - 10;
      }
    }

    final cutoutCenterX = cutout?.center.dx ?? size.width / 2;
    final cardLeft = (cutoutCenterX - cardMaxWidth / 2)
        .clamp(16.0, math.max(16.0, size.width - cardMaxWidth - 16.0))
        .toDouble();
    final pointerLocalX = cutout == null
        ? null
        : (cutoutCenterX - cardLeft).clamp(24.0, cardMaxWidth - 24.0).toDouble();

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, opacity, child) => Opacity(
        opacity: opacity,
        child: child,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Penghalang sentuhan di luar area cutout: sentuhan di dalam lubang
            // diteruskan ke widget asli di bawahnya.
            _SpotlightHitBlocker(
              cutout: cutout,
              child: IgnorePointer(
                child: CustomPaint(
                  size: size,
                  painter: _WhitenedSpotlightPainter(
                    palette: context.palette,
                    cutout: cutout,
                    radius: spec.cutoutRadius,
                  ),
                ),
              ),
            ),
            if (cutout != null)
              Positioned(
                left: cardLeft,
                width: cardMaxWidth,
                top: placeBelow
                    ? cardTop
                        .clamp(
                          pad.top + 54.0,
                          math.max(
                            pad.top + 54.0,
                            size.height - pad.bottom - 132.0,
                          ),
                        )
                        .toDouble()
                    : null,
                bottom: !placeBelow
                    ? (size.height - cardTop)
                        .clamp(
                          pad.bottom + 18.0,
                          math.max(
                            pad.bottom + 18.0,
                            size.height - pad.top - 54.0,
                          ),
                        )
                        .toDouble()
                    : null,
                child: IgnorePointer(
                  child: _TutorialCalloutCard(
                    spec: spec,
                    pointerLocalX: pointerLocalX,
                    pointsUp: placeBelow,
                  ),
                ),
              ),
            Positioned(
              top: skipTop,
              left: placeSkipOnLeft ? 16 : null,
              right: placeSkipOnLeft ? null : 16,
              child: _SkipTextAction(
                key: const ValueKey<String>('tutorial_skip_button'),
                onTap: () => unawaited(
                  ref.read(tutorialProvider.notifier).skipActivePhase(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WhitenedSpotlightPainter extends CustomPainter {
  const _WhitenedSpotlightPainter({
    required this.palette,
    required this.cutout,
    required this.radius,
  });

  final AppPalette palette;
  final Rect? cutout;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    final scrimPaint = Paint()..color = palette.tutorialScrim;

    if (cutout == null) {
      canvas.drawPath(full, scrimPaint);
      return;
    }

    final holeRRect = RRect.fromRectAndRadius(
      cutout!,
      Radius.circular(radius),
    );
    final holePath = Path()..addRRect(holeRRect);
    final mask = Path.combine(PathOperation.difference, full, holePath);
    canvas.drawPath(mask, scrimPaint);

    final ringColor = palette.accentBlueFg;
    final outerRing = RRect.fromRectAndRadius(
      cutout!.inflate(3.5),
      Radius.circular(radius + 3.5),
    );
    canvas.drawRRect(
      outerRing,
      Paint()
        ..color = ringColor.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );

    canvas.drawRRect(
      holeRRect,
      Paint()
        ..color = ringColor.withValues(alpha: 0.78)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(covariant _WhitenedSpotlightPainter oldDelegate) =>
      oldDelegate.palette != palette ||
      oldDelegate.cutout != cutout ||
      oldDelegate.radius != radius;
}

class _TutorialCalloutCard extends StatelessWidget {
  const _TutorialCalloutCard({
    required this.spec,
    this.pointerLocalX,
    this.pointsUp = true,
  });

  final TutorialStepSpec spec;
  final double? pointerLocalX;
  final bool pointsUp;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final accentColor = spec.requiresLongPress
        ? p.accentOrange
        : p.accentBlueFg;

    final cardBody = Container(
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.searchBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: p.isDark
                ? Colors.black.withValues(alpha: 0.45)
                : AppColors.inkDark.withValues(alpha: 0.08),
            offset: const Offset(0, 6),
            blurRadius: 16,
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 3,
              decoration: BoxDecoration(
                color: accentColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          spec.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.cardTitle.copyWith(
                            fontSize: 14.5,
                            color: p.inkDark,
                            letterSpacing: -0.2,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                      if (spec.requiresLongPress) ...[
                        const SizedBox(width: 8),
                        AppSvgIcon(
                          AppIcons.timer,
                          size: 12,
                          color: p.warningFg,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          context.l10n.tutorialHoldChip,
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: p.warningFg,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    spec.description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.bodyMedium.copyWith(
                      fontSize: 13,
                      color: p.textOnInput,
                      height: 1.4,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (pointerLocalX == null) return cardBody;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pointsUp)
          SizedBox(
            height: 6,
            child: CustomPaint(
              painter: _CalloutPointerPainter(
                fillColor: p.surfaceElevated,
                borderColor: p.searchBorder,
                tipX: pointerLocalX!,
                pointsUp: true,
              ),
            ),
          ),
        cardBody,
        if (!pointsUp)
          SizedBox(
            height: 6,
            child: CustomPaint(
              painter: _CalloutPointerPainter(
                fillColor: p.surfaceElevated,
                borderColor: p.searchBorder,
                tipX: pointerLocalX!,
                pointsUp: false,
              ),
            ),
          ),
      ],
    );
  }
}

class _CalloutPointerPainter extends CustomPainter {
  const _CalloutPointerPainter({
    required this.fillColor,
    required this.borderColor,
    required this.tipX,
    required this.pointsUp,
  });

  final Color fillColor;
  final Color borderColor;
  final double tipX;
  final bool pointsUp;

  @override
  void paint(Canvas canvas, Size size) {
    const halfWidth = 6.0;
    final path = Path();
    if (pointsUp) {
      path
        ..moveTo(tipX - halfWidth, size.height)
        ..lineTo(tipX, 0)
        ..lineTo(tipX + halfWidth, size.height)
        ..close();
    } else {
      path
        ..moveTo(tipX - halfWidth, 0)
        ..lineTo(tipX, size.height)
        ..lineTo(tipX + halfWidth, 0)
        ..close();
    }
    canvas.drawPath(path, Paint()..color = fillColor);

    final edgePath = Path();
    if (pointsUp) {
      edgePath
        ..moveTo(tipX - halfWidth, size.height)
        ..lineTo(tipX, 0)
        ..lineTo(tipX + halfWidth, size.height);
    } else {
      edgePath
        ..moveTo(tipX - halfWidth, 0)
        ..lineTo(tipX, size.height)
        ..lineTo(tipX + halfWidth, 0);
    }
    canvas.drawPath(
      edgePath,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _CalloutPointerPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.tipX != tipX ||
      oldDelegate.pointsUp != pointsUp;
}

/// Teks aksi `SKIP` murni tanpa bingkai tombol/ikon agar bersih dan kontras.
class _SkipTextAction extends StatelessWidget {
  const _SkipTextAction({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    return Semantics(
      button: true,
      label: l10n.tutorialSkipTooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 44),
          child: Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Text(
                l10n.tutorialSkipBtn,
                style: AppTextStyles.caption.copyWith(
                  fontFamily: AppTextStyles.brandFontFamily,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 1.4,
                  color: p.inkDark,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Menghadang seluruh ketukan di luar [cutout] agar pengguna hanya berinteraksi
/// dengan komponen target selama tutorial berlangsung.
class _SpotlightHitBlocker extends SingleChildRenderObjectWidget {
  const _SpotlightHitBlocker({
    required this.cutout,
    required super.child,
  });

  final Rect? cutout;

  @override
  _RenderSpotlightHitBlocker createRenderObject(BuildContext context) {
    return _RenderSpotlightHitBlocker(cutout: cutout);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSpotlightHitBlocker renderObject,
  ) {
    renderObject.cutout = cutout;
  }
}

class _RenderSpotlightHitBlocker extends RenderProxyBox {
  _RenderSpotlightHitBlocker({Rect? cutout}) : _cutout = cutout;

  Rect? _cutout;
  set cutout(Rect? value) {
    if (_cutout == value) return;
    _cutout = value;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final hole = _cutout;
    if (hole != null && hole.contains(position)) {
      return false;
    }
    if (size.contains(position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }
}
