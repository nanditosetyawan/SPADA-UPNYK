import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/notification_channels.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/notifications/custom_sound_channel.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/custom_sound.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/tutorial_provider.dart';
import 'app_icon.dart';

/// Hasil pemilihan audio pada [showCategorySoundPickerSheet].
class SoundPickOutcome {
  const SoundPickOutcome.sound(String this.sound) : resetToDefault = false;
  const SoundPickOutcome.reset()
      : sound = null,
        resetToDefault = true;

  final String? sound;
  final bool resetToDefault;
}

/// Membuka sheet pemilih suara sederhana untuk mengembalikan nilai URI/aset.
Future<String?> showSoundPickerSheet(
  BuildContext context,
  WidgetRef ref, {
  required String currentSound,
  String? title,
}) async {
  final l10n = context.l10n;
  final res = await showCategorySoundPickerSheet(
    context,
    ref,
    currentSound: currentSound,
    title: title ?? l10n.pickAudioTitle,
    allowReset: false,
  );
  if (res == null || res.resetToDefault) return null;
  return res.sound;
}

/// Membuka bottom sheet pemilih audio (file pengguna, nada HP, atau bawaan)
/// dengan tata letak rata kiri dan dukungan reset kembali ke pengaturan massal.
Future<SoundPickOutcome?> showCategorySoundPickerSheet(
  BuildContext context,
  WidgetRef ref, {
  required String currentSound,
  String? title,
  bool allowReset = false,
  String? resetLabel,
}) {
  final l10n = context.l10n;
  return showModalBottomSheet<SoundPickOutcome>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppPalette.of(context).surfaceElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadii.cardRound),
      ),
    ),
    builder: (_) => _SoundPickerSheet(
      currentSound: currentSound,
      title: title ?? l10n.pickAudioTitle,
      allowReset: allowReset,
      resetLabel: resetLabel ?? l10n.followGlobalSound,
    ),
  );
}

class _SoundPickerSheet extends ConsumerStatefulWidget {
  const _SoundPickerSheet({
    required this.currentSound,
    required this.title,
    required this.allowReset,
    required this.resetLabel,
  });

  final String currentSound;
  final String title;
  final bool allowReset;
  final String resetLabel;

  @override
  ConsumerState<_SoundPickerSheet> createState() => _SoundPickerSheetState();
}

class _SoundPickerSheetState extends ConsumerState<_SoundPickerSheet> {
  late final CustomSoundChannel _soundChannel;
  String? _playingSound;
  bool _importing = false;
  StreamSubscription<String>? _doneSub;

  @override
  void initState() {
    super.initState();
    _soundChannel = ref.read(customSoundChannelProvider);
    _doneSub = _soundChannel.onPreviewCompleted.listen((completed) {
      if (!mounted) return;
      if (_playingSound == completed) {
        setState(() => _playingSound = null);
      }
    });
  }

  @override
  void dispose() {
    _doneSub?.cancel();
    _soundChannel.stopPreview();
    super.dispose();
  }

  String _builtInDescription(String sound, AppStrings l10n) => switch (sound) {
        NotificationChannels.soundDefault => l10n.soundDefaultDesc,
        NotificationChannels.soundUrgent => l10n.soundUrgentDesc,
        NotificationChannels.soundMessage => l10n.soundLightDesc,
        _ => sound,
      };

