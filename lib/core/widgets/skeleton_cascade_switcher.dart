import 'package:flutter/material.dart';

/// Menyediakan progres animasi cascade tunggal dari induk ke seluruh item anak.
///
/// Menjamin [ListView.builder], [GridView.builder], maupun daftar dinamis
/// tidak pernah memutar ulang animasi saat pengguna menggulir naik-turun.
class StaggerCascadeScope extends InheritedWidget {
  const StaggerCascadeScope({
    super.key,
    required this.animation,
    required this.maxStaggerItems,
    required this.stepFraction,
    required this.itemSpanFraction,
    required super.child,
  });

  final Animation<double> animation;
  final int maxStaggerItems;
  final double stepFraction;
  final double itemSpanFraction;

  static StaggerCascadeScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<StaggerCascadeScope>();
  }

  @override
  bool updateShouldNotify(StaggerCascadeScope oldWidget) {
    return animation != oldWidget.animation ||
        maxStaggerItems != oldWidget.maxStaggerItems ||
        stepFraction != oldWidget.stepFraction ||
        itemSpanFraction != oldWidget.itemSpanFraction;
  }
}

/// Wrapper utama penukar Skeleton -> Data Asli dengan cross-fade top-aligned
/// dan satu [AnimationController] induk untuk seluruh gelombang Stagger Cascade.
class SkeletonCascadeSwitcher extends StatefulWidget {
  const SkeletonCascadeSwitcher({
    super.key,
    required this.isLoading,
    required this.skeleton,
    required this.child,
    this.animateOnFirstBuildIfLoaded = false,
    this.cascadeDuration = const Duration(milliseconds: 600),
    this.skeletonFadeOutDuration = const Duration(milliseconds: 200),
    this.maxStaggerItems = 6,
  });

  /// `true` saat data sedang dimuat pertama kali (belum ada data tampil).
  final bool isLoading;

  /// Widget kerangka skeleton/shimmer.
  final Widget skeleton;

  /// Widget konten asli (berisi daftar/blok yang dibungkus [StaggerCascadeItem]).
  final Widget child;

  /// Default `false`: jika data sudah ada di cache saat mount, langsung tampil tanpa delay.
  final bool animateOnFirstBuildIfLoaded;
  final Duration cascadeDuration;
  final Duration skeletonFadeOutDuration;
  final int maxStaggerItems;

  @override
  State<SkeletonCascadeSwitcher> createState() =>
      _SkeletonCascadeSwitcherState();
}

class _SkeletonCascadeSwitcherState extends State<SkeletonCascadeSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  bool get _isReducedMotion {
    final platformDisabled =
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures
            .disableAnimations;
    final mediaDisabled =
        mounted ? (MediaQuery.maybeDisableAnimationsOf(context) ?? false) : false;
    return platformDisabled || mediaDisabled;
  }

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.cascadeDuration,
    );

    if (!widget.isLoading) {
      if (widget.animateOnFirstBuildIfLoaded) {
        _controller.forward(from: 0.0);
      } else {
        _controller.value = 1.0;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isReducedMotion && !widget.isLoading) {
      _controller.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant SkeletonCascadeSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.cascadeDuration != widget.cascadeDuration) {
      _controller.duration = widget.cascadeDuration;
    }

    // Transisi utama: Skeleton (true) -> Data Asli (false)
    if (oldWidget.isLoading && !widget.isLoading) {
      if (_isReducedMotion) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
      }
    } else if (!oldWidget.isLoading && widget.isLoading) {
      // Kembali ke skeleton (misal reset filter/semester penuh tanpa data)
      _controller.reset();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double totalMs =
        widget.cascadeDuration.inMilliseconds.toDouble().clamp(300.0, 2000.0);
    // Target jeda 50ms per item, durasi tiap item ~320ms
    final double stepFraction = (50.0 / totalMs).clamp(0.05, 0.12);
    final double itemSpanFraction = (320.0 / totalMs).clamp(0.40, 0.70);
    final bool reduced = _isReducedMotion;

    return AnimatedSwitcher(
      duration: reduced ? Duration.zero : widget.skeletonFadeOutDuration,
      reverseDuration:
          reduced ? Duration.zero : const Duration(milliseconds: 160),
      // Top-aligned agar tidak ada lompatan vertikal saat tinggi skeleton != konten.
      layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
        return Stack(
          alignment: Alignment.topCenter,
          children: <Widget>[
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        );
      },
      transitionBuilder: (Widget child, Animation<double> animation) {
        if (child.key == const ValueKey<String>('cascade_content')) {
          final Animation<double> fastFade = CurvedAnimation(
            parent: animation,
            curve: const Interval(0.0, 0.55, curve: Curves.easeOut),
          );
          return FadeTransition(opacity: fastFade, child: child);
        }
        return FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        );
      },
      child: widget.isLoading
          ? KeyedSubtree(
              key: const ValueKey<String>('cascade_skeleton'),
              child: widget.skeleton,
            )
          : KeyedSubtree(
              key: const ValueKey<String>('cascade_content'),
              child: StaggerCascadeScope(
                animation: _controller,
                maxStaggerItems: widget.maxStaggerItems,
                stepFraction: stepFraction,
                itemSpanFraction: itemSpanFraction,
                child: widget.child,
              ),
            ),
    );
  }
}

