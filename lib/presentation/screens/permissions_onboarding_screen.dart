import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/theme/app_tokens.dart';
import '../providers/service_status_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';

/// Panduan izin runtime Android (POST_NOTIFICATIONS dan pengecualian
/// optimasi baterai) agar Foreground Service Watchdog tidak dibunuh Doze Mode.
class PermissionsOnboardingScreen extends ConsumerStatefulWidget {
  const PermissionsOnboardingScreen({super.key});

  @override
  ConsumerState<PermissionsOnboardingScreen> createState() =>
      _PermissionsOnboardingScreenState();
}

class _PermissionsOnboardingScreenState
    extends ConsumerState<PermissionsOnboardingScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(ref.read(serviceStatusProvider.notifier).refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(serviceStatusProvider.notifier).refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(serviceStatusProvider);
    final notifier = ref.read(serviceStatusProvider.notifier);

    final p = context.palette;
    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          const SoftSubPageHeader(
            title: 'Izin Sistem',
            subtitle: 'Notifikasi, latar belakang, & alarm',
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.subPageBottomPadding(context),
              ),
              children: [
                _PermissionCard(
                  icon: AppIcons.bellRing,
                  badgeColor: p.accentOrange,
                  title: 'Izin Notifikasi',
                  description:
                      'Kompatibel Android 8 hingga terbaru agar pemberitahuan materi, tugas, dan presensi masuk tepat waktu.',
                  granted: status.notificationGranted,
                  actionLabel: status.notificationGranted
                      ? 'Diizinkan'
                      : 'Minta izin',
                  onAction: status.notificationGranted
                      ? null
                      : () async {
                          final ok = await notifier.requestNotificationPermission(
                            openSettingsIfPermanent: true,
                          );
                          if (!ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: const Text(
                                  'Aktifkan izin notifikasi lewat Pengaturan Aplikasi.',
                                ),
                                action: SnackBarAction(
                                  label: 'Pengaturan',
                                  onPressed: openAppSettings,
                                ),
                              ),
                            );
                          }
                        },
                ),
                const SizedBox(height: 12),
                _PermissionCard(
                  icon: AppIcons.battery,
                  badgeColor: p.accentPurple,
                  title: 'Abaikan Optimasi Baterai',
                  description:
                      'Menjaga layanan latar dan pengingat tidak dihentikan paksa saat layar mati.',
                  granted: status.batteryOptimizationIgnored,
                  actionLabel: status.batteryOptimizationIgnored
                      ? 'Diizinkan'
                      : 'Buka pengecualian',
                  onAction: status.batteryOptimizationIgnored
                      ? null
                      : () async {
                          await notifier.requestIgnoreBatteryOptimization();
                        },
                ),
                const SizedBox(height: 12),
                _PermissionCard(
                  icon: AppIcons.clock,
                  badgeColor: p.accentPink,
                  title: 'Alarm & Pengingat Tepat Waktu',
                  description:
                      'Memastikan pengingat H-5 jam dan jam presensi matkul bunyi tepat menitnya.',
                  granted: status.exactAlarmGranted,
                  actionLabel:
                      status.exactAlarmGranted ? 'Diizinkan' : 'Izinkan alarm',
                  onAction: status.exactAlarmGranted
                      ? null
                      : () async {
                          await notifier.requestExactAlarmPermission();
                        },
                ),
                const SizedBox(height: 12),
                SoftCard(
                  radius: AppRadii.cardRound,
                  child: Row(
                    children: [
                      CategoryBadge(
                        icon: status.isRunning
                            ? AppIcons.checkCircle
                            : AppIcons.shield,
                        color: status.isRunning ? p.accentBlue : p.accentOrange,
                        size: 40,
                        iconSize: 18,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              status.engineMode.label,
                              style: AppTextStyles.cardTitle.copyWith(
                                fontSize: 14,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              status.isRunning
                                  ? 'Pemantauan latar aktif (${status.activeSiteCount} situs).'
                                  : 'Pemantauan latar belum berjalan.',
                              style: AppTextStyles.caption.copyWith(
                                color: p.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: status.isBusy ? null : notifier.toggle,
                        child: Text(status.isRunning ? 'Hentikan' : 'Mulai'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: openAppSettings,
                  icon: const AppSvgIcon(AppIcons.external, size: 18),
                  label: const Text('Buka pengaturan aplikasi sistem'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.icon,
    required this.badgeColor,
    required this.title,
    required this.description,
    required this.granted,
    required this.actionLabel,
    required this.onAction,
  });

  final String icon;
  final Color badgeColor;
  final String title;
  final String description;
  final bool granted;
  final String actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SoftCard(
      radius: AppRadii.cardRound,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CategoryBadge(
                icon: icon,
                color: badgeColor,
                size: 38,
                iconSize: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.cardTitle.copyWith(color: p.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: StatusPill(
                  label: granted ? 'Diizinkan' : 'Belum Aktif',
                  tone: granted ? StatusTone.success : StatusTone.warning,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            description,
            style: AppTextStyles.body.copyWith(color: p.textPrimary),
          ),
          if (onAction != null) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                onPressed: onAction,
                child: Text(actionLabel),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

