import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import 'app_icon.dart';
import 'glow_search_bar.dart';

/// Kartu putih lembut dengan bayangan ambient tanpa garis tepi (`design.md` 4/6).
class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = AppRadii.card,
    this.elevated = false,
    this.backgroundColor,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool elevated;
  final Color? backgroundColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final resolvedBg = backgroundColor ??
        (elevated ? p.surfaceElevated : p.surfaceCard);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
    );
    final hasDarkBorder =
        p.cardBorder != Colors.transparent && backgroundColor == null;
    final cardContent = Material(
      color: Colors.transparent,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? Padding(padding: padding, child: child)
          : InkWell(
              onTap: onTap,
              customBorder: shape,
              child: Padding(padding: padding, child: child),
            ),
    );
    return Container(
      decoration: BoxDecoration(
        color: resolvedBg,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: elevated ? p.elevatedCardShadow : p.cardShadow,
      ),
      child: hasDarkBorder
          ? DecoratedBox(
              // Dilukis di layer foreground (0px padding) agar tinggi SoftCard
              // identik 0.0px antara Mode Terang dan Gelap saat transisi tema.
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(color: p.cardBorder, width: 1),
              ),
              child: cardContent,
            )
          : cardContent,
    );
  }
}

/// Bilah pencarian pill penuh (`design.md` 6A: tinggi 48px, `#EAECEF`, tanpa border/shadow).
/// Pembungkus kompatibel untuk Search Bar "05 GLOW" (5-Layer Optical Bloom).
class PillSearchBar extends StatelessWidget {
  const PillSearchBar({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.onVoiceSearch,
    this.voiceListening = false,
    this.focusNode,
    this.lightBackground,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final VoidCallback? onVoiceSearch;
  final bool voiceListening;
  final FocusNode? focusNode;
  final bool? lightBackground;

  @override
  Widget build(BuildContext context) {
    return GlowSearchBar(
      controller: controller,
      focusNode: focusNode,
      hintText: hintText,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      onClear: onClear,
      onVoiceSearch: onVoiceSearch,
      voiceListening: voiceListening,
      lightBackground: lightBackground,
    );
  }
}

/// Tombol CTA utama dengan gradasi biru dan bayangan berwarna (`design.md` 2C/4).
class PrimaryGradientButton extends StatelessWidget {
  const PrimaryGradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final String? icon;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onPressed != null && !loading;
    final gradient = p.isDark
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[p.accentBlue, p.accentBlueDark],
          )
        : AppColors.primaryButtonGradient;
    return Opacity(
      opacity: enabled ? 1.0 : 0.6,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          gradient: gradient,
          borderRadius: BorderRadius.circular(AppRadii.button),
          boxShadow: enabled
              ? (p.isDark ? p.cardShadow : AppShadows.primaryButton)
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.button),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (loading) ...[
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ] else if (icon != null) ...[
                    AppSvgIcon(icon!, size: 18, color: Colors.white),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppTextStyles.fontFamily,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum StatusTone { info, success, warning, danger, neutral }

/// Lencana status tonal terbaca dengan kontras WCAG AA (>= 4.5:1).
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.tone = StatusTone.neutral,
    this.icon,
  });

