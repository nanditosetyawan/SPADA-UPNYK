import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import 'app_icon.dart';

/// Search Bar "05 GLOW" berbasis analisis frame-per-frame video referensi
/// (`docs/DESIGN_SEARCHBAR_05_GLOW.md`), diadaptasi bersih ke latar terang:
/// - **Idle (`t = 0`):** Kapsul putih bersih (`#FFFFFF`) dengan border halus
///   `#DCE4EF`, bayangan lembut, ikon kaca pembesar kiri, & mic solid kanan.
/// - **Focus-In (`360ms easeOutCubic`):** Menyala serempak di seluruh keliling
///   kapsul membentuk halo horizontal simetris atas-bawah (**Violet -> Sky ->
///   Cyan -> Orchid -> Magenta/Pink**) yang mengembang keluar hingga Peak 1.
/// - **Active Breathing (`~1.04s` peak-to-peak, `520ms` turun / `520ms` naik):**
///   HANYA halo luar yang berdenyut memodulasi **radius blur** dan **opasitas
///   semi-transparan** (`far/near` mengembang & menyusut organik), sementara
///   kapsul putih frosted (`52dp`), garis tepi bercahaya, & ikon tetap 100% diam.
/// - **Focus-Out (`250ms easeOut`):** Menyusut halus kembali ke kapsul putih.
class GlowSearchBar extends StatefulWidget {
  const GlowSearchBar({
    super.key,
    required this.controller,
    this.focusNode,
    this.hintText = 'Search',
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.onVoiceSearch,
    this.voiceListening = false,
    this.lightBackground,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final VoidCallback? onVoiceSearch;
  final bool voiceListening;
  final bool? lightBackground;

  @override
  State<GlowSearchBar> createState() => _GlowSearchBarState();
}

class _GlowSearchBarState extends State<GlowSearchBar>
    with TickerProviderStateMixin {
  late final AnimationController _glowCtrl;
  late final Animation<double> _glowCurve;
  late final AnimationController _pulseCtrl;
  late final Animation<double> _pulseCurve;
  FocusNode? _ownedFocusNode;
  final GlobalKey _textFieldKey = GlobalKey();
  bool _reduceMotion = false;

  FocusNode get _effectiveFocusNode =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  bool get _isActive => _effectiveFocusNode.hasFocus || widget.voiceListening;

  void _focusAndShowKeyboard() {
    if (!_effectiveFocusNode.hasFocus) {
      _effectiveFocusNode.requestFocus();
      return;
    }
    EditableTextState? editable;
    void visit(Element element) {
      if (editable != null) return;
      if (element is StatefulElement && element.state is EditableTextState) {
        editable = element.state as EditableTextState;
        return;
      }
      element.visitChildren(visit);
    }

    _textFieldKey.currentContext?.visitChildElements(visit);
    if (editable != null) {
      editable!.requestKeyboard();
    } else {
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    }
  }

  @override
  void initState() {
    super.initState();
    _glowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
      reverseDuration: const Duration(milliseconds: 250),
    )..addStatusListener(_onGlowStatusChanged);
    _glowCurve = CurvedAnimation(
      parent: _glowCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeOut,
    );

    // 1150ms per setengah siklus = ~2.3s peak-to-peak agar denyut terasa tenang.
    // Mulai dari 1.0 (Peak 1) lalu bernapas turun ke 0.0 (Trough) dan naik ke 1.0.
    _pulseCtrl = AnimationController(
      vsync: this,
      value: 1.0,
      duration: const Duration(milliseconds: 1150),
    );
    _pulseCurve = CurvedAnimation(
      parent: _pulseCtrl,
      curve: Curves.easeInOut,
    );

    _effectiveFocusNode.addListener(_onFocusChanged);
    widget.controller.addListener(_onTextChanged);
    if (_isActive) {
      _glowCtrl.value = 1.0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  void _onGlowStatusChanged(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.completed && _isActive && !_reduceMotion) {
      // Begitu Focus-In mendarat di Peak 1, langsung bernapas turun -> naik terus.
      if (!_pulseCtrl.isAnimating) {
        _pulseCtrl.repeat(reverse: true);
      }
    } else if (status == AnimationStatus.dismissed) {
      _pulseCtrl.stop();
      _pulseCtrl.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant GlowSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocusNode)?.removeListener(_onFocusChanged);
      if (widget.focusNode != null && _ownedFocusNode != null) {
        _ownedFocusNode!.dispose();
        _ownedFocusNode = null;
      }
      _effectiveFocusNode.addListener(_onFocusChanged);
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
    if (oldWidget.voiceListening != widget.voiceListening) {
      _syncGlowAnimation();
    }
  }

  void _onFocusChanged() {
    if (!mounted) return;
    _syncGlowAnimation();
  }

  void _onTextChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _syncGlowAnimation() {
    final active = _isActive;
    if (_reduceMotion) {
      _pulseCtrl.stop();
      _pulseCtrl.value = 0.7;
      _glowCtrl.value = active ? 1.0 : 0.0;
      return;
    }
    if (active) {
      // Tahan pulse di 1.0 selama Focus-In agar mengembang mulus ke Peak 1.
      if (_glowCtrl.status != AnimationStatus.completed) {
        _pulseCtrl.stop();
        _pulseCtrl.value = 1.0;
      }
      _glowCtrl.forward();
    } else {
      // Hentikan denyutan di posisi saat ini lalu padamkan mulus tanpa loncat.
      _pulseCtrl.stop();
      _glowCtrl.reverse();
    }
  }

  @override
  void dispose() {
    _glowCtrl.removeStatusListener(_onGlowStatusChanged);
    _effectiveFocusNode.removeListener(_onFocusChanged);
    widget.controller.removeListener(_onTextChanged);
    _ownedFocusNode?.dispose();
    _pulseCtrl.dispose();
    _glowCtrl.dispose();
    super.dispose();
  }

  void _handleClear() {
    widget.controller.value = const TextEditingValue(
      text: '',
      selection: TextSelection.collapsed(offset: 0),
      composing: TextRange.empty,
    );
    widget.onChanged?.call('');
    widget.onClear?.call();
  }

  @override
  Widget build(BuildContext context) {
    final isLight = widget.lightBackground ?? !context.isDarkMode;
    final hasQuery = widget.controller.text.isNotEmpty;
    final textColor = isLight
        ? GlowSearchColors.lightBgForegroundActive
        : GlowSearchColors.foregroundActive;
    final hintColorStatic = isLight
        ? GlowSearchColors.lightBgPlaceholderIdle
        : GlowSearchColors.foregroundIdle;
    final rippleColor = isLight
        ? AppColors.textPrimary.withValues(alpha: 0.08)
        : GlowSearchColors.tapRipple;

    // Seluruh foreground interaktif (ikon kiri, TextField, tombol X, tombol Mic)
    // ditempatkan DI LUAR AnimatedBuilder 60fps & di dalam anak Stack ber-index
    // tetap, sehingga EditableTextState tidak pernah unmount/reparent saat glow
    // mencapai t == 1.0 (360ms) dan keyboard Android tidak pernah tiba-tiba tutup.
    final foregroundRow = Material(
      color: Colors.transparent,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _focusAndShowKeyboard,
            child: Padding(
              padding: const EdgeInsets.only(left: 18, right: 12),
              child: SizedBox(
                height: 52,
                child: Center(
                  child: AnimatedBuilder(
                    animation: _glowCurve,
                    builder: (context, _) {
                      final t = _glowCurve.value;
                      final fgColor = isLight
                          ? Color.lerp(
                              GlowSearchColors.lightBgForegroundIdle,
                              GlowSearchColors.lightBgForegroundActive,
                              t,
                            )!
                          : Color.lerp(
                              GlowSearchColors.foregroundIdle,
                              GlowSearchColors.foregroundActive,
                              t,
                            )!;
                      return AppSvgIcon(
                        AppIcons.search,
                        size: 20,
                        color: fgColor,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: TextField(
              key: _textFieldKey,
              focusNode: _effectiveFocusNode,
              controller: widget.controller,
              onChanged: widget.onChanged,
              onTapOutside: (_) {},
              maxLines: 1,
              maxLength: null,
              maxLengthEnforcement: MaxLengthEnforcement.none,
              keyboardType: TextInputType.text,
              onSubmitted: (value) {
                if (_effectiveFocusNode.hasFocus) {
                  _effectiveFocusNode.unfocus();
                }
                widget.onSubmitted?.call(value);
              },
              cursorColor: isLight
                  ? AppColors.accentBlue
                  : GlowSearchColors.foregroundActive,
              textInputAction: TextInputAction.search,
              textAlignVertical: TextAlignVertical.center,
              style: TextStyle(
                fontFamily: AppTextStyles.fontFamily,
                fontSize: 15,
                fontWeight: FontWeight.w500,
                height: 1.2,
                color: textColor,
              ),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                hintText: widget.voiceListening
                    ? context.l10n.listeningStatus
                    : widget.hintText,
                hintStyle: TextStyle(
                  fontFamily: AppTextStyles.fontFamily,
                  fontSize: 15,
                  fontWeight: FontWeight.w400,
                  height: 1.2,
                  color: hintColorStatic,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 8,
                ),
              ),
            ),
          ),
          if (hasQuery && widget.onClear != null)
            Tooltip(
              message: context.l10n.clearSearchTooltip,
              child: Semantics(
                button: true,
                label: context.l10n.clearSearchTooltip,
                child: InkWell(
                  key: const ValueKey<String>('search-clear-button'),
                  canRequestFocus: false,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  splashColor: rippleColor,
                  highlightColor: rippleColor,
                  onTap: _handleClear,
                  child: SizedBox(
                    width: 40,
                    height: 52,
                    child: Center(
                      child: AppSvgIcon(
                        AppIcons.close,
                        size: 17,
                        color: hintColorStatic,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (widget.onVoiceSearch != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Tooltip(
                message: context.l10n.voiceSearchTooltip,
                child: Semantics(
                  button: true,
                  label: context.l10n.voiceSearchTooltip,
                  child: InkWell(
                    key: const ValueKey<String>('search-voice-mic-button'),
                    canRequestFocus: false,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    splashColor: rippleColor,
                    highlightColor: rippleColor,
                    onTap: widget.voiceListening ? null : widget.onVoiceSearch,
                    child: SizedBox(
                      width: 42,
                      height: 52,
                      child: Center(
                        child: widget.voiceListening
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: isLight
                                      ? AppColors.accentBlue
                                      : GlowSearchColors.foregroundActive,
                                ),
                              )
                            : AnimatedBuilder(
                                animation: _glowCurve,
                                builder: (context, _) {
                                  final t = _glowCurve.value;
                                  final fgColor = isLight
                                      ? Color.lerp(
                                          GlowSearchColors.lightBgForegroundIdle,
                                          GlowSearchColors
                                              .lightBgForegroundActive,
                                          t,
                                        )!
                                      : Color.lerp(
                                          GlowSearchColors.foregroundIdle,
                                          GlowSearchColors.foregroundActive,
                                          t,
                                        )!;
                                  return AppSvgIcon(
                                    AppIcons.micFill,
                                    size: 20,
                                    color: fgColor,
                                  );
                                },
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            const SizedBox(width: 12),
        ],
      ),
    );

    // Gunakan TextFieldTapRegion (groupId bawaan EditableText) agar tombol
    // Cut / Copy / Paste / Select All di overlay toolbar Android dianggap
    // bagian dalam area input dan tidak memicu unfocus sebelum aksi dijalankan.
    return TextFieldTapRegion(
      onTapOutside: (_) {
        if (_effectiveFocusNode.hasFocus) {
          _effectiveFocusNode.unfocus();
        }
      },
      child: ConstrainedBox(
        key: const ValueKey<String>('glow-search-bar-box'),
        constraints: const BoxConstraints(minHeight: 52, maxHeight: 52),
        child: Stack(
          key: const ValueKey<String>('glow-search-bar-stack'),
          clipBehavior: Clip.none,
          children: [
            // Layer 0 (posisi selalu tetap): bayangan kapsul putih lembut saat idle.
            Positioned.fill(
              key: const ValueKey<String>('glow-search-idle-shadow-layer'),
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _glowCurve,
                  builder: (context, _) {
                    final t = _glowCurve.value;
                    if (!isLight || t >= 0.999) {
                      return const SizedBox.shrink();
                    }
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(26),
                        boxShadow: AppShadows.canvasButton
                            .map(
                              (s) => BoxShadow(
                                color: s.color
                                    .withValues(alpha: s.color.a * (1.0 - t)),
                                offset: s.offset,
                                blurRadius: s.blurRadius,
                                spreadRadius: s.spreadRadius,
                              ),
                            )
                            .toList(growable: false),
                      ),
                    );
                  },
                ),
              ),
            ),

            // Layer 1, 2, 3: Halo Luar Simetris Horizontal (Violet->Cyan->Pink)
            // yang memeluk siluet kapsul & berdenyut (radius blur + opasitas).
            Positioned.fill(
              key: const ValueKey<String>('glow-search-outer-layer'),
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: Listenable.merge(
                    <Listenable>[_glowCurve, _pulseCurve],
                  ),
                  builder: (context, _) => CustomPaint(
                    key: const ValueKey<String>('glow-search-outer-painter'),
                    painter: _OuterGlowPainter(
                      t: _glowCurve.value,
                      pulse: _pulseCurve.value,
                      lightBackground: isLight,
                    ),
                  ),
                ),
              ),
            ),

            // Layer 4: Kapsul Putih Bersih (Idle) -> Frosted White + Inner Rim Glow (Active)
            // dengan tinggi terkunci 52dp agar tidak membesar saat mengetik 1 huruf atau kalimat panjang.
            KeyedSubtree(
              key: const ValueKey<String>('glow-search-pill-layer'),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: _glowCurve,
                          builder: (context, _) {
                            final t = _glowCurve.value;
                            final innerPaint = CustomPaint(
                              key: const ValueKey<String>(
                                'glow-search-inner-painter',
                              ),
                              painter: _InnerGlassGlowPainter(
                                t: t,
                                lightBackground: isLight,
                              ),
                            );
                            final sigma = (isLight && t <= 0.01)
                                ? 0.0
                                : (isLight ? 16.0 : 10.0);
                            return BackdropFilter(
                              filter: ImageFilter.blur(
                                sigmaX: sigma,
                                sigmaY: sigma,
                              ),
                              child: innerPaint,
                            );
                          },
                        ),
                      ),
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 52,
                        maxHeight: 52,
                      ),
                      child: foregroundRow,
                    ),
                  ],
                ),
              ),
            ),

            // Layer 5: Garis Tepi Idle 1.0px + Garis Bercahaya Aktif 1.5px.
            Positioned.fill(
              key: const ValueKey<String>('glow-search-core-layer'),
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _glowCurve,
                  builder: (context, _) => CustomPaint(
                    key: const ValueKey<String>('glow-search-core-painter'),
                    painter: _CoreBorderPainter(
                      t: _glowCurve.value,
                      lightBackground: isLight,
                    ),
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

/// Gradien horizontal 5-stop simetris atas-bawah sesuai ekstraksi piksel video
/// "05 Glow": Kiri Violet -> Sky -> Tengah Cyan (atas & bawah) -> Orchid -> Pink.
Shader _buildHorizontalGlowShader(Rect rect, double alpha) {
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

/// Layer 1 (Short Soft Outward Backlight Glow) + Layer 2 (Sheer Translucent
/// Breathing Outer Mist).
///
/// Menggunakan `PaintingStyle.fill` di belakang kapsul putih (BUKAN outline
/// keras) sehingga cahaya warna **Violet -> Sky -> Cyan -> Orchid -> Pink**
/// menyebar lembut pendek keluar dari balik tepi search bar, lalu meluruh
/// menjadi kabut semi-transparan tipis yang berdenyut halus (~1.04 dtk).
class _OuterGlowPainter extends CustomPainter {
  const _OuterGlowPainter({
    required this.t,
    required this.pulse,
    required this.lightBackground,
  });

  final double t;
  final double pulse;
  final bool lightBackground;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0.001 || size.isEmpty) return;

    final baseRect = Offset.zero & size;
    final blend = lightBackground ? BlendMode.srcOver : BlendMode.screen;
    final darkGain = lightBackground ? 1.0 : 1.25;

    // -------------------------------------------------------------------------
    // PASS 1: Kabut Semi-Transparan Tipis Berdenyut (sisa pendar halus di luar)
    // Radius blur & opasitas bernapas organik (0.10 <-> 0.28).
    // -------------------------------------------------------------------------
    final mistInflate = (0.8 + 2.8 * pulse) * t;
    final mistRect = baseRect.inflate(mistInflate);
    final mistRRect = RRect.fromRectAndRadius(
      mistRect,
      Radius.circular(math.min(26.0 + mistInflate, mistRect.height / 2)),
    );
    final mistSigma = (9.5 + 8.5 * pulse) * (0.55 + 0.45 * t);
    final mistAlpha = ((0.10 + 0.18 * pulse) * t * darkGain).clamp(0.0, 0.75);
    canvas.drawRRect(
      mistRRect,
      Paint()
        ..blendMode = blend
        ..style = PaintingStyle.fill
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, mistSigma)
        ..shader = _buildHorizontalGlowShader(mistRect, mistAlpha),
    );

    // -------------------------------------------------------------------------
    // PASS 2: Pendar Warna Lembut Pendek Menyebar Keluar Tepi Kapsul
    // Memeluk rapat dari balik kapsul putih tanpa garis outline kaku.
    // -------------------------------------------------------------------------
    final nearInflate = (0.4 + 1.0 * pulse) * t;
    final nearRect = baseRect.inflate(nearInflate);
    final nearRRect = RRect.fromRectAndRadius(
      nearRect,
      Radius.circular(math.min(26.0 + nearInflate, nearRect.height / 2)),
    );
    final nearSigma = (4.2 + 2.6 * pulse) * (0.60 + 0.40 * t);
    final nearAlpha = ((0.44 + 0.24 * pulse) * t * darkGain).clamp(0.0, 0.90);
    canvas.drawRRect(
      nearRRect,
      Paint()
        ..blendMode = blend
        ..style = PaintingStyle.fill
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, nearSigma)
        ..shader = _buildHorizontalGlowShader(nearRect, nearAlpha),
    );
  }

  @override
  bool shouldRepaint(covariant _OuterGlowPainter oldDelegate) =>
      oldDelegate.t != t ||
      oldDelegate.pulse != pulse ||
      oldDelegate.lightBackground != lightBackground;
}

/// Layer 4: Kapsul Putih Bersih (Idle) -> Putih Frosted Lembut dengan pantulan
/// cahaya tepi dalam super halus agar menyatu mulus dengan glow di belakangnya.
class _InnerGlassGlowPainter extends CustomPainter {
  const _InnerGlassGlowPainter({
    required this.t,
    required this.lightBackground,
  });

  final double t;
  final bool lightBackground;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(math.min(26.0, size.height / 2)),
    );

    canvas
      ..save()
      ..clipRRect(rrect);

    if (lightBackground) {
      // Tetap putih bersih & frosted saat aktif agar konten tajam dan glow
      // terasa memancar dari balik kapsul putih.
      final baseColor = Color.lerp(
        GlowSearchColors.lightBgGlassIdle,
        GlowSearchColors.lightBgGlassActive,
        t,
      )!;
      canvas.drawRRect(rrect, Paint()..color = baseColor);
    } else {
      canvas.drawRRect(
        rrect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: <Color>[
              GlowSearchColors.glassIdleLeft,
              GlowSearchColors.glassIdleRight,
            ],
          ).createShader(rect),
      );
    }

    if (t > 0.001) {
      // Pantulan cahaya tepi dalam yang sangat halus & terdifusi (tanpa garis keras).
      final washAlpha = (lightBackground ? 0.05 : 0.22) * t;
      canvas.drawRRect(
        rrect,
        Paint()..shader = _buildHorizontalGlowShader(rect, washAlpha),
      );

      final rimAlpha = (lightBackground ? 0.14 : 0.38) * t;
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6.0
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7.0)
          ..shader = _buildHorizontalGlowShader(rect, rimAlpha),
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _InnerGlassGlowPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.lightBackground != lightBackground;
}

/// Layer 5: Hairline Idle 1.0px yang meluruh menjadi tepi kaca putih tipis saat
/// fokus (TANPA outline warna keras agar fokus visual 100% pada soft outward glow).
class _CoreBorderPainter extends CustomPainter {
  const _CoreBorderPainter({
    required this.t,
    required this.lightBackground,
  });

  final double t;
  final bool lightBackground;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(math.min(25.5, (size.height - 1.0) / 2)),
    );

    if (lightBackground) {
      // Saat idle: border halus #DCE4EF. Saat aktif: meluruh ke tepi kaca putih
      // transparan tipis sehingga tidak ada outline berwarna yang kaku.
      final borderColor = Color.lerp(
        GlowSearchColors.lightBgBorderIdle,
        GlowSearchColors.foregroundActive.withValues(alpha: 0.72),
        t,
      )!;
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..color = borderColor,
      );
      return;
    }

    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = GlowSearchColors.hairlineIdle,
    );

    if (t <= 0.001) return;

    final activeRRect = RRect.fromRectAndRadius(
      rect.deflate(0.75),
      Radius.circular(math.min(25.25, (size.height - 1.5) / 2)),
    );
    canvas.drawRRect(
      activeRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          stops: const <double>[0.0, 0.26, 0.50, 0.74, 1.0],
          colors: <Color>[
            GlowSearchColors.borderViolet.withValues(alpha: 0.75 * t),
            GlowSearchColors.borderSky.withValues(alpha: 0.75 * t),
            GlowSearchColors.borderCyan.withValues(alpha: 0.75 * t),
            GlowSearchColors.borderOrchid.withValues(alpha: 0.75 * t),
            GlowSearchColors.borderPink.withValues(alpha: 0.75 * t),
          ],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _CoreBorderPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.lightBackground != lightBackground;
}
