import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/security/screen_security_channel.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
import '../../data/models/site_profile.dart';
import '../../engine/background/watchdog_service.dart';
import '../../engine/moodle/account_session_cleaner.dart';
import '../../engine/moodle/spada_avatar_helper.dart';
import '../../engine/moodle/spada_sync_service.dart';
import '../../engine/notifications/local_notification_service.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/service_status_provider.dart';
import '../providers/site_list_provider.dart';
import '../providers/spada_session_provider.dart';
import '../providers/tutorial_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_auth_dialogs.dart';
import '../widgets/spada_skeleton.dart';
import '../widgets/spada_sync_dialog.dart';
import 'browser_screen.dart';
import 'courses_screen.dart' show formatEpochReadable;
import 'credentials_screen.dart';
import 'profile_detail_screen.dart';
import 'settings_screen.dart';

/// Halaman `Menu 4: Profile` dengan perilaku dinamis sesuai status login SPADA:
/// menampilkan alur login saat belum masuk, atau identitas akun & pengaturan keamanan saat aktif.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  late final SecureVaultService _vault;
  late final ScreenSecurityChannel _screenSec;
  bool _loggingOut = false;
  bool _syncing = false;
  bool _avatarFetchRequested = false;
  bool _securityExpanded = false;

  @override
  void initState() {
    super.initState();
    _vault = ref.read(secureVaultProvider);
    _screenSec = ref.read(screenSecurityChannelProvider);
  }

  void _maybeCacheAvatar(SpadaAccountSnapshot account) {
    if (_avatarFetchRequested ||
        !account.isLoggedIn ||
        account.avatarPath != null ||
        account.avatarUrl == null ||
        account.avatarUrl!.isEmpty) {
      return;
    }
    _avatarFetchRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final repo = ref.read(siteRepositoryProvider);
      final cached = await SpadaAvatarHelper.syncAvatarToLocalCache(
        site: account.site,
        sites: repo,
        avatarUrl: account.avatarUrl,
      );
      if (cached != null && mounted) {
        ref.invalidate(spadaAccountProvider);
      }
    });
  }

  Widget _buildCenteredAvatar(SpadaAccountSnapshot account) {
    final bytes = account.avatarBytes;
    final cachedPath = account.avatarPath;
    final hasBytes = bytes != null && bytes.isNotEmpty;
    final hasFilePath = cachedPath != null && cachedPath.isNotEmpty;

    final p = context.palette;
    Widget fallbackCircle() {
      final badgeBg = account.isLoggedIn ? p.accentBlue : p.accentOrange;
      final iconColor = (p.isDark && badgeBg.computeLuminance() > 0.20)
          ? p.bgCanvas
          : p.onAccentWhite;
      return Container(
        width: 88,
        height: 88,
        decoration: BoxDecoration(
          color: badgeBg,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: AppSvgIcon(
          account.isLoggedIn
              ? AppIcons.navProfileFill
              : AppIcons.userAvatar,
          size: account.isLoggedIn ? 38 : 42,
          color: iconColor,
        ),
      );
    }

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodedPx = (88 * dpr).round().clamp(88, 352);

    Widget imageContent() {
      if (hasBytes) {
        return ClipOval(
          child: Image.memory(
            bytes,
            width: 88,
            height: 88,
            cacheWidth: decodedPx,
            cacheHeight: decodedPx,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallbackCircle(),
          ),
        );
      }
      if (hasFilePath) {
        return ClipOval(
          child: Image.file(
            File(cachedPath),
            width: 88,
            height: 88,
            cacheWidth: decodedPx,
            cacheHeight: decodedPx,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallbackCircle(),
          ),
        );
      }
      return fallbackCircle();
    }

    return Container(
      width: 96,
      height: 96,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.isDark ? Colors.transparent : p.bgCanvas,
        shape: BoxShape.circle,
        boxShadow: p.isDark ? null : p.cardShadow,
      ),
      alignment: Alignment.center,
      child: imageContent(),
    );
  }

  @override
  void dispose() {
    unawaited(_restoreGlobalSecure());
    super.dispose();
  }

  Future<void> _restoreGlobalSecure() async {
    try {
      final cfg = await _vault.readSecurityConfig();
      await _screenSec.restore(globalFlagSecure: cfg.globalFlagSecure);
    } catch (_) {}
  }

  Future<void> _openProfileDetailScreen(SpadaAccountSnapshot account) async {
    final tutorial = ref.read(tutorialProvider.notifier);
    tutorial.completeStep(TutorialStep.postTapProfileCard);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProfileDetailScreen(initialAccount: account),
      ),
    );
    if (mounted) {
      ref.invalidate(spadaAccountProvider);
      tutorial.recoverAfterSubpagePopped(
        TutorialStep.postBackFromProfileDetail,
        TutorialStep.postGoAttendance,
      );
    }
  }

  Future<void> _openBrowser(SiteProfile site) async {
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: site, initialUrl: site.baseUrl),
      ),
    );
    if (!mounted) return;
    await syncIfMissingAfterBrowserReturn(
      context: context,
      ref: ref,
      site: site,
      authenticated: authenticated ?? false,
    );
  }

  Future<void> _refreshProfileAndKeepAlive(SpadaAccountSnapshot account) async {
    if (!account.isLoggedIn) {
      await showSpadaLoginRequiredDialog(
        context: context,
        ref: ref,
        site: account.site,
      );
      return;
    }
    if (SpadaSyncSessionManager.hasActiveSync) {
      await reopenActiveSpadaSyncDialog(context);
      return;
    }
    if (_syncing) return;
    setState(() => _syncing = true);
    String? refreshFailureMessage;
    try {
      final res = await runSpadaSyncWithDialog(
        context: context,
        ref: ref,
        site: account.site,
        forceFullScan: true,
        onBeforeSyncCancellable: (setStage, cancelToken) async {
          refreshFailureMessage = null;
          final showAll =
              ref.read(appSecurityConfigProvider).value?.showAllSemesters ??
                  false;
          setStage(
            SpadaSyncProgress(
              stage: SpadaSyncStage.connecting,
              message: AppStrings.current.verifyingSpadaSession,
              detail: showAll
                  ? AppStrings.current.refreshingAllSemesters
                  : AppStrings.current.refreshingActiveSemester,
            ),
          );
          final refreshRes = await ref
              .read(spadaProfileServiceProvider)
              .runCancellableRefresh(
                account.site,
                cancelToken: cancelToken,
              );
          if (cancelToken.isCancelled) return false;
          if (refreshRes.sessionActive) {
            unawaited(
              LocalNotificationService.instance
                  .cancelManualActionRequired(account.site.id),
            );
          } else if (refreshRes.isNetworkError) {
            refreshFailureMessage = refreshRes.message;
          }
          await ref.read(siteListProvider.notifier).refresh();
          ref.invalidate(spadaSiteProvider);
          ref.invalidate(spadaAccountProvider);
          return refreshRes.sessionActive;
        },
        preSyncErrorMessage: () => refreshFailureMessage,
        onLoginPressed: () => startSpadaLoginFlow(
          context: context,
          ref: ref,
          site: account.site,
        ),
        onOpenBrowser: () => _openBrowser(account.site),
      );
      if (mounted && res != null && res.ok) {
        await ref.read(siteListProvider.notifier).refresh();
        ref.invalidate(spadaSiteProvider);
        ref.invalidate(spadaAccountProvider);
        invalidateSpadaAcademicProviders(ref, account.site.id);
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openCredentialsScreen(SiteProfile site) async {
    final tutorial = ref.read(tutorialProvider.notifier);
    tutorial.completeStep(TutorialStep.postTapCredentials);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CredentialsScreen(site: site),
      ),
    );
    if (mounted) {
      ref.invalidate(spadaAccountProvider);
      tutorial.recoverAfterSubpagePopped(
        TutorialStep.postCredLongPress,
        TutorialStep.postTapSetting,
      );
    }
  }

  Future<void> _openSettingsScreen(SiteProfile site) async {
    final tutorial = ref.read(tutorialProvider.notifier);
    tutorial.completeStep(TutorialStep.postTapSetting);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(site: site),
      ),
    );
    if (mounted) {
      tutorial.recoverAfterSubpagePopped(
        TutorialStep.postAutoSyncSwitch,
        TutorialStep.postTapProfileCard,
      );
    }
  }

  Future<void> _logoutSession(SpadaAccountSnapshot account) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.logoutDialogTitle),
        content: Text(l10n.logoutDialogDesc),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.logoutSessionBtn),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _loggingOut = true);
    try {
      SpadaSyncSessionManager.cancelActiveSync();
      ref.read(spadaSyncServiceProvider).cancelSite(account.site.id);
      BrowserScreen.resetCircuitBreaker(account.site.id);
      unawaited(WatchdogService.resetCircuitBreaker(account.site.id));
      final repo = ref.read(siteRepositoryProvider);
      await AccountSessionCleaner.clearAccountData(
        site: account.site,
        sites: repo,
        academic: ref.read(academicRepositoryProvider),
        notificationLogs: ref.read(notificationLogRepositoryProvider),
        notificationInbox: ref.read(notificationInboxRepositoryProvider),
        sessionLogs: ref.read(sessionLogRepositoryProvider),
        vault: ref.read(secureVaultProvider),
        clearCookies: true,
        clearWebViewCookies: true,
        markManualLogout: true,
        existingAvatarPathHint: account.avatarPath,
      );
      await repo.updateAuthStatus(account.site.id, AuthStatus.unknown);
      await ref.read(siteListProvider.notifier).refresh();
      await ref.read(serviceStatusProvider.notifier).reloadSitesIfRunning();
      ref.invalidate(spadaSiteProvider);
      ref.invalidate(spadaAccountProvider);
      invalidateSpadaAcademicProviders(ref, account.site.id);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.sessionLoggedOutSnack)),
      );
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  Future<void> _updateSecurityConfig(
    AppSecurityConfig Function(AppSecurityConfig cur) transform, {
    bool syncScreenFlag = false,
  }) async {
    final vault = ref.read(secureVaultProvider);
    var wasBiometric = false;
    final updated = await vault.updateSecurityConfig((cur) {
      wasBiometric = cur.biometricEnabled;
      return transform(cur);
    });
    if (updated.biometricEnabled && !wasBiometric) {
      try {
        await vault.writeLastUnlockedAtMs(vault.nowMs());
      } catch (_) {}
    } else if (!updated.biometricEnabled && wasBiometric) {
      try {
        await vault.clearLastUnlockedAtMs();
      } catch (_) {}
    }
    ref.invalidate(appSecurityConfigProvider);
    if (syncScreenFlag) {
      await ref
          .read(screenSecurityChannelProvider)
          .restore(globalFlagSecure: updated.globalFlagSecure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountAsync = ref.watch(spadaAccountProvider);
    final config =
        ref.watch(appSecurityConfigProvider).asData?.value ??
        const AppSecurityConfig();

    return SkeletonCascadeSwitcher(
      isLoading: accountAsync.isLoading && !accountAsync.hasValue,
      skeleton: const ProfilePageSkeleton(),
      child: accountAsync.when(
        skipLoadingOnReload: true,
        loading: () => const SizedBox.shrink(),
        error: (e, _) => StaggerCascadeItem(
          index: 0,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                context.l10n.failedLoadProfile(LogSanitizer.sanitizeError(e)),
              ),
            ),
          ),
        ),
        data: (account) {
        _maybeCacheAvatar(account);
        final site = account.site;
        final reducedMotion =
            MediaQuery.maybeDisableAnimationsOf(context) ?? false;
        final animDuration = reducedMotion
            ? const Duration(milliseconds: 1)
            : const Duration(milliseconds: 240);

        final l10n = context.l10n;
        final headerSubtitle = account.isLoggedIn
            ? (account.lastKeepAliveAt != null && account.lastKeepAliveAt! > 0
                ? l10n.lastCheckedLabel(
                    formatEpochReadable(account.lastKeepAliveAt!),
                  )
                : l10n.spadaSessionConnected)
            : l10n.signInForAutoSync;

        return SoftBounceRefreshScrollView(
          handoffToHeaderSpinner: false,
          triggerDistance: 56.0,
          onRefresh: () => _refreshProfileAndKeepAlive(account),
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            MediaQuery.paddingOf(context).top + 24,
            AppSpacing.lg,
            AppSpacing.navbarClearance(context),
          ),
          children: [
              Text(
                account.isLoggedIn
                    ? l10n.profileHeaderAccount
                    : l10n.profileHeaderLogin,
                style: AppTextStyles.homeBrandTitle.copyWith(
                  color: context.palette.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                headerSubtitle,
                style: AppTextStyles.bodyMedium.copyWith(
                  color: context.palette.textSecondary,
                ),
              ),
              const SizedBox(height: 20),

              // Kartu Identitas Terpusat: Avatar Besar + Nama (tanpa NIM & tanpa badge Sesi Aktif).
              // Saat pertama kali sinkron di latar dan identitas SPADA belum terisi,
              // tampilkan skeleton shimmer mewah sebagai indikator pemuatan.
              ListenableBuilder(
                listenable: Listenable.merge(<Listenable>[
                  SpadaSyncSessionManager.isRunning,
                  SpadaSyncSessionManager.isQuietSyncing,
                ]),
                builder: (context, _) {
                  final syncingProfile = _syncing ||
                      SpadaSyncSessionManager.isRunning.value ||
                      SpadaSyncSessionManager.isQuietSyncing.value;
                  final waitingIdentity = syncingProfile &&
                      account.isLoggedIn &&
                      (account.displayName == null ||
                          account.displayName!.trim().isEmpty);
                  return SkeletonCascadeSwitcher(
                    isLoading: waitingIdentity,
                    skeleton: const SpadaShimmer(
                      key: ValueKey<String>('profile-identity-skeleton'),
                      child: ProfileIdentityCardSkeleton(),
                    ),
                    child: StaggerCascadeItem(
                      index: 0,
                      child: SoftCard(
                        key: TutorialTargets.keyOf(
                          TutorialTargetId.profileDataCard,
                        ),
                        elevated: true,
                        radius: AppRadii.cardExtraLarge,
                        padding: const EdgeInsets.fromLTRB(20, 26, 20, 24),
                        onTap: account.isLoggedIn
                            ? () => _openProfileDetailScreen(account)
                            : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _buildCenteredAvatar(account),
                            const SizedBox(height: 14),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(
                                account.isLoggedIn
                                    ? account.profileDisplayName
                                    : l10n.pleaseSignInTitle,
                                textAlign: TextAlign.center,
                                maxLines: 3,
                                softWrap: true,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.sectionHeading.copyWith(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  height: 1.14,
                                  letterSpacing: -0.3,
                                  color: context.palette.textPrimary,
                                ),
                              ),
                            ),
                            if (account.isLoggedIn &&
                                account.username != null &&
                                account.username!.trim().isNotEmpty) ...[
                              const SizedBox(height: 5),
                              Text(
                                account.username!.trim(),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.bodyMedium.copyWith(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: 0.3,
                                  color: context.palette.textSecondary,
                                ),
                              ),
                            ],
                            if (!account.isLoggedIn) ...[
                              const SizedBox(height: 18),
                              SizedBox(
                                width: double.infinity,
                                child: PrimaryGradientButton(
                                  label: l10n.signInSpadaBtn,
                                  icon: AppIcons.navLoginFill,
                                  onPressed: () => startSpadaLoginFlow(
                                    context: context,
                                    ref: ref,
                                    site: site,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),

            const SizedBox(height: 18),

            // Kartu Kredensial -> membuka halaman khusus multi-kredensial (tanpa navbar)
            StaggerCascadeItem(
              index: 1,
              child: SoftCard(
              key: TutorialTargets.keyOf(
                TutorialTargetId.profileCredentialsRow,
              ),
              radius: AppRadii.cardRound,
              padding: const EdgeInsets.all(18),
              onTap: () => _openCredentialsScreen(site),
              child: Row(
                children: [
                  CategoryBadge(
                    icon: AppIcons.key,
                    color: context.palette.accentOrange,
                    size: 42,
                    iconSize: 20,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.credentialsTitle,
                          style: AppTextStyles.cardTitle.copyWith(
                            color: context.palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.credentialsSubtitle,
                          style: AppTextStyles.caption.copyWith(
                            color: context.palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppSvgIcon(
                    AppIcons.chevronRight,
                    size: 20,
                    color: context.palette.textSecondary,
                  ),
                ],
              ),
            ),
            ),

            const SizedBox(height: 16),

            // Kartu Setting (di atas Keamanan) -> membuka halaman Setting terpisah (tanpa navbar)
            StaggerCascadeItem(
              index: 2,
              child: SoftCard(
              key: TutorialTargets.keyOf(TutorialTargetId.profileSettingsRow),
              radius: AppRadii.cardRound,
              padding: const EdgeInsets.all(18),
              onTap: () => _openSettingsScreen(site),
              child: Row(
                children: [
                  CategoryBadge(
                    icon: AppIcons.settings,
                    color: context.palette.accentBlue,
                    size: 42,
                    iconSize: 20,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.settingsTitle,
                          style: AppTextStyles.cardTitle.copyWith(
                            color: context.palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.settingsSubtitleShort,
                          style: AppTextStyles.caption.copyWith(
                            color: context.palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppSvgIcon(
                    AppIcons.chevronRight,
                    size: 20,
                    color: context.palette.textSecondary,
                  ),
                ],
              ),
            ),
            ),

            const SizedBox(height: 16),

            // Kartu Keamanan model drawer slide-down ringkas tanpa teks berlebih
            StaggerCascadeItem(
              index: 3,
              child: SoftCard(
              radius: AppRadii.cardRound,
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () =>
                        setState(() => _securityExpanded = !_securityExpanded),
                    child: Row(
                      children: [
                        CategoryBadge(
                          icon: AppIcons.shield,
                          color: context.palette.accentPurple,
                          size: 42,
                          iconSize: 20,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.securityTitle,
                                style: AppTextStyles.cardTitle.copyWith(
                                  color: context.palette.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                l10n.securitySubtitle,
                                style: AppTextStyles.caption.copyWith(
                                  color: context.palette.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        AnimatedRotation(
                          turns: _securityExpanded ? 0.25 : 0.0,
                          duration: animDuration,
                          curve: Curves.easeOutCubic,
                          child: AppSvgIcon(
                            AppIcons.chevronRight,
                            size: 20,
                            color: context.palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedSize(
                    duration: animDuration,
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    clipBehavior: Clip.hardEdge,
                    child: _securityExpanded
                        ? Column(
                            children: [
                              const SizedBox(height: 14),
                              Divider(
                                height: 1,
                                color: context.palette.dividerSoft,
                              ),
                              const SizedBox(height: 4),
                              Theme(
                                data: Theme.of(context).copyWith(
                                  splashFactory: NoSplash.splashFactory,
                                  splashColor: Colors.transparent,
                                  highlightColor: Colors.transparent,
                                  hoverColor: Colors.transparent,
                                  focusColor: Colors.transparent,
                                ),
                                child: Column(
                                  children: [
                                    SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      tileColor: Colors.transparent,
                                      selectedTileColor: Colors.transparent,
                                      title: Text(
                                        l10n.biometricLockTitle,
                                        style: AppTextStyles.cardTitle.copyWith(
                                          color: context.palette.textPrimary,
                                        ),
                                      ),
                                      value: config.biometricEnabled,
                                      activeThumbColor: Colors.white,
                                      activeTrackColor:
                                          context.palette.accentBlue,
                                      onChanged: (v) => _updateSecurityConfig(
                                        (c) => c.copyWith(biometricEnabled: v),
                                      ),
                                    ),
                                    SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      tileColor: Colors.transparent,
                                      selectedTileColor: Colors.transparent,
                                      title: Text(
                                        l10n.blockScreenshotTitle,
                                        style: AppTextStyles.cardTitle.copyWith(
                                          color: context.palette.textPrimary,
                                        ),
                                      ),
                                      value: config.globalFlagSecure,
                                      activeThumbColor: Colors.white,
                                      activeTrackColor:
                                          context.palette.accentBlue,
                                      onChanged: (v) => _updateSecurityConfig(
                                        (c) => c.copyWith(globalFlagSecure: v),
                                        syncScreenFlag: true,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
            ),

            if (account.isLoggedIn) ...[
              const SizedBox(height: 22),
              StaggerCascadeItem(
                index: 4,
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: context.palette.isDark
                          ? const Color(0xFF1B2230)
                          : context.palette.dangerBg,
                      foregroundColor: context.palette.isDark
                          ? const Color(0xFFFF7593)
                          : context.palette.dangerFg,
                      side: context.palette.isDark
                          ? const BorderSide(
                              color: Color(0x52FB7185),
                              width: 1,
                            )
                          : BorderSide.none,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.cardRound),
                      ),
                      textStyle: AppTextStyles.cardTitle.copyWith(fontSize: 15),
                    ),
                    onPressed:
                        _loggingOut ? null : () => _logoutSession(account),
                    icon: AppSvgIcon(
                      AppIcons.logout,
                      size: 19,
                      color: context.palette.isDark
                          ? const Color(0xFFFF7593)
                          : context.palette.dangerFg,
                    ),
                    label: Text(
                      _loggingOut ? l10n.loggingOutBtn : l10n.logoutSessionBtn,
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
        },
      ),
    );
  }
}

