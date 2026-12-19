import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../constants/app_constants.dart';

/// Jembatan MethodChannel ke MainActivity.kt untuk menyinkronkan preferensi tema
/// gelap secara sinkron ke SharedPreferences & window Android (anti-flash cold start).
class ThemeChannel {
  const ThemeChannel({MethodChannel? channel}) : _channel = channel;

  final MethodChannel? _channel;

  MethodChannel get _resolvedChannel =>
      _channel ?? const MethodChannel(AppConstants.themeChannelName);

  /// Menulis mode gelap ke SharedPreferences native dan memperbarui tampilan
  /// status/navigation bar serta UiModeManager (API 31+).
  Future<bool> setDarkMode(bool isDark) async {
    try {
      await _resolvedChannel.invokeMethod<void>(
        'setThemeMode',
        <String, Object>{'isDark': isDark},
      );
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('ThemeChannel gagal: ${e.code}');
      return false;
    }
  }
}
