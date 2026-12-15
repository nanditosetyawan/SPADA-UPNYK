import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../constants/app_constants.dart';

/// Jembatan MethodChannel ke MainActivity.kt untuk mengatur FLAG_SECURE.
class ScreenSecurityChannel {
  ScreenSecurityChannel({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(AppConstants.secureChannelName);

  final MethodChannel _channel;

  /// Mengaktifkan FLAG_SECURE (blokir screenshot dan rekam layar).
  Future<bool> enable() => _set(true);

  /// Menonaktifkan FLAG_SECURE.
  Future<bool> disable() => _set(false);

  /// Mengembalikan FLAG_SECURE sesuai konfigurasi global aplikasi.
  Future<bool> restore({required bool globalFlagSecure}) =>
      _set(globalFlagSecure);

  Future<bool> _set(bool enable) async {
    try {
      await _channel.invokeMethod<void>('setSecure', <String, Object>{
        'enable': enable,
      });
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('ScreenSecurityChannel gagal: ${e.code}');
      return false;
    }
  }
}
