import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/site_credentials.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/site_repository.dart';
import '../../engine/background/http_form_reauth_runner.dart';
import '../../engine/background/keep_alive_worker.dart';
import '../../engine/moodle/account_session_cleaner.dart';
import '../../engine/moodle/spada_avatar_helper.dart';
import '../../engine/moodle/spada_sync_service.dart';
import '../../engine/notifications/local_notification_service.dart';
import '../providers/app_providers.dart';
import '../providers/service_status_provider.dart';
import '../providers/site_list_provider.dart';
import '../providers/spada_session_provider.dart';
import '../screens/browser_screen.dart';
import 'app_icon.dart';
import 'soft_components.dart';
import 'spada_sync_dialog.dart';

/// Provider uji/produksi untuk runner auto-login HTTP di foreground.
///
/// TIDAK memakai `.autoDispose` karena dipanggil lewat `ref.read` lintas celah
/// async `await` (`readCredentials` + `GET`/`POST` + redirect Moodle);
/// `.autoDispose` akan menutup `Dio` sebelum request selesai.
final spadaAutoLoginRunnerProvider = Provider<HttpFormReauthRunner>((ref) {
  final dio = TlsTrustHelper.createConfiguredDio();
  ref.onDispose(() => dio.close(force: true));
  return HttpFormReauthRunner(
    sites: ref.watch(siteRepositoryProvider),
    circuitBreaker: BrowserScreen.sharedBreaker,
    dio: dio,
    logs: ref.watch(sessionLogRepositoryProvider),
    freshClientPerAttempt: true,
  );
});

/// Tombol silang minimalis di kanan atas pop-up tanpa perubahan warna/splash saat ditekan.
class MinimalDialogCloseButton extends StatelessWidget {
  const MinimalDialogCloseButton({
    super.key,
    required this.onPressed,
    this.tooltip,
  });

