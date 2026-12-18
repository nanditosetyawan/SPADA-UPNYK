import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/notification_channels.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/course_forum.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/notification_inbox_item.dart';
import 'package:webvault/data/models/notification_rule.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/models/web_notification_payload.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_inbox_repository.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/notification_rule_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/notification_poller.dart';
import 'package:webvault/engine/moodle/account_session_cleaner.dart';
import 'package:webvault/engine/moodle/spada_parser.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/engine/notifications/notification_router.dart';
import 'package:webvault/engine/notifications/spada_notification_combiner.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/course_detail_screen.dart';
import 'package:webvault/presentation/screens/course_forum_screen.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/screens/notification_inbox_screen.dart';
import 'package:webvault/presentation/screens/settings_screen.dart';

class _MemVault extends SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig();
}

class _MemSiteRepo extends SiteRepository {
  _MemSiteRepo(this.site) : super(AppDatabase(), _MemVault());

  final SiteProfile site;
  Map<String, dynamic>? meta = <String, dynamic>{
    'sesskey': 'sess123',
    'userid': '7788',
  };

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async => null;

  @override
  Future<SiteProfile?> getById(String id) async => id == site.id ? site : null;

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async => meta;

  @override
  Future<void> saveSessionMeta(
    String siteId,
    Map<String, dynamic> next,
  ) async {
    meta = Map<String, dynamic>.of(next);
  }

  @override
  Future<void> clearSessionMeta(String siteId) async {
    meta = null;
  }

  @override
  Future<void> clearCookies(String siteId) async {}
}

class _MemAcademicRepo extends AcademicRepository {
  _MemAcademicRepo(this.courses) : super(AppDatabase());
  final List<SiteCourse> courses;
  bool cleared = false;

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      cleared ? const <SiteCourse>[] : courses;

  @override
  Future<SiteCourse?> getCourseById(String id) async {
    if (cleared) return null;
    for (final c in courses) {
      if (c.id == id) return c;
    }
    return null;
  }

  @override
  Future<void> clearAllAcademicDataForSite(String siteId) async {
    cleared = true;
  }
}

class _MemInboxRepo extends NotificationInboxRepository {
  _MemInboxRepo() : super(AppDatabase());

  final List<NotificationInboxItem> items = <NotificationInboxItem>[];
  final Set<String> seenCmidsByApp = <String>{};

  @override
  Future<bool> insertIfNew(NotificationInboxItem item) async {
    if (items.any((e) => e.siteId == item.siteId && e.externalId == item.externalId)) {
      return false;
    }
    items.add(item);
    return true;
  }

  @override
  Future<int> insertAllSilent(List<NotificationInboxItem> list) async {
    var added = 0;
    for (final it in list) {
      if (await insertIfNew(it)) added++;
    }
    return added;
  }

  @override
  Future<bool> hasActivityOrReminderForCmid(String siteId, String cmid) async {
    if (seenCmidsByApp.contains(cmid)) return true;
    return items.any(
      (e) =>
          e.siteId == siteId &&
          e.cmid == cmid &&
          e.origin != NotificationOrigin.spadaOfficial,
    );
  }

  @override
  Future<List<NotificationInboxItem>> getForSite(
    String siteId, {
    NotificationOrigin? origin,
    bool officialOnly = false,
    bool appOnly = false,
    int limit = 250,
  }) async {
    final sorted = List<NotificationInboxItem>.of(
      items.where((e) => e.siteId == siteId),
    )..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return sorted;
  }

  @override
  Future<int> unreadCountForSite(String siteId) async =>
      items.where((e) => e.siteId == siteId && !e.isRead).length;

  @override
  Future<void> markRead(String id) async {
    final idx = items.indexWhere((e) => e.id == id);
    if (idx >= 0) items[idx] = items[idx].copyWith(isRead: true);
  }

  @override
  Future<void> markAllRead(String siteId) async {
    for (var i = 0; i < items.length; i++) {
      if (items[i].siteId == siteId) items[i] = items[i].copyWith(isRead: true);
    }
  }

  @override
  Future<int> pruneExcess(String siteId, {int keepLatest = 300}) async => 0;

  @override
  Future<int> clearForSite(String siteId) async {
    final before = items.length;
    items.removeWhere((e) => e.siteId == siteId);
    return before - items.length;
  }

