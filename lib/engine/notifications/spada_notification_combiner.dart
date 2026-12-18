import 'dart:async';

import '../../core/constants/notification_channels.dart';
import '../../core/security/secure_vault_service.dart';
import '../../data/models/notification_inbox_item.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/web_notification_payload.dart';
import '../../data/repositories/academic_repository.dart';
import '../../data/repositories/notification_inbox_repository.dart';
import '../../data/repositories/site_repository.dart';
import 'notification_router.dart';

/// Menggabungkan notifikasi resmi lonceng SPADA (`message_popup_get_popup_notifications`
/// dan `core_message_get_messages`) dengan mesin pengingat & pemindai lokal aplikasi
/// secara aman tanpa banjir notifikasi awal dan tanpa bunyi ganda pada `cmid` sama.
class SpadaNotificationCombiner {
  SpadaNotificationCombiner({
    required SiteRepository sites,
    required AcademicRepository academicRepo,
    required NotificationInboxRepository inboxRepo,
    required NotificationRouter router,
    Future<AppSecurityConfig> Function()? readSoundConfig,
    int Function()? clock,
  })  : _sites = sites,
        _academicRepo = academicRepo,
        _inboxRepo = inboxRepo,
        _router = router,
        _readSoundConfig = readSoundConfig,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SiteRepository _sites;
  final AcademicRepository _academicRepo;
  final NotificationInboxRepository _inboxRepo;
  final NotificationRouter _router;
  final Future<AppSecurityConfig> Function()? _readSoundConfig;
  final int Function() _clock;

  Future<AppSecurityConfig?> _safeReadSoundConfig() async {
    final reader = _readSoundConfig;
    if (reader == null) return null;
    try {
      return await reader();
    } catch (_) {
      return null;
    }
  }

  /// Mengecek apakah akun [siteId] sudah memiliki baseline riwayat notifikasi
  /// SPADA sehingga pemindaian awal tidak pernah membombardir tray Android.
  Future<bool> hasBaseline(String siteId) async {
    final meta = await _sites.readSessionMeta(siteId);
    if (meta?['spadaPopupBaselineAt'] != null) return true;
    return false;
  }

  /// Menyimpan daftar [notifications] dari SPADA ke kotak masuk terpadu dan
  /// memicu notifikasi push Android hanya untuk item baru belum dibaca yang
  /// tidak tumpang tindih dengan pemindai / pengingat aplikasi.
  Future<SpadaOfficialNotifSyncResult> ingestOfficialNotifications(
    SiteProfile site,
    List<SpadaOfficialNotification> notifications, {
    required bool triggerPush,
    String? baseOrigin,
  }) async {
    final nowMs = _clock();
    final meta = await _sites.readSessionMeta(site.id);
    final baselineDone = meta?['spadaPopupBaselineAt'] != null;

    final courses = await _academicRepo.getCoursesBySite(
      site.id,
      currentSemesterOnly: false,
    );
    final courseByRemoteId = <int, SiteCourse>{
      for (final c in courses) c.remoteCourseId: c,
    };

    if (!baselineDone) {
      final seedItems = notifications
          .where(
            (n) =>
                n.createdAt <= 0 ||
                NotificationInboxItem.computeOneMonthExpiryMs(n.createdAt) >
                    nowMs,
          )
          .map(
            (n) => _toInboxItem(
              site: site,
              notif: n,
              courseByRemoteId: courseByRemoteId,
              receivedAt: nowMs,
            ),
          )
          .toList(growable: false);
      final inserted = await _inboxRepo.insertAllSilent(seedItems);
      final latestMeta =
          await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
      await _sites.saveSessionMeta(site.id, <String, dynamic>{
        ...latestMeta,
        'spadaPopupBaselineAt': nowMs,
      });
      try {
        await _inboxRepo.purgeExpired(site.id, nowMs);
        if (inserted > 0) {
          await _inboxRepo.pruneExcess(site.id);
        }
      } catch (_) {}
      return SpadaOfficialNotifSyncResult(
        ok: true,
        baselineSeeded: true,
        totalFetched: notifications.length,
        insertedCount: inserted,
        pushedCount: 0,
      );
    }

    if (notifications.isEmpty) {
      try {
        await _inboxRepo.purgeExpired(site.id, nowMs);
      } catch (_) {}
      return const SpadaOfficialNotifSyncResult(
        ok: true,
        totalFetched: 0,
        insertedCount: 0,
        pushedCount: 0,
      );
    }

    final chronological = List<SpadaOfficialNotification>.of(notifications)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final cfg = await _safeReadSoundConfig();

    var insertedCount = 0;
    var pushedCount = 0;

    for (final notif in chronological) {
      // Cegah notifikasi lama (>1 bulan kalender sejak dibuat di SPADA)
      // bangkit kembali setelah dibersihkan oleh sistem retensi 1 bulan.
      if (notif.createdAt > 0 &&
          NotificationInboxItem.computeOneMonthExpiryMs(notif.createdAt) <=
              nowMs) {
        continue;
      }
      final course = notif.remoteCourseId != null
          ? courseByRemoteId[notif.remoteCourseId!]
          : null;
      final inboxItem = _toInboxItem(
        site: site,
        notif: notif,
        courseByRemoteId: courseByRemoteId,
        receivedAt: nowMs,
      );
      final inserted = await _inboxRepo.insertIfNew(inboxItem);
      if (!inserted) continue;
      insertedCount++;

      if (!triggerPush || notif.isRead) continue;

      if (notif.overlapsLocalTaskOrMaterialScan && notif.cmid != null) {
        final alreadyHandledByApp =
            await _inboxRepo.hasActivityOrReminderForCmid(
          site.id,
          notif.cmid!,
        );
        if (alreadyHandledByApp) {
          continue;
        }
      }

      final soundAndKind = _resolveChannelAndSound(
        notif: notif,
        course: course,
        config: cfg,
      );
      final pushTitle = _formatPushTitle(notif.subject, course);
      final fallbackTarget = (notif.contextUrl != null &&
              notif.contextUrl!.trim().isNotEmpty)
          ? notif.contextUrl!
          : (course?.viewUrl ?? site.baseUrl);

      final res = await _router.route(
        WebNotificationPayload(
          siteId: site.id,
          source: NotificationSource.rest,
          externalId: notif.externalId,
          title: pushTitle,
          body: inboxItem.body,
          targetUrl: fallbackTarget,
          tag: 'spada_${notif.category.value}',
          receivedAt: notif.createdAt > 0 ? notif.createdAt : nowMs,
        ),
        siteName: site.name,
        fallbackSound: soundAndKind.sound,
        fallbackChannelKind: soundAndKind.kind,
      );
      if (res.dispatched) {
        pushedCount++;
      }
    }

    try {
      await _inboxRepo.purgeExpired(site.id, nowMs);
      if (insertedCount > 0) {
        await _inboxRepo.pruneExcess(site.id);
      }
    } catch (_) {}

    return SpadaOfficialNotifSyncResult(
      ok: true,
      totalFetched: notifications.length,
      insertedCount: insertedCount,
      pushedCount: pushedCount,
    );
  }

