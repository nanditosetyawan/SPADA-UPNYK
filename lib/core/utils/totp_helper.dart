import 'package:otp/otp.dart';

/// Penghitung kode TOTP 6 digit berbasis standar RFC 6238 (SHA-1, interval 30s).
abstract final class TotpHelper {
  /// Menghasilkan kode TOTP 6 digit untuk [secret] (Base32).
  /// Mengembalikan null jika secret kosong atau tidak valid.
  static String? generateCode(
    String? secret, {
    int? timeMs,
    int length = 6,
    int interval = 30,
  }) {
    final normalized = normalizeSecret(secret);
    if (normalized == null || !isValidSecret(normalized)) return null;
    try {
      return OTP.generateTOTPCodeString(
        normalized,
        timeMs ?? DateTime.now().millisecondsSinceEpoch,
        length: length,
        interval: interval,
        algorithm: Algorithm.SHA1,
        isGoogle: true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Membersihkan spasi dan mengubah ke huruf besar.
  static String? normalizeSecret(String? secret) {
    if (secret == null) return null;
    final clean = secret.replaceAll(RegExp(r'[\s\-]'), '').toUpperCase();
    return clean.isEmpty ? null : clean;
  }

  /// Validasi dasar format Base32 (alfabet A-Z, 2-7, padding `=` opsional).
  static bool isValidSecret(String? secret) {
    final clean = normalizeSecret(secret);
    if (clean == null || clean.length < 8) return false;
    return RegExp(r'^[A-Z2-7]+=*$').hasMatch(clean);
  }

  /// Sisa detik menuju rotasi kode berikutnya.
  static int secondsRemaining({int? timeMs, int interval = 30}) {
    final sec = (timeMs ?? DateTime.now().millisecondsSinceEpoch) ~/ 1000;
    return interval - (sec % interval);
  }
}

