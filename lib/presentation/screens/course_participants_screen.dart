import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_tokens.dart';
import '../../data/models/course_participant.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../providers/academic_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_skeleton.dart';
import 'browser_screen.dart';

enum _ParticipantRoleFilter { all, teacher, student }

/// Halaman daftar partisipan mata kuliah SPADA (`/user/index.php?id=...`)
/// dengan foto profil terautentikasi (fallback avatar kosong), nama bersih
/// bebas duplikasi, peran, grup, dan akses terakhir ke mata kuliah.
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
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      ref.invalidate(courseParticipantsProvider(_providerKey));
      await ref.read(courseParticipantsProvider(_providerKey).future);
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

    // Dosen diletakkan di bagian atas, lalu mahasiswa sesuai urutan SPADA.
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
    final isLoading = participantsAsync.isLoading || _refreshing;

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: 'Partisipan',
            subtitle: widget.course.fullname,
            trailing: SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: 'Muat ulang partisipan dari SPADA',
              busy: isLoading,
              spinWhenBusy: true,
              onPressed: isLoading ? null : _refresh,
            ),
          ),
          Expanded(
            child: participantsAsync.when(
              loading: () => const _ParticipantsLoadingSkeleton(),
              error: (err, _) => _ParticipantsStateView(
                icon: AppIcons.info,
                iconBg: AppColors.dangerBg,
                iconFg: AppColors.dangerFg,
                title: 'Gagal memuat partisipan',
                message: '$err',
                primaryLabel: 'Coba lagi',
                onPrimary: _refresh,
              ),
              data: (res) {
                if (res.authExpired) {
                  return _ParticipantsStateView(
                    icon: AppIcons.lock,
                    iconBg: AppColors.warningBg,
                    iconFg: AppColors.warningFg,
                    title: 'Sesi SPADA kedaluwarsa',
                    message: res.errorMessage ??
                        'Silakan masuk kembali ke SPADA untuk melihat daftar partisipan.',
                    primaryLabel: 'Buka SPADA',
                    onPrimary: () => _openBrowser(
                      _participantsWebUrl,
                      refreshAfter: true,
                    ),
                  );
                }
                if (!res.ok || res.report == null) {
                  return _ParticipantsStateView(
                    icon: AppIcons.info,
                    iconBg: AppColors.dangerBg,
                    iconFg: AppColors.dangerFg,
                    title: 'Daftar partisipan belum tersedia',
                    message: res.errorMessage ??
                        'Terjadi gangguan saat membaca SPADA.',
                    primaryLabel: 'Coba lagi',
                    onPrimary: _refresh,
                    secondaryLabel: 'Buka di Portal SPADA',
                    onSecondary: () => _openBrowser(_participantsWebUrl),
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
                      _ParticipantsSearchBar(
                        controller: _searchCtrl,
                        query: _query,
                        onChanged: (v) => setState(() => _query = v),
                        onClear: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                      ),
                      const SizedBox(height: 12),
                      if (showRoleFilters)
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _RoleFilterChip(
                              label: 'Semua (${report.participants.length})',
                              selected:
                                  _roleFilter == _ParticipantRoleFilter.all,
                              onTap: () => setState(
                                () => _roleFilter = _ParticipantRoleFilter.all,
                              ),
                            ),
                            _RoleFilterChip(
                              label: 'Dosen (${report.teacherCount})',
                              selected:
                                  _roleFilter == _ParticipantRoleFilter.teacher,
                              onTap: () => setState(
                                () =>
                                    _roleFilter = _ParticipantRoleFilter.teacher,
                              ),
                            ),
                            _RoleFilterChip(
                              label: 'Mahasiswa (${report.studentCount})',
                              selected:
                                  _roleFilter == _ParticipantRoleFilter.student,
                              onTap: () => setState(
                                () =>
                                    _roleFilter = _ParticipantRoleFilter.student,
                              ),
                            ),
                          ],
                        )
                      else
                        Text(
                          '${report.totalFound} partisipan terdaftar',
                          style: AppTextStyles.sectionMetaTag.copyWith(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],
                    if (report.participants.isEmpty)
                      _ParticipantSurfaceCard(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Belum ada data partisipan',
                              style: AppTextStyles.cardTitle,
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Daftar peserta tidak ditampilkan untuk mata kuliah ini.',
                              style: AppTextStyles.body,
                            ),
                            const SizedBox(height: 12),
                            TextButton(
                              onPressed: () =>
                                  _openBrowser(_participantsWebUrl),
                              child: const Text('Buka di Portal SPADA'),
                            ),
                          ],
                        ),
                      )
                    else if (visible.isEmpty)
                      _ParticipantSurfaceCard(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          'Tidak ada partisipan yang cocok dengan "$_query".',
                          style: AppTextStyles.body,
                        ),
                      )
                    else
                      for (final p in visible)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _ParticipantCard(
                            site: widget.site,
                            participant: p,
                          ),
                        ),
                  ],
                );
              },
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
    final radius = BorderRadius.circular(AppRadii.card);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: radius,
        border: Border.all(color: AppColors.portalBannerBorder, width: 1),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class _ParticipantsSearchBar extends StatelessWidget {
  const _ParticipantsSearchBar({
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: AppColors.searchBorder, width: 1),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          const AppSvgIcon(
            AppIcons.search,
            size: 18,
            color: AppColors.textSecondary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              style: AppTextStyles.body.copyWith(
                fontSize: 14,
                color: AppColors.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: 'Cari nama, peran, atau grup...',
                hintStyle: AppTextStyles.body.copyWith(
                  fontSize: 13.5,
                  color: AppColors.textSecondary,
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (query.isNotEmpty)
            GestureDetector(
              onTap: onClear,
              behavior: HitTestBehavior.opaque,
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: AppSvgIcon(
                  AppIcons.close,
                  size: 16,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RoleFilterChip extends StatelessWidget {
  const _RoleFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadii.pill);
    return Material(
      color: selected ? AppColors.accentBlue : AppColors.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color:
              selected ? AppColors.accentBlue : AppColors.portalBannerBorder,
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            label,
            style: AppTextStyles.sectionMetaTag.copyWith(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : AppColors.textOnInput,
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

  @override
  Widget build(BuildContext context) {
    final isTeacher = participant.isTeacher;
    final roleBg = isTeacher ? AppColors.infoBg : AppColors.bgCanvas;
    final roleFg = isTeacher ? AppColors.infoFg : AppColors.textOnInput;

    return _ParticipantSurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ParticipantAvatar(site: site, participant: participant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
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
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: roleBg,
                        borderRadius: BorderRadius.circular(8),
                        border: isTeacher
                            ? Border.all(
                                color: AppColors.portalIconRing,
                                width: 1,
                              )
                            : Border.all(
                                color: AppColors.dividerSoft,
                                width: 1,
                              ),
                      ),
                      child: Text(
                        participant.roleLabel,
                        style: AppTextStyles.caption.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: roleFg,
                        ),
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
                        const AppSvgIcon(
                          AppIcons.usersGroup,
                          size: 13,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            participant.groupLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption.copyWith(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const AppSvgIcon(
                          AppIcons.clock,
                          size: 13,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            participant.lastAccessLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption.copyWith(
                              fontSize: 12,
                              color: AppColors.textSecondary,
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
        return Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: participant.isTeacher
                  ? AppColors.portalIconRing
                  : AppColors.dividerSoft,
              width: 1.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.memory(
            Uint8List.fromList(bytes),
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => placeholder,
          ),
        );
      },
    );
  }
}

class _EmptyAvatarCircle extends StatelessWidget {
  const _EmptyAvatarCircle({required this.isTeacher});

  final bool isTeacher;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: isTeacher ? AppColors.infoBg : AppColors.bgCanvas,
        shape: BoxShape.circle,
        border: Border.all(
          color:
              isTeacher ? AppColors.portalIconRing : AppColors.portalBannerBorder,
          width: 1,
        ),
      ),
      alignment: Alignment.center,
      child: AppSvgIcon(
        AppIcons.userAvatar,
        size: 20,
        color: isTeacher ? AppColors.infoFg : AppColors.textMuted,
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
                style: AppTextStyles.cardTitle,
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppTextStyles.body,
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
          SkeletonBox(width: double.infinity, height: 46, radius: 99),
          SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SkeletonBox(width: 78, height: 28, radius: 99),
              SkeletonBox(width: 70, height: 28, radius: 99, soft: true),
              SkeletonBox(width: 88, height: 28, radius: 99, soft: true),
            ],
          ),
          SizedBox(height: 12),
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
