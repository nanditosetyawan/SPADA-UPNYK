import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_tokens.dart';
import '../../data/models/spada_user_profile.dart';
import '../providers/spada_session_provider.dart';
import '../providers/tutorial_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';

/// Halaman Data Diri mahasiswa (tanpa bottom navbar) yang menampilkan seluruh
/// atribut profil dari akun SPADA: identitas, kontak/alamat, data pribadi,
/// serta aktivitas login, dengan dukungan tarik-ke-bawah untuk memuat ulang.
class ProfileDetailScreen extends ConsumerStatefulWidget {
  const ProfileDetailScreen({
    super.key,
    required this.initialAccount,
  });

  final SpadaAccountSnapshot initialAccount;

  @override
  ConsumerState<ProfileDetailScreen> createState() =>
      _ProfileDetailScreenState();
}

class _ProfileDetailScreenState extends ConsumerState<ProfileDetailScreen> {
  SpadaUserProfile? _profile;
  bool _loading = false;
  String? _error;
  String? _syncNotice;
  Timer? _tutorialRevealTimer;
  bool _initialRevealScheduled = false;

  @override
  void initState() {
    super.initState();
    _profile = widget.initialAccount.profileDetails;
    unawaited(
      _loadFromSpada(silentIfCached: _profile != null, isInitialLoad: true),
    );
  }

  @override
  void dispose() {
    _tutorialRevealTimer?.cancel();
    super.dispose();
  }

  void _scheduleTutorialRevealIfReady() {
    if (_initialRevealScheduled || !mounted) return;
    _initialRevealScheduled = true;
    final cur = ref.read(tutorialProvider);
    if (cur.step != TutorialStep.postBackFromProfileDetail ||
        !cur.pausedForModal) {
      return;
    }
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final settle = reduceMotion
        ? const Duration(milliseconds: 30)
        : const Duration(milliseconds: 320);
    _tutorialRevealTimer = Timer(settle, () {
      if (!mounted) return;
      final latest = ref.read(tutorialProvider);
      if (latest.step == TutorialStep.postBackFromProfileDetail &&
          latest.pausedForModal) {
        ref.read(tutorialProvider.notifier).setPausedForModal(false);
      }
    });
  }

