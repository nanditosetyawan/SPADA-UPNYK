import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/telemetry/chipset_visual_resolver.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/power_telemetry.dart';
import '../providers/app_providers.dart';
import '../providers/service_status_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';

/// Halaman `Spesifikasi Perangkat` (tanpa bottom navbar) menampilkan visual
/// chipset offline terkompres WebP dengan aura cahaya terpusat, nama chipset,
/// rincian perangkat keras, serta status arsitektur aktif.
class DeviceSpecsScreen extends ConsumerStatefulWidget {
  const DeviceSpecsScreen({super.key});

  @override
  ConsumerState<DeviceSpecsScreen> createState() => _DeviceSpecsScreenState();
}

class _DeviceSpecsScreenState extends ConsumerState<DeviceSpecsScreen> {
  bool _testingJob = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(serviceStatusProvider.notifier).refresh());
    });
  }

  Future<void> _triggerEcoJobTest() async {
    if (_testingJob) return;
    setState(() => _testingJob = true);
    try {
      await ref.read(serviceStatusProvider.notifier).triggerEcoSyncNow();
      ref.invalidate(powerReport24hProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.jobTestFinishedSnack),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _testingJob = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final reportAsync = ref.watch(powerReport24hProvider);
    final serviceStatus = ref.watch(serviceStatusProvider);

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: l10n.deviceSpecsTitle,
            subtitle: l10n.deviceSpecsSubtitle,
          ),
          Expanded(
            child: reportAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    l10n.failedLoadSpecs(e),
                    textAlign: TextAlign.center,
                    style: AppTextStyles.body.copyWith(color: p.textPrimary),
                  ),
                ),
              ),
              data: (report) {
                final live = report.liveSnapshot;
                final visual = ChipsetVisualResolver.resolve(live);
                final appleSpec = ChipsetVisualResolver.resolveAppleChip(live);
                final onlineBytes = visual.onlineImageUrl != null
                    ? ref.watch(chipsetOnlineImageProvider(visual)).asData?.value
                    : null;
                final chipsetName = _resolveChipsetTitle(live, appleSpec);

                return RefreshIndicator(
                  onRefresh: () async {
                    await ref.read(serviceStatusProvider.notifier).refresh();
                    ref.invalidate(powerReport24hProvider);
                    await ref.read(powerReport24hProvider.future);
                  },
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      6,
                      AppSpacing.lg,
                      AppSpacing.subPageBottomPadding(context),
                    ),
                    children: [
                      // Hero Chipset Rata Tengah dengan Aura Cahaya Terpusat
                      Center(
                        child: _ChipsetAuraHero(
                          visual: visual,
                          appleSpec: appleSpec,
                          onlineImageBytes: onlineBytes,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          chipsetName,
                          textAlign: TextAlign.center,
                          style: AppTextStyles.sectionHeading.copyWith(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            letterSpacing: -0.2,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),

                      // Card Spesifikasi Utama
                      SoftCard(
                        radius: AppRadii.cardRound,
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _SpecRow(
                              label: l10n.cpuArchLabel,
                              value: _formatCpuArch(live, appleSpec),
                            ),
                            const Divider(height: 20),
                            _SpecRow(
                              label: l10n.deviceModelLabel,
                              value: _formatDeviceModel(live, appleSpec),
                            ),
                            const Divider(height: 20),
                            _SpecRow(
                              label: l10n.deviceRamLabel,
                              value: _formatRam(live?.totalRamMb, appleSpec),
                            ),
                            const Divider(height: 20),
                            _SpecRow(
                              label: l10n.socCodeLabel,
                              value: _formatSocCode(live, appleSpec),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Card Arsitektur Aktif + Tombol Uji
                      _ActiveArchitectureCard(
                        serviceStatus: serviceStatus,
                        testingJob: _testingJob,
                        onTriggerSync:
                            serviceStatus.engineMode == WatchdogEngineMode.ecoSleep
                                ? _triggerEcoJobTest
                                : null,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static String _resolveChipsetTitle(
    PowerSnapshot? live,
    AppleChipSpec? appleSpec,
  ) {
    final raw = live?.chipsetName?.trim();
    if (appleSpec != null) {
      if (raw == null ||
          raw.isEmpty ||
          raw == '-' ||
          raw.toLowerCase() == 'tidak diketahui' ||
          raw.toLowerCase() == 'android soc') {
        return appleSpec.chipName;
      }
    }
    if (raw != null && raw.isNotEmpty && raw != '-') return raw;
    if (appleSpec != null) return appleSpec.chipName;
    return 'Mobile SoC';
  }

  static String _formatDeviceModel(
    PowerSnapshot? live,
    AppleChipSpec? appleSpec,
  ) {
    final raw = live?.deviceModel?.trim();
    final marketing = appleSpec?.marketingModel;
    if (marketing != null && marketing.isNotEmpty) {
      if (raw != null &&
          raw.isNotEmpty &&
          !raw.toLowerCase().contains(marketing.toLowerCase())) {
        return '$marketing ($raw)';
      }
      return marketing;
    }
    if (raw == null || raw.isEmpty) return '-';
    return raw;
  }

  static String _formatCpuArch(
    PowerSnapshot? live,
    AppleChipSpec? appleSpec,
  ) {
    final rawCores = live?.cpuCores;
    final cores = (rawCores != null && rawCores > 0)
        ? rawCores
        : appleSpec?.cpuCores;
    final rawAbi = live?.abi?.trim();
    final abi = (rawAbi != null && rawAbi.isNotEmpty && rawAbi != '-')
        ? rawAbi
        : appleSpec?.abi;
    if (cores == null && (abi == null || abi.isEmpty)) return '-';
    if (cores != null && abi != null && abi.isNotEmpty) {
      return '$cores Core ($abi)';
    }
    if (cores != null) return '$cores Core';
    return abi!;
  }

  static String _formatRam(int? ramMb, AppleChipSpec? appleSpec) {
    final effective =
        (ramMb != null && ramMb > 0) ? ramMb : appleSpec?.defaultRamMb;
    if (effective == null || effective <= 0) return '-';
    final gb = effective / 1024.0;
    return '${gb.toStringAsFixed(1)} GB ($effective MB)';
  }

  static String _formatSocCode(
    PowerSnapshot? live,
    AppleChipSpec? appleSpec,
  ) {
    final model = live?.chipsetModel?.trim();
    final board = live?.boardPlatform?.trim();
    final hasModel = model != null &&
        model.isNotEmpty &&
        model != '-' &&
        model.toLowerCase() != 'unknown';
    final hasBoard = board != null &&
        board.isNotEmpty &&
        board != '-' &&
        board.toLowerCase() != 'unknown';
    if (hasModel && hasBoard && model.toLowerCase() != board.toLowerCase()) {
      return '$model · $board';
    }
    if (hasModel) return model;
    if (hasBoard) return board;
    if (appleSpec != null) return appleSpec.socCode;
    return '-';
  }
}

/// Visual chipset (PNG/WebP transparan resmi online bercache lokal dengan
/// fallback WebP offline atau die vektor Apple Silicon) melayang di pusat aura.
class _ChipsetAuraHero extends StatefulWidget {
  const _ChipsetAuraHero({
    required this.visual,
    this.appleSpec,
    this.onlineImageBytes,
  });

  final ChipsetVisualProfile visual;
  final AppleChipSpec? appleSpec;
  final Uint8List? onlineImageBytes;

  @override
  State<_ChipsetAuraHero> createState() => _ChipsetAuraHeroState();
}

class _ChipsetAuraHeroState extends State<_ChipsetAuraHero>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breathCtrl;

  @override
  void initState() {
    super.initState();
    _breathCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _breathCtrl.stop();
      _breathCtrl.value = 0.5;
    } else if (!_breathCtrl.isAnimating) {
      _breathCtrl.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breathCtrl.dispose();
    super.dispose();
  }

  Widget _buildOfflineFallback(ChipsetVisualProfile visual) {
    final isDark = context.palette.isDark;
    if (visual.familyKey == 'apple') {
      final badge = widget.appleSpec?.shortBadge ?? 'APPLE';
      return Container(
        key: const ValueKey<String>('offline_apple_vector'),
        width: 138,
        height: 138,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              AppColors.textPrimary,
              AppColors.inkDark,
            ],
          ),
          border: Border.all(
            color: AppColors.chipBezelEdge,
            width: 1.4,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: visual.auraHalo.withValues(alpha: isDark ? 0.42 : 0.28),
              blurRadius: isDark ? 36 : 28,
              spreadRadius: isDark ? 3 : 2,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 18,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const AppSvgIcon(
                AppIcons.cpu,
                size: 28,
                color: AppColors.portalWashSky,
              ),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  badge,
                  maxLines: 1,
                  style: const TextStyle(
                    fontFamily: AppTextStyles.brandFontFamily,
                    fontSize: 20,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1.0,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'APPLE SILICON',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.caption.copyWith(
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.1,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodedPx = (138 * dpr).round().clamp(138, 512);
    return Container(
      key: ValueKey<String>('offline_${visual.familyKey}'),
      width: 138,
      height: 138,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: (context.palette.isDark && visual.familyKey == 'apple'
                    ? visual.auraHalo
                    : visual.auraCore)
                .withValues(alpha: context.palette.isDark ? 0.46 : 0.34),
            blurRadius: context.palette.isDark ? 36 : 28,
            spreadRadius: context.palette.isDark ? 3 : 2,
            offset: const Offset(0, 8),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.24),
            blurRadius: 18,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              visual.assetPath,
              width: 138,
              height: 138,
              cacheWidth: decodedPx,
              cacheHeight: decodedPx,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => Container(
                color: AppColors.inkDark,
                alignment: Alignment.center,
                child: const AppSvgIcon(
                  AppIcons.cpu,
                  size: 48,
                  color: Colors.white,
                ),
              ),
            ),
            // Garis spekular halus di pinggir bezel chip.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: AppColors.chipBezelEdge,
                    width: 1.2,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOnlineTransparentChip(
    ChipsetVisualProfile visual,
    Uint8List bytes,
  ) {
    // Aset resmi (MediaTek/Qualcomm/Samsung/Tensor) berlatar transparan murni:
    // tampilkan melayang langsung di pusat aura tanpa bingkai kotak kaku.
    final boxSize = (146.0 * visual.onlineScale).clamp(138.0, 224.0);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodedWidth = (boxSize * dpr).round().clamp(146, 672);
    return SizedBox(
      key: ValueKey<String>('online_${visual.onlineCacheKey}'),
      width: boxSize,
      height: boxSize,
      child: Image.memory(
        bytes,
        cacheWidth: decodedWidth,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _buildOfflineFallback(visual),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visual = widget.visual;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final bytes = widget.onlineImageBytes;
    final chipWidget = (bytes != null && bytes.isNotEmpty)
        ? _buildOnlineTransparentChip(visual, bytes)
        : _buildOfflineFallback(visual);

    final isDark = context.palette.isDark;
    final darkCoreColor =
        visual.familyKey == 'apple' ? visual.auraHalo : visual.auraCore;

    return RepaintBoundary(
      child: SizedBox(
        width: isDark ? 260 : 248,
        height: isDark ? 236 : 228,
        child: AnimatedBuilder(
          animation: _breathCtrl,
          builder: (context, child) {
            final pulse = Curves.easeInOut.transform(_breathCtrl.value);
            final outerScale = 0.96 + (pulse * 0.08);
            final coreAlpha =
                (isDark ? 0.56 : 0.44) + (pulse * (isDark ? 0.16 : 0.14));

            return Stack(
              alignment: Alignment.center,
              children: [
                // Lapisan 1: Aura halo luar lembut memudar sempurna ke kanvas.
                Transform.scale(
                  scale: outerScale,
                  child: Container(
                    width: isDark ? 256 : 240,
                    height: isDark ? 232 : 220,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: <Color>[
                          visual.auraHalo.withValues(alpha: isDark ? 0.42 : 0.30),
                          darkCoreColor.withValues(alpha: isDark ? 0.22 : 0.15),
                          visual.auraHalo.withValues(alpha: 0.0),
                        ],
                        stops: const <double>[0.0, 0.48, 1.0],
                      ),
                    ),
                  ),
                ),

                // Lapisan 2: Inti aura cahaya terfokus tepat di belakang silikon chip.
                Container(
                  width: isDark ? 196 : 184,
                  height: isDark ? 196 : 184,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: <Color>[
                        darkCoreColor.withValues(alpha: coreAlpha),
                        visual.auraHalo.withValues(alpha: isDark ? 0.28 : 0.20),
                        darkCoreColor.withValues(alpha: 0.0),
                      ],
                      stops: const <double>[0.0, 0.55, 1.0],
                    ),
                  ),
                ),

                // Lapisan 3: Gambar chipset resmi (online/cache) atau fallback WebP offline.
                if (child != null) child,
              ],
            );
          },
          child: AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 260),
            child: chipWidget,
          ),
        ),
      ),
    );
  }
}

class _ActiveArchitectureCard extends StatelessWidget {
  const _ActiveArchitectureCard({
    required this.serviceStatus,
    required this.testingJob,
    required this.onTriggerSync,
  });

  final ServiceStatusState serviceStatus;
  final bool testingJob;
  final VoidCallback? onTriggerSync;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final eco = serviceStatus.ecoStatus;
    final lastRunLabel = eco.lastRunAtMs > 0
        ? _formatClockMs(eco.lastRunAtMs)
        : l10n.notRunYet;

    return SoftCard(
      radius: AppRadii.cardRound,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SpecRow(
            label: l10n.activeArchLabel,
            value: l10n.watchdogModeLabel(serviceStatus.engineMode.value),
          ),
          if (serviceStatus.engineMode == WatchdogEngineMode.ecoSleep) ...[
            const Divider(height: 20),
            _SpecRow(
              label: l10n.lastJobSchedulerLabel,
              value:
                  '$lastRunLabel${l10n.durationSecondsBracket(eco.lastDurationMs)}',
            ),
            if (eco.lastResult != null && eco.lastResult!.isNotEmpty) ...[
              const Divider(height: 20),
              _SpecRow(
                label: l10n.lastJobResultLabel,
                value: eco.lastResult!,
              ),
            ],
            if (onTriggerSync != null) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: testingJob ? null : onTriggerSync,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (testingJob) ...[
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                      ] else ...[
                        AppSvgIcon(
                          AppIcons.bolt,
                          size: 16,
                          color: context.palette.textPrimary,
                        ),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          testingJob
                              ? l10n.testingJobLabel
                              : l10n.testJobNowBtn,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  static String _formatClockMs(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}';
  }
}

class _SpecRow extends StatelessWidget {
  const _SpecRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: Text(
            label,
            style: AppTextStyles.bodyMedium.copyWith(color: p.textSecondary),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 6,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: AppTextStyles.bodyMedium.copyWith(
              color: p.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

