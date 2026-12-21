import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/haptic_bridge.dart';
import '../../core/utils/speech_search_channel.dart';
import 'app_icon.dart';
import 'soft_components.dart';
import 'spada_auth_dialogs.dart';

/// Membuka pop-up pencarian suara kustom di **tengah layar** (menggantikan
/// dialog Google) dengan aura warna-warni lembut menyebar keluar di sekeliling
/// kartu (senada Search Bar `05 Glow`) dan 5 titik bercahaya 3D yang diam tenang
/// saat hening lalu melar ke atas-bawah, mengecil, dan bergerak kanan-kiri
/// hanya saat mendeteksi suara.
Future<String?> showVoiceSearchSheet({
  required BuildContext context,
  required SpeechSearchChannel channel,
  String? locale,
}) {
  final l10n = context.l10n;
  final resolvedLocale = locale ?? (l10n.isEn ? 'en-US' : 'id-ID');
  final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final p = AppPalette.of(context);
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: l10n.closeVoiceSearchTooltip,
    barrierColor: p.barrierScrim,
    transitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 240),
    pageBuilder: (ctx, animation, secondaryAnimation) => VoiceSearchSheet(
      channel: channel,
      locale: resolvedLocale,
    ),
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      if (reduceMotion) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

enum _VoicePhase { connecting, listening, processing, done, error }

class VoiceSearchSheet extends StatefulWidget {
  const VoiceSearchSheet({
    super.key,
    required this.channel,
    this.locale = 'id-ID',
  });

  final SpeechSearchChannel channel;
  final String locale;

  @override
  State<VoiceSearchSheet> createState() => _VoiceSearchSheetState();
}

