import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/security/circuit_breaker.dart';

void main() {
  group('CircuitBreaker', () {
    test('mengizinkan hingga 2 upaya dalam 60 detik lalu membuka sirkuit', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final openedSites = <String>[];
      final breaker = CircuitBreaker(
        clock: () => now,
        onOpen: openedSites.add,
      );

      expect(breaker.stateOf('s1'), CircuitState.closed);
      expect(breaker.canAttempt('s1'), isTrue);
      breaker.recordAttempt('s1');
      expect(breaker.attemptsInWindow('s1'), 1);

      now = now.add(const Duration(seconds: 20));
      expect(breaker.canAttempt('s1'), isTrue);
      breaker.recordAttempt('s1');
      expect(breaker.attemptsInWindow('s1'), 2);

      // Upaya ke-3 pada t+40s melampaui batas -> OPEN.
      now = now.add(const Duration(seconds: 20));
      expect(breaker.canAttempt('s1'), isFalse);
      expect(breaker.stateOf('s1'), CircuitState.open);
      expect(openedSites, ['s1']);

      // Callback onOpen hanya dipanggil sekali per transisi ke OPEN.
      expect(breaker.canAttempt('s1'), isFalse);
      expect(openedSites, ['s1']);
    });

    test('tetap OPEN meski jendela 60 detik berlalu hingga reset manual', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final breaker = CircuitBreaker(clock: () => now);

      expect(breaker.canAttempt('s1'), isTrue);
      breaker.recordAttempt('s1');
      expect(breaker.canAttempt('s1'), isTrue);
      breaker.recordAttempt('s1');
      expect(breaker.canAttempt('s1'), isFalse);
      expect(breaker.stateOf('s1'), CircuitState.open);

      // Maju 10 menit tanpa reset: tetap diblokir.
      now = now.add(const Duration(minutes: 10));
      expect(breaker.canAttempt('s1'), isFalse);
      expect(breaker.stateOf('s1'), CircuitState.open);

      // Reset manual mengembalikan ke CLOSED.
      breaker.reset('s1');
      expect(breaker.stateOf('s1'), CircuitState.closed);
      expect(breaker.attemptsInWindow('s1'), 0);
      expect(breaker.canAttempt('s1'), isTrue);
    });

    test('membuang stempel yang lebih tua dari 60 detik pada jendela geser', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final breaker = CircuitBreaker(clock: () => now);

      breaker.recordAttempt('s1'); // t=0s
      now = now.add(const Duration(seconds: 30));
      breaker.recordAttempt('s1'); // t=30s

      // Pada t=60s (cutoff = t=0s), stempel t=0s tidak lagi > cutoff -> dibuang.
      now = now.add(const Duration(seconds: 30));
      expect(breaker.attemptsInWindow('s1'), 1);
      expect(breaker.canAttempt('s1'), isTrue);
      expect(breaker.stateOf('s1'), CircuitState.closed);
    });

    test('status antar siteId terisolasi', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final breaker = CircuitBreaker(clock: () => now);

      breaker.recordAttempt('s1');
      breaker.recordAttempt('s1');
      expect(breaker.canAttempt('s1'), isFalse);
      expect(breaker.stateOf('s1'), CircuitState.open);

      expect(breaker.stateOf('s2'), CircuitState.closed);
      expect(breaker.canAttempt('s2'), isTrue);

      breaker.reset('s1');
      expect(breaker.stateOf('s1'), CircuitState.closed);
    });
  });
}

