import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_tokens.dart';
import 'app_icon.dart';

/// Fisika pantul ringan agar tarikan ke bawah di posisi paling atas terasa
/// empuk, responsif, dan langsung memantul mulus ke atas saat dilepas di Android.
class LightBounceScrollPhysics extends BouncingScrollPhysics {
  const LightBounceScrollPhysics({super.parent});

  @override
  LightBounceScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      LightBounceScrollPhysics(parent: buildParent(ancestor));

  @override
  double frictionFactor(double overscrollFraction) {
    // Lebih ringan dari BouncingScrollPhysics bawaan (0.52) sehingga tarikan
    // awal tidak terasa berat, namun tetap elastis halus di ujung.
    final clamped = overscrollFraction.clamp(0.0, 1.0);
    return 0.78 * math.pow(1.0 - clamped * 0.65, 2);
  }
}

/// Wrapper scroll pull-to-refresh elastis yang menarik seluruh konten ke bawah
/// lalu memantulkannya kembali ke atas saat dilepas.
///
/// Dua mode perilaku:
/// - [handoffToHeaderSpinner] = `true` (Home, Presensi, Layanan):
///   saat ditarik ke bawah melewati ambang ringan ([triggerDistance]), ikon
///   reload muncul halus di celah atas; begitu dilepas dan konten memantul ke
///   atas, ikon tarikan langsung hilang dan proses muat diserahkan ke tombol
///   reload berputar di kanan atas header (tanpa spinner ganda).
/// - [handoffToHeaderSpinner] = `false` (Profile):
///   menggunakan `CupertinoSliverRefreshControl` ringan dengan ambang kecil
///   agar konten tertarik turun lalu menahan indikator muat ringkas di atas
///   hingga selesai.
class SoftBounceRefreshScrollView extends StatefulWidget {
  const SoftBounceRefreshScrollView({
    super.key,
    required this.onRefresh,
    required this.padding,
    required this.children,
    this.fillRemaining,
    this.handoffToHeaderSpinner = true,
    this.triggerDistance = 52.0,
    this.controller,
  });

  final Future<void> Function() onRefresh;
  final EdgeInsets padding;
  final List<Widget> children;
  final Widget? fillRemaining;
  final bool handoffToHeaderSpinner;
  final double triggerDistance;
  final ScrollController? controller;

  @override
  State<SoftBounceRefreshScrollView> createState() =>
      _SoftBounceRefreshScrollViewState();
}