/// Bungkus setiap item baris, kartu, atau blok di dalam [SkeletonCascadeSwitcher].
///
/// Aman dipakai di [Column], [ListView.builder], [GridView.builder], maupun
/// daftar isi di dalam [CustomScrollView] tanpa memicu animasi ulang saat digulir.
class StaggerCascadeItem extends StatelessWidget {
  const StaggerCascadeItem({
    super.key,
    required this.index,
    required this.child,
    this.slideOffset = 12.0,
    this.axis = Axis.vertical,
    this.enableScale = true,
  });

  final int index;
  final Widget child;
  final double slideOffset;
  final Axis axis;
  final bool enableScale;

  @override
  Widget build(BuildContext context) {
    final StaggerCascadeScope? scope = StaggerCascadeScope.maybeOf(context);
    final bool disableAnimations = MediaQuery.disableAnimationsOf(context);

    // Jika di luar scope Cascade, kembalikan langsung child tanpa pembungkus.
    if (scope == null) {
      return child;
    }

    final double start = (index * scope.stepFraction).clamp(0.0, 0.45);
    final double end = (start + scope.itemSpanFraction).clamp(start + 0.12, 1.0);

    // Pertahankan kedalaman pohon widget (AnimatedBuilder > Opacity > Transform)
    // tetap seragam sepanjang siklus hidup agar rebuild setelah animasi usai
    // tidak pernah me-remount atau mereset State widget anak.
    return AnimatedBuilder(
      animation: scope.animation,
      child: child,
      builder: (BuildContext context, Widget? staticChild) {
        final double rawT = scope.animation.value;
        final bool settled = disableAnimations ||
            index < 0 ||
            index >= scope.maxStaggerItems ||
            rawT >= 1.0;

        final double v;
        if (settled) {
          v = 1.0;
        } else {
          final double localT =
              ((rawT - start) / (end - start)).clamp(0.0, 1.0);
          v = Curves.easeOutCubic.transform(localT);
        }

        final double currentOffset = slideOffset * (1.0 - v);
        final Offset translation = axis == Axis.vertical
            ? Offset(0.0, currentOffset)
            : Offset(currentOffset, 0.0);

        Widget result = Transform.translate(
          offset: translation,
          child: staticChild,
        );

        if (enableScale) {
          final double scale = 0.985 + (0.015 * v);
          result = Transform.scale(
            scale: scale,
            alignment: Alignment.center,
            child: result,
          );
        }

        return Opacity(
          opacity: v,
          child: result,
        );
      },
    );
  }
}
