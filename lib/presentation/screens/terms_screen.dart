import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_icon_channel.dart';
import '../providers/app_providers.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';

enum _ConfirmAnimStage {
  idle,
  shrinkingLoading,
  successCheck,
}

/// Halaman Syarat & Ketentuan (S&K) serta identitas pengembang aplikasi.
///
/// Memiliki dua mode:
/// - [isOnboardingGate] == `true`: muncul wajib sebelum layar utama ketika
///   `termsAccepted` masih `false`. Tidak dapat ditutup/bypass sampai pengguna
///   mencentang persetujuan dan mengetuk lanjut.
/// - [isOnboardingGate] == `false`: dibuka dari Setting -> S&K; kotak centang
///   tampil terkunci tercentang dan tidak dapat dibatalkan.
class TermsScreen extends ConsumerStatefulWidget {
  const TermsScreen({
    super.key,
    this.isOnboardingGate = false,
  });

  final bool isOnboardingGate;

  @override
  ConsumerState<TermsScreen> createState() => _TermsScreenState();
}

class _TermsScreenState extends ConsumerState<TermsScreen> {
  static const String _repoDisplay = 'github.com/nanditosetyawan';
  static const String _repoUrl = 'https://github.com/nanditosetyawan';

  bool _checked = false;
  _ConfirmAnimStage _confirmStage = _ConfirmAnimStage.idle;

  @override
  void initState() {
    super.initState();
    final cfg = ref.read(appSecurityConfigProvider).value;
    if (cfg?.termsAccepted == true) {
      _checked = true;
    }
  }

