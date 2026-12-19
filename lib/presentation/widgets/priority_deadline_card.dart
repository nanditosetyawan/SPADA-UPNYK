import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_tokens.dart';
import '../../data/repositories/academic_repository.dart';
import '../screens/courses_screen.dart';
import 'app_icon.dart';

typedef DeadlineToggleActionResult = ({
  bool ok,
  bool authExpired,
  String? errorMessage,
});

/// Menampilkan `SnackBar` yang tetap bisa digeser manual oleh pengguna, namun
/// dijamin otomatis menutup setelah [duration] (default 7 detik) meskipun
/// layanan aksesibilitas Android aktif dan menahan timer bawaan saat ada
/// tombol `action` seperti `Urungkan`.
Timer? showAutoDismissSnackBar(
  ScaffoldMessengerState? messenger, {
  required SnackBar snackBar,
  Duration duration = const Duration(seconds: 7),
}) {
  if (messenger == null) return null;
  messenger.hideCurrentSnackBar();
  final controller = messenger.showSnackBar(
    SnackBar(
      key: snackBar.key,
      content: snackBar.content,
      backgroundColor: snackBar.backgroundColor,
      elevation: snackBar.elevation,
      margin: snackBar.margin,
      padding: snackBar.padding,
      width: snackBar.width,
      shape: snackBar.shape,
      hitTestBehavior: snackBar.hitTestBehavior,
      behavior: snackBar.behavior,
      action: snackBar.action,
      actionOverflowThreshold: snackBar.actionOverflowThreshold,
      showCloseIcon: snackBar.showCloseIcon,
      closeIconColor: snackBar.closeIconColor,
      duration: duration,
      animation: snackBar.animation,
      onVisible: snackBar.onVisible,
      dismissDirection: snackBar.dismissDirection,
      clipBehavior: snackBar.clipBehavior,
    ),
  );
  final timer = Timer(duration, () {
    try {
      controller.close();
    } catch (_) {
      // Abaikan bila ScaffoldMessenger sudah ditutup saat widget di-dispose.
    }
  });
  unawaited(controller.closed.whenComplete(timer.cancel));
  return timer;
}

/// Kartu `Deadline Prioritas` dan kartu tab `Deadline` (penuh-lebar sejajar
/// kartu lain, tanpa bayangan pada kondisi istirahat, tanpa tombol fisik):
/// - Tugas aktif/lewat/mendesak: sudut kanan atas menampilkan ikon segitiga
///   peringatan polos di atas pendar sudut hangat + dua busur suar tipis.
/// - Tugas selesai (terkumpul maupun ditandai selesai): bentuk, ukuran, dan
///   layout identik dengan warna hijau muda kalem + ikon `wavyCheck` Coolicons
///   dengan efek kilau cahaya diagonal yang sama.
/// - Menekan lama kartu (bila tugas boleh ditandai manual) memunculkan overlay
///   fokus blur bergaya menu Kredensial dengan tombol melayang `Tandai selesai`
///   atau `Batal tandai selesai`.
class PriorityDeadlineCard extends StatefulWidget {
  const PriorityDeadlineCard({
    super.key,
    required this.entry,
    required this.nowMs,
    required this.onTap,
    this.onLongPress,
    this.highlightedPreview = false,
    this.showCourseName = true,
    this.compact = false,
  });

  final CourseTaskWithCourse entry;
  final int nowMs;
  final VoidCallback onTap;
  final ValueChanged<Rect>? onLongPress;
  final bool highlightedPreview;
  final bool showCourseName;
  final bool compact;

  @override
  State<PriorityDeadlineCard> createState() => _PriorityDeadlineCardState();
}

