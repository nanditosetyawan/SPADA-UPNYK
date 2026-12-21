import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
import '../../data/models/course_forum.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../engine/moodle/spada_sync_service.dart';
import '../providers/academic_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_bounce_refresh.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_skeleton.dart';
import 'browser_screen.dart';

String _cleanCourseLabel(String raw) => raw
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#039;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll(RegExp(r'\s*\(\s*\d{4,6}\s*\)\s*$'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _initialsOf(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList(growable: false);
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
  return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
}

/// Halaman Forum & Pengumuman Dosen per mata kuliah (`/mod/forum/index.php`).
class CourseForumScreen extends ConsumerStatefulWidget {
  const CourseForumScreen({
    super.key,
    required this.site,
    required this.course,
  });

  final SiteProfile site;
  final SiteCourse course;

  @override
  ConsumerState<CourseForumScreen> createState() => _CourseForumScreenState();
}

class _CourseForumScreenState extends ConsumerState<CourseForumScreen> {
  int _selectedForumIndex = 0;
  bool _userPickedForum = false;
  bool _refreshing = false;

  ({SiteProfile site, int remoteCourseId, String courseName}) get _indexKey => (
        site: widget.site,
        remoteCourseId: widget.course.remoteCourseId,
        courseName: widget.course.fullname,
      );

  String get _forumIndexWebUrl {
    final uri = Uri.tryParse(widget.site.baseUrl);
    if (uri == null || !uri.hasAuthority) return widget.course.viewUrl;
    return '${uri.scheme}://${uri.authority}/mod/forum/index.php?id=${widget.course.remoteCourseId}';
  }

