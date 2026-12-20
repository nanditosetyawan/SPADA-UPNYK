import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/notification_channels.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/notifications/custom_sound_channel.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/site_profile.dart';
import '../../engine/notifications/local_notification_service.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/tutorial_provider.dart';
import 'app_icon.dart';
import 'sound_picker_sheet.dart';

enum _NotifCategoryKind {
  material,
  deadlineSoon,
  deadlineClosed,
  attendance,
}

/// Membuka pengaturan suara notifikasi massal (`Setel Suara`), penimpaan per
/// kategori dengan kontrol pratinjau play/pause langsung, dan uji tunda 5 detik.
Future<void> showNotificationSoundSettingsSheet(
  BuildContext context,
  WidgetRef ref,
  SiteProfile site,
) async {
  final vault = ref.read(secureVaultProvider);
  final initialCfg = await vault.readSecurityConfig();
  final customs = await ref.read(academicRepositoryProvider).getCustomSounds();
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppPalette.of(context).surfaceElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadii.cardRound),
      ),
    ),
    builder: (_) => _NotificationSoundSettingsSheet(
      site: site,
      initialConfig: initialCfg,
      initialCustomLabels: <String, String>{
        for (final c in customs) c.uri: c.title,
      },
    ),
  );
}

class _NotificationSoundSettingsSheet extends ConsumerStatefulWidget {
  const _NotificationSoundSettingsSheet({
    required this.site,
    required this.initialConfig,
    required this.initialCustomLabels,
  });

  final SiteProfile site;
  final AppSecurityConfig initialConfig;
  final Map<String, String> initialCustomLabels;

  @override
  ConsumerState<_NotificationSoundSettingsSheet> createState() =>
      _NotificationSoundSettingsSheetState();
}