  Future<void> _loadFromSpada({
    bool silentIfCached = false,
    bool isInitialLoad = false,
  }) async {
    if (!silentIfCached && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final fetched = await ref
          .read(spadaProfileServiceProvider)
          .fetchProfile(widget.initialAccount.site);
      if (!mounted) return;
      if (fetched != null) {
        setState(() {
          _profile = fetched;
          _error = null;
          _syncNotice = null;
        });
        ref.invalidate(spadaAccountProvider);
      } else if (_profile == null) {
        setState(() {
          _error =
              'Server SPADA sedang tidak merespons. Coba muat ulang beberapa saat lagi.';
        });
      } else {
        setState(() {
          _syncNotice =
              'Server SPADA sedang tidak merespons · menampilkan data tersimpan.';
        });
      }
    } catch (_) {
      if (!mounted) return;
      if (_profile == null) {
        setState(() {
          _error = 'Gagal menghubungi server SPADA.';
        });
      } else {
        setState(() {
          _syncNotice =
              'Gagal menghubungi server SPADA · menampilkan data tersimpan.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        if (isInitialLoad) {
          _scheduleTutorialRevealIfReady();
        }
      }
    }
  }

  Widget _buildAvatar(SpadaAccountSnapshot account) {
    final p = context.palette;
    final bytes = account.avatarBytes;
    final path = account.avatarPath;

    Widget fallback() {
      return Container(
        width: 76,
        height: 76,
        decoration: BoxDecoration(
          color: p.accentBlue,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: AppSvgIcon(
          AppIcons.navProfileFill,
          size: 32,
          color: p.onAccentWhite,
        ),
      );
    }

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodedPx = (76 * dpr).round().clamp(76, 304);

    Widget img() {
      if (bytes != null && bytes.isNotEmpty) {
        return ClipOval(
          child: Image.memory(
            bytes,
            width: 76,
            height: 76,
            cacheWidth: decodedPx,
            cacheHeight: decodedPx,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback(),
          ),
        );
      }
      if (path != null && path.isNotEmpty) {
        return ClipOval(
          child: Image.file(
            File(path),
            width: 76,
            height: 76,
            cacheWidth: decodedPx,
            cacheHeight: decodedPx,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback(),
          ),
        );
      }
      return fallback();
    }

    return Container(
      width: 84,
      height: 84,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.isDark ? Colors.transparent : p.bgCanvas,
        shape: BoxShape.circle,
        boxShadow: p.isDark ? null : p.cardShadow,
      ),
      alignment: Alignment.center,
      child: img(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final account = ref.watch(spadaAccountProvider).asData?.value ??
        widget.initialAccount;
    final profile = _profile ?? account.profileDetails;
    final displayName =
        profile?.fullName?.trim().isNotEmpty == true
            ? profile!.fullName!.trim()
            : account.profileDisplayName;
    final grouped = profile?.groupedFields ??
        const <SpadaProfileSection, List<SpadaProfileField>>{};

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: 'Data Diri',
            subtitle: 'Informasi akun SPADA',
            backButtonKey: TutorialTargets.keyOf(
              TutorialTargetId.profileDetailBackBtn,
            ),
            onBack: () {
              ref
                  .read(tutorialProvider.notifier)
                  .completeStep(TutorialStep.postBackFromProfileDetail);
              Navigator.of(context).maybePop();
            },
          ),
          Expanded(
            child: RefreshIndicator(
              color: p.isDark ? p.accentBlueFg : p.accentBlue,
              backgroundColor: p.surfaceCard,
              onRefresh: () => _loadFromSpada(silentIfCached: true),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xs,
                  AppSpacing.lg,
                  AppSpacing.subPageBottomPadding(context),
                ),
                children: [
                  SoftCard(
                    elevated: true,
                    radius: AppRadii.cardExtraLarge,
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _buildAvatar(account),
                        const SizedBox(height: 12),
                        Text(
                          displayName,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.sectionHeading.copyWith(
                            fontSize: 18.5,
                            height: 1.18,
                            color: p.textPrimary,
                          ),
                        ),
                        if (profile?.email != null &&
                            profile!.email!.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            profile.email!,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption.copyWith(
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_syncNotice != null) ...[
                    SoftCard(
                      radius: AppRadii.card,
                      backgroundColor: p.warningBg,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          AppSvgIcon(
                            AppIcons.warning,
                            size: 16,
                            color: p.warningFg,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _syncNotice!,
                              style: AppTextStyles.caption.copyWith(
                                color: p.warningFg,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (_loading && grouped.isEmpty)
                    SoftCard(
                      radius: AppRadii.cardRound,
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(strokeWidth: 2.5),
                            const SizedBox(height: 12),
                            Text(
                              'Mengambil data diri dari SPADA...',
                              style: AppTextStyles.caption.copyWith(
                                color: p.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (grouped.isEmpty)
                    SoftCard(
                      radius: AppRadii.cardRound,
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            _error ?? 'Data diri belum tersedia.',
                            textAlign: TextAlign.center,
                            style: AppTextStyles.body.copyWith(
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 14),
                          FilledButton(
                            onPressed: _loading ? null : () => _loadFromSpada(),
                            child: const Text('Muat Ulang'),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    for (final entry in grouped.entries) ...[
                      _ProfileSectionCard(
                        title: entry.key.label,
                        fields: entry.value,
                      ),
                      const SizedBox(height: 14),
                    ],
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        'Menampilkan seluruh kolom yang terisi pada profil SPADA Anda.',
                        textAlign: TextAlign.center,
                        style: AppTextStyles.caption.copyWith(
                          color: p.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileSectionCard extends StatelessWidget {
  const _ProfileSectionCard({
    required this.title,
    required this.fields,
  });

  final String title;
  final List<SpadaProfileField> fields;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SoftCard(
      radius: AppRadii.cardRound,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppTextStyles.caption.copyWith(
              fontWeight: FontWeight.w600,
              color: p.textSecondary,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < fields.length; i++) ...[
            if (i > 0) Divider(height: 1, color: p.dividerSoft),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    fields[i].label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption.copyWith(
                      color: p.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    fields[i].value,
                    softWrap: true,
                    style: AppTextStyles.cardTitle.copyWith(
                      fontSize: 14.5,
                      height: 1.32,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

