import 'package:sqflite/sqflite.dart';

import '../../core/database/app_database.dart';
import '../../core/telemetry/power_estimator.dart';
import '../../core/telemetry/power_metrics_channel.dart';
import '../models/power_telemetry.dart';

/// Penyimpan telemetri konsumsi daya per jam & snapshot kernel ke SQLite.
class PowerTelemetryRepository {
  PowerTelemetryRepository(this._database, {int Function()? clock})
      : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final AppDatabase _database;
  final int Function() _clock;
  int? _lastPruneHourMs;

  static const int _retentionMs = 7 * 24 * 3600 * 1000;
  static const int _minSnapshotIntervalMs = 45 * 1000;
  static const int _minChangeIntervalMs = 3 * 1000;

  /// Mencatat satu aktivitas WebVault ke ember jam berjalan (`power_hourly_buckets`).
  Future<void> recordWorkEvent({
    required PowerWorkType type,
    int httpReqs = 0,
    int rxBytes = 0,
    int txBytes = 0,
    int workMs = 0,
    bool onMobileData = false,
    bool countNetworkEvent = true,
    int heartbeatMs = 0,
    String batteryMode = 'saver',
  }) async {
    final nowMs = _clock();
    final hourMs = (nowMs ~/ 3600000) * 3600000;

    final ka = type == PowerWorkType.keepAlive ? 1 : 0;
    final rp = type == PowerWorkType.restPoll ? 1 : 0;
    final ac = type == PowerWorkType.academicSync ? 1 : 0;
    final aHttp = type == PowerWorkType.academicSync ? httpReqs : 0;
    final re = type == PowerWorkType.reauth ? 1 : 0;
    final rem = type == PowerWorkType.reminderEval ? 1 : 0;
    final wifi = (countNetworkEvent && !onMobileData) ? 1 : 0;
    final mob = (countNetworkEvent && onMobileData) ? 1 : 0;

    final db = await _database.database;
    await db.transaction((txn) async {
      final updated = await txn.rawUpdate(
        '''
        UPDATE ${AppDatabase.tablePowerHourlyBuckets}
        SET keep_alive_reqs = keep_alive_reqs + ?,
            rest_poll_reqs = rest_poll_reqs + ?,
            academic_sync_cycles = academic_sync_cycles + ?,
            academic_http_reqs = academic_http_reqs + ?,
            reauth_reqs = reauth_reqs + ?,
            reminder_evals = reminder_evals + ?,
            work_cpu_ms = work_cpu_ms + ?,
            rx_bytes = rx_bytes + ?,
            tx_bytes = tx_bytes + ?,
            wifi_events = wifi_events + ?,
            mobile_events = mobile_events + ?,
            watchdog_heartbeat_ms = watchdog_heartbeat_ms + ?,
            battery_mode = ?
        WHERE bucket_hour_ms = ?
        ''',
        <Object?>[
          ka,
          rp,
          ac,
          aHttp,
          re,
          rem,
          workMs,
          rxBytes,
          txBytes,
          wifi,
          mob,
          heartbeatMs,
          batteryMode,
          hourMs,
        ],
      );

      if (updated == 0) {
        await txn.insert(
          AppDatabase.tablePowerHourlyBuckets,
          <String, Object?>{
            'bucket_hour_ms': hourMs,
            'keep_alive_reqs': ka,
            'rest_poll_reqs': rp,
            'academic_sync_cycles': ac,
            'academic_http_reqs': aHttp,
            'reauth_reqs': re,
            'reminder_evals': rem,
            'work_cpu_ms': workMs,
            'rx_bytes': rxBytes,
            'tx_bytes': txBytes,
            'wifi_events': wifi,
            'mobile_events': mob,
            'watchdog_heartbeat_ms': heartbeatMs,
            'battery_mode': batteryMode,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      if (_lastPruneHourMs != hourMs) {
        _lastPruneHourMs = hourMs;
        await txn.delete(
          AppDatabase.tablePowerHourlyBuckets,
          where: 'bucket_hour_ms < ?',
          whereArgs: [nowMs - _retentionMs],
        );
      }
    });
  }

  /// Menyimpan snapshot kernel & baterai bila jeda minimal tercapai.
  Future<void> recordKernelSnapshot(
    PowerSnapshot snapshot, {
    bool force = false,
  }) async {
    final db = await _database.database;
    if (!force) {
      final latest = await db.query(
        AppDatabase.tablePowerKernelSnapshots,
        columns: const <String>['recorded_at', 'battery_pct', 'is_charging'],
        orderBy: 'recorded_at DESC',
        limit: 1,
      );
      if (latest.isNotEmpty) {
        final prevAt = (latest.first['recorded_at']! as num).toInt();
        final prevPct = (latest.first['battery_pct']! as num).toDouble();
        final prevCharging =
            ((latest.first['is_charging'] as num?)?.toInt() ?? 0) == 1;
        final elapsed = snapshot.recordedAt - prevAt;
        final stateChanged = snapshot.isCharging != prevCharging ||
            (snapshot.batteryPct >= 0 &&
                (snapshot.batteryPct - prevPct).abs() >= 1.0);
        if (stateChanged) {
          if (elapsed < _minChangeIntervalMs) return;
        } else if (elapsed < _minSnapshotIntervalMs) {
          return;
        }
      }
    }

    await db.insert(AppDatabase.tablePowerKernelSnapshots, snapshot.toDbMap());
    await db.delete(
      AppDatabase.tablePowerKernelSnapshots,
      where: 'recorded_at < ?',
      whereArgs: [snapshot.recordedAt - _retentionMs],
    );
  }

  Future<PowerSnapshot?> captureAndSaveSnapshot(
    PowerMetricsChannel channel, {
    bool force = false,
  }) async {
    final snap = await channel.collectSnapshot();
    if (snap != null) {
      try {
        await recordKernelSnapshot(snap, force: force);
      } catch (_) {}
    }
    return snap;
  }

  Future<List<PowerHourlyBucket>> getBuckets24h({int? nowMs}) async {
    final now = nowMs ?? _clock();
    final cutoff = now - const Duration(hours: 25).inMilliseconds;
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tablePowerHourlyBuckets,
      where: 'bucket_hour_ms >= ?',
      whereArgs: [cutoff],
      orderBy: 'bucket_hour_ms ASC',
    );
    return rows.map(PowerHourlyBucket.fromMap).toList(growable: false);
  }

  Future<List<PowerSnapshot>> getSnapshots24h({int? nowMs}) async {
    final now = nowMs ?? _clock();
    final cutoff = now - const Duration(hours: 24).inMilliseconds;
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tablePowerKernelSnapshots,
      where: 'recorded_at >= ?',
      whereArgs: [cutoff],
      orderBy: 'recorded_at ASC',
    );
    return rows.map(PowerSnapshot.fromDbMap).toList(growable: false);
  }

  Future<PowerReport24h> loadReport24h({PowerSnapshot? liveSnapshot}) async {
    final nowMs = _clock();
    final buckets = await getBuckets24h(nowMs: nowMs);
    final snapshots = await getSnapshots24h(nowMs: nowMs);
    return PowerEstimator.buildReport24h(
      buckets: buckets,
      snapshots: snapshots,
      liveSnapshot: liveSnapshot,
      nowMs: nowMs,
    );
  }

  Future<void> resetAll() async {
    final db = await _database.database;
    await db.transaction((txn) async {
      await txn.delete(AppDatabase.tablePowerHourlyBuckets);
      await txn.delete(AppDatabase.tablePowerKernelSnapshots);
    });
  }
}