  NotificationInboxItem _toInboxItem({
    required SiteProfile site,
    required SpadaOfficialNotification notif,
    required Map<int, SiteCourse> courseByRemoteId,
    required int receivedAt,
  }) {
    final course = notif.remoteCourseId != null
        ? courseByRemoteId[notif.remoteCourseId!]
        : null;
    final cleanCourseName = course?.fullname
        .replaceAll(RegExp(r'\s*\(\s*\d{4,6}\s*\)\s*$'), '')
        .trim();
    return notif.toInboxItem(
      siteId: site.id,
      receivedAt: receivedAt,
      resolvedCourseId: course?.id,
      resolvedCourseName:
          (cleanCourseName != null && cleanCourseName.isNotEmpty)
              ? cleanCourseName
              : notif.contextUrlName,
    );
  }

  ({String kind, String sound}) _resolveChannelAndSound({
    required SpadaOfficialNotification notif,
    required SiteCourse? course,
    required AppSecurityConfig? config,
  }) {
    switch (notif.category) {
      case NotificationCategory.task:
        return (
          kind: 'deadline',
          sound: config != null
              ? config.resolveDeadlineSoonSound(course?.deadlineSound)
              : (course?.deadlineSound ?? NotificationChannels.soundUrgent),
        );
      case NotificationCategory.attendance:
        return (
          kind: 'attendance',
          sound: config != null
              ? config.resolveAttendanceSound(course?.attendanceSound)
              : (course?.attendanceSound ?? NotificationChannels.soundUrgent),
        );
      case NotificationCategory.material:
        return (
          kind: 'material',
          sound: config != null
              ? config.resolveMaterialSound(course?.materialSound)
              : (course?.materialSound ?? NotificationChannels.soundDefault),
        );
      case NotificationCategory.receipt:
      case NotificationCategory.forum:
      case NotificationCategory.grade:
      case NotificationCategory.system:
        return (
          kind: 'material',
          sound: config != null
              ? config.resolveGeneralSound()
              : NotificationChannels.soundMessage,
        );
    }
  }

  String _formatPushTitle(String subject, SiteCourse? course) {
    final cleanSubject = subject.trim().isNotEmpty ? subject.trim() : 'Notifikasi SPADA';
    if (course == null) return cleanSubject;
    final cleanCourse = course.fullname
        .replaceAll(RegExp(r'\s*\(\s*\d{4,6}\s*\)\s*$'), '')
        .trim();
    if (cleanCourse.isEmpty ||
        cleanSubject.toLowerCase().contains(cleanCourse.toLowerCase())) {
      return cleanSubject;
    }
    return '$cleanSubject · $cleanCourse';
  }
}
