import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
import '../../data/models/power_telemetry.dart';
import '../providers/app_providers.dart';
import '../providers/service_status_provider.dart';
import '../providers/spada_session_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/battery_history_chart_card.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_skeleton.dart';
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
    final l10n = context.l10n;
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
                    l10n.navServices,
                    style: AppTextStyles.homeBrandTitle.copyWith(
                      color: context.palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.servicesSubtitle,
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
              tooltip: l10n.reloadBatteryTooltip,
              busy: _reloading,
              spinWhenBusy: true,
              onPressed: _handleReload,
            ),
          ],
        ),
        const SizedBox(height: 18),

        SkeletonCascadeSwitcher(
          isLoading: reportAsync.isLoading && !reportAsync.hasValue,
          skeleton: const _ServicesLoadingSkeleton(),
          child: reportAsync.when(
            skipLoadingOnReload: true,
            loading: () => const _ServicesLoadingSkeleton(),
            error: (e, _) => StaggerCascadeItem(
              index: 0,
              child: SoftCard(
                radius: AppRadii.cardRound,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.telemetryUnavailable,
                      style: AppTextStyles.cardTitle.copyWith(
                        color: context.palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.failedReadBattery(e),
                      style: AppTextStyles.caption.copyWith(
                        color: context.palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            data: (report) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 1. Grafik Garis Baterai (Auto-Detek Pengisian + Interaktif 2-Seret)
                StaggerCascadeItem(
                  index: 0,
                  child: BatteryHistoryChartCard(report: report),
                ),
                const SizedBox(height: 14),

                // 2. Card Konsumsi Baterai (Estimasi, Proyeksi, CPU, Radio, WakeLock)
                StaggerCascadeItem(
                  index: 1,
                  child: _BatteryConsumptionCard(
                    report: report,
                    serviceStatus: serviceStatus,
                  ),
                ),
                const SizedBox(height: 14),

                // 3. Card Aktivitas Sinkronisasi & Request (tanpa teks 24 jam)
                StaggerCascadeItem(
                  index: 2,
                  child: _SyncActivityCard(report: report),
                ),
                const SizedBox(height: 18),

                // 4. Tombol Check Perangkat di luar kartu (warna menyatu kanvas + shadow)
                StaggerCascadeItem(
                  index: 3,
                  child: _CheckDeviceCanvasButton(onTap: _openDeviceSpecs),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ServicesLoadingSkeleton extends StatelessWidget {
  const _ServicesLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return const SpadaShimmer(
      key: ValueKey<String>('services-loading-skeleton'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SoftCard(
            radius: AppRadii.cardRound,
            padding: EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    SkeletonBox(width: 148, height: 15, radius: 6),
                    Spacer(),
                    SkeletonBox(width: 68, height: 24, radius: 12, soft: true),
                  ],
                ),
                SizedBox(height: 16),
                SkeletonBox(width: double.infinity, height: 136, radius: 14, soft: true),
              ],
            ),
          ),
          SizedBox(height: 14),
          SoftCard(
            radius: AppRadii.cardRound,
            padding: EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 164, height: 15, radius: 6),
                SizedBox(height: 14),
                SkeletonBox(width: 112, height: 26, radius: 8),
                SizedBox(height: 10),
                SkeletonBox(width: double.infinity, height: 42, radius: 10, soft: true),
              ],
            ),
          ),
          SizedBox(height: 14),
          SoftCard(
            radius: AppRadii.cardRound,
            padding: EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 154, height: 15, radius: 6),
                SizedBox(height: 12),
                SkeletonBox(width: 210, height: 12, radius: 6, soft: true),
              ],
            ),
          ),
        ],
      ),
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
    final l10n = context.l10n;
    final live = report.liveSnapshot;
    final ignoringOpt = live?.ignoringBatteryOpt ?? false;
    final isEco = serviceStatus.engineMode == WatchdogEngineMode.ecoSleep;
    final rating = _ratePower(report, ignoringOpt, p, l10n);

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
                  l10n.estimatedUsageTitle,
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
                  l10n.fromBatteryCapacity(
                    report.estimatedBatteryPct.toStringAsFixed(2),
                    report.batteryCapacityMah,
                  ),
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
                    l10n.projectionLabel,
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
                        ? l10n.waitingSampleHint
                        : l10n.projectionPerDay(
                            report.projected24hMah!.toStringAsFixed(1),
                            report.projected24hPct!.toStringAsFixed(2),
                          ),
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
            label: l10n.cpuActiveLabel,
            detail: l10n.formatDurationCompact(report.effectiveCpuMs),
            mah: report.cpuMah,
            totalMah: report.totalEstimatedMah,
            color: p.accentBlueFg,
          ),
          const SizedBox(height: 12),
          _PowerShareBar(
            label: l10n.networkRadioLabel,
            detail: l10n.networkWakeBytes(
              report.totalNetworkBursts,
              _formatBytes(
                report.bestMeasuredRxBytes + report.bestMeasuredTxBytes,
              ),
            ),
            mah: report.radioMah,
            totalMah: report.totalEstimatedMah,
            color: p.accentPurple,
          ),
          const SizedBox(height: 12),
          _PowerShareBar(
            label: l10n.backgroundWakeLockLabel,
            detail: isEco && report.wakeLockFloorMah == 0
                ? l10n.deepSleepActive
                : (ignoringOpt
                    ? l10n.activeDurationShort(
                        l10n.formatHoursCompact(report.watchdogActiveHours),
                      )
                    : l10n.osRestricted),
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
    AppStrings l10n,
  ) {
    final pct24 = r.projected24hPct ?? r.estimatedBatteryPct;
    if (!ignoringOpt && pct24 < 3.0) {
      return (
        label: l10n.effVeryLow,
        tone: StatusTone.success,
        accent: p.successFg,
      );
    }
    if (pct24 <= 4.0) {
      return (
        label: l10n.effLow,
        tone: StatusTone.success,
        accent: p.successFg,
      );
    }
    if (pct24 <= 9.0) {
      return (
        label: l10n.effModerate,
        tone: StatusTone.warning,
        accent: p.warningFg,
      );
    }
    return (
      label: l10n.effHigh,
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
    final l10n = context.l10n;
    final totalBursts = report.wifiEvents + report.mobileEvents;
    final mobPct = totalBursts > 0
        ? ((report.mobileEvents * 100) / totalBursts).round()
        : 0;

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
                  l10n.syncActivityTitle,
                  style: AppTextStyles.sectionHeading.copyWith(
                    color: p.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _MetricRow(l10n.keepAliveLabel, '${report.keepAliveReqs} ping'),
          _MetricRow(l10n.notifPollLabel, '${report.restPollReqs} poll'),
          _MetricRow(
            l10n.spadaScanLabel,
            l10n.scanCyclesStats(
              report.academicSyncCycles,
              report.academicHttpReqs,
            ),
          ),
          _MetricRow(
            l10n.localRemindersLabel,
            l10n.reminderChecksCount(report.reminderEvals),
          ),
          _MetricRow(l10n.autoReauthLabel, l10n.timesCount(report.reauthReqs)),
          _MetricRow(
            l10n.serviceUptimeLabel,
            l10n.formatHoursCompact(report.watchdogActiveHours),
          ),
          _MetricRow(
            l10n.wifiCellularLabel,
            l10n.wifiMobileSummary(
              report.wifiEvents,
              report.mobileEvents,
              mobPct,
            ),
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
                    context.l10n.checkDeviceBtn,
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
