import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/security/biometric_gate.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/screens/auth_lock_screen.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';

class _InMemoryVault extends SecureVaultService {
  _InMemoryVault({
    required int Function() clock,
    this.lastUnlockedAtMs,
  }) : super(clock: clock);

  AppSecurityConfig config = const AppSecurityConfig(
    biometricEnabled: true,
    autoLockTimeoutSec: 600,
  );
  int? lastUnlockedAtMs;
  int clearCacheCalls = 0;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async => config;

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig next) async {
    config = next;
  }

  @override
  Future<int?> readLastUnlockedAtMs() async => lastUnlockedAtMs;

  @override
  Future<void> writeLastUnlockedAtMs(int timestampMs) async {
    lastUnlockedAtMs = timestampMs;
  }

  @override
  Future<void> clearLastUnlockedAtMs() async {
    lastUnlockedAtMs = null;
  }

  @override
  void clearMemoryCache() {
    clearCacheCalls++;
    super.clearMemoryCache();
  }
}

class _FakeBiometricGate extends BiometricGate {
  _FakeBiometricGate(this._results);

  final List<BiometricResult> _results;
  int calls = 0;

  @override
  Future<BiometricResult> authenticate({
    String reason = 'Verifikasi identitas untuk membuka SPADA UPNYK',
  }) async {
    final idx = calls < _results.length ? calls : _results.length - 1;
    calls++;
    return _results[idx];
  }
}

