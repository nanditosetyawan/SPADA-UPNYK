import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_icon_channel.dart';
import '../providers/app_providers.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';

/// Halaman `Icon Aplikasi` terpisah (tanpa navbar bawah) yang menampilkan
/// 8 pilihan ikon SPADA UPNYK dalam susunan 3 kolom per baris yang membungkus
/// rapi ke baris berikutnya.
class AppIconPickerScreen extends ConsumerStatefulWidget {
  const AppIconPickerScreen({super.key});

  @override
  ConsumerState<AppIconPickerScreen> createState() =>
      _AppIconPickerScreenState();
}

class _AppIconPickerScreenState extends ConsumerState<AppIconPickerScreen> {
  bool _applying = false;

  Future<void> _selectOption(AppIconOption option, String activeId) async {
    if (_applying || option.id == activeId) return;
    setState(() => _applying = true);
    try {
      HapticFeedback.selectionClick();
      final ok =
          await ref.read(activeAppIconProvider.notifier).selectIcon(option.id);
      if (!mounted) return;
      final l10n = context.l10n;
      final displayLabel = l10n.iconLabel(option.id, option.label);
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            ok ? l10n.iconChangedSnack(displayLabel) : l10n.iconChangeFailedSnack,
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeId =
        ref.watch(activeAppIconProvider).value ?? AppIconCatalog.defaultId;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final animDuration = reduceMotion
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 180);

    final l10n = context.l10n;
    const icons = AppIconCatalog.all;
    final p = context.palette;
    const columns = 3;
    final rowCount = (icons.length / columns).ceil();

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: l10n.appIconRowTitle,
            subtitle: l10n.appIconPickerSubtitle,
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
                SoftCard(
                  radius: AppRadii.cardRound,
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var r = 0; r < rowCount; r++) ...[
                        if (r > 0) const SizedBox(height: 16),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var c = 0; c < columns; c++) ...[
                              if (c > 0) const SizedBox(width: 12),
                              Expanded(
                                child: (r * columns + c) < icons.length
                                    ? _AppIconGridTile(
                                        option: icons[r * columns + c],
                                        selected: icons[r * columns + c].id ==
                                            activeId,
                                        enabled: !_applying,
                                        animDuration: animDuration,
                                        onTap: () => _selectOption(
                                          icons[r * columns + c],
                                          activeId,
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                SoftCard(
                  radius: AppRadii.cardLarge,
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: AppSvgIcon(
                          AppIcons.info,
                          size: 18,
                          color: p.isDark ? p.accentBlueFg : p.accentBlue,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          l10n.iconUpdateDelayNote,
                          style: AppTextStyles.caption.copyWith(
                            color: p.textSecondary,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AppIconGridTile extends StatelessWidget {
  const _AppIconGridTile({
    required this.option,
    required this.selected,
    required this.enabled,
    required this.animDuration,
    required this.onTap,
  });

  final AppIconOption option;
  final bool selected;
  final bool enabled;
  final Duration animDuration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final displayLabel = l10n.iconLabel(option.id, option.label);
    return Semantics(
      button: true,
      selected: selected,
      label: l10n.appIconSemantic(displayLabel),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: animDuration,
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.all(3.5),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: selected ? p.accentBlue : Colors.transparent,
                      width: 2.2,
                    ),
                  ),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: option.isDark
                                    ? p.dividerSoft
                                    : p.searchBorder,
                                width: 1,
                              ),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(17.5),
                              child: Image.asset(
                                option.assetPath,
                                fit: BoxFit.cover,
                                cacheWidth: 320,
                                filterQuality: FilterQuality.high,
                                errorBuilder: (_, __, ___) => ColoredBox(
                                  color: p.trackEmpty,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (selected)
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: Container(
                              key: ValueKey<String>(
                                'app_icon_selected_${option.id}',
                              ),
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: p.accentBlue,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: p.surfaceCard,
                                  width: 2,
                                ),
                              ),
                              alignment: Alignment.center,
                              child: AppSvgIcon(
                                AppIcons.check,
                                size: 11,
                                color: p.onAccentWhite,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  displayLabel,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.caption.copyWith(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? (p.isDark ? p.accentBlueFg : p.accentBlue)
                        : p.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
