import 'dart:math';

import '../../data/models/power_telemetry.dart';

/// Kalkulator estimasi konsumsi daya WebVault berbasis metrik terukur dari
/// kernel Android (`Process`, `TrafficStats`, `BatteryManager`) & Watchdog.
class PowerEstimator {
  PowerEstimator._();

  static const int fallbackCapacityMah = 5000;
  static const double cpuActiveMa = 320.0;
  static const double mobileBurstMah = 0.42;
  static const double wifiBurstMah = 0.045;
  static const double wifiMbMah = 0.001;
  static const double mobileExtraMbMah = 0.003;
  static const double wakeLockFloorMa = 15.0;

  static PowerReport24h buildReport24h({
    required List<PowerHourlyBucket> buckets,
    required List<PowerSnapshot> snapshots,
    PowerSnapshot? liveSnapshot,
    required int nowMs,
  }) {
    final mergedSnaps = <PowerSnapshot>[...snapshots];
    if (liveSnapshot != null &&
        (mergedSnaps.isEmpty ||
            liveSnapshot.recordedAt > mergedSnaps.last.recordedAt)) {
      mergedSnaps.add(liveSnapshot);
    }
    mergedSnaps.sort((a, b) => a.recordedAt.compareTo(b.recordedAt));

    final cutoff24h = nowMs - const Duration(hours: 24).inMilliseconds;
    final windowSnaps =
        mergedSnaps.where((s) => s.recordedAt >= cutoff24h).toList();
    final windowBuckets =
        buckets.where((b) => b.bucketHourMs >= cutoff24h - 3600000).toList();

    var keepAliveReqs = 0;
    var restPollReqs = 0;
    var academicSyncCycles = 0;
    var academicHttpReqs = 0;
    var reauthReqs = 0;
    var reminderEvals = 0;
    var dartWorkCpuMs = 0;
    var appRxBytes = 0;
    var appTxBytes = 0;
    var wifiEvents = 0;
    var mobileEvents = 0;
    var watchdogHeartbeatMs = 0;

    final byHour = <int, PowerHourlyBucket>{};
    for (final b in windowBuckets) {
      keepAliveReqs += b.keepAliveReqs;
      restPollReqs += b.restPollReqs;
      academicSyncCycles += b.academicSyncCycles;
      academicHttpReqs += b.academicHttpReqs;
      reauthReqs += b.reauthReqs;
      reminderEvals += b.reminderEvals;
      dartWorkCpuMs += b.workCpuMs;
      appRxBytes += b.rxBytes;
      appTxBytes += b.txBytes;
      wifiEvents += b.wifiEvents;
      mobileEvents += b.mobileEvents;
      watchdogHeartbeatMs += b.watchdogHeartbeatMs;
      byHour[b.bucketHourMs] = b;
    }

    var kernelDeltaCpuMs = 0;
    var kernelDeltaRxBytes = 0;
    var kernelDeltaTxBytes = 0;
    var observedDischargeMs = 0;
    var deviceDischargePct = 0.0;
    var deviceDischargeUah = 0;

    for (var i = 1; i < windowSnaps.length; i++) {
      final prev = windowSnaps[i - 1];
      final curr = windowSnaps[i];
      final dtMs = curr.recordedAt - prev.recordedAt;
      if (dtMs <= 0) continue;

      final sameBoot = curr.bootElapsedMs >= prev.bootElapsedMs;
      if (sameBoot && curr.procCpuMs >= prev.procCpuMs) {
        kernelDeltaCpuMs += (curr.procCpuMs - prev.procCpuMs);
      } else {
        kernelDeltaCpuMs += max(0, curr.procCpuMs);
      }

      if (sameBoot && curr.uidRxBytes >= prev.uidRxBytes) {
        kernelDeltaRxBytes += (curr.uidRxBytes - prev.uidRxBytes);
      } else {
        kernelDeltaRxBytes += max(0, curr.uidRxBytes);
      }

      if (sameBoot && curr.uidTxBytes >= prev.uidTxBytes) {
        kernelDeltaTxBytes += (curr.uidTxBytes - prev.uidTxBytes);
      } else {
        kernelDeltaTxBytes += max(0, curr.uidTxBytes);
      }

      if (!prev.isCharging && !curr.isCharging) {
        observedDischargeMs += dtMs;
        if (prev.batteryPct > curr.batteryPct &&
            prev.batteryPct >= 0 &&
            curr.batteryPct >= 0) {
          deviceDischargePct += (prev.batteryPct - curr.batteryPct);
        }
        if (prev.chargeCounterUah != null &&
            curr.chargeCounterUah != null &&
            prev.chargeCounterUah! > curr.chargeCounterUah!) {
          deviceDischargeUah += (prev.chargeCounterUah! - curr.chargeCounterUah!);
        }
      }
    }

    // Jika baru ada 1 snapshot awal proses pada periode ini, gunakan procCpuMs saat ini.
    if (windowSnaps.length == 1 && windowSnaps.first.procCpuMs > 0) {
      kernelDeltaCpuMs = windowSnaps.first.procCpuMs;
    }

    final effectiveCpuMs = max(kernelDeltaCpuMs, dartWorkCpuMs);
    final totalTrafficBytes = max(
      appRxBytes + appTxBytes,
      kernelDeltaRxBytes + kernelDeltaTxBytes,
    );
    final totalTrafficMb = totalTrafficBytes / (1024.0 * 1024.0);

    final totalNetTypes = wifiEvents + mobileEvents;
    final mobileRatio = totalNetTypes > 0 ? mobileEvents / totalNetTypes : 0.0;
    final totalBursts =
        keepAliveReqs + restPollReqs + academicSyncCycles + reauthReqs;
    final mobileBursts = totalBursts * mobileRatio;
    final wifiBursts = totalBursts - mobileBursts;

    final cpuMah = (effectiveCpuMs / 3600000.0) * cpuActiveMa;
    final radioMah = (mobileBursts * mobileBurstMah) +
        (wifiBursts * wifiBurstMah) +
        (totalTrafficMb * (wifiMbMah + mobileExtraMbMah * mobileRatio));

    final watchdogActiveHours =
        (watchdogHeartbeatMs / 3600000.0).clamp(0.0, 24.0);
    final ignoringOpt = liveSnapshot?.ignoringBatteryOpt ?? false;
    final wakeLockFloorMah =
        ignoringOpt ? watchdogActiveHours * wakeLockFloorMa : 0.0;

    final totalEstimatedMah = cpuMah + radioMah + wakeLockFloorMah;

    final latestLive = liveSnapshot ??
        (mergedSnaps.isNotEmpty ? mergedSnaps.last : null);
    final capacityMeasured = latestLive?.inferredCapacityMah;
    final capacityMah = capacityMeasured ?? fallbackCapacityMah;
    final estimatedBatteryPct = (totalEstimatedMah / capacityMah) * 100.0;

    var earliestMs = nowMs;
    if (windowSnaps.isNotEmpty) {
      earliestMs = min(earliestMs, windowSnaps.first.recordedAt);
    }
    if (watchdogHeartbeatMs > 0) {
      earliestMs = min(earliestMs, nowMs - watchdogHeartbeatMs);
    }
    final observedHours =
        ((nowMs - earliestMs) / 3600000.0).clamp(0.0, 24.0);

    final double? projected24hMah;
    final double? projected24hPct;
    if (observedHours >= 0.08 && totalEstimatedMah > 0) {
      projected24hMah = (totalEstimatedMah / observedHours) * 24.0;
      projected24hPct = (projected24hMah / capacityMah) * 100.0;
    } else {
      projected24hMah = null;
      projected24hPct = null;
    }

    final currentHourMs = (nowMs ~/ 3600000) * 3600000;
    final hourlySeries = <HourlyPowerPoint>[];
    for (var i = 23; i >= 0; i--) {
      final hMs = currentHourMs - i * 3600000;
      final dt = DateTime.fromMillisecondsSinceEpoch(hMs);
      final label = dt.hour.toString().padLeft(2, '0');
      final b = byHour[hMs];
      if (b == null) {
        hourlySeries.add(
          HourlyPowerPoint(
            hourMs: hMs,
            hourLabel: label,
            networkBursts: 0,
            estimatedMah: 0,
            watchdogMinutes: 0,
          ),
        );
      } else {
        final bNetTotal = b.wifiEvents + b.mobileEvents;
        final bMobRatio = bNetTotal > 0 ? b.mobileEvents / bNetTotal : 0.0;
        final bursts = b.totalNetworkBursts;
        final bMb = (b.rxBytes + b.txBytes) / (1024.0 * 1024.0);
        final bRadio = (bursts * bMobRatio * mobileBurstMah) +
            (bursts * (1.0 - bMobRatio) * wifiBurstMah) +
            (bMb * (wifiMbMah + mobileExtraMbMah * bMobRatio));
        final bCpu = (b.workCpuMs / 3600000.0) * cpuActiveMa;
        final bWdHours = (b.watchdogHeartbeatMs / 3600000.0).clamp(0.0, 1.0);
        final bWake = ignoringOpt ? bWdHours * wakeLockFloorMa : 0.0;
        hourlySeries.add(
          HourlyPowerPoint(
            hourMs: hMs,
            hourLabel: label,
            networkBursts: bursts,
            estimatedMah: bCpu + bRadio + bWake,
            watchdogMinutes: (b.watchdogHeartbeatMs / 60000.0).clamp(0.0, 60.0),
          ),
        );
      }
    }

    final batteryHistory = _buildBatteryHistory(windowSnaps, nowMs: nowMs);

    return PowerReport24h(
      observedHours: observedHours,
      watchdogActiveHours: watchdogActiveHours,
      keepAliveReqs: keepAliveReqs,
      restPollReqs: restPollReqs,
      academicSyncCycles: academicSyncCycles,
      academicHttpReqs: academicHttpReqs,
      reauthReqs: reauthReqs,
      reminderEvals: reminderEvals,
      effectiveCpuMs: effectiveCpuMs,
      kernelDeltaCpuMs: kernelDeltaCpuMs,
      appRxBytes: appRxBytes,
      appTxBytes: appTxBytes,
      kernelDeltaRxBytes: kernelDeltaRxBytes,
      kernelDeltaTxBytes: kernelDeltaTxBytes,
      wifiEvents: wifiEvents,
      mobileEvents: mobileEvents,
      cpuMah: cpuMah,
      radioMah: radioMah,
      wakeLockFloorMah: wakeLockFloorMah,
      totalEstimatedMah: totalEstimatedMah,
      batteryCapacityMah: capacityMah,
      capacityIsMeasured: capacityMeasured != null,
      estimatedBatteryPct: estimatedBatteryPct,
      projected24hMah: projected24hMah,
      projected24hPct: projected24hPct,
      observedDischargeHours: observedDischargeMs / 3600000.0,
      deviceDischargePct: deviceDischargePct,
      deviceDischargeMah: deviceDischargeUah / 1000.0,
      hourlySeries: hourlySeries,
      liveSnapshot: latestLive,
      batteryHistory: batteryHistory,
    );
  }

