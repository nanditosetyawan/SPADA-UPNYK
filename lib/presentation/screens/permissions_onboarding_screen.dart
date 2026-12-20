import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/l10n/app_strings.dart';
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
    final l10n = context.l10n;
    final status = ref.watch(serviceStatusProvider);
    final notifier = ref.read(serviceStatusProvider.notifier);

    final p = context.palette;
    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: l10n.systemPermissionsRowTitle,
            subtitle: l10n.permissionsSubtitle,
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
                  title: l10n.permNotifTitle,
                  description: l10n.permNotifDesc,
                  granted: status.notificationGranted,
                  actionLabel: status.notificationGranted
                      ? l10n.permAllowed
                      : l10n.permRequestBtn,
                  onAction: status.notificationGranted
                      ? null
                      : () async {
                          final ok = await notifier.requestNotificationPermission(
                            openSettingsIfPermanent: true,
                          );
                          if (!ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  context.l10n.permEnableFromSettings,
                                ),
                                action: SnackBarAction(
                                  label: context.l10n.openSettings,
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
                  title: l10n.permBatteryTitle,
                  description: l10n.permBatteryDesc,
                  granted: status.batteryOptimizationIgnored,
                  actionLabel: status.batteryOptimizationIgnored
                      ? l10n.permAllowed
                      : l10n.permOpenException,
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
                  title: l10n.permExactAlarmTitle,
                  description: l10n.permExactAlarmDesc,
                  granted: status.exactAlarmGranted,
                  actionLabel: status.exactAlarmGranted
                      ? l10n.permAllowed
                      : l10n.permAllowAlarm,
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
                              l10n.watchdogModeLabel(status.engineMode.value),
                              style: AppTextStyles.cardTitle.copyWith(
                                fontSize: 14,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              status.isRunning
                                  ? l10n.backgroundActiveSites(
                                      status.activeSiteCount,
                                    )
                                  : l10n.backgroundIdle,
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
                        child: Text(
                          status.isRunning ? l10n.stopBtn : l10n.startBtn,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: openAppSettings,
                  icon: const AppSvgIcon(AppIcons.external, size: 18),
                  label: Text(l10n.openSystemAppSettings),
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
                  label: granted
                      ? context.l10n.permAllowed
                      : context.l10n.statusInactive,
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