class _PriorityDeadlineCardState extends State<PriorityDeadlineCard>
    with SingleTickerProviderStateMixin {
  final GlobalKey _cardKey = GlobalKey();
  late final AnimationController _glintController;

  @override
  void initState() {
    super.initState();
    _glintController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reducedMotion) {
      _glintController.stop();
    } else if (!_glintController.isAnimating) {
      _glintController.repeat();
    }
  }

  @override
  void dispose() {
    _glintController.dispose();
    super.dispose();
  }

  double? _resolveCornerGlint(double phase) {
    const sweepWindow = 0.24;
    if (phase > sweepWindow) return null;
    return Curves.easeInOutCubic.transform(phase / sweepWindow);
  }

  void _triggerLongPress() {
    if (widget.highlightedPreview || widget.onLongPress == null) return;
    final box = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    HapticFeedback.mediumImpact();
    final origin = box.localToGlobal(Offset.zero);
    widget.onLongPress!(origin & box.size);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final item = widget.entry.item;
    final due = item.dueAt;
    final done = item.isCompleted;
    final isUrgent = !done &&
        due != null &&
        due > widget.nowMs &&
        (due - widget.nowMs) <= const Duration(hours: 5).inMilliseconds;
    final isOverdue = !done && due != null && due <= widget.nowMs;

    final Color borderColor;
    final Color cornerWashPrimary;
    final Color cornerWashSecondary;
    final Color accentColor;
    final Color statusColor;
    final String cornerIcon;
    final double cornerIconSize;
    if (done) {
      borderColor = p.deadlineBorderSuccess;
      cornerWashPrimary = p.deadlineWashSuccess;
      cornerWashSecondary = p.deadlineWashMint;
      accentColor = p.deadlineSuccessIcon;
      statusColor = p.deadlineSuccessText;
      cornerIcon = AppIcons.wavyCheck;
      cornerIconSize = 19;
    } else if (isUrgent) {
      borderColor = p.deadlineBorderUrgent;
      cornerWashPrimary = p.deadlineWashCoral;
      cornerWashSecondary = p.deadlineWashAmber;
      accentColor = p.dangerFg;
      statusColor = p.dangerFg;
      cornerIcon = AppIcons.warning;
      cornerIconSize = 18;
    } else if (isOverdue) {
      borderColor = p.deadlineBorderWarm;
      cornerWashPrimary = p.deadlineWashAmber;
      cornerWashSecondary = p.deadlineWashCoral;
      accentColor = p.deadlineWarningIcon;
      statusColor = p.warningFg;
      cornerIcon = AppIcons.warning;
      cornerIconSize = 18;
    } else {
      borderColor = p.portalBannerBorder;
      cornerWashPrimary = p.deadlineWashAmber;
      cornerWashSecondary = p.deadlineWashInfo;
      accentColor = p.deadlineWarningIcon;
      statusColor = p.infoFg;
      cornerIcon = AppIcons.warning;
      cornerIconSize = 18;
    }

    final topStatusLabel = due == null
        ? (item.isSubmitted
            ? (item.submissionStatus == 'Ditutup'
                ? 'Ditutup'
                : 'Sudah dikumpulkan')
            : item.isMarkedDoneOnly
                ? 'Ditandai selesai'
                : (item.submissionStatus ?? 'Tanpa tenggat'))
        : formatCountdown(
            due,
            widget.nowMs,
            isSubmitted: item.isSubmitted,
            isManualDone: item.isMarkedDoneOnly,
            submissionStatus: item.submissionStatus,
          );
    final bottomDeadlineDate =
        due == null ? 'Belum ada batas waktu' : formatEpochReadable(due);
    final radius = BorderRadius.circular(AppRadii.cardRound);

    final cardBody = SizedBox(
      width: double.infinity,
      child: DecoratedBox(
        key: _cardKey,
        decoration: BoxDecoration(
          color: p.surfaceCard,
          borderRadius: radius,
          border: Border.all(
            color: borderColor,
            width: 1,
          ),
          boxShadow: widget.highlightedPreview
              ? p.floatingNavbarShadow
              : null,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.highlightedPreview ? null : widget.onTap,
              onLongPress: widget.highlightedPreview
                  ? null
                  : (widget.onLongPress != null ? _triggerLongPress : () {}),
              borderRadius: radius,
              splashColor: accentColor.withValues(alpha: 0.08),
              highlightColor: cornerWashPrimary.withValues(alpha: 0.24),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: PriorityCornerBeaconPainter(
                          cardSurface: p.surfaceCard,
                          primaryWash: cornerWashPrimary,
                          secondaryWash: cornerWashSecondary,
                          arcTint: accentColor,
                        ),
                      ),
                    ),
                  ),

                  Positioned(
                    top: 18,
                    right: 20,
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: AnimatedBuilder(
                          animation: _glintController,
                        builder: (context, child) {
                          final glint = reducedMotion
                              ? null
                              : _resolveCornerGlint(_glintController.value);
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
                                Colors.white.withValues(alpha: 0.62),
                                Colors.white,
                                Colors.white.withValues(alpha: 0.62),
                                Colors.white.withValues(alpha: 0.0),
                              ],
                            ).createShader(bounds),
                            child: child,
                          );
                        },
                        child: p.isDark &&
                                (cornerIcon == AppIcons.warning ||
                                    cornerIcon == AppIcons.wavyCheck)
                            ? Stack(
                                alignment: Alignment.center,
                                children: [
                                  // Isi putih bersih hanya di balik lubang tanda seru / centang pada ikon gelap.
                                  Transform.translate(
                                    offset: cornerIcon == AppIcons.warning
                                        ? Offset(0, cornerIconSize * 0.02)
                                        : Offset.zero,
                                    child: Container(
                                      width: cornerIcon == AppIcons.warning
                                          ? cornerIconSize * 0.20
                                          : cornerIconSize * 0.40,
                                      height: cornerIcon == AppIcons.warning
                                          ? cornerIconSize * 0.42
                                          : cornerIconSize * 0.34,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ),
                                  AppSvgIcon(
                                    cornerIcon,
                                    size: cornerIconSize,
                                    color: accentColor,
                                  ),
                                ],
                              )
                            : AppSvgIcon(
                                cornerIcon,
                                size: cornerIconSize,
                                color: accentColor,
                              ),
                      ),
                    ),
                  ),
                  ),

                  // Konten utama penuh-lebar: status di atas, lalu judul +
                  // (opsional) nama matkul dirapatkan mendekati tanggal bawah.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: double.infinity,
                      minHeight: widget.compact ? 114 : 158,
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        widget.compact ? 18 : 20,
                        widget.compact ? 16 : 18,
                        widget.compact ? 18 : 20,
                        widget.compact ? 16 : 18,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Baris kiri atas: penanda prioritas + status waktu
                          Padding(
                            padding: const EdgeInsets.only(right: 34),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 3,
                                  height: 13,
                                  decoration: BoxDecoration(
                                    color: accentColor,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                AppSvgIcon(
                                  done ? AppIcons.check : AppIcons.clock,
                                  size: 11.5,
                                  color: statusColor,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    topStatusLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.caption.copyWith(
                                      fontSize: 10.5,
                                      height: 1.2,
                                      fontWeight: FontWeight.w600,
                                      color: statusColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          SizedBox(height: widget.compact ? 14 : 26),

                          // Blok bawah: judul tugas + (opsional) nama matkul
                          // mendekati tanggal tenggat di paling bawah.
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 12),
                                child: Text(
                                  item.title,
                                  softWrap: true,
                                  style: AppTextStyles.cardTitle.copyWith(
                                    fontSize: widget.compact ? 15 : 16,
                                    height: 1.25,
                                    letterSpacing: -0.2,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                              if (widget.showCourseName) ...[
                                const SizedBox(height: 3),
                                Text(
                                  widget.entry.course.fullname,
                                  softWrap: true,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.bodyMedium.copyWith(
                                    fontSize: 12.5,
                                    height: 1.3,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ],
                              SizedBox(height: widget.showCourseName ? 6 : 5),
                              Text(
                                bottomDeadlineDate,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.caption.copyWith(
                                  fontSize: 12,
                                  height: 1.25,
                                  fontWeight: FontWeight.w500,
                                  color: p.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ],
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

    if (widget.highlightedPreview) return cardBody;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: cardBody,
    );
  }
}

/// Menampilkan overlay sorotan blur bergaya menu Kredensial saat pengguna
/// menekan lama kartu deadline yang mendukung centang manual (`Mark as done`).
/// - Latar belakang abu-abu tipis blur transparan; ketuk di luar kartu & tombol
///   aksi langsung menutup mode sorot.
/// - Ketuk pada kartu yang sedang disorot tidak membatalkan mode sorot.
/// - Menekan tombol melayang `Tandai selesai` / `Batal tandai selesai`
///   menjalankan aksi non-destruktif ke SPADA dengan indikator muat & error.
Future<bool?> showDeadlineFocusActionOverlay({
  required BuildContext context,
  required CourseTaskWithCourse entry,
  required int nowMs,
  required Rect cardRect,
  required Future<DeadlineToggleActionResult> Function() onConfirmToggle,
  bool showCourseName = true,
  bool compact = false,
}) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return Navigator.of(context).push<bool>(
    PageRouteBuilder<bool>(
      opaque: false,
      barrierDismissible: false,
      transitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 290),
      reverseTransitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
      pageBuilder: (routeCtx, animation, _) => _DeadlineFocusBlurOverlay(
        entry: entry,
        nowMs: nowMs,
        cardRect: cardRect,
        animation: animation,
        onConfirmToggle: onConfirmToggle,
        showCourseName: showCourseName,
        compact: compact,
      ),
    ),
  );
}

class _DeadlineFocusBlurOverlay extends StatefulWidget {
  const _DeadlineFocusBlurOverlay({
    required this.entry,
    required this.nowMs,
    required this.cardRect,
    required this.animation,
    required this.onConfirmToggle,
    required this.showCourseName,
    required this.compact,
  });

  final CourseTaskWithCourse entry;
  final int nowMs;
  final Rect cardRect;
  final Animation<double> animation;
  final Future<DeadlineToggleActionResult> Function() onConfirmToggle;
  final bool showCourseName;
  final bool compact;

  @override
  State<_DeadlineFocusBlurOverlay> createState() =>
      _DeadlineFocusBlurOverlayState();
}

class _DeadlineFocusBlurOverlayState extends State<_DeadlineFocusBlurOverlay> {
  bool _busy = false;
  String? _errorNotice;

  void _dismiss() {
    if (_busy) return;
    Navigator.of(context).pop(false);
  }

  Future<void> _handleActionTap() async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() {
      _busy = true;
      _errorNotice = null;
    });
    DeadlineToggleActionResult res;
    try {
      res = await widget.onConfirmToggle();
    } catch (_) {
      res = (
        ok: false,
        authExpired: false,
        errorMessage: 'Gagal mengubah status selesai di SPADA.',
      );
    }
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _errorNotice = res.authExpired
          ? 'Sesi SPADA habis. Silakan masuk kembali dulu.'
          : (res.errorMessage ?? 'Gagal mengubah status selesai di SPADA.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final media = MediaQuery.of(context);
    final screen = media.size;
    final safeTop = media.padding.top + 16.0;
    final safeBottom = media.padding.bottom + 16.0;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isMarkedDone = widget.entry.item.manualCompleted;

    final curved = CurvedAnimation(
      parent: widget.animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final cardLiftCurve = CurvedAnimation(
      parent: widget.animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final menuSlideCurve = CurvedAnimation(
      parent: widget.animation,
      curve: Curves.easeOutQuart,
      reverseCurve: Curves.easeInCubic,
    );
    final menuOpacityCurve = CurvedAnimation(
      parent: widget.animation,
      curve: const Interval(0.08, 0.85, curve: Curves.easeOutCubic),
      reverseCurve: const Interval(0.0, 0.72, curve: Curves.easeInCubic),
    );

    const menuHeight = 50.0;
    const menuGap = 10.0;
    final maxCardWidth = (screen.width - AppSpacing.lg * 2).clamp(220.0, 9999.0);
    final cardWidth = widget.cardRect.width.clamp(220.0, maxCardWidth);
    final cardLeft = widget.cardRect.left.clamp(
      AppSpacing.lg,
      (screen.width - cardWidth - AppSpacing.lg).clamp(AppSpacing.lg, screen.width),
    );
    final maxCardTop = (screen.height - safeBottom - widget.cardRect.height)
        .clamp(safeTop, screen.height);
    final cardTop = widget.cardRect.top.clamp(safeTop, maxCardTop);
    final spaceBelow =
        screen.height - safeBottom - (cardTop + widget.cardRect.height);
    final placeMenuBelow = spaceBelow >= menuHeight + menuGap + 8.0;
    final menuTop = placeMenuBelow
        ? (cardTop + widget.cardRect.height + menuGap)
        : (cardTop - menuHeight - menuGap)
            .clamp(safeTop, (screen.height - safeBottom - menuHeight).clamp(safeTop, screen.height));

    final cardHighlight = GestureDetector(
      key: const ValueKey<String>('deadline-highlighted-card'),
      behavior: HitTestBehavior.opaque,
      // Ketuk pada kartu yang sedang disorot TIDAK membatalkan mode blur.
      onTap: () {},
      child: PriorityDeadlineCard(
        entry: widget.entry,
        nowMs: widget.nowMs,
        onTap: () {},
        highlightedPreview: true,
        showCourseName: widget.showCourseName,
        compact: widget.compact,
      ),
    );

    final actionLabel = _busy
        ? 'Menyimpan...'
        : (isMarkedDone ? 'Batal tandai selesai' : 'Tandai selesai');
    final actionIcon = isMarkedDone ? AppIcons.undo : AppIcons.wavyCheck;
    final actionIconColor =
        isMarkedDone ? p.textPrimary : p.deadlineSuccessIcon;

    final flyActionButton = ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: 168,
        maxWidth: cardWidth,
        minHeight: 48,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.surfaceElevated,
          borderRadius: BorderRadius.circular(AppRadii.card),
          border: p.isDark ? Border.all(color: p.borderSubtle) : null,
          boxShadow: p.floatingNavbarShadow,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey<String>('deadline-fly-action-button'),
            onTap: _busy ? null : _handleActionTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_busy)
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: p.textPrimary,
                      ),
                    )
                  else
                    AppSvgIcon(
                      actionIcon,
                      size: 18,
                      color: actionIconColor,
                    ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      actionLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.cardTitle.copyWith(
                        fontSize: 15,
                        color: p.textPrimary,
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

    final errorBanner = _errorNotice == null
        ? null
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: Container(
              key: const ValueKey<String>('deadline-action-error-notice'),
              width: cardWidth,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: p.surfaceElevated,
                borderRadius: BorderRadius.circular(AppRadii.card),
                border: p.isDark ? Border.all(color: p.borderSubtle) : null,
                boxShadow: p.cardShadow,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: AppSvgIcon(
                      AppIcons.warning,
                      size: 16,
                      color: p.dangerFg,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorNotice!,
                      style: AppTextStyles.caption.copyWith(
                        color: p.dangerFg,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );

    final menuAndNotice = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: placeMenuBelow
          ? [
              flyActionButton,
              if (errorBanner != null) ...[
                const SizedBox(height: 8),
                errorBanner,
              ],
            ]
          : [
              if (errorBanner != null) ...[
                errorBanner,
                const SizedBox(height: 8),
              ],
              flyActionButton,
            ],
    );

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _dismiss,
      },
      child: Focus(
        autofocus: true,
        child: PopScope(
          canPop: !_busy,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            resizeToAvoidBottomInset: false,
            body: AnimatedBuilder(
              animation: curved,
              builder: (context, child) {
                final blurSigma = 10.5 * curved.value;
                final scrimColor = p.isDark
                    ? Colors.black.withValues(alpha: 0.56 * curved.value)
                    : AppColors.textPrimary.withValues(alpha: 0.22 * curved.value);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        key: const ValueKey<String>('deadline-blur-backdrop'),
                        behavior: HitTestBehavior.opaque,
                        onTap: _dismiss,
                        child: BackdropFilter(
                          filter: ImageFilter.blur(
                            sigmaX: blurSigma,
                            sigmaY: blurSigma,
                          ),
                          child: ColoredBox(color: scrimColor),
                        ),
                      ),
                    ),
                    if (child != null) child,
                  ],
                );
              },
              child: Stack(
                children: [
                  // Tombol aksi meluncur mulus keluar dari balik sisi kartu tugas
                  // (berada di belakang kartu dalam urutan Stack sehingga terasa
                  // keluar langsung dari arah tugasnya).
                  Positioned(
                    left: cardLeft,
                    top: placeMenuBelow ? menuTop : null,
                    bottom: placeMenuBelow
                        ? null
                        : (screen.height - cardTop + menuGap)
                            .clamp(16.0, screen.height),
                    child: reduceMotion
                        ? menuAndNotice
                        : FadeTransition(
                            opacity: menuOpacityCurve,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: Offset(0, placeMenuBelow ? -0.58 : 0.58),
                                end: Offset.zero,
                              ).animate(menuSlideCurve),
                              child: ScaleTransition(
                                scale: Tween<double>(begin: 0.92, end: 1.0)
                                    .animate(menuSlideCurve),
                                alignment: placeMenuBelow
                                    ? Alignment.topLeft
                                    : Alignment.bottomLeft,
                                child: menuAndNotice,
                              ),
                            ),
                          ),
                  ),
                  Positioned(
                    left: cardLeft,
                    top: cardTop,
                    width: cardWidth,
                    child: reduceMotion
                        ? cardHighlight
                        : ScaleTransition(
                            scale: Tween<double>(begin: 0.99, end: 1.018)
                                .animate(cardLiftCurve),
                            child: cardHighlight,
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

/// Pelukis kanopi sudut kanan atas untuk kartu agenda & deadline prioritas.
class PriorityCornerBeaconPainter extends CustomPainter {
  const PriorityCornerBeaconPainter({
    this.cardSurface = AppColors.surfaceCard,
    required this.primaryWash,
    required this.secondaryWash,
    required this.arcTint,
  });

  final Color cardSurface;
  final Color primaryWash;
  final Color secondaryWash;
  final Color arcTint;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;

    final isDarkSurface = cardSurface.computeLuminance() < 0.2;

    canvas.drawRect(rect, Paint()..color = cardSurface);

    final cornerCenter = Offset(w * 0.96, h * 0.08);
    final primaryRadius = w * 0.44;
    canvas.drawCircle(
      cornerCenter,
      primaryRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            primaryWash.withValues(alpha: isDarkSurface ? 0.92 : 0.72),
            primaryWash.withValues(alpha: isDarkSurface ? 0.46 : 0.30),
            primaryWash.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.52, 1.0],
        ).createShader(
          Rect.fromCircle(center: cornerCenter, radius: primaryRadius),
        ),
    );

    final secondaryCenter = Offset(w * 0.80, h * 0.02);
    final secondaryRadius = w * 0.34;
    canvas.drawCircle(
      secondaryCenter,
      secondaryRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            secondaryWash.withValues(alpha: isDarkSurface ? 0.62 : 0.44),
            secondaryWash.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 1.0],
        ).createShader(
          Rect.fromCircle(center: secondaryCenter, radius: secondaryRadius),
        ),
    );

    final beaconOrigin = Offset(w - 29, 27);
    canvas.drawCircle(
      beaconOrigin,
      36,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = arcTint.withValues(alpha: isDarkSurface ? 0.22 : 0.13),
    );
    canvas.drawCircle(
      beaconOrigin,
      62,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = arcTint.withValues(alpha: isDarkSurface ? 0.12 : 0.075),
    );
  }

  @override
  bool shouldRepaint(covariant PriorityCornerBeaconPainter oldDelegate) {
    return oldDelegate.cardSurface != cardSurface ||
        oldDelegate.primaryWash != primaryWash ||
        oldDelegate.secondaryWash != secondaryWash ||
        oldDelegate.arcTint != arcTint;
  }
}
