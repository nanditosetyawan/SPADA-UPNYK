import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/biometric_gate.dart';
import '../../core/theme/app_tokens.dart';
import '../providers/app_providers.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';

/// Status kunci aplikasi. `true` = terkunci (default saat aplikasi dibuka).
class AppLockNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void lock() => state = true;
  void unlock() => state = false;
}

final appLockProvider = NotifierProvider<AppLockNotifier, bool>(
  AppLockNotifier.new,
);

/// Layar penutup biometrik/kunci layar dengan estetika Soft-UI (`design.md` 8.1).
class AuthLockScreen extends ConsumerStatefulWidget {
  const AuthLockScreen({super.key});

  @override
  ConsumerState<AuthLockScreen> createState() => _AuthLockScreenState();
}

class _AuthLockScreenState extends ConsumerState<AuthLockScreen> {
  bool _busy = false;
  BiometricResult? _result;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _authenticate());
  }

  Future<void> _authenticate() async {
    if (_busy) return;
    setState(() => _busy = true);
    final vault = ref.read(secureVaultProvider);
    final gate = ref.read(biometricGateProvider);
    final lock = ref.read(appLockProvider.notifier);

    BiometricResult result;
    try {
      final config = await vault.readSecurityConfig();
      if (!config.biometricEnabled) {
        lock.unlock();
        return;
      }
      result = await gate.authenticate();
    } catch (_) {
      result = BiometricResult.error;
    }
    if (!mounted) return;
    if (result == BiometricResult.success) {
      lock.unlock();
      return;
    }
    setState(() {
      _busy = false;
      _result = result;
    });
  }

  String get _message => switch (_result) {
        BiometricResult.unavailable =>
          'Perangkat tidak memiliki kunci layar atau biometrik. Atur kunci layar di pengaturan perangkat untuk melindungi data.',
        BiometricResult.failed => 'Verifikasi dibatalkan atau gagal. Ketuk Buka Kunci untuk mencoba lagi.',
        BiometricResult.error => 'Verifikasi biometrik belum dapat dijalankan saat ini.',
        _ => 'Verifikasi sidik jari atau kunci layar untuk membuka akses SPADA UPNYK.',
      };

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.bgCanvas,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: SoftCard(
                elevated: true,
                radius: AppRadii.cardLarge,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 32,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CategoryBadge(
                      icon: AppIcons.lock,
                      color: AppColors.accentBlue,
                      size: 64,
                      iconSize: 28,
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'SPADA UPNYK Terkunci',
                      style: AppTextStyles.sectionHeading,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _message,
                      style: AppTextStyles.body,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    if (_busy)
                      const CircularProgressIndicator()
                    else ...[
                      SizedBox(
                        width: double.infinity,
                        child: PrimaryGradientButton(
                          label: 'Buka Kunci',
                          icon: AppIcons.fingerprint,
                          onPressed: _authenticate,
                        ),
                      ),
                      if (_result == BiometricResult.unavailable) ...[
                        const SizedBox(height: 10),
                        TextButton(
                          onPressed: ref.read(appLockProvider.notifier).unlock,
                          child: const Text('Lanjutkan tanpa kunci'),
                        ),
                      ],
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