class _NotificationSoundSettingsSheetState
    extends ConsumerState<_NotificationSoundSettingsSheet>
    with WidgetsBindingObserver {
  late final CustomSoundChannel _soundChannel;
  late AppSecurityConfig _config;
  late Map<String, String> _customLabels;
  String? _playingKey;
  bool _canOverrideUrgentVolume = false;
  StreamSubscription<String>? _doneSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _soundChannel = ref.read(customSoundChannelProvider);
    _config = widget.initialConfig;
    _customLabels = Map<String, String>.of(widget.initialCustomLabels);
    _doneSub = _soundChannel.onPreviewCompleted.listen((_) {
      if (mounted && _playingKey != null) {
        setState(() => _playingKey = null);
      }
    });
    unawaited(_refreshUrgentVolumePermission());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _doneSub?.cancel();
    _soundChannel.stopPreview();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshUrgentVolumePermission());
    }
  }

  Future<void> _refreshUrgentVolumePermission() async {
    final probed = await _soundChannel.probeUrgentVolumePolicyAccess();
    final granted = probed ?? _config.urgentDndPolicyGrantedCached;
    if (!mounted) return;
    if (probed != null && probed != _config.urgentDndPolicyGrantedCached) {
      await _saveConfig(
        (cur) => cur.copyWith(urgentDndPolicyGrantedCached: probed),
      );
      if (!mounted) return;
    }
    if (granted != _canOverrideUrgentVolume) {
      setState(() => _canOverrideUrgentVolume = granted);
    }
  }

  Future<void> _onTapUrgentVolumeRow() async {
    if (!_canOverrideUrgentVolume) {
      if (!_config.urgentForceMaxVolume) {
        await _saveConfig((cur) => cur.copyWith(urgentForceMaxVolume: true));
      }
      await _soundChannel.openUrgentVolumeSettings();
      return;
    }
    await _saveConfig(
      (cur) => cur.copyWith(urgentForceMaxVolume: !cur.urgentForceMaxVolume),
    );
  }

  Future<void> _saveConfig(
    AppSecurityConfig Function(AppSecurityConfig cur) transform,
  ) async {
    setState(() => _config = transform(_config));
    final persisted =
        await ref.read(secureVaultProvider).updateSecurityConfig(transform);
    if (mounted) {
      setState(() => _config = persisted);
    }
    ref.invalidate(appSecurityConfigProvider);
  }

  Future<void> _refreshLabels() async {
    final customs = await ref.read(academicRepositoryProvider).getCustomSounds();
    if (!mounted) return;
    setState(() {
      _customLabels = <String, String>{
        for (final c in customs) c.uri: c.title,
      };
    });
  }

  Future<void> _pickGlobalSound() async {
    await _stopAnyPreview();
    if (!mounted) return;
    final l10n = context.l10n;
    final res = await showCategorySoundPickerSheet(
      context,
      ref,
      currentSound: _config.globalNotifSound ?? NotificationChannels.soundDefault,
      title: l10n.setSoundLabel,
      allowReset: _config.globalNotifSound != null,
      resetLabel: l10n.useCategoryDefaults,
    );
    if (res == null || !mounted) return;
    await _refreshLabels();
    if (!mounted) return;
    await _saveConfig(
      (cur) => res.resetToDefault
          ? cur.copyWith(globalNotifSound: null)
          : cur.copyWith(globalNotifSound: res.sound),
    );
  }

  Future<void> _pickCategorySound(_NotifCategoryKind kind) async {
    await _stopAnyPreview();
    if (!mounted) return;
    if (kind == _NotifCategoryKind.material) {
      ref
          .read(tutorialProvider.notifier)
          .completeStep(TutorialStep.postNotifPickCategory);
    }
    final override = _overrideOf(kind);
    final effective = _resolvedOf(kind);
    final l10n = context.l10n;
    final title = switch (kind) {
      _NotifCategoryKind.material => l10n.pickMaterialSoundTitle,
      _NotifCategoryKind.deadlineSoon => l10n.pickDeadlineSoonSoundTitle,
      _NotifCategoryKind.deadlineClosed => l10n.pickDeadlineClosedSoundTitle,
      _NotifCategoryKind.attendance => l10n.pickAttendanceSoundTitle,
    };
    final res = await showCategorySoundPickerSheet(
      context,
      ref,
      currentSound: effective,
      title: title,
      allowReset: override != null,
      resetLabel: l10n.followGlobalSound,
    );
    if (res == null) {
      if (mounted &&
          kind == _NotifCategoryKind.material &&
          ref.read(tutorialProvider).step == TutorialStep.postNotifPickSound) {
        final tut = ref.read(tutorialProvider.notifier);
        tut.completeStep(TutorialStep.postNotifPickSound);
        if (ref.read(tutorialProvider).step ==
            TutorialStep.postBackFromSetting) {
          unawaited(Navigator.of(context).maybePop());
        }
      }
      return;
    }
    if (!mounted) return;
    await _refreshLabels();
    if (!mounted) return;
    final val = res.resetToDefault ? null : res.sound;
    await _saveConfig((cur) => switch (kind) {
          _NotifCategoryKind.material => cur.copyWith(materialNotifSound: val),
          _NotifCategoryKind.deadlineSoon =>
            cur.copyWith(deadlineSoonNotifSound: val),
          _NotifCategoryKind.deadlineClosed =>
            cur.copyWith(deadlineClosedNotifSound: val),
          _NotifCategoryKind.attendance =>
            cur.copyWith(attendanceNotifSound: val),
        });
    if (mounted &&
        ref.read(tutorialProvider).step == TutorialStep.postBackFromSetting) {
      unawaited(Navigator.of(context).maybePop());
    }
  }

  String? _overrideOf(_NotifCategoryKind kind) => switch (kind) {
        _NotifCategoryKind.material => _config.materialNotifSound,
        _NotifCategoryKind.deadlineSoon => _config.deadlineSoonNotifSound,
        _NotifCategoryKind.deadlineClosed => _config.deadlineClosedNotifSound,
        _NotifCategoryKind.attendance => _config.attendanceNotifSound,
      };

  String _resolvedOf(_NotifCategoryKind kind) => switch (kind) {
        _NotifCategoryKind.material => _config.resolveMaterialSound(),
        _NotifCategoryKind.deadlineSoon => _config.resolveDeadlineSoonSound(),
        _NotifCategoryKind.deadlineClosed =>
          _config.resolveDeadlineClosedSound(),
        _NotifCategoryKind.attendance => _config.resolveAttendanceSound(),
      };

  String _subtitleOf(_NotifCategoryKind kind, AppStrings l10n) {
    final override = _overrideOf(kind);
    if (override != null) {
      return NotificationChannels.displaySoundLabel(
        override,
        customLabels: _customLabels,
      );
    }
    final global = _config.globalNotifSound;
    if (global != null) {
      final label = NotificationChannels.displaySoundLabel(
        global,
        customLabels: _customLabels,
      );
      return l10n.followGlobalSoundNamed(label);
    }
    return NotificationChannels.displaySoundLabel(
      _resolvedOf(kind),
      customLabels: _customLabels,
    );
  }

  Future<void> _stopAnyPreview() async {
    if (_playingKey != null && mounted) {
      setState(() => _playingKey = null);
    }
    await ref.read(customSoundChannelProvider).stopPreview();
  }

  Future<void> _toggleCategoryPreview(_NotifCategoryKind kind) async {
    final override = _overrideOf(kind);
    if (override == null) return;
    final key = kind.name;
    final channel = ref.read(customSoundChannelProvider);
    if (_playingKey == key) {
      await channel.stopPreview();
      if (mounted) setState(() => _playingKey = null);
      return;
    }
    setState(() => _playingKey = key);
    final ok = await channel.previewSound(override);
    if (!mounted) return;
    if (!ok) {
      setState(() => _playingKey = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.cannotPlayAudio)),
      );
    }
  }

  void _triggerDelayedTest() {
    final messenger = ScaffoldMessenger.of(context);
    final vault = ref.read(secureVaultProvider);
    final siteId = widget.site.id;
    final targetUrl = widget.site.keepAliveUrl;
    final testSound = _config.resolveDeadlineSoonSound();
    final nid = LocalNotificationService.academicNotificationId(
      'test_alarm:${DateTime.now().millisecondsSinceEpoch}',
    );
    LocalNotificationService.instance.configureUrgentSettingsReader(() async {
      final s = await vault.readSecurityConfig();
      return (
        forceMaxVolume: s.urgentForceMaxVolume,
        cachedDndGranted: s.urgentDndPolicyGrantedCached,
      );
    });
    final l10n = context.l10n;
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.delayedTestQueuedSnack),
      ),
    );
    unawaited(
      Future<void>.delayed(const Duration(seconds: 5), () async {
        await LocalNotificationService.instance.showAcademicNotification(
          id: nid,
          kind: 'deadline',
          soundResourceName: testSound,
          title: l10n.delayedTestTitle,
          body: l10n.delayedTestBody,
          siteId: siteId,
          targetUrl: targetUrl,
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final globalTitle = _config.globalNotifSound == null
        ? l10n.setSoundLabel
        : NotificationChannels.displaySoundLabel(
            _config.globalNotifSound,
            customLabels: _customLabels,
          );

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.84,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(20, 14, 20, bottomInset + 20),
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: p.progressTrack,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            l10n.notificationsRowTitle,
            style: AppTextStyles.sectionHeading.copyWith(color: p.textPrimary),
          ),
          const SizedBox(height: 14),
          Material(
            color: p.bgCanvas,
            borderRadius: BorderRadius.circular(AppRadii.card),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _pickGlobalSound,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    CategoryBadge(
                      icon: AppIcons.music,
                      color: p.accentPurple,
                      size: 38,
                      iconSize: 18,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        globalTitle,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.cardTitle.copyWith(
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _pickGlobalSound,
                      child: Text(
                        _config.globalNotifSound == null
                            ? l10n.chooseFileBtn
                            : l10n.changeBtn,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          KeyedSubtree(
            key: TutorialTargets.keyOf(TutorialTargetId.notifCategoryExample),
            child: _CategorySoundRow(
              icon: AppIcons.document,
              badgeColor: p.accentBlue,
              title: l10n.soundMaterialTitle,
              subtitle: _subtitleOf(_NotifCategoryKind.material, l10n),
              hasOwnSound: _overrideOf(_NotifCategoryKind.material) != null,
              playing: _playingKey == _NotifCategoryKind.material.name,
              onTap: () => _pickCategorySound(_NotifCategoryKind.material),
              onTogglePlay: () =>
                  _toggleCategoryPreview(_NotifCategoryKind.material),
            ),
          ),
          _CategorySoundRow(
            icon: AppIcons.clock,
            badgeColor: p.accentPink,
            title: l10n.soundDeadlineSoonTitle,
            subtitle: _subtitleOf(_NotifCategoryKind.deadlineSoon, l10n),
            hasOwnSound: _overrideOf(_NotifCategoryKind.deadlineSoon) != null,
            playing: _playingKey == _NotifCategoryKind.deadlineSoon.name,
            onTap: () => _pickCategorySound(_NotifCategoryKind.deadlineSoon),
            onTogglePlay: () =>
                _toggleCategoryPreview(_NotifCategoryKind.deadlineSoon),
          ),
          _CategorySoundRow(
            icon: AppIcons.warning,
            badgeColor: p.accentOrange,
            title: l10n.soundDeadlineClosedTitle,
            subtitle: _subtitleOf(_NotifCategoryKind.deadlineClosed, l10n),
            hasOwnSound: _overrideOf(_NotifCategoryKind.deadlineClosed) != null,
            playing: _playingKey == _NotifCategoryKind.deadlineClosed.name,
            onTap: () => _pickCategorySound(_NotifCategoryKind.deadlineClosed),
            onTogglePlay: () =>
                _toggleCategoryPreview(_NotifCategoryKind.deadlineClosed),
          ),
          _CategorySoundRow(
            icon: AppIcons.attendance,
            badgeColor: p.accentSky,
            title: l10n.soundAttendanceTitle,
            subtitle: _subtitleOf(_NotifCategoryKind.attendance, l10n),
            hasOwnSound: _overrideOf(_NotifCategoryKind.attendance) != null,
            playing: _playingKey == _NotifCategoryKind.attendance.name,
            onTap: () => _pickCategorySound(_NotifCategoryKind.attendance),
            onTogglePlay: () =>
                _toggleCategoryPreview(_NotifCategoryKind.attendance),
          ),
          ListTile(
            key: const ValueKey<String>('notif_urgent_max_vol_row'),
            contentPadding: EdgeInsets.zero,
            leading: CategoryBadge(
              icon: AppIcons.sound,
              color: p.accentOrange,
              size: 36,
              iconSize: 17,
            ),
            title: Text(
              l10n.maxVolumeLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.cardTitle.copyWith(color: p.textPrimary),
            ),
            subtitle: Text(
              !_config.urgentForceMaxVolume
                  ? l10n.maxVolumeDisabledSub
                  : (_canOverrideUrgentVolume
                      ? l10n.maxVolumeDndGrantedSub
                      : l10n.maxVolumeUrgentSub),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.caption.copyWith(
                color: (_config.urgentForceMaxVolume && _canOverrideUrgentVolume)
                    ? p.accentBlueFg
                    : p.textSecondary,
              ),
            ),
            trailing: Switch.adaptive(
              key: const ValueKey<String>('notif_urgent_max_vol_switch'),
              value: _config.urgentForceMaxVolume,
              activeTrackColor: p.accentBlue,
              onChanged: (next) => _saveConfig(
                (cur) => cur.copyWith(urgentForceMaxVolume: next),
              ),
            ),
            onTap: _onTapUrgentVolumeRow,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CategoryBadge(
              icon: AppIcons.timer,
              color: p.accentPurple,
              size: 36,
              iconSize: 17,
            ),
            title: Text(
              l10n.testDelayedNotifTitle,
              style: AppTextStyles.cardTitle.copyWith(color: p.textPrimary),
            ),
            subtitle: Text(
              l10n.testDelayedNotifSub,
              style: AppTextStyles.caption.copyWith(color: p.textSecondary),
            ),
            onTap: _triggerDelayedTest,
          ),
        ],
      ),
    );
  }
}

class _CategorySoundRow extends StatelessWidget {
  const _CategorySoundRow({
    required this.icon,
    required this.badgeColor,
    required this.title,
    required this.subtitle,
    required this.hasOwnSound,
    required this.playing,
    required this.onTap,
    required this.onTogglePlay,
  });

  final String icon;
  final Color badgeColor;
  final String title;
  final String subtitle;
  final bool hasOwnSound;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback onTogglePlay;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CategoryBadge(
        icon: icon,
        color: badgeColor,
        size: 36,
        iconSize: 17,
      ),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.cardTitle.copyWith(
          fontSize: 14.5,
          color: p.textPrimary,
        ),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.caption.copyWith(
          color: hasOwnSound ? p.accentBlueFg : p.textSecondary,
          fontWeight: hasOwnSound ? FontWeight.w500 : FontWeight.w400,
        ),
      ),
      trailing: hasOwnSound
          ? IconButton(
              tooltip: playing
                  ? context.l10n.pauseAudioTooltip
                  : context.l10n.playAudioTooltip,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              padding: EdgeInsets.zero,
              onPressed: onTogglePlay,
              icon: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: playing ? p.infoBg : p.bgCanvas,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: AppSvgIcon(
                  playing ? AppIcons.pause : AppIcons.play,
                  size: 14,
                  color: playing ? p.accentBlueFg : p.textPrimary,
                ),
              ),
            )
          : null,
      onTap: onTap,
    );
  }
}