  /// Menyusun seri titik baterai kronologis dengan resolusi bertingkat dari
  /// paling lama (kiri) ke paling baru (kanan / `Kini`):
  /// - Kiri paling lama (> 10 jam lalu): per **5 jam**
  /// - 5-10 jam lalu: turun ke per **3 jam**
  /// - 2-5 jam lalu: turun ke per **2 jam**
  /// - 1-2 jam lalu: turun ke per **30 menit**
  /// - 30-60 menit lalu: turun ke per **20 menit**
  /// - <= 30 menit terakhir (ujung kanan): per **10 menit**
  /// Transisi status pengisian (colok/cabut >= 5 menit) serta titik awal &
  /// titik terkini tetap terjaga tanpa menyisakan irisan menit kecil di ujung.
  static List<BatteryLevelPoint> _buildBatteryHistory(
    List<PowerSnapshot> windowSnaps, {
    required int nowMs,
  }) {
    final valid = <BatteryLevelPoint>[];
    for (final s in windowSnaps) {
      if (s.batteryPct < 0 || s.batteryPct > 100) continue;
      if (valid.isNotEmpty) {
        final prev = valid.last;
        final sameTime = (s.recordedAt - prev.recordedAt).abs() < 1500;
        if (sameTime &&
            (s.batteryPct - prev.batteryPct).abs() < 0.1 &&
            s.isCharging == prev.isCharging) {
          continue;
        }
      }
      valid.add(
        BatteryLevelPoint(
          recordedAt: s.recordedAt,
          batteryPct: s.batteryPct,
          isCharging: s.isCharging,
          chargeCounterUah: s.chargeCounterUah,
        ),
      );
    }

    if (valid.length <= 2) return valid;

    final refNow = max(nowMs, valid.last.recordedAt);
    const tenHoursMs = 10 * 3600 * 1000;
    const fiveHoursMs = 5 * 3600 * 1000;
    const twoHoursMs = 2 * 3600 * 1000;
    const oneHourMs = 3600 * 1000;
    const thirtyMinMs = 30 * 60 * 1000;

    const step5hMs = 5 * 3600 * 1000;
    const step3hMs = 3 * 3600 * 1000;
    const step2hMs = 2 * 3600 * 1000;
    const step30mMs = 30 * 60 * 1000;
    const step20mMs = 20 * 60 * 1000;
    const step10mMs = 10 * 60 * 1000;
    const minTransitionGapMs = 5 * 60 * 1000;

    final adaptive = <BatteryLevelPoint>[valid.first];
    for (var i = 1; i < valid.length - 1; i++) {
      final curr = valid[i];
      final prevKept = adaptive.last;
      final elapsed = curr.recordedAt - prevKept.recordedAt;

      final isChargingTransition =
          curr.isCharging != prevKept.isCharging && elapsed >= minTransitionGapMs;
      if (isChargingTransition) {
        adaptive.add(curr);
        continue;
      }

      final ageMs = refNow - curr.recordedAt;
      final int minGapMs;
      if (ageMs > tenHoursMs) {
        minGapMs = step5hMs;
      } else if (ageMs > fiveHoursMs) {
        minGapMs = step3hMs;
      } else if (ageMs > twoHoursMs) {
        minGapMs = step2hMs;
      } else if (ageMs > oneHourMs) {
        minGapMs = step30mMs;
      } else if (ageMs > thirtyMinMs) {
        minGapMs = step20mMs;
      } else {
        minGapMs = step10mMs;
      }

      if (elapsed >= minGapMs) {
        adaptive.add(curr);
      }
    }

    final tail = valid.last;
    if (adaptive.length >= 2 &&
        tail.isCharging == adaptive.last.isCharging &&
        (tail.recordedAt - adaptive.last.recordedAt) < step10mMs &&
        (tail.recordedAt - adaptive[adaptive.length - 2].recordedAt) >=
            step10mMs) {
      adaptive[adaptive.length - 1] = tail;
    } else if (tail.recordedAt != adaptive.last.recordedAt ||
        tail.isCharging != adaptive.last.isCharging ||
        (tail.batteryPct - adaptive.last.batteryPct).abs() >= 0.1) {
      adaptive.add(tail);
    }

    const maxPoints = 48;
    if (adaptive.length <= maxPoints) return adaptive;

    final keepIndices = <int>{0, adaptive.length - 1};
    for (var i = 1; i < adaptive.length - 1; i++) {
      if (adaptive[i].isCharging != adaptive[i - 1].isCharging ||
          adaptive[i].isCharging != adaptive[i + 1].isCharging) {
        keepIndices.add(i);
      }
    }

    final remaining = maxPoints - keepIndices.length;
    if (remaining > 0) {
      final step = (adaptive.length - 1) / (remaining + 1);
      for (var k = 1; k <= remaining; k++) {
        keepIndices.add((k * step).round().clamp(1, adaptive.length - 2));
      }
    }

    final sorted = keepIndices.toList()..sort();
    return <BatteryLevelPoint>[
      for (final idx in sorted) adaptive[idx],
    ];
  }
}
