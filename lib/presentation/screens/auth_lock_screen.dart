import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/security/biometric_gate.dart';
import '../../core/theme/app_tokens.dart';
import '../providers/app_providers.dart';
import '../widgets/app_icon.dart';
import '../widgets/splash/logo_draw_splash_screen.dart';

/// Status kunci aplikasi. `true` = terkunci (default fail-closed saat proses
/// baru dimulai sampai jendela jeda 10 menit atau biometrik terverifikasi).
class AppLockNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void lock() => state = true;
  void unlock() => state = false;
}

final appLockProvider = NotifierProvider<AppLockNotifier, bool>(
  AppLockNotifier.new,
);

/// Layar kunci biometrik bergaya Soft-UI Editorial tanpa kotak kartu kaku:
/// - Kanvas atmosfer pastel kode (`CustomPainter` statis di dalam `RepaintBoundary`).
/// - Ilustrasi segel akademik proporsional (skala otomatis mengikuti lebar
///   layar HP) dengan efek melayang antigravitasi berlawanan arah yang halus
///   antara lembar biru kiri, kartu jadwal aprikot kanan, dan medali perisai tengah.
/// - Membedakan pembatalan dialog (`cancelled`) vs salah sandi/sidik jari (`failed`):
///   saat dialog terbuka atau disilang, tampilan tetap tenang; baru beralih ke
///   status gagal saat verifikasi benar-benar tidak cocok.
/// - Saat verifikasi berhasil, medali tengah bertransformasi halus menjadi
///   lingkaran hijau dengan animasi goresan centang sebelum masuk ke aplikasi.
/// - Aman baterai: membeku otomatis (0 FPS) saat aplikasi di latar belakang
///   melalui `TickerMode` di `WebVaultApp` serta berhenti saat `disableAnimations`.
class AuthLockScreen extends ConsumerStatefulWidget {
  const AuthLockScreen({super.key});

  @override
  ConsumerState<AuthLockScreen> createState() => _AuthLockScreenState();
}

