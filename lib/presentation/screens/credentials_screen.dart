import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/biometric_gate.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/site_credentials.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/site_repository.dart';
import '../providers/app_providers.dart';
import '../providers/service_status_provider.dart';
import '../providers/site_list_provider.dart';
import '../providers/spada_session_provider.dart';
import '../providers/tutorial_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_auth_dialogs.dart';
import 'browser_screen.dart';

/// Halaman pengelolaan multi-kredensial SPADA tanpa bottom navbar.
/// Mendukung penambahan beberapa akun NIM + Password serta memilih satu akun
/// default aktif untuk pemulihan sesi anti-logout.
class CredentialsScreen extends ConsumerStatefulWidget {
  const CredentialsScreen({super.key, required this.site});

  final SiteProfile site;

  @override
  ConsumerState<CredentialsScreen> createState() => _CredentialsScreenState();
}

class _CredentialsScreenState extends ConsumerState<CredentialsScreen> {
  SavedCredentialsBook _book = const SavedCredentialsBook();
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final book = await ref
          .read(siteRepositoryProvider)
          .readCredentialsBook(widget.site.id);
      if (!mounted) return;
      setState(() {
        _book = book;
        _loading = false;
      });
      ref
          .read(tutorialProvider.notifier)
          .updateCredentialsContext(hasSavedCredential: book.items.isNotEmpty);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = LogSanitizer.sanitizeError(e);
        _loading = false;
      });
    }
  }

  Future<void> _syncVaultSideEffects() async {
    BrowserScreen.resetCircuitBreaker(widget.site.id);
    final repo = ref.read(siteRepositoryProvider);
    final meta =
        await repo.readSessionMeta(widget.site.id) ?? <String, dynamic>{};
    // Jangan menimpa `meta['username']` milik sesi login yang sedang aktif:
    // memilih akun default di sini hanya mengatur kredensial untuk auto-login
    // berikutnya agar nama sesi lama tidak pernah menempel ke NIM baru.
    final nextMeta = <String, dynamic>{
      ...meta,
      'reauthAttempts': <int>[],
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    await repo.saveSessionMeta(widget.site.id, nextMeta);
    await ref.read(siteListProvider.notifier).refresh();
    ref.invalidate(spadaAccountProvider);
    await ref.read(serviceStatusProvider.notifier).reloadSitesIfRunning();
  }

  Future<void> _openAddDialog() async {
    if (_busy) return;
    final vault = ref.read(secureVaultProvider);
    final screenSec = ref.read(screenSecurityChannelProvider);
    final repo = ref.read(siteRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);

    final config = await vault.readSecurityConfig();
    await screenSec.enable();
    final tutorial = ref.read(tutorialProvider.notifier);
    final wasAddTutorialStep = _book.items.isEmpty &&
        ref.read(tutorialProvider).step == TutorialStep.postCredLongPress;
    if (wasAddTutorialStep) {
      tutorial.setPausedForModal(true);
    }

    SiteCredentials? created;
    try {
      if (!mounted) return;
      created = await showDialog<SiteCredentials>(
        context: context,
        builder: (_) => const _AddCredentialDialog(),
      );
    } finally {
      await screenSec.restore(globalFlagSecure: config.globalFlagSecure);
      if (mounted && wasAddTutorialStep) {
        tutorial.setPausedForModal(false);
        tutorial.completeStep(TutorialStep.postCredLongPress);
      }
    }

    if (created == null || !mounted) return;
    final trimmedNewUser = created.username.trim();
    final isOverwritingExisting =
        _book.items.any((c) => c.username.trim() == trimmedNewUser);
    if (isOverwritingExisting) {
      final gate = ref.read(biometricGateProvider);
      BiometricResult authStatus;
      try {
        authStatus = await gate.authenticate(
          reason:
              AppStrings.current.verifyToUpdateCred(trimmedNewUser),
        );
      } catch (_) {
        authStatus = BiometricResult.error;
      }
      if (!mounted) return;
      if (authStatus != BiometricResult.success) {
        messenger.showSnackBar(
          SnackBar(content: Text(_authFailureMessage(authStatus))),
        );
        return;
      }
    }
    setState(() => _busy = true);
    try {
      final makeDefault = _book.items.isEmpty;
      final updated = await repo.upsertCredentialAccount(
        widget.site.id,
        created,
        makeDefault: makeDefault,
      );
      await _syncVaultSideEffects();
      if (!mounted) return;
      setState(() => _book = updated);
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              AppStrings.current.failedSaveCred(LogSanitizer.sanitizeError(e)),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openFocusEditOverlay(
    SiteCredentials target,
    Rect cardRect,
  ) async {
    if (_busy) return;
    HapticFeedback.mediumImpact();
    final vault = ref.read(secureVaultProvider);
    final screenSec = ref.read(screenSecurityChannelProvider);
    final repo = ref.read(siteRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);

    final config = await vault.readSecurityConfig();
    await screenSec.enable();

    final wasDefault = _book.defaultUsername == target.username;
    final previewOnly = SiteCredentials(
      username: target.username,
      password: '',
      displayName: target.displayName,
      updatedAt: target.updatedAt,
    );
    var editAuthorized = false;

    Future<_EditAuthResult> authorizeEdit() async {
      final gate = ref.read(biometricGateProvider);
      BiometricResult status;
      try {
        status = await gate.authenticate(
          reason:
              AppStrings.current.verifyToEditCred(target.username),
        );
      } catch (_) {
        status = BiometricResult.error;
      }
      if (status != BiometricResult.success) {
        return (status: status, credentials: null);
      }
      final freshBook = await repo.readCredentialsBook(widget.site.id);
      final freshTarget = freshBook.items
              .where((c) => c.username == target.username)
              .firstOrNull ??
          target;
      editAuthorized = true;
      return (status: BiometricResult.success, credentials: freshTarget);
    }

    final wasCredLongPressStep =
        ref.read(tutorialProvider).step == TutorialStep.postCredLongPress;
    final tutorial = ref.read(tutorialProvider.notifier);
    if (wasCredLongPressStep) {
      tutorial.setPausedForModal(true);
    }
    SiteCredentials? edited;
    try {
      if (!mounted) return;
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      edited = await Navigator.of(context).push<SiteCredentials>(
        PageRouteBuilder<SiteCredentials>(
          opaque: false,
          barrierDismissible: false,
          transitionDuration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          reverseTransitionDuration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 170),
          pageBuilder: (routeCtx, animation, _) => _CredentialFocusBlurOverlay(
            previewCreds: previewOnly,
            selected: wasDefault,
            cardRect: cardRect,
            animation: animation,
            onAuthorizeEdit: authorizeEdit,
          ),
        ),
      );
    } finally {
      await screenSec.restore(globalFlagSecure: config.globalFlagSecure);
      if (mounted && wasCredLongPressStep) {
        tutorial.setPausedForModal(false);
        tutorial.completeStep(TutorialStep.postCredLongPress);
      }
    }

    if (!editAuthorized || edited == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final oldUser = target.username.trim();
      final newUser = edited.username.trim();
      SavedCredentialsBook updated;
      if (oldUser != newUser) {
        await repo.removeCredentialAccount(widget.site.id, oldUser);
        updated = await repo.upsertCredentialAccount(
          widget.site.id,
          SiteCredentials(
            username: newUser,
            password: edited.password,
            displayName: null,
            updatedAt: edited.updatedAt,
          ),
          makeDefault: wasDefault,
        );
      } else {
        updated = await repo.upsertCredentialAccount(
          widget.site.id,
          SiteCredentials(
            username: newUser,
            password: edited.password,
            displayName: target.displayName,
            updatedAt: edited.updatedAt,
          ),
          makeDefault: wasDefault,
        );
      }
      await _syncVaultSideEffects();
      if (!mounted) return;
      setState(() => _book = updated);
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              AppStrings.current.failedUpdateCred(
                LogSanitizer.sanitizeError(e),
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectDefault(String username) async {
    if (_busy || _book.defaultUsername == username) return;
    setState(() => _busy = true);
    try {
      final updated = await ref
          .read(siteRepositoryProvider)
          .setDefaultCredential(widget.site.id, username);
      await _syncVaultSideEffects();
      if (!mounted) return;
      setState(() => _book = updated);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeAccount(String username) async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.deleteUserTitle(username)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.l10n.delete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final updated = await ref
          .read(siteRepositoryProvider)
          .removeCredentialAccount(widget.site.id, username);
      await _syncVaultSideEffects();
      if (!mounted) return;
      setState(() => _book = updated);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: context.l10n.credentialsTitle,
            subtitle: context.l10n.credentialsSubtitle,
            backButtonKey: TutorialTargets.keyOf(
              TutorialTargetId.credentialsBackBtn,
            ),
            onBack: () {
              ref
                  .read(tutorialProvider.notifier)
                  .completeStep(TutorialStep.postBackFromCredentials);
              Navigator.of(context).maybePop();
            },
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
                KeyedSubtree(
                  key: (!_loading && _book.items.isEmpty)
                      ? TutorialTargets.keyOf(
                          TutorialTargetId.credentialsItemTarget,
                        )
                      : null,
                  child: _DashedAddCredentialCard(
                    onTap: _busy ? null : _openAddDialog,
                  ),
                ),
                const SizedBox(height: 18),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_error != null)
                  SoftCard(
                    radius: AppRadii.cardRound,
                    child: Row(
                      children: [
                        AppSvgIcon(
                          AppIcons.warning,
                          size: 20,
                          color: p.dangerFg,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _error!,
                            style: AppTextStyles.body.copyWith(
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _load,
                          child: Text(context.l10n.retry),
                        ),
                      ],
                    ),
                  )
                else if (_book.items.isNotEmpty)
                  for (var i = 0; i < _book.items.length; i++) ...[
                    if (i > 0) const SizedBox(height: 12),
                    _CredentialAccountTile(
                      key: i == 0
                          ? TutorialTargets.keyOf(
                              TutorialTargetId.credentialsItemTarget,
                            )
                          : null,
                      creds: _book.items[i],
                      selected:
                          _book.defaultUsername == _book.items[i].username,
                      onSelect: () {
                        if (i == 0 &&
                            ref.read(tutorialProvider).step ==
                                TutorialStep.postCredLongPress) {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                            SnackBar(
                              content: Text(
                                context.l10n.longPressCredHint,
                              ),
                            ),
                          );
                          return;
                        }
                        unawaited(_selectDefault(_book.items[i].username));
                      },
                      onDelete: () =>
                          unawaited(_removeAccount(_book.items[i].username)),
                      onLongPress: (rect) => unawaited(
                        _openFocusEditOverlay(_book.items[i], rect),
                      ),
                    ),
                  ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedAddCredentialCard extends StatelessWidget {
  const _DashedAddCredentialCard({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(AppRadii.cardRound);
    return CustomPaint(
      foregroundPainter: _DashedRRectPainter(
        color: p.textMuted,
        radius: AppRadii.cardRound,
      ),
      child: Material(
        color: p.surfaceCard,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 74),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: p.infoBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: AppSvgIcon(
                    AppIcons.plus,
                    size: 18,
                    color: p.isDark ? p.accentBlueFg : p.accentBlue,
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    context.l10n.tapToAddLabel,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.cardTitle.copyWith(
                      color: p.textSecondary,
                      fontSize: 15,
                    ),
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

class _DashedRRectPainter extends CustomPainter {
  _DashedRRectPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 1.6;
    const dashLen = 7.0;
    const gapLen = 5.0;
    final rect = Rect.fromLTWH(
      strokeWidth / 2,
      strokeWidth / 2,
      size.width - strokeWidth,
      size.height - strokeWidth,
    );
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = (dist + dashLen).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}

class _CredentialAccountTile extends StatelessWidget {
  const _CredentialAccountTile({
    super.key,
    required this.creds,
    required this.selected,
    required this.onSelect,
    required this.onDelete,
    this.onLongPress,
    this.highlightedPreview = false,
  });

  final SiteCredentials creds;
  final bool selected;
  final VoidCallback? onSelect;
  final VoidCallback? onDelete;
  final ValueChanged<Rect>? onLongPress;
  final bool highlightedPreview;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final duration =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 220);
    final outerRadius = selected
        ? const BorderRadius.only(
            topLeft: Radius.circular(12),
            topRight: Radius.circular(12),
            bottomLeft: Radius.circular(AppRadii.cardRound),
            bottomRight: Radius.circular(AppRadii.cardRound),
          )
        : BorderRadius.circular(AppRadii.cardRound);
    final shape = RoundedRectangleBorder(borderRadius: outerRadius);
    final hasDisplayName =
        creds.displayName != null && creds.displayName!.trim().isNotEmpty;

    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: p.surfaceCard,
        borderRadius: outerRadius,
        border: p.isDark ? Border.all(color: p.cardBorder, width: 1) : null,
        boxShadow: highlightedPreview
            ? p.floatingNavbarShadow
            : (selected ? p.elevatedCardShadow : p.cardShadow),
      ),
      child: Material(
        color: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: highlightedPreview ? null : onSelect,
          onLongPress: (highlightedPreview || onLongPress == null)
              ? null
              : () {
                  final box = context.findRenderObject() as RenderBox?;
                  if (box == null || !box.hasSize) return;
                  final origin = box.localToGlobal(Offset.zero);
                  onLongPress!(origin & box.size);
                },
          customBorder: shape,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween<double>(end: selected ? 1.0 : 0.0),
                duration: duration,
                curve: Curves.easeOutCubic,
                builder: (context, t, child) {
                  if (t <= 0.001) return const SizedBox.shrink();
                  return Align(
                    alignment: Alignment.topCenter,
                    heightFactor: t,
                    child: CustomPaint(
                      painter: _TopPelisirPainter(
                        color: p.inkDark.withValues(alpha: t),
                        earDrop: 14 * t,
                      ),
                      child: Opacity(opacity: t, child: child),
                    ),
                  );
                },
                child: const _TopPelisirLabel(),
              ),
              AnimatedPadding(
                duration: duration,
                curve: Curves.easeOutCubic,
                padding: EdgeInsets.fromLTRB(
                  18,
                  selected ? 16 : 15,
                  10,
                  selected ? 16 : 15,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            hasDisplayName
                                ? creds.displayName!.trim()
                                : context.l10n.unknownLabel,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.cardTitle.copyWith(
                              fontSize: 15,
                              height: 1.25,
                              color: hasDisplayName
                                  ? p.textPrimary
                                  : p.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 2),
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
                    if (!highlightedPreview) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: context.l10n.deleteCredSemantic(
                          creds.username,
                        ),
                        onPressed: onDelete,
                        icon: AppSvgIcon(
                          AppIcons.trash,
                          size: 18,
                          color: p.dangerFg,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Label pelisir hitam rata kiri di sisi atas kartu akun default.
class _TopPelisirLabel extends StatelessWidget {
  const _TopPelisirLabel();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 7, 18, 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          'Default',
          style: AppTextStyles.caption.copyWith(
            color: p.isDark ? p.bgCanvas : p.onAccentWhite,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.25,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}

class _TopPelisirPainter extends CustomPainter {
  const _TopPelisirPainter({
    required this.color,
    required this.earDrop,
  });

  final Color color;
  final double earDrop;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final w = size.width;
    final h = size.height;
    final r = earDrop.clamp(0.0, w * 0.25);

    // Hanya menggambar pelisir penuh di sisi atas + bahu lengkung kecil
    // pada sudut kiri-kanan atas tanpa menyentuh sisi samping maupun bawah card.
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(w, 0)
      ..lineTo(w, h + r)
      ..quadraticBezierTo(w, h, w - r, h)
      ..lineTo(r, h)
      ..quadraticBezierTo(0, h, 0, h + r)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _TopPelisirPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.earDrop != earDrop;
}

class _AddCredentialDialog extends StatefulWidget {
  const _AddCredentialDialog();

  @override
  State<_AddCredentialDialog> createState() => _AddCredentialDialogState();
}

class _AddCredentialDialogState extends State<_AddCredentialDialog> {
  final _formKey = GlobalKey<FormState>();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SoftCard(
          elevated: true,
          radius: AppRadii.cardRound,
          padding: const EdgeInsets.all(22),
          child: SingleChildScrollView(
            child: AutofillGroup(
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.addCredentialTitle,
                      style: AppTextStyles.sectionHeading.copyWith(
                        fontSize: 18,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _userCtrl,
                      autofocus: true,
                      autofillHints: const [AutofillHints.username],
                      decoration: InputDecoration(
                        labelText: context.l10n.nimLabel,
                        hintText: context.l10n.enterSpadaNim,
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? context.l10n.requiredField
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _passCtrl,
                      obscureText: _obscure,
                      autofillHints: const [AutofillHints.password],
                      decoration: InputDecoration(
                        labelText: context.l10n.passwordLabel,
                        hintText: context.l10n.enterPasswordHint,
                        suffixIcon: IconButton(
                          tooltip: _obscure
                              ? context.l10n.showPassword
                              : context.l10n.hidePassword,
                          onPressed: () =>
                              setState(() => _obscure = !_obscure),
                          icon: AppSvgIcon(
                            _obscure ? AppIcons.eye : AppIcons.eyeOff,
                            size: 18,
                            color: p.textOnInput,
                          ),
                        ),
                      ),
                      validator: (v) => (v == null || v.isEmpty)
                          ? context.l10n.requiredField
                          : null,
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(context.l10n.cancel),
                        ),
                        const SizedBox(width: 8),
                        PrimaryGradientButton(
                          label: context.l10n.save,
                          onPressed: () {
                            if (!_formKey.currentState!.validate()) return;
                            Navigator.pop(
                              context,
                              SiteCredentials(
                                username: _userCtrl.text.trim(),
                                password: _passCtrl.text,
                                updatedAt:
                                    DateTime.now().millisecondsSinceEpoch,
                              ),
                            );
                          },
                        ),
                      ],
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

typedef _EditAuthResult = ({
  BiometricResult status,
  SiteCredentials? credentials,
});

String _authFailureMessage(BiometricResult status) => switch (status) {
      BiometricResult.unavailable =>
        AppStrings.current.enableDeviceLockHint,
      BiometricResult.cancelled || BiometricResult.failed =>
        AppStrings.current.authCancelledOrFailed,
      BiometricResult.error =>
        AppStrings.current.authUnavailableNow,
      BiometricResult.success => '',
    };

/// Overlay fokus blur ala WhatsApp iOS saat pengguna menekan lama kartu akun:
/// - Tahap 1: latar belakang abu-abu tipis blur transparan, kartu terpilih
///   terangkat terhighlight, dan tombol melayang `Edit` muncul di dekat kartu.
///   Ketuk area blur di luar kartu & tombol Edit langsung menutup overlay.
/// - Tahap 2 (saat `Edit` diketuk): wajib verifikasi kunci layar OS (PIN,
///   pola, sandi, atau biometrik) secara fail-closed sebelum sandi dimuat
///   dan pop-up edit sederhana ditampilkan.
class _CredentialFocusBlurOverlay extends StatefulWidget {
  const _CredentialFocusBlurOverlay({
    required this.previewCreds,
    required this.selected,
    required this.cardRect,
    required this.animation,
    required this.onAuthorizeEdit,
  });

  final SiteCredentials previewCreds;
  final bool selected;
  final Rect cardRect;
  final Animation<double> animation;
  final Future<_EditAuthResult> Function() onAuthorizeEdit;

  @override
  State<_CredentialFocusBlurOverlay> createState() =>
      _CredentialFocusBlurOverlayState();
}

class _CredentialFocusBlurOverlayState
    extends State<_CredentialFocusBlurOverlay> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  bool _editing = false;
  bool _verified = false;
  bool _verifying = false;
  bool _obscure = true;
  String? _authNotice;
  String? _verifiedDisplayName;

  @override
  void initState() {
    super.initState();
    // Password TIDAK pernah dimuat ke controller sebelum verifikasi OS sukses.
    _userCtrl = TextEditingController(text: widget.previewCreds.username);
    _passCtrl = TextEditingController();
    _verifiedDisplayName = widget.previewCreds.displayName;
  }

  @override
  void dispose() {
    _passCtrl.clear();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  void _dismiss() {
    if (_verifying) return;
    Navigator.of(context).pop();
  }

  Future<void> _handleEditTap() async {
    if (_verifying || _editing) return;
    setState(() {
      _verifying = true;
      _authNotice = null;
    });
    _EditAuthResult auth;
    try {
      auth = await widget.onAuthorizeEdit();
    } catch (_) {
      auth = (status: BiometricResult.error, credentials: null);
    }
    if (!mounted) return;
    if (auth.status == BiometricResult.success && auth.credentials != null) {
      final verified = auth.credentials!;
      _userCtrl.text = verified.username;
      _passCtrl.text = verified.password;
      _verifiedDisplayName = verified.displayName;
      setState(() {
        _verifying = false;
        _verified = true;
        _editing = true;
        _authNotice = null;
      });
      return;
    }
    _passCtrl.clear();
    setState(() {
      _verifying = false;
      _verified = false;
      _editing = false;
      _authNotice = _authFailureMessage(auth.status);
    });
  }

  void _saveEdit() {
    if (!_verified || !_editing) return;
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      SiteCredentials(
        username: _userCtrl.text.trim(),
        password: _passCtrl.text,
        displayName: _verifiedDisplayName,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screen = media.size;
    final safeTop = media.padding.top + 16.0;
    final safeBottom = media.padding.bottom + 16.0;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final curved = CurvedAnimation(
      parent: widget.animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final flyCurve = CurvedAnimation(
      parent: widget.animation,
      curve: Curves.easeOutBack,
      reverseCurve: Curves.easeInCubic,
    );

    // Hitung posisi kartu & tombol Edit fly agar selalu muat aman di semua layar.
    const menuHeight = 50.0;
    const menuGap = 10.0;
    final cardWidth =
        widget.cardRect.width.clamp(220.0, screen.width - AppSpacing.lg * 2);
    final cardLeft =
        widget.cardRect.left.clamp(AppSpacing.lg, screen.width - cardWidth - AppSpacing.lg);
    final maxCardTop = (screen.height - safeBottom - widget.cardRect.height)
        .clamp(safeTop, screen.height);
    final cardTop = widget.cardRect.top.clamp(safeTop, maxCardTop);
    final spaceBelow =
        screen.height - safeBottom - (cardTop + widget.cardRect.height);
    final placeMenuBelow = spaceBelow >= menuHeight + menuGap + 8.0;
    final menuTop = placeMenuBelow
        ? (cardTop + widget.cardRect.height + menuGap)
        : (cardTop - menuHeight - menuGap).clamp(safeTop, screen.height - safeBottom - menuHeight);

    return PopScope(
      canPop: !_verifying,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: AnimatedBuilder(
          animation: curved,
          builder: (context, child) {
            final blurSigma = 10.5 * curved.value;
            final tintAlpha = 0.22 * curved.value;
            return Stack(
              fit: StackFit.expand,
              children: [
                // Latar abu-abu tipis agak transparan + blur frosted glass.
                // Ketuk bebas di mana saja di luar kartu/tombol/pop-up menutup mode blur.
                Positioned.fill(
                  child: GestureDetector(
                    key: const ValueKey<String>('credential-blur-backdrop'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _dismiss,
                    child: BackdropFilter(
                      filter: ImageFilter.blur(
                        sigmaX: blurSigma,
                        sigmaY: blurSigma,
                      ),
                      child: ColoredBox(
                        color: context.isDarkMode
                            ? Colors.black.withValues(alpha: tintAlpha * 2.1)
                            : context.palette.textPrimary.withValues(
                                alpha: tintAlpha,
                              ),
                      ),
                    ),
                  ),
                ),
                if (child != null) child,
              ],
            );
          },
          child: (_verified && _editing)
              ? _buildEditPopupStage(
                  context: context,
                  viewInsetsBottom: media.viewInsets.bottom,
                  reduceMotion: reduceMotion,
                )
              : _buildHighlightFlyStage(
                  cardLeft: cardLeft,
                  cardTop: cardTop,
                  cardWidth: cardWidth,
                  menuTop: menuTop,
                  placeMenuBelow: placeMenuBelow,
                  flyCurve: flyCurve,
                  fadeCurve: curved,
                  reduceMotion: reduceMotion,
                ),
        ),
      ),
    );
  }

  Widget _buildHighlightFlyStage({
    required double cardLeft,
    required double cardTop,
    required double cardWidth,
    required double menuTop,
    required bool placeMenuBelow,
    required Animation<double> flyCurve,
    required Animation<double> fadeCurve,
    required bool reduceMotion,
  }) {
    final cardHighlight = GestureDetector(
      key: const ValueKey<String>('credential-highlighted-card'),
      behavior: HitTestBehavior.opaque,
      // Ketuk pada kartu yang sedang disorot TIDAK membatalkan mode blur.
      onTap: () {},
      child: _CredentialAccountTile(
        creds: widget.previewCreds,
        selected: widget.selected,
        onSelect: null,
        onDelete: null,
        highlightedPreview: true,
      ),
    );

    final p = context.palette;
    final editFlyButton = Container(
      constraints: const BoxConstraints(minWidth: 132, minHeight: 48),
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: p.isDark ? Border.all(color: p.borderSubtle, width: 1) : null,
        boxShadow: p.floatingNavbarShadow,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey<String>('credential-fly-edit-button'),
          onTap: _verifying ? null : _handleEditTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_verifying)
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.textPrimary,
                    ),
                  )
                else
                  AppSvgIcon(
                    AppIcons.edit,
                    size: 18,
                    color: p.textPrimary,
                  ),
                const SizedBox(width: 10),
                Text(
                  _verifying
                      ? context.l10n.verifyingLabel
                      : context.l10n.editLabel,
                  style: AppTextStyles.cardTitle.copyWith(
                    fontSize: 15,
                    color: p.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final authNoticeBanner = _authNotice == null
        ? null
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: Container(
              key: const ValueKey<String>('credential-auth-notice'),
              width: cardWidth,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: p.surfaceElevated,
                borderRadius: BorderRadius.circular(AppRadii.card),
                border: p.isDark
                    ? Border.all(color: p.borderSubtle, width: 1)
                    : null,
                boxShadow: p.cardShadow,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: AppSvgIcon(
                      AppIcons.warning,
                      size: 16,
                      color: p.dangerFg,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _authNotice!,
                      style: AppTextStyles.caption.copyWith(
                        color: p.dangerFg,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );

    final menuAndNotice = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: placeMenuBelow
          ? [
              editFlyButton,
              if (authNoticeBanner != null) ...[
                const SizedBox(height: 8),
                authNoticeBanner,
              ],
            ]
          : [
              if (authNoticeBanner != null) ...[
                authNoticeBanner,
                const SizedBox(height: 8),
              ],
              editFlyButton,
            ],
    );

    return Stack(
      children: [
        Positioned(
          left: cardLeft,
          top: cardTop,
          width: cardWidth,
          child: reduceMotion
              ? cardHighlight
              : ScaleTransition(
                  scale: Tween<double>(begin: 0.985, end: 1.02)
                      .animate(flyCurve),
                  child: cardHighlight,
                ),
        ),
        Positioned(
          left: cardLeft,
          top: placeMenuBelow ? menuTop : null,
          bottom: placeMenuBelow
              ? null
              : (MediaQuery.sizeOf(context).height - cardTop + 10.0)
                  .clamp(16.0, MediaQuery.sizeOf(context).height),
          child: reduceMotion
              ? menuAndNotice
              : FadeTransition(
                  opacity: fadeCurve,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.86, end: 1.0)
                        .animate(flyCurve),
                    alignment: placeMenuBelow
                        ? Alignment.topLeft
                        : Alignment.bottomLeft,
                    child: menuAndNotice,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildEditPopupStage({
    required BuildContext context,
    required double viewInsetsBottom,
    required bool reduceMotion,
  }) {
    final popup = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SoftCard(
          key: const ValueKey<String>('credential-edit-popup'),
          elevated: true,
          radius: AppRadii.cardExtraLarge,
          padding: const EdgeInsets.fromLTRB(18, 16, 20, 20),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header sederhana dengan ikon silang minimalis di kiri atas.
                Row(
                  children: [
                    MinimalDialogCloseButton(
                      key: const ValueKey<String>('credential-edit-close'),
                      onPressed: _dismiss,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        context.l10n.editCredentialTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.sectionHeading.copyWith(
                          fontSize: 17,
                          color: context.palette.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _userCtrl,
                  autofillHints: const [AutofillHints.username],
                  decoration: InputDecoration(
                    labelText: context.l10n.nimLabel,
                    hintText: context.l10n.enterSpadaNim,
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? context.l10n.requiredField
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _passCtrl,
                  obscureText: _obscure,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: context.l10n.passwordLabel,
                    hintText: context.l10n.enterPasswordHint,
                    suffixIcon: IconButton(
                      tooltip: _obscure
                          ? context.l10n.showPassword
                          : context.l10n.hidePassword,
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: AppSvgIcon(
                        _obscure ? AppIcons.eye : AppIcons.eyeOff,
                        size: 18,
                        color: context.palette.textOnInput,
                      ),
                    ),
                  ),
                  validator: (v) => (v == null || v.isEmpty)
                      ? context.l10n.requiredField
                      : null,
                ),
                const SizedBox(height: 18),
                PrimaryGradientButton(
                  label: context.l10n.save,
                  onPressed: _saveEdit,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return AnimatedPadding(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.fromLTRB(
        20,
        MediaQuery.paddingOf(context).top + 20,
        20,
        viewInsetsBottom + MediaQuery.paddingOf(context).bottom + 20,
      ),
      child: Center(
        child: SingleChildScrollView(child: popup),
      ),
    );
  }
}