  String _safeForumWebUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return _forumIndexWebUrl;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return _forumIndexWebUrl;
    if (uri.path == '/view.php' || uri.path == 'view.php') {
      if (uri.hasAuthority) {
        return uri.replace(path: '/mod/forum/view.php').toString();
      }
      final base = Uri.tryParse(widget.site.baseUrl);
      if (base != null && base.hasAuthority) {
        return '${base.scheme}://${base.authority}/mod/forum/${trimmed.replaceFirst(RegExp(r'^/'), '')}';
      }
    }
    if (uri.hasScheme && uri.hasAuthority) return trimmed;
    return _forumIndexWebUrl;
  }

  Future<void> _refresh({CourseForumInfo? activeForum}) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      SpadaSyncService.clearAuthImageCacheForSite(widget.site.id);
      ref.invalidate(spadaAuthImageBytesProvider);
      final idxRes = await ref.refresh(courseForumsProvider(_indexKey).future);
      final forums = idxRes.report?.forums ?? const <CourseForumInfo>[];
      final target = activeForum ?? (forums.isNotEmpty ? forums.first : null);
      if (target != null) {
        final _ = await ref.refresh(
          forumDiscussionsProvider((
            site: widget.site,
            forumId: target.forumId,
            forumUrl: target.url,
            forumName: target.name,
          )).future,
        );
      }
    } catch (_) {
      // Status error ditangani AsyncValue pada build().
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _openBrowser(String url, {bool refreshAfter = false}) async {
    final safeUrl = _safeForumWebUrl(url);
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: widget.site, initialUrl: safeUrl),
      ),
    );
    BrowserScreen.takeLastVisitedUrls(widget.site.id);
    if (mounted && refreshAfter) {
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final forumsAsync = ref.watch(courseForumsProvider(_indexKey));
    final courseSubtitle = _cleanCourseLabel(widget.course.fullname);
    final headerBusy = forumsAsync.isLoading || _refreshing;

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: l10n.forumTitle,
            subtitle: courseSubtitle,
            trailing: SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: l10n.refreshForumTooltip,
              busy: headerBusy,
              spinWhenBusy: true,
              onPressed: headerBusy ? null : () => _refresh(),
            ),
          ),
          Expanded(
            child: SkeletonCascadeSwitcher(
              isLoading: forumsAsync.isLoading && !forumsAsync.hasValue,
              skeleton: const _ForumLoadingSkeleton(),
              child: forumsAsync.when(
                skipLoadingOnReload: true,
                loading: () => const _ForumLoadingSkeleton(),
                error: (err, _) => StaggerCascadeItem(
                  index: 0,
                  child: _ForumStateView(
                    icon: AppIcons.chatWarning,
                    iconBg: p.warningBg,
                    iconRing: p.deadlineBorderWarm,
                    iconFg: p.warningFg,
                    title: l10n.failedLoadForumTitle,
                    message: '$err',
                    primaryLabel: l10n.retry,
                    onPrimary: () => _refresh(),
                    secondaryLabel: l10n.openInSpadaWeb,
                    onSecondary: () => _openBrowser(_forumIndexWebUrl),
                  ),
                ),
                data: (res) {
                  if (res.authExpired) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: _ForumStateView(
                        icon: AppIcons.lock,
                        iconBg: p.warningBg,
                        iconRing: p.deadlineBorderWarm,
                        iconFg: p.warningFg,
                        title: l10n.spadaSessionExpiredTitle,
                        message: res.errorMessage ?? l10n.reloginToViewForum,
                        primaryLabel: l10n.openSpada,
                        onPrimary: () =>
                            _openBrowser(_forumIndexWebUrl, refreshAfter: true),
                      ),
                    );
                  }
                  if (!res.ok || res.report == null) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: _ForumStateView(
                        icon: AppIcons.chatWarning,
                        iconBg: p.warningBg,
                        iconRing: p.deadlineBorderWarm,
                        iconFg: p.warningFg,
                        title: l10n.failedLoadForumTitle,
                        message: res.errorMessage ?? l10n.forumFetchError,
                        primaryLabel: l10n.retry,
                        onPrimary: () => _refresh(),
                        secondaryLabel: l10n.openInSpadaWeb,
                        onSecondary: () => _openBrowser(_forumIndexWebUrl),
                      ),
                    );
                  }

                  final forums = res.report!.forums;
                  if (forums.isEmpty) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: _ForumStateView(
                        icon: AppIcons.chatOff,
                        iconFg: p.textSecondary,
                        title: l10n.noForumsTitle,
                        message: l10n.noForumsDesc,
                        primaryLabel: l10n.openInSpadaWeb,
                        onPrimary: () => _openBrowser(_forumIndexWebUrl),
                        primaryAsOutlined: true,
                      ),
                    );
                  }

                  var activeIdx =
                      _selectedForumIndex.clamp(0, forums.length - 1);
                  if (!_userPickedForum &&
                      forums.length > 1 &&
                      forums[activeIdx].discussionsCount <= 0) {
                    final firstNonEmpty =
                        forums.indexWhere((f) => f.discussionsCount > 0);
                    if (firstNonEmpty >= 0) {
                      activeIdx = firstNonEmpty;
                    }
                  }
                  final activeForum = forums[activeIdx];
                  return _ForumDiscussionListBody(
                    site: widget.site,
                    courseSubtitle: courseSubtitle,
                    forums: forums,
                    selectedForumIndex: activeIdx,
                    activeForum: activeForum,
                    onSelectForum: (idx) => setState(() {
                      _userPickedForum = true;
                      _selectedForumIndex = idx;
                    }),
                    onRefresh: () => _refresh(activeForum: activeForum),
                    onOpenBrowser: (url, {bool refreshAfter = false}) =>
                        _openBrowser(url, refreshAfter: refreshAfter),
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

class _ForumDiscussionListBody extends ConsumerWidget {
  const _ForumDiscussionListBody({
    required this.site,
    required this.courseSubtitle,
    required this.forums,
    required this.selectedForumIndex,
    required this.activeForum,
    required this.onSelectForum,
    required this.onRefresh,
    required this.onOpenBrowser,
  });

  final SiteProfile site;
  final String courseSubtitle;
  final List<CourseForumInfo> forums;
  final int selectedForumIndex;
  final CourseForumInfo activeForum;
  final ValueChanged<int> onSelectForum;
  final Future<void> Function() onRefresh;
  final Future<void> Function(String url, {bool refreshAfter}) onOpenBrowser;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final l10n = context.l10n;
    final discAsync = ref.watch(
      forumDiscussionsProvider((
        site: site,
        forumId: activeForum.forumId,
        forumUrl: activeForum.url,
        forumName: activeForum.name,
      )),
    );

    return SkeletonCascadeSwitcher(
      isLoading: discAsync.isLoading && !discAsync.hasValue,
      skeleton: const _ForumLoadingSkeleton(),
      child: discAsync.when(
        skipLoadingOnReload: true,
        loading: () => const _ForumLoadingSkeleton(),
        error: (err, _) => StaggerCascadeItem(
          index: 0,
          child: _ForumStateView(
            icon: AppIcons.chatWarning,
            iconBg: p.warningBg,
            iconRing: p.deadlineBorderWarm,
            iconFg: p.warningFg,
            title: l10n.failedLoadTopicsTitle,
            message: '$err',
            primaryLabel: l10n.retry,
            onPrimary: onRefresh,
            secondaryLabel: l10n.openInSpadaWeb,
            onSecondary: () => onOpenBrowser(activeForum.url),
          ),
        ),
        data: (res) {
          if (res.authExpired) {
            return StaggerCascadeItem(
              index: 0,
              child: _ForumStateView(
                icon: AppIcons.lock,
                iconBg: p.warningBg,
                iconRing: p.deadlineBorderWarm,
                iconFg: p.warningFg,
                title: l10n.spadaSessionExpiredTitle,
                message: res.errorMessage ?? l10n.reloginToContinue,
                primaryLabel: l10n.openSpada,
                onPrimary: () =>
                    onOpenBrowser(activeForum.url, refreshAfter: true),
              ),
            );
          }
          if (!res.ok || res.report == null) {
            return StaggerCascadeItem(
              index: 0,
              child: _ForumStateView(
                icon: AppIcons.chatWarning,
                iconBg: p.warningBg,
                iconRing: p.deadlineBorderWarm,
                iconFg: p.warningFg,
                title: l10n.forumTopicsUnavailable,
                message: res.errorMessage ?? l10n.networkErrorDesc,
                primaryLabel: l10n.retry,
                onPrimary: onRefresh,
                secondaryLabel: l10n.openInSpadaWeb,
                onSecondary: () => onOpenBrowser(activeForum.url),
              ),
            );
          }

          final report = res.report!;
          final discussions = report.discussions;
          final baseIdx = forums.length > 1 ? 1 : 0;

          return SoftBounceRefreshScrollView(
            handoffToHeaderSpinner: true,
            onRefresh: onRefresh,
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.subPageBottomPadding(context),
            ),
            children: [
              if (forums.length > 1) ...[
                StaggerCascadeItem(
                  index: 0,
                  child: SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: forums.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final f = forums[idx];
                        final selected = idx == selectedForumIndex;
                        return _ForumSwitchChip(
                          label: f.name,
                          selected: selected,
                          onTap: () => onSelectForum(idx),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (discussions.isEmpty)
                StaggerCascadeItem(
                  index: baseIdx,
                  child: _ForumEmptyTopicsCard(
                    forumName: report.forumName,
                    onOpenWeb: () => onOpenBrowser(activeForum.url),
                  ),
                )
              else
                for (var di = 0; di < discussions.length; di++)
                  StaggerCascadeItem(
                    index: baseIdx + di,
                    child: _DiscussionListCard(
                      site: site,
                      discussion: discussions[di],
                      onTap: () {
                        Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => ForumThreadScreen(
                              site: site,
                              courseName: courseSubtitle,
                              discussion: discussions[di],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }
}

class _ForumSwitchChip extends StatelessWidget {
  const _ForumSwitchChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.isDark
          ? (selected ? const Color(0xFF202B3F) : const Color(0xFF141A26))
          : (selected ? p.surfaceCard : p.surfaceCanvasButton),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.pill),
        side: BorderSide(
          color: selected
              ? (p.isDark ? p.accentBlueFg : p.accentBlue)
              : p.portalBannerBorder,
          width: 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.caption.copyWith(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? (p.isDark ? const Color(0xFF8AC2FF) : p.infoFg)
                    : p.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DiscussionListCard extends StatelessWidget {
  const _DiscussionListCard({
    required this.site,
    required this.discussion,
    required this.onTap,
  });

  final SiteProfile site;
  final CourseForumDiscussion discussion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dateText = discussion.lastPostLabel.isNotEmpty
        ? discussion.lastPostLabel
        : discussion.createdLabel;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.isDark ? const Color(0xFF161D2B) : p.surfaceCard,
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          border: p.isDark
              ? null
              : Border.all(
                  color: discussion.isPinned
                      ? p.portalIconRing
                      : p.portalBannerBorder,
                  width: 1,
                ),
          boxShadow: p.isDark ? p.cardShadow : null,
        ),
        child: Material(
          color: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.cardRound),
          ),
          child: InkWell(
            key: ValueKey<String>('forum_disc_${discussion.discussionId}'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadii.cardRound),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _ForumAuthorAvatar(
                  site: site,
                  name: discussion.authorName,
                  avatarUrl: discussion.authorAvatarUrl,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (discussion.isPinned || discussion.isLocked)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              if (discussion.isPinned)
                                _TopicBadge(
                                  label: context.l10n.pinnedLabel,
                                  bg: p.isDark
                                      ? const Color(0xFF19325C)
                                      : p.infoBg,
                                  fg: p.isDark
                                      ? const Color(0xFF8AC2FF)
                                      : p.infoFg,
                                ),
                              if (discussion.isLocked)
                                _TopicBadge(
                                  label: context.l10n.lockedLabel,
                                  bg: p.warningBg,
                                  fg: p.warningFg,
                                ),
                            ],
                          ),
                        ),
                      Text(
                        discussion.subject,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.cardTitle.copyWith(
                          fontSize: 14.5,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 10,
                        runSpacing: 3,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            discussion.authorName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w600,
                              color: p.textPrimary,
                            ),
                          ),
                          if (dateText.isNotEmpty)
                            Text(
                              dateText,
                              style: AppTextStyles.caption.copyWith(
                                fontSize: 11.5,
                                color: p.textSecondary,
                              ),
                            ),
                          Text(
                            context.l10n.replyCountText(discussion.replyCount),
                            style: AppTextStyles.caption.copyWith(
                              fontSize: 11.5,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AppSvgIcon(
                  AppIcons.chevronRight,
                  size: 16,
                  color: p.textSecondary,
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

class _TopicBadge extends StatelessWidget {
  const _TopicBadge({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Text(
        label,
        style: AppTextStyles.caption.copyWith(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class _ForumAuthorAvatar extends ConsumerWidget {
  const _ForumAuthorAvatar({
    required this.site,
    required this.name,
    required this.avatarUrl,
  });

  final SiteProfile site;
  final String name;
  final String? avatarUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final hasUrl = avatarUrl != null && avatarUrl!.isNotEmpty;
    final bytesAsync = hasUrl
        ? ref.watch(
            spadaAuthImageBytesProvider((site: site, url: avatarUrl!)),
          )
        : null;
    final bytes = bytesAsync?.asData?.value;

    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xFF1B3159) : p.infoBg,
        shape: BoxShape.circle,
        border: p.isDark
            ? null
            : Border.all(color: p.portalIconRing, width: 1),
      ),
      child: ClipOval(
        child: bytes != null && bytes.isNotEmpty
            ? Image.memory(
                Uint8List.fromList(bytes),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _InitialsText(name: name),
              )
            : _InitialsText(name: name),
      ),
    );
  }
}

class _InitialsText extends StatelessWidget {
  const _InitialsText({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: Text(
        _initialsOf(name),
        style: AppTextStyles.caption.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: p.isDark ? const Color(0xFF8AC2FF) : p.infoFg,
        ),
      ),
    );
  }
}

/// Layar utas lengkap satu pengumuman/topik diskusi forum SPADA.
class ForumThreadScreen extends ConsumerStatefulWidget {
  const ForumThreadScreen({
    super.key,
    required this.site,
    required this.courseName,
    required this.discussion,
  });

  final SiteProfile site;
  final String courseName;
  final CourseForumDiscussion discussion;

  @override
  ConsumerState<ForumThreadScreen> createState() => _ForumThreadScreenState();
}

class _ForumThreadScreenState extends ConsumerState<ForumThreadScreen> {
  bool _refreshing = false;

  ({SiteProfile site, int discussionId, String discussionUrl, String subject})
      get _threadKey => (
            site: widget.site,
            discussionId: widget.discussion.discussionId,
            discussionUrl: widget.discussion.url,
            subject: widget.discussion.subject,
          );

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      SpadaSyncService.clearAuthImageCacheForSite(widget.site.id);
      ref.invalidate(spadaAuthImageBytesProvider);
      final _ = await ref.refresh(forumThreadProvider(_threadKey).future);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _openBrowser(String url) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BrowserScreen(site: widget.site, initialUrl: url),
      ),
    );
    BrowserScreen.takeLastVisitedUrls(widget.site.id);
  }

  void _openImageLightbox(Uint8List bytes) {
    final plateBg = context.palette.mediaPlateBg;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.85),
      builder: (ctx) => Stack(
        children: [
          Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 4.0,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: ColoredBox(
                  color: plateBg,
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(ctx).top + 12,
            right: 16,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => Navigator.of(ctx).pop(),
                child: const SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: AppSvgIcon(
                      AppIcons.close,
                      size: 18,
                      color: Colors.white,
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

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final threadAsync = ref.watch(forumThreadProvider(_threadKey));
    final busy = threadAsync.isLoading || _refreshing;

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: l10n.threadTitle,
            subtitle: widget.courseName,
            trailing: SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: l10n.refreshThreadTooltip,
              busy: busy,
              spinWhenBusy: true,
              onPressed: busy ? null : _refresh,
            ),
          ),
          Expanded(
            child: SkeletonCascadeSwitcher(
              isLoading: threadAsync.isLoading && !threadAsync.hasValue,
              skeleton: const _ForumLoadingSkeleton(),
              child: threadAsync.when(
                skipLoadingOnReload: true,
                loading: () => const _ForumLoadingSkeleton(),
                error: (err, _) => StaggerCascadeItem(
                  index: 0,
                  child: _ForumStateView(
                    icon: AppIcons.chatWarning,
                    iconBg: p.warningBg,
                    iconRing: p.deadlineBorderWarm,
                    iconFg: p.warningFg,
                    title: l10n.failedLoadThreadTitle,
                    message: '$err',
                    primaryLabel: l10n.retry,
                    onPrimary: _refresh,
                    secondaryLabel: l10n.openInSpadaWeb,
                    onSecondary: () => _openBrowser(widget.discussion.url),
                  ),
                ),
                data: (res) {
                  if (res.authExpired) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: _ForumStateView(
                        icon: AppIcons.lock,
                        iconBg: p.warningBg,
                        iconRing: p.deadlineBorderWarm,
                        iconFg: p.warningFg,
                        title: l10n.spadaSessionExpiredTitle,
                        message: res.errorMessage ?? l10n.reloginShort,
                        primaryLabel: l10n.openSpada,
                        onPrimary: () => _openBrowser(widget.discussion.url),
                      ),
                    );
                  }
                  if (!res.ok || res.report == null) {
                    return StaggerCascadeItem(
                      index: 0,
                      child: _ForumStateView(
                        icon: AppIcons.chatWarning,
                        iconBg: p.warningBg,
                        iconRing: p.deadlineBorderWarm,
                        iconFg: p.warningFg,
                        title: l10n.threadUnreadableTitle,
                        message: res.errorMessage ?? l10n.networkErrorDesc,
                        primaryLabel: l10n.retry,
                        onPrimary: _refresh,
                        secondaryLabel: l10n.openInSpadaWeb,
                        onSecondary: () => _openBrowser(widget.discussion.url),
                      ),
                    );
                  }

                  final report = res.report!;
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
                      for (var pi = 0; pi < report.posts.length; pi++)
                        StaggerCascadeItem(
                          index: pi,
                          child: _ForumPostCard(
                            site: widget.site,
                            post: report.posts[pi],
                            onOpenAttachment: _openBrowser,
                            onTapImage: _openImageLightbox,
                          ),
                        ),
                      const SizedBox(height: 6),
                      StaggerCascadeItem(
                        index: report.posts.length,
                        child: _QuietForumActionButton(
                          label: l10n.openAndReplySpada,
                          icon: AppIcons.external,
                          onPressed: () => _openBrowser(widget.discussion.url),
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

class _ForumPostCard extends ConsumerWidget {
  const _ForumPostCard({
    required this.site,
    required this.post,
    required this.onOpenAttachment,
    required this.onTapImage,
  });

  final SiteProfile site;
  final CourseForumPost post;
  final ValueChanged<String> onOpenAttachment;
  final ValueChanged<Uint8List> onTapImage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final indent = (post.depth.clamp(0, 3) * 12).toDouble();
    return Padding(
      padding: EdgeInsets.fromLTRB(indent, 0, 0, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.isDark
              ? (post.isInitialPost
                  ? const Color(0xFF182132)
                  : const Color(0xFF151C29))
              : p.surfaceCard,
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          border: p.isDark
              ? null
              : Border.all(
                  color: post.isInitialPost
                      ? p.portalIconRing
                      : p.portalBannerBorder,
                  width: 1,
                ),
          boxShadow: p.isDark ? p.cardShadow : null,
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _ForumAuthorAvatar(
                    site: site,
                    name: post.authorName,
                    avatarUrl: post.authorAvatarUrl,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          post.authorName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.cardTitle.copyWith(
                            fontSize: 14,
                            color: p.textPrimary,
                          ),
                        ),
                        if (post.postedLabel.isNotEmpty)
                          Text(
                            post.postedLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption.copyWith(
                              fontSize: 11.5,
                              color: p.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (post.isInitialPost || post.bodyText.isNotEmpty) ...[
                const SizedBox(height: 12),
                Divider(height: 1, thickness: 1, color: p.dividerSoft),
              ],
              if (post.isInitialPost && post.subject.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  post.subject,
                  style: AppTextStyles.cardTitle.copyWith(
                    fontSize: 16,
                    color: p.textPrimary,
                  ),
                ),
              ],
              if (post.bodyText.isNotEmpty) ...[
                const SizedBox(height: 10),
                SelectableText(
                  post.bodyText,
                  style: AppTextStyles.body.copyWith(
                    color: p.textPrimary,
                    height: 1.55,
                  ),
                ),
              ],
              if (post.imageUrls.isNotEmpty) ...[
                const SizedBox(height: 12),
                for (final imgUrl in post.imageUrls)
                  _ForumInlineImage(
                    site: site,
                    url: imgUrl,
                    onTapBytes: onTapImage,
                  ),
              ],
              if (post.attachments.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final att in post.attachments)
                      ActionChip(
                        avatar: AppSvgIcon(
                          AppIcons.document,
                          size: 15,
                          color: p.isDark ? p.accentBlueFg : p.accentBlue,
                        ),
                        label: Text(
                          att.filename,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.textPrimary),
                        ),
                        backgroundColor: p.bgCanvas,
                        side: BorderSide(color: p.portalBannerBorder),
                        onPressed: () => onOpenAttachment(att.url),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ForumInlineImage extends ConsumerWidget {
  const _ForumInlineImage({
    required this.site,
    required this.url,
    required this.onTapBytes,
  });

  final SiteProfile site;
  final String url;
  final ValueChanged<Uint8List> onTapBytes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final bytesAsync =
        ref.watch(spadaAuthImageBytesProvider((site: site, url: url)));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: bytesAsync.when(
        loading: () => const SpadaShimmer(
          child: SkeletonBox(height: 110, radius: 12),
        ),
        error: (_, __) => const SizedBox.shrink(),
        data: (raw) {
          if (raw == null || raw.isEmpty) return const SizedBox.shrink();
          final bytes = Uint8List.fromList(raw);
          return GestureDetector(
            onTap: () => onTapBytes(bytes),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.thumb),
              child: ColoredBox(
                color: p.mediaPlateBg,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: 72,
                    maxHeight: 220,
                  ),
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    width: double.infinity,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ForumLoadingSkeleton extends StatelessWidget {
  const _ForumLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 8, AppSpacing.lg, 24),
      itemCount: 4,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: SpadaShimmer(
          child: SkeletonBox(height: 92, radius: AppRadii.cardRound),
        ),
      ),
    );
  }
}

class _ForumEmptyTopicsCard extends StatelessWidget {
  const _ForumEmptyTopicsCard({
    required this.forumName,
    required this.onOpenWeb,
  });

  final String forumName;
  final VoidCallback onOpenWeb;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 108, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: p.isDark ? const Color(0xFF1A2233) : p.surfaceCard,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: p.isDark
                        ? const Color(0xFF303E58)
                        : p.portalBannerBorder,
                    width: 1,
                  ),
                ),
                child: Center(
                  child: AppSvgIcon(
                    AppIcons.chatOff,
                    size: 24,
                    color: p.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                context.l10n.noTopicsInForum(forumName),
                textAlign: TextAlign.center,
                style: AppTextStyles.cardTitle.copyWith(
                  fontSize: 15.5,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                context.l10n.noForumPostsDesc,
                textAlign: TextAlign.center,
                style: AppTextStyles.body.copyWith(
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 18),
              _QuietForumActionButton(
                label: context.l10n.openInSpadaWeb,
                icon: AppIcons.external,
                onPressed: onOpenWeb,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ForumStateView extends StatelessWidget {
  const _ForumStateView({
    required this.icon,
    required this.iconFg,
    this.iconBg,
    this.iconRing,
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
    this.primaryAsOutlined = false,
  });

  final String icon;
  final Color iconFg;
  final Color? iconBg;
  final Color? iconRing;
  final String title;
  final String message;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final bool primaryAsOutlined;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final badgeBg = iconBg ?? p.surfaceCard;
    final badgeBorder = iconRing ?? p.portalBannerBorder;

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.md,
            AppSpacing.xl,
            AppSpacing.xl,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 40).clamp(0.0, 2000.0),
            ),
            child: Center(
              child: Padding(
                // Kompensasi halus header atas agar blok visual terasa pas
                // tepat di tengah layar saat pertama dilihat.
                padding: const EdgeInsets.only(bottom: 44),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 300),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: badgeBg.withValues(alpha: 0.45),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: badgeBorder,
                            width: 1,
                          ),
                        ),
                        child: Center(
                          child: Container(
                            width: 50,
                            height: 50,
                            decoration: BoxDecoration(
                              color: badgeBg,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: badgeBorder,
                                width: 1,
                              ),
                            ),
                            child: Center(
                              child: AppSvgIcon(icon, size: 23, color: iconFg),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: AppTextStyles.cardTitle.copyWith(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: AppTextStyles.body.copyWith(
                          color: p.textSecondary,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 22),
                      if (primaryAsOutlined)
                        _QuietForumActionButton(
                          label: primaryLabel,
                          icon: AppIcons.external,
                          onPressed: onPrimary,
                        )
                      else
                        _PrimaryForumActionButton(
                          label: primaryLabel,
                          onPressed: onPrimary,
                        ),
                      if (secondaryLabel != null && onSecondary != null) ...[
                        const SizedBox(height: 10),
                        _QuietForumActionButton(
                          label: secondaryLabel!,
                          icon: AppIcons.external,
                          onPressed: onSecondary!,
                        ),
                      ],
                    ],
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

class _PrimaryForumActionButton extends StatelessWidget {
  const _PrimaryForumActionButton({
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          minimumSize: const Size(double.infinity, 46),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          backgroundColor: p.accentBlue,
          foregroundColor: p.onAccentWhite,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.card),
          ),
          textStyle: AppTextStyles.caption.copyWith(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

class _QuietForumActionButton extends StatelessWidget {
  const _QuietForumActionButton({
    required this.label,
    this.icon,
    required this.onPressed,
  });

  final String label;
  final String? icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xFF1E293D) : p.surfaceCard,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: p.isDark
            ? null
            : Border.all(color: p.portalBannerBorder, width: 1),
        boxShadow: p.isDark ? p.cardShadow : null,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(AppRadii.card),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    AppSvgIcon(icon!, size: 15, color: p.textSecondary),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption.copyWith(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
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
