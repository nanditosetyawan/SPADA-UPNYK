import '../../core/constants/notification_channels.dart';
import '../../data/models/notification_rule.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/web_notification_payload.dart';
import '../../data/repositories/notification_log_repository.dart';
import '../../data/repositories/notification_rule_repository.dart';
import '../../data/repositories/session_log_repository.dart';
import 'local_notification_service.dart';

/// Hasil pemrosesan satu payload oleh [NotificationRouter].
class NotificationRouteResult {
  const NotificationRouteResult({
    required this.dispatched,
    this.isDuplicate = false,
    this.matchedRule,
  });

  final bool dispatched;
  final bool isDuplicate;
  final NotificationRule? matchedRule;
}

/// Pintu tunggal untuk seluruh notifikasi (JS API, DOM Observer, REST, WebSocket).
///
/// Melakukan deduplikasi via `seen_notifications`, mencocokkan aturan berdasar
/// prioritas, mencatat ringkasan ke `session_logs`, lalu meneruskan ke
/// [NotificationDispatcher].
class NotificationRouter {
  NotificationRouter({
    required NotificationLogRepository notificationLogs,
    required NotificationRuleRepository rules,
    required NotificationDispatcher dispatcher,
    SessionLogRepository? sessionLogs,
    Future<String?> Function()? defaultFallbackSound,
    int Function()? clock,
  })  : _notifLogs = notificationLogs,
        _rules = rules,
        _dispatcher = dispatcher,
        _sessionLogs = sessionLogs,
        _defaultFallbackSound = defaultFallbackSound,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final NotificationLogRepository _notifLogs;
  final NotificationRuleRepository _rules;
  final NotificationDispatcher _dispatcher;
  final SessionLogRepository? _sessionLogs;
  final Future<String?> Function()? _defaultFallbackSound;
  final int Function() _clock;

  int _lastPruneMs = 0;

  /// Memproses satu payload notifikasi.
  Future<NotificationRouteResult> route(
    WebNotificationPayload payload, {
    String? siteName,
    String? fallbackSound,
    String fallbackChannelKind = 'material',
  }) async {
    if (payload.title.trim().isEmpty && payload.body.trim().isEmpty) {
      return const NotificationRouteResult(dispatched: false);
    }

    final isNew = await _notifLogs.markSeenIfNew(payload);
    if (!isNew) {
      return const NotificationRouteResult(
        dispatched: false,
        isDuplicate: true,
      );
    }

    final siteRules = await _rules.getEnabledBySite(payload.siteId);
    final matched = matchRule(payload, siteRules);
    var resolvedFallback = fallbackSound;
    if (matched == null && resolvedFallback == null && _defaultFallbackSound != null) {
      try {
        resolvedFallback = await _defaultFallbackSound();
      } catch (_) {}
    }
    final effectiveRule = matched ??
        ((resolvedFallback != null &&
                NotificationChannels.isValidSoundValue(resolvedFallback))
            ? NotificationRule(
                id: 'course_$fallbackChannelKind',
                siteId: payload.siteId,
                ruleName: 'Notifikasi Mata Kuliah',
                keywordPattern: '*',
                channelBaseId: NotificationChannels.academicChannelId(
                  fallbackChannelKind,
                  resolvedFallback,
                ),
                channelVersion: 1,
                soundResourceName: resolvedFallback,
              )
            : null);

    await _dispatcher.dispatchNotification(
      payload: payload,
      rule: effectiveRule,
      siteName: siteName,
    );

    await _logDispatch(payload, effectiveRule);
    await _pruneIfDue();

    return NotificationRouteResult(
      dispatched: true,
      matchedRule: matched,
    );
  }

  /// Memilih aturan dengan prioritas tertinggi yang cocok dengan [payload].
  /// Daftar [rules] diasumsikan sudah urut `priority DESC` (atau akan diurutkan).
  static NotificationRule? matchRule(
    WebNotificationPayload payload,
    List<NotificationRule> rules,
  ) {
    final sorted = List<NotificationRule>.of(
      rules.where((r) => r.isEnabled),
    )..sort((a, b) => b.priority.compareTo(a.priority));

    for (final rule in sorted) {
      if (matchesRule(payload, rule)) return rule;
    }
    return null;
  }

  static bool matchesRule(
    WebNotificationPayload payload,
    NotificationRule rule,
  ) {
    final pattern = rule.keywordPattern.trim();
    if (pattern.isEmpty) return false;
    final candidates = switch (rule.matchTarget) {
      MatchTarget.title => <String>[payload.title],
      MatchTarget.body => <String>[payload.body],
      MatchTarget.both => <String>[payload.title, payload.body],
      MatchTarget.tag => <String>[payload.tag ?? ''],
    };
    return candidates.any((text) => _matchesPattern(text, pattern));
  }

  static bool _matchesPattern(String text, String pattern) {
    if (text.isEmpty) return false;
    if (pattern == '*') return true;

    // Jika berisi koma tanpa quantifier `{m,n}`, perlakukan sebagai daftar
    // kata kunci pemisah koma (regex atau substring per item).
    if (pattern.contains(',') && !pattern.contains('{')) {
      for (final raw in pattern.split(',')) {
        final token = raw.trim();
        if (token.isEmpty) continue;
        if (_matchesSingle(text, token)) return true;
      }
      return false;
    }
    return _matchesSingle(text, pattern);
  }

  static bool _matchesSingle(String text, String pattern) {
    try {
      return RegExp(pattern, caseSensitive: false).hasMatch(text);
    } on FormatException {
      return text.toLowerCase().contains(pattern.toLowerCase());
    }
  }

  Future<void> _logDispatch(
    WebNotificationPayload payload,
    NotificationRule? rule,
  ) async {
    try {
      final channel = rule?.channelId ?? 'default';
      await _sessionLogs?.add(
        siteId: payload.siteId,
        type: SessionEventType.notifDispatched,
        message: 'Notifikasi (${payload.source.value}) via kanal $channel.',
      );
    } catch (_) {
      // Jangan gagalkan notifikasi hanya karena log gagal ditulis.
    }
  }

  Future<void> _pruneIfDue() async {
    final nowMs = _clock();
    // Bersihkan maksimal sekali setiap 6 jam agar hemat kueri.
    if (nowMs - _lastPruneMs < const Duration(hours: 6).inMilliseconds) return;
    _lastPruneMs = nowMs;
    try {
      await _notifLogs.pruneOld(
        now: DateTime.fromMillisecondsSinceEpoch(nowMs),
      );
    } catch (_) {
      // Diabaikan.
    }
  }
}