class _VoiceSearchSheetState extends State<VoiceSearchSheet>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  StreamSubscription<SpeechStreamEvent>? _sub;
  Ticker? _ticker;
  Duration _lastTick = Duration.zero;

  _VoicePhase _phase = _VoicePhase.connecting;
  String _partialText = '';
  String _finalText = '';
  String? _errorMessage;

  double _targetRms = 0.0;
  double _smoothRms = 0.0;
  double _motionTime = 0.0;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = widget.channel.events.listen(_handleEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      if (!reduceMotion) {
        _ticker = createTicker(_onFrame)..start();
      }
      unawaited(_beginListening());
    });
  }

  void _onFrame(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1000000.0)
            .clamp(0.004, 0.05);
    _lastTick = elapsed;

    // Attack responsif saat suara masuk, decay halus agar mengecil elastis.
    final rate = _targetRms > _smoothRms ? 0.36 : 0.14;
    var nextRms = _smoothRms + (_targetRms - _smoothRms) * rate;
    if (nextRms < 0.012 && _targetRms <= 0.012) {
      nextRms = 0.0;
    }
    final nextTime = _motionTime + dt;

    if (!mounted) return;
    setState(() {
      _smoothRms = nextRms.clamp(0.0, 1.0);
      _motionTime = nextTime;
    });
  }

  Future<void> _beginListening() async {
    if (!mounted || _closing) return;
    setState(() {
      _phase = _VoicePhase.connecting;
      _partialText = '';
      _finalText = '';
      _errorMessage = null;
      _targetRms = 0.0;
    });
    final started = await widget.channel.startStream(locale: widget.locale);
    if (!mounted || _closing) return;
    if (!started && _phase == _VoicePhase.connecting) {
      setState(() {
        _phase = _VoicePhase.error;
        _errorMessage = AppStrings.current.speechUnavailable;
      });
    }
  }

  void _handleEvent(SpeechStreamEvent event) {
    if (!mounted || _closing) return;
    switch (event.type) {
      case SpeechStreamEventType.ready:
        HapticBridge.tick(strong: false, minGapMs: 20);
        setState(() {
          _phase = _VoicePhase.listening;
          _errorMessage = null;
        });
      case SpeechStreamEventType.speechStart:
        setState(() {
          _phase = _VoicePhase.listening;
          _targetRms = math.max(_targetRms, 0.32);
        });
      case SpeechStreamEventType.rms:
        // Noise gate tipis agar keheningan ruangan benar-benar diam (0.0).
        _targetRms = event.rmsLevel < 0.07 ? 0.0 : event.rmsLevel;
        if (_phase == _VoicePhase.connecting) {
          setState(() => _phase = _VoicePhase.listening);
        }
      case SpeechStreamEventType.partial:
        if (event.text.trim().isNotEmpty) {
          setState(() {
            _phase = _VoicePhase.listening;
            _partialText = event.text.trim();
          });
        }
      case SpeechStreamEventType.endOfSpeech:
        setState(() {
          _phase = _VoicePhase.processing;
          _targetRms = 0.0;
        });
      case SpeechStreamEventType.result:
        final recognized = event.text.trim().isNotEmpty
            ? event.text.trim()
            : _partialText.trim();
        if (recognized.isEmpty) {
          setState(() {
            _phase = _VoicePhase.error;
            _targetRms = 0.0;
            _errorMessage = AppStrings.current.speechNotRecognized;
          });
          return;
        }
        _completeWithText(recognized);
      case SpeechStreamEventType.error:
        if ((event.errorCode == 'NO_MATCH' || event.errorCode == 'TIMEOUT') &&
            _partialText.trim().isNotEmpty) {
          _completeWithText(_partialText.trim());
          return;
        }
        setState(() {
          _phase = _VoicePhase.error;
          _targetRms = 0.0;
          _errorMessage = event.errorMessage ??
              AppStrings.current.speechFailed;
        });
    }
  }

  void _completeWithText(String text) {
    if (_closing) return;
    _closing = true;
    HapticBridge.tick(strong: true, minGapMs: 20);
    setState(() {
      _phase = _VoicePhase.done;
      _finalText = text;
      _targetRms = 0.0;
    });
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    Future<void>.delayed(
      reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
      () {
        if (!mounted) return;
        Navigator.of(context).pop(text);
      },
    );
  }

  void _cancelAndClose() {
    if (_closing) return;
    _closing = true;
    unawaited(widget.channel.cancelStream());
    Navigator.of(context).pop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (!_closing &&
          (_phase == _VoicePhase.connecting ||
              _phase == _VoicePhase.listening ||
              _phase == _VoicePhase.processing)) {
        unawaited(widget.channel.cancelStream());
        if (mounted) {
          setState(() {
            _targetRms = 0.0;
            _smoothRms = 0.0;
            _phase = _VoicePhase.error;
            _errorMessage = AppStrings.current.micPausedBg;
          });
        }
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.dispose();
    _sub?.cancel();
    if (!_closing) {
      unawaited(widget.channel.cancelStream());
    }
    super.dispose();
  }

  String get _statusText {
    final l10n = context.l10n;
    return switch (_phase) {
      _VoicePhase.connecting => l10n.preparingMic,
      _VoicePhase.listening => l10n.listeningShort,
      _VoicePhase.processing => l10n.processingSpeech,
      _VoicePhase.done => l10n.doneSpeech,
      _VoicePhase.error => _errorMessage ?? l10n.noSpeechReadShort,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final isError = _phase == _VoicePhase.error;
    final hasLiveText = _finalText.isNotEmpty || _partialText.isNotEmpty;
    final displayText = _finalText.isNotEmpty
        ? _finalText
        : (_partialText.isNotEmpty
            ? _partialText
            : l10n.voicePromptHint);

    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 332),
            child: Material(
              type: MaterialType.transparency,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (!isError)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          key: const ValueKey<String>('voice-sheet-top-aura'),
                          painter: _PopupOuterAuraPainter(
                            energy: _phase == _VoicePhase.processing
                                ? 0.45
                                : _smoothRms,
                            time: _motionTime,
                          ),
                        ),
                      ),
                    ),

                  ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: CustomPaint(
                      painter: _PopupInnerGlowPainter(
                        active: !isError,
                        energy: _smoothRms,
                        surfaceColor: p.isDark
                            ? p.surfaceElevated.withValues(alpha: 0.94)
                            : GlowSearchColors.lightBgGlassActive,
                        rimStrokeColor: p.isDark
                            ? Colors.white.withValues(alpha: 0.16)
                            : GlowSearchColors.foregroundActive
                                .withValues(alpha: 0.82),
                        isDark: p.isDark,
                      ),
                      child: Container(
                        key: const ValueKey<String>('voice-search-sheet-card'),
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(22, 16, 22, 26),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              height: 36,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 38,
                                    ),
                                    child: Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        _statusText,
                                        key: const ValueKey<String>(
                                          'voice-sheet-status',
                                        ),
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.caption.copyWith(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: isError
                                              ? p.dangerFg
                                              : p.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: MinimalDialogCloseButton(
                                      key: const ValueKey<String>(
                                        'voice-sheet-close',
                                      ),
                                      onPressed: _cancelAndClose,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            SizedBox(
                              height: 76,
                              width: double.infinity,
                              child: Center(
                                child: SizedBox(
                                  width: 176,
                                  height: 76,
                                  child: RepaintBoundary(
                                    child: CustomPaint(
                                      key: const ValueKey<String>(
                                        'voice-kinetic-dots',
                                      ),
                                      painter: _KineticVoiceDotsPainter(
                                        rms: _smoothRms,
                                        time: _motionTime,
                                        phase: _phase,
                                        inactiveColor: p.progressTrack,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),

                            ConstrainedBox(
                              constraints: const BoxConstraints(
                                minHeight: 48,
                                maxHeight: 148,
                              ),
                              child: Center(
                                heightFactor: 1.0,
                                child: SingleChildScrollView(
                                  key: const ValueKey<String>(
                                    'voice-transcript-scroll',
                                  ),
                                  reverse: true,
                                  physics: const BouncingScrollPhysics(),
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 160),
                                    child: Text(
                                      displayText,
                                      key: ValueKey<String>(
                                        '${_finalText.isNotEmpty ? 'f' : 'p'}_$displayText',
                                      ),
                                      textAlign: TextAlign.center,
                                      style: AppTextStyles.sectionHeading
                                          .copyWith(
                                        fontSize: hasLiveText ? 18 : 15.5,
                                        fontWeight: _finalText.isNotEmpty
                                            ? FontWeight.w700
                                            : (hasLiveText
                                                ? FontWeight.w600
                                                : FontWeight.w500),
                                        color: _finalText.isNotEmpty
                                            ? p.textPrimary
                                            : p.textSecondary,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Hanya muncul tombol Coba Lagi bila mikrofon berhenti karena error.
                            if (isError) ...[
                              const SizedBox(height: 18),
                              SizedBox(
                                width: double.infinity,
                                child: PrimaryGradientButton(
                                  key: const ValueKey<String>(
                                    'voice-sheet-retry',
                                  ),
                                  label: l10n.retryTitle,
                                  icon: AppIcons.micFill,
                                  onPressed: _beginListening,
                                ),
                              ),
                            ],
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
    );
  }
}

/// Aura pendar warna-warni 2 lapis (`PaintingStyle.fill`) menyebar lembut
/// keluar ke sekeliling 4 sisi pop-up tengah (Violet -> Sky -> Cyan -> Orchid -> Pink).
class _PopupOuterAuraPainter extends CustomPainter {
  const _PopupOuterAuraPainter({
    required this.energy,
    required this.time,
  });

  final double energy;
  final double time;

  Shader _gradient(Rect rect, double alpha) {
    final a = alpha.clamp(0.0, 1.0);
    return LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: const <double>[0.0, 0.26, 0.50, 0.74, 1.0],
      colors: <Color>[
        GlowSearchColors.gradViolet.withValues(alpha: a),
        GlowSearchColors.gradSky.withValues(alpha: a),
        GlowSearchColors.gradCyan.withValues(alpha: a),
        GlowSearchColors.gradOrchid.withValues(alpha: a),
        GlowSearchColors.gradMagenta.withValues(alpha: a),
      ],
    ).createShader(rect);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final baseRect = Offset.zero & size;
    final breath = 0.72 + 0.28 * ((math.sin(time * 3.0) + 1.0) * 0.5);

    // Lapis 1: Kabut luas tipis menyebar halus & meluruh sempurna ke latar.
    final farInflate = 3.0 + 6.0 * energy + 2.0 * breath;
    final farRect = baseRect.inflate(farInflate);
    final farRRect = RRect.fromRectAndRadius(farRect, const Radius.circular(34));
    final farSigma = 28.0 + 12.0 * energy;
    final farAlpha = (0.14 + 0.14 * energy) * breath;
    canvas.drawRRect(
      farRRect,
      Paint()
        ..style = PaintingStyle.fill
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, farSigma)
        ..shader = _gradient(farRect, farAlpha),
    );

    // Lapis 2: Pendar pendek lembut memeluk tepi luar kartu tanpa batas keras.
    final nearInflate = 1.0 + 2.0 * energy;
    final nearRect = baseRect.inflate(nearInflate);
    final nearRRect =
        RRect.fromRectAndRadius(nearRect, const Radius.circular(30));
    final nearSigma = 12.0 + 5.0 * energy;
    final nearAlpha = (0.28 + 0.18 * energy) * (0.82 + 0.18 * breath);
    canvas.drawRRect(
      nearRRect,
      Paint()
        ..style = PaintingStyle.fill
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, nearSigma)
        ..shader = _gradient(nearRect, nearAlpha),
    );
  }

  @override
  bool shouldRepaint(covariant _PopupOuterAuraPainter oldDelegate) =>
      oldDelegate.energy != energy || oldDelegate.time != time;
}

/// Permukaan kartu putih frosted + pantulan cahaya tepi dalam lembut agar
/// pop-up terlihat bercahaya organik (tidak kaku/flat).
class _PopupInnerGlowPainter extends CustomPainter {
  const _PopupInnerGlowPainter({
    required this.active,
    required this.energy,
    required this.surfaceColor,
    required this.rimStrokeColor,
    required this.isDark,
  });

  final bool active;
  final double energy;
  final Color surfaceColor;
  final Color rimStrokeColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(28));

    canvas.drawRRect(
      rrect,
      Paint()..color = surfaceColor,
    );

    if (!active) return;

    final innerAlpha = (isDark ? 0.10 : 0.04) + 0.04 * energy;
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const <double>[0.0, 0.30, 0.55, 0.78, 1.0],
          colors: <Color>[
            GlowSearchColors.gradViolet.withValues(alpha: innerAlpha),
            GlowSearchColors.gradSky.withValues(alpha: innerAlpha * 0.7),
            GlowSearchColors.gradCyan.withValues(alpha: innerAlpha * 0.8),
            GlowSearchColors.gradOrchid.withValues(alpha: innerAlpha * 0.7),
            GlowSearchColors.gradMagenta.withValues(alpha: innerAlpha),
          ],
        ).createShader(rect),
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(0.6), const Radius.circular(27.4)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = rimStrokeColor,
    );
  }

  @override
  bool shouldRepaint(covariant _PopupInnerGlowPainter oldDelegate) =>
      oldDelegate.active != active ||
      oldDelegate.energy != energy ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.rimStrokeColor != rimStrokeColor ||
      oldDelegate.isDark != isDark;
}

/// Visualizer 5 titik warna-warni bercahaya 3D (non-flat):
/// - **Saat diam (`rms == 0`):** 5 titik bulat diam tenang di posisinya (TIDAK
///   goyang kanan-kiri) sambil memancarkan pendar warna lembut menyebar di sekitarnya.
/// - **Saat suara terdeteksi (`rms > 0`):** Titik melar elastis simetris ke atas
///   dan ke bawah + bergerak halus kanan-kiri sesuai energi suara, lalu menyusut
///   tenang kembali ke titik bulat saat diam.
/// - **Saat memproses (`endOfSpeech`):** Gelombang harmonis meluncur singkat.
class _KineticVoiceDotsPainter extends CustomPainter {
  const _KineticVoiceDotsPainter({
    required this.rms,
    required this.time,
    required this.phase,
    required this.inactiveColor,
  });

  final double rms;
  final double time;
  final _VoicePhase phase;
  final Color inactiveColor;

  static const List<Color> _palette = <Color>[
    GlowSearchColors.gradViolet,
    GlowSearchColors.gradSky,
    GlowSearchColors.gradCyan,
    GlowSearchColors.gradOrchid,
    GlowSearchColors.gradMagenta,
  ];

  static const List<double> _bellWeights = <double>[
    0.72,
    0.92,
    1.00,
    0.92,
    0.72,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    const count = 5;
    const baseDiameter = 12.0;
    const spacing = 28.0;
    final centerX = size.width / 2;
    final centerY = size.height / 2;
    final totalSpan = (count - 1) * spacing;
    final startX = centerX - totalSpan / 2;

    final isError = phase == _VoicePhase.error;
    final isProcessing = phase == _VoicePhase.processing;
    final isDone = phase == _VoicePhase.done;

    // Pita pendar super halus yang meluruh lembut ke kartu putih di belakang 5 titik.
    if (!isError) {
      final breath = 0.78 + 0.22 * ((math.sin(time * 2.8) + 1.0) * 0.5);
      final bandWidth = totalSpan + 44.0 + 16.0 * rms;
      final bandHeight = 28.0 + 30.0 * rms;
      final bandRect = Rect.fromCenter(
        center: Offset(centerX, centerY),
        width: bandWidth,
        height: bandHeight,
      );
      final bandAlpha = (0.14 + 0.16 * rms) * breath;
      canvas.drawRRect(
        RRect.fromRectAndRadius(bandRect, Radius.circular(bandHeight / 2)),
        Paint()
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 22.0 + 10.0 * rms)
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            stops: const <double>[0.0, 0.26, 0.50, 0.74, 1.0],
            colors: <Color>[
              GlowSearchColors.gradViolet.withValues(alpha: bandAlpha),
              GlowSearchColors.gradSky.withValues(alpha: bandAlpha),
              GlowSearchColors.gradCyan.withValues(alpha: bandAlpha),
              GlowSearchColors.gradOrchid.withValues(alpha: bandAlpha),
              GlowSearchColors.gradMagenta.withValues(alpha: bandAlpha),
            ],
          ).createShader(bandRect),
      );
    }

    for (var i = 0; i < count; i++) {
      final baseX = startX + i * spacing;
      final color = isError
          ? inactiveColor
          : _palette[i % _palette.length];

      double dx = 0.0;
      double dy = 0.0;
      double stretch = 0.0;

      if (isError || isDone) {
        dx = 0.0;
        dy = 0.0;
        stretch = 0.0;
      } else if (isProcessing) {
        // Gelombang ringan hanya saat memproses hasil setelah selesai bicara.
        final wave = math.sin(time * 5.2 - i * 0.85);
        dx = math.cos(time * 3.0 + i * 0.5) * 4.5;
        dy = -wave * 5.0;
        stretch = 0.06 * ((wave + 1.0) * 0.5);
      } else {
        // Mode mendengarkan:
        // Saat diam (rms == 0): dx = 0 & dy = 0 (TIDAK bergerak kanan-kiri liar!).
        // Hanya saat suara terdeteksi (rms > 0): melar ke atas & bawah serta
        // bergerak halus kanan-kiri proporsional terhadap energi suara.
        final voiceActivity = rms;
        if (voiceActivity > 0.01) {
          final travelingWave =
              (math.sin(time * 6.8 - i * 0.95) + 1.0) * 0.5;
          final secondaryRipple =
              (math.sin(time * 4.1 + i * 1.15) + 1.0) * 0.5;
          dx = math.sin(time * 3.2 - i * 0.75) * (6.5 * voiceActivity);
          stretch = (voiceActivity *
                  _bellWeights[i] *
                  (0.45 + 0.40 * travelingWave + 0.15 * secondaryRipple))
              .clamp(0.0, 1.0);
        }
      }

      // Napas ukuran mikro sangat halus saat diam (+0.5dp) agar tidak mati total
      // tanpa membuat titik bergeser kanan-kiri.
      final calmPulse = (!isError && !isDone && rms <= 0.01 && !isProcessing)
          ? 0.55 * ((math.sin(time * 2.6 - i * 0.45) + 1.0) * 0.5)
          : 0.0;

      final dotWidth = (baseDiameter + calmPulse) - 1.6 * stretch;
      final dotHeight = (baseDiameter + calmPulse) + 44.0 * stretch;
      final cx = baseX + dx;
      final cy = centerY + dy;

      final rect = Rect.fromCenter(
        center: Offset(cx, cy),
        width: dotWidth,
        height: dotHeight,
      );
      final rrect = RRect.fromRectAndRadius(
        rect,
        Radius.circular(dotWidth / 2),
      );

      if (!isError) {
        // Satu halo pendar lebar yang meluruh halus (tanpa cincin kaku atau efek 3D palsu).
        canvas.drawRRect(
          rrect.inflate(1.5 + 2.0 * stretch),
          Paint()
            ..color = color.withValues(
              alpha: (0.18 + 0.20 * stretch).clamp(0.0, 0.38),
            )
            ..maskFilter = MaskFilter.blur(
              BlurStyle.normal,
              12.0 + 8.0 * stretch,
            ),
        );
      }

      // Badan titik warna murni bersih (tanpa shading 3D atau kilau stiker putih).
      canvas.drawRRect(
        rrect,
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _KineticVoiceDotsPainter oldDelegate) =>
      oldDelegate.rms != rms ||
      oldDelegate.time != time ||
      oldDelegate.phase != phase ||
      oldDelegate.inactiveColor != inactiveColor;
}
