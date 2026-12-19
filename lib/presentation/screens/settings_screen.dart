import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/secure_vault_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_icon_channel.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../providers/app_providers.dart';
import '../providers/service_status_provider.dart';
import '../providers/spada_session_provider.dart';
import '../providers/tutorial_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/notification_sound_sheet.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_auth_dialogs.dart';
import '../widgets/spada_sync_dialog.dart';
import '../widgets/theme_reveal_overlay.dart';
import 'app_icon_picker_screen.dart';
import 'permissions_onboarding_screen.dart';
import 'session_logs_screen.dart';
import 'terms_screen.dart';

/// Halaman `Setting` terpisah (tanpa navbar bawah) untuk mengatur
/// mesin auto-cek, tampilan akademik, suara notifikasi, izin sistem, dan log sesi.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, required this.site});

  final SiteProfile site;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final GlobalKey _themeToggleIconKey = GlobalKey();
  bool _academicExpanded = false;
  bool _savingAcademic = false;

  Future<void> _toggleThemeWithReveal(BuildContext toggleContext) async {
    final notifier = ref.read(themeModeProvider.notifier);
    final reveal = ThemeRevealHost.maybeOf(toggleContext);
    if (reveal != null) {
      await reveal.triggerThemeTransition(
        originContext: toggleContext,
        originKey: _themeToggleIconKey,
        applyTheme: () => notifier.toggle(),
      );
      return;
    }
    await notifier.toggle();
  }

  String _engineShortLabel(BackgroundCheckPreset preset) => switch (preset) {
        BackgroundCheckPreset.eco30m => 'Hemat',
        BackgroundCheckPreset.eco15m => 'Sedang',
        BackgroundCheckPreset.fast10m => 'Cepat',
        BackgroundCheckPreset.aggressive5m => 'Agresif',
      };

  String _engineShortDesc(BackgroundCheckPreset preset) => switch (preset) {
        BackgroundCheckPreset.eco30m => 'Cek tiap 30 menit saat layar mati',
        BackgroundCheckPreset.eco15m => 'Cek tiap 15 menit (seimbang)',
        BackgroundCheckPreset.fast10m => 'Layanan aktif & cek tiap 10 menit',
        BackgroundCheckPreset.aggressive5m => 'Layanan aktif & cek tiap 5 menit',
      };

  Future<void> _setShowAllSemesters(bool showAll) async {
    if (_savingAcademic) return;
    final vault = ref.read(secureVaultProvider);
    final cachedAccount = ref.read(spadaAccountProvider).value;
    final current = ref.read(appSecurityConfigProvider).value ??
        await vault.readSecurityConfig();
    if (current.showAllSemesters == showAll) return;
    setState(() => _savingAcademic = true);
    try {
      final updated = await vault.updateSecurityConfig(
        (cur) => cur.copyWith(showAllSemesters: showAll),
      );
      ref.invalidate(appSecurityConfigProvider);
      await ref.read(appSecurityConfigProvider.future).catchError((_) => updated);
      invalidateSpadaAcademicProviders(ref, widget.site.id);

      // Bila berpindah ke "Semua" dan arsip semester lampau belum pernah
      // tersimpan di SQLite lokal, otomatis sinkronkan sekarang agar Home,
      // Presensi, dan Matkul langsung lengkap tanpa perlu refresh manual.
      if (showAll && mounted) {
        var account = cachedAccount;
        if (account == null) {
          try {
            account = await ref.read(spadaAccountProvider.future);
          } catch (_) {}
        }
        final isLoggedIn = account?.isLoggedIn ??
            (widget.site.authStatus == AuthStatus.active);
        if (isLoggedIn && mounted) {
          List<SiteCourse>? existing;
          try {
            existing = await ref
                .read(academicRepositoryProvider)
                .getCoursesBySite(widget.site.id, currentSemesterOnly: false);
          } catch (_) {
            existing = null;
          }
          final pastCourses = existing
              ?.where((c) => !c.isCurrentSemester)
              .toList(growable: false);
          final needsPastFetch = pastCourses != null &&
              (pastCourses.isEmpty ||
                  pastCourses.any((c) => c.baselineSyncedAt == null));
          if (needsPastFetch && mounted) {
            final targetSite = account?.site ?? widget.site;
            await runSpadaSyncWithDialog(
              context: context,
              ref: ref,
              site: targetSite,
              forceFullScan: false,
              includePastSemesters: true,
              silentOnAuthError: true,
              triggerReason:
                  'Mengambil seluruh mata kuliah dari semua semester...',
              onLoginPressed: () => startSpadaLoginFlow(
                context: context,
                ref: ref,
                site: targetSite,
              ),
            );
          }
        }
      }
    } finally {
      if (mounted) setState(() => _savingAcademic = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final serviceStatus = ref.watch(serviceStatusProvider);
    final serviceNotifier = ref.read(serviceStatusProvider.notifier);
    final activePreset = serviceStatus.checkPreset;
    final securityConfig = ref.watch(appSecurityConfigProvider).value ??
        const AppSecurityConfig();
    final showAllSemesters = securityConfig.showAllSemesters;
    final activeIconId =
        ref.watch(activeAppIconProvider).value ?? securityConfig.appIconId;
    final activeIcon = AppIconCatalog.byId(activeIconId);
    final p = context.palette;
    final themeMode = ref.watch(themeModeProvider);
    final isDarkMode = themeMode == ThemeMode.dark;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final animDuration = reduceMotion
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 220);

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: 'Setting',
            subtitle: 'Mesin, tampilan & notifikasi',
            backButtonKey: TutorialTargets.keyOf(
              TutorialTargetId.settingsBackBtn,
            ),
            onBack: () {
              ref
                  .read(tutorialProvider.notifier)
                  .completeStep(TutorialStep.postBackFromSetting);
              Navigator.of(context).maybePop();
            },
          ),
          Expanded(
            child: ListView(
              cacheExtent: 1400,
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.subPageBottomPadding(context),
              ),
              children: [
                SoftCard(
                  radius: AppRadii.cardRound,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      KeyedSubtree(
                        key: TutorialTargets.keyOf(
                          TutorialTargetId.settingsAutoSyncSwitch,
                        ),
                        child: Theme(
                          data: Theme.of(context).copyWith(
                            splashFactory: NoSplash.splashFactory,
                            splashColor: Colors.transparent,
                            highlightColor: Colors.transparent,
                            hoverColor: Colors.transparent,
                            focusColor: Colors.transparent,
                          ),
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            tileColor: Colors.transparent,
                            selectedTileColor: Colors.transparent,
                            title: Text(
                              'Auto-Cek Latar',
                              style: AppTextStyles.cardTitle.copyWith(
                                color: p.textPrimary,
                              ),
                            ),
                            value: serviceStatus.isRunning,
                            activeThumbColor: Colors.white,
                            activeTrackColor: p.accentBlue,
                            onChanged: serviceStatus.isBusy
                                ? null
                                : (_) {
                                    final nextActive =
                                        !serviceStatus.isRunning;
                                    unawaited(serviceNotifier.toggle());
                                    ref
                                        .read(tutorialProvider.notifier)
                                        .completeAutoSyncStep(
                                          autoSyncActive: nextActive,
                                        );
                                  },
                          ),
                        ),
                      ),
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(
                          end: serviceStatus.isRunning ? 1.0 : 0.0,
                        ),
                        duration: animDuration,
                        curve: Curves.easeOutCubic,
                        builder: (context, factor, child) {
                          if (factor <= 0.001 && !serviceStatus.isRunning) {
                            return const SizedBox.shrink();
                          }
                          final t = factor.clamp(0.0, 1.0);
                          return ClipRect(
                            child: Align(
                              alignment: Alignment.topCenter,
                              heightFactor: t,
                              child: Opacity(
                                opacity: t,
                                child: IgnorePointer(
                                  ignoring: !serviceStatus.isRunning,
                                  child: ExcludeFocus(
                                    excluding: !serviceStatus.isRunning,
                                    child: ExcludeSemantics(
                                      excluding: !serviceStatus.isRunning,
                                      child: child,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                        child: KeyedSubtree(
                          key: TutorialTargets.keyOf(
                            TutorialTargetId.settingsEngineSection,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 6),
                              Divider(
                                height: 1,
                                color: p.dividerSoft,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Mesin',
                                style: AppTextStyles.cardTitle.copyWith(
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 10),
                              for (final opt in BackgroundCheckPreset.values)
                                _SettingOptionTile(
                                  label: _engineShortLabel(opt),
                                  subtitle: _engineShortDesc(opt),
                                  selected: opt == activePreset,
                                  enabled: !serviceStatus.isBusy &&
                                      serviceStatus.isRunning,
                                  onTap: () {
                                    unawaited(
                                      serviceNotifier.applyCheckPreset(opt),
                                    );
                                    ref
                                        .read(tutorialProvider.notifier)
                                        .completeStep(
                                          TutorialStep.postEngineModes,
                                        );
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SoftCard(
                  radius: AppRadii.cardRound,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        button: true,
                        expanded: _academicExpanded,
                        label: 'Akademik',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(
                            () => _academicExpanded = !_academicExpanded,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Akademik',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.cardTitle.copyWith(
                                    fontSize: 15,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                flex: 0,
                                child: Text(
                                  showAllSemesters ? 'Semua' : 'Semester Ini',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.caption.copyWith(
                                    color: p.textSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              AnimatedRotation(
                                turns: _academicExpanded ? 0.25 : 0.0,
                                duration: animDuration,
                                curve: Curves.easeOutCubic,
                                child: AppSvgIcon(
                                  AppIcons.chevronRight,
                                  size: 18,
                                  color: p.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      AnimatedSize(
                        duration: animDuration,
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        clipBehavior: Clip.hardEdge,
                        child: _academicExpanded
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 14),
                                  Divider(
                                    height: 1,
                                    color: p.dividerSoft,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    'Tampilan Semester',
                                    style: AppTextStyles.caption.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  _SettingOptionTile(
                                    label: 'Semester Ini',
                                    subtitle: 'Hanya mata kuliah semester aktif',
                                    selected: !showAllSemesters,
                                    enabled: !_savingAcademic,
                                    onTap: () => _setShowAllSemesters(false),
                                  ),
                                  _SettingOptionTile(
                                    label: 'Semua',
                                    subtitle:
                                        'Semua semester yang pernah dilalui',
                                    selected: showAllSemesters,
                                    enabled: !_savingAcademic,
                                    bottomMargin: 0,
                                    onTap: () => _setShowAllSemesters(true),
                                  ),
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SoftCard(
                  radius: AppRadii.cardRound,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 6,
                  ),
                  child: Column(
                    children: [
                      _SettingNavRow(
                        title: 'Icon Aplikasi',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(
                                  color: activeIcon.isDark
                                      ? p.dividerSoft
                                      : p.searchBorder,
                                  width: 1,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Image.asset(
                                activeIcon.assetPath,
                                fit: BoxFit.cover,
                                cacheWidth: 120,
                                filterQuality: FilterQuality.high,
                                errorBuilder: (_, __, ___) => ColoredBox(
                                  color: p.trackEmpty,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 96),
                              child: Text(
                                activeIcon.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.caption.copyWith(
                                  color: p.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const AppIconPickerScreen(),
                          ),
                        ),
                      ),
                      Divider(height: 1, color: p.dividerSoft),
                      Builder(
                        builder: (toggleContext) => _ThemeToggleRow(
                          iconKey: _themeToggleIconKey,
                          isDark: isDarkMode,
                          reduceMotion: reduceMotion,
                          onToggle: () => _toggleThemeWithReveal(toggleContext),
                        ),
                      ),
                      Divider(height: 1, color: p.dividerSoft),
                      KeyedSubtree(
                        key: TutorialTargets.keyOf(
                          TutorialTargetId.settingsNotifRow,
                        ),
                        child: _SettingNavRow(
                          title: 'Notifikasi',
                          onTap: () async {
                            final tutorial = ref.read(tutorialProvider.notifier);
                            tutorial.completeStep(TutorialStep.postTapNotifRow);
                            await showNotificationSoundSettingsSheet(
                              context,
                              ref,
                              widget.site,
                            );
                            if (mounted) {
                              tutorial.recoverAfterSubpagePopped(
                                TutorialStep.postTapNotifRow,
                                TutorialStep.postBackFromSetting,
                              );
                            }
                          },
                        ),
                      ),
                      Divider(height: 1, color: p.dividerSoft),
                      _SettingNavRow(
                        title: 'Izin Sistem',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                const PermissionsOnboardingScreen(),
                          ),
                        ),
                      ),
                      Divider(height: 1, color: p.dividerSoft),
                      _SettingNavRow(
                        title: 'Log Sesi',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => SessionLogsScreen(site: widget.site),
                          ),
                        ),
                      ),
                      Divider(height: 1, color: p.dividerSoft),
                      _SettingNavRow(
                        title: 'S&K',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const TermsScreen(),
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

class _SettingOptionTile extends StatelessWidget {
  const _SettingOptionTile({
    required this.label,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.bottomMargin = 8,
  });

  final String label;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final double bottomMargin;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      margin: EdgeInsets.only(bottom: bottomMargin),
      decoration: BoxDecoration(
        color: selected ? p.infoBg : p.surfaceCanvasButton,
        borderRadius: BorderRadius.circular(AppRadii.thumb),
        border: Border.all(
          color: selected ? p.accentBlueFg.withValues(alpha: 0.35) : p.cardBorder,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.thumb),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          overlayColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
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
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: AppTextStyles.cardTitle.copyWith(
                          fontSize: 13.5,
                          color: selected ? p.infoFg : p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.caption.copyWith(
                          fontSize: 11.5,
                          color: selected ? p.infoFg : p.textSecondary,
                        ),
                      ),
                    ],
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

class _ThemeToggleRow extends StatelessWidget {
  const _ThemeToggleRow({
    required this.iconKey,
    required this.isDark,
    required this.reduceMotion,
    required this.onToggle,
  });

  final GlobalKey iconKey;
  final bool isDark;
  final bool reduceMotion;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final statusLabel = isDark ? 'Gelap' : 'Terang';
    final iconTint = isDark ? p.accentBlueFg : p.warningFg;

    return Semantics(
      button: true,
      toggled: isDark,
      label: 'Tema aplikasi, $statusLabel',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.thumb),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey<String>('settings_theme_toggle'),
          onTap: onToggle,
          borderRadius: BorderRadius.circular(AppRadii.thumb),
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          overlayColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      statusLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.cardTitle.copyWith(
                        fontSize: 14.5,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  KeyedSubtree(
                    key: iconKey,
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: AnimatedSwitcher(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 320),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                          alignment: Alignment.center,
                          children: <Widget>[
                            ...previousChildren,
                            if (currentChild != null) currentChild,
                          ],
                        ),
                        transitionBuilder: (child, animation) {
                          if (reduceMotion) return child;
                          return RotationTransition(
                            turns: Tween<double>(begin: 0.85, end: 1.0)
                                .animate(animation),
                            child: ScaleTransition(
                              scale: Tween<double>(begin: 0.72, end: 1.0)
                                  .animate(animation),
                              child: FadeTransition(
                                opacity: animation,
                                child: child,
                              ),
                            ),
                          );
                        },
                        child: AppSvgIcon(
                          isDark ? AppIcons.moon : AppIcons.sun,
                          key: ValueKey<bool>(isDark),
                          size: 20,
                          color: iconTint,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingNavRow extends StatelessWidget {
  const _SettingNavRow({
    required this.title,
    required this.onTap,
    this.trailing,
  });

  final String title;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.thumb),
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      overlayColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.cardTitle.copyWith(
                  fontSize: 14.5,
                  color: p.textPrimary,
                ),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              Flexible(flex: 0, child: trailing!),
            ],
            const SizedBox(width: 8),
            AppSvgIcon(
              AppIcons.chevronRight,
              size: 18,
              color: p.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}
