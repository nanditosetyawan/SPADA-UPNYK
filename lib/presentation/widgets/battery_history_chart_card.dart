import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/haptic_bridge.dart';
import '../../data/models/power_telemetry.dart';
import 'app_icon.dart';
import 'soft_components.dart';

/// Kartu grafik garis level baterai dengan:
/// 1. Auto-deteksi 3 status segmen: hijau zamrud (mengisi), biru (pemakaian
///    normal), dan merah (penurunan tajam / boros >= 18%/jam dengan minimal
///    turun 3% berdasarkan tolok ukur AccuBattery & Android Battery Historian).
/// 2. Tipe seret 1: geser horizontal grafik untuk menelusuri riwayat jam demi jam.
/// 3. Ketuk untuk menyorot rentang jam (jam mulai - jam selesai, % baterai, & mAh).
/// 4. Tipe seret 2: seret langsung pada pita sorotan untuk menggeser rentang sorotan antar jam.
class BatteryHistoryChartCard extends StatefulWidget {
  const BatteryHistoryChartCard({
    super.key,
    required this.report,
  });

  /// Ambang laju pengurasan baterai boros (% per jam):
  /// - Pemakaian aktif normal layar menyala (browsing/chat/PCMark): 8 - 13%/jam.
  /// - Pemakaian berat / gaming / throttling / boros: >= 18%/jam (habis < 5,5 jam).
  static const double heavyDrainRatePctPerHour = 18.0;

  /// Minimal penurunan absolut (%) dalam satu segmen agar pembulatan integer 1-2%
  /// pada interval singkat (10 menit) tidak menimbulkan sinyal merah palsu.
  static const double minHeavyDrainDropPct = 3.0;

  /// Minimal durasi segmen (5 menit) agar lonjakan noise antar sampel detik
  /// tidak salah diklasifikasikan sebagai boros.
  static const int minHeavyDrainDurationMs = 5 * 60 * 1000;

  /// Menghitung laju penurunan baterai (%/jam) positif bila turun, atau `0.0`.
  static double drainRatePctPerHour(
    BatteryLevelPoint prev,
    BatteryLevelPoint curr,
  ) {
    if (curr.isCharging) return 0.0;
    final dropPct = prev.batteryPct - curr.batteryPct;
    if (dropPct <= 0) return 0.0;
    final durationMs = curr.recordedAt - prev.recordedAt;
    if (durationMs < minHeavyDrainDurationMs) return 0.0;
    final hours = durationMs / 3600000.0;
    return dropPct / hours;
  }

  /// Menentukan apakah segmen `[prev -> curr]` menukik tajam ke bawah (boros).
  static bool isHeavyDrainSegment(
    BatteryLevelPoint prev,
    BatteryLevelPoint curr,
  ) {
    if (curr.isCharging) return false;
    final dropPct = prev.batteryPct - curr.batteryPct;
    if (dropPct < minHeavyDrainDropPct) return false;
    return drainRatePctPerHour(prev, curr) >= heavyDrainRatePctPerHour;
  }

  final PowerReport24h report;

  @override
  State<BatteryHistoryChartCard> createState() =>
      _BatteryHistoryChartCardState();
}

