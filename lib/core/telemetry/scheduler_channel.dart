import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Status Android `JobScheduler` untuk Mode Hening (tanpa Foreground Service).
@immutable
class EcoSchedulerStatus {
  const EcoSchedulerStatus({
    this.scheduled = false,
    this.enabledPref = false,
    this.explicitlyStopped = false,
    this.intervalMinutes = 30,
    this.wifiOnly = false,
    this.lastRunAtMs = 0,
    this.lastDurationMs = 0,
    this.lastResult,
    this.jobRunning = false,
  });

  final bool scheduled;
  final bool enabledPref;
  final bool explicitlyStopped;
  final int intervalMinutes;
  final bool wifiOnly;
  final int lastRunAtMs;
  final int lastDurationMs;
  final String? lastResult;
  final bool jobRunning;

  bool get isActive =>
      !explicitlyStopped && (scheduled || enabledPref || jobRunning);

  factory EcoSchedulerStatus.fromMap(Map<Object?, Object?> map) {
    return EcoSchedulerStatus(
      scheduled: map['scheduled'] as bool? ?? false,
      enabledPref: map['enabledPref'] as bool? ?? false,
      explicitlyStopped: map['explicitlyStopped'] as bool? ?? false,
      intervalMinutes: (map['intervalMinutes'] as num?)?.toInt() ?? 30,
      wifiOnly: map['wifiOnly'] as bool? ?? false,
      lastRunAtMs: (map['lastRunAtMs'] as num?)?.toInt() ?? 0,
      lastDurationMs: (map['lastDurationMs'] as num?)?.toInt() ?? 0,
      lastResult: map['lastResult'] as String?,
      jobRunning: map['jobRunning'] as bool? ?? false,
    );
  }
}

/// Jembatan MethodChannel ke `WebVaultScheduler` (Android `JobScheduler`).
class SchedulerChannel {
  static const MethodChannel _channel = MethodChannel('webvault/scheduler');

  Future<bool> schedulePeriodic({
    int intervalMinutes = 30,
    bool wifiOnly = false,
    bool requireBatteryNotLow = false,
  }) async {
    try {
      final res = await _channel.invokeMethod<bool>(
        'schedulePeriodic',
        <String, Object?>{
          'intervalMinutes': intervalMinutes,
          'wifiOnly': wifiOnly,
          'requireBatteryNotLow': requireBatteryNotLow,
        },
      );
      return res ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> triggerImmediate({bool force = false}) async {
    try {
      final res = await _channel.invokeMethod<bool>(
        'triggerImmediate',
        <String, Object?>{'force': force},
      );
      return res ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> recordNetworkSync({int? timeMs}) async {
    try {
      await _channel.invokeMethod<void>(
        'recordNetworkSync',
        <String, Object?>{
          'timeMs': timeMs ?? DateTime.now().millisecondsSinceEpoch,
        },
      );
    } catch (_) {
      // Abaikan pada environment unit test atau isolate tanpa binding UI.
    }
  }

  Future<void> cancelPeriodic() async {
    try {
      await _channel.invokeMethod<void>('cancelPeriodic');
    } on MissingPluginException {
      // Abaikan pada environment unit test.
    } on PlatformException {
      // Abaikan.
    }
  }

  Future<EcoSchedulerStatus> getStatus() async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>('getStatus');
      if (raw == null) return const EcoSchedulerStatus();
      return EcoSchedulerStatus.fromMap(raw);
    } on MissingPluginException {
      return const EcoSchedulerStatus();
    } on PlatformException {
      return const EcoSchedulerStatus();
    }
  }
}
