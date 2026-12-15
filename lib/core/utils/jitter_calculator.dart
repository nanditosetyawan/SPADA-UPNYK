import 'dart:math';

import '../constants/app_constants.dart';

/// Penghitung interval ping ber-jitter agar trafik latar belakang tidak
/// membentuk pola deterministik.
///
/// Rumus: `interval_aktual = interval_dasar + (r * ratio * interval_dasar)`
/// dengan `r` acak di `[-1.0, 1.0)`.
class JitterCalculator {
  JitterCalculator({Random? random}) : _random = random ?? Random();

  final Random _random;

  /// Mengembalikan jeda dalam detik untuk [baseSeconds] dengan simpangan
  /// maksimum `+/- ratio` (bawaan 20% = `0.2`).
  int nextDelaySeconds(
    int baseSeconds, {
    double ratio = AppConstants.jitterRatio,
    int minSeconds = 1,
  }) {
    if (baseSeconds <= 0) return minSeconds;
    final clampedRatio = ratio.clamp(0.0, 0.95);
    // nextDouble() di [0, 1) -> dipetakan ke [-1, 1).
    final signedUnit = (_random.nextDouble() * 2.0) - 1.0;
    final actual = (baseSeconds + (signedUnit * clampedRatio * baseSeconds)).round();
    return actual < minSeconds ? minSeconds : actual;
  }

  /// Varian bertipe [Duration].
  Duration nextDelay(
    Duration base, {
    double ratio = AppConstants.jitterRatio,
    Duration min = const Duration(seconds: 1),
  }) {
    final sec = nextDelaySeconds(
      base.inSeconds,
      ratio: ratio,
      minSeconds: min.inSeconds < 1 ? 1 : min.inSeconds,
    );
    return Duration(seconds: sec);
  }
}