class _BatteryHistoryChartCardState extends State<BatteryHistoryChartCard>
    with TickerProviderStateMixin {
  final ScrollController _hScrollCtrl = ScrollController();
  late final AnimationController _summaryAnimCtrl;
  late final Animation<double> _summaryCurve;
  late final AnimationController _glideAnimCtrl;
  late final Animation<double> _glideCurve;

  /// Posisi awal sorotan dalam koordinat kontinu (`0.0 .. count - 1 - span`)
  /// sehingga segmen tersorot meluncur 1:1 mengikuti jari pada 60/120fps.
  double? _highlightStartPos;
  int _highlightSpan = 1;
  double _glideFromPos = 0.0;
  double _glideToPos = 0.0;
  int? _lastTickedIndex;

  _IntervalStats? _displayedStats;
  bool _scrubbingHighlight = false;
  bool _initialScrolled = false;

  @override
  void initState() {
    super.initState();
    _summaryAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 200),
    );
    _summaryCurve = CurvedAnimation(
      parent: _summaryAnimCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _glideAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    );
    _glideCurve = CurvedAnimation(
      parent: _glideAnimCtrl,
      curve: Curves.easeOutCubic,
    )..addListener(_onGlideTick);
  }

  void _onGlideTick() {
    if (!mounted || _highlightStartPos == null) return;
    setState(() {
      _highlightStartPos =
          _glideFromPos + (_glideToPos - _glideFromPos) * _glideCurve.value;
    });
  }

  @override
  void dispose() {
    _glideCurve.removeListener(_onGlideTick);
    _glideAnimCtrl.dispose();
    _summaryAnimCtrl.dispose();
    _hScrollCtrl.dispose();
    super.dispose();
  }

  void _animateHighlightTo(double targetPos, {required bool reduceMotion}) {
    if (reduceMotion || _highlightStartPos == null) {
      _glideAnimCtrl.stop();
      setState(() => _highlightStartPos = targetPos);
      return;
    }
    _glideFromPos = _highlightStartPos!;
    _glideToPos = targetPos;
    _glideAnimCtrl
      ..stop()
      ..value = 0.0
      ..forward();
  }

  void _syncSummaryAnimation(bool visible, bool reduceMotion) {
    if (reduceMotion) {
      _summaryAnimCtrl.value = visible ? 1.0 : 0.0;
      return;
    }
    if (visible) {
      if (_summaryAnimCtrl.status != AnimationStatus.forward &&
          _summaryAnimCtrl.status != AnimationStatus.completed) {
        _summaryAnimCtrl.forward();
      }
    } else {
      if (_summaryAnimCtrl.status != AnimationStatus.reverse &&
          _summaryAnimCtrl.status != AnimationStatus.dismissed) {
        _summaryAnimCtrl.reverse();
      }
    }
  }

  List<BatteryLevelPoint> _resolveSeries() {
    if (widget.report.batteryHistory.isNotEmpty) {
      return widget.report.batteryHistory;
    }
    final live = widget.report.liveSnapshot;
    if (live != null && live.batteryPct >= 0 && live.batteryPct <= 100) {
      return <BatteryLevelPoint>[
        BatteryLevelPoint(
          recordedAt: live.recordedAt,
          batteryPct: live.batteryPct,
          isCharging: live.isCharging,
          chargeCounterUah: live.chargeCounterUah,
        ),
      ];
    }
    return const <BatteryLevelPoint>[];
  }

  void _ensureScrolledToLatest() {
    if (_initialScrolled) return;
    _initialScrolled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_hScrollCtrl.hasClients) return;
      final maxExtent = _hScrollCtrl.position.maxScrollExtent;
      if (maxExtent > 0) {
        _hScrollCtrl.jumpTo(maxExtent);
      }
    });
  }

  double _computeCanvasWidth(double viewportWidth, int count) {
    if (count <= 1) return viewportWidth;
    const stepPerPoint = 76.0;
    const horizontalPad = 36.0;
    return math.max(viewportWidth, (count - 1) * stepPerPoint + horizontalPad);
  }

  double _xForPos(double pos, int count, double canvasWidth) {
    const padLeft = 16.0;
    const padRight = 16.0;
    final plotW = math.max(1.0, canvasWidth - padLeft - padRight);
    if (count <= 1) return padLeft + plotW / 2;
    return padLeft + (pos.clamp(0.0, (count - 1).toDouble()) / (count - 1)) * plotW;
  }

  int _nearestIndexForX(double dx, int count, double canvasWidth) {
    const padLeft = 16.0;
    const padRight = 16.0;
    final plotW = math.max(1.0, canvasWidth - padLeft - padRight);
    final norm = ((dx - padLeft) / plotW).clamp(0.0, 1.0);
    return (norm * (count - 1)).round().clamp(0, count - 1);
  }

  void _clearHighlight() {
    _glideAnimCtrl.stop();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    setState(() {
      _highlightStartPos = null;
      _lastTickedIndex = null;
      _scrubbingHighlight = false;
    });
    _syncSummaryAnimation(false, reduceMotion);
  }

  void _selectIntervalAroundTap(double dx, int count, double canvasWidth) {
    if (count < 2) return;
    final rawIdx = _nearestIndexForX(dx, count, canvasWidth);
    final int startIdx = rawIdx >= count - 1 ? count - 2 : rawIdx;
    final currentSnapped = _highlightStartPos?.round();

    if (_highlightStartPos != null && currentSnapped == startIdx) {
      _clearHighlight();
      return;
    }

    HapticBridge.tick(strong: true, minGapMs: 20);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final targetPos = startIdx.toDouble();
    final wasVisible = _highlightStartPos != null;

    _highlightSpan = 1;
    _lastTickedIndex = startIdx;
    if (wasVisible && !reduceMotion) {
      _animateHighlightTo(targetPos, reduceMotion: false);
    } else {
      _glideAnimCtrl.stop();
      setState(() => _highlightStartPos = targetPos);
    }
    _syncSummaryAnimation(true, reduceMotion);
  }

  void _scrubHighlightByDelta(
    double deltaDx,
    int count,
    double canvasWidth,
    double viewportWidth,
  ) {
    if (_highlightStartPos == null || count < 2) return;
    final maxStart = (count - 1 - _highlightSpan).toDouble();
    final stepPx = math.max(20.0, (canvasWidth - 32.0) / (count - 1));
    final nextPos = (_highlightStartPos! + deltaDx / stepPx).clamp(0.0, maxStart);
    if ((nextPos - _highlightStartPos!).abs() < 0.0005) return;

    final nearestIdx = nextPos.round().clamp(0, count - 1 - _highlightSpan);
    if (nearestIdx != _lastTickedIndex) {
      _lastTickedIndex = nearestIdx;
      HapticBridge.tick(strong: false);
    }

    setState(() => _highlightStartPos = nextPos);

    // Auto-scroll lembut pixel-by-pixel saat sorotan mendekati tepi viewport.
    if (_hScrollCtrl.hasClients) {
      final leftEdge = _xForPos(nextPos, count, canvasWidth);
      final rightEdge = _xForPos(nextPos + _highlightSpan, count, canvasWidth);
      final curOffset = _hScrollCtrl.offset;
      final maxOffset = _hScrollCtrl.position.maxScrollExtent;
      if (rightEdge > curOffset + viewportWidth - 32 && deltaDx > 0) {
        final target = (rightEdge - viewportWidth + 32).clamp(0.0, maxOffset);
        _hScrollCtrl.jumpTo(target);
      } else if (leftEdge < curOffset + 32 && deltaDx < 0) {
        final target = (leftEdge - 32).clamp(0.0, maxOffset);
        _hScrollCtrl.jumpTo(target);
      }
    }
  }

  void _finishHighlightScrub(int count) {
    if (!mounted) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    setState(() => _scrubbingHighlight = false);
    if (_highlightStartPos == null || count < 2) return;
    final maxStart = count - 1 - _highlightSpan;
    final snapped = _highlightStartPos!.round().clamp(0, maxStart).toDouble();
    _animateHighlightTo(snapped, reduceMotion: reduceMotion);
  }

  _IntervalStats _computeIntervalStats(
    List<BatteryLevelPoint> series,
    int startIdx,
    int endIdx,
  ) {
    final start = series[startIdx];
    final end = series[endIdx];
    final deltaPct = end.batteryPct - start.batteryPct;

    double deltaMah;
    if (start.chargeCounterUah != null && end.chargeCounterUah != null) {
      deltaMah = (end.chargeCounterUah! - start.chargeCounterUah!) / 1000.0;
    } else {
      deltaMah = (deltaPct / 100.0) * widget.report.batteryCapacityMah;
    }

    final isRising =
        deltaPct > 0.25 || deltaMah > 5.0 || (start.isCharging && end.isCharging);
    final isFalling = deltaPct < -0.25 || deltaMah < -5.0;
    final isHeavyDrain =
        BatteryHistoryChartCard.isHeavyDrainSegment(start, end);
    final drainRate = BatteryHistoryChartCard.drainRatePctPerHour(start, end);

    return _IntervalStats(
      startMs: start.recordedAt,
      endMs: end.recordedAt,
      startPct: start.batteryPct,
      endPct: end.batteryPct,
      deltaPct: deltaPct,
      deltaMah: deltaMah,
      isRising: isRising && !isFalling,
      isFalling: isFalling,
      isHeavyDrain: isHeavyDrain,
      drainRatePctPerHour: drainRate,
    );
  }

  @override
  Widget build(BuildContext context) {
    final series = _resolveSeries();
    final live = widget.report.liveSnapshot;
    final currentPct = live != null && live.batteryPct >= 0
        ? live.batteryPct
        : (series.isNotEmpty ? series.last.batteryPct : -1.0);
    final isCharging =
        live?.isCharging ?? (series.isNotEmpty ? series.last.isCharging : false);
    final currentMa = live?.currentMaNormalized;

    double? validStartPos;
    double? validEndPos;
    int? snappedStart;
    int? snappedEnd;
    if (_highlightStartPos != null && series.length >= 2) {
      final maxStart = (series.length - 1 - _highlightSpan).toDouble();
      final clampedStart = _highlightStartPos!.clamp(0.0, maxStart);
      validStartPos = clampedStart;
      validEndPos = clampedStart + _highlightSpan;
      snappedStart = clampedStart.round().clamp(0, series.length - 1 - _highlightSpan);
      snappedEnd = snappedStart + _highlightSpan;
    }
    final activeStats = (snappedStart != null && snappedEnd != null)
        ? _computeIntervalStats(series, snappedStart, snappedEnd)
        : null;
    if (activeStats != null) {
      _displayedStats = activeStats;
    }
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _syncSummaryAnimation(activeStats != null, reduceMotion);

    if (series.length >= 2) {
      _ensureScrolledToLatest();
    }

    return SoftCard(
      elevated: true,
      radius: AppRadii.cardRound,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header persen baterai + arus sesaat + pill status
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: Text(
                            currentPct >= 0 ? '${currentPct.round()}%' : '-',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.chartBigStat.copyWith(
                              fontSize: 34,
                              color: context.palette.textPrimary,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        if (currentMa != null) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '${currentMa > 0 ? '+' : ''}${currentMa.round()} mA',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.caption.copyWith(
                                color: isCharging
                                    ? context.palette.successFg
                                    : context.palette.textSecondary,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _buildSubtitle(context.l10n, seriesLen: series.length),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption.copyWith(
                        color: context.palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              StatusPill(
                label: isCharging
                    ? context.l10n.chartCharging
                    : context.l10n.chartBattery,
                icon: isCharging ? AppIcons.bolt : AppIcons.battery,
                tone: isCharging ? StatusTone.success : StatusTone.info,
              ),
            ],
          ),

          // Panel detail sorotan rentang jam (% & mAh) dengan ekspansi tinggi halus.
          AnimatedBuilder(
            animation: _summaryCurve,
            builder: (context, child) {
              final t = _summaryCurve.value;
              if (t <= 0.001 || _displayedStats == null) {
                return const SizedBox.shrink();
              }
              return ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: t,
                  child: Opacity(
                    opacity: t.clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(0, -6.0 * (1.0 - t)),
                      child: child,
                    ),
                  ),
                ),
              );
            },
            child: _displayedStats == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _HighlightSummaryBanner(
                      stats: activeStats ?? _displayedStats!,
                      onClear: _clearHighlight,
                    ),
                  ),
          ),

          const SizedBox(height: 16),

          // Area grafik: sumbu Y tetap di kiri + kanvas garis dapat digeser horizontal
          LayoutBuilder(
            builder: (context, constraints) {
              const yAxisWidth = 34.0;
              final viewportWidth = math.max(120.0, constraints.maxWidth - yAxisWidth);
              final canvasWidth = _computeCanvasWidth(viewportWidth, series.length);

              double? bandLeft;
              double? bandRight;
              if (validStartPos != null && validEndPos != null) {
                bandLeft = _xForPos(validStartPos, series.length, canvasWidth);
                bandRight = _xForPos(validEndPos, series.length, canvasWidth);
              }

              return SizedBox(
                height: 184,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Sumbu Y tetap (`100%`, `50%`, `0%`) agar selalu terlihat saat digeser
                    const SizedBox(
                      width: yAxisWidth,
                      child: Padding(
                        padding: EdgeInsets.only(top: 10, bottom: 28),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _YAxisTick('100%'),
                            _YAxisTick('50%'),
                            _YAxisTick('0%'),
                          ],
                        ),
                      ),
                    ),
                    // Tipe Seret 1: Geser grafik horizontal + Ketuk untuk sorot
                    Expanded(
                      child: SingleChildScrollView(
                        controller: _hScrollCtrl,
                        scrollDirection: Axis.horizontal,
                        physics: _scrubbingHighlight
                            ? const NeverScrollableScrollPhysics()
                            : const BouncingScrollPhysics(),
                        child: SizedBox(
                          width: canvasWidth,
                          height: 184,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned.fill(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTapUp: series.length < 2
                                      ? null
                                      : (details) => _selectIntervalAroundTap(
                                            details.localPosition.dx,
                                            series.length,
                                            canvasWidth,
                                          ),
                                  child: RepaintBoundary(
                                    child: CustomPaint(
                                      painter: _BatteryTimelinePainter(
                                        palette: context.palette,
                                        points: series,
                                        isChargingNow: isCharging,
                                        highlightStartPos: validStartPos,
                                        highlightEndPos: validEndPos,
                                        nowLabel: context.l10n.nowLabel,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              // Tipe Seret 2: Seret halus 1:1 pada area segmen tersorot + efek getar
                              if (bandLeft != null && bandRight != null)
                                Positioned(
                                  left: math.max(0.0, bandLeft - 28.0),
                                  width: math.max(
                                    96.0,
                                    (bandRight - bandLeft) + 56.0,
                                  ),
                                  top: 0,
                                  bottom: 18,
                                  child: Listener(
                                    behavior: HitTestBehavior.translucent,
                                    onPointerDown: (_) {
                                      if (!_scrubbingHighlight) {
                                        setState(
                                          () => _scrubbingHighlight = true,
                                        );
                                      }
                                    },
                                    onPointerUp: (_) {
                                      if (_scrubbingHighlight) {
                                        _finishHighlightScrub(series.length);
                                      }
                                    },
                                    onPointerCancel: (_) {
                                      if (_scrubbingHighlight) {
                                        _finishHighlightScrub(series.length);
                                      }
                                    },
                                    child: GestureDetector(
                                      key: const ValueKey<String>(
                                        'battery-highlight-drag-handle',
                                      ),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: _clearHighlight,
                                      onHorizontalDragStart: (_) {
                                        _glideAnimCtrl.stop();
                                        if (!_scrubbingHighlight) {
                                          setState(
                                            () => _scrubbingHighlight = true,
                                          );
                                        }
                                        HapticBridge.tick(
                                          strong: false,
                                          minGapMs: 20,
                                        );
                                      },
                                      onHorizontalDragUpdate: (details) {
                                        _scrubHighlightByDelta(
                                          details.delta.dx,
                                          series.length,
                                          canvasWidth,
                                          viewportWidth,
                                        );
                                      },
                                      onHorizontalDragEnd: (_) =>
                                          _finishHighlightScrub(series.length),
                                      onHorizontalDragCancel: () =>
                                          _finishHighlightScrub(series.length),
                                      child: const SizedBox.expand(),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  static String _buildSubtitle(AppStrings l10n, {required int seriesLen}) {
    if (seriesLen < 2) {
      return l10n.chartRecordingHint;
    }
    return l10n.chartDragHint;
  }
}

class _IntervalStats {
  const _IntervalStats({
    required this.startMs,
    required this.endMs,
    required this.startPct,
    required this.endPct,
    required this.deltaPct,
    required this.deltaMah,
    required this.isRising,
    required this.isFalling,
    required this.isHeavyDrain,
    required this.drainRatePctPerHour,
  });

  final int startMs;
  final int endMs;
  final double startPct;
  final double endPct;
  final double deltaPct;
  final double deltaMah;
  final bool isRising;
  final bool isFalling;
  final bool isHeavyDrain;
  final double drainRatePctPerHour;
}

class _HighlightSummaryBanner extends StatelessWidget {
  const _HighlightSummaryBanner({
    required this.stats,
    required this.onClear,
  });

  final _IntervalStats stats;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rangeLabel =
        '${_formatClock(stats.startMs)} - ${_formatClock(stats.endMs)}';
    final pctSign = stats.deltaPct > 0.4 ? '+' : '';
    final mahSign = stats.deltaMah > 0.4 ? '+' : '';
    final pctDeltaStr = '$pctSign${stats.deltaPct.round()}%';
    final mahStr = '$mahSign${stats.deltaMah.round()} mAh';
    final accentColor = stats.isRising
        ? p.successFg
        : (stats.isHeavyDrain
            ? p.dangerFg
            : (stats.isFalling ? p.accentBlueFg : p.textSecondary));
    final bgTint = stats.isRising
        ? p.successBg
        : (stats.isHeavyDrain ? p.dangerBg : p.infoBg);

    return Container(
      key: const ValueKey<String>('battery-highlight-summary'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: bgTint,
        borderRadius: BorderRadius.circular(AppRadii.thumb),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  rangeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.cardTitle.copyWith(
                    fontSize: 13,
                    color: p.textPrimary,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 10,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${stats.startPct.round()}% -> ${stats.endPct.round()}% ($pctDeltaStr)',
                      style: AppTextStyles.caption.copyWith(
                        color: accentColor,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    Text(
                      mahStr,
                      style: AppTextStyles.caption.copyWith(
                        color: p.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    if (stats.isHeavyDrain)
                      Text(
                        context.l10n.drainPerHour(
                          stats.drainRatePctPerHour.round(),
                        ),
                        style: AppTextStyles.caption.copyWith(
                          color: p.dangerFg,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onClear,
            child: SizedBox(
              width: 34,
              height: 34,
              child: Center(
                child: AppSvgIcon(
                  AppIcons.close,
                  size: 16,
                  color: p.textSecondary,
                  semanticLabel: context.l10n.closeHighlight,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _YAxisTick extends StatelessWidget {
  const _YAxisTick(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: TextStyle(
        fontFamily: AppTextStyles.fontFamily,
        fontSize: 10,
        fontWeight: FontWeight.w500,
        color: context.palette.textSecondary,
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      ),
    );
  }
}

class _BatteryTimelinePainter extends CustomPainter {
  _BatteryTimelinePainter({
    required this.palette,
    required this.points,
    required this.isChargingNow,
    required this.highlightStartPos,
    required this.highlightEndPos,
    required this.nowLabel,
  });

  final AppPalette palette;
  final List<BatteryLevelPoint> points;
  final bool isChargingNow;
  final double? highlightStartPos;
  final double? highlightEndPos;
  final String nowLabel;

  @override
  void paint(Canvas canvas, Size size) {
    const padLeft = 16.0;
    const padRight = 16.0;
    const topPad = 14.0;
    const bottomPad = 28.0;

    final plotLeft = padLeft;
    final plotRight = size.width - padRight;
    final plotWidth = math.max(1.0, plotRight - plotLeft);
    final plotTop = topPad;
    final plotBottom = size.height - bottomPad;
    final plotHeight = math.max(1.0, plotBottom - plotTop);

    double yForPct(double pct) {
      final norm = (pct.clamp(0.0, 100.0)) / 100.0;
      return plotBottom - (norm * plotHeight);
    }

    double xForIdx(int index) {
      if (points.length <= 1) return plotLeft + plotWidth / 2;
      return plotLeft + (index / (points.length - 1)) * plotWidth;
    }

    final gridPaint = Paint()
      ..color = palette.dividerSoft
      ..strokeWidth = 1.0;
    for (final pct in const <double>[100, 50, 0]) {
      final y = yForPct(pct);
      canvas.drawLine(Offset(plotLeft, y), Offset(plotRight, y), gridPaint);
    }

    if (points.isEmpty) return;

    // 2. Hitung posisi tiap titik.
    final coords = <Offset>[
      for (var i = 0; i < points.length; i++)
        Offset(xForIdx(i), yForPct(points[i].batteryPct)),
    ];

    Offset pointAt(double pos) {
      final clamped = pos.clamp(0.0, (coords.length - 1).toDouble());
      final lo = clamped.floor();
      final hi = clamped.ceil();
      if (lo == hi) return coords[lo];
      final t = clamped - lo;
      return Offset.lerp(coords[lo], coords[hi], t)!;
    }

    double pctAt(double pos) {
      final clamped = pos.clamp(0.0, (points.length - 1).toDouble());
      final lo = clamped.floor();
      final hi = clamped.ceil();
      if (lo == hi) return points[lo].batteryPct;
      final t = clamped - lo;
      return points[lo].batteryPct +
          (points[hi].batteryPct - points[lo].batteryPct) * t;
    }

    final hasHighlight = highlightStartPos != null &&
        highlightEndPos != null &&
        coords.length >= 2 &&
        highlightEndPos! > highlightStartPos!;

    final snappedStart =
        hasHighlight ? highlightStartPos!.round().clamp(0, points.length - 1) : null;
    final snappedEnd =
        hasHighlight ? highlightEndPos!.round().clamp(0, points.length - 1) : null;

    // 3. Area fill & garis:
    //    - Tanpa sorotan: tiap segmen mendapat warna & sapuan area sesuai
    //      statusnya sendiri: hijau (mengisi/naik), merah (menukik tajam/boros),
    //      atau biru (pemakaian normal). Bila tak ada segmen boros, warna merah
    //      tidak muncul sama sekali.
    //    - Saat disorot: latar & garis dasar netral, lalu segmen tersorot
    //      digambar kontinu 1:1 di atasnya (tanpa kotak & tanpa garis vertikal).
    final dischargingColor = palette.isDark ? palette.accentBlueFg : AppColors.dischargingLine;
    final heavyColor = palette.isDark ? palette.dangerFg : AppColors.heavyDrainLine;
    final chargingColor = palette.isDark ? palette.successFg : AppColors.chargingLine;

    Color highlightedLabelColor = palette.accentBlueFg;
    if (coords.length >= 2) {
      if (!hasHighlight) {
        for (var i = 1; i < coords.length; i++) {
          final prev = points[i - 1];
          final curr = points[i];
          final segmentCharging = curr.batteryPct > prev.batteryPct ||
              (curr.isCharging && curr.batteryPct >= prev.batteryPct);
          final segmentHeavy = !segmentCharging &&
              BatteryHistoryChartCard.isHeavyDrainSegment(prev, curr);
          final segColor = segmentCharging
              ? chargingColor
              : (segmentHeavy ? heavyColor : dischargingColor);

          final segArea = Path()
            ..moveTo(coords[i - 1].dx, plotBottom)
            ..lineTo(coords[i - 1].dx, coords[i - 1].dy)
            ..lineTo(coords[i].dx, coords[i].dy)
            ..lineTo(coords[i].dx, plotBottom)
            ..close();
          canvas.drawPath(
            segArea,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  segColor.withValues(alpha: segmentHeavy ? 0.22 : 0.18),
                  segColor.withValues(alpha: 0.0),
                ],
              ).createShader(
                Rect.fromLTRB(
                  coords[i - 1].dx,
                  plotTop,
                  coords[i].dx,
                  plotBottom,
                ),
              ),
          );

          final segPaint = Paint()
            ..color = segColor
            ..strokeWidth = segmentHeavy ? 3.1 : 2.8
            ..strokeCap = StrokeCap.round
            ..style = PaintingStyle.stroke;
          canvas.drawLine(coords[i - 1], coords[i], segPaint);
        }
      } else {
        final areaPath = Path()..moveTo(coords.first.dx, plotBottom);
        for (final c in coords) {
          areaPath.lineTo(c.dx, c.dy);
        }
        areaPath
          ..lineTo(coords.last.dx, plotBottom)
          ..close();
        canvas.drawPath(
          areaPath,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                palette.textMuted.withValues(alpha: 0.08),
                palette.textMuted.withValues(alpha: 0.00),
              ],
            ).createShader(Rect.fromLTRB(plotLeft, plotTop, plotRight, plotBottom)),
        );

        final basePath = Path()..moveTo(coords.first.dx, coords.first.dy);
        for (var i = 1; i < coords.length; i++) {
          basePath.lineTo(coords[i].dx, coords[i].dy);
        }
        canvas.drawPath(
          basePath,
          Paint()
            ..color = palette.chartInactiveLine
            ..strokeWidth = 2.2
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke,
        );

        final sPos = highlightStartPos!.clamp(0.0, (coords.length - 1).toDouble());
        final ePos = highlightEndPos!.clamp(0.0, (coords.length - 1).toDouble());
        final startPt = pointAt(sPos);
        final endPt = pointAt(ePos);

        final startIdx = snappedStart!;
        final endIdx = snappedEnd!;
        final deltaPct = pctAt(ePos) - pctAt(sPos);
        final segRising = deltaPct > 0.25 ||
            (points[startIdx].isCharging && points[endIdx].isCharging);
        final segHeavy = !segRising &&
            BatteryHistoryChartCard.isHeavyDrainSegment(
              points[startIdx],
              points[endIdx],
            );
        final activeColor = segRising
            ? chargingColor
            : (segHeavy ? heavyColor : dischargingColor);
        highlightedLabelColor = segRising
            ? palette.successFg
            : (segHeavy ? palette.dangerFg : palette.accentBlueFg);

        final highlightPath = Path()..moveTo(startPt.dx, startPt.dy);
        final firstInterior = sPos.floor() + 1;
        final lastInterior = ePos.floor();
        for (var idx = firstInterior; idx <= lastInterior; idx++) {
          if (idx > 0 && idx < coords.length) {
            highlightPath.lineTo(coords[idx].dx, coords[idx].dy);
          }
        }
        highlightPath.lineTo(endPt.dx, endPt.dy);

        canvas.drawPath(
          highlightPath,
          Paint()
            ..color = activeColor.withValues(alpha: 0.20)
            ..strokeWidth = 8.0
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke,
        );
        canvas.drawPath(
          highlightPath,
          Paint()
            ..color = activeColor
            ..strokeWidth = 3.5
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke,
        );

        for (final pt in <Offset>[startPt, endPt]) {
          canvas.drawCircle(
            pt,
            8.0,
            Paint()..color = activeColor.withValues(alpha: 0.18),
          );
          canvas.drawCircle(pt, 5.5, Paint()..color = palette.surfaceCard);
          canvas.drawCircle(pt, 3.8, Paint()..color = activeColor);
        }
      }
    }

    if (!hasHighlight) {
      final lastHeavy = coords.length >= 2 &&
          !isChargingNow &&
          BatteryHistoryChartCard.isHeavyDrainSegment(
            points[points.length - 2],
            points.last,
          );
      final lastColor = isChargingNow
          ? chargingColor
          : (lastHeavy ? heavyColor : dischargingColor);
      canvas.drawCircle(
        coords.last,
        7.0,
        Paint()..color = lastColor.withValues(alpha: 0.20),
      );
      canvas.drawCircle(coords.last, 4.2, Paint()..color = palette.surfaceCard);
      canvas.drawCircle(coords.last, 3.0, Paint()..color = lastColor);
    } else if (snappedEnd != coords.length - 1) {
      canvas.drawCircle(coords.last, 4.0, Paint()..color = palette.surfaceCard);
      canvas.drawCircle(
        coords.last,
        2.8,
        Paint()..color = palette.chartInactiveLine,
      );
    }

    final tp = TextPainter(textDirection: TextDirection.ltr);
    double lastLabelRight = -1000.0;
    for (var i = 0; i < points.length; i++) {
      final isHighlighted = i == snappedStart || i == snappedEnd;

      final text = i == points.length - 1
          ? nowLabel
          : _formatClock(points[i].recordedAt);
      tp.text = TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: AppTextStyles.fontFamily,
          fontSize: 10.5,
          fontWeight:
              (isHighlighted || i == points.length - 1) ? FontWeight.w700 : FontWeight.w500,
          color: isHighlighted
              ? highlightedLabelColor
              : (i == points.length - 1
                  ? palette.textPrimary
                  : palette.textSecondary),
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      );
      tp.layout();
      final x = (coords[i].dx - tp.width / 2)
          .clamp(2.0, math.max(2.0, size.width - tp.width - 2.0))
          .toDouble();
      if (!isHighlighted && x < lastLabelRight + 10.0) continue;
      tp.paint(canvas, Offset(x, plotBottom + 8.0));
      lastLabelRight = x + tp.width;
    }
  }

  @override
  bool shouldRepaint(covariant _BatteryTimelinePainter oldDelegate) =>
      oldDelegate.palette != palette ||
      oldDelegate.points != points ||
      oldDelegate.isChargingNow != isChargingNow ||
      oldDelegate.highlightStartPos != highlightStartPos ||
      oldDelegate.highlightEndPos != highlightEndPos ||
      oldDelegate.nowLabel != nowLabel;
}

String _formatClock(int epochMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}