  @override
  Future<bool> hasOfficialActivityAlertForCmid(
    String siteId,
    String cmid,
  ) async {
    return items.any(
      (e) =>
          e.siteId == siteId &&
          e.cmid == cmid &&
          e.origin == NotificationOrigin.spadaOfficial &&
          (e.category == NotificationCategory.task ||
              e.category == NotificationCategory.material ||
              e.category == NotificationCategory.attendance),
    );
  }
}

class _ScanCourseAcademicRepo extends AcademicRepository {
  _ScanCourseAcademicRepo(this.course) : super(AppDatabase());

  SiteCourse course;
  final Map<String, CourseItem> storedItems = <String, CourseItem>{};

  @override
  Future<SiteCourse?> getCourseById(String id) async =>
      id == course.id ? course : null;

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      <SiteCourse>[course];

  @override
  Future<List<CourseItem>> getItemsByCourse(String courseId) async =>
      storedItems.values.toList(growable: false);

  @override
  Future<CourseItemDiff> upsertCourseItems(
    SiteCourse c,
    List<CourseItem> incoming,
    int syncedAtMs,
  ) async {
    final newMats = <CourseItem>[];
    final newTasks = <CourseItem>[];
    for (final it in incoming) {
      if (!storedItems.containsKey(it.id)) {
        if (it.category == CourseItemCategory.task) {
          newTasks.add(it);
        } else if (it.category == CourseItemCategory.material) {
          newMats.add(it);
        }
      }
      storedItems[it.id] = it;
    }
    return CourseItemDiff(newMaterials: newMats, newTasks: newTasks);
  }

  @override
  Future<List<CourseTaskWithCourse>> getTasksNeedingDeadlineCheck(
    String siteId,
  ) async =>
      const <CourseTaskWithCourse>[];

  @override
  Future<List<AttendanceSessionWithCourse>> getMonitorableAttendanceSessions(
    String siteId,
  ) async =>
      const <AttendanceSessionWithCourse>[];

  @override
  Future<List<AttendanceScheduleWithCourse>> getAllEnabledSchedulesForSite(
    String siteId,
  ) async =>
      const <AttendanceScheduleWithCourse>[];

  @override
  Future<void> updateCourseSyncMetadata(
    String courseId, {
    int? attendanceCmid,
    String? attendanceUrl,
    int? baselineSyncedAt,
    required int lastSyncedAt,
  }) async {
    course = course.copyWith(
      attendanceCmid: attendanceCmid ?? course.attendanceCmid,
      attendanceUrl: attendanceUrl ?? course.attendanceUrl,
      baselineSyncedAt: baselineSyncedAt ?? course.baselineSyncedAt,
      lastSyncedAt: lastSyncedAt,
    );
  }
}

class _MemLogRepo extends NotificationLogRepository {
  _MemLogRepo() : super(AppDatabase());
  final Set<String> hashes = <String>{};

  @override
  Future<bool> markSeenIfNew(WebNotificationPayload payload) async =>
      hashes.add(NotificationLogRepository.hashOf(payload));

  @override
  Future<int> pruneOld({
    Duration retention = const Duration(days: 30),
    DateTime? now,
  }) async =>
      0;

  @override
  Future<int> clearForSite(String siteId) async {
    hashes.clear();
    return 1;
  }
}

class _EmptyRuleRepo extends NotificationRuleRepository {
  _EmptyRuleRepo() : super(AppDatabase());
  @override
  Future<List<NotificationRule>> getEnabledBySite(String siteId) async =>
      const <NotificationRule>[];
}

class _SpyDispatcher implements NotificationDispatcher {
  final List<WebNotificationPayload> sent = <WebNotificationPayload>[];
  @override
  Future<void> dispatchNotification({
    required WebNotificationPayload payload,
    NotificationRule? rule,
    String? siteName,
  }) async {
    sent.add(payload);
  }

  @override
  Future<void> showManualActionRequired({
    required String siteId,
    required String siteName,
    String? reason,
    String? targetUrl,
  }) async {}
}

class _StubServiceStatusNotifier extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState(
        isRunning: true,
        activeSiteCount: 1,
        notificationGranted: true,
        batteryOptimizationIgnored: true,
      );
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions, String) handler;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final raw = options.data?.toString() ?? '';
    return handler(options, raw);
  }
}