  Future<void> _copyGithub() async {
    await Clipboard.setData(const ClipboardData(text: _repoUrl));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tautan GitHub disalin ke papan klip.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _confirmAgreement() async {
    if (!_checked || _confirmStage != _ConfirmAnimStage.idle) return;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    setState(() => _confirmStage = _ConfirmAnimStage.shrinkingLoading);

    var wroteTerms = false;
    try {
      final vault = ref.read(secureVaultProvider);
      final saveFuture = vault.updateSecurityConfig((current) {
        if (current.termsAccepted) return current;
        wroteTerms = true;
        return current.copyWith(
          termsAccepted: true,
          termsAcceptedAt: DateTime.now().millisecondsSinceEpoch,
        );
      });

      final minSpinDelay = reduceMotion
          ? const Duration(milliseconds: 20)
          : const Duration(milliseconds: 420);
      await Future.wait<void>([
        saveFuture.then((_) {}),
        Future<void>.delayed(minSpinDelay),
      ]);
      if (!mounted) return;

      setState(() => _confirmStage = _ConfirmAnimStage.successCheck);
      await Future<void>.delayed(
        reduceMotion
            ? const Duration(milliseconds: 20)
            : const Duration(milliseconds: 380),
      );
      if (!mounted) return;

      ref.invalidate(appSecurityConfigProvider);
      await ref.read(appSecurityConfigProvider.future).catchError(
            (_) => vault.readSecurityConfig(),
          );
    } catch (_) {
      if (mounted && !wroteTerms) {
        setState(() => _confirmStage = _ConfirmAnimStage.idle);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(appSecurityConfigProvider).value;
    final lockedAccepted =
        (config?.termsAccepted ?? false) && !widget.isOnboardingGate;
    final isChecked = lockedAccepted ? true : _checked;
    final topPadding = MediaQuery.paddingOf(context).top;
    final bottomPadding = MediaQuery.viewPaddingOf(context).bottom;
    final activeIconId =
        ref.watch(activeAppIconProvider).value ??
        config?.appIconId ??
        AppIconCatalog.defaultId;
    final activeIconAsset = AppIconCatalog.byId(activeIconId).assetPath;

    return PopScope(
      canPop: !widget.isOnboardingGate,
      child: Scaffold(
        backgroundColor: AppColors.bgCanvas,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.isOnboardingGate)
              const SoftSubPageHeader(title: 'S&K')
            else
              Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  topPadding + 22,
                  AppSpacing.lg,
                  14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Syarat & Ketentuan',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.displayTitle.copyWith(
                        fontSize: 23,
                        color: AppColors.inkDark,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Baca & setujui sebelum melanjutkan',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.bodyMedium.copyWith(
                        color: AppColors.textOnInput,
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xs,
                  AppSpacing.lg,
                  widget.isOnboardingGate
                      ? 12
                      : AppSpacing.subPageBottomPadding(context),
                ),
                children: [
                  _LegalPaperBlock(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: AppColors.portalBannerBorder,
                                  width: 1,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Image.asset(
                                activeIconAsset,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'SPADA UPNYK (Unofficial)',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.cardTitle.copyWith(
                                      fontSize: 15,
                                      color: AppColors.inkDark,
                                      height: 1.25,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Dikembangkan oleh Nandito Setyawan',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.bodyMedium.copyWith(
                                      fontSize: 12.5,
                                      color: AppColors.textOnInput,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Divider(height: 1, color: AppColors.dividerSoft),
                        const SizedBox(height: 12),
                        Semantics(
                          button: true,
                          label: 'Salin tautan GitHub $_repoDisplay',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _copyGithub,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                children: [
                                  const AppSvgIcon(
                                    AppIcons.github,
                                    size: 17,
                                    color: AppColors.inkDark,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      _repoDisplay,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.bodyMedium.copyWith(
                                        color: AppColors.inkDark,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _LegalPaperBlock(
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Ketentuan Penggunaan',
                          style: AppTextStyles.sectionHeading.copyWith(
                            color: AppColors.inkDark,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Aplikasi ini dibuat sebagai proyek pribadi (unofficial), '
                          'bukan berasal dari pihak resmi instansi terkait, dan '
                          'tidak diperuntukkan untuk tujuan komersial.',
                          style: AppTextStyles.body.copyWith(
                            color: AppColors.textPrimary,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Dilarang memperjual-belikan atau mendistribusikan ulang '
                          'aplikasi ini untuk kepentingan komersial tanpa izin '
                          'tertulis dari pengembang.',
                          style: AppTextStyles.body.copyWith(
                            color: AppColors.textPrimary,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Dengan mengunduh dan menggunakan aplikasi ini, Anda '
                          'menyetujui segala efek maupun akibat yang timbul dari '
                          'penggunaannya serta membebaskan kreator dari segala '
                          'bentuk tanggung jawab dan tuntutan.',
                          style: AppTextStyles.body.copyWith(
                            color: AppColors.textPrimary,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Divider(height: 1, color: AppColors.dividerSoft),
                        const SizedBox(height: 8),
                        _TermsCheckboxRow(
                          key: ValueKey<String>(
                            widget.isOnboardingGate
                                ? 'terms_gate_checkbox'
                                : 'terms_locked_checkbox',
                          ),
                          checked: isChecked,
                          locked: lockedAccepted,
                          onTap: lockedAccepted ||
                                  _confirmStage != _ConfirmAnimStage.idle
                              ? null
                              : () => setState(() => _checked = !_checked),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (widget.isOnboardingGate)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  8,
                  AppSpacing.lg,
                  bottomPadding + 16,
                ),
                child: _MorphingContinueButton(
                  key: const ValueKey<String>('terms_continue_button'),
                  enabled: isChecked,
                  stage: _confirmStage,
                  label: 'Setuju & Lanjutkan',
                  onPressed: _confirmAgreement,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LegalPaperBlock extends StatelessWidget {
  const _LegalPaperBlock({
    required this.padding,
    required this.child,
  });

  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.searchBorder, width: 1),
      ),
      padding: padding,
      child: child,
    );
  }
}

class _TermsCheckboxRow extends StatelessWidget {
  const _TermsCheckboxRow({
    super.key,
    required this.checked,
    required this.locked,
    required this.onTap,
  });

  final bool checked;
  final bool locked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final borderColor = checked ? AppColors.accentBlue : AppColors.textSecondary;
    final fillColor = checked ? AppColors.accentBlue : AppColors.surfaceCard;

    return Semantics(
      checked: checked,
      enabled: !locked,
      button: !locked,
      label: 'Persetujuan Syarat dan Ketentuan',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: locked ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                width: 21,
                height: 21,
                decoration: BoxDecoration(
                  color: fillColor,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: borderColor, width: 1.6),
                ),
                alignment: Alignment.center,
                child: AnimatedScale(
                  scale: checked ? 1.0 : 0.6,
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOutCubic,
                  child: checked
                      ? const AppSvgIcon(
                          AppIcons.check,
                          size: 12,
                          color: Colors.white,
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  locked
                      ? 'Saya telah membaca dan menyetujui S&K di atas.'
                      : 'Saya menyetujui S&K serta membebaskan kreator dari tanggung jawab.',
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MorphingContinueButton extends StatelessWidget {
  const _MorphingContinueButton({
    super.key,
    required this.enabled,
    required this.stage,
    required this.label,
    required this.onPressed,
  });

  final bool enabled;
  final _ConfirmAnimStage stage;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final dur = reduceMotion
        ? const Duration(milliseconds: 10)
        : const Duration(milliseconds: 260);
    final isIdle = stage == _ConfirmAnimStage.idle;
    final isLoading = stage == _ConfirmAnimStage.shrinkingLoading;
    final isSuccess = stage == _ConfirmAnimStage.successCheck;

    final Color bgColor;
    final Color borderColor;
    final Color fgColor;
    if (isSuccess) {
      bgColor = AppColors.deadlineSuccessText;
      borderColor = AppColors.deadlineSuccessText;
      fgColor = Colors.white;
    } else if (isLoading || enabled) {
      bgColor = AppColors.accentBlue;
      borderColor = AppColors.accentBlue;
      fgColor = Colors.white;
    } else {
      bgColor = AppColors.surfaceCard;
      borderColor = AppColors.progressTrack;
      fgColor = AppColors.textSecondary;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final targetWidth = isIdle ? constraints.maxWidth : 48.0;
        return Align(
          alignment: Alignment.centerRight,
          child: AnimatedContainer(
            duration: dur,
            curve: Curves.easeInOutCubic,
            width: targetWidth,
            height: 48,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(isIdle ? 12 : 24),
              border: Border.all(color: borderColor, width: 1.2),
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(isIdle ? 12 : 24),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: (enabled && isIdle) ? onPressed : null,
                child: Center(
                  child: AnimatedSwitcher(
                    duration: reduceMotion
                        ? const Duration(milliseconds: 10)
                        : const Duration(milliseconds: 200),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween<double>(begin: 0.78, end: 1.0)
                            .animate(animation),
                        child: child,
                      ),
                    ),
                    child: switch (stage) {
                      _ConfirmAnimStage.idle => Text(
                          label,
                          key: const ValueKey<String>('terms_btn_idle_label'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.cardTitle.copyWith(
                            fontSize: 15,
                            color: fgColor,
                          ),
                        ),
                      _ConfirmAnimStage.shrinkingLoading => const SizedBox(
                          key: ValueKey<String>('terms_btn_loading_spinner'),
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.3,
                            color: Colors.white,
                          ),
                        ),
                      _ConfirmAnimStage.successCheck => const AppSvgIcon(
                          key: ValueKey<String>('terms_btn_success_check'),
                          AppIcons.check,
                          size: 22,
                          color: Colors.white,
                        ),
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
