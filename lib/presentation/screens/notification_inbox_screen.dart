import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/skeleton_cascade_switcher.dart';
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
  final Set<String> _expandedIds = <String>{};

  @override
  void dispose() {
    _expandedIds.clear();
    super.dispose();
  }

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
      final l10n = context.l10n;
      ref.invalidate(notificationInboxProvider(widget.site.id));
      ref.invalidate(unreadInboxCountProvider(widget.site.id));
      if (!res.ok) {
        setState(() {
          _statusMessage = res.authExpired
              ? l10n.inboxExpiredSnack
              : (res.errorMessage ?? l10n.inboxRefreshFailedSnack);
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

  Future<void> _markItemRead(NotificationInboxItem item) async {
    if (item.isRead) return;
    await ref.read(notificationInboxRepositoryProvider).markRead(item.id);
    if (!mounted) return;
    ref.invalidate(notificationInboxProvider(widget.site.id));
    ref.invalidate(unreadInboxCountProvider(widget.site.id));
  }

  Future<void> _openItem(NotificationInboxItem item) async {
    await _markItemRead(item);
    if (!mounted) return;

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
    final p = context.palette;
    final l10n = context.l10n;
    final inboxAsync = ref.watch(notificationInboxProvider(widget.site.id));
    final busy = inboxAsync.isLoading || _syncing;

    return Scaffold(
      backgroundColor: p.bgCanvas,
      body: Column(
        children: [
          SoftSubPageHeader(
            title: l10n.notifInboxLabel,
            subtitle: widget.site.name,
            trailing: SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: l10n.refreshInboxTooltip,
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
            child: SkeletonCascadeSwitcher(
              isLoading: inboxAsync.isLoading && !inboxAsync.hasValue,
              skeleton: const _InboxLoadingSkeleton(),
              child: inboxAsync.when(
                skipLoadingOnReload: true,
                loading: () => const _InboxLoadingSkeleton(),
                error: (err, _) => StaggerCascadeItem(
                  index: 0,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(l10n.failedLoadInbox('$err')),
                    ),
                  ),
                ),
                data: (allItems) {
                  final unreadTotal = allItems.where((e) => !e.isRead).length;
                  final visible = _applyFilter(allItems);
                  var cascadeIdx = 0;

                  return LayoutBuilder(
                    builder: (context, viewport) {
                      final screenSize = MediaQuery.sizeOf(context);
                      final safePad = MediaQuery.paddingOf(context);
                      final bottomPad = AppSpacing.subPageBottomPadding(context);
                      final topUsed = (screenSize.height - viewport.maxHeight)
                          .clamp(0.0, screenSize.height);
                      final statusReserve = _statusMessage != null ? 68.0 : 0.0;
                      final effectiveTop = topUsed + AppSpacing.xs + statusReserve;
                      final fillH = (viewport.maxHeight -
                              AppSpacing.xs -
                              statusReserve -
                              bottomPad)
                          .clamp(0.0, screenSize.height);
                      final desiredCenterY = safePad.top +
                          (screenSize.height - safePad.top - safePad.bottom) *
                              0.50;
                      final maxEmptyComp = math.max<double>(0.0, fillH - 160.0);
                      final emptyBottomCompensation = (fillH +
                              2.0 * effectiveTop -
                              2.0 * desiredCenterY)
                          .clamp(0.0, maxEmptyComp);

                      return SoftBounceRefreshScrollView(
                        handoffToHeaderSpinner: true,
                        onRefresh: _refreshOfficial,
                        padding: EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.xs,
                          AppSpacing.lg,
                          bottomPad,
                        ),
                        children: [
                          if (_statusMessage != null) ...[
                            StaggerCascadeItem(
                              key: const ValueKey<String>(
                                'inbox_status_cascade',
                              ),
                              index: cascadeIdx++,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: p.warningBg,
                                  borderRadius:
                                      BorderRadius.circular(AppRadii.card),
                                  border: Border.all(
                                    color: p.deadlineBorderWarm,
                                    width: 1,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(
                                    _statusMessage!,
                                    style: AppTextStyles.caption.copyWith(
                                      color: p.warningFg,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],
                          if (visible.isNotEmpty && unreadTotal > 0) ...[
                            StaggerCascadeItem(
                              key: const ValueKey<String>(
                                'inbox_unread_header_cascade',
                              ),
                              index: cascadeIdx++,
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    l10n.unreadCountText(unreadTotal),
                                    style: AppTextStyles.sectionMetaTag.copyWith(
                                      color: p.infoFg,
                                    ),
                                  ),
                                  TextButton(
                                    key: const ValueKey<String>(
                                      'inbox_mark_all_read_btn',
                                    ),
                                    onPressed: _markAllRead,
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(44, 36),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                    ),
                                    child: Text(l10n.markAllRead),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (visible.isNotEmpty)
                            for (final item in visible)
                              StaggerCascadeItem(
                                key: ValueKey<String>(
                                  'inbox_card_cascade_${item.id}',
                                ),
                                index: cascadeIdx++,
                                child: _InboxItemCard(
                                  key: ValueKey<String>('inbox_card_${item.id}'),
                                  item: item,
                                  expanded: _expandedIds.contains(item.id),
                                  onToggleExpand: () {
                                    setState(() {
                                      if (!_expandedIds.add(item.id)) {
                                        _expandedIds.remove(item.id);
                                      }
                                    });
                                  },
                                  onOpenDestination: () => _openItem(item),
                                  onMarkRead: () => _markItemRead(item),
                                ),
                              ),
                        ],
                        fillRemaining: visible.isEmpty
                            ? Padding(
                                padding: EdgeInsets.only(
                                  bottom: emptyBottomCompensation,
                                ),
                                child: StaggerCascadeItem(
                                  index: cascadeIdx,
                                  child: _EmptyInboxCard(filter: _filter),
                                ),
                              )
                            : null,
                      );
                    },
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

class _InboxFilterSegmentedBar extends StatelessWidget {
  const _InboxFilterSegmentedBar({
    required this.selected,
    required this.onChanged,
  });

  final _InboxFilter selected;
  final ValueChanged<_InboxFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xFF101520) : p.surfaceCanvasButton,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.portalBannerBorder, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
              children: [
                _buildSegment(
                  p: p,
                  key: const ValueKey<String>('inbox_filter_all'),
                  label: l10n.all,
                  value: _InboxFilter.all,
                  reducedMotion: reducedMotion,
                ),
                const SizedBox(width: 4),
                _buildSegment(
                  p: p,
                  key: const ValueKey<String>('inbox_filter_official'),
                  label: l10n.tabOfficialSpada,
                  value: _InboxFilter.official,
                  reducedMotion: reducedMotion,
                ),
                const SizedBox(width: 4),
                _buildSegment(
                  p: p,
                  key: const ValueKey<String>('inbox_filter_local'),
                  label: l10n.tabReminders,
                  value: _InboxFilter.local,
                  reducedMotion: reducedMotion,
                ),
              ],
            ),
          ),
        );
      }

  Widget _buildSegment({
    required AppPalette p,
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
              color: active
                  ? (p.isDark ? const Color(0xFF242F44) : p.surfaceCard)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: active
                    ? (p.isDark
                        ? const Color(0xFF3A4C6E)
                        : p.portalBannerBorder)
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
                color: active
                    ? (p.isDark ? const Color(0xFFF8FAFC) : p.textPrimary)
                    : p.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InboxItemCard extends StatefulWidget {
  const _InboxItemCard({
    super.key,
    required this.item,
    required this.expanded,
    required this.onToggleExpand,
    required this.onOpenDestination,
    required this.onMarkRead,
  });

  final NotificationInboxItem item;
  final bool expanded;
  final VoidCallback onToggleExpand;
  final VoidCallback onOpenDestination;
  final VoidCallback onMarkRead;

  @override
  State<_InboxItemCard> createState() => _InboxItemCardState();
}

class _InboxItemCardState extends State<_InboxItemCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _expandCtrl;
  late final Animation<double> _expandCurve;

  @override
  void initState() {
    super.initState();
    _expandCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 240),
      value: widget.expanded ? 1.0 : 0.0,
    );
    _expandCurve = CurvedAnimation(
      parent: _expandCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInOutCubic,
    );
  }

  @override
  void didUpdateWidget(covariant _InboxItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded != oldWidget.expanded) {
      final reducedMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reducedMotion) {
        _expandCtrl.value = widget.expanded ? 1.0 : 0.0;
      } else if (widget.expanded) {
        _expandCtrl.forward();
      } else {
        _expandCtrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _expandCtrl.dispose();
    super.dispose();
  }

  void _expandOnce() {
    if (widget.expanded) return;
    if (!widget.item.isRead) {
      widget.onMarkRead();
    }
    widget.onToggleExpand();
  }

  static ({bool overflows, double collapsedH, double expandedH}) _measureLines(
    String text,
    TextStyle style,
    double maxWidth,
    TextDirection textDirection,
    TextScaler textScaler,
  ) {
    if (text.isEmpty || maxWidth <= 0) {
      return (overflows: false, collapsedH: 0.0, expandedH: 0.0);
    }
    final collapsed = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 4,
      ellipsis: '...',
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout(maxWidth: maxWidth);
    final overflows = collapsed.didExceedMaxLines;
    final collapsedH = collapsed.height;
    collapsed.dispose();
    if (!overflows) {
      return (overflows: false, collapsedH: collapsedH, expandedH: collapsedH);
    }
    final expanded = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout(maxWidth: maxWidth);
    final expandedH =
        expanded.height < collapsedH ? collapsedH : expanded.height;
    expanded.dispose();
    return (overflows: true, collapsedH: collapsedH, expandedH: expandedH);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final item = widget.item;
    final visual = _visualFor(item.category, p);
    final displayTitle = item.origin.isOfficial
        ? item.title
        : NotificationInboxItem.cleanReminderText(item.title);
    final displayBody = item.origin.isOfficial
        ? item.body
        : NotificationInboxItem.cleanReminderText(item.body);
    final showCourse = item.courseName != null &&
        item.courseName!.trim().isNotEmpty &&
        !displayTitle.toLowerCase().contains(item.courseName!.toLowerCase());

    final titleStyle = AppTextStyles.cardTitle.copyWith(
      fontSize: 13.5,
      fontWeight: item.isRead ? FontWeight.w600 : FontWeight.w700,
      color: p.textPrimary,
    );
    final timestampText = _formatShortTimestamp(item.createdAt, context.l10n);
    final timestampStyle = AppTextStyles.sectionMetaTag.copyWith(
      fontSize: 10.5,
      color: p.textMuted,
    );
    final bodyStyle = AppTextStyles.body.copyWith(
      fontSize: 12.5,
      color: p.textSecondary,
      height: 1.42,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: p.isDark
            ? (!item.isRead
                ? const Color(0xFF1B2436)
                : const Color(0xFF161D2B))
            : p.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.cardRound),
          side: BorderSide(
            color: p.isDark
                ? ((!item.isRead || widget.expanded)
                    ? const Color(0xFF395D9E)
                    : const Color(0xFF283449))
                : ((!item.isRead || widget.expanded)
                    ? p.portalIconRing
                    : p.portalBannerBorder),
            width: (!item.isRead || widget.expanded) ? 1.25 : 1,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, cardConstraints) {
            final cardWidth = cardConstraints.hasBoundedWidth
                ? cardConstraints.maxWidth
                : 320.0;
            // Padding horizontal (14 + 14) + ikon (36) + spasi ikon (12).
            final colWidth = (cardWidth - 76.0).clamp(120.0, double.infinity);
            final textDirection = Directionality.of(context);
            final textScaler = MediaQuery.textScalerOf(context);

            final tsPainter = TextPainter(
              text: TextSpan(text: timestampText, style: timestampStyle),
              maxLines: 1,
              textDirection: textDirection,
              textScaler: textScaler,
            )..layout();
            final tsWidth = tsPainter.width;
            tsPainter.dispose();

            final baseMetaW = tsWidth + 8.0 + (!item.isRead ? 11.0 : 0.0);
            final collapsedTitleW = showCourse
                ? colWidth
                : (colWidth - baseMetaW).clamp(80.0, colWidth);
            final bodyM = _measureLines(
              displayBody.trim(),
              bodyStyle,
              colWidth,
              textDirection,
              textScaler,
            );
            var titleM = _measureLines(
              displayTitle,
              titleStyle,
              collapsedTitleW,
              textDirection,
              textScaler,
            );
            final canExpand = bodyM.overflows || titleM.overflows;
            final titleMaxWidth = (!showCourse && canExpand)
                ? (colWidth - baseMetaW - 20.0).clamp(80.0, colWidth)
                : collapsedTitleW;
            if (!showCourse && canExpand) {
              titleM = _measureLines(
                displayTitle,
                titleStyle,
                titleMaxWidth,
                textDirection,
                textScaler,
              );
            }

            final metaRow = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  timestampText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: timestampStyle,
                ),
                if (!item.isRead) ...[
                  const SizedBox(width: 5),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: p.accentBlue,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
                if (canExpand) ...[
                  const SizedBox(width: 6),
                  RotationTransition(
                    turns: Tween<double>(
                      begin: 0.25,
                      end: 0.75,
                    ).animate(_expandCurve),
                    child: AppSvgIcon(
                      AppIcons.chevronRight,
                      size: 13,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ],
            );

            return Semantics(
              button: true,
              expanded: canExpand ? widget.expanded : null,
              child: InkWell(
                key: ValueKey<String>('inbox_item_${item.externalId}'),
                borderRadius: BorderRadius.circular(AppRadii.cardRound),
                onTap: (canExpand && !widget.expanded)
                    ? _expandOnce
                    : widget.onOpenDestination,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: item.isRead
                                ? (p.isDark
                                    ? const Color(0xFF20293B)
                                    : p.bgCanvas)
                                : visual.color.withValues(
                                    alpha: p.isDark ? 0.22 : 0.12,
                                  ),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: item.isRead
                                  ? (p.isDark
                                      ? const Color(0xFF313F58)
                                      : p.portalBannerBorder)
                                  : visual.color.withValues(
                                      alpha: p.isDark ? 0.48 : 0.28,
                                    ),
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
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (showCourse) ...[
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Text(
                                      item.courseName!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.caption.copyWith(
                                        fontSize: 11.5,
                                        color: p.textSecondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  metaRow,
                                ],
                              ),
                              const SizedBox(height: 3),
                              _ExpandableInboxText(
                                text: displayTitle,
                                style: titleStyle,
                                expandCurve: _expandCurve,
                                overflows: titleM.overflows,
                                collapsedHeight: titleM.collapsedH,
                                expandedHeight: titleM.expandedH,
                                maxWidth: titleMaxWidth,
                              ),
                            ] else
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: _ExpandableInboxText(
                                      text: displayTitle,
                                      style: titleStyle,
                                      expandCurve: _expandCurve,
                                      overflows: titleM.overflows,
                                      collapsedHeight: titleM.collapsedH,
                                      expandedHeight: titleM.expandedH,
                                      maxWidth: titleMaxWidth,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: metaRow,
                                  ),
                                ],
                              ),
                            if (displayBody.trim().isNotEmpty) ...[
                              const SizedBox(height: 3),
                              _ExpandableInboxText(
                                text: displayBody.trim(),
                                style: bodyStyle,
                                expandCurve: _expandCurve,
                                overflows: bodyM.overflows,
                                collapsedHeight: bodyM.collapsedH,
                                expandedHeight: bodyM.expandedH,
                                maxWidth: colWidth,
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
          },
        ),
      ),
    );
  }

  static ({String icon, Color color}) _visualFor(
    NotificationCategory cat,
    AppPalette p,
  ) =>
      switch (cat) {
        NotificationCategory.receipt => (
            icon: AppIcons.circleCheckOutline,
            color: p.deadlineSuccessIcon,
          ),
        NotificationCategory.forum => (
            icon: AppIcons.feedback,
            color: p.isDark ? p.accentBlueFg : p.accentBlue,
          ),
        NotificationCategory.grade => (
            icon: AppIcons.award,
            color: p.resolveCategoryFg(p.accentPurple),
          ),
        NotificationCategory.task => (
            icon: AppIcons.assignment,
            color: p.resolveCategoryFg(p.accentOrange),
          ),
        NotificationCategory.material => (
            icon: AppIcons.bookOpen,
            color: p.resolveCategoryFg(p.accentSky),
          ),
        NotificationCategory.attendance => (
            icon: AppIcons.attendance,
            color: p.isDark ? p.accentBlueFg : p.accentBlue,
          ),
        NotificationCategory.system => (
            icon: AppIcons.bellOutline,
            color: p.textSecondary,
          ),
      };

  static String _formatShortTimestamp(int ms, AppStrings l10n) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes >= 0 && diff.inMinutes < 1) return l10n.timeJustNow;
    if (diff.inMinutes >= 1 && diff.inMinutes < 60) {
      return l10n.timeMinutesAgo(diff.inMinutes);
    }
    if (diff.inHours >= 1 && diff.inHours < 24) {
      return l10n.timeHoursAgo(diff.inHours);
    }
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day}/${dt.month} $hh:$mm';
  }
}

class _EmptyInboxCard extends StatelessWidget {
  const _EmptyInboxCard({required this.filter});

  final _InboxFilter filter;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final msg = switch (filter) {
      _InboxFilter.all => l10n.emptyInboxAll,
      _InboxFilter.official => l10n.emptyInboxOfficial,
      _InboxFilter.local => l10n.emptyInboxReminders,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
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
                  AppIcons.bellOutline,
                  size: 22,
                  color: p.isDark ? p.accentBlueFg : p.accentBlue,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              msg,
              textAlign: TextAlign.center,
              style: AppTextStyles.body.copyWith(
                color: p.textSecondary,
                height: 1.45,
              ),
            ),
          ],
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

class _ExpandableInboxText extends StatelessWidget {
  const _ExpandableInboxText({
    required this.text,
    required this.style,
    required this.expandCurve,
    required this.overflows,
    required this.collapsedHeight,
    required this.expandedHeight,
    required this.maxWidth,
  });

  final String text;
  final TextStyle style;
  final Animation<double> expandCurve;
  final bool overflows;
  final double collapsedHeight;
  final double expandedHeight;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    if (!overflows) {
      return Text(text, style: style);
    }
    return AnimatedBuilder(
      animation: expandCurve,
      builder: (context, _) {
        final t = expandCurve.value;
        if (t <= 0.001) {
          return Text(
            text,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
        }
        if (t >= 0.999) {
          return Text(text, style: style);
        }
        final currentHeight =
            (collapsedHeight + (expandedHeight - collapsedHeight) * t)
                .clamp(0.0, double.infinity);
        return ClipRect(
          child: SizedBox(
            width: maxWidth,
            height: currentHeight,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: maxWidth,
              maxWidth: maxWidth,
              minHeight: 0,
              maxHeight: double.infinity,
              child: Text(text, style: style),
            ),
          ),
        );
      },
    );
  }
}
