import 'package:flutter/foundation.dart';

/// Jenis aktivitas latar belakang yang dicatat untuk pemantauan daya.
enum PowerWorkType {
  keepAlive,
  restPoll,
  academicSync,
  reauth,
  reminderEval,
}

/// Agregasi aktivitas WebVault per 1 jam kalender di tabel `power_hourly_buckets`.
@immutable
class PowerHourlyBucket {
  const PowerHourlyBucket({
    required this.bucketHourMs,
    this.keepAliveReqs = 0,
    this.restPollReqs = 0,
    this.academicSyncCycles = 0,
    this.academicHttpReqs = 0,
    this.reauthReqs = 0,
    this.reminderEvals = 0,
    this.workCpuMs = 0,
    this.rxBytes = 0,
    this.txBytes = 0,
    this.wifiEvents = 0,
    this.mobileEvents = 0,
    this.watchdogHeartbeatMs = 0,
    this.batteryMode = 'saver',
  });

  final int bucketHourMs;
  final int keepAliveReqs;
  final int restPollReqs;
  final int academicSyncCycles;
  final int academicHttpReqs;
  final int reauthReqs;
  final int reminderEvals;
  final int workCpuMs;
  final int rxBytes;
  final int txBytes;
  final int wifiEvents;
  final int mobileEvents;
  final int watchdogHeartbeatMs;
  final String batteryMode;

  int get totalNetworkBursts =>
      keepAliveReqs + restPollReqs + academicSyncCycles + reauthReqs;

  int get totalHttpRequests =>
      keepAliveReqs + restPollReqs + academicHttpReqs + reauthReqs;

  factory PowerHourlyBucket.fromMap(Map<String, Object?> map) {
    return PowerHourlyBucket(
      bucketHourMs: (map['bucket_hour_ms']! as num).toInt(),
      keepAliveReqs: (map['keep_alive_reqs'] as num?)?.toInt() ?? 0,
      restPollReqs: (map['rest_poll_reqs'] as num?)?.toInt() ?? 0,
      academicSyncCycles: (map['academic_sync_cycles'] as num?)?.toInt() ?? 0,
      academicHttpReqs: (map['academic_http_reqs'] as num?)?.toInt() ?? 0,
      reauthReqs: (map['reauth_reqs'] as num?)?.toInt() ?? 0,
      reminderEvals: (map['reminder_evals'] as num?)?.toInt() ?? 0,
      workCpuMs: (map['work_cpu_ms'] as num?)?.toInt() ?? 0,
      rxBytes: (map['rx_bytes'] as num?)?.toInt() ?? 0,
      txBytes: (map['tx_bytes'] as num?)?.toInt() ?? 0,
      wifiEvents: (map['wifi_events'] as num?)?.toInt() ?? 0,
      mobileEvents: (map['mobile_events'] as num?)?.toInt() ?? 0,
      watchdogHeartbeatMs:
          (map['watchdog_heartbeat_ms'] as num?)?.toInt() ?? 0,
      batteryMode: (map['battery_mode'] as String?) ?? 'saver',
    );
  }
}

/// Snapshot telemetri kernel Android (`Process`, `TrafficStats`, `BatteryManager`).
@immutable
class PowerSnapshot {
  const PowerSnapshot({
    this.id,
    required this.recordedAt,
    required this.bootElapsedMs,
    required this.procCpuMs,
    required this.uidRxBytes,
    required this.uidTxBytes,
    required this.batteryPct,
    this.chargeCounterUah,
    this.currentNowUa,
    this.inferredCapacityMah,
    this.isCharging = false,
    this.temperatureC = 0.0,
    this.voltageMv = 0,
    this.pssKb = 0,
    this.ignoringBatteryOpt = false,
    this.powerSaveMode = false,
    this.deviceIdleMode = false,
    this.standbyBucket,
    this.networkType = 'none',
    this.chipsetName,
    this.chipsetManufacturer,
    this.chipsetModel,
    this.boardPlatform,
    this.deviceModel,
    this.cpuCores,
    this.abi,
    this.totalRamMb,
  });

