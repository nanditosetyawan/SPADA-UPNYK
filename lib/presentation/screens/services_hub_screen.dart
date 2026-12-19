import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/secure_vault_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/power_telemetry.dart';
import '../providers/app_providers.dart';
import '../providers/service_status_provider.dart';
import '../providers/spada_session_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/battery_history_chart_card.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import 'device_specs_screen.dart';

/// Halaman `Menu 3: Layanan` yang langsung menampilkan grafik garis baterai
/// (auto-deteksi pengisian, interaktif 2-seret), estimasi konsumsi daya,
/// aktivitas sinkronisasi, serta tombol `Check Perangkat` di luar kartu.
class ServicesHubScreen extends ConsumerStatefulWidget {
  const ServicesHubScreen({super.key});

  @override
  ConsumerState<ServicesHubScreen> createState() => _ServicesHubScreenState();
}

class _ServicesHubScreenState extends ConsumerState<ServicesHubScreen>
    with WidgetsBindingObserver {
  Timer? _livePollTimer;
  bool _reloading = false;
  late bool _isForeground;

  @override
  void initState() {
    super.initState();
    final initialState = WidgetsBinding.instance.lifecycleState;
    _isForeground =
        initialState == null || initialState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _syncPollingState(ref.read(spadaTabProvider) == 2);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _livePollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final activeNow = state == AppLifecycleState.resumed;
    if (_isForeground != activeNow) {
      _isForeground = activeNow;
      _syncPollingState(ref.read(spadaTabProvider) == 2);
    }
    if (activeNow && mounted && ref.read(spadaTabProvider) == 2) {
      ref.invalidate(powerReport24hProvider);
    }
  }

  void _syncPollingState(bool isActiveTab) {
    if (isActiveTab && _isForeground) {
      _livePollTimer ??= Timer.periodic(const Duration(seconds: 10), (_) {
        if (mounted && _isForeground && ref.read(spadaTabProvider) == 2) {
          ref.invalidate(powerReport24hProvider);
        }
      });
    } else {
      _livePollTimer?.cancel();
      _livePollTimer = null;
    }
  }

  Future<void> _handleReload() async {
    if (_reloading) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    setState(() => _reloading = true);
    final minSpin = Future<void>.delayed(
      reduceMotion
          ? const Duration(milliseconds: 120)
          : const Duration(milliseconds: 650),
    );
    try {
      ref.invalidate(powerReport24hProvider);
      await Future.wait<void>(<Future<void>>[
        ref.read(powerReport24hProvider.future).then((_) {}).catchError((_) {}),
        minSpin,
      ]);
    } finally {
      if (mounted) setState(() => _reloading = false);
    }
  }

  void _openDeviceSpecs() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const DeviceSpecsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(spadaTabProvider, (prev, next) {
      final active = next == 2;
      _syncPollingState(active);
      if (active && prev != 2) {
        ref.invalidate(powerReport24hProvider);
      }
    });

    final reportAsync = ref.watch(powerReport24hProvider);
    final serviceStatus = ref.watch(serviceStatusProvider);

    return SoftBounceRefreshScrollView(
      handoffToHeaderSpinner: true,
      onRefresh: _handleReload,
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        MediaQuery.paddingOf(context).top + 24,
        AppSpacing.lg,
        AppSpacing.navbarClearance(context),
      ),
      children: [
        // Header Layanan + Tombol Reload Berputar di Kanan Atas
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Layanan',
                    style: AppTextStyles.homeBrandTitle.copyWith(
                      color: context.palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Pemantauan baterai & sistem',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: context.palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: 'Muat ulang data baterai',
              busy: _reloading,
              spinWhenBusy: true,
              onPressed: _handleReload,
            ),
          ],
        ),
        const SizedBox(height: 18),

        ...reportAsync.when(
          loading: () => <Widget>[
            SoftCard(
              radius: AppRadii.cardRound,
              padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 14),
                  Text(
                    'Membaca telemetri baterai...',
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: context.palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
          error: (e, _) => <Widget>[
            SoftCard(
              radius: AppRadii.cardRound,
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Telemetri belum tersedia',
                    style: AppTextStyles.cardTitle.copyWith(
                      color: context.palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Gagal membaca metrik baterai: $e',
                    style: AppTextStyles.caption.copyWith(
                      color: context.palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
          data: (report) => <Widget>[
            // 1. Grafik Garis Baterai (Auto-Detek Pengisian + Interaktif 2-Seret)
            BatteryHistoryChartCard(report: report),
            const SizedBox(height: 14),

            // 2. Card Konsumsi Baterai (Estimasi, Proyeksi, CPU, Radio, WakeLock)
            _BatteryConsumptionCard(
              report: report,
              serviceStatus: serviceStatus,
            ),
            const SizedBox(height: 14),

            // 3. Card Aktivitas Sinkronisasi & Request (tanpa teks 24 jam)
            _SyncActivityCard(report: report),
            const SizedBox(height: 18),

            // 4. Tombol Check Perangkat di luar kartu (warna menyatu kanvas + shadow)
            _CheckDeviceCanvasButton(onTap: _openDeviceSpecs),
          ],
        ),
      ],
    );
  }
}

class _BatteryConsumptionCard extends StatelessWidget {
  const _BatteryConsumptionCard({
    required this.report,
    required this.serviceStatus,
  });

  final PowerReport24h report;
  final ServiceStatusState serviceStatus;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final live = report.liveSnapshot;
    final ignoringOpt = live?.ignoringBatteryOpt ?? false;
    final isEco = serviceStatus.engineMode == WatchdogEngineMode.ecoSleep;
    final rating = _ratePower(report, ignoringOpt, p);

    final badgeAccent = !p.isDark
        ? rating.accent
        : switch (rating.tone) {
            StatusTone.success => const Color(0xFF047857),
            StatusTone.warning => p.accentOrange,
            StatusTone.danger => const Color(0xFFBE123C),
            _ => p.accentBlue,
          };

    return SoftCard(
      radius: AppRadii.cardRound,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CategoryBadge(
                icon: AppIcons.battery,
                color: badgeAccent,
                size: 36,
                iconSize: 17,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Estimasi Konsumsi',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.sectionHeading.copyWith(
                    color: p.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              StatusPill(
                label: rating.label,
                tone: rating.tone,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text(
                '~${report.totalEstimatedMah.toStringAsFixed(2)} mAh',
                style: AppTextStyles.chartBigStat.copyWith(
                  fontSize: 26,
                  color: p.accentBlueFg,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '~${report.estimatedBatteryPct.toStringAsFixed(2)}% dari ${report.batteryCapacityMah} mAh',
                  style: AppTextStyles.caption.copyWith(color: p.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.bgCanvas,
              borderRadius: BorderRadius.circular(AppRadii.thumb),
              border: p.cardBorder != Colors.transparent
                  ? Border.all(color: p.cardBorder)
                  : null,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 4,
                  child: Text(
                    'Proyeksi',
                    style: AppTextStyles.caption.copyWith(
                      color: p.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 6,
                  child: Text(
                    report.projected24hMah == null
                        ? 'Menunggu sampel ~5 mnt'
                        : '~${report.projected24hMah!.toStringAsFixed(1)} mAh / hari '
                            '(~${report.projected24hPct!.toStringAsFixed(2)}%)',
                    textAlign: TextAlign.end,
                    style: AppTextStyles.caption.copyWith(
                      color: p.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 24),
          _PowerShareBar(
            label: 'CPU Aktif',
            detail: _formatDurationMs(report.effectiveCpuMs),
            mah: report.cpuMah,
            totalMah: report.totalEstimatedMah,
            color: p.accentBlueFg,
          ),
          const SizedBox(height: 12),
          _PowerShareBar(
            label: 'Radio Jaringan',
            detail:
                '${report.totalNetworkBursts} bangun · ${_formatBytes(report.bestMeasuredRxBytes + report.bestMeasuredTxBytes)}',
            mah: report.radioMah,
            totalMah: report.totalEstimatedMah,
            color: p.accentPurple,
          ),
          const SizedBox(height: 12),
          _PowerShareBar(
            label: 'WakeLock Latar',
            detail: isEco && report.wakeLockFloorMah == 0
                ? 'Deep Sleep aktif'
                : (ignoringOpt
                    ? '${_formatHours(report.watchdogActiveHours)} aktif'
                    : 'Dibatasi OS'),
            mah: report.wakeLockFloorMah,
            totalMah: report.totalEstimatedMah,
            color: p.isDark ? p.warningFg : AppColors.wakeLockBar,
          ),
        ],
      ),
    );
  }

  static ({String label, StatusTone tone, Color accent}) _ratePower(
    PowerReport24h r,
    bool ignoringOpt,
    AppPalette p,
  ) {
    final pct24 = r.projected24hPct ?? r.estimatedBatteryPct;
    if (!ignoringOpt && pct24 < 3.0) {
      return (
        label: 'Sangat Irit',
        tone: StatusTone.success,
        accent: p.successFg,
      );
    }
    if (pct24 <= 4.0) {
      return (
        label: 'Irit',
        tone: StatusTone.success,
        accent: p.successFg,
      );
    }
    if (pct24 <= 9.0) {
      return (
        label: 'Sedang',
        tone: StatusTone.warning,
        accent: p.warningFg,
      );
    }
    return (
      label: 'Tinggi',
      tone: StatusTone.danger,
      accent: p.dangerFg,
    );
  }
}

class _PowerShareBar extends StatelessWidget {
  const _PowerShareBar({
    required this.label,
    required this.detail,
    required this.mah,
    required this.totalMah,
    required this.color,
  });

  final String label;
  final String detail;
  final double mah;
  final double totalMah;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ratio = totalMah > 0 ? (mah / totalMah).clamp(0.0, 1.0) : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.bodyMedium.copyWith(
                  color: p.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '~${mah.toStringAsFixed(2)} mAh',
              style: AppTextStyles.caption.copyWith(
                color: p.textPrimary,
                fontWeight: FontWeight.w700,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          detail,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.caption.copyWith(color: p.textSecondary),
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 6,
            color: color,
            backgroundColor: p.trackEmpty,
          ),
        ),
      ],
    );
  }
}

class _SyncActivityCard extends StatelessWidget {
  const _SyncActivityCard({required this.report});

  final PowerReport24h report;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final totalBursts = report.wifiEvents + report.mobileEvents;
    final mobPct = totalBursts > 0
        ? ((report.mobileEvents * 100) / totalBursts).toStringAsFixed(0)
        : '0';

    return SoftCard(
      radius: AppRadii.cardRound,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CategoryBadge(
                icon: AppIcons.sync,
                color: p.accentSky,
                size: 36,
                iconSize: 17,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Aktivitas Sinkronisasi & Request',
                  style: AppTextStyles.sectionHeading.copyWith(
                    color: p.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _MetricRow('Keep-Alive Sesi', '${report.keepAliveReqs} ping'),
          _MetricRow('Polling Notifikasi', '${report.restPollReqs} poll'),
          _MetricRow(
            'Scan SPADA',
            '${report.academicSyncCycles} siklus (${report.academicHttpReqs} req)',
          ),
          _MetricRow(
            'Pengingat Lokal',
            '${report.reminderEvals} kali cek',
          ),
          _MetricRow('Auto Re-Auth Sesi', '${report.reauthReqs} kali'),
          _MetricRow(
            'Durasi Layanan',
            _formatHours(report.watchdogActiveHours),
          ),
          _MetricRow(
            'Wi-Fi & Seluler',
            '${report.wifiEvents} Wi-Fi · ${report.mobileEvents} Seluler ($mobPct%)',
          ),
        ],
      ),
    );
  }
}

/// Tombol di luar kartu dengan warna menyatu kanvas (`AppColors.surfaceCanvasButton`)
/// dan bayangan lembut (`AppShadows.canvasButton`).
class _CheckDeviceCanvasButton extends StatelessWidget {
  const _CheckDeviceCanvasButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.card),
    );
    return Container(
      decoration: BoxDecoration(
        color: p.surfaceCanvasButton,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(
          color: p.isDark ? p.borderSubtle : AppColors.surfaceCard,
          width: 1.2,
        ),
        boxShadow: p.isDark ? p.cardShadow : AppShadows.canvasButton,
      ),
      child: Material(
        color: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                AppSvgIcon(
                  AppIcons.cpu,
                  size: 20,
                  color: p.textPrimary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Check Perangkat',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.cardTitle.copyWith(
                      color: p.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AppSvgIcon(
                  AppIcons.chevronRight,
                  size: 18,
                  color: p.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: AppTextStyles.caption.copyWith(color: p.textSecondary),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: AppTextStyles.caption.copyWith(
                color: p.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024.0).toStringAsFixed(1)} KB';
  return '${(bytes / (1024.0 * 1024.0)).toStringAsFixed(2)} MB';
}

String _formatDurationMs(int ms) {
  if (ms <= 0) return '0 dtk';
  if (ms < 1000) return '$ms ms';
  final secs = ms / 1000.0;
  if (secs < 60) return '${secs.toStringAsFixed(1)} dtk';
  final mins = (secs / 60).floor();
  final remSec = (secs % 60).round();
  return '${mins}m ${remSec}d';
}

String _formatHours(double hours) {
  if (hours <= 0.0) return '0 mnt';
  if (hours < 1.0) return '${(hours * 60).round()} mnt';
  return '${hours.toStringAsFixed(1)} jam';
}
