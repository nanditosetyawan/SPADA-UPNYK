import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/data/models/notification_rule.dart';
import 'package:webvault/data/models/web_notification_payload.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/notification_rule_repository.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/engine/notifications/notification_router.dart';

class _FakeNotificationLogRepository extends NotificationLogRepository {
  _FakeNotificationLogRepository() : super(AppDatabase());

  final Set<String> _seen = <String>{};

  @override
  Future<bool> hasSeen(String hashId) async => _seen.contains(hashId);

  @override
  Future<bool> markSeenIfNew(WebNotificationPayload payload) async {
    final hash = NotificationLogRepository.hashOf(payload);
    return _seen.add(hash);
  }

  @override
  Future<int> pruneOld({
    Duration retention = const Duration(days: 30),
    DateTime? now,
  }) async =>
      0;
}

class _FakeNotificationRuleRepository extends NotificationRuleRepository {
  _FakeNotificationRuleRepository(this.rules) : super(AppDatabase());

  final List<NotificationRule> rules;

  @override
  Future<List<NotificationRule>> getEnabledBySite(String siteId) async {
    final filtered = rules
        .where((r) => r.siteId == siteId && r.isEnabled)
        .toList()
      ..sort((a, b) => b.priority.compareTo(a.priority));
    return filtered;
  }
}

class _FakeDispatcher implements NotificationDispatcher {
  final List<(WebNotificationPayload, NotificationRule?)> dispatched = [];

  @override
  Future<void> dispatchNotification({
    required WebNotificationPayload payload,
    NotificationRule? rule,
    String? siteName,
  }) async {
    dispatched.add((payload, rule));
  }

  @override
  Future<void> showManualActionRequired({
    required String siteId,
    required String siteName,
    String? reason,
    String? targetUrl,
  }) async {}
}

void main() {
  group('NotificationRouter', () {
    late _FakeNotificationLogRepository logRepo;
    late _FakeDispatcher dispatcher;

    setUp(() {
      logRepo = _FakeNotificationLogRepository();
      dispatcher = _FakeDispatcher();
    });

    test('deduplikasi menolak payload identik kedua dan tetap mengirim yang baru',
        () async {
      final router = NotificationRouter(
        notificationLogs: logRepo,
        rules: _FakeNotificationRuleRepository(const []),
        dispatcher: dispatcher,
      );

      final first = WebNotificationPayload(
        siteId: 'spada',
        source: NotificationSource.jsApi,
        externalId: 'msg-100',
        title: 'Tugas Baru',
        body: 'Pengumpulan besok',
        receivedAt: 1000,
      );
      final duplicate = first.copyWith(receivedAt: 2000);
      final distinct = first.copyWith(externalId: 'msg-101');

      final r1 = await router.route(first);
      final r2 = await router.route(duplicate);
      final r3 = await router.route(distinct);

      expect(r1.dispatched, isTrue);
      expect(r1.isDuplicate, isFalse);

      expect(r2.dispatched, isFalse);
      expect(r2.isDuplicate, isTrue);

      expect(r3.dispatched, isTrue);
      expect(dispatcher.dispatched, hasLength(2));
    });

    test('mencocokkan aturan berdasar prioritas tertinggi dan mengabaikan nonaktif',
        () async {
      const lowPriority = NotificationRule(
        id: 'r-low',
        siteId: 'spada',
        ruleName: 'Umum',
        keywordPattern: 'tugas, kuis',
        matchTarget: MatchTarget.both,
        channelBaseId: 'wv_umum',
        soundResourceName: 'notif_default',
        priority: 10,
      );
      const highPriority = NotificationRule(
        id: 'r-high',
        siteId: 'spada',
        ruleName: 'Mendesak',
        keywordPattern: r'deadline|tugas\s+akhir',
        matchTarget: MatchTarget.body,
        channelBaseId: 'wv_urgent',
        channelVersion: 2,
        soundResourceName: 'notif_urgent',
        priority: 50,
      );
      const disabledHighest = NotificationRule(
        id: 'r-off',
        siteId: 'spada',
        ruleName: 'Nonaktif',
        keywordPattern: '.*',
        channelBaseId: 'wv_off',
        soundResourceName: 'notif_message',
        priority: 999,
        isEnabled: false,
      );

      final router = NotificationRouter(
        notificationLogs: logRepo,
        rules: _FakeNotificationRuleRepository([
          lowPriority,
          highPriority,
          disabledHighest,
        ]),
        dispatcher: dispatcher,
      );

      final payload = WebNotificationPayload(
        siteId: 'spada',
        source: NotificationSource.rest,
        externalId: 'n1',
        title: 'Pengumuman Tugas',
        body: 'Batas akhir: DEADLINE malam ini',
        receivedAt: 1000,
      );

      final res = await router.route(payload);
      expect(res.dispatched, isTrue);
      expect(res.matchedRule?.id, 'r-high');
      expect(res.matchedRule?.channelId, 'wv_urgent_v2');
      expect(dispatcher.dispatched.single.$2?.id, 'r-high');
    });

    test('menggunakan fallback kanal default jika tidak ada aturan cocok',
        () async {
      const rule = NotificationRule(
        id: 'r1',
        siteId: 'spada',
        ruleName: 'Ujian',
        keywordPattern: 'uts, uas',
        matchTarget: MatchTarget.title,
        channelBaseId: 'wv_ujian',
        soundResourceName: 'notif_urgent',
        priority: 20,
      );

      final router = NotificationRouter(
        notificationLogs: logRepo,
        rules: _FakeNotificationRuleRepository([rule]),
        dispatcher: dispatcher,
      );

      final payload = WebNotificationPayload(
        siteId: 'spada',
        source: NotificationSource.dom,
        title: 'Info Akademik',
        body: 'Jadwal UTS tersedia', // matchTarget hanya title
        receivedAt: 1000,
      );

      final res = await router.route(payload);
      expect(res.dispatched, isTrue);
      expect(res.matchedRule, isNull);
    });
  });
}

