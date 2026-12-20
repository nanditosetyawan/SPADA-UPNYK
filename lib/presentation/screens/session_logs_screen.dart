import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/site_profile.dart';
import '../providers/app_providers.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';

/// Filter kategori event pada layar log sesi.
enum LogFilter {
  all('Semua'),
  keepAlive('KEEP_ALIVE'),
  reauth('REAUTH'),
  networkChange('NETWORK_CHANGE'),
  notifDispatched('NOTIF_DISPATCHED');

  const LogFilter(this.label);
  final String label;

  bool matches(SessionEventType type) => switch (this) {
        LogFilter.all => true,
        LogFilter.keepAlive =>
          type == SessionEventType.keepAliveOk ||
              type == SessionEventType.keepAliveFail,
        LogFilter.reauth =>
          type == SessionEventType.reauthStart ||
              type == SessionEventType.reauthSuccess ||
              type == SessionEventType.reauthFail ||
              type == SessionEventType.circuitOpen,
        LogFilter.networkChange => type == SessionEventType.networkChange,
        LogFilter.notifDispatched => type == SessionEventType.notifDispatched,
      };
}

/// Layar diagnostik riwayat aktivitas ping, reauth, jaringan, dan notifikasi.
class SessionLogsScreen extends ConsumerStatefulWidget {
  const SessionLogsScreen({super.key, required this.site});

  final SiteProfile site;

  @override
  ConsumerState<SessionLogsScreen> createState() => _SessionLogsScreenState();
}

class _SessionLogsScreenState extends ConsumerState<SessionLogsScreen> {
  final List<SessionLogEntry> _entries = <SessionLogEntry>[];
  LogFilter _filter = LogFilter.all;
  int _page = 0;
  bool _hasMore = true;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
      _page = 0;
      _hasMore = true;
    });
    try {
      final rows = await ref
          .read(sessionLogRepositoryProvider)
          .getPage(widget.site.id, page: 0);
      if (!mounted) return;
      setState(() {
        _entries
          ..clear()
          ..addAll(rows);
        _hasMore = rows.length == AppConstants.logPageSize;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = LogSanitizer.sanitizeError(e);
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (!_hasMore || _loading) return;
    final nextPage = _page + 1;
    final rows = await ref
        .read(sessionLogRepositoryProvider)
        .getPage(widget.site.id, page: nextPage);
    if (!mounted) return;
    setState(() {
      _page = nextPage;
      _entries.addAll(rows);
      _hasMore = rows.length == AppConstants.logPageSize;
    });
  }

  Future<void> _clearLogs() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.cleanLogsTitle),
        content: Text(l10n.cleanLogsDesc(widget.site.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.cleanLogsBtn),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(sessionLogRepositoryProvider).clear(widget.site.id);
    await _reload();
  }

  String _formatTime(int epochMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.day)}/${two(dt.month)} ${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final filtered =
        _entries.where((e) => _filter.matches(e.eventType)).toList();

    final p = context.palette;
    final l10n = context.l10n;

    return Scaffold(
      backgroundColor: p.bgCanvas,
      appBar: AppBar(
        backgroundColor: p.bgCanvas,
        leading: IconButton(
          tooltip: l10n.back,
          icon: const AppSvgIcon(AppIcons.back, size: 22),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          l10n.sessionLogsRowTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: l10n.reloadTitle,
            icon: const AppSvgIcon(AppIcons.sync, size: 20),
            onPressed: _reload,
          ),
          IconButton(
            tooltip: l10n.cleanLogsTooltip,
            icon: AppSvgIcon(
              AppIcons.trash,
              size: 20,
              color: _entries.isEmpty ? p.textMuted : p.dangerFg,
            ),
            onPressed: _entries.isEmpty ? null : _clearLogs,
          ),
        ],
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                for (final f in LogFilter.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f == LogFilter.all ? l10n.all : f.label),
                      selected: _filter == f,
                      side: BorderSide.none,
                      backgroundColor: p.surfaceInput,
                      selectedColor: p.infoBg,
                      labelStyle: TextStyle(
                        fontFamily: AppTextStyles.fontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _filter == f ? p.infoFg : p.textPrimary,
                      ),
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(l10n.failedLoadLogs(_error!)))
                    : filtered.isEmpty
                        ? Center(
                            child: Text(
                              l10n.noLogsForFilter,
                              style: AppTextStyles.body.copyWith(
                                color: p.textPrimary,
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: _reload,
                            child: ListView.separated(
                              padding: EdgeInsets.fromLTRB(
                                16,
                                8,
                                16,
                                AppSpacing.subPageBottomPadding(context),
                              ),
                              itemCount: filtered.length + (_hasMore ? 1 : 0),
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, i) {
                                if (i >= filtered.length) {
                                  return OutlinedButton(
                                    onPressed: _loadMore,
                                    child: Text(l10n.loadMoreBtn),
                                  );
                                }
                                final e = filtered[i];
                                final statusText = e.httpStatus == null
                                    ? ''
                                    : ' [HTTP ${e.httpStatus}]';
                                final (tone, icon) = switch (e.eventType) {
                                  SessionEventType.keepAliveOk ||
                                  SessionEventType.reauthSuccess ||
                                  SessionEventType.notifDispatched =>
                                    (StatusTone.success, AppIcons.checkCircle),
                                  SessionEventType.keepAliveFail ||
                                  SessionEventType.reauthFail ||
                                  SessionEventType.circuitOpen =>
                                    (StatusTone.danger, AppIcons.warning),
                                  SessionEventType.reauthStart ||
                                  SessionEventType.networkChange =>
                                    (StatusTone.info, AppIcons.wifi),
                                };
                                return SoftCard(
                                  padding: const EdgeInsets.all(14),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      CategoryBadge(
                                        icon: icon,
                                        color: switch (tone) {
                                          StatusTone.success => p.accentBlue,
                                          StatusTone.danger => p.accentPink,
                                          _ => p.accentPurple,
                                        },
                                        size: 34,
                                        iconSize: 16,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    '${e.eventType.value}$statusText',
                                                    style: AppTextStyles
                                                        .cardTitle
                                                        .copyWith(
                                                          fontSize: 13.5,
                                                          color: p.textPrimary,
                                                        ),
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Text(
                                                  _formatTime(e.createdAt),
                                                  style: AppTextStyles.caption
                                                      .copyWith(
                                                        color: p.textSecondary,
                                                      ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              e.message,
                                              style: AppTextStyles.caption
                                                  .copyWith(
                                                    color: p.textSecondary,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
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

