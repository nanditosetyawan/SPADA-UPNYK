import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../l10n/app_strings.dart';

/// Hasil upaya autentikasi.
/// - [cancelled]: pengguna menutup/membatalkan dialog sistem tanpa gagal sandi.
/// - [failed]: sidik jari/kunci tidak cocok atau terkunci sementara (lockout).
enum BiometricResult { success, cancelled, failed, unavailable, error }

/// Gerbang autentikasi biometrik dengan fallback PIN/pola/sandi layar OS.
class BiometricGate {
  BiometricGate({LocalAuthentication? auth})
      : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  /// True jika perangkat punya biometrik atau kunci layar yang bisa dipakai.
  Future<bool> isAvailable() async {
    try {
      return await _auth.isDeviceSupported();
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Meminta autentikasi biometrik (Sidik Jari / Face Unlock / Face ID)
  /// dengan fallback kunci layar OS (`biometricOnly: false`).
  /// `sensitiveTransaction: false` membuat Face Unlock langsung terbuka tanpa
  /// langkah tombol "Konfirmasi" tambahan setelah wajah dikenali.
  Future<BiometricResult> authenticate({
    String reason = '',
  }) async {
    try {
      if (!await _auth.isDeviceSupported()) {
        return BiometricResult.unavailable;
      }
      final resolvedReason = reason.trim().isEmpty
          ? AppStrings.current.biometricPromptReason
          : reason;
      final ok = await _auth.authenticate(
        localizedReason: resolvedReason,
        biometricOnly: false,
        sensitiveTransaction: false,
        persistAcrossBackgrounding: true,
      );
      return ok ? BiometricResult.success : BiometricResult.failed;
    } on PlatformException {
      return BiometricResult.error;
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.noBiometricHardware:
        case LocalAuthExceptionCode.noBiometricsEnrolled:
        case LocalAuthExceptionCode.noCredentialsSet:
        case LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable:
          return BiometricResult.unavailable;
        case LocalAuthExceptionCode.userCanceled:
        case LocalAuthExceptionCode.systemCanceled:
        case LocalAuthExceptionCode.timeout:
        case LocalAuthExceptionCode.authInProgress:
        case LocalAuthExceptionCode.userRequestedFallback:
          return BiometricResult.cancelled;
        case LocalAuthExceptionCode.temporaryLockout:
        case LocalAuthExceptionCode.biometricLockout:
          return BiometricResult.failed;
        default:
          return BiometricResult.error;
      }
    } catch (_) {
      return BiometricResult.error;
    }
  }

  Future<void> cancel() async {
    try {
      await _auth.stopAuthentication();
    } on PlatformException {
      // Diabaikan: tidak ada autentikasi yang berjalan.
    }
  }
}
