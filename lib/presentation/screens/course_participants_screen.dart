import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
import '../../data/models/course_participant.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../engine/moodle/spada_sync_service.dart';
import '../providers/academic_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_skeleton.dart';
import 'browser_screen.dart';

enum _ParticipantRoleFilter { all, teacher, student }

/// Halaman daftar partisipan mata kuliah SPADA (`/user/index.php?id=...`)
/// bergaya Soft-UI Editorial (anti-slop):
/// - Bilah pencarian identik dengan Home (`PillSearchBar` / 05 GLOW).
/// - Segmented filter editorial tenang tanpa bentuk pill generik; angka jumlah
///   mungil hanya muncul mulus pada segmen yang sedang dipilih.
/// - Avatar bulat selalu rata tengah vertikal secara dinamis mengikuti tinggi
///   kartu, dan ketukan pada foto profil membuka pratinjau kotak tanpa frame
///   dengan tombol silang sederhana.
/// - Status akses terakhir diberi kode warna keterbaruan (<=24 jam hijau,
///   beberapa hari merah, sudah lama / belum pernah abu-abu).
class CourseParticipantsScreen extends ConsumerStatefulWidget {
  const CourseParticipantsScreen({
    super.key,
    required this.site,
    required this.course,
  });

  final SiteProfile site;
  final SiteCourse course;

  @override
  ConsumerState<CourseParticipantsScreen> createState() =>
      _CourseParticipantsScreenState();
}