  final String label;
  final StatusTone tone;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (bg, fg) = switch (tone) {
      StatusTone.info => (p.infoBg, p.infoFg),
      StatusTone.success => (p.successBg, p.successFg),
      StatusTone.warning => (p.warningBg, p.warningFg),
      StatusTone.danger => (p.dangerBg, p.dangerFg),
      StatusTone.neutral => (p.trackEmpty, p.textPrimary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            AppSvgIcon(icon!, size: 13, color: fg),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppTextStyles.fontFamily,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Kartu statistik Donut Bersegmen (`design.md` 6D).
class SegmentedDonutCard extends StatelessWidget {
  const SegmentedDonutCard({
    super.key,
    required this.title,
    required this.centerValue,
    required this.centerLabel,
    required this.ratio,
    required this.primaryLabel,
    required this.primaryValue,
    required this.secondaryLabel,
    required this.secondaryValue,
    this.footnote,
    this.segmentCount = 18,
  });

  final String title;
  final String centerValue;
  final String centerLabel;
  final double ratio;
  final String primaryLabel;
  final String primaryValue;
  final String secondaryLabel;
  final String secondaryValue;
  final String? footnote;
  final int segmentCount;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final donutActiveColor =
        p.isDark ? const Color(0xFF4F92FF) : p.accentBlue;
    final donutTrackColor =
        p.isDark ? const Color(0xFF5B6D8C) : p.trackEmpty;
    final donutLegendSecondary =
        p.isDark ? const Color(0xFF5B6D8C) : p.progressTrack;
    return SoftCard(
      radius: AppRadii.cardLarge,
      padding: const EdgeInsets.all(20),
      elevated: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppTextStyles.cardTitle.copyWith(color: p.textPrimary),
          ),
          const SizedBox(height: 18),
          Center(
            child: SizedBox(
              width: 164,
              height: 164,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      size: const Size(164, 164),
                      painter: _SegmentedDonutPainter(
                        ratio: ratio.clamp(0.0, 1.0),
                        segmentCount: segmentCount,
                        trackColor: donutTrackColor,
                        activeColor: donutActiveColor,
                      ),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        centerValue,
                        style: AppTextStyles.chartBigStat.copyWith(
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        centerLabel,
                        style: AppTextStyles.caption.copyWith(
                          color: p.textSecondary,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 250) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _DonutLegendItem(
                      squareColor: donutActiveColor,
                      label: primaryLabel,
                      value: primaryValue,
                    ),
                    const SizedBox(height: 10),
                    _DonutLegendItem(
                      squareColor: donutLegendSecondary,
                      label: secondaryLabel,
                      value: secondaryValue,
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(
                    child: _DonutLegendItem(
                      squareColor: donutActiveColor,
                      label: primaryLabel,
                      value: primaryValue,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _DonutLegendItem(
                      squareColor: donutLegendSecondary,
                      label: secondaryLabel,
                      value: secondaryValue,
                    ),
                  ),
                ],
              );
            },
          ),
          if (footnote != null) ...[
            const SizedBox(height: 12),
            Text(
              footnote!,
              style: AppTextStyles.caption.copyWith(color: p.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

class _DonutLegendItem extends StatelessWidget {
  const _DonutLegendItem({
    required this.squareColor,
    required this.label,
    required this.value,
  });

  final Color squareColor;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.bgCanvas,
        borderRadius: BorderRadius.circular(AppRadii.thumb),
        border: p.cardBorder != Colors.transparent
            ? Border.all(color: p.cardBorder)
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: squareColor,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.caption.copyWith(
                    color: p.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.cardTitle.copyWith(
              fontSize: 16,
              color: p.textPrimary,
            ),
          ),
          ],
        ),
      ),
    );
  }
}

class _SegmentedDonutPainter extends CustomPainter {
  _SegmentedDonutPainter({
    required this.ratio,
    required this.segmentCount,
    required this.trackColor,
    required this.activeColor,
  });

  final double ratio;
  final int segmentCount;
  final Color trackColor;
  final Color activeColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const strokeWidth = 14.0;
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const fullCircle = math.pi * 2;
    final clamped = ratio.clamp(0.0, 1.0);

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = trackColor;

    final activePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = activeColor;

    canvas.drawArc(rect, -math.pi / 2, fullCircle, false, trackPaint);
    if (clamped > 0.0) {
      final sweep = clamped >= 0.999 ? fullCircle : fullCircle * clamped;
      canvas.drawArc(rect, -math.pi / 2, sweep, false, activePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SegmentedDonutPainter old) =>
      old.ratio != ratio ||
      old.segmentCount != segmentCount ||
      old.trackColor != trackColor ||
      old.activeColor != activeColor;
}

/// Baris progres mata kuliah (mendukung tampilan datar atau dalam kartu individual).
class ProgressListRow extends StatelessWidget {
  const ProgressListRow({
    super.key,
    required this.title,
    required this.leftMeta,
    required this.rightMeta,
    required this.progress,
    required this.accentColor,
    required this.icon,
    required this.onTap,
    this.trailing,
    this.asCard = false,
    this.titleMaxLines,
  });

  final String title;
  final String leftMeta;
  final String rightMeta;
  final double progress;
  final Color accentColor;
  final String icon;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool asCard;
  final int? titleMaxLines;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rowContent = Row(
      children: [
        CategoryBadge(
          icon: icon,
          color: accentColor,
          size: 44,
          iconSize: 20,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: titleMaxLines ?? (asCard ? 2 : 1),
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.cardTitle.copyWith(
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    trailing!,
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      leftMeta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption.copyWith(
                        color: p.textSecondary,
                      ),
                    ),
                  ),
                  if (rightMeta.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(
                      rightMeta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption.copyWith(
                        fontSize: 11.5,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: LinearProgressIndicator(
                  value: progress.clamp(0.0, 1.0),
                  minHeight: 4,
                  backgroundColor: p.progressTrack,
                  valueColor: AlwaysStoppedAnimation<Color>(accentColor),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    if (asCard) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: SoftCard(
          radius: AppRadii.cardRound,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          onTap: onTap,
          child: rowContent,
        ),
      );
    }

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadii.thumb),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.thumb),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: rowContent,
        ),
      ),
    );
  }
}

/// Header sub-halaman sesuai `design.md` 8.3 (Tombol Back kiri, judul, aksi kanan).
class SoftSubPageHeader extends StatelessWidget {
  const SoftSubPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onBack,
    this.backButtonKey,
    this.crossFadeText = false,
    this.textFadeDuration = const Duration(milliseconds: 220),
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onBack;
  final Key? backButtonKey;
  final bool crossFadeText;
  final Duration textFadeDuration;

  Widget _maybeCrossFade(
    String value, {
    required TextStyle style,
    required bool reducedMotion,
  }) {
    final textWidget = Text(
      value,
      key: crossFadeText ? ValueKey<String>(value) : null,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (!crossFadeText) return textWidget;
    return AnimatedSwitcher(
      duration: reducedMotion ? Duration.zero : textFadeDuration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: AlignmentDirectional.centerStart,
        fit: StackFit.passthrough,
        children: <Widget>[
          ...previousChildren,
          if (currentChild != null) currentChild,
        ],
      ),
      transitionBuilder: (child, animation) =>
          reducedMotion ? child : FadeTransition(opacity: animation, child: child),
      child: textWidget,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final topInset = MediaQuery.paddingOf(context).top;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Padding(
      padding: EdgeInsets.fromLTRB(AppSpacing.lg, topInset + 24, AppSpacing.lg, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SoftCircleIconButton(
            key: backButtonKey,
            icon: AppIcons.back,
            tooltip: context.l10n.back,
            onPressed: onBack ?? () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _maybeCrossFade(
                  title,
                  style: AppTextStyles.displayTitle.copyWith(
                    fontSize: 22,
                    color: p.textPrimary,
                  ),
                  reducedMotion: reducedMotion,
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  _maybeCrossFade(
                    subtitle!,
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: p.textSecondary,
                    ),
                    reducedMotion: reducedMotion,
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Tombol ikon bulat >= 44px dengan permukaan putih lembut.
/// Bila [spinWhenBusy] aktif (default untuk ikon sinkronisasi), ikon tetap
/// tampil dan berputar mulus saat [busy] tanpa diganti spinner terpisah.
class SoftCircleIconButton extends StatefulWidget {
  const SoftCircleIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.onBusyPressed,
    this.busy = false,
    this.spinWhenBusy = false,
    this.showBadgeDot = false,
  });

  final String icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final VoidCallback? onBusyPressed;
  final bool busy;
  final bool spinWhenBusy;
  final bool showBadgeDot;

  @override
  State<SoftCircleIconButton> createState() => _SoftCircleIconButtonState();
}

class _SoftCircleIconButtonState extends State<SoftCircleIconButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinCtrl;

  @override
  void initState() {
    super.initState();
    _spinCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSpinState();
  }

  @override
  void didUpdateWidget(covariant SoftCircleIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.busy != widget.busy ||
        oldWidget.spinWhenBusy != widget.spinWhenBusy) {
      _syncSpinState();
    }
  }

  void _syncSpinState() {
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (widget.spinWhenBusy && widget.busy && !reduced) {
      if (!_spinCtrl.isAnimating) {
        _spinCtrl.repeat();
      }
    } else if (_spinCtrl.isAnimating) {
      if (reduced) {
        _spinCtrl.reset();
      } else {
        _spinCtrl
            .animateTo(
              1.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            )
            .whenComplete(() {
              if (mounted && !widget.busy) _spinCtrl.reset();
            });
      }
    }
  }

  @override
  void dispose() {
    _spinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final showSpinningIcon = widget.spinWhenBusy;
    final iconWidget = AppSvgIcon(
      widget.icon,
      size: 20,
      color: widget.busy && showSpinningIcon ? p.accentBlueFg : p.textPrimary,
      semanticLabel: widget.tooltip,
    );

    return Tooltip(
      message: widget.tooltip,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: p.surfaceCard,
          shape: BoxShape.circle,
          border: p.cardBorder != Colors.transparent
              ? Border.all(color: p.cardBorder)
              : null,
          boxShadow: p.cardShadow,
        ),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.busy ? widget.onBusyPressed : widget.onPressed,
            customBorder: const CircleBorder(),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Center(
                  child: showSpinningIcon
                      ? RotationTransition(turns: _spinCtrl, child: iconWidget)
                      : (widget.busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : iconWidget),
                ),
                if (widget.showBadgeDot && !widget.busy)
                  Positioned(
                    top: 9,
                    right: 9,
                    child: Container(
                      width: 8.5,
                      height: 8.5,
                      decoration: BoxDecoration(
                        color: p.accentBlueFg,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: p.surfaceCard,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Header bagian standar dengan aksi tombol opsional (`actionLabel` +
/// `onAction`) atau label penghitung non-interaktif (`trailingText`) di kanan.
class SectionHeadingRow extends StatelessWidget {
  const SectionHeadingRow({
    super.key,
    required this.title,
    this.metaText,
    this.actionLabel,
    this.onAction,
    this.trailingText,
    this.trailingAccent = false,
  });

  final String title;

  /// Penanda ringkas sekunder di samping judul (mis. `(10)` atau
  /// `(2 belum selesai)`) yang dirender lebih kecil dengan DM Mono.
  final String? metaText;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? trailingText;
  final bool trailingAccent;

  Widget _buildTitleWidget(AppPalette p) {
    final meta = metaText?.trim();
    if (meta == null || meta.isEmpty) {
      return Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.sectionHeading.copyWith(color: p.textPrimary),
      );
    }
    return Text.rich(
      TextSpan(
        style: AppTextStyles.sectionHeading.copyWith(color: p.textPrimary),
        children: <InlineSpan>[
          TextSpan(text: title),
          TextSpan(
            text: ' $meta',
            style: AppTextStyles.sectionMetaTag.copyWith(
              color: p.textSecondary,
            ),
          ),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasAction = actionLabel != null && onAction != null;
    final hasTrailing = !hasAction &&
        trailingText != null &&
        trailingText!.trim().isNotEmpty;
    final trailingStyle = trailingAccent
        ? TextStyle(
            fontFamily: AppTextStyles.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: p.accentBlueFg,
          )
        : AppTextStyles.caption.copyWith(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: p.textOnInput,
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 235 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.45;
        if (compact && hasAction) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildTitleWidget(p),
              const SizedBox(height: 2),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.only(left: 12, top: 6, bottom: 6),
                    minimumSize: const Size(44, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    alignment: Alignment.centerRight,
                  ),
                  onPressed: onAction,
                  child: Text(actionLabel!, textAlign: TextAlign.right),
                ),
              ),
            ],
          );
        }
        if (compact && hasTrailing) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildTitleWidget(p),
              const SizedBox(height: 2),
              Text(trailingText!, style: trailingStyle),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: _buildTitleWidget(p)),
            if (hasAction) ...[
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.only(left: 12, top: 8, bottom: 8),
                    minimumSize: const Size(44, 40),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    alignment: Alignment.centerRight,
                  ),
                  onPressed: onAction,
                  child: Text(
                    actionLabel!,
                    maxLines: 1,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ] else if (hasTrailing) ...[
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: Text(
                  trailingText!,
                  maxLines: 1,
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: trailingStyle,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