  Future<void> _togglePreview(String sound) async {
    final channel = ref.read(customSoundChannelProvider);
    if (_playingSound == sound) {
      await channel.stopPreview();
      if (mounted) setState(() => _playingSound = null);
      return;
    }
    setState(() => _playingSound = sound);
    final ok = await channel.previewSound(sound);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.cannotPlayAudio)),
      );
      setState(() => _playingSound = null);
    }
  }

  Future<void> _pickAndImport({required bool fromSystemRingtone}) async {
    if (_importing) return;
    setState(() => _importing = true);
    final messenger = ScaffoldMessenger.of(context);
    final channel = ref.read(customSoundChannelProvider);
    await channel.stopPreview();
    if (mounted && _playingSound != null) {
      setState(() => _playingSound = null);
    }
    try {
      final picked = fromSystemRingtone
          ? await channel.pickSystemRingtone(
              existingUri: NotificationChannels.isCustomUri(widget.currentSound)
                  ? widget.currentSound
                  : null,
            )
          : await channel.pickAudioFile();
      if (picked == null || !mounted) return;

      final saved = await ref
          .read(academicRepositoryProvider)
          .saveCustomSound(title: picked.title, uri: picked.uri);
      ref.invalidate(customSoundsProvider);
      ref.invalidate(customSoundLabelsProvider);
      if (!mounted) return;
      Navigator.pop(context, SoundPickOutcome.sound(saved.uri));
    } on CustomSoundException catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _deleteCustom(CustomSound sound) async {
    await ref.read(academicRepositoryProvider).deleteCustomSound(sound.id);
    ref.invalidate(customSoundsProvider);
    ref.invalidate(customSoundLabelsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final customAsync = ref.watch(customSoundsProvider);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final inTutorialPeek = ref.watch(
      tutorialProvider.select((s) => s.step == TutorialStep.postNotifPickSound),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.80,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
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
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        textAlign: TextAlign.left,
                        style: AppTextStyles.sectionHeading.copyWith(
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey<String>('tutorial_sound_sheet_close'),
                      tooltip: l10n.close,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: AppSvgIcon(
                        AppIcons.close,
                        size: 18,
                        color: p.textPrimary,
                      ),
                    ),
                  ],
                ),
                if (inTutorialPeek) ...[
                  const SizedBox(height: 4),
                  Text(
                    l10n.soundTutorialHint,
                    style: AppTextStyles.caption.copyWith(
                      color: p.textOnInput,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.start,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: _importing
                          ? null
                          : () => _pickAndImport(fromSystemRingtone: false),
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accentBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.button),
                        ),
                      ),
                      icon: _importing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const AppSvgIcon(
                              AppIcons.music,
                              size: 17,
                              color: Colors.white,
                            ),
                      label: Text(l10n.pickCustomFileBtn),
                    ),
                    OutlinedButton.icon(
                      onPressed: _importing
                          ? null
                          : () => _pickAndImport(fromSystemRingtone: true),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: p.textPrimary,
                        side: BorderSide(color: p.borderSubtle),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.button),
                        ),
                      ),
                      icon: AppSvgIcon(
                        AppIcons.sound,
                        size: 17,
                        color: p.textPrimary,
                      ),
                      label: Text(l10n.soundSystemToneLabel),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, color: p.dividerSoft),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.fromLTRB(20, 12, 20, bottomInset + 20),
              children: [
                if (widget.allowReset) ...[
                  Material(
                    color: p.bgCanvas,
                    borderRadius: BorderRadius.circular(AppRadii.thumb),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.pop(
                        context,
                        const SoundPickOutcome.reset(),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            AppSvgIcon(
                              AppIcons.sync,
                              size: 18,
                              color: p.accentBlueFg,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                widget.resetLabel,
                                style: AppTextStyles.cardTitle.copyWith(
                                  fontSize: 14,
                                  color: p.accentBlueFg,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                Text(
                  l10n.yourCustomAudioTitle,
                  style: AppTextStyles.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: p.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                customAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (e, _) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      l10n.failedLoadWithErr(e),
                      style: AppTextStyles.body.copyWith(color: p.textSecondary),
                    ),
                  ),
                  data: (list) {
                    if (list.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          l10n.noCustomAudioHint,
                          style: AppTextStyles.body.copyWith(
                            color: p.textSecondary,
                          ),
                        ),
                      );
                    }
                    return Column(
                      children: [
                        for (final s in list)
                          _AudioChoiceTile(
                            title: s.title,
                            subtitle: l10n.customAudioSubtitle,
                            selected: widget.currentSound == s.uri,
                            playing: _playingSound == s.uri,
                            onSelect: () {
                              ref
                                  .read(tutorialProvider.notifier)
                                  .completeStep(TutorialStep.postNotifPickSound);
                              Navigator.pop(
                                context,
                                SoundPickOutcome.sound(s.uri),
                              );
                            },
                            onTogglePlay: () => _togglePreview(s.uri),
                            onDelete: () => _deleteCustom(s),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                Divider(height: 1, color: p.dividerSoft),
                const SizedBox(height: 12),
                Text(
                  l10n.builtInSoundsHeading,
                  style: AppTextStyles.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: p.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Column(
                  key: TutorialTargets.keyOf(
                    TutorialTargetId.soundPickerExampleItem,
                  ),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in NotificationChannels.builtInSounds)
                      _AudioChoiceTile(
                        title: NotificationChannels.displaySoundLabel(s),
                        subtitle: _builtInDescription(s, l10n),
                        selected: widget.currentSound == s,
                        playing: _playingSound == s,
                        onSelect: () {
                          ref
                              .read(tutorialProvider.notifier)
                              .completeStep(TutorialStep.postNotifPickSound);
                          Navigator.pop(
                            context,
                            SoundPickOutcome.sound(s),
                          );
                        },
                        onTogglePlay: () => _togglePreview(s),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AudioChoiceTile extends StatelessWidget {
  const _AudioChoiceTile({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.playing,
    required this.onSelect,
    required this.onTogglePlay,
    this.onDelete,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final bool playing;
  final VoidCallback onSelect;
  final VoidCallback onTogglePlay;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: _RadioDot(selected: selected),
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
        style: AppTextStyles.caption.copyWith(color: p.textSecondary),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: playing
                ? context.l10n.stopPreviewTooltip
                : context.l10n.playPreviewTooltip,
            onPressed: onTogglePlay,
            icon: AppSvgIcon(
              playing ? AppIcons.pause : AppIcons.play,
              size: 18,
              color: p.accentBlueFg,
            ),
          ),
          if (onDelete != null)
            IconButton(
              tooltip: context.l10n.removeFromListTooltip,
              onPressed: onDelete,
              icon: AppSvgIcon(
                AppIcons.trash,
                size: 18,
                color: p.dangerFg,
              ),
            ),
        ],
      ),
      onTap: onSelect,
    );
  }
}

class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? p.accentBlue : p.surfaceCard,
        border: Border.all(
          color: selected ? p.accentBlue : p.borderSubtle,
          width: 2,
        ),
      ),
      child: selected
          ? const Center(
              child: AppSvgIcon(
                AppIcons.check,
                size: 12,
                color: Colors.white,
              ),
            )
          : null,
    );
  }
}
