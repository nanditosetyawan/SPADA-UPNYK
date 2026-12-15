import 'package:flutter/services.dart';

import '../../data/models/power_telemetry.dart';

/// Kanal native `webvault/power` untuk membaca CPU, trafik UID, memori, dan
/// status baterai perangkat langsung dari OS Android.
class PowerMetricsChannel {
  static const MethodChannel _channel = MethodChannel('webvault/power');

  Future<int?> getAndroidSdkInt() async {
    try {
      return await _channel.invokeMethod<int>('getSdkInt');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<PowerSnapshot?> collectSnapshot() async {
    try {
      final raw =
          await _channel.invokeMapMethod<Object?, Object?>('getSnapshot');
      if (raw == null) return null;
      return PowerSnapshot.fromChannelMap(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
