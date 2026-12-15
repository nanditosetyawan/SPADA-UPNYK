import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/telemetry/power_estimator.dart';
import 'package:webvault/data/models/power_telemetry.dart';

void main() {
  group('PowerSnapshot & PowerEstimator', () {
    test('currentMaNormalized mengonversi uA dan mA dengan benar', () {
      const snapUa = PowerSnapshot(
        recordedAt: 1000,
        bootElapsedMs: 1000,
        procCpuMs: 10,
        uidRxBytes: 0,
        uidTxBytes: 0,
        batteryPct: 80,
        currentNowUa: -350000,
      );
      expect(snapUa.currentMaNormalized, closeTo(-350.0, 0.01));

      const snapMa = PowerSnapshot(
        recordedAt: 1000,
        bootElapsedMs: 1000,
        procCpuMs: 10,
        uidRxBytes: 0,
        uidTxBytes: 0,
        batteryPct: 80,
        currentNowUa: -280,
      );
      expect(snapMa.currentMaNormalized, closeTo(-280.0, 0.01));
    });

    test('buildReport24h menghitung delta kernel lintas restart, reboot, & baterai non-charger', () {
      final nowMs = DateTime(2026, 12, 13, 18, 0).millisecondsSinceEpoch;
      final h1 = DateTime(2026, 12, 13, 16, 0).millisecondsSinceEpoch;
      final h2 = DateTime(2026, 12, 13, 17, 0).millisecondsSinceEpoch;

      final buckets = <PowerHourlyBucket>[
        PowerHourlyBucket(
          bucketHourMs: h1,
          keepAliveReqs: 4,
          restPollReqs: 30,
          academicSyncCycles: 3,
          academicHttpReqs: 90,
          reminderEvals: 10,
          workCpuMs: 4200,
          rxBytes: 300000,
          txBytes: 45000,
          wifiEvents: 20,
          mobileEvents: 17,
          watchdogHeartbeatMs: 3600000,
        ),
        PowerHourlyBucket(
          bucketHourMs: h2,
          keepAliveReqs: 4,
          restPollReqs: 30,
          academicSyncCycles: 3,
          academicHttpReqs: 90,
          workCpuMs: 3800,
          rxBytes: 250000,
          txBytes: 35000,
          wifiEvents: 0,
          mobileEvents: 37,
          watchdogHeartbeatMs: 3600000,
        ),
      ];

      final snapshots = <PowerSnapshot>[
        PowerSnapshot(
          recordedAt: nowMs - const Duration(hours: 2).inMilliseconds,
          bootElapsedMs: 100000,
          procCpuMs: 5000,
          uidRxBytes: 100000,
          uidTxBytes: 20000,
          batteryPct: 80,
          chargeCounterUah: 4000000,
          isCharging: false,
          ignoringBatteryOpt: true,
        ),
        // Proses sempat restart -> procCpuMs turun ke 4500, boot sama -> UID bytes naik.
        PowerSnapshot(
          recordedAt: nowMs - const Duration(hours: 1).inMilliseconds,
          bootElapsedMs: 100000,
          procCpuMs: 4500,
          uidRxBytes: 500000,
          uidTxBytes: 80000,
          batteryPct: 75,
          chargeCounterUah: 3750000,
          isCharging: false,
          ignoringBatteryOpt: true,
        ),
        // Interval sedang mengisi daya -> tidak dihitung ke penurunan baterai perangkat.
        PowerSnapshot(
          recordedAt: nowMs - const Duration(minutes: 20).inMilliseconds,
          bootElapsedMs: 100000,
          procCpuMs: 12000,
          uidRxBytes: 750000,
          uidTxBytes: 120000,
          batteryPct: 82,
          chargeCounterUah: 4100000,
          isCharging: true,
          ignoringBatteryOpt: true,
        ),
      ];

      final live = PowerSnapshot(
        recordedAt: nowMs,
        bootElapsedMs: 100000,
        procCpuMs: 14000,
        uidRxBytes: 850000,
        uidTxBytes: 140000,
        batteryPct: 81,
        chargeCounterUah: 4050000,
        inferredCapacityMah: 5000,
        isCharging: false,
        ignoringBatteryOpt: true,
      );

      final report = PowerEstimator.buildReport24h(
        buckets: buckets,
        snapshots: snapshots,
        liveSnapshot: live,
        nowMs: nowMs,
      );

      // Kernel CPU delta: 4500 (restart) + (12000 - 4500) + (14000 - 12000) = 14000ms.
      expect(report.kernelDeltaCpuMs, 14000);
      expect(report.effectiveCpuMs, 14000);
      // Kernel traffic delta (boot sama): 850000-100000 = 750000 rx, 140000-20000 = 120000 tx.
      expect(report.kernelDeltaRxBytes, 750000);
      expect(report.kernelDeltaTxBytes, 120000);
      expect(report.bestMeasuredRxBytes, 750000);
      // Penurunan baterai HP hanya diukur saat non-charging (80 -> 75 = 5%, 250 mAh).
      expect(report.deviceDischargePct, closeTo(5.0, 0.01));
      expect(report.deviceDischargeMah, closeTo(250.0, 0.1));
      // WakeLock floor 2 jam * 15 mA = 30 mAh (karena ignoringBatteryOpt = true).
      expect(report.wakeLockFloorMah, closeTo(30.0, 0.01));
      expect(report.radioMah, greaterThan(20.0));
      expect(report.hourlySeries.length, 24);
      expect(report.projected24hMah, isNotNull);
      expect(report.batteryHistory.length, 4);
      expect(report.batteryHistory.first.batteryPct, closeTo(80.0, 0.01));
      expect(report.batteryHistory[2].isCharging, isTrue);
      expect(report.batteryHistory.last.batteryPct, closeTo(81.0, 0.01));
    });

    test('fromChannelMap membaca informasi chipset SoC dan RAM perangkat', () {
      final snap = PowerSnapshot.fromChannelMap(<Object?, Object?>{
        'recordedAt': 10000,
        'bootElapsedMs': 5000,
        'procCpuMs': 250,
        'uidRxBytes': 1024,
        'uidTxBytes': 512,
        'batteryPct': 77.0,
        'chipsetName': 'MediaTek Dimensity 7300 (MT6878)',
        'chipsetManufacturer': 'MediaTek',
        'chipsetModel': 'MT6878',
        'boardPlatform': 'mt6878',
        'deviceModel': 'vivo V2602',
        'cpuCores': 8,
        'abi': 'arm64-v8a',
        'totalRamMb': 8192,
      });

      expect(snap.chipsetName, 'MediaTek Dimensity 7300 (MT6878)');
      expect(snap.chipsetManufacturer, 'MediaTek');
      expect(snap.chipsetModel, 'MT6878');
      expect(snap.cpuCores, 8);
      expect(snap.abi, 'arm64-v8a');
      expect(snap.totalRamMb, 8192);
      expect(snap.deviceModel, 'vivo V2602');
    });

    test('WakeLock floor bernilai 0 mAh bila optimasi baterai OS membatasi layanan', () {
      final nowMs = DateTime(2026, 12, 13, 14, 0).millisecondsSinceEpoch;
      final report = PowerEstimator.buildReport24h(
        buckets: [
          PowerHourlyBucket(
            bucketHourMs: DateTime(2026, 12, 13, 13, 0).millisecondsSinceEpoch,
            keepAliveReqs: 2,
            wifiEvents: 2,
            watchdogHeartbeatMs: 3600000,
          ),
        ],
        snapshots: const <PowerSnapshot>[],
        liveSnapshot: PowerSnapshot(
          recordedAt: nowMs,
          bootElapsedMs: 50000,
          procCpuMs: 500,
          uidRxBytes: 1000,
          uidTxBytes: 500,
          batteryPct: 90,
          ignoringBatteryOpt: false,
        ),
        nowMs: nowMs,
      );

      expect(report.wakeLockFloorMah, 0.0);
      expect(report.hourlySeries.length, 24);
    });

    test('batteryHistory memakai resolusi bertingkat: 5 jam -> 3 jam -> 2 jam -> 30 mnt -> 20 mnt -> 10 mnt', () {
      final nowMs = DateTime(2026, 12, 14, 23, 30).millisecondsSinceEpoch;
      final snaps = <PowerSnapshot>[];

      // 24 jam penuh dengan sampel rapat tiap 2 menit (721 titik mentah).
      for (var minAgo = 24 * 60; minAgo >= 0; minAgo -= 2) {
        snaps.add(
          PowerSnapshot(
            recordedAt: nowMs - minAgo * 60 * 1000,
            bootElapsedMs: 100000,
            procCpuMs: 1000 + (1440 - minAgo),
            uidRxBytes: 1000,
            uidTxBytes: 500,
            batteryPct: (98.0 - (1440 - minAgo) * 0.035).clamp(20.0, 100.0),
            isCharging: false,
          ),
        );
      }

      final report = PowerEstimator.buildReport24h(
        buckets: const <PowerHourlyBucket>[],
        snapshots: snaps,
        liveSnapshot: snaps.last,
        nowMs: nowMs,
      );

      final history = report.batteryHistory;
      expect(history.first.recordedAt, snaps.first.recordedAt);
      expect(history.last.recordedAt, snaps.last.recordedAt);

      // Setiap zona dari paling kiri (lama) ke paling kanan (terbaru) mengikuti bucket:
      // 5 jam (>10j) -> 3 jam (5-10j) -> 2 jam (2-5j) -> 30 mnt (1-2j) -> 20 mnt (30-60m) -> 10 mnt (<=30m).
      for (var i = 1; i < history.length; i++) {
        final gapMin =
            (history[i].recordedAt - history[i - 1].recordedAt) / 60000.0;
        final ageMin = (nowMs - history[i].recordedAt) / 60000.0;
        if (ageMin > 600) {
          expect(gapMin, greaterThanOrEqualTo(300.0 - 0.1));
        } else if (ageMin > 300) {
          expect(gapMin, greaterThanOrEqualTo(180.0 - 0.1));
        } else if (ageMin > 120) {
          expect(gapMin, greaterThanOrEqualTo(120.0 - 0.1));
        } else if (ageMin > 60) {
          expect(gapMin, greaterThanOrEqualTo(30.0 - 0.1));
        } else if (ageMin > 30) {
          expect(gapMin, greaterThanOrEqualTo(20.0 - 0.1));
        } else {
          expect(gapMin, greaterThanOrEqualTo(10.0 - 0.1));
        }
      }

      // Tidak lagi menumpuk rapat: total 24 jam dipadatkan bersih (sekitar 11-16 titik).
      expect(history.length, greaterThanOrEqualTo(10));
      expect(history.length, lessThanOrEqualTo(18));
    });
  });
}