  final int? id;
  final int recordedAt;
  final int bootElapsedMs;
  final int procCpuMs;
  final int uidRxBytes;
  final int uidTxBytes;
  final double batteryPct;
  final int? chargeCounterUah;
  final int? currentNowUa;
  final int? inferredCapacityMah;
  final bool isCharging;
  final double temperatureC;
  final int voltageMv;
  final int pssKb;
  final bool ignoringBatteryOpt;
  final bool powerSaveMode;
  final bool deviceIdleMode;
  final String? standbyBucket;
  final String networkType;
  final String? chipsetName;
  final String? chipsetManufacturer;
  final String? chipsetModel;
  final String? boardPlatform;
  final String? deviceModel;
  final int? cpuCores;
  final String? abi;
  final int? totalRamMb;

  /// Menormalisasi arus baterai ke mA (Android standar memakai µA, sebagian
  /// kernel lama memakai mA). Nilai positif = mengisi, negatif = menguras.
  double? get currentMaNormalized {
    final raw = currentNowUa;
    if (raw == null || raw == 0) return null;
    if (raw.abs() >= 10000) return raw / 1000.0;
    return raw.toDouble();
  }

  factory PowerSnapshot.fromChannelMap(Map<Object?, Object?> raw) {
    return PowerSnapshot(
      recordedAt: (raw['recordedAt'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      bootElapsedMs: (raw['bootElapsedMs'] as num?)?.toInt() ?? 0,
      procCpuMs: (raw['procCpuMs'] as num?)?.toInt() ?? 0,
      uidRxBytes: (raw['uidRxBytes'] as num?)?.toInt() ?? 0,
      uidTxBytes: (raw['uidTxBytes'] as num?)?.toInt() ?? 0,
      batteryPct: (raw['batteryPct'] as num?)?.toDouble() ?? -1.0,
      chargeCounterUah: (raw['chargeCounterUah'] as num?)?.toInt(),
      currentNowUa: (raw['currentNowUa'] as num?)?.toInt(),
      inferredCapacityMah: (raw['inferredCapacityMah'] as num?)?.toInt(),
      isCharging: raw['isCharging'] as bool? ?? false,
      temperatureC: (raw['temperatureC'] as num?)?.toDouble() ?? 0.0,
      voltageMv: (raw['voltageMv'] as num?)?.toInt() ?? 0,
      pssKb: (raw['pssKb'] as num?)?.toInt() ?? 0,
      ignoringBatteryOpt: raw['ignoringBatteryOpt'] as bool? ?? false,
      powerSaveMode: raw['powerSaveMode'] as bool? ?? false,
      deviceIdleMode: raw['deviceIdleMode'] as bool? ?? false,
      standbyBucket: raw['standbyBucket'] as String?,
      networkType: (raw['networkType'] as String?) ?? 'none',
      chipsetName: raw['chipsetName'] as String?,
      chipsetManufacturer: raw['chipsetManufacturer'] as String?,
      chipsetModel: raw['chipsetModel'] as String?,
      boardPlatform: raw['boardPlatform'] as String?,
      deviceModel: raw['deviceModel'] as String?,
      cpuCores: (raw['cpuCores'] as num?)?.toInt(),
      abi: raw['abi'] as String?,
      totalRamMb: (raw['totalRamMb'] as num?)?.toInt(),
    );
  }

  factory PowerSnapshot.fromDbMap(Map<String, Object?> map) {
    return PowerSnapshot(
      id: (map['id'] as num?)?.toInt(),
      recordedAt: (map['recorded_at']! as num).toInt(),
      bootElapsedMs: (map['boot_elapsed_ms']! as num).toInt(),
      procCpuMs: (map['proc_cpu_ms']! as num).toInt(),
      uidRxBytes: (map['uid_rx_bytes']! as num).toInt(),
      uidTxBytes: (map['uid_tx_bytes']! as num).toInt(),
      batteryPct: (map['battery_pct']! as num).toDouble(),
      chargeCounterUah: (map['charge_counter_uah'] as num?)?.toInt(),
      currentNowUa: (map['current_ua'] as num?)?.toInt(),
      isCharging: ((map['is_charging'] as num?)?.toInt() ?? 0) == 1,
      pssKb: (map['pss_kb'] as num?)?.toInt() ?? 0,
      networkType: (map['network_type'] as String?) ?? 'none',
    );
  }

  Map<String, Object?> toDbMap() => <String, Object?>{
        'recorded_at': recordedAt,
        'boot_elapsed_ms': bootElapsedMs,
        'proc_cpu_ms': procCpuMs,
        'uid_rx_bytes': uidRxBytes,
        'uid_tx_bytes': uidTxBytes,
        'battery_pct': batteryPct,
        'charge_counter_uah': chargeCounterUah,
        'current_ua': currentNowUa,
        'is_charging': isCharging ? 1 : 0,
        'pss_kb': pssKb,
        'network_type': networkType,
      };
}

/// Titik batang grafik per jam untuk tampilan 24 jam.
@immutable
class HourlyPowerPoint {
  const HourlyPowerPoint({
    required this.hourMs,
    required this.hourLabel,
    required this.networkBursts,
    required this.estimatedMah,
    required this.watchdogMinutes,
  });

  final int hourMs;
  final String hourLabel;
  final int networkBursts;
  final double estimatedMah;
  final double watchdogMinutes;
}

/// Titik riwayat persentase & status pengisian baterai untuk grafik garis.
@immutable
class BatteryLevelPoint {
  const BatteryLevelPoint({
    required this.recordedAt,
    required this.batteryPct,
    required this.isCharging,
    this.chargeCounterUah,
  });

  final int recordedAt;
  final double batteryPct;
  final bool isCharging;
  final int? chargeCounterUah;
}

/// Laporan konsumsi daya WebVault berbasis metrik terukur selama jendela <=24 jam.
@immutable
class PowerReport24h {
  const PowerReport24h({
    required this.observedHours,
    required this.watchdogActiveHours,
    required this.keepAliveReqs,
    required this.restPollReqs,
    required this.academicSyncCycles,
    required this.academicHttpReqs,
    required this.reauthReqs,
    required this.reminderEvals,
    required this.effectiveCpuMs,
    required this.kernelDeltaCpuMs,
    required this.appRxBytes,
    required this.appTxBytes,
    required this.kernelDeltaRxBytes,
    required this.kernelDeltaTxBytes,
    required this.wifiEvents,
    required this.mobileEvents,
    required this.cpuMah,
    required this.radioMah,
    required this.wakeLockFloorMah,
    required this.totalEstimatedMah,
    required this.batteryCapacityMah,
    required this.capacityIsMeasured,
    required this.estimatedBatteryPct,
    required this.projected24hMah,
    required this.projected24hPct,
    required this.observedDischargeHours,
    required this.deviceDischargePct,
    required this.deviceDischargeMah,
    required this.hourlySeries,
    required this.liveSnapshot,
    this.batteryHistory = const <BatteryLevelPoint>[],
  });

  final double observedHours;
  final double watchdogActiveHours;
  final int keepAliveReqs;
  final int restPollReqs;
  final int academicSyncCycles;
  final int academicHttpReqs;
  final int reauthReqs;
  final int reminderEvals;
  final int effectiveCpuMs;
  final int kernelDeltaCpuMs;
  final int appRxBytes;
  final int appTxBytes;
  final int kernelDeltaRxBytes;
  final int kernelDeltaTxBytes;
  final int wifiEvents;
  final int mobileEvents;
  final double cpuMah;
  final double radioMah;
  final double wakeLockFloorMah;
  final double totalEstimatedMah;
  final int batteryCapacityMah;
  final bool capacityIsMeasured;
  final double estimatedBatteryPct;
  final double? projected24hMah;
  final double? projected24hPct;
  final double observedDischargeHours;
  final double deviceDischargePct;
  final double deviceDischargeMah;
  final List<HourlyPowerPoint> hourlySeries;
  final PowerSnapshot? liveSnapshot;
  final List<BatteryLevelPoint> batteryHistory;

  int get totalNetworkBursts =>
      keepAliveReqs + restPollReqs + academicSyncCycles + reauthReqs;

  int get totalHttpRequests =>
      keepAliveReqs + restPollReqs + academicHttpReqs + reauthReqs;

  /// Trafik terukur UID lebih lengkap (termasuk WebView/TLS); fallback ke app bytes.
  int get bestMeasuredRxBytes =>
      kernelDeltaRxBytes > appRxBytes ? kernelDeltaRxBytes : appRxBytes;

  int get bestMeasuredTxBytes =>
      kernelDeltaTxBytes > appTxBytes ? kernelDeltaTxBytes : appTxBytes;
}
