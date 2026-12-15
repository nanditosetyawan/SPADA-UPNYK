import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/utils/jitter_calculator.dart';

class _FixedRandom implements Random {
  _FixedRandom(this.values);

  final List<double> values;
  int _index = 0;

  @override
  double nextDouble() => values[_index++ % values.length];

  @override
  int nextInt(int max) => 0;

  @override
  bool nextBool() => false;
}

void main() {
  group('JitterCalculator', () {
    test('menghitung rentang 480s +/- 20% (384s hingga 576s) secara deterministik',
        () {
      // 0.0 -> -1.0 (-20%), 0.5 -> 0.0 (0%), 0.999999 -> ~+1.0 (+20%)
      final calc = JitterCalculator(
        random: _FixedRandom([0.0, 0.5, 0.999999]),
      );

      expect(calc.nextDelaySeconds(480), 384);
      expect(calc.nextDelaySeconds(480), 480);
      expect(calc.nextDelaySeconds(480), 576);
    });

    test('menghormati rasio kustom 15% untuk interval polling 45 detik', () {
      final calc = JitterCalculator(random: _FixedRandom([0.0, 0.999999]));
      // 45 - 6.75 = 38.25 -> 38; 45 + 6.75 = 51.75 -> 52
      expect(calc.nextDelaySeconds(45, ratio: 0.15), 38);
      expect(calc.nextDelaySeconds(45, ratio: 0.15), 52);
    });

    test('mempertahankan batas minimum detik pada interval sangat kecil', () {
      final calc = JitterCalculator(random: _FixedRandom([0.0]));
      expect(calc.nextDelaySeconds(1, minSeconds: 1), 1);
      expect(calc.nextDelaySeconds(0, minSeconds: 5), 5);
    });

    test('seluruh sampel acak berada di dalam batas +/- 20%', () {
      final calc = JitterCalculator(random: Random(42));
      for (var i = 0; i < 500; i++) {
        final d = calc.nextDelay(const Duration(seconds: 480));
        expect(d.inSeconds, inInclusiveRange(384, 576));
      }
    });
  });
}

