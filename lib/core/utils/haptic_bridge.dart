import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Jembatan getaran haptik lintas perangkat Android (LRA & ERM, API 26-35+).
/// Menggunakan `VibratorManager`/`Vibrator` native melalui `webvault/haptics`
/// agar tetap bergetar lembut pada seluruh merek HP meski setelan Touch Feedback
/// OEM dimatikan, dengan fallback aman ke `HapticFeedback`.
class HapticBridge {
  HapticBridge._();

  static const MethodChannel _channel = MethodChannel('webvault/haptics');
  static int _lastTickMs = 0;

  /// Hook opsional khusus pengujian otomatis untuk memverifikasi pemicuan haptik.
  @visibleForTesting
  static void Function({required bool strong})? debugOnTick;

  /// Memicu getaran taktil singkat (tik mekanis) dengan pengaman debounce
  /// agar geseran cepat tetap terasa putus-putus halus, bukan dengung panjang.
  static void tick({bool strong = false, int minGapMs = 35}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastTickMs < minGapMs) return;
    _lastTickMs = now;

    final hook = debugOnTick;
    if (hook != null) {
      hook(strong: strong);
      return;
    }

    unawaited(_dispatch(strong: strong));
  }

  static Future<void> _dispatch({required bool strong}) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final ok = await _channel.invokeMethod<bool>(
          'tick',
          <String, Object>{'strong': strong},
        );
        if (ok == true) return;
      } catch (_) {
        // Fallback ke HapticFeedback Flutter bila channel tidak tersedia.
      }
    }
    try {
      if (strong) {
        await HapticFeedback.lightImpact();
      } else {
        await HapticFeedback.selectionClick();
      }
    } catch (_) {}
  }

  @visibleForTesting
  static void resetForTest() {
    _lastTickMs = 0;
    debugOnTick = null;
  }
}