  final VoidCallback onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Tooltip(
      message: tooltip ?? context.l10n.close,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: AppSvgIcon(
              AppIcons.close,
              size: 18,
              color: p.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Pop-up terpadu saat pengguna mencoba membuka fitur atau sinkronisasi SPADA
/// sebelum masuk akun.
Future<void> showSpadaLoginRequiredDialog({
  required BuildContext context,
  required WidgetRef ref,
  required SiteProfile site,
  String? targetUrl,
  bool openTargetAfterLogin = false,
}) async {
  if (!context.mounted) return;
  final palette = AppPalette.of(context);
  final proceedToLogin = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierColor: palette.barrierScrim,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: SoftCard(
            elevated: true,
            backgroundColor: p.surfaceElevated,
            radius: AppRadii.cardRound,
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Align(
                  alignment: Alignment.topRight,
                  child: MinimalDialogCloseButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                  ),
                ),
                AppSvgIcon(
                  AppIcons.lock,
                  size: 40,
                  color: p.accentBlueFg,
                ),
                const SizedBox(height: 14),
                Text(
                  dialogContext.l10n.spadaInactiveTitle,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.sectionHeading.copyWith(
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  dialogContext.l10n.pleaseLoginFirst,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: p.textSecondary,
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: PrimaryGradientButton(
                    label: dialogContext.l10n.loginAction,
                    icon: AppIcons.navLoginFill,
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  if (proceedToLogin == true && context.mounted) {
    await startSpadaLoginFlow(
      context: context,
      ref: ref,
      site: site,
      targetUrl: targetUrl,
      openTargetAfterLogin: openTargetAfterLogin,
    );
  }
}

/// Alur login terpadu SPADA:
/// - Jika sudah ada kredensial tersimpan, tampilkan pop-up dropdown Ant Design
///   (menampilkan nama + NIM tanpa password), lalu tombol `Lanjut` langsung
///   login otomatis + sinkronisasi penuh tanpa membuka form web manual.
/// - Jika belum ada kredensial (atau memilih masuk manual), buka `BrowserScreen`.
Future<void> startSpadaLoginFlow({
  required BuildContext context,
  required WidgetRef ref,
  required SiteProfile site,
  String? targetUrl,
  bool openTargetAfterLogin = false,
}) async {
  final repo = ref.read(siteRepositoryProvider);
  SavedCredentialsBook book = const SavedCredentialsBook();
  try {
    book = await repo.readCredentialsBook(site.id);
  } catch (_) {}

  if (!context.mounted) return;

  if (book.items.isEmpty) {
    await _openWebLoginAndSync(
      context: context,
      ref: ref,
      site: site,
      targetUrl: targetUrl,
      manualLoginMode: true,
    );
    return;
  }

  final palette = AppPalette.of(context);
  final choice = await showDialog<({bool openWeb, String? username})>(
    context: context,
    barrierDismissible: true,
    barrierColor: palette.barrierScrim,
    builder: (_) => _AntSavedLoginDialog(book: book),
  );

  if (choice == null || !context.mounted) return;
  if (choice.openWeb || choice.username == null) {
    await _openWebLoginAndSync(
      context: context,
      ref: ref,
      site: site,
      targetUrl: targetUrl,
      manualLoginMode: true,
    );
    return;
  }

  final chosenUser = choice.username!.trim();
  final prevMeta = await repo.readSessionMeta(site.id);
  final prevUser = prevMeta?['username']?.toString().trim() ?? '';
  final switchingAccount =
      (prevUser.isNotEmpty && prevUser != chosenUser) ||
          prevMeta?['manualLogout'] == true;
  if (switchingAccount) {
    // Bersihkan seluruh data akun lama (cookie, avatar, matkul/tugas/presensi,
    // alarm OS, wsToken, dan metadata) agar perpindahan akun 100% bersih.
    await AccountSessionCleaner.clearAccountData(
      site: site,
      sites: repo,
      academic: ref.read(academicRepositoryProvider),
      notificationLogs: ref.read(notificationLogRepositoryProvider),
      notificationInbox: ref.read(notificationInboxRepositoryProvider),
      sessionLogs: ref.read(sessionLogRepositoryProvider),
      vault: ref.read(secureVaultProvider),
      clearCookies: true,
      clearWebViewCookies: true,
      nextUsername: chosenUser,
    );
    invalidateSpadaAcademicProviders(ref, site.id);
  }
  final updatedBook = await repo.setDefaultCredential(site.id, chosenUser);
  final latestSite = (await repo.getById(site.id)) ?? site;
  BrowserScreen.resetCircuitBreaker(latestSite.id);

  if (!context.mounted) return;

  final runner = ref.read(spadaAutoLoginRunnerProvider);
  final statusNotifier = ref.read(serviceStatusProvider.notifier);
  final siteListNotifier = ref.read(siteListProvider.notifier);

  var fallbackToWeb = false;
  String? autoLoginFailure;

  final outcome = await runSpadaSyncWithDialog(
    context: context,
    ref: ref,
    site: latestSite,
    forceFullScan: true,
    onBeforeSyncCancellable: (setStage, cancelToken) async {
      setStage(
        SpadaSyncProgress(
          stage: SpadaSyncStage.connecting,
          message: AppStrings.current.loggingInSpada,
          detail: AppStrings.current.accountLabel(
            updatedBook.defaultUsername ?? choice.username ?? '',
          ),
        ),
      );
      final authRes = await runner.reauthenticate(
        latestSite,
        cancelToken: cancelToken,
      );
      if (cancelToken.isCancelled) return false;
      if (authRes.isSuccess) {
        await _syncAfterHttpAutoLogin(
          repo: repo,
          site: latestSite,
          username: chosenUser,
        );
        unawaited(
          LocalNotificationService.instance
              .cancelManualActionRequired(latestSite.id),
        );
        await siteListNotifier.refresh();
        ref.invalidate(spadaSiteProvider);
        ref.invalidate(spadaAccountProvider);
        await statusNotifier.refresh();
        return true;
      }
      if (authRes.status == HttpFormReauthStatus.captchaRequired ||
          authRes.status == HttpFormReauthStatus.unsupportedForm ||
          authRes.status == HttpFormReauthStatus.circuitOpen) {
        fallbackToWeb = true;
        return false;
      }
      // Kembalikan status situs ke unknown bila gagal login dari keadaan keluar
      // agar pengguna dapat langsung mencoba akun lain tanpa status macet.
      if (latestSite.authStatus != AuthStatus.active) {
        try {
          await repo.updateAuthStatus(latestSite.id, AuthStatus.unknown);
          await siteListNotifier.refresh();
        } catch (_) {}
      }
      autoLoginFailure = authRes.message.isNotEmpty
          ? AppStrings.current.autoLoginFailedWithMsg(
              chosenUser,
              authRes.message,
            )
          : AppStrings.current.autoLoginFailedGeneric(chosenUser);
      return false;
    },
    preSyncErrorMessage: () => autoLoginFailure,
    suppressModalOnBeforeSyncAbort: () => fallbackToWeb,
    onLoginPressed: () => _openWebLoginAndSync(
      context: context,
      ref: ref,
      site: latestSite,
      targetUrl: targetUrl,
      manualLoginMode: false,
    ),
  );

  if (fallbackToWeb && context.mounted) {
    await _openWebLoginAndSync(
      context: context,
      ref: ref,
      site: latestSite,
      targetUrl: targetUrl,
      manualLoginMode: false,
    );
  } else if (outcome != null && outcome.ok && context.mounted) {
    await siteListNotifier.refresh();
    invalidateSpadaAcademicProviders(ref, latestSite.id);
    unawaited(statusNotifier.reloadSitesIfRunning());
    if (openTargetAfterLogin && targetUrl != null && context.mounted) {
      final freshSite = (await repo.getById(latestSite.id)) ?? latestSite;
      if (!context.mounted) return;
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => BrowserScreen(
            site: freshSite,
            initialUrl: targetUrl,
            manualLoginMode: false,
          ),
        ),
      );
    }
  }
}

Future<void> _syncAfterHttpAutoLogin({
  required SiteRepository repo,
  required SiteProfile site,
  required String username,
}) async {
  final meta = await repo.readSessionMeta(site.id) ?? <String, dynamic>{};
  await repo.saveSessionMeta(site.id, <String, dynamic>{
    ...meta,
    'username': username,
    'manualLogout': false,
    'reauthAttempts': <int>[],
    'lastKeepAliveAt': DateTime.now().millisecondsSinceEpoch,
    'updatedAt': DateTime.now().millisecondsSinceEpoch,
  });

  final freshName = meta['displayName']?.toString().trim();
  if (freshName != null && freshName.isNotEmpty) {
    await repo.attachDisplayNameToCredential(site.id, username, freshName);
  }

  // Bila halaman /my/ belum memuat nama/avatar saat reauth, segarkan secara
  // non-blocking di latar agar sinkronisasi utama langsung berjalan tanpa jeda.
  if (freshName == null || freshName.isEmpty) {
    unawaited(() async {
      final dio = TlsTrustHelper.createConfiguredDio()
        ..options.connectTimeout = const Duration(seconds: 6)
        ..options.receiveTimeout = const Duration(seconds: 8);
      try {
        final ka = KeepAliveWorker(repo, dio: dio);
        await ka.ping(site);
        final refreshedMeta = await repo.readSessionMeta(site.id);
        final name = refreshedMeta?['displayName']?.toString().trim();
        if (name != null && name.isNotEmpty) {
          await repo.attachDisplayNameToCredential(site.id, username, name);
        }
        final avatarUrl = refreshedMeta?['avatarUrl']?.toString().trim();
        if (avatarUrl != null && avatarUrl.isNotEmpty) {
          await SpadaAvatarHelper.syncAvatarToLocalCache(
            site: site,
            sites: repo,
            avatarUrl: avatarUrl,
          );
        }
      } catch (_) {
      } finally {
        dio.close(force: true);
      }
    }());
  }
}

Future<void> _openWebLoginAndSync({
  required BuildContext context,
  required WidgetRef ref,
  required SiteProfile site,
  String? targetUrl,
  bool manualLoginMode = false,
}) async {
  final authenticated = await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => BrowserScreen(
        site: site,
        initialUrl: targetUrl ?? 'https://spada.upnyk.ac.id/login/index.php',
        manualLoginMode: manualLoginMode,
      ),
    ),
  );
  if (!context.mounted) return;
  await ref.read(siteListProvider.notifier).refresh();
  final freshSite = await ref.read(siteRepositoryProvider).getById(site.id) ?? site;
  if (!context.mounted) return;
  await syncIfMissingAfterBrowserReturn(
    context: context,
    ref: ref,
    site: freshSite,
    authenticated: authenticated ?? false,
  );
  if ((authenticated ?? false) && context.mounted) {
    unawaited(ref.read(serviceStatusProvider.notifier).reloadSitesIfRunning());
  }
}

class _AntSavedLoginDialog extends StatefulWidget {
  const _AntSavedLoginDialog({required this.book});

  final SavedCredentialsBook book;

  @override
  State<_AntSavedLoginDialog> createState() => _AntSavedLoginDialogState();
}

class _AntSavedLoginDialogState extends State<_AntSavedLoginDialog> {
  late String _selectedUsername;
  bool _dropdownOpen = false;

  @override
  void initState() {
    super.initState();
    _selectedUsername = widget.book.selectedDefault?.username ??
        widget.book.items.first.username;
  }

  SiteCredentials get _selectedCred => widget.book.items.firstWhere(
        (c) => c.username == _selectedUsername,
        orElse: () => widget.book.items.first,
      );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final animDur = reducedMotion
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 200);
    final selected = _selectedCred;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SoftCard(
          elevated: true,
          backgroundColor: p.surfaceElevated,
          radius: AppRadii.cardRound,
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Align(
                  alignment: Alignment.topRight,
                  child: MinimalDialogCloseButton(
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                AppSvgIcon(
                  AppIcons.key,
                  size: 38,
                  color: p.accentBlueFg,
                ),
                const SizedBox(height: 12),
                Text(
                  context.l10n.signInSpadaDialogTitle,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.sectionHeading.copyWith(
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  context.l10n.pickSavedAccountSub,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: p.textSecondary,
                  ),
                ),
                const SizedBox(height: 18),

                _AntSelectTrigger(
                  creds: selected,
                  isOpen: _dropdownOpen,
                  animDuration: animDur,
                  onTap: () => setState(() => _dropdownOpen = !_dropdownOpen),
                ),

                AnimatedSize(
                  duration: animDur,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  clipBehavior: Clip.hardEdge,
                  child: _dropdownOpen
                      ? Container(
                          margin: const EdgeInsets.only(top: 6),
                          constraints: const BoxConstraints(maxHeight: 196),
                          decoration: BoxDecoration(
                            color: p.surfaceCard,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: p.borderSubtle,
                              width: 1,
                            ),
                            boxShadow: p.elevatedCardShadow,
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: ListView(
                              shrinkWrap: true,
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              children: [
                                for (final item in widget.book.items)
                                  _AntDropdownOptionRow(
                                    creds: item,
                                    selected:
                                        item.username == _selectedUsername,
                                    onTap: () => setState(() {
                                      _selectedUsername = item.username;
                                      _dropdownOpen = false;
                                    }),
                                  ),
                              ],
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),

                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: PrimaryGradientButton(
                    label: context.l10n.proceed,
                    onPressed: () => Navigator.of(context).pop((
                      openWeb: false,
                      username: _selectedUsername,
                    )),
                  ),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: () => Navigator.of(context).pop((
                    openWeb: true,
                    username: null,
                  )),
                  child: Text(context.l10n.useAnotherAccount),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AntSelectTrigger extends StatelessWidget {
  const _AntSelectTrigger({
    required this.creds,
    required this.isOpen,
    required this.animDuration,
    required this.onTap,
  });

  final SiteCredentials creds;
  final bool isOpen;
  final Duration animDuration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = creds.displayName?.trim();
    final hasName = name != null && name.isNotEmpty;

    return Semantics(
      button: true,
      label: hasName
          ? context.l10n.accountWithNimSemantic(name, creds.username)
          : context.l10n.nimSemantic(creds.username),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: animDuration,
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: p.surfaceInput,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isOpen ? p.accentBlueFg : p.borderSubtle,
              width: isOpen ? 1.5 : 1.0,
            ),
            boxShadow: isOpen
                ? <BoxShadow>[
                    BoxShadow(
                      color: p.accentBlueFg.withValues(alpha: 0.16),
                      spreadRadius: 3,
                      blurRadius: 0,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hasName ? name : context.l10n.unknownLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.cardTitle.copyWith(
                        fontSize: 14,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      creds.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption.copyWith(
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: isOpen ? 0.25 : 0.0,
                duration: animDurSafe(animDuration),
                child: AppSvgIcon(
                  AppIcons.chevronRight,
                  size: 18,
                  color: isOpen ? p.accentBlueFg : p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Duration animDurSafe(Duration d) => d;
}

class _AntDropdownOptionRow extends StatelessWidget {
  const _AntDropdownOptionRow({
    required this.creds,
    required this.selected,
    required this.onTap,
  });

  final SiteCredentials creds;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = creds.displayName?.trim();
    final hasName = name != null && name.isNotEmpty;

    return Material(
      color: selected ? p.infoBg : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hasName ? name : context.l10n.unknownLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.cardTitle.copyWith(
                        fontSize: 13.5,
                        color: selected ? p.infoFg : p.textPrimary,
                      ),
                    ),
                    Text(
                      creds.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption.copyWith(
                        color: selected ? p.infoFg : p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: AppSvgIcon(
                    AppIcons.checkLarge,
                    size: 16,
                    color: p.infoFg,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

