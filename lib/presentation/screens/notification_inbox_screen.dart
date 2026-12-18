import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_tokens.dart';
import '../../data/models/notification_inbox_item.dart';
import '../../data/models/site_profile.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_skeleton.dart';
import '../widgets/spada_sync_dialog.dart';
import 'browser_screen.dart';
import 'course_detail_screen.dart';
import 'course_forum_screen.dart';
import 'course_grades_screen.dart';

enum _InboxFilter { all, official, local }

/// Halaman **Kotak Notifikasi** terpadu yang menggabungkan notifikasi resmi
/// lonceng SPADA dengan pengingat tugas, materi, dan presensi lokal aplikasi.
class NotificationInboxScreen extends ConsumerStatefulWidget {
  const NotificationInboxScreen({
    super.key,
    required this.site,
  });

  final SiteProfile site;

  @override
  ConsumerState<NotificationInboxScreen> createState() =>
      _NotificationInboxScreenState();
}

class _NotificationInboxScreenState
    extends ConsumerState<NotificationInboxScreen> {
  _InboxFilter _filter = _InboxFilter.all;
  bool _syncing = false;
  String? _statusMessage;

  Future<void> _refreshOfficial() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _statusMessage = null;
    });
    try {
      final res = await ref
          .read(spadaSyncServiceProvider)
          .syncOfficialNotifications(
            widget.site,
            triggerPush: false,
            includeMessageHistory: true,
          );
      if (!mounted) return;
      ref.invalidate(notificationInboxProvider(widget.site.id));
      ref.invalidate(unreadInboxCountProvider(widget.site.id));
      if (!res.ok) {
        setState(() {
          _statusMessage = res.authExpired
              ? 'Sesi SPADA kedaluwarsa. Masuk ulang untuk menyegarkan notifikasi resmi.'
              : (res.errorMessage ?? 'Gagal menyegarkan notifikasi SPADA.');
        });
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _markAllRead() async {
    await ref.read(notificationInboxRepositoryProvider).markAllRead(widget.site.id);
    if (!mounted) return;
    ref.invalidate(notificationInboxProvider(widget.site.id));
    ref.invalidate(unreadInboxCountProvider(widget.site.id));
    try {
      unawaited(
        ref.read(spadaSyncServiceProvider).markAllNotificationsRead(widget.site),
      );
    } catch (_) {}
  }

  Future<void> _openItem(NotificationInboxItem item) async {
    if (!item.isRead) {
      await ref.read(notificationInboxRepositoryProvider).markRead(item.id);
      if (!mounted) return;
      ref.invalidate(notificationInboxProvider(widget.site.id));
      ref.invalidate(unreadInboxCountProvider(widget.site.id));
    }

    final url = item.targetUrl?.trim() ?? '';
    final cid = item.courseId?.trim();
    if (cid != null && cid.isNotEmpty) {
      final course =
          await ref.read(academicRepositoryProvider).getCourseById(cid);
      if (!mounted) return;
      if (course != null) {
        if (url.contains('/mod/forum/')) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => CourseForumScreen(
                site: widget.site,
                course: course,
              ),
            ),
          );
          return;
        }
        if (url.contains('/grade/')) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => CourseGradesScreen(
                site: widget.site,
                course: course,
              ),
            ),
          );
          return;
        }
        if (url.isEmpty || url == course.viewUrl) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => CourseDetailScreen(
                site: widget.site,
                courseId: course.id,
              ),
            ),
          );
          return;
        }
      }
    }

    final fallback =
        url.isNotEmpty ? url : widget.site.keepAliveUrl;
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: widget.site, initialUrl: fallback),
      ),
    );
    if (!mounted) return;
    SiteProfile latestSite = widget.site;
    try {
      latestSite =
          await ref.read(siteRepositoryProvider).getById(widget.site.id) ??
              widget.site;
    } catch (_) {}
    if (!mounted) return;
    await syncIfMissingAfterBrowserReturn(
      context: context,
      ref: ref,
      site: latestSite,
      authenticated: authenticated ?? false,
      targetCourseId: item.courseId,
    );
    if (!mounted) return;
    ref.invalidate(notificationInboxProvider(widget.site.id));
    ref.invalidate(unreadInboxCountProvider(widget.site.id));
  }

  List<NotificationInboxItem> _applyFilter(List<NotificationInboxItem> raw) {
    return switch (_filter) {
      _InboxFilter.all => raw,
      _InboxFilter.official =>
        raw.where((e) => e.origin.isOfficial).toList(growable: false),
      _InboxFilter.local =>
        raw.where((e) => !e.origin.isOfficial).toList(growable: false),
    };
  }

  @override
  Widget build(BuildContext context) {
    final inboxAsync = ref.watch(notificationInboxProvider(widget.site.id));
    final busy = inboxAsync.isLoading || _syncing;

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: 'Kotak Notifikasi',
            subtitle: widget.site.name,
            trailing: SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: 'Muat ulang notifikasi dari SPADA',
              busy: busy,
              spinWhenBusy: true,
              onPressed: busy ? null : _refreshOfficial,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              10,
            ),
            child: _InboxFilterSegmentedBar(
              selected: _filter,
              onChanged: (next) => setState(() => _filter = next),
            ),
          ),
          Expanded(
            child: inboxAsync.when(
              skipLoadingOnReload: true,
              loading: () => const _InboxLoadingSkeleton(),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Gagal memuat notifikasi: $err'),
                ),
              ),
              data: (allItems) {
                final unreadTotal = allItems.where((e) => !e.isRead).length;
                final visible = _applyFilter(allItems);

                return SoftBounceRefreshScrollView(
                  handoffToHeaderSpinner: true,
                  onRefresh: _refreshOfficial,
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xs,
                    AppSpacing.lg,
                    AppSpacing.subPageBottomPadding(context),
                  ),
                  children: [
                    if (_statusMessage != null) ...[
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppColors.warningBg,
                          borderRadius: BorderRadius.circular(AppRadii.card),
                          border: Border.all(
                            color: AppColors.deadlineBorderWarm,
                            width: 1,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            _statusMessage!,
                            style: AppTextStyles.caption.copyWith(
                              color: AppColors.warningFg,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (unreadTotal > 0) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '$unreadTotal belum dibaca',
                            style: AppTextStyles.sectionMetaTag.copyWith(
                              color: AppColors.infoFg,
                            ),
                          ),
                          TextButton(
                            key: const ValueKey<String>(
                              'inbox_mark_all_read_btn',
                            ),
                            onPressed: _markAllRead,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 36),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            child: const Text('Tandai semua dibaca'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (visible.isEmpty)
                      _EmptyInboxCard(
                        filter: _filter,
                        onSync: _refreshOfficial,
                      )
                    else
                      for (final item in visible)
                        _InboxItemCard(
                          item: item,
                          onTap: () => _openItem(item),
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

class _InboxFilterSegmentedBar extends StatelessWidget {
  const _InboxFilterSegmentedBar({
    required this.selected,
    required this.onChanged,
  });

  final _InboxFilter selected;
  final ValueChanged<_InboxFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surfaceCanvasButton,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.portalBannerBorder, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            _buildSegment(
              key: const ValueKey<String>('inbox_filter_all'),
              label: 'Semua',
              value: _InboxFilter.all,
              reducedMotion: reducedMotion,
            ),
            const SizedBox(width: 4),
            _buildSegment(
              key: const ValueKey<String>('inbox_filter_official'),
              label: 'Resmi SPADA',
              value: _InboxFilter.official,
              reducedMotion: reducedMotion,
            ),
            const SizedBox(width: 4),
            _buildSegment(
              key: const ValueKey<String>('inbox_filter_local'),
              label: 'Pengingat',
              value: _InboxFilter.local,
              reducedMotion: reducedMotion,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegment({
    required Key key,
    required String label,
    required _InboxFilter value,
    required bool reducedMotion,
  }) {
    final active = selected == value;
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(10),
          onTap: () => onChanged(value),
          child: AnimatedContainer(
            duration: reducedMotion
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minHeight: 38),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: active ? AppColors.surfaceCard : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: active
                    ? AppColors.portalBannerBorder
                    : Colors.transparent,
                width: 1,
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.caption.copyWith(
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? AppColors.textPrimary : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InboxItemCard extends StatelessWidget {
  const _InboxItemCard({
    required this.item,
    required this.onTap,
  });

  final NotificationInboxItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final visual = _visualFor(item.category);
    final displayTitle = item.origin.isOfficial
        ? item.title
        : NotificationInboxItem.cleanReminderText(item.title);
    final displayBody = item.origin.isOfficial
        ? item.body
        : NotificationInboxItem.cleanReminderText(item.body);
    final showCourse = item.courseName != null &&
        item.courseName!.trim().isNotEmpty &&
        !displayTitle.toLowerCase().contains(item.courseName!.toLowerCase());

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          side: BorderSide(
            color: item.isRead
                ? AppColors.portalBannerBorder
                : AppColors.portalIconRing,
            width: item.isRead ? 1 : 1.25,
          ),
        ),
        child: InkWell(
          key: ValueKey<String>('inbox_item_${item.externalId}'),
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: item.isRead
                        ? AppColors.bgCanvas
                        : visual.color.withValues(alpha: 0.10),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: item.isRead
                          ? AppColors.portalBannerBorder
                          : visual.color.withValues(alpha: 0.28),
                      width: 1,
                    ),
                  ),
                  child: Center(
                    child: AppSvgIcon(
                      visual.icon,
                      size: 17,
                      color: visual.color,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              displayTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.cardTitle.copyWith(
                                fontSize: 13.5,
                                fontWeight: item.isRead
                                    ? FontWeight.w600
                                    : FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _formatShortTimestamp(item.createdAt),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.sectionMetaTag.copyWith(
                                    fontSize: 10.5,
                                  ),
                                ),
                                if (!item.isRead) ...[
                                  const SizedBox(width: 5),
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: const BoxDecoration(
                                      color: AppColors.accentBlue,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (showCourse) ...[
                        const SizedBox(height: 2),
                        Text(
                          item.courseName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (displayBody.trim().isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          displayBody,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.body.copyWith(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                            height: 1.4,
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
      ),
    );
  }

  static ({String icon, Color color}) _visualFor(NotificationCategory cat) =>
      switch (cat) {
        NotificationCategory.receipt => (
            icon: AppIcons.circleCheckOutline,
            color: AppColors.deadlineSuccessIcon,
          ),
        NotificationCategory.forum => (
            icon: AppIcons.feedback,
            color: AppColors.accentBlue,
          ),
        NotificationCategory.grade => (
            icon: AppIcons.award,
            color: AppColors.accentPurple,
          ),
        NotificationCategory.task => (
            icon: AppIcons.assignment,
            color: AppColors.accentOrange,
          ),
        NotificationCategory.material => (
            icon: AppIcons.bookOpen,
            color: AppColors.accentSky,
          ),
        NotificationCategory.attendance => (
            icon: AppIcons.attendance,
            color: AppColors.accentBlue,
          ),
        NotificationCategory.system => (
            icon: AppIcons.bellOutline,
            color: AppColors.textSecondary,
          ),
      };

  static String _formatShortTimestamp(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes >= 0 && diff.inMinutes < 1) return 'Baru saja';
    if (diff.inMinutes >= 1 && diff.inMinutes < 60) {
      return '${diff.inMinutes} mnt lalu';
    }
    if (diff.inHours >= 1 && diff.inHours < 24) {
      return '${diff.inHours} jam lalu';
    }
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day}/${dt.month} $hh:$mm';
  }
}

class _EmptyInboxCard extends StatelessWidget {
  const _EmptyInboxCard({
    required this.filter,
    required this.onSync,
  });

  final _InboxFilter filter;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final msg = switch (filter) {
      _InboxFilter.all =>
        'Belum ada riwayat notifikasi masuk. Tarik ke bawah untuk memeriksa lonceng SPADA.',
      _InboxFilter.official =>
        'Belum ada notifikasi resmi SPADA (tanda terima tugas, forum, atau nilai).',
      _InboxFilter.local =>
        'Belum ada riwayat pengingat deadline, materi baru, atau presensi dari aplikasi.',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 42, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: AppColors.surfaceCard,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.portalBannerBorder,
                    width: 1,
                  ),
                ),
                child: const Center(
                  child: AppSvgIcon(
                    AppIcons.bellOutline,
                    size: 22,
                    color: AppColors.accentBlue,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                msg,
                textAlign: TextAlign.center,
                style: AppTextStyles.body.copyWith(
                  color: AppColors.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: onSync,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(164, 42),
                  backgroundColor: AppColors.surfaceCard,
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(
                    color: AppColors.portalBannerBorder,
                    width: 1,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
                child: const Text('Periksa Notifikasi'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InboxLoadingSkeleton extends StatelessWidget {
  const _InboxLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 8, AppSpacing.lg, 24),
      itemCount: 4,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child: SpadaShimmer(
          child: SkeletonBox(height: 88, radius: AppRadii.cardRound),
        ),
      ),
    );
  }
}