class _AuthLockScreenState extends ConsumerState<AuthLockScreen>
    with TickerProviderStateMixin {
  bool _checkingGrace = true;
  bool _busy = false;
  bool _crestPressed = false;
  bool _unlockSucceeded = false;
  bool _authStartedForCurrentLock = false;
  int _timeoutMinutes = AppConstants.defaultAutoLockTimeoutSec ~/ 60;
  BiometricResult? _result;

  late final AnimationController _enterCtrl;
  late final Animation<double> _enterCurve;
  late final AnimationController _floatCtrl;
  late final AnimationController _rippleCtrl;
  late final Animation<double> _rippleCurve;
  late final AnimationController _shakeCtrl;
  late final AnimationController _successCtrl;
  late final Animation<double> _successCurve;
  Timer? _unlockHoldTimer;

  @override
  void initState() {
    super.initState();
    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 440),
    );
    _enterCurve = CurvedAnimation(
      parent: _enterCtrl,
      curve: Curves.easeOutCubic,
    );
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4800),
    );
    _rippleCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
    );
    _rippleCurve = CurvedAnimation(
      parent: _rippleCtrl,
      curve: Curves.easeOutCubic,
    );
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    _successCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 580),
    );
    _successCurve = CurvedAnimation(
      parent: _successCtrl,
      curve: Curves.easeOutCubic,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final scope = SplashSessionScope.read(context);
      final splashActive = scope?.active ?? false;
      final splashExiting = scope?.exiting ?? false;
      if (splashExiting) {
        _revealLockScreen();
      }
      if (!splashActive && !_authStartedForCurrentLock) {
        _authStartedForCurrentLock = true;
        unawaited(_authenticate(checkGraceWindow: true));
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = SplashSessionScope.maybeOf(context);
    final splashActive = scope?.active ?? false;
    final splashExiting = scope?.exiting ?? false;
    if (splashExiting && _checkingGrace) {
      _revealLockScreen();
    }
    if (!splashActive && !_authStartedForCurrentLock) {
      _authStartedForCurrentLock = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(appLockProvider)) {
          unawaited(_authenticate(checkGraceWindow: true));
        }
      });
    }
    _syncFloatLoop();
  }

  @override
  void dispose() {
    _unlockHoldTimer?.cancel();
    _enterCtrl.dispose();
    _floatCtrl.dispose();
    _rippleCtrl.dispose();
    _shakeCtrl.dispose();
    _successCtrl.dispose();
    super.dispose();
  }

  bool get _reducedMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  void _syncFloatLoop() {
    if (!mounted) return;
    if (_checkingGrace || _unlockSucceeded || _reducedMotion) {
      if (_floatCtrl.isAnimating) {
        _floatCtrl.stop();
      }
      return;
    }
    if (!_floatCtrl.isAnimating) {
      _floatCtrl.repeat();
    }
  }

  void _revealLockScreen() {
    if (!mounted) return;
    if (_checkingGrace) {
      setState(() => _checkingGrace = false);
      if (_reducedMotion) {
        _enterCtrl.value = 1.0;
      } else {
        _enterCtrl.forward(from: 0.0);
      }
      _syncFloatLoop();
    }
  }

  void _playTapRipple() {
    if (!mounted || _reducedMotion) return;
    _rippleCtrl.forward(from: 0.0);
  }

  void _playFailureShake() {
    if (!mounted || _reducedMotion) return;
    _shakeCtrl.forward(from: 0.0);
  }

  Future<void> _triggerInteractiveUnlock() async {
    if (_busy || _unlockSucceeded) return;
    HapticFeedback.mediumImpact();
    _playTapRipple();
    await _authenticate(checkGraceWindow: false);
  }

  Future<void> _completeUnlockWithAnimation(AppLockNotifier lock) async {
    if (!mounted) return;
    if (_reducedMotion) {
      setState(() {
        _busy = false;
        _unlockSucceeded = true;
        _result = BiometricResult.success;
      });
      _successCtrl.value = 1.0;
      _syncFloatLoop();
      lock.unlock();
      return;
    }

    setState(() {
      _busy = false;
      _unlockSucceeded = true;
      _result = BiometricResult.success;
    });
    _syncFloatLoop();
    HapticFeedback.lightImpact();
    await _successCtrl.forward(from: 0.0);
    if (!mounted) return;
    final completer = Completer<void>();
    _unlockHoldTimer?.cancel();
    _unlockHoldTimer = Timer(const Duration(milliseconds: 160), () {
      if (!completer.isCompleted) completer.complete();
    });
    await completer.future;
    if (!mounted) return;
    lock.unlock();
  }

  Future<void> _authenticate({required bool checkGraceWindow}) async {
    if (_busy || _unlockSucceeded) return;
    setState(() => _busy = true);
    final vault = ref.read(secureVaultProvider);
    final gate = ref.read(biometricGateProvider);
    final lock = ref.read(appLockProvider.notifier);

    BiometricResult result;
    try {
      final config = await vault.readSecurityConfig();
      final minutes = math.max(1, (config.autoLockTimeoutSec / 60).round());
      if (mounted && _timeoutMinutes != minutes) {
        setState(() => _timeoutMinutes = minutes);
      }
      if (!config.biometricEnabled) {
        lock.unlock();
        return;
      }

      if (checkGraceWindow) {
        int? lastUnlockedAtMs;
        try {
          lastUnlockedAtMs = await vault.readLastUnlockedAtMs();
        } catch (_) {
          lastUnlockedAtMs = null;
        }
        final nowMs = vault.nowMs();
        final timeoutMs = config.autoLockTimeoutSec * 1000;
        final elapsedMs =
            lastUnlockedAtMs == null ? -1 : (nowMs - lastUnlockedAtMs);
        if (lastUnlockedAtMs != null &&
            elapsedMs >= 0 &&
            elapsedMs < timeoutMs) {
          try {
            await vault.writeLastUnlockedAtMs(nowMs);
          } catch (_) {}
          if (!mounted) return;
          lock.unlock();
          return;
        }
        try {
          await vault.clearLastUnlockedAtMs();
        } catch (_) {}
        vault.clearMemoryCache();
        _revealLockScreen();
      } else {
        _revealLockScreen();
      }

      result = await gate.authenticate();
    } catch (_) {
      _revealLockScreen();
      result = BiometricResult.error;
    }

    if (!mounted) return;
    if (result == BiometricResult.success) {
      try {
        await vault.writeLastUnlockedAtMs(vault.nowMs());
      } catch (_) {}
      await _completeUnlockWithAnimation(lock);
      return;
    }

    setState(() {
      _checkingGrace = false;
      _busy = false;
      _result = result;
    });
    _syncFloatLoop();
    if (result == BiometricResult.failed) {
      HapticFeedback.lightImpact();
      _playFailureShake();
    }
  }

  String get _headline {
    final l10n = context.l10n;
    if (_unlockSucceeded) return l10n.lockHeadlineSuccess;
    return switch (_result) {
      BiometricResult.unavailable => l10n.lockHeadlineUnavailable,
      BiometricResult.failed => l10n.lockHeadlineFailed,
      BiometricResult.error => l10n.lockHeadlineError,
      BiometricResult.cancelled || _ => l10n.lockHeadlineDefault,
    };
  }

  String get _message {
    final l10n = context.l10n;
    if (_unlockSucceeded) return l10n.lockMsgSuccess;
    return switch (_result) {
      BiometricResult.unavailable => l10n.lockMsgUnavailable,
      BiometricResult.failed => l10n.lockMsgFailed,
      BiometricResult.cancelled => l10n.lockMsgCancelled,
      BiometricResult.error => l10n.lockMsgError,
      _ => l10n.lockMsgDefault,
    };
  }

  String get _statusLabel {
    final l10n = context.l10n;
    if (_unlockSucceeded) return l10n.lockStatusUnlocked;
    return switch (_result) {
      BiometricResult.unavailable => l10n.lockStatusNone,
      BiometricResult.failed => l10n.lockStatusFailed,
      BiometricResult.error => l10n.lockStatusError,
      BiometricResult.cancelled || _ => l10n.lockStatusLocked,
    };
  }

  Color _statusDotColor(AppPalette p) {
    if (_unlockSucceeded) return p.deadlineSuccessIcon;
    return switch (_result) {
      BiometricResult.failed => p.dangerFg,
      BiometricResult.unavailable || BiometricResult.error => p.warningFg,
      BiometricResult.cancelled || _ =>
        p.isDark ? p.accentBlueFg : p.accentBlue,
    };
  }

  Color _statusTextColor(AppPalette p) {
    if (_unlockSucceeded) return p.deadlineSuccessText;
    return switch (_result) {
      BiometricResult.failed => p.dangerFg,
      BiometricResult.unavailable || BiometricResult.error => p.warningFg,
      BiometricResult.cancelled || _ => p.textOnInput,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Penutup sunyi selama beberapa milidetik pemeriksaan jeda 10 menit agar
    // kembali ke aplikasi sebelum 10 menit terasa instan tanpa kedip layar kunci.
    if (_checkingGrace) {
      return Material(
        color: p.bgCanvas,
        child: const SizedBox.expand(),
      );
    }

    return Material(
      color: p.bgCanvas,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Latar atmosfer pastel ringan (CustomPainter statis, 0 FPS saat diam).
          RepaintBoundary(
            child: IgnorePointer(
              child: CustomPaint(
                key: const ValueKey<String>('auth-lock-backdrop-painter'),
                painter: _LockAtmosphericBackdropPainter(palette: p),
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final height = constraints.maxHeight;
                final compactHeight = height < 620;
                final scale = (width / 390.0).clamp(0.80, 1.16);
                final horizontalPad = (AppSpacing.xl * scale).clamp(18.0, 28.0);
                final crestWidth = (width * 0.88).clamp(220.0, 360.0);
                final crestHeight =
                    (compactHeight ? crestWidth * 0.80 : crestWidth * 0.92)
                        .clamp(192.0, 336.0);
                final baseRadius = math.min(crestWidth, crestHeight) * 0.45;
                final medallionSize = (baseRadius * 0.88).clamp(86.0, 126.0);

                return SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: height),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalPad,
                        compactHeight ? AppSpacing.md : AppSpacing.lg,
                        horizontalPad,
                        AppSpacing.xl,
                      ),
                      child: AnimatedBuilder(
                        animation: _enterCurve,
                        builder: (context, child) {
                          final v = _reducedMotion ? 1.0 : _enterCurve.value;
                          return Opacity(
                            opacity: v.clamp(0.0, 1.0),
                            child: Transform.translate(
                              offset: Offset(0, (1.0 - v) * 14),
                              child: child,
                            ),
                          );
                        },
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Baris atas editorial: wordmark LemonMilk + penanda
                            // status tipografis tipis tanpa kapsul AI-slop.
                            Row(
                              children: [
                                Expanded(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      AppConstants.appName,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: AppTextStyles.homeBrandTitle
                                          .copyWith(
                                        fontSize: (17.5 * scale).clamp(15.0, 20.0),
                                        letterSpacing: 0.7,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Row(
                                  key: const ValueKey<String>(
                                    'auth-lock-status-indicator',
                                  ),
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AnimatedContainer(
                                      duration: _reducedMotion
                                          ? Duration.zero
                                          : const Duration(milliseconds: 240),
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        color: _statusDotColor(p),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _statusLabel,
                                      style: AppTextStyles.caption.copyWith(
                                        fontSize: (12.5 * scale).clamp(11.5, 14.0),
                                        fontWeight: FontWeight.w600,
                                        color: _statusTextColor(p),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),

                            SizedBox(height: compactHeight ? 14 : 24),

                            // Pusat visual: ilustrasi segel akademik besar &
                            // melayang antigravitasi berlawanan arah secara halus.
                            Center(
                              child: AnimatedBuilder(
                                animation: _shakeCtrl,
                                builder: (context, child) {
                                  final t = _shakeCtrl.value;
                                  final dx = _reducedMotion || t == 0.0
                                      ? 0.0
                                      : math.sin(t * math.pi * 4) *
                                          (1.0 - t) *
                                          8.0;
                                  return Transform.translate(
                                    offset: Offset(dx, 0),
                                    child: child,
                                  );
                                },
                                child: Semantics(
                                  button: true,
                                  label: context.l10n.lockTapCrestSemantic,
                                  child: GestureDetector(
                                    key: const ValueKey<String>(
                                      'auth-lock-crest-tap',
                                    ),
                                    behavior: HitTestBehavior.opaque,
                                    onTapDown: (_busy || _unlockSucceeded)
                                        ? null
                                        : (_) => setState(
                                              () => _crestPressed = true,
                                            ),
                                    onTapCancel: () {
                                      if (_crestPressed) {
                                        setState(() => _crestPressed = false);
                                      }
                                    },
                                    onTapUp: (_busy || _unlockSucceeded)
                                        ? null
                                        : (_) {
                                            setState(
                                              () => _crestPressed = false,
                                            );
                                            unawaited(
                                              _triggerInteractiveUnlock(),
                                            );
                                          },
                                    child: AnimatedScale(
                                      scale: _crestPressed ? 0.95 : 1.0,
                                      duration: _reducedMotion
                                          ? Duration.zero
                                          : const Duration(milliseconds: 120),
                                      curve: Curves.easeOutCubic,
                                      child: SizedBox(
                                        width: crestWidth,
                                        height: crestHeight,
                                        child: AnimatedBuilder(
                                          animation: Listenable.merge(
                                            <Listenable>[
                                              _floatCtrl,
                                              _rippleCurve,
                                              _successCurve,
                                            ],
                                          ),
                                          builder: (context, _) {
                                            final floatPhase = _reducedMotion ||
                                                    _unlockSucceeded
                                                ? 0.0
                                                : _floatCtrl.value;
                                            final angle =
                                                floatPhase * math.pi * 2;
                                            final medallionDy = _reducedMotion ||
                                                    _unlockSucceeded
                                                ? 0.0
                                                : math.cos(angle) *
                                                    (baseRadius * 0.068);
                                            final successT = _unlockSucceeded
                                                ? (_reducedMotion
                                                    ? 1.0
                                                    : _successCurve.value)
                                                : 0.0;
                                            final activeAccent = _unlockSucceeded
                                                ? p.deadlineSuccessIcon
                                                : (_result ==
                                                        BiometricResult.failed
                                                    ? p.dangerFg
                                                    : (p.isDark
                                                        ? p.accentBlueFg
                                                        : p.accentBlue));

                                            return CustomPaint(
                                              key: const ValueKey<String>(
                                                'auth-lock-crest-painter',
                                              ),
                                              painter:
                                                  _AcademicVaultCrestPainter(
                                                floatPhase: floatPhase,
                                                rippleProgress:
                                                    _rippleCtrl.isAnimating
                                                        ? _rippleCurve.value
                                                        : 0.0,
                                                successProgress: successT,
                                                accentColor: activeAccent,
                                                palette: p,
                                              ),
                                              child: Center(
                                                child: Transform.translate(
                                                  offset: Offset(0, medallionDy),
                                                  child: _CrestMedallion(
                                                    diameter: medallionSize,
                                                    result: _result,
                                                    successProgress: successT,
                                                  ),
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
                            ),

                            SizedBox(height: compactHeight ? 16 : 28),

                            // Tipografi editorial rata kiri + tombol tinta gelap elegan.
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _headline,
                                  style: AppTextStyles.displayTitle.copyWith(
                                    fontSize: (24.0 * scale).clamp(20.0, 27.0),
                                    height: 1.2,
                                    letterSpacing: -0.4,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _message,
                                  style: AppTextStyles.body.copyWith(
                                    fontSize: (14.0 * scale).clamp(13.0, 15.5),
                                    height: 1.5,
                                    color: p.textOnInput,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    AppSvgIcon(
                                      AppIcons.clock,
                                      size: 14,
                                      color: p.textOnInput,
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        context.l10n.autoLockTimeoutNote(
                                          _timeoutMinutes,
                                        ),
                                        style: AppTextStyles.caption.copyWith(
                                          fontSize:
                                              (12.5 * scale).clamp(11.5, 13.5),
                                          color: p.textOnInput,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 22),
                                _UnlockActionButton(
                                  busy: _busy,
                                  succeeded: _unlockSucceeded,
                                  scale: scale,
                                  reducedMotion: _reducedMotion,
                                  onPressed: _triggerInteractiveUnlock,
                                ),
                                if (_result == BiometricResult.unavailable) ...[
                                  const SizedBox(height: 10),
                                  SizedBox(
                                    width: double.infinity,
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        minimumSize: const Size(0, 44),
                                        foregroundColor: p.textPrimary,
                                      ),
                                      onPressed: () {
                                        unawaited(
                                          ref
                                              .read(secureVaultProvider)
                                              .writeLastUnlockedAtMs(
                                                ref
                                                    .read(secureVaultProvider)
                                                    .nowMs(),
                                              )
                                              .catchError((_) {}),
                                        );
                                        ref
                                            .read(appLockProvider.notifier)
                                            .unlock();
                                      },
                                      child: Text(
                                        context.l10n.continueWithoutLock,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CrestMedallion extends StatelessWidget {
  const _CrestMedallion({
    required this.diameter,
    required this.result,
    required this.successProgress,
  });

  final double diameter;
  final BiometricResult? result;
  final double successProgress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isFailed = result == BiometricResult.failed && successProgress == 0.0;
    final isWarn =
        (result == BiometricResult.unavailable ||
            result == BiometricResult.error) &&
        successProgress == 0.0;

    final baseBorder = isFailed ? p.deadlineBorderUrgent : p.lockCrestRing;
    final baseDiscBg = isFailed
        ? p.dangerBg
        : isWarn
            ? p.warningBg
            : p.lockCrestPlateFill;
    final baseIconColor = isFailed
        ? p.dangerFg
        : isWarn
            ? p.warningFg
            : (p.isDark ? p.accentBlueFg : p.accentBlue);

    final colorT = Curves.easeOutCubic.transform(
      (successProgress / 0.65).clamp(0.0, 1.0),
    );
    final borderColor = Color.lerp(
      baseBorder,
      p.deadlineBorderSuccess,
      colorT,
    )!;
    final discBg = Color.lerp(
      baseDiscBg,
      p.deadlineWashSuccess,
      colorT,
    )!;
    final innerDiameter = diameter * 0.68;
    final iconSize = diameter * 0.34;

    // Fase 1 (0.00 -> 0.30): perisai gembok mengecil & memudar halus.
    final lockOpacity =
        (1.0 - (successProgress / 0.30).clamp(0.0, 1.0)).clamp(0.0, 1.0);
    final lockScale = 1.0 - (1.0 - lockOpacity) * 0.42;

    // Fase 2 (0.24 -> 0.85): centang hijau tergambar mulus di tengah lingkaran.
    final checkProgress =
        ((successProgress - 0.24) / 0.58).clamp(0.0, 1.0);
    final checkScale = checkProgress <= 0.0
        ? 0.84
        : 0.84 + Curves.easeOutBack.transform(checkProgress).clamp(0.0, 1.06) * 0.16;

    return Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        color: p.surfaceCard,
        shape: BoxShape.circle,
        border: Border.all(
          color: borderColor,
          width: p.isDark ? 1.6 : 1.8,
        ),
        boxShadow: p.isDark
            ? <BoxShadow>[
                BoxShadow(
                  color: (successProgress > 0.25
                          ? p.deadlineSuccessIcon
                          : p.accentBlueFg)
                      .withValues(alpha: 0.24),
                  blurRadius: 22,
                  spreadRadius: 1,
                ),
                ...p.cardShadow,
              ]
            : AppShadows.canvasButton,
      ),
      alignment: Alignment.center,
      child: Container(
        width: innerDiameter,
        height: innerDiameter,
        decoration: BoxDecoration(
          color: discBg,
          shape: BoxShape.circle,
          gradient: p.isDark
              ? RadialGradient(
                  center: const Alignment(-0.25, -0.30),
                  radius: 0.95,
                  colors: <Color>[
                    Color.lerp(discBg, Colors.white, 0.14)!,
                    discBg,
                  ],
                )
              : null,
        ),
        alignment: Alignment.center,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (lockOpacity > 0.01)
              Opacity(
                opacity: lockOpacity,
                child: Transform.scale(
                  scale: lockScale,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (p.isDark)
                        Container(
                          width: iconSize * 0.42,
                          height: iconSize * 0.56,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      AppSvgIcon(
                        AppIcons.shieldLock,
                        size: iconSize,
                        color: baseIconColor,
                      ),
                    ],
                  ),
                ),
              ),
            if (checkProgress > 0.0)
              Transform.scale(
                scale: checkScale,
                child: CustomPaint(
                  key: const ValueKey<String>('auth-lock-success-check'),
                  size: Size.square(iconSize * 1.06),
                  painter: _AnimatedCheckmarkPainter(
                    progress: Curves.easeOutCubic.transform(checkProgress),
                    color: p.deadlineSuccessIcon,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Menggambar goresan centang vektor mulus (stroke draw-in) di dalam medali
/// hijau saat verifikasi biometrik berhasil.
class _AnimatedCheckmarkPainter extends CustomPainter {
  const _AnimatedCheckmarkPainter({
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.001) return;
    final p1 = Offset(size.width * 0.18, size.height * 0.54);
    final p2 = Offset(size.width * 0.42, size.height * 0.77);
    final p3 = Offset(size.width * 0.83, size.height * 0.27);

    final fullPath = Path()
      ..moveTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p3.dx, p3.dy);

    final metrics = fullPath.computeMetrics();
    final drawPath = Path();
    for (final metric in metrics) {
      drawPath.addPath(
        metric.extractPath(0.0, metric.length * progress.clamp(0.0, 1.0)),
        Offset.zero,
      );
    }

    canvas.drawPath(
      drawPath,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = (size.width * 0.125).clamp(3.0, 4.4)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _AnimatedCheckmarkPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

class _UnlockActionButton extends StatefulWidget {
  const _UnlockActionButton({
    required this.busy,
    required this.succeeded,
    required this.scale,
    required this.reducedMotion,
    required this.onPressed,
  });

  final bool busy;
  final bool succeeded;
  final double scale;
  final bool reducedMotion;
  final VoidCallback onPressed;

  @override
  State<_UnlockActionButton> createState() => _UnlockActionButtonState();
}

class _UnlockActionButtonState extends State<_UnlockActionButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(AppRadii.card);
    final bgColor = widget.succeeded ? p.successFg : p.inkDark;
    final fgColor = widget.succeeded
        ? (p.isDark ? p.bgCanvas : p.onAccentWhite)
        : (p.isDark ? p.bgCanvas : p.surfaceCard);
    final buttonHeight = (54.0 * widget.scale).clamp(48.0, 58.0);
    final labelSize = (15.0 * widget.scale).clamp(13.5, 16.0);

    return AnimatedScale(
      scale: _pressed ? 0.985 : 1.0,
      duration: widget.reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 110),
      curve: Curves.easeOutCubic,
      child: SizedBox(
        width: double.infinity,
        height: buttonHeight,
        child: AnimatedContainer(
          duration: widget.reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: radius,
            border: Border.all(
              color: fgColor.withValues(alpha: 0.12),
              width: 1,
            ),
            boxShadow: p.isDark ? p.cardShadow : AppShadows.canvasButton,
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTapDown: (widget.busy || widget.succeeded)
                  ? null
                  : (_) => setState(() => _pressed = true),
              onTapCancel: () {
                if (_pressed) setState(() => _pressed = false);
              },
              onTap: (widget.busy || widget.succeeded)
                  ? null
                  : () {
                      if (_pressed) setState(() => _pressed = false);
                      widget.onPressed();
                    },
              borderRadius: radius,
              splashColor: fgColor.withValues(alpha: 0.14),
              highlightColor: fgColor.withValues(alpha: 0.06),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (widget.succeeded) ...[
                      AppSvgIcon(
                        AppIcons.check,
                        size: 19,
                        color: fgColor,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          context.l10n.lockHeadlineSuccess,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.cardTitle.copyWith(
                            fontSize: labelSize,
                            color: fgColor,
                          ),
                        ),
                      ),
                    ] else ...[
                      AppSvgIcon(
                        AppIcons.fingerprint,
                        size: (20.0 * widget.scale).clamp(18.0, 22.0),
                        color: fgColor,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          context.l10n.unlockButton,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.cardTitle.copyWith(
                            fontSize: labelSize,
                            color: fgColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Latar atmosfer pastel ringan yang meluruh alami ke `bgCanvas`, digambar
/// sekali dengan `CustomPainter` sehingga hemat RAM dan 0% beban GPU saat diam.
class _LockAtmosphericBackdropPainter extends CustomPainter {
  const _LockAtmosphericBackdropPainter({required this.palette});

  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final skyAlpha = palette.isDark ? 0.34 : 0.28;

    final skyCenter = Offset(w * 0.14, h * 0.12);
    final skyRadius = w * 0.72;
    canvas.drawCircle(
      skyCenter,
      skyRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            palette.portalWashSky.withValues(alpha: skyAlpha),
            palette.portalWashSky.withValues(alpha: 0.08),
            palette.bgCanvas.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.52, 1.0],
        ).createShader(Rect.fromCircle(center: skyCenter, radius: skyRadius)),
    );

    final periCenter = Offset(w * 0.88, h * 0.22);
    final periRadius = w * 0.64;
    canvas.drawCircle(
      periCenter,
      periRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            palette.portalWashPeriwinkle.withValues(alpha: 0.24),
            palette.bgCanvas.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 1.0],
        ).createShader(Rect.fromCircle(center: periCenter, radius: periRadius)),
    );

    final apricotCenter = Offset(w * 0.80, h * 0.48);
    final apricotRadius = w * 0.50;
    canvas.drawCircle(
      apricotCenter,
      apricotRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            palette.portalWashApricot.withValues(alpha: 0.19),
            palette.bgCanvas.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 1.0],
        ).createShader(
          Rect.fromCircle(center: apricotCenter, radius: apricotRadius),
        ),
    );

    final arc1 = Path()
      ..moveTo(-w * 0.08, h * 0.24)
      ..quadraticBezierTo(w * 0.42, h * 0.06, w * 1.08, h * 0.28);
    canvas.drawPath(
      arc1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = palette.accentBlueFg.withValues(alpha: 0.09),
    );

    final arc2 = Path()
      ..moveTo(-w * 0.05, h * 0.36)
      ..quadraticBezierTo(w * 0.56, h * 0.18, w * 1.08, h * 0.42);
    canvas.drawPath(
      arc2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = palette.accentPurpleFg.withValues(alpha: 0.08),
    );
  }

  @override
  bool shouldRepaint(covariant _LockAtmosphericBackdropPainter oldDelegate) =>
      oldDelegate.palette != palette;
}

/// Ilustrasi vektor segel akademik proporsional hasil kode dengan gerak melayang
/// antigravitasi berlawanan arah:
/// - Lembar biru kiri naik turun mulus (`sin(angle)`).
/// - Kartu jadwal aprikot kanan melayang berlawanan arah (`sin(angle + pi)`).
/// - Medali perisai di tengah melayang silang (`cos(angle)`).
/// - Saat berhasil terbuka, memancarkan halo hijau mulus keluar.
class _AcademicVaultCrestPainter extends CustomPainter {
  const _AcademicVaultCrestPainter({
    required this.floatPhase,
    required this.rippleProgress,
    required this.successProgress,
    required this.accentColor,
    required this.palette,
  });

  final double floatPhase;
  final double rippleProgress;
  final double successProgress;
  final Color accentColor;
  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final center = Offset(cx, cy);
    final baseRadius = math.min(size.width, size.height) * 0.45;
    final angle = floatPhase * math.pi * 2;
    final drift = baseRadius * 0.088;

    final docDy = math.sin(angle) * drift;
    final docDx = math.cos(angle) * (drift * 0.24);
    final docTilt = -0.18 + math.cos(angle) * 0.036;
    final calDy = math.sin(angle + math.pi) * drift;
    final calDx = -math.cos(angle) * (drift * 0.24);
    final calTilt = 0.19 - math.cos(angle) * 0.036;
    final starADy = math.sin(angle + 1.1) * (drift * 0.70);
    final starBDy = math.cos(angle + 2.1) * (drift * 0.70);
    final haloPulse = 0.88 + 0.12 * math.sin(angle);
    final starAScale = 0.82 + 0.26 * math.sin(angle * 2 + 0.4);
    final starBScale = 0.82 + 0.26 * math.cos(angle * 2 + 1.2);
    final isDark = palette.isDark;

    // 1. Halo pastel belakang segel (berdenyut lembut dan menjadi mint hijau saat terbuka).
    final haloPrimary = Color.lerp(
      palette.portalWashSky.withValues(alpha: (isDark ? 0.38 : 0.28) * haloPulse),
      palette.deadlineWashSuccess.withValues(alpha: 0.68),
      successProgress,
    )!;
    final haloSecondary = Color.lerp(
      palette.portalWashPeriwinkle.withValues(alpha: (isDark ? 0.24 : 0.16) * haloPulse),
      palette.deadlineWashMint.withValues(alpha: 0.36),
      successProgress,
    )!;
    canvas.drawCircle(
      center,
      baseRadius * 1.08,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            haloPrimary,
            haloSecondary,
            palette.bgCanvas.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.58, 1.0],
        ).createShader(
          Rect.fromCircle(center: center, radius: baseRadius * 1.08),
        ),
    );

    // 2. Cincin orbital luar putus-putus berputar halus tanpa sambungan putus.
    final outerR = baseRadius * 0.94;
    const dashCount = 40;
    const sweepStep = (math.pi * 2) / dashCount;
    final rotStep = floatPhase * sweepStep;
    final dashPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (baseRadius * 0.012).clamp(1.2, 1.7)
      ..strokeCap = StrokeCap.round
      ..color = Color.lerp(
        palette.lockCrestRingOuter.withValues(alpha: isDark ? 0.92 : 1.0),
        palette.deadlineBorderSuccess,
        successProgress,
      )!;
    final outerRect = Rect.fromCircle(center: center, radius: outerR);
    for (var i = 0; i < dashCount; i++) {
      canvas.drawArc(
        outerRect,
        i * sweepStep + rotStep,
        sweepStep * 0.46,
        false,
        dashPaint,
      );
    }

    // 2b. Partikel satelit mengorbit pada cincin luar tepat di lapisan bawah
    // (z-index lebih rendah dari kartu dokumen kiri maupun kalkulator kanan
    // di mode terang maupun gelap agar melintas di belakang kedua elemen).
    final orbitA = -math.pi * 0.58 + angle;
    final orbitB = math.pi * 0.42 + angle;
    canvas.drawCircle(
      Offset(cx + math.cos(orbitA) * outerR, cy + math.sin(orbitA) * outerR),
      (baseRadius * 0.034).clamp(3.2, 5.0),
      Paint()
        ..color = isDark ? const Color(0xFFA5B4FC) : palette.portalWashPeriwinkle,
    );
    canvas.drawCircle(
      Offset(cx + math.cos(orbitB) * outerR, cy + math.sin(orbitB) * outerR),
      (baseRadius * 0.030).clamp(2.8, 4.6),
      Paint()..color = isDark ? const Color(0xFF56CCF2) : palette.portalWashSky,
    );

    // 3. Cincin tipis bagian dalam + busur akresen halus berotasi perlahan.
    final innerR = baseRadius * 0.72;
    canvas.drawCircle(
      center,
      innerR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (baseRadius * 0.010).clamp(1.0, 1.5)
        ..color = Color.lerp(
          palette.lockCrestRing.withValues(alpha: isDark ? 0.92 : 0.85),
          palette.deadlineSuccessIcon.withValues(alpha: 0.35),
          successProgress,
        )!,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: innerR),
      -angle,
      math.pi * 0.36,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..color = Color.lerp(
          palette.accentBlueFg.withValues(alpha: isDark ? 0.52 : 0.36),
          palette.deadlineSuccessIcon.withValues(alpha: 0.70),
          successProgress,
        )!,
    );

    // 4. Siluet lembar materi biru (kiri atas, melayang berdimensi & hidup).
    final docW = baseRadius * 0.52;
    final docH = baseRadius * 0.64;
    final docRadius = Radius.circular(docW * 0.24);
    canvas.save();
    canvas.translate(
      cx - baseRadius * 0.64 + docDx,
      cy - baseRadius * 0.22 + docDy,
    );
    canvas.rotate(docTilt);
    final docRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: docW, height: docH),
      docRadius,
    );
    canvas.drawRRect(
      docRect.shift(const Offset(0, 5)),
      Paint()
        ..color = (isDark ? Colors.black : palette.portalWashBlueGlow)
            .withValues(alpha: isDark ? 0.34 : 0.12)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawRRect(
      docRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color.lerp(palette.lockCrestPaperFill, Colors.white, isDark ? 0.08 : 0.35)!,
            palette.lockCrestPaperFill,
          ],
        ).createShader(docRect.outerRect),
    );
    canvas.drawRRect(
      docRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = isDark ? const Color(0xFF4B75B8) : palette.portalIconRing,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          -docW * 0.32,
          -docH * 0.32,
          docW * 0.44,
          docH * 0.10,
        ),
        Radius.circular(docH * 0.05),
      ),
      Paint()
        ..color = (isDark ? const Color(0xFF4BA3FF) : palette.portalWashSky)
            .withValues(alpha: 0.92),
    );
    final rulePaint = Paint()
      ..color = isDark ? const Color(0xFF6487BA) : palette.lockCrestRing
      ..strokeWidth = (docH * 0.038).clamp(2.2, 3.4)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(-docW * 0.32, -docH * 0.08),
      Offset(docW * 0.28, -docH * 0.08),
      rulePaint,
    );
    canvas.drawLine(
      Offset(-docW * 0.32, docH * 0.07),
      Offset(docW * 0.20, docH * 0.07),
      rulePaint,
    );
    canvas.drawLine(
      Offset(-docW * 0.32, docH * 0.22),
      Offset(docW * 0.08, docH * 0.22),
      rulePaint,
    );
    canvas.restore();

    // 5. Siluet kartu jadwal aprikot (kanan bawah, melayang berlawanan arah).
    final calW = baseRadius * 0.54;
    final calH = baseRadius * 0.48;
    final calRadius = Radius.circular(calW * 0.23);
    canvas.save();
    canvas.translate(
      cx + baseRadius * 0.64 + calDx,
      cy + baseRadius * 0.22 + calDy,
    );
    canvas.rotate(calTilt);
    final calRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: calW, height: calH),
      calRadius,
    );
    canvas.drawRRect(
      calRect.shift(const Offset(0, 5)),
      Paint()
        ..color = (isDark ? Colors.black : palette.portalWashApricot)
            .withValues(alpha: isDark ? 0.34 : 0.14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawRRect(
      calRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color.lerp(palette.lockCrestApricotFill, const Color(0xFFFFB066), isDark ? 0.10 : 0.22)!,
            palette.lockCrestApricotFill,
          ],
        ).createShader(calRect.outerRect),
    );
    canvas.drawRRect(
      calRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = isDark ? const Color(0xFF9C5E2D) : palette.deadlineBorderWarm,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          -calW * 0.33,
          -calH * 0.30,
          calW * 0.66,
          calH * 0.15,
        ),
        Radius.circular(calH * 0.075),
      ),
      Paint()
        ..color = (isDark ? const Color(0xFFFF9F43) : palette.portalWashApricot)
            .withValues(alpha: 0.94),
    );
    final dotPaint = Paint()
      ..color = isDark ? const Color(0xFFD9873E) : palette.deadlineWashAmber;
    final activeDotPaint = Paint()
      ..color = isDark ? const Color(0xFFFFBE73) : palette.accentOrange;
    final dotR = (calW * 0.055).clamp(2.8, 4.4);
    for (var col = 0; col < 3; col++) {
      final dx = (-0.22 + col * 0.22) * calW;
      canvas.drawCircle(Offset(dx, calH * 0.08), dotR, col == 1 ? activeDotPaint : dotPaint);
      canvas.drawCircle(Offset(dx, calH * 0.27), dotR, dotPaint);
    }
    canvas.restore();

    // 6. Aksen bintang 4 sudut berkilau di area luar kartu.
    _drawFourPointStar(
      canvas,
      Offset(cx + baseRadius * 0.64, cy - baseRadius * 0.60 + starADy),
      (baseRadius * 0.072).clamp(6.0, 10.5) * starAScale,
      (isDark ? const Color(0xFF60A5FA) : palette.portalWashBlueGlow)
          .withValues(alpha: 0.88),
    );
    _drawFourPointStar(
      canvas,
      Offset(cx - baseRadius * 0.66, cy + baseRadius * 0.56 + starBDy),
      (baseRadius * 0.060).clamp(5.0, 9.0) * starBScale,
      (isDark ? const Color(0xFFFFA94D) : palette.portalWashApricot)
          .withValues(alpha: 0.92),
    );

    // 7. Gelombang sentuh sekali jalan saat segel diketuk.
    if (rippleProgress > 0.001 && rippleProgress < 0.999) {
      final rippleR = baseRadius * 0.44 + (baseRadius * 0.60) * rippleProgress;
      final alpha = (1.0 - rippleProgress) * 0.30;
      canvas.drawCircle(
        center,
        rippleR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4 * (1.0 - rippleProgress * 0.5)
          ..color = accentColor.withValues(alpha: alpha),
      );
    }

    // 8. Gelombang hijau lembut saat verifikasi berhasil.
    if (successProgress > 0.001 && successProgress < 0.999) {
      final waveR = baseRadius * 0.46 + (baseRadius * 0.62) * successProgress;
      final alpha = (1.0 - successProgress) * 0.42;
      canvas.drawCircle(
        center,
        waveR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8 * (1.0 - successProgress * 0.45)
          ..color = palette.deadlineSuccessIcon.withValues(alpha: alpha),
      );
    }
  }

  void _drawFourPointStar(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
  ) {
    final path = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx + radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx - radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - radius)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _AcademicVaultCrestPainter oldDelegate) {
    return oldDelegate.floatPhase != floatPhase ||
        oldDelegate.rippleProgress != rippleProgress ||
        oldDelegate.successProgress != successProgress ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.palette != palette;
  }
}