void main() {
  group('Auto-lock 10 menit & AuthLockScreen editorial', () {
    test('migrasi otomatis konfigurasi legacy < 10 menit ke 600 detik', () {
      final legacy = AppSecurityConfig.fromMap(const <String, dynamic>{
        'biometricEnabled': true,
        'autoLockTimeoutSec': 60,
      });
      expect(legacy.autoLockTimeoutSec, 600);

      final explicitUser = AppSecurityConfig.fromMap(const <String, dynamic>{
        'biometricEnabled': true,
        'autoLockTimeoutSec': 300,
        'autoLockTimeoutUserSet': true,
      });
      expect(explicitUser.autoLockTimeoutSec, 300);
    });

    testWidgets(
      'jendela jeda 10 menit: kembali sebelum 10 menit langsung terbuka tanpa prompt, >= 10 menit atau waktu mundur tetap terkunci fail-closed',
      (tester) async {
        var fakeNow = DateTime(2026, 12, 17, 13, 0, 0).millisecondsSinceEpoch;
        final vault = _InMemoryVault(
          clock: () => fakeNow,
          lastUnlockedAtMs: fakeNow - const Duration(minutes: 4).inMilliseconds,
        );
        final gate = _FakeBiometricGate(<BiometricResult>[
          BiometricResult.success,
        ]);

        // 1. Kembali di menit ke-4 (< 10 menit): otomatis terbuka tanpa memanggil sensor biometrik.
        late ProviderContainer container1;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(vault),
              biometricGateProvider.overrideWithValue(gate),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                container1 = ProviderScope.containerOf(context);
                return MaterialApp(
                  theme: AppTheme.light(),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(disableAnimations: true),
                    child: child!,
                  ),
                  home: const AuthLockScreen(),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(gate.calls, 0);
        expect(container1.read(appLockProvider), isFalse);
        expect(vault.lastUnlockedAtMs, fakeNow);

        // 2. Lewat tepat 10 menit (600 detik): wajib tetap terkunci & memanggil biometrik.
        fakeNow += const Duration(minutes: 10).inMilliseconds;
        final gate2 = _FakeBiometricGate(<BiometricResult>[
          BiometricResult.cancelled,
        ]);
        late ProviderContainer container2;
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('scope-expired'),
            overrides: [
              secureVaultProvider.overrideWithValue(vault),
              biometricGateProvider.overrideWithValue(gate2),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                container2 = ProviderScope.containerOf(context);
                return MaterialApp(
                  theme: AppTheme.light(),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(disableAnimations: true),
                    child: child!,
                  ),
                  home: const AuthLockScreen(),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(gate2.calls, 1);
        expect(container2.read(appLockProvider), isTrue);
        expect(vault.lastUnlockedAtMs, isNull);
        expect(vault.clearCacheCalls, greaterThanOrEqualTo(1));

        // 3. Jam perangkat dimundurkan (elapsed < 0): fail-closed, tetap terkunci.
        vault.lastUnlockedAtMs =
            fakeNow + const Duration(minutes: 2).inMilliseconds;
        final gate3 = _FakeBiometricGate(<BiometricResult>[
          BiometricResult.failed,
        ]);
        late ProviderContainer container3;
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('scope-clock-skew'),
            overrides: [
              secureVaultProvider.overrideWithValue(vault),
              biometricGateProvider.overrideWithValue(gate3),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                container3 = ProviderScope.containerOf(context);
                return MaterialApp(
                  theme: AppTheme.light(),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(disableAnimations: true),
                    child: child!,
                  ),
                  home: const AuthLockScreen(),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(gate3.calls, 1);
        expect(container3.read(appLockProvider), isTrue);
        expect(vault.lastUnlockedAtMs, isNull);
      },
    );

    testWidgets(
      'AuthLockScreen membedakan cancelled vs failed, merender ilustrasi besar responsif tanpa overflow di 300x640, dan menampilkan animasi centang hijau saat sukses',
      (tester) async {
        tester.view.physicalSize = const Size(300, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fakeNow = DateTime(2026, 12, 17, 14, 0, 0).millisecondsSinceEpoch;
        final vault = _InMemoryVault(clock: () => fakeNow);
        final gate = _FakeBiometricGate(<BiometricResult>[
          BiometricResult.cancelled,
          BiometricResult.failed,
          BiometricResult.success,
        ]);

        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(vault),
              biometricGateProvider.overrideWithValue(gate),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                return MaterialApp(
                  theme: AppTheme.light(),
                  home: const AuthLockScreen(),
                );
              },
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        // 1. Saat dialog dibatalkan (cancelled): tetap tenang (Terkunci), TIDAK merah gagal.
        expect(container.read(appLockProvider), isTrue);
        expect(find.byKey(const ValueKey<String>('auth-lock-backdrop-painter')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('auth-lock-crest-painter')), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) => w is AppSvgIcon && w.asset == AppIcons.shieldLock,
          ),
          findsOneWidget,
        );
        expect(find.text('Akses SPADA terkunci'), findsOneWidget);
        expect(find.text('Terkunci'), findsOneWidget);
        expect(find.text('Coba lagi'), findsNothing);
        expect(
          find.text(
            'Verifikasi dibatalkan. Ketuk tombol di bawah untuk mencoba lagi.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('perisai atau'), findsNothing);
        expect(tester.takeException(), isNull);

        // 2. Saat sidik jari/sandi benar-benar salah (failed): beralih ke status Gagal.
        await tester.tap(find.text('Buka Kunci'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 420));

        expect(gate.calls, 2);
        expect(container.read(appLockProvider), isTrue);
        expect(find.text('Verifikasi gagal'), findsOneWidget);
        expect(find.text('Gagal'), findsOneWidget);
        expect(
          find.text(
            'Verifikasi tidak cocok. Ketuk tombol di bawah untuk mencoba lagi.',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // 3. Ketuk perisai (masih aktif interaktif) -> sukses -> tampil animasi centang hijau
        //    lalu otomatis membuka kunci setelah animasi selesai.
        await tester.tap(find.byKey(const ValueKey<String>('auth-lock-crest-tap')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 360));

        expect(gate.calls, 3);
        expect(
          find.byKey(const ValueKey<String>('auth-lock-success-check')),
          findsOneWidget,
        );
        expect(find.text('Berhasil dibuka'), findsWidgets);
        expect(find.text('Terbuka'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 220));
        expect(container.read(appLockProvider), isFalse);
        expect(vault.lastUnlockedAtMs, fakeNow);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'merender segel dan orbital dots mulus di mode terang maupun gelap sepanjang rotasi',
      (tester) async {
        final fakeNow = DateTime(2026, 12, 17, 15, 0, 0).millisecondsSinceEpoch;
        for (final isDark in const <bool>[false, true]) {
          final vault = _InMemoryVault(clock: () => fakeNow);
          final gate = _FakeBiometricGate(<BiometricResult>[
            BiometricResult.cancelled,
          ]);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                secureVaultProvider.overrideWithValue(vault),
                biometricGateProvider.overrideWithValue(gate),
              ],
              child: MaterialApp(
                theme: isDark ? AppTheme.dark() : AppTheme.light(),
                home: const AuthLockScreen(),
              ),
            ),
          );

          for (var step = 0; step < 6; step++) {
            await tester.pump(const Duration(milliseconds: 450));
          }
          expect(
            find.byKey(const ValueKey<String>('auth-lock-crest-painter')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