void main() {
  final site = SpadaPreset.createProfile(id: 'spada_comb', nowMs: 1);
  const course = SiteCourse(
    id: 'c_iak',
    siteId: 'spada_comb',
    remoteCourseId: 56810,
    shortname: 'IAK',
    fullname: 'Integrasi Aplikasi Korporasi SI-A (20261)',
    semesterCode: '20261',
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=56810',
  );

  group('Simulasi 10x Gabungan Notifikasi Resmi SPADA + Pengingat App', () {
    test('Skenario 1-6: Baseline silent, submissionreceipt, anti-bentrok cmid, forum & idempoten',
        () async {
      final siteRepo = _MemSiteRepo(site);
      final acadRepo = _MemAcademicRepo([course]);
      final inboxRepo = _MemInboxRepo();
      final dispatcher = _SpyDispatcher();
      final router = NotificationRouter(
        notificationLogs: _MemLogRepo(),
        rules: _EmptyRuleRepo(),
        dispatcher: dispatcher,
        notificationInbox: inboxRepo,
      );
      final combiner = SpadaNotificationCombiner(
        sites: siteRepo,
        academicRepo: acadRepo,
        inboxRepo: inboxRepo,
        router: router,
        clock: () => 2000000,
      );

      // 1. Login pertama / baseline seed tidak memicu push Android meski ada item unread.
      final seedRes = await combiner.ingestOfficialNotifications(
        site,
        const [
          SpadaOfficialNotification(
            remoteId: 3093958,
            subject: 'Pengumuman Lama',
            body: 'Arsip semester lalu',
            createdAt: 1700000000000,
            isRead: false,
            component: 'mod_forum',
            eventType: 'posts',
            remoteCourseId: 56810,
            category: NotificationCategory.forum,
          ),
        ],
        triggerPush: true,
      );
      expect(seedRes.baselineSeeded, isTrue);
      expect(seedRes.insertedCount, 1);
      expect(seedRes.pushedCount, 0);
      expect(dispatcher.sent, isEmpty);

      // 2. Scanner lokal sudah melaporkan cmid 855325.
      inboxRepo.seenCmidsByApp.add('855325');

      // 3. Poll berikutnya membawa 3 notifikasi baru unread:
      //    (a) submission receipt untuk cmid 855325 -> WAJIB bunyi (unik dari SPADA!)
      //    (b) due reminder mod_assign untuk cmid 855325 -> TERSARING (sudah ditangani scanner)
      //    (c) pengumuman forum baru -> WAJIB bunyi
      final nextRes = await combiner.ingestOfficialNotifications(
        site,
        const [
          SpadaOfficialNotification(
            remoteId: 3102167,
            subject: 'Anda telah mengajukan pengajuan tugas',
            body: '<p>Tanda terima pengumpulan Tugas 1</p>',
            contextUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=855325',
            createdAt: 1700001000000,
            isRead: false,
            component: 'mod_assign',
            eventType: 'assign_notification',
            cmid: '855325',
            remoteCourseId: 56810,
            messageType: 'submissionreceipt',
            category: NotificationCategory.receipt,
          ),
          SpadaOfficialNotification(
            remoteId: 3102168,
            subject: 'Tugas 1 segera berakhir',
            body: 'Batas pengumpulan mendekat',
            contextUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=855325',
            createdAt: 1700002000000,
            isRead: false,
            component: 'mod_assign',
            eventType: 'assign_notification',
            cmid: '855325',
            remoteCourseId: 56810,
            category: NotificationCategory.task,
          ),
          SpadaOfficialNotification(
            remoteId: 3102169,
            subject: 'Perubahan Jadwal Kuliah',
            body: 'Kelas dipindah ke ruang lab',
            contextUrl: 'https://spada.upnyk.ac.id/mod/forum/discuss.php?d=63884',
            createdAt: 1700003000000,
            isRead: false,
            component: 'mod_forum',
            eventType: 'posts',
            remoteCourseId: 56810,
            category: NotificationCategory.forum,
          ),
        ],
        triggerPush: true,
      );

      expect(nextRes.baselineSeeded, isFalse);
      expect(nextRes.insertedCount, 3); // Semua tersimpan lengkap di Kotak Notifikasi.
      expect(nextRes.pushedCount, 2); // Hanya tanda terima + forum yang membunyikan HP.
      expect(dispatcher.sent, hasLength(2));
      expect(dispatcher.sent.map((e) => e.externalId), ['spada:3102167', 'spada:3102169']);

      // 4. Poll ulang idempoten tidak mengulang insert ataupun bunyi.
      final dupRes = await combiner.ingestOfficialNotifications(
        site,
        const [
          SpadaOfficialNotification(
            remoteId: 3102167,
            subject: 'Anda telah mengajukan pengajuan tugas',
            body: 'Tanda terima pengumpulan Tugas 1',
            createdAt: 1700001000000,
            isRead: false,
            category: NotificationCategory.receipt,
          ),
        ],
        triggerPush: true,
      );
      expect(dupRes.insertedCount, 0);
      expect(dupRes.pushedCount, 0);

      // 5. Anti-zombie guard: notifikasi resmi yg berumur >1 bulan kalender dari
      //    waktu buatnya tidak masuk lagi walau Moodle mengembalikan ulang.
      final dec1Clock = DateTime(2027, 1, 5, 10, 0).millisecondsSinceEpoch;
      final oldCombiner = SpadaNotificationCombiner(
        sites: siteRepo,
        academicRepo: acadRepo,
        inboxRepo: inboxRepo,
        router: router,
        clock: () => dec1Clock,
      );
      final zombieRes = await oldCombiner.ingestOfficialNotifications(
        site,
        [
          SpadaOfficialNotification(
            remoteId: 3999001,
            subject: 'Notifikasi Lama 1 Des',
            body: 'Sudah berumur 1 bulan lewat.',
            createdAt: DateTime(2026, 12, 1, 9, 0).millisecondsSinceEpoch,
            isRead: false,
            category: NotificationCategory.forum,
          ),
        ],
        triggerPush: true,
      );
      expect(zombieRes.insertedCount, 0);
      expect(zombieRes.pushedCount, 0);
    });

    test('Skenario 7-9: Parser popup JSON (HTML bersih + authExpired), anti-tabrakan ID 888/889, & NotificationPoller baseline bypass',
        () async {
      // Parser JSON popup SPADA.
      final raw = jsonEncode([
        {
          'error': false,
          'data': {
            'notifications': [
              {
                'id': 9101,
                'subject': '<b>Nilai Dirilis</b>',
                'smallmessage': '<p>Skor UTS<br>Sudah dinilai</p>',
                'contexturl': 'https://spada.upnyk.ac.id/grade/report/user/index.php?id=56810',
                'timecreated': 1700005000,
                'read': false,
                'deleted': false,
                'component': 'gradereport_user',
                'eventtype': 'grade',
                'customdata': '{"courseid":"56810"}',
              }
            ],
          },
        }
      ]);
      final parsed = SpadaParser.parsePopupNotificationsJson(raw);
      expect(parsed.ok, isTrue);
      expect(parsed.notifications.single.subject, 'Nilai Dirilis');
      expect(parsed.notifications.single.body, 'Skor UTS\nSudah dinilai');
      expect(parsed.notifications.single.category, NotificationCategory.grade);

      // Pastikan ID akademik tidak pernah menabrak ID layanan 888 / progres 889.
      for (var i = 0; i < 500; i++) {
        final nid = LocalNotificationService.academicNotificationId('seed_$i');
        expect(nid, greaterThanOrEqualTo(10000));
        expect(nid, isNot(NotificationChannels.serviceNotificationId));
        expect(nid, isNot(NotificationChannels.syncProgressNotificationId));
      }

      // NotificationPoller tetap menyedot baseline walau unread count == 0 pertama kali.
      final siteRepo = _MemSiteRepo(site);
      final acadRepo = _MemAcademicRepo([course]);
      final inboxRepo = _MemInboxRepo();
      final dispatcher = _SpyDispatcher();
      final router = NotificationRouter(
        notificationLogs: _MemLogRepo(),
        rules: _EmptyRuleRepo(),
        dispatcher: dispatcher,
        notificationInbox: inboxRepo,
      );
      final combiner = SpadaNotificationCombiner(
        sites: siteRepo,
        academicRepo: acadRepo,
        inboxRepo: inboxRepo,
        router: router,
        clock: () => 1700001000000,
      );
      final adapter = _MockAdapter((opts, body) async {
        expect(opts.uri.queryParameters['info'],
            'message_popup_get_popup_notifications');
        return ResponseBody.fromString(
          jsonEncode([
            {
              'error': false,
              'data': {
                'notifications': [
                  {
                    'id': 8801,
                    'subject': 'Riwayat Lonceng',
                    'smallmessage': 'Sudah dibaca di web',
                    'timecreated': 1700000500,
                    'read': true,
                    'deleted': false,
                    'component': 'mod_forum',
                    'customdata': '{"courseid":"56810"}',
                  }
                ],
              },
            }
          ]),
          200,
        );
      });
      final poller = NotificationPoller(
        sites: siteRepo,
        router: router,
        spadaCombiner: combiner,
        dio: Dio()..httpClientAdapter = adapter,
        enableUnreadCountGate: true,
      );
      final pollOut = await poller.pollRest(site);
      expect(pollOut.dispatchedCount, 0);
      expect(inboxRepo.items, hasLength(1));
      expect(siteRepo.meta?['spadaPopupBaselineAt'], isNotNull);

      // AccountSessionCleaner wajib menghapus seluruh kotak notifikasi akun lama.
      await AccountSessionCleaner.clearAccountData(
        site: site,
        sites: siteRepo,
        academic: acadRepo,
        notificationInbox: inboxRepo,
        clearCookies: false,
        clearWebViewCookies: false,
      );
      expect(inboxRepo.items, isEmpty);
      expect(siteRepo.meta, isNull);
    });

    testWidgets(
      'Skenario 10: Kotak Notifikasi pindah ke kanan atas HomeScreen (tanpa di Settings & tanpa badge Resmi SPADA) di 300x640',
      (tester) async {
        final inboxRepo = _MemInboxRepo();
        await inboxRepo.insertIfNew(
          NotificationInboxItem(
            id: NotificationInboxItem.makeId(site.id, 'spada:9001'),
            siteId: site.id,
            origin: NotificationOrigin.spadaOfficial,
            category: NotificationCategory.receipt,
            externalId: 'spada:9001',
            courseId: course.id,
            courseName: 'Integrasi Aplikasi Korporasi SI-A',
            title: 'Tanda Terima Tugas 2',
            body: 'Tugas berhasil diterima server SPADA.',
            targetUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=55',
            remoteNotificationId: 9001,
            isRead: false,
            createdAt: DateTime.now().millisecondsSinceEpoch - 120000,
            receivedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await inboxRepo.insertIfNew(
          NotificationInboxItem(
            id: NotificationInboxItem.makeId(site.id, 'eval:${site.id}:9002'),
            siteId: site.id,
            origin: NotificationOrigin.appReminder,
            category: NotificationCategory.attendance,
            externalId: 'eval:${site.id}:9002',
            title: 'Presensi Dibuka · Integrasi Aplikasi Korporasi',
            body: 'Silakan isi presensi pertemuan hari ini.',
            isRead: true,
            createdAt: DateTime.now().millisecondsSinceEpoch - 240000,
            receivedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );

        await tester.binding.setSurfaceSize(const Size(300, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        // 1. SettingsScreen tidak lagi memuat baris Kotak Notifikasi.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(_MemVault()),
              notificationInboxRepositoryProvider.overrideWithValue(inboxRepo),
              serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
              notificationInboxProvider.overrideWith(
                (ref, id) => inboxRepo.getForSite(id),
              ),
              unreadInboxCountProvider.overrideWith(
                (ref, id) => inboxRepo.unreadCountForSite(id),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(300, 640),
                  disableAnimations: true,
                ),
                child: SettingsScreen(site: site),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings_notif_inbox_row')),
          findsNothing,
        );
        expect(find.text('Kotak Notifikasi'), findsNothing);

        // 2. HomeScreen menampilkan tombol Kotak Notifikasi di kanan atas header.
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              secureVaultProvider.overrideWithValue(_MemVault()),
              appSecurityConfigProvider.overrideWith(
                (ref) async => const AppSecurityConfig(),
              ),
              academicRepositoryProvider
                  .overrideWithValue(_MemAcademicRepo(<SiteCourse>[course])),
              notificationInboxRepositoryProvider.overrideWithValue(inboxRepo),
              notificationInboxProvider.overrideWith(
                (ref, id) => inboxRepo.getForSite(id),
              ),
              unreadInboxCountProvider.overrideWith(
                (ref, id) => inboxRepo.unreadCountForSite(id),
              ),
              spadaAccountProvider.overrideWith(
                (ref) async => SpadaAccountSnapshot(
                  site: site,
                  isLoggedIn: true,
                  username: '124240083',
                  displayName: 'Dito',
                ),
              ),
              courseSummariesProvider(
                (siteId: site.id, currentOnly: true),
              ).overrideWith(
                (ref) async => <CourseSummary>[
                  CourseSummary(
                    course: course,
                    totalTasks: 1,
                    pendingTasks: 1,
                    materialCount: 0,
                    scheduleCount: 0,
                  ),
                ],
              ),
              siteTasksProvider(
                (siteId: site.id, currentOnly: true),
              ).overrideWith((ref) async => const <CourseTaskWithCourse>[]),
              siteSchedulesProvider(site.id).overrideWith(
                (ref) async => const <AttendanceScheduleWithCourse>[],
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(300, 640),
                  disableAnimations: true,
                ),
                child: const HomeScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final homeInboxBtn = find.byKey(const ValueKey('home_notif_inbox_btn'));
        expect(homeInboxBtn, findsOneWidget);
        await tester.tap(homeInboxBtn);
        await tester.pumpAndSettle();

        expect(find.byType(NotificationInboxScreen), findsOneWidget);
        expect(find.text('Tanda Terima Tugas 2'), findsOneWidget);
        expect(find.text('1 belum dibaca'), findsOneWidget);
        // Badge kapsul 'Pemindai' / 'Resmi SPADA' di dalam card sudah dihapus
        // ('Resmi SPADA' hanya muncul sekali di tab filter atas).
        expect(find.text('Pemindai'), findsNothing);
        expect(find.text('Resmi SPADA'), findsOneWidget);

        // Filter Resmi SPADA.
        await tester.tap(find.byKey(const ValueKey('inbox_filter_official')));
        await tester.pumpAndSettle();
        expect(find.text('Tanda Terima Tugas 2'), findsOneWidget);
        expect(
          find.text('Presensi Dibuka · Integrasi Aplikasi Korporasi'),
          findsNothing,
        );

        // Kembali ke Semua lalu tandai semua dibaca.
        await tester.tap(find.byKey(const ValueKey('inbox_filter_all')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('inbox_mark_all_read_btn')));
        await tester.pumpAndSettle();
        expect(find.text('1 belum dibaca'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'Skenario 11: Reverse-order anti-bentrok (SPADA official dulu -> CourseScanner belakangan tidak bunyi 2x)',
      () async {
        final siteRepo = _MemSiteRepo(site);
        final baselineCourse = course.copyWith(baselineSyncedAt: 1000000);
        final scanRepo = _ScanCourseAcademicRepo(baselineCourse);
        final inboxRepo = _MemInboxRepo();
        final dispatcher = _SpyDispatcher();
        final router = NotificationRouter(
          notificationLogs: _MemLogRepo(),
          rules: _EmptyRuleRepo(),
          dispatcher: dispatcher,
          notificationInbox: inboxRepo,
        );

        // Receipt tidak menghalangi deteksi item baru, tapi alert task/material spada menghalangi bunyi kedua.
        await inboxRepo.insertIfNew(
          NotificationInboxItem(
            id: NotificationInboxItem.makeId(site.id, 'spada:7777'),
            siteId: site.id,
            origin: NotificationOrigin.spadaOfficial,
            category: NotificationCategory.task,
            externalId: 'spada:7777',
            cmid: '855400',
            courseId: course.id,
            title: 'Tugas Baru dari Lonceng SPADA',
            body: 'Batas pengumpulan minggu ini',
            createdAt: 1700009000000,
            receivedAt: 1700009000000,
          ),
        );
        expect(
          await inboxRepo.hasOfficialActivityAlertForCmid(site.id, '855400'),
          isTrue,
        );

        final dio = Dio()
          ..httpClientAdapter = _MockAdapter((opts, body) async {
            if (opts.uri.path == '/course/view.php') {
              return ResponseBody.fromString(
                '''
                <div id="region-main">
                  <ul class="topics">
                    <li id="section-1" class="section main">
                      <ul class="section">
                        <li id="module-855400" class="activity assign modtype_assign">
                          <a class="aalink" href="https://spada.upnyk.ac.id/mod/assign/view.php?id=855400">
                            <span class="instancename">Tugas Arsitektur Enterprise</span>
                          </a>
                        </li>
                      </ul>
                    </li>
                  </ul>
                </div>
                ''',
                200,
              );
            }
            return ResponseBody.fromString('<html></html>', 200);
          });

        final syncSvc = SpadaSyncService(
          sites: siteRepo,
          academicRepo: scanRepo,
          router: router,
          notificationInbox: inboxRepo,
          dio: dio,
        );

        final res = await syncSvc.syncCourseOnDemand(site, baselineCourse.id);
        expect(res.ok, isTrue);
        // Tugas terdeteksi di DB, item:855400 masuk kotak masuk hening, TAPI dispatcher tidak membunyikan HP ke-2 kali!
        expect(scanRepo.storedItems.values.any((i) => i.remoteCmid == '855400'),
            isTrue);
        expect(
          inboxRepo.items.any((e) => e.externalId == 'item:855400'),
          isTrue,
        );
        expect(dispatcher.sent, isEmpty);
      },
    );

    testWidgets(
      'Skenario 12: Card pendek langsung direct, card panjang 1x expand tanpa tombol -> 1x klik lagi direct, close halaman mereset expand, & empty state centered tanpa tombol',
      (tester) async {
        final fullAnnouncement = List<String>.filled(
          18,
          'Mahasiswa wajib mengunggah laporan praktikum beserta lampiran log uji coba sebelum hari Jumat pukul 23:59 WIB.',
        ).join(' ');
        expect(fullAnnouncement.length, greaterThan(600));
        expect(fullAnnouncement.length, lessThan(2400));

        final parsedLong = SpadaParser.parsePopupNotificationsJson(
          jsonEncode([
            {
              'error': false,
              'data': {
                'notifications': [
                  {
                    'id': 9201,
                    'subject': 'Pengumuman Praktikum',
                    'smallmessage': 'Mahasiswa wajib mengunggah laporan...',
                    'fullmessage': fullAnnouncement,
                    'contexturl':
                        'https://spada.upnyk.ac.id/mod/forum/discuss.php?d=512',
                    'timecreated':
                        DateTime.now().millisecondsSinceEpoch ~/ 1000 - 300,
                    'read': false,
                    'deleted': false,
                    'component': 'mod_forum',
                    'eventtype': 'posts',
                    'customdata': '{"courseid":"56810"}',
                  }
                ],
              },
            }
          ]),
        );
        expect(parsedLong.ok, isTrue);
        expect(parsedLong.notifications.single.body, fullAnnouncement);

        final inboxItem = parsedLong.notifications.single.toInboxItem(
          siteId: site.id,
          receivedAt: DateTime.now().millisecondsSinceEpoch,
          resolvedCourseId: course.id,
          resolvedCourseName: course.fullname,
        );
        expect(inboxItem.body, fullAnnouncement);
        expect(
          NotificationInboxItem.capBodyText('A' * 3000).length,
          2400,
        );

        final inboxRepo = _MemInboxRepo();
        final academicRepo = _MemAcademicRepo(<SiteCourse>[course]);
        await inboxRepo.insertIfNew(inboxItem);
        // Notifikasi pendek khas receipt -> 1x tap langsung direct ke detail matkul tanpa expand.
        await inboxRepo.insertIfNew(
          NotificationInboxItem(
            id: NotificationInboxItem.makeId(site.id, 'spada:9202'),
            siteId: site.id,
            origin: NotificationOrigin.spadaOfficial,
            category: NotificationCategory.receipt,
            externalId: 'spada:9202',
            courseId: course.id,
            courseName: course.fullname,
            title: 'Tugas Evaluasi Akhir terkumpul',
            body: 'Pengumpulan tugas berhasil tercatat.',
            targetUrl: course.viewUrl,
            isRead: true,
            createdAt: DateTime.now().millisecondsSinceEpoch - 60000,
            receivedAt: DateTime.now().millisecondsSinceEpoch - 60000,
          ),
        );

        tester.view.physicalSize = const Size(360, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        Widget buildScopedInboxHost() => ProviderScope(
              overrides: [
                secureVaultProvider.overrideWithValue(_MemVault()),
                academicRepositoryProvider.overrideWithValue(academicRepo),
                notificationInboxRepositoryProvider.overrideWithValue(inboxRepo),
                notificationInboxProvider.overrideWith(
                  (ref, id) => inboxRepo.getForSite(id),
                ),
                unreadInboxCountProvider.overrideWith(
                  (ref, id) => inboxRepo.unreadCountForSite(id),
                ),
                courseForumsProvider.overrideWith(
                  (ref, arg) async => const CourseForumIndexFetchResult(ok: true),
                ),
                courseSummariesProvider.overrideWith((ref, arg) async => const []),
                courseDetailProvider(course.id).overrideWith(
                  (ref) async => CourseDetailData(
                    course: course,
                    items: const [],
                    sessions: const [],
                    schedules: const [],
                  ),
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: Builder(
                  builder: (ctx) => Scaffold(
                    body: Center(
                      child: ElevatedButton(
                        key: const ValueKey<String>('open_inbox_host'),
                        onPressed: () {
                          Navigator.of(ctx).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => NotificationInboxScreen(site: site),
                            ),
                          );
                        },
                        child: const Text('Buka Inbox'),
                      ),
                    ),
                  ),
                ),
              ),
            );

        await tester.pumpWidget(buildScopedInboxHost());
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey<String>('open_inbox_host')));
        await tester.pumpAndSettle();

        final longCardFinder =
            find.byKey(const ValueKey<String>('inbox_item_spada:9201'));
        final shortCardFinder =
            find.byKey(const ValueKey<String>('inbox_item_spada:9202'));

        expect(longCardFinder, findsOneWidget);
        expect(shortCardFinder, findsOneWidget);
        expect(find.text('Buka Forum'), findsNothing);
        expect(find.text('Buka Aktivitas'), findsNothing);
        expect(find.text('Tutup'), findsNothing);
        expect(find.text('1 belum dibaca'), findsOneWidget);

        // Card pendek (spada:9202): tap 1x langsung direct ke halaman tujuan tanpa expand.
        await tester.tap(shortCardFinder);
        await tester.pumpAndSettle();
        expect(find.byType(CourseDetailScreen), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(CourseDetailScreen),
            matching: find.byTooltip('Kembali'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(NotificationInboxScreen), findsOneWidget);

        final collapsedSize = tester.getSize(longCardFinder);
        // Card panjang: tap 1 -> expand mulus tanpa memunculkan tombol apa pun & tandai dibaca.
        await tester.tap(longCardFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        final midSize = tester.getSize(longCardFinder);
        expect(midSize.height, greaterThan(collapsedSize.height));

        await tester.pumpAndSettle();
        final expandedSize = tester.getSize(longCardFinder);
        expect(expandedSize.height, greaterThan(midSize.height));
        expect(find.byType(NotificationInboxScreen), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('inbox_open_spada:9201')),
            findsNothing);
        expect(find.text('Buka Forum'), findsNothing);
        expect(find.text('Tutup'), findsNothing);
        expect(find.text('1 belum dibaca'), findsNothing);

        // Close halaman Notifikasi -> buka kembali -> expand otomatis tertutup.
        await tester.tap(
          find.descendant(
            of: find.byType(NotificationInboxScreen),
            matching: find.byTooltip('Kembali'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey<String>('open_inbox_host')));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(longCardFinder).height,
          closeTo(collapsedSize.height, 1.5),
        );

        // Expand lalu tap ke-2 -> langsung direct ke CourseForumScreen tujuan!
        await tester.tap(longCardFinder);
        await tester.pumpAndSettle();
        await tester.tapAt(
          tester.getTopLeft(longCardFinder) + const Offset(48, 28),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.byType(CourseForumScreen), findsOneWidget);

        // Empty state di semua tab (Pengingat, Resmi SPADA, Semua) tanpa tombol Periksa Notifikasi & rata tengah vertikal.
        final emptyRepo = _MemInboxRepo();
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              secureVaultProvider.overrideWithValue(_MemVault()),
              notificationInboxRepositoryProvider.overrideWithValue(emptyRepo),
              notificationInboxProvider.overrideWith(
                (ref, id) => emptyRepo.getForSite(id),
              ),
              unreadInboxCountProvider.overrideWith(
                (ref, id) => emptyRepo.unreadCountForSite(id),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: NotificationInboxScreen(site: site),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final tab in <String>['Semua', 'Resmi SPADA', 'Pengingat']) {
          await tester.tap(find.text(tab));
          await tester.pumpAndSettle();
          expect(find.text('Periksa Notifikasi'), findsNothing);
        }

        // Cek posisi rata tengah vertikal dinamis di tab Pengingat pada tinggi 760.
        final emptyMsg = find.text(
          'Belum ada riwayat pengingat deadline, materi baru, atau presensi dari aplikasi.',
        );
        expect(emptyMsg, findsOneWidget);
        final msgCenterY = tester.getCenter(emptyMsg).dy;
        expect(msgCenterY, inInclusiveRange(360.0, 560.0));

        // Pastikan tetap dinamis rata tengah pada layar kecil 300x640 tanpa overflow.
        tester.view.physicalSize = const Size(300, 640);
        await tester.pumpAndSettle();
        final smallCenterY = tester.getCenter(emptyMsg).dy;
        expect(smallCenterY, inInclusiveRange(290.0, 470.0));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