class _SoftBounceRefreshScrollViewState
    extends State<SoftBounceRefreshScrollView> {
  double _pullExtent = 0.0;
  bool _pointerDown = false;
  bool _armed = false;
  bool _releasedPendingReset = false;
  bool _refreshInFlight = false;

  void _triggerHandoffRefresh() {
    if (_refreshInFlight) return;
    _refreshInFlight = true;
    unawaited(
      widget.onRefresh().whenComplete(() {
        _refreshInFlight = false;
      }),
    );
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (!widget.handoffToHeaderSpinner) return false;
    if (notification.depth != 0) return false;

    final pixels = notification.metrics.pixels;
    final overscroll = pixels < 0 ? -pixels : 0.0;

    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) {
        _pointerDown = true;
        _releasedPendingReset = false;
      }
    } else if (notification is ScrollUpdateNotification) {
      final isDragging = notification.dragDetails != null;
      if (isDragging) {
        _pointerDown = true;
        if (overscroll >= widget.triggerDistance && !_armed) {
          _armed = true;
          HapticFeedback.lightImpact();
        } else if (overscroll < widget.triggerDistance * 0.75 && _armed) {
          _armed = false;
        }
        if ((_pullExtent - overscroll).abs() > 0.5) {
          setState(() => _pullExtent = overscroll);
        }
      } else if (_pointerDown) {
        // Jari baru dilepas: bila ambang tercapai, segera hilangkan ikon tarik
        // dan serahkan status loading ke tombol reload berputar di header kanan atas.
        _pointerDown = false;
        final shouldFire = _armed;
        _armed = false;
        _releasedPendingReset = true;
        if (_pullExtent != 0.0) {
          setState(() => _pullExtent = 0.0);
        }
        if (shouldFire) {
          _triggerHandoffRefresh();
        }
      } else if (overscroll <= 0.5 && _releasedPendingReset) {
        _releasedPendingReset = false;
      }
    } else if (notification is ScrollEndNotification) {
      final shouldFire = _pointerDown && _armed;
      _pointerDown = false;
      _armed = false;
      _releasedPendingReset = false;
      if (_pullExtent != 0.0) {
        setState(() => _pullExtent = 0.0);
      }
      if (shouldFire) {
        _triggerHandoffRefresh();
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    const physics = LightBounceScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    );

    if (!widget.handoffToHeaderSpinner) {
      final safeTop = MediaQuery.paddingOf(context).top;
      final contentTopPad = (widget.padding.top - safeTop).clamp(0.0, 200.0);
      return CustomScrollView(
        controller: widget.controller,
        physics: physics,
        slivers: [
          SliverPadding(
            padding: EdgeInsets.only(top: safeTop),
            sliver: CupertinoSliverRefreshControl(
              refreshTriggerPullDistance: widget.triggerDistance,
              refreshIndicatorExtent: 46.0,
              onRefresh: widget.onRefresh,
              builder: _buildProfileRefreshIndicator,
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              widget.padding.left,
              contentTopPad,
              widget.padding.right,
              widget.padding.bottom,
            ),
            sliver: SliverList(
              delegate: SliverChildListDelegate(widget.children),
            ),
          ),
        ],
      );
    }

    final showIndicator =
        !_releasedPendingReset && _pointerDown && _pullExtent > 6.0;
    final progress = (_pullExtent / widget.triggerDistance).clamp(0.0, 1.0);
    final topBase = MediaQuery.paddingOf(context).top + 8.0;

    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: CustomScrollView(
            controller: widget.controller,
            physics: physics,
            slivers: [
              SliverPadding(
                padding: widget.fillRemaining == null
                    ? widget.padding
                    : EdgeInsets.fromLTRB(
                        widget.padding.left,
                        widget.padding.top,
                        widget.padding.right,
                        0,
                      ),
                sliver: SliverList(
                  delegate: SliverChildListDelegate(widget.children),
                ),
              ),
              if (widget.fillRemaining != null)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    widget.padding.left,
                    0,
                    widget.padding.right,
                    widget.padding.bottom,
                  ),
                  sliver: SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: widget.fillRemaining),
                  ),
                ),
            ],
          ),
        ),
        if (showIndicator)
          Positioned(
            top: topBase + ((_pullExtent - 34.0) * 0.35).clamp(0.0, 26.0),
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Opacity(
                  opacity: ((progress - 0.12) / 0.88).clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 0.78 + (progress * 0.22),
                    child: Builder(
                      builder: (context) {
                        final p = context.palette;
                        return Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: p.surfaceElevated,
                            shape: BoxShape.circle,
                            border: p.isDark
                                ? Border.all(color: p.cardBorder)
                                : null,
                            boxShadow: p.cardShadow,
                          ),
                          alignment: Alignment.center,
                          child: Transform.rotate(
                            angle: progress * math.pi * 1.4,
                            child: AppSvgIcon(
                              AppIcons.sync,
                              size: 18,
                              color: _armed ? p.accentBlueFg : p.textSecondary,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  static Widget _buildProfileRefreshIndicator(
    BuildContext context,
    RefreshIndicatorMode refreshState,
    double pulledExtent,
    double refreshTriggerPullDistance,
    double refreshIndicatorExtent,
  ) {
    final progress =
        (pulledExtent / refreshTriggerPullDistance).clamp(0.0, 1.0);
    final isSpinning = refreshState == RefreshIndicatorMode.refresh ||
        refreshState == RefreshIndicatorMode.armed;
    final isDone = refreshState == RefreshIndicatorMode.done;
    final opacity = isDone
        ? (pulledExtent / refreshIndicatorExtent).clamp(0.0, 1.0)
        : (isSpinning ? 1.0 : ((progress - 0.1) / 0.9).clamp(0.0, 1.0));

    if (opacity <= 0.01) return const SizedBox.shrink();

    final p = AppPalette.of(context);
    return Center(
      child: Opacity(
        opacity: opacity,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: p.surfaceElevated,
            shape: BoxShape.circle,
            border: p.isDark ? Border.all(color: p.cardBorder) : null,
            boxShadow: p.cardShadow,
          ),
          alignment: Alignment.center,
          child: isSpinning
              ? const _CompactSpinningSyncIcon()
              : Transform.rotate(
                  angle: progress * math.pi * 1.4,
                  child: AppSvgIcon(
                    AppIcons.sync,
                    size: 18,
                    color: p.accentBlueFg,
                  ),
                ),
        ),
      ),
    );
  }
}

class _CompactSpinningSyncIcon extends StatefulWidget {
  const _CompactSpinningSyncIcon();

  @override
  State<_CompactSpinningSyncIcon> createState() =>
      _CompactSpinningSyncIconState();
}

class _CompactSpinningSyncIconState extends State<_CompactSpinningSyncIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (!reduced && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (reduced && _ctrl.isAnimating) {
      _ctrl.stop();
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
    return RotationTransition(
      turns: _ctrl,
      child: AppSvgIcon(
        AppIcons.sync,
        size: 18,
        color: p.accentBlueFg,
      ),
    );
  }
}
