import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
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
  bool _languageExpanded = false;
  bool _savingAcademic = false;

  void _selectLanguage(AppLanguage target) {
    if (ref.read(appLanguageProvider) == target) return;
    unawaited(ref.read(appLanguageProvider.notifier).setLanguage(target));
  }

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

  String _engineShortLabel(AppStrings l10n, BackgroundCheckPreset preset) =>
      switch (preset) {
        BackgroundCheckPreset.eco30m => l10n.enginePresetEco,
        BackgroundCheckPreset.eco15m => l10n.enginePresetBalanced,
        BackgroundCheckPreset.fast10m => l10n.enginePresetFast,
        BackgroundCheckPreset.aggressive5m => l10n.enginePresetAggressive,
      };

  String _engineShortDesc(AppStrings l10n, BackgroundCheckPreset preset) =>
      switch (preset) {
        BackgroundCheckPreset.eco30m => l10n.engineDescEco,
        BackgroundCheckPreset.eco15m => l10n.engineDescBalanced,
        BackgroundCheckPreset.fast10m => l10n.engineDescFast,
        BackgroundCheckPreset.aggressive5m => l10n.engineDescAggressive,
      };

  Future<void> _setShowAllSemesters(bool showAll) async {
    if (_savingAcademic) return;
    final l10n = context.l10n;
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
              triggerReason: l10n.loadingAllCoursesSemesters,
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
    final l10n = context.l10n;
    final activeLang = ref.watch(appLanguageProvider);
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
            title: l10n.settingsTitle,
            subtitle: l10n.settingsPageSubtitle,
            crossFadeText: true,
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
                _SettingsGroupCaption(
                  label: l10n.settingsGroupSync,
                  reduceMotion: reduceMotion,
                ),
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
                            title: _SmoothLangText(
                              l10n.autoCheckBackgroundTitle,
                              maxLines: 2,
                              reduceMotion: reduceMotion,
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
                              _SmoothLangText(
                                l10n.engineSectionTitle,
                                reduceMotion: reduceMotion,
                                style: AppTextStyles.cardTitle.copyWith(
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 10),
                              for (final opt in BackgroundCheckPreset.values)
                                _SettingOptionTile(
                                  label: _engineShortLabel(l10n, opt),
                                  subtitle: _engineShortDesc(l10n, opt),
                                  selected: opt == activePreset,
                                  enabled: !serviceStatus.isBusy &&
                                      serviceStatus.isRunning,
                                  reduceMotion: reduceMotion,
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
                const SizedBox(height: 18),
                _SettingsGroupCaption(
                  label: l10n.settingsGroupAcademic,
                  reduceMotion: reduceMotion,
                ),
                SoftCard(
                  radius: AppRadii.cardRound,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        button: true,
                        expanded: _academicExpanded,
                        label: l10n.academicTitle,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(
                            () => _academicExpanded = !_academicExpanded,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: _SmoothLangText(
                                  l10n.academicTitle,
                                  reduceMotion: reduceMotion,
                                  style: AppTextStyles.cardTitle.copyWith(
                                    fontSize: 15,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                flex: 0,
                                child: _SmoothLangText(
                                  showAllSemesters
                                      ? l10n.all
                                      : l10n.currentSemesterLabel,
                                  alignment: AlignmentDirectional.centerEnd,
                                  reduceMotion: reduceMotion,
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
                                  _SmoothLangText(
                                    l10n.semesterViewLabel,
                                    reduceMotion: reduceMotion,
                                    style: AppTextStyles.caption.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  _SettingOptionTile(
                                    label: l10n.currentSemesterLabel,
                                    subtitle: l10n.currentSemesterDesc,
                                    selected: !showAllSemesters,
                                    enabled: !_savingAcademic,
                                    reduceMotion: reduceMotion,
                                    onTap: () => _setShowAllSemesters(false),
                                  ),
                                  _SettingOptionTile(
                                    label: l10n.all,
                                    subtitle: l10n.allSemestersDesc,
                                    selected: showAllSemesters,
                                    enabled: !_savingAcademic,
                                    reduceMotion: reduceMotion,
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
                const SizedBox(height: 18),
                _SettingsGroupCaption(
                  label: l10n.settingsGroupPreferences,
                  reduceMotion: reduceMotion,
                ),
                SoftCard(
                  radius: AppRadii.cardRound,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 6,
                  ),
                  child: Column(
                    children: [
                      _SettingNavRow(
                        title: l10n.appIconRowTitle,
                        reduceMotion: reduceMotion,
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
                              child: _SmoothLangText(
                                l10n.iconLabel(
                                  activeIcon.id,
                                  activeIcon.label,
                                ),
                                alignment: AlignmentDirectional.centerEnd,
                                reduceMotion: reduceMotion,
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
                          title: l10n.notificationsRowTitle,
                          reduceMotion: reduceMotion,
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
                      Semantics(
                        button: true,
                        expanded: _languageExpanded,
                        label: l10n.languageRowTitle,
                        child: InkWell(
                          key: const ValueKey<String>('settings_language_toggle'),
                          onTap: () => setState(
                            () => _languageExpanded = !_languageExpanded,
                          ),
                          borderRadius: BorderRadius.circular(AppRadii.thumb),
                          splashFactory: NoSplash.splashFactory,
                          splashColor: Colors.transparent,
                          highlightColor: Colors.transparent,
                          hoverColor: Colors.transparent,
                          focusColor: Colors.transparent,
                          overlayColor:
                              const WidgetStatePropertyAll<Color>(
                            Colors.transparent,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _SmoothLangText(
                                    l10n.languageRowTitle,
                                    reduceMotion: reduceMotion,
                                    style: AppTextStyles.cardTitle.copyWith(
                                      fontSize: 14.5,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  flex: 0,
                                  child: _SmoothLangText(
                                    activeLang == AppLanguage.en
                                        ? l10n.languageOptionEn
                                        : l10n.languageOptionId,
                                    alignment: AlignmentDirectional.centerEnd,
                                    reduceMotion: reduceMotion,
                                    style: AppTextStyles.caption.copyWith(
                                      color: p.textSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                AnimatedRotation(
                                  turns: _languageExpanded ? 0.25 : 0.0,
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
                      ),
                      AnimatedSize(
                        duration: animDuration,
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        clipBehavior: Clip.hardEdge,
                        child: _languageExpanded
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Divider(height: 1, color: p.dividerSoft),
                                  const SizedBox(height: 8),
                                  _LanguageOptionRow(
                                    key: const ValueKey<String>(
                                      'settings_language_opt_id',
                                    ),
                                    language: AppLanguage.id,
                                    label: l10n.languageOptionId,
                                    selected: activeLang == AppLanguage.id,
                                    reduceMotion: reduceMotion,
                                    onTap: () => _selectLanguage(AppLanguage.id),
                                  ),
                                  const SizedBox(height: 4),
                                  _LanguageOptionRow(
                                    key: const ValueKey<String>(
                                      'settings_language_opt_en',
                                    ),
                                    language: AppLanguage.en,
                                    label: l10n.languageOptionEn,
                                    selected: activeLang == AppLanguage.en,
                                    reduceMotion: reduceMotion,
                                    onTap: () => _selectLanguage(AppLanguage.en),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                _SettingsGroupCaption(
                  label: l10n.settingsGroupSystem,
                  reduceMotion: reduceMotion,
                ),
                SoftCard(
                  radius: AppRadii.cardRound,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 6,
                  ),
                  child: Column(
                    children: [
                      _SettingNavRow(
                        title: l10n.systemPermissionsRowTitle,
                        reduceMotion: reduceMotion,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                const PermissionsOnboardingScreen(),
                          ),
                        ),
                      ),
                      Divider(height: 1, color: p.dividerSoft),
                      _SettingNavRow(
                        title: l10n.sessionLogsRowTitle,
                        reduceMotion: reduceMotion,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => SessionLogsScreen(site: widget.site),
                          ),
                        ),
                      ),
                      Divider(height: 1, color: p.dividerSoft),
                      _SettingNavRow(
                        title: l10n.termsShortTitle,
                        reduceMotion: reduceMotion,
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

class _SmoothLangText extends StatelessWidget {
  const _SmoothLangText(
    this.text, {
    this.style,
    this.maxLines = 1,
    this.alignment = AlignmentDirectional.centerStart,
    this.reduceMotion = false,
  });

  final String text;
  final TextStyle? style;
  final int maxLines;
  final AlignmentGeometry alignment;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final child = Text(
      text,
      key: ValueKey<String>(text),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (reduceMotion) return child;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: alignment,
        fit: StackFit.passthrough,
        children: <Widget>[
          ...previousChildren,
          if (currentChild != null) currentChild,
        ],
      ),
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      child: child,
    );
  }
}

class _SettingsGroupCaption extends StatelessWidget {
  const _SettingsGroupCaption({
    required this.label,
    required this.reduceMotion,
  });

  final String label;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: _SmoothLangText(
        label,
        reduceMotion: reduceMotion,
        style: AppTextStyles.caption.copyWith(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: p.textSecondary,
        ),
      ),
    );
  }
}

class _LanguageOptionRow extends StatelessWidget {
  const _LanguageOptionRow({
    super.key,
    required this.language,
    required this.label,
    required this.selected,
    required this.reduceMotion,
    required this.onTap,
  });

  final AppLanguage language;
  final String label;
  final bool selected;
  final bool reduceMotion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final selectedBg =
        p.isDark ? const Color(0xFF1F2A3E) : const Color(0xFFEEF3FB);
    final labelColor = selected ? p.textPrimary : p.textSecondary;
    final animDuration = reduceMotion
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 220);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: AnimatedContainer(
        duration: animDuration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? selectedBg : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            splashFactory: NoSplash.splashFactory,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            overlayColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: AnimatedDefaultTextStyle(
                        duration: animDuration,
                        curve: Curves.easeOutCubic,
                        style: AppTextStyles.bodyMedium.copyWith(
                          fontSize: 13.5,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color: labelColor,
                        ),
                        child: _SmoothLangText(
                          label,
                          reduceMotion: reduceMotion,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _LanguageFlagBadge(
                      key: ValueKey<String>(
                        'settings_language_flag_${language.code}',
                      ),
                      language: language,
                      selected: selected,
                      duration: animDuration,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LanguageFlagBadge extends StatelessWidget {
  const _LanguageFlagBadge({
    super.key,
    required this.language,
    required this.selected,
    required this.duration,
  });

  final AppLanguage language;
  final bool selected;
  final Duration duration;

  static List<double> _saturationMatrix(double sat) {
    final inv = 1.0 - sat;
    const rW = 0.2126;
    const gW = 0.7152;
    const bW = 0.0722;
    return <double>[
      rW * inv + sat, gW * inv,       bW * inv,       0, 0,
      rW * inv,       gW * inv + sat, bW * inv,       0, 0,
      rW * inv,       gW * inv,       bW * inv + sat, 0, 0,
      0,              0,              0,              1, 0,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: selected ? 1.0 : 0.0),
        duration: duration,
        curve: Curves.easeOutCubic,
        builder: (context, activeT, child) {
          final opacity = 0.56 + (0.44 * activeT);
          return Opacity(
            opacity: opacity.clamp(0.0, 1.0),
            child: ColorFiltered(
              colorFilter: ColorFilter.matrix(_saturationMatrix(activeT)),
              child: child,
            ),
          );
        },
        child: Container(
          width: 24,
          height: 16,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(3.5),
            border: Border.all(
              color: p.isDark
                  ? Colors.white.withValues(alpha: 0.14)
                  : const Color(0xFF0F172A).withValues(alpha: 0.12),
              width: 0.6,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(
            painter: _LanguageFlagPainter(language: language),
          ),
        ),
      ),
    );
  }
}

class _LanguageFlagPainter extends CustomPainter {
  const _LanguageFlagPainter({required this.language});

  final AppLanguage language;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (language == AppLanguage.id) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, w, h / 2),
        Paint()..color = const Color(0xFFDC2626),
      );
      canvas.drawRect(
        Rect.fromLTWH(0, h / 2, w, h / 2),
        Paint()..color = Colors.white,
      );
      return;
    }

    // Inggris (Union Jack vektor bersih & simetris)
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xFF1D357D),
    );
    final whiteDiag = Paint()
      ..color = Colors.white
      ..strokeWidth = h * 0.24
      ..strokeCap = StrokeCap.square;
    canvas.drawLine(Offset.zero, Offset(w, h), whiteDiag);
    canvas.drawLine(Offset(0, h), Offset(w, 0), whiteDiag);

    final redDiag = Paint()
      ..color = const Color(0xFFDC2626)
      ..strokeWidth = h * 0.11
      ..strokeCap = StrokeCap.square;
    canvas.drawLine(Offset.zero, Offset(w, h), redDiag);
    canvas.drawLine(Offset(0, h), Offset(w, 0), redDiag);

    final whiteCross = Paint()..color = Colors.white;
    final crossH = h * 0.34;
    final crossV = w * 0.26;
    canvas.drawRect(Rect.fromLTWH(0, (h - crossH) / 2, w, crossH), whiteCross);
    canvas.drawRect(Rect.fromLTWH((w - crossV) / 2, 0, crossV, h), whiteCross);

    final redCross = Paint()..color = const Color(0xFFDC2626);
    final redH = h * 0.20;
    final redV = w * 0.15;
    canvas.drawRect(Rect.fromLTWH(0, (h - redH) / 2, w, redH), redCross);
    canvas.drawRect(Rect.fromLTWH((w - redV) / 2, 0, redV, h), redCross);
  }

  @override
  bool shouldRepaint(covariant _LanguageFlagPainter oldDelegate) =>
      oldDelegate.language != language;
}

class _SettingOptionTile extends StatelessWidget {
  const _SettingOptionTile({
    required this.label,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.reduceMotion,
    required this.onTap,
    this.bottomMargin = 8,
  });

  final String label;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final bool reduceMotion;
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
                      _SmoothLangText(
                        label,
                        reduceMotion: reduceMotion,
                        style: AppTextStyles.cardTitle.copyWith(
                          fontSize: 13.5,
                          color: selected ? p.infoFg : p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      _SmoothLangText(
                        subtitle,
                        maxLines: 2,
                        reduceMotion: reduceMotion,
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
    final l10n = context.l10n;
    final statusLabel = isDark ? l10n.themeDarkLabel : l10n.themeLightLabel;
    final iconTint = isDark ? p.accentBlueFg : p.warningFg;

    return Semantics(
      button: true,
      toggled: isDark,
      label: l10n.themeToggleSemantic(statusLabel),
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
                    child: _SmoothLangText(
                      statusLabel,
                      reduceMotion: reduceMotion,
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
    required this.reduceMotion,
    required this.onTap,
    this.trailing,
  });

  final String title;
  final bool reduceMotion;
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
              child: _SmoothLangText(
                title,
                reduceMotion: reduceMotion,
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