class _CourseParticipantsScreenState
    extends ConsumerState<CourseParticipantsScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _query = '';
  _ParticipantRoleFilter _roleFilter = _ParticipantRoleFilter.all;
  bool _refreshing = false;

  ({SiteProfile site, int remoteCourseId, String courseName}) get _providerKey =>
      (
        site: widget.site,
        remoteCourseId: widget.course.remoteCourseId,
        courseName: widget.course.fullname,
      );

  String get _participantsWebUrl {
    final uri = Uri.tryParse(widget.site.baseUrl);
    if (uri == null || !uri.hasAuthority) return widget.course.viewUrl;
    return '${uri.scheme}://${uri.authority}/user/index.php?id=${widget.course.remoteCourseId}';
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  String get _cleanCourseSubtitle {
    return widget.course.fullname
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#039;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll(RegExp(r'\s*\(\s*\d{4,6}\s*\)\s*$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      SpadaSyncService.clearAuthImageCacheForSite(widget.site.id);
      ref.invalidate(spadaAuthImageBytesProvider);
      final _ =
          await ref.refresh(courseParticipantsProvider(_providerKey).future);
    } catch (_) {
      // Kesalahan ditangani oleh tampilan AsyncValue di build().
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _openBrowser(String url, {bool refreshAfter = false}) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: widget.site, initialUrl: url),
      ),
    );
    BrowserScreen.takeLastVisitedUrls(widget.site.id);
    if (mounted && refreshAfter) {
      await _refresh();
    }
  }

  List<CourseParticipant> _filterAndSort(List<CourseParticipant> raw) {
    final q = _query.trim().toLowerCase();
    final filtered = raw.where((p) {
      if (_roleFilter == _ParticipantRoleFilter.teacher && !p.isTeacher) {
        return false;
      }
      if (_roleFilter == _ParticipantRoleFilter.student && p.isTeacher) {
        return false;
      }
      if (q.isEmpty) return true;
      return p.displayName.toLowerCase().contains(q) ||
          p.roleLabel.toLowerCase().contains(q) ||
          p.groupLabel.toLowerCase().contains(q);
    }).toList();

    // Dosen ditampilkan di urutan atas, disusul mahasiswa sesuai urutan SPADA.
    filtered.sort((a, b) {
      if (a.isTeacher != b.isTeacher) return a.isTeacher ? -1 : 1;
      return 0;
    });
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final participantsAsync =
        ref.watch(courseParticipantsProvider(_providerKey));
    final p = context.palette;
    final l10n = context.l10n;
    final isLoading = participantsAsync.isLoading || _refreshing;

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: l10n.participantsTitle,
            subtitle: _cleanCourseSubtitle,
            trailing: SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: l10n.refreshParticipantsTooltip,
              busy: isLoading,
              spinWhenBusy: true,
              onPressed: isLoading ? null : _refresh,
            ),
          ),
          Expanded(
            child: SkeletonCascadeSwitcher(
              isLoading: participantsAsync.isLoading && !participantsAsync.hasValue,
              skeleton: const _ParticipantsLoadingSkeleton(),
              child: participantsAsync.when(
                skipLoadingOnReload: true,
                loading: () => const SizedBox.shrink(),
                error: (err, _) => StaggerCascadeItem(
                  index: 0,
                  child: _ParticipantsStateView(
                    icon: AppIcons.info,
                    iconBg: p.dangerBg,
                    iconFg: p.dangerFg,
                    title: l10n.failedLoadParticipants,
                    message: '$err',
                    primaryLabel: l10n.retry,
                    onPrimary: _refresh,
                  ),
                ),
                data: (res) {
                  if (res.authExpired) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: _ParticipantsStateView(
                        icon: AppIcons.lock,
                        iconBg: p.warningBg,
                        iconFg: p.warningFg,
                        title: l10n.spadaSessionExpiredTitle,
                        message:
                            res.errorMessage ?? l10n.reloginToViewParticipants,
                        primaryLabel: l10n.openSpada,
                        onPrimary: () => _openBrowser(
                          _participantsWebUrl,
                          refreshAfter: true,
                        ),
                      ),
                    );
                  }
                  if (!res.ok || res.report == null) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: _ParticipantsStateView(
                        icon: AppIcons.info,
                        iconBg: p.dangerBg,
                        iconFg: p.dangerFg,
                        title: l10n.participantsUnavailable,
                        message: res.errorMessage ?? l10n.spadaReadError,
                        primaryLabel: l10n.retry,
                        onPrimary: _refresh,
                        secondaryLabel: l10n.openInSpadaPortal,
                        onSecondary: () => _openBrowser(_participantsWebUrl),
                      ),
                    );
                  }

                final report = res.report!;
                final visible = _filterAndSort(report.participants);
                final showRoleFilters =
                    report.teacherCount > 0 && report.studentCount > 0;

                return SoftBounceRefreshScrollView(
                  handoffToHeaderSpinner: true,
                  onRefresh: _refresh,
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xs,
                    AppSpacing.lg,
                    AppSpacing.subPageBottomPadding(context),
                  ),
                  children: [
                    if (report.participants.isNotEmpty) ...[
                      StaggerCascadeItem(
                        index: 0,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: PillSearchBar(
                            key: const ValueKey<String>(
                              'participants-pill-search-bar',
                            ),
                            controller: _searchCtrl,
                            focusNode: _searchFocusNode,
                            hintText: l10n.searchParticipantsHint,
                            onChanged: (v) => setState(() => _query = v),
                            onClear: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (showRoleFilters)
                        StaggerCascadeItem(
                          index: 1,
                          child: _RoleSegmentedBar(
                            selected: _roleFilter,
                            allCount: report.participants.length,
                            teacherCount: report.teacherCount,
                            studentCount: report.studentCount,
                            onChanged: (next) =>
                                setState(() => _roleFilter = next),
                          ),
                        )
                      else
                        StaggerCascadeItem(
                          index: 1,
                          child: Text(
                            l10n.totalParticipantsFound(report.totalFound),
                            style: AppTextStyles.sectionMetaTag.copyWith(
                              fontSize: 11.5,
                              color: p.textSecondary,
                            ),
                          ),
                        ),
                      const SizedBox(height: 14),
                    ],
                    if (report.participants.isEmpty)
                      StaggerCascadeItem(
                        index: 0,
                        child: _ParticipantSurfaceCard(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.noParticipantsTitle,
                                style: AppTextStyles.cardTitle.copyWith(
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                l10n.noParticipantsDesc,
                                style: AppTextStyles.body.copyWith(
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextButton(
                                onPressed: () =>
                                    _openBrowser(_participantsWebUrl),
                                child: Text(l10n.openInSpadaPortal),
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (visible.isEmpty)
                      StaggerCascadeItem(
                        index: 2,
                        child: _ParticipantSurfaceCard(
                          padding: const EdgeInsets.all(18),
                          child: Text(
                            l10n.noParticipantSearchMatch(_query),
                            style: AppTextStyles.body.copyWith(
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      )
                    else
                      for (var pi = 0; pi < visible.length; pi++)
                        StaggerCascadeItem(
                          index: 2 + pi,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _ParticipantCard(
                              site: widget.site,
                              participant: visible[pi],
                            ),
                          ),
                        ),
                  ],
                );
              },
            ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ParticipantSurfaceCard extends StatelessWidget {
  const _ParticipantSurfaceCard({
    required this.child,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(AppRadii.card);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xFF171E2C) : p.surfaceCard,
        borderRadius: radius,
        border: p.isDark
            ? null
            : Border.all(color: p.portalBannerBorder, width: 1),
        boxShadow: p.isDark ? p.cardShadow : null,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Bilah segmen editorial tenang pengganti pill chip generik:
/// - Jalur cekung netral ber-radius `14px` (berbeda dari kapsul search bar).
/// - Segmen aktif terangkat pada permukaan putih dengan transisi halus.
/// - Angka jumlah mungil (`10px` DM Mono) hanya muncul halus saat segmen
///   dipilih menggunakan `AnimatedSize` + `AnimatedOpacity`.
class _RoleSegmentedBar extends StatelessWidget {
  const _RoleSegmentedBar({
    required this.selected,
    required this.allCount,
    required this.teacherCount,
    required this.studentCount,
    required this.onChanged,
  });

  final _ParticipantRoleFilter selected;
  final int allCount;
  final int teacherCount;
  final int studentCount;
  final ValueChanged<_ParticipantRoleFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final l10n = context.l10n;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xFF131926) : p.trackEmpty,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            Expanded(
              child: _RoleSegmentTab(
                key: const ValueKey<String>('role_seg_all'),
                label: l10n.all,
                count: allCount,
                selected: selected == _ParticipantRoleFilter.all,
                reducedMotion: reducedMotion,
                onTap: () => onChanged(_ParticipantRoleFilter.all),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _RoleSegmentTab(
                key: const ValueKey<String>('role_seg_teacher'),
                label: l10n.roleLecturer,
                count: teacherCount,
                selected: selected == _ParticipantRoleFilter.teacher,
                reducedMotion: reducedMotion,
                onTap: () => onChanged(_ParticipantRoleFilter.teacher),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _RoleSegmentTab(
                key: const ValueKey<String>('role_seg_student'),
                label: l10n.roleStudent,
                count: studentCount,
                selected: selected == _ParticipantRoleFilter.student,
                reducedMotion: reducedMotion,
                onTap: () => onChanged(_ParticipantRoleFilter.student),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleSegmentTab extends StatelessWidget {
  const _RoleSegmentTab({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.reducedMotion,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final bool reducedMotion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dur =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 220);
    final radius = BorderRadius.circular(10);
    return Semantics(
      button: true,
      selected: selected,
      label: selected ? '$label ($count)' : label,
      child: AnimatedContainer(
        duration: dur,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected
              ? (p.isDark ? const Color(0xFF222B3E) : p.surfaceCard)
              : Colors.transparent,
          borderRadius: radius,
          border: (!p.isDark && selected)
              ? Border.all(color: p.portalBannerBorder, width: 1)
              : null,
          boxShadow: selected && !p.isDark
              ? <BoxShadow>[
                  BoxShadow(
                    color: p.inkDark.withValues(alpha: 0.05),
                    offset: const Offset(0, 2),
                    blurRadius: 8,
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 38),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: AnimatedDefaultTextStyle(
                        duration: dur,
                        curve: Curves.easeOutCubic,
                        style: AppTextStyles.caption.copyWith(
                          fontSize: 12.5,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? p.textPrimary : p.textSecondary,
                        ),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: selected ? 1.0 : 0.0),
                      duration: dur,
                      curve: Curves.easeOutCubic,
                      builder: (context, factor, child) {
                        if (factor <= 0.01) return const SizedBox.shrink();
                        return ClipRect(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: factor.clamp(0.0, 1.0),
                            child: Opacity(
                              opacity: factor.clamp(0.0, 1.0),
                              child: child,
                            ),
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          '$count',
                          key: ValueKey<String>('seg_count_${label}_$count'),
                          maxLines: 1,
                          style: AppTextStyles.sectionMetaTag.copyWith(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: p.accentBlueFg,
                            height: 1.0,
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
      ),
    );
  }
}

class _ParticipantCard extends StatelessWidget {
  const _ParticipantCard({
    required this.site,
    required this.participant,
  });

  final SiteProfile site;
  final CourseParticipant participant;

  Color _resolveRecencyColor(AppPalette p) => switch (participant.activityRecency) {
        ParticipantActivityRecency.recent => p.deadlineSuccessText,
        ParticipantActivityRecency.moderate => p.dangerFg,
        ParticipantActivityRecency.stale => p.textSecondary,
      };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isTeacher = participant.isTeacher;
    final recencyColor = _resolveRecencyColor(p);

    return _ParticipantSurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _ParticipantAvatar(site: site, participant: participant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      participant.displayName,
                      style: AppTextStyles.cardTitle.copyWith(
                        fontSize: 14.5,
                        height: 1.25,
                        color: p.textPrimary,
                      ),
                    ),
                    if (isTeacher)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: p.isDark
                              ? const Color(0xFF1A315A)
                              : p.infoBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          participant.roleLabel,
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: p.isDark
                                ? const Color(0xFF85C1FF)
                                : p.infoFg,
                          ),
                        ),
                      )
                    else
                      Text(
                        participant.roleLabel,
                        style: AppTextStyles.caption.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: p.isDark
                              ? const Color(0xFF93A4BE)
                              : p.textSecondary,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppSvgIcon(
                          AppIcons.usersGroup,
                          size: 13,
                          color: p.textSecondary,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            participant.groupLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption.copyWith(
                              fontSize: 12,
                              color: p.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppSvgIcon(
                          AppIcons.clock,
                          size: 13,
                          color: recencyColor,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            participant.lastAccessLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption.copyWith(
                              fontSize: 12,
                              fontWeight: participant.activityRecency ==
                                      ParticipantActivityRecency.stale
                                  ? FontWeight.w500
                                  : FontWeight.w600,
                              color: recencyColor,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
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

class _ParticipantAvatar extends ConsumerWidget {
  const _ParticipantAvatar({
    required this.site,
    required this.participant,
  });

  final SiteProfile site;
  final CourseParticipant participant;

  Future<void> _openAvatarLightbox(
    BuildContext context,
    Uint8List previewBytes,
  ) async {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: context.l10n.closeAvatarPreview,
      barrierColor: Colors.black.withValues(alpha: 0.82),
      transitionDuration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      transitionBuilder: (ctx, anim, _, child) {
        if (reducedMotion) return child;
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.9, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (dialogCtx, _, __) {
        return _FramelessSquareAvatarLightbox(
          site: site,
          fullResUrl: participant.fullResAvatarUrl ?? participant.avatarUrl!,
          fallbackBytes: previewBytes,
          onClose: () => Navigator.of(dialogCtx).pop(),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final placeholder = _EmptyAvatarCircle(isTeacher: participant.isTeacher);
    if (!participant.hasCustomAvatar) {
      return placeholder;
    }
    final bytesAsync = ref.watch(
      spadaAuthImageBytesProvider((site: site, url: participant.avatarUrl!)),
    );
    return bytesAsync.when(
      loading: () => placeholder,
      error: (_, __) => placeholder,
      data: (bytes) {
        if (bytes == null || bytes.isEmpty) return placeholder;
        final raw = Uint8List.fromList(bytes);
        return Semantics(
          button: true,
          label: context.l10n.zoomPhotoOf(participant.displayName),
          child: GestureDetector(
            key: ValueKey<String>(
              'participant_avatar_${participant.userId ?? participant.displayName}',
            ),
            onTap: () => _openAvatarLightbox(context, raw),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color:
                      participant.isTeacher ? p.portalIconRing : p.dividerSoft,
                  width: 1.5,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.memory(
                raw,
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => placeholder,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Pratinjau foto profil kotak penuh tanpa bingkai/kartu dengan tombol silang
/// sederhana di kanan atas. Menampilkan byte pratinjau seketika lalu menukar
/// mulus ke resolusi penuh `/f3` (512px) saat selesai dimuat.
class _FramelessSquareAvatarLightbox extends ConsumerWidget {
  const _FramelessSquareAvatarLightbox({
    required this.site,
    required this.fullResUrl,
    required this.fallbackBytes,
    required this.onClose,
  });

  final SiteProfile site;
  final String fullResUrl;
  final Uint8List fallbackBytes;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fullAsync =
        ref.watch(spadaAuthImageBytesProvider((site: site, url: fullResUrl)));
    final loaded = fullAsync.asData?.value;
    final activeBytes =
        (loaded != null && loaded.isNotEmpty)
            ? Uint8List.fromList(loaded)
            : fallbackBytes;
    final side = (MediaQuery.sizeOf(context).shortestSide - 48)
        .clamp(200.0, 360.0);

    return SafeArea(
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onClose,
              child: Center(
                child: GestureDetector(
                  onTap: () {},
                  child: SizedBox(
                    width: side,
                    height: side,
                    child: Image.memory(
                      activeBytes,
                      key: const ValueKey<String>('avatar_lightbox_image'),
                      width: side,
                      height: side,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 12,
            right: 16,
            child: Tooltip(
              message: context.l10n.close,
              child: Material(
                color: Colors.black.withValues(alpha: 0.45),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey<String>('avatar_lightbox_close'),
                  onTap: onClose,
                  child: const SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: AppSvgIcon(
                        AppIcons.close,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyAvatarCircle extends StatelessWidget {
  const _EmptyAvatarCircle({required this.isTeacher});

  final bool isTeacher;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: p.isDark
            ? (isTeacher ? null : const Color(0xFF222B3D))
            : (isTeacher ? p.infoBg : p.bgCanvas),
        gradient: (p.isDark && isTeacher)
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  Color(0xFF21427A),
                  Color(0xFF18305C),
                ],
              )
            : null,
        shape: BoxShape.circle,
        border: p.isDark
            ? null
            : Border.all(
                color: isTeacher ? p.portalIconRing : p.portalBannerBorder,
                width: 1,
              ),
      ),
      alignment: Alignment.center,
      child: AppSvgIcon(
        AppIcons.userAvatar,
        size: 20,
        color: p.isDark
            ? (isTeacher ? const Color(0xFF93C5FD) : const Color(0xFF94A3B8))
            : (isTeacher ? p.infoFg : p.textMuted),
      ),
    );
  }
}

class _ParticipantsStateView extends StatelessWidget {
  const _ParticipantsStateView({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  });

  final String icon;
  final Color iconBg;
  final Color iconFg;
  final String title;
  final String message;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: _ParticipantSurfaceCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconBg,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: AppSvgIcon(icon, size: 20, color: iconFg),
              ),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: AppTextStyles.cardTitle.copyWith(color: p.textPrimary),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppTextStyles.body.copyWith(color: p.textPrimary),
              ),
              const SizedBox(height: 16),
              PrimaryGradientButton(
                label: primaryLabel,
                onPressed: onPrimary,
              ),
              if (secondaryLabel != null && onSecondary != null) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: onSecondary,
                  child: Text(secondaryLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ParticipantsLoadingSkeleton extends StatelessWidget {
  const _ParticipantsLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return SpadaShimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.subPageBottomPadding(context),
        ),
        children: const [
          SkeletonBox(width: double.infinity, height: 48, radius: 99),
          SizedBox(height: 14),
          SkeletonBox(width: double.infinity, height: 46, radius: 14, soft: true),
          SizedBox(height: 14),
          _ParticipantRowSkeleton(),
          SizedBox(height: 10),
          _ParticipantRowSkeleton(),
          SizedBox(height: 10),
          _ParticipantRowSkeleton(),
          SizedBox(height: 10),
          _ParticipantRowSkeleton(),
          SizedBox(height: 10),
          _ParticipantRowSkeleton(),
        ],
      ),
    );
  }
}

class _ParticipantRowSkeleton extends StatelessWidget {
  const _ParticipantRowSkeleton();

  @override
  Widget build(BuildContext context) {
    return const _ParticipantSurfaceCard(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SkeletonBox(height: 44, circle: true),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 150, height: 13, radius: 6),
                SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    SkeletonBox(width: 68, height: 10, radius: 5, soft: true),
                    SkeletonBox(width: 82, height: 10, radius: 5, soft: true),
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
