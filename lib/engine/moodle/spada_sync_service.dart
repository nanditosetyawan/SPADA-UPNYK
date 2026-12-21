import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../core/constants/app_constants.dart';
import '../../core/constants/notification_channels.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/telemetry/scheduler_channel.dart';
import '../../core/utils/hash_utils.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../core/utils/widget_bridge_channel.dart';
import '../../data/models/course_forum.dart';
import '../../data/models/course_grade_item.dart';
import '../../data/models/course_item.dart';
import '../../data/models/course_participant.dart';
import '../../data/models/notification_inbox_item.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/spada_calendar_event.dart';
import '../../data/models/synced_cookie.dart';
import '../../data/models/web_notification_payload.dart';
import '../../data/repositories/academic_repository.dart';
import '../../data/repositories/notification_inbox_repository.dart';
import '../../data/repositories/session_log_repository.dart';
import '../../data/repositories/site_repository.dart';
import '../background/keep_alive_worker.dart';
import '../notifications/local_notification_service.dart';
import '../notifications/notification_router.dart';
import '../notifications/spada_notification_combiner.dart';
import 'academic_reminder_evaluator.dart';
import 'moodle_mobile_ws_client.dart';
import 'spada_avatar_helper.dart';
import 'spada_course_image_helper.dart';
import 'spada_parser.dart';

/// Tahapan berurutan saat sinkronisasi akademik SPADA berjalan di foreground.
enum SpadaSyncStage {
  connecting,
  fetchingCourses,
  fetchingTimeline,
  scanningCourses,
  evaluatingReminders,
  done,
}

/// Laporan progres sinkronisasi real-time untuk ditampilkan pada pop-up UI.
class SpadaSyncProgress {
  const SpadaSyncProgress({
    required this.stage,
    required this.message,
    this.detail,
    this.completedCourses = 0,
    this.totalCourses = 0,
    this.dataChanged = false,
  });

  final SpadaSyncStage stage;
  final String message;
  final String? detail;
  final int completedCourses;
  final int totalCourses;

  /// Menandakan data lokal SQLite baru saja diperbarui (matkul/tugas/presensi)
  /// sehingga layar yang sedang terbuka dapat langsung memuat tampilan terbaru
  /// satu per satu tanpa menunggu sinkronisasi selesai penuh.
  final bool dataChanged;

  double get fraction => switch (stage) {
        SpadaSyncStage.connecting => 0.12,
        SpadaSyncStage.fetchingCourses => 0.28,
        SpadaSyncStage.fetchingTimeline => 0.44,
        SpadaSyncStage.scanningCourses => totalCourses > 0
            ? 0.48 +
                0.42 * (completedCourses / totalCourses).clamp(0.0, 1.0)
            : 0.72,
        SpadaSyncStage.evaluatingReminders => 0.94,
        SpadaSyncStage.done => 1.0,
      };
}

/// Hasil satu siklus sinkronisasi akademik SPADA/Moodle.
class SpadaSyncOutcome {
  const SpadaSyncOutcome({
    this.ok = false,
    this.authExpired = false,
    this.cancelled = false,
    this.courseCount = 0,
    this.newMaterialCount = 0,
    this.newTaskCount = 0,
    this.remindersFired = 0,
    this.httpRequests = 0,
    this.rxBytes = 0,
    this.txBytes = 0,
    this.errorMessage,
  });

  final bool ok;
  final bool authExpired;
  final bool cancelled;
  final int courseCount;
  final int newMaterialCount;
  final int newTaskCount;
  final int remindersFired;
  final int httpRequests;
  final int rxBytes;
  final int txBytes;
  final String? errorMessage;
}

typedef _AssignWsMeta = ({
  int assignId,
  int cmid,
  String name,
  int? dueAt,
  int? cutoffAt,
  int? allowSubmissionsFromAt,
});

typedef _QuizWsMeta = ({
  int quizId,
  int cmid,
  String name,
  int? dueAt,
  int? openAt,
});

class _SyncHttpStats {
  int requests = 0;
  int rxBytes = 0;
  int txBytes = 0;
}

class _SyncScopeLabels {
  const _SyncScopeLabels({
    required this.fetchingCoursesMessage,
    required this.fetchingCoursesDetail,
    required this.fetchingTimelineMessage,
    required this.scanningMessage,
    required this.includePastSemesters,
  });

  factory _SyncScopeLabels.from({required bool includePastSemesters}) {
    final l10n = AppStrings.current;
    if (includePastSemesters) {
      return _SyncScopeLabels(
        fetchingCoursesMessage: l10n.syncFetchingAll,
        fetchingCoursesDetail: l10n.syncCheckingAll,
        fetchingTimelineMessage: l10n.fetchingAllTimelines,
        scanningMessage: l10n.scanningAllMaterials,
        includePastSemesters: true,
      );
    }
    return _SyncScopeLabels(
      fetchingCoursesMessage: l10n.syncFetchingCurrent,
      fetchingCoursesDetail: l10n.syncCheckingCurrent,
      fetchingTimelineMessage: l10n.fetchingCurrentTimeline,
      scanningMessage: l10n.scanningCurrentMaterials,
      includePastSemesters: false,
    );
  }

  final String fetchingCoursesMessage;
  final String fetchingCoursesDetail;
  final String fetchingTimelineMessage;
  final String scanningMessage;
  final bool includePastSemesters;

  String timelineFoundDetail(int count) =>
      AppStrings.current.coursesFoundSummary(count, includePastSemesters);

  String scanningPrepDetail(int count) =>
      AppStrings.current.preparingCoursesScan(count, includePastSemesters);
}

/// Sinkronisasi mata kuliah aktif semester, materi baru, daftar tugas + deadline,
/// dan sesi presensi dari portal SPADA/Moodle memakai Dio di Main maupun Background
/// Isolate tanpa `CookieManager`.
class SpadaSyncService {
  SpadaSyncService({
    required SiteRepository sites,
    required AcademicRepository academicRepo,
    NotificationRouter? router,
    AcademicReminderEvaluator? evaluator,
    NotificationInboxRepository? notificationInbox,
    SpadaNotificationCombiner? notificationCombiner,
    SessionLogRepository? sessionLogs,
    LocalNotificationService? localNotifs,
    MoodleMobileWsClient? wsClient,
    Dio? dio,
    Future<AppSecurityConfig> Function()? readSoundConfig,
    int Function()? clock,
  })  : _sites = sites,
        _academic = academicRepo,
        _router = router,
        _inbox = notificationInbox,
        _combiner = notificationCombiner,
        _evaluator = evaluator ??
            AcademicReminderEvaluator(
              academicRepo: academicRepo,
              notificationService: localNotifs,
              notificationInbox: notificationInbox,
              sessionLogs: sessionLogs,
              readSoundConfig: readSoundConfig,
              clock: clock,
            ),
        _logs = sessionLogs,
        _localNotifs = localNotifs ?? LocalNotificationService.instance,
        _wsClient = wsClient,
        _dio = dio ?? TlsTrustHelper.createConfiguredDio(),
        _readSoundConfig = readSoundConfig,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SiteRepository _sites;
  final AcademicRepository _academic;
  final NotificationRouter? _router;
  final NotificationInboxRepository? _inbox;
  final SpadaNotificationCombiner? _combiner;
  final AcademicReminderEvaluator _evaluator;
  final SessionLogRepository? _logs;
  final LocalNotificationService _localNotifs;
  final MoodleMobileWsClient? _wsClient;
  final Dio _dio;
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

  final Set<String> _inFlight = <String>{};
  final Map<String, Future<SpadaSyncOutcome>> _inFlightSiteFutures =
      <String, Future<SpadaSyncOutcome>>{};
  final Map<String, List<void Function(SpadaSyncProgress)>> _progressListeners =
      <String, List<void Function(SpadaSyncProgress)>>{};
  final Map<String, SpadaSyncProgress> _lastProgress =
      <String, SpadaSyncProgress>{};
  final Map<String, _SyncHttpStats> _statsBySite = <String, _SyncHttpStats>{};
  final Map<String, CancelToken> _cancelTokensBySite = <String, CancelToken>{};

  static String get _networkInterruptedMsg =>
      AppStrings.current.syncConnectionDropped;

  bool _isCancelled(String siteId) =>
      _cancelTokensBySite[siteId]?.isCancelled ?? false;

  /// Membatalkan paksa sinkronisasi yang sedang berjalan untuk [siteId].
  void cancelSite(String siteId) {
    final token = _cancelTokensBySite[siteId];
    if (token != null && !token.isCancelled) {
      token.cancel('site_cancelled');
    }
  }

  Future<bool> _isCancelledOrLoggedOut(String siteId) async {
    if (_isCancelled(siteId)) return true;
    try {
      final meta = await _sites.readSessionMeta(siteId);
      if (meta?['manualLogout'] == true) {
        cancelSite(siteId);
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<int> _resolveReportedCourseCount(
    String siteId, {
    required bool includePastSemesters,
    required int activeCount,
  }) async {
    if (!includePastSemesters) return activeCount;
    try {
      final all = await _academic.getCoursesBySite(
        siteId,
        currentSemesterOnly: false,
      );
      return all.length;
    } catch (_) {
      return activeCount;
    }
  }

  Future<List<SiteCourse>> _appendPastCoursesToSync(
    String siteId,
    List<SiteCourse> currentCoursesToSync, {
    required bool includePastSemesters,
    required bool forceFullScan,
  }) async {
    if (!includePastSemesters) return currentCoursesToSync;
    final allStored = await _academic.getCoursesBySite(
      siteId,
      currentSemesterOnly: false,
    );
    final pastToScan = allStored
        .where(
          (c) =>
              !c.isCurrentSemester &&
              (forceFullScan || c.baselineSyncedAt == null),
        )
        .toList(growable: false);
    if (pastToScan.isEmpty) return currentCoursesToSync;
    final seenIds = currentCoursesToSync.map((c) => c.id).toSet();
    return <SiteCourse>[
      ...currentCoursesToSync,
      for (final p in pastToScan)
        if (seenIds.add(p.id)) p,
    ];
  }

  void _emitProgress(String siteId, SpadaSyncProgress progress) {
    _lastProgress[siteId] = progress;
    final listeners = _progressListeners[siteId];
    if (listeners == null || listeners.isEmpty) return;
    for (final cb in List<void Function(SpadaSyncProgress)>.of(listeners)) {
      try {
        cb(progress);
      } catch (_) {}
    }
  }

  /// Menyinkronkan seluruh data akademik satu situs Moodle/SPADA.
  ///
  /// Bila [forceFullScan] = `false` (dipakai background scheduler), halaman HTML
  /// seluruh matkul hanya di-scan ulang jika:
  /// - ada matkul baru / belum punya baseline,
  /// - feed kalender memuat tugas baru,
  /// - ada jadwal presensi matkul yang buka <= 90 menit ke depan, atau
  /// - usia scan penuh terakhir melewati [fullScanMinAge].
  Future<SpadaSyncOutcome> syncSite(
    SiteProfile site, {
    bool forceFullScan = true,
    Duration fullScanMinAge = AppConstants.fullCourseScanInterval,
    bool includePastSemesters = false,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) =>
      _enqueueSiteSync(
        site,
        onProgress: onProgress,
        cancelToken: cancelToken,
        runner: () => _runSyncSite(
          site,
          forceFullScan: forceFullScan,
          fullScanMinAge: fullScanMinAge,
          includePastSemesters: includePastSemesters,
        ),
      );

  /// Sinkronisasi cepat khusus tombol reload widget: mengambil timeline,
  /// status tugas terbaru, dan menyapu ulang seluruh sesi presensi SPADA
  /// tanpa memaksa pindai HTML penuh ke semua halaman materi.
  Future<SpadaSyncOutcome> syncSiteQuickRefresh(
    SiteProfile site, {
    Duration fullScanMinAge = AppConstants.fullCourseScanInterval,
    bool includePastSemesters = false,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) =>
      _enqueueSiteSync(
        site,
        onProgress: onProgress,
        cancelToken: cancelToken,
        runner: () => _runSyncSite(
          site,
          forceFullScan: false,
          forceAttendanceSweep: true,
          fullScanMinAge: fullScanMinAge,
          includePastSemesters: includePastSemesters,
        ),
      );

  Future<SpadaSyncOutcome> _enqueueSiteSync(
    SiteProfile site, {
    required Future<SpadaSyncOutcome> Function() runner,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (!SpadaParser.isMoodleSite(site)) {
      return const SpadaSyncOutcome(ok: true);
    }
    if (cancelToken?.isCancelled ?? false) {
      return const SpadaSyncOutcome(cancelled: true);
    }
    if (onProgress != null) {
      _progressListeners
          .putIfAbsent(site.id, () => <void Function(SpadaSyncProgress)>[])
          .add(onProgress);
    }
    final existingFuture = _inFlightSiteFutures[site.id];
    if (existingFuture != null) {
      if (cancelToken != null) {
        final activeToken = _cancelTokensBySite[site.id];
        if (activeToken != null) {
          unawaited(
            cancelToken.whenCancel.then((err) {
              if (!activeToken.isCancelled) activeToken.cancel(err.error);
            }),
          );
        }
      }
      final last = _lastProgress[site.id];
      if (last != null && onProgress != null) {
        onProgress(last);
      }
      return existingFuture;
    }

    final siteToken = cancelToken ?? CancelToken();
    _cancelTokensBySite[site.id] = siteToken;
    final future = runner();
    _inFlightSiteFutures[site.id] = future;
    try {
      final outcome = await future;
      if (!outcome.authExpired && outcome.errorMessage == null) {
        unawaited(_publishWidgetSnapshot(site));
      }
      return outcome;
    } finally {
      _inFlightSiteFutures.remove(site.id);
      _cancelTokensBySite.remove(site.id);
      _progressListeners.remove(site.id);
      _lastProgress.remove(site.id);
    }
  }

  Future<SpadaSyncOutcome> _runSyncSite(
    SiteProfile site, {
    required bool forceFullScan,
    bool forceAttendanceSweep = false,
    required Duration fullScanMinAge,
    required bool includePastSemesters,
  }) async {
    final stats = _SyncHttpStats();
    _statsBySite[site.id] = stats;

    final l10n = AppStrings.current;
    try {
      final baseUri = Uri.tryParse(site.baseUrl);
      if (baseUri == null || !baseUri.hasAuthority) {
        return SpadaSyncOutcome(errorMessage: l10n.invalidSiteUrl);
      }
      final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
      final nowMs = _clock();
      _emitProgress(
        site.id,
        SpadaSyncProgress(
          stage: SpadaSyncStage.connecting,
          message: l10n.verifyingSpadaSession,
          detail: l10n.contactingUpnykPortal,
        ),
      );

      final labels = _SyncScopeLabels.from(
        includePastSemesters: includePastSemesters,
      );

      if (_wsClient != null) {
        final wsOutcome = await _syncSiteViaWs(
          site: site,
          baseOrigin: baseOrigin,
          nowMs: nowMs,
          forceFullScan: forceFullScan,
          forceAttendanceSweep: forceAttendanceSweep,
          fullScanMinAge: fullScanMinAge,
          includePastSemesters: includePastSemesters,
          labels: labels,
          stats: stats,
        );
        if (wsOutcome != null) return wsOutcome;
      }

      var sesskey = await _ensureSesskey(site, baseOrigin, nowMs);
      if (sesskey == null) {
        return SpadaSyncOutcome(
          authExpired: true,
          errorMessage: l10n.sessionExpiredOrNotLoggedIn,
        );
      }

      _emitProgress(
        site.id,
        SpadaSyncProgress(
          stage: SpadaSyncStage.fetchingCourses,
          message: labels.fetchingCoursesMessage,
          detail: labels.fetchingCoursesDetail,
        ),
      );
      // 1 & 2. Gabungkan matkul aktif & timeline kalender dalam 1 HTTP POST
      // multi-call ke `lib/ajax/service.php` (2 metode berbeda) dengan fallback
      // otomatis per-panggilan bila server tidak mengembalikan array penuh.
      final nowSec = nowMs ~/ 1000;
      final batchCalls = <({String methodname, Map<String, Object?> args})>[
        (
          methodname:
              'core_course_get_enrolled_courses_by_timeline_classification',
          args: const <String, Object?>{
            'offset': 0,
            'limit': 0,
            'classification': 'inprogress',
            'sort': 'fullname',
            'customfieldname': '',
            'customfieldvalue': '',
          },
        ),
        (
          methodname: 'core_calendar_get_action_events_by_timesort',
          args: <String, Object?>{
            'timesortfrom': nowSec - 86400,
            'timesortto': nowSec + 120 * 86400,
            'limitnum': 50,
            'limittononsuspendedevents': true,
          },
        ),
      ];

      var batchRes = await _callMoodleAjaxBatch(
        site: site,
        baseOrigin: baseOrigin,
        sesskey: sesskey,
        calls: batchCalls,
        nowMs: nowMs,
      );
      var coursesRes = batchRes[0];
      if (coursesRes.authExpired ||
          (coursesRes.body != null &&
              SpadaParser.parseEnrolledCoursesResponse(
                site.id,
                coursesRes.body!,
              ).authExpired)) {
        // Coba segarkan sesskey satu kali via GET /my/ sebelum menyatakan expired.
        final refreshed =
            await _refreshSesskeyFromDashboard(site, baseOrigin, nowMs);
        if (refreshed == null) {
          return SpadaSyncOutcome(
            authExpired: true,
            errorMessage: l10n.spadaSessionExpiredShort,
          );
        }
        sesskey = refreshed;
        batchRes = await _callMoodleAjaxBatch(
          site: site,
          baseOrigin: baseOrigin,
          sesskey: sesskey,
          calls: batchCalls,
          nowMs: nowMs,
        );
        coursesRes = batchRes[0];
        if (coursesRes.authExpired) {
          return const SpadaSyncOutcome(authExpired: true);
        }
      }

      if (coursesRes.body == null) {
        return SpadaSyncOutcome(
          errorMessage: coursesRes.error ?? l10n.failedFetchCourseList,
        );
      }

      final parsedCourses =
          SpadaParser.parseEnrolledCoursesResponse(site.id, coursesRes.body!);
      if (parsedCourses.authExpired) {
        return const SpadaSyncOutcome(authExpired: true);
      }
      if (!parsedCourses.ok) {
        return SpadaSyncOutcome(
          errorMessage: l10n.unrecognizedCourseList,
        );
      }

      if (await _isCancelledOrLoggedOut(site.id)) {
        return SpadaSyncOutcome(
          cancelled: true,
          httpRequests: stats.requests,
          rxBytes: stats.rxBytes,
          txBytes: stats.txBytes,
        );
      }

      final semDiff =
          await _academic.upsertEnrolledCourses(site.id, parsedCourses.courses);
      if (semDiff.archivedCourses.isNotEmpty) {
        try {
          await _evaluator.cancelAlarmsForArchivedCourses(
            semDiff.archivedCourses,
          );
        } catch (_) {}
      }
      if (semDiff.hadPriorCourses &&
          (semDiff.addedCourses.isNotEmpty || semDiff.archivedCount > 0)) {
        await _notifySemesterChanged(site, semDiff);
      }
      final coursesForImages = <SiteCourse>[...semDiff.activeCourses];

      if (includePastSemesters) {
        final pastRes = await _callMoodleAjax(
          site: site,
          baseOrigin: baseOrigin,
          sesskey: sesskey,
          methodname:
              'core_course_get_enrolled_courses_by_timeline_classification',
          args: const <String, Object?>{
            'offset': 0,
            'limit': 0,
            'classification': 'past',
            'sort': 'fullname',
            'customfieldname': '',
            'customfieldvalue': '',
          },
          nowMs: nowMs,
        );
        if (pastRes.body != null && !pastRes.authExpired) {
          final parsedPast = SpadaParser.parseEnrolledCoursesResponse(
            site.id,
            pastRes.body!,
            isCurrentSemester: false,
          );
          if (parsedPast.ok && parsedPast.courses.isNotEmpty) {
            final savedPast =
                await _academic.upsertPastCourses(site.id, parsedPast.courses);
            coursesForImages.addAll(savedPast);
          }
        }
      }

      if (coursesForImages.any((c) => c.courseImageUrl != null)) {
        await SpadaCourseImageHelper.syncCourseImagesToLocalCache(
          site: site,
          sites: _sites,
          academic: _academic,
          courses: coursesForImages,
          dio: _dio,
        );
      }

      final discoveredCount = await _resolveReportedCourseCount(
        site.id,
        includePastSemesters: includePastSemesters,
        activeCount: semDiff.activeCourses.length,
      );
      _emitProgress(
        site.id,
        SpadaSyncProgress(
          stage: SpadaSyncStage.fetchingTimeline,
          message: labels.fetchingTimelineMessage,
          detail: labels.timelineFoundDetail(discoveredCount),
          dataChanged: true,
        ),
      );

      final eventsRes = batchRes[1];
      final calendarEventsByCourse = <String, Map<String, CourseItem>>{};
      if (eventsRes.body != null) {
        final parsedEvents = SpadaParser.parseActionEventsResponse(
          site.id,
          eventsRes.body!,
          nowMs: nowMs,
        );
        for (final ev in parsedEvents) {
          calendarEventsByCourse
              .putIfAbsent(ev.courseId, () => <String, CourseItem>{})[
                  ev.remoteCmid] = ev;
        }
      }

      // 3. Pindai halaman matkul secara penuh atau delta hemat kuota/daya.
      var newMaterialsTotal = 0;
      var newTasksTotal = 0;

      final activeMonitored = semDiff.activeCourses
          .where((c) => c.monitorEnabled || c.baselineSyncedAt == null)
          .toList(growable: false);

      final sessionMeta = await _sites.readSessionMeta(site.id);
      final lastFullScanAt = (sessionMeta?['lastFullScanAt'] as num?)?.toInt();
      final isFullScanDue = forceFullScan ||
          lastFullScanAt == null ||
          (nowMs - lastFullScanAt) >= fullScanMinAge.inMilliseconds ||
          semDiff.hadPriorCourses && semDiff.addedCourses.isNotEmpty;

      List<SiteCourse> coursesToSync;
      if (isFullScanDue) {
        coursesToSync = activeMonitored;
      } else {
        final knownTaskDueByCmid = <String, int?>{
          for (final t in await _academic.getAllTasksForSite(site.id))
            t.item.remoteCmid: t.item.dueAt,
        };
        final coursesWithNewCalendarTask = <String>{};
        for (final entry in calendarEventsByCourse.entries) {
          final needsSync = entry.value.values.any((ev) {
            if (ev.category == CourseItemCategory.attendance) return true;
            if (!knownTaskDueByCmid.containsKey(ev.remoteCmid)) return true;
            return ev.dueAt != null &&
                knownTaskDueByCmid[ev.remoteCmid] != ev.dueAt;
          });
          if (needsSync) {
            coursesWithNewCalendarTask.add(entry.key);
          }
        }
        final soonAttendanceCourseIds = await _findCoursesWithUpcomingAttendance(
          site.id,
          nowMs,
        );

        coursesToSync = activeMonitored
            .where(
              (c) =>
                  c.baselineSyncedAt == null ||
                  coursesWithNewCalendarTask.contains(c.id) ||
                  soonAttendanceCourseIds.contains(c.id),
            )
            .toList(growable: false);

        // Pastikan deadline dari feed kalender langsung tersimpan meski HTML
        // penuh belum perlu diunduh ulang.
        final calList = calendarEventsByCourse.values
            .expand((m) => m.values)
            .toList(growable: false);
        await _academic.applyCalendarDueEvents(site.id, calList, nowMs);
      }

      // Saat mode Semua aktif: pindai baseline 1 kali untuk arsip semester
      // lampau bila `forceFullScan == false`, atau segarkan ulang seluruh matkul
      // aktif + lampau saat pengguna me-refresh manual (`forceFullScan == true`)
      // tanpa memicu notifikasi semester lampau.
      coursesToSync = await _appendPastCoursesToSync(
        site.id,
        coursesToSync,
        includePastSemesters: includePastSemesters,
        forceFullScan: forceFullScan,
      );

      final rawHashes = sessionMeta?['courseHtmlHashes'];
      final prevHtmlHashes = rawHashes is Map
          ? rawHashes.map((k, v) => MapEntry(k.toString(), v.toString()))
          : <String, String>{};
      final updatedHtmlHashes = Map<String, String>.from(prevHtmlHashes);
      var hashesChanged = false;

      if (coursesToSync.isNotEmpty) {
        _emitProgress(
          site.id,
          SpadaSyncProgress(
            stage: SpadaSyncStage.scanningCourses,
            message: labels.scanningMessage,
            detail: labels.scanningPrepDetail(coursesToSync.length),
            totalCourses: coursesToSync.length,
          ),
        );

        var nextIdx = 0;
        var doneCount = 0;
        var authExpiredHit = false;
        var cancelledHit = false;
        final workerCount =
            coursesToSync.length < 3 ? coursesToSync.length : 3;

        Future<void> runWorker() async {
          while (true) {
            if (authExpiredHit ||
                cancelledHit ||
                await _isCancelledOrLoggedOut(site.id)) {
              if (_isCancelled(site.id)) cancelledHit = true;
              return;
            }
            if (nextIdx >= coursesToSync.length) return;
            final course = coursesToSync[nextIdx++];
            final r = await _syncSingleCourse(
              site: site,
              course: course,
              baseOrigin: baseOrigin,
              calendarEvents: calendarEventsByCourse[course.id] ??
                  const <String, CourseItem>{},
              nowMs: nowMs,
              prevHtmlHash: prevHtmlHashes[course.id],
              forceRecheckTasks: forceFullScan,
            );
            if (_isCancelled(site.id)) {
              cancelledHit = true;
              return;
            }
            if (r.authExpired) {
              authExpiredHit = true;
              return;
            }
            newMaterialsTotal += r.newMaterials;
            newTasksTotal += r.newTasks;
            if (r.courseId != null &&
                r.htmlHash != null &&
                r.htmlHash != updatedHtmlHashes[r.courseId]) {
              updatedHtmlHashes[r.courseId!] = r.htmlHash!;
              hashesChanged = true;
            }
            doneCount++;
            _emitProgress(
              site.id,
              SpadaSyncProgress(
                stage: SpadaSyncStage.scanningCourses,
                message: labels.scanningMessage,
                detail: AppStrings.current.syncCourseProgress(
                  doneCount,
                  coursesToSync.length,
                  course.fullname,
                ),
                completedCourses: doneCount,
                totalCourses: coursesToSync.length,
                dataChanged: true,
              ),
            );
          }
        }

        await Future.wait<void>(
          List<Future<void>>.generate(workerCount, (_) => runWorker()),
        );
        if (cancelledHit || _isCancelled(site.id)) {
          return SpadaSyncOutcome(
            cancelled: true,
            httpRequests: stats.requests,
            rxBytes: stats.rxBytes,
            txBytes: stats.txBytes,
          );
        }
        if (authExpiredHit) {
          return const SpadaSyncOutcome(authExpired: true);
        }
      }

      if (!isFullScanDue) {
        final sweepExpired = await _sweepDeltaAttendanceSessions(
          site: site,
          activeMonitored: activeMonitored,
          alreadySynced: coursesToSync,
          nowMs: nowMs,
          ignoreMinAge: forceAttendanceSweep,
        );
        if (sweepExpired) {
          return const SpadaSyncOutcome(authExpired: true);
        }
      }

      if (isFullScanDue || hashesChanged) {
        final latestMeta =
            await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
        await _sites.saveSessionMeta(site.id, <String, dynamic>{
          ...latestMeta,
          if (isFullScanDue) 'lastFullScanAt': nowMs,
          if (hashesChanged) 'courseHtmlHashes': updatedHtmlHashes,
        });
      }

      _emitProgress(
        site.id,
        SpadaSyncProgress(
          stage: SpadaSyncStage.evaluatingReminders,
          message: l10n.syncBuildingReminders,
          detail: l10n.syncSavingLocal,
        ),
      );
      var remindersFired = 0;
      try {
        remindersFired = await _evaluator.evaluateSite(site);
        await _evaluator.syncBackupDeadlineAlarms(site);
      } catch (_) {}
      if (_combiner != null) {
        try {
          final hasBaseline = await _combiner.hasBaseline(site.id);
          if (!hasBaseline || forceFullScan) {
            await syncOfficialNotifications(
              site,
              triggerPush: false,
              includeMessageHistory: !hasBaseline,
            );
          }
        } catch (_) {}
      }
      if (forceFullScan) {
        final latestMeta = await _sites.readSessionMeta(site.id);
        final cachedAvatarUrl = latestMeta?['avatarUrl']?.toString();
        if (cachedAvatarUrl == null ||
            cachedAvatarUrl.isEmpty ||
            (latestMeta?['displayName']?.toString().trim().isEmpty ?? true)) {
          await _refreshSesskeyFromDashboard(site, baseOrigin, nowMs);
        }
        final updatedMeta = await _sites.readSessionMeta(site.id);
        final urlToCache = updatedMeta?['avatarUrl']?.toString();
        if (urlToCache != null && urlToCache.isNotEmpty) {
          await SpadaAvatarHelper.syncAvatarToLocalCache(
            site: site,
            sites: _sites,
            avatarUrl: urlToCache,
            dio: _dio,
          );
        }
      }
      if (stats.requests > 0) {
        try {
          final latestMeta =
              await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
          await _sites.saveSessionMeta(site.id, <String, dynamic>{
            ...latestMeta,
            'lastBgNetworkSyncAt': nowMs,
            'lastKeepAliveAt': nowMs,
          });
          unawaited(SchedulerChannel().recordNetworkSync(timeMs: nowMs));
        } catch (_) {}
      }
      final reportedCourseCount = await _resolveReportedCourseCount(
        site.id,
        includePastSemesters: includePastSemesters,
        activeCount: semDiff.activeCourses.length,
      );
      _emitProgress(
        site.id,
        SpadaSyncProgress(
          stage: SpadaSyncStage.done,
          message: l10n.syncDone,
          detail: l10n.syncCoursesUpdated(reportedCourseCount),
          completedCourses: coursesToSync.length,
          totalCourses: coursesToSync.length,
        ),
      );

      return SpadaSyncOutcome(
        ok: true,
        courseCount: reportedCourseCount,
        newMaterialCount: newMaterialsTotal,
        newTaskCount: newTasksTotal,
        remindersFired: remindersFired,
        httpRequests: stats.requests,
        rxBytes: stats.rxBytes,
        txBytes: stats.txBytes,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || _isCancelled(site.id)) {
        return SpadaSyncOutcome(
          cancelled: true,
          httpRequests: stats.requests,
          rxBytes: stats.rxBytes,
          txBytes: stats.txBytes,
        );
      }
      return SpadaSyncOutcome(
        httpRequests: stats.requests,
        rxBytes: stats.rxBytes,
        txBytes: stats.txBytes,
        errorMessage: _networkInterruptedMsg,
      );
    } catch (e) {
      return SpadaSyncOutcome(
        httpRequests: stats.requests,
        rxBytes: stats.rxBytes,
        txBytes: stats.txBytes,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    } finally {
      _statsBySite.remove(site.id);
    }
  }

  /// Mengubah status checklist `Mark as done` / `Done` pada tugas atau kuis
  /// secara dua arah langsung ke SPADA melalui endpoint resmi Moodle
  /// `core_completion_update_activity_completion_status_manually`.
  ///
  /// Endpoint ini HANYA memperbarui tabel `course_modules_completion` dan tidak
  /// pernah membuat, mengubah, atau membatalkan pengiriman tugas (`mod_assign`).
  Future<({bool ok, bool authExpired, String? errorMessage})>
      toggleTaskManualCompletion(
    SiteProfile site,
    CourseItem item, {
    required bool completed,
  }) async {
    final l10n = AppStrings.current;
    if (!SpadaParser.isMoodleSite(site)) {
      return (
        ok: false,
        authExpired: false,
        errorMessage: l10n.notMoodleSite,
      );
    }
    if (item.category != CourseItemCategory.task) {
      return (
        ok: false,
        authExpired: false,
        errorMessage: l10n.taskQuizOnlyAction,
      );
    }
    final cmidInt = int.tryParse(item.remoteCmid.trim());
    if (cmidInt == null || cmidInt <= 0) {
      return (
        ok: false,
        authExpired: false,
        errorMessage: l10n.taskIdNotReady,
      );
    }
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return (
        ok: false,
        authExpired: false,
        errorMessage: l10n.invalidSiteUrl,
      );
    }

    final lockKey = 'completion:${item.id}';
    if (!_inFlight.add(lockKey)) {
      return (
        ok: false,
        authExpired: false,
        errorMessage: l10n.processingChange,
      );
    }

    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();
    try {
      var sesskey = await _ensureSesskey(site, baseOrigin, nowMs);
      if (sesskey == null || sesskey.isEmpty) {
        return (
          ok: false,
          authExpired: true,
          errorMessage: l10n.sessionExpiredRelogin,
        );
      }

      Future<({bool ok, bool authExpired, String? errorMessage})> sendOnce(
        String key,
      ) async {
        final ajaxRes = await _callMoodleAjax(
          site: site,
          baseOrigin: baseOrigin,
          sesskey: key,
          methodname:
              'core_completion_update_activity_completion_status_manually',
          args: <String, Object?>{
            'cmid': cmidInt,
            'completed': completed,
          },
          nowMs: nowMs,
        );
        if (ajaxRes.authExpired) {
          return (
            ok: false,
            authExpired: true,
            errorMessage: l10n.spadaSessionExpiredShort,
          );
        }
        if (ajaxRes.body == null) {
          return (
            ok: false,
            authExpired: false,
            errorMessage: ajaxRes.error ?? l10n.failedConnectSpada,
          );
        }
        return SpadaParser.parseManualCompletionUpdateResponse(ajaxRes.body!);
      }

      var result = await sendOnce(sesskey);
      if (result.authExpired) {
        final freshKey =
            await _refreshSesskeyFromDashboard(site, baseOrigin, nowMs);
        if (freshKey != null && freshKey.isNotEmpty) {
          sesskey = freshKey;
          result = await sendOnce(freshKey);
        }
      }

      if (!result.ok) return result;

      // Perbarui status checklist lokal TANPA menyentuh is_submitted / submission_status.
      await _academic.setItemManualCompleted(
        item.id,
        completed: completed,
        nowMs: nowMs,
      );
      try {
        await _evaluator.evaluateSite(site);
        await _evaluator.syncBackupDeadlineAlarms(site);
      } catch (_) {}
      unawaited(_publishWidgetSnapshot(site));
      return (ok: true, authExpired: false, errorMessage: null);
    } catch (e) {
      return (
        ok: false,
        authExpired: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    } finally {
      _inFlight.remove(lockKey);
    }
  }

  /// Menyinkronkan materi, tugas, dan presensi untuk satu mata kuliah secara
  /// on-demand (mis. saat membuka arsip matkul semester lalu).
  Future<({bool ok, bool authExpired, String? errorMessage})>
      syncCourseOnDemand(
    SiteProfile site,
    String courseId,
  ) async {
    if (!SpadaParser.isMoodleSite(site)) {
      return (ok: true, authExpired: false, errorMessage: null);
    }
    final lockKey = 'course:$courseId';
    if (!_inFlight.add(lockKey)) {
      return (ok: true, authExpired: false, errorMessage: null);
    }
    try {
      final l10n = AppStrings.current;
      final course = await _academic.getCourseById(courseId);
      if (course == null) {
        return (
          ok: false,
          authExpired: false,
          errorMessage: l10n.courseNotFound,
        );
      }
      final baseUri = Uri.tryParse(site.baseUrl);
      if (baseUri == null || !baseUri.hasAuthority) {
        return (
          ok: false,
          authExpired: false,
          errorMessage: l10n.invalidSiteUrl,
        );
      }
      final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
      final nowMs = _clock();
      if (_wsClient != null) {
        final wsCourseOk = await _syncCourseOnDemandViaWs(
          site: site,
          course: course,
          baseOrigin: baseOrigin,
          nowMs: nowMs,
        );
        if (wsCourseOk != null) {
          if (wsCourseOk.ok) {
            try {
              await _evaluator.evaluateSite(site);
              await _evaluator.syncBackupDeadlineAlarms(site);
            } catch (_) {}
          }
          return wsCourseOk;
        }
      }
      final result = await _syncSingleCourse(
        site: site,
        course: course,
        baseOrigin: baseOrigin,
        calendarEvents: const <String, CourseItem>{},
        nowMs: nowMs,
        forceRecheckTasks: true,
      );
      if (result.authExpired) {
        return (
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredShort,
        );
      }
      try {
        await _evaluator.evaluateSite(site);
        await _evaluator.syncBackupDeadlineAlarms(site);
      } catch (_) {}
      unawaited(_publishWidgetSnapshot(site));
      return (ok: true, authExpired: false, errorMessage: null);
    } catch (e) {
      return (
        ok: false,
        authExpired: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    } finally {
      _inFlight.remove(lockKey);
    }
  }

  Future<
      ({
        bool authExpired,
        int newMaterials,
        int newTasks,
        String? courseId,
        String? htmlHash,
      })> _syncSingleCourse({
    required SiteProfile site,
    required SiteCourse course,
    required String baseOrigin,
    required Map<String, CourseItem> calendarEvents,
    required int nowMs,
    String? prevHtmlHash,
    bool forceRecheckTasks = false,
  }) async {
    final courseResp = await _getHtml(site, course.viewUrl, nowMs);
    if (courseResp.authExpired) {
      return (
        authExpired: true,
        newMaterials: 0,
        newTasks: 0,
        courseId: null,
        htmlHash: null,
      );
    }
    if (courseResp.html == null) {
      final permanentlyDenied =
          courseResp.httpStatus == 403 || courseResp.httpStatus == 404;
      if (permanentlyDenied &&
          !course.isCurrentSemester &&
          course.baselineSyncedAt == null) {
        await _academic.updateCourseSyncMetadata(
          course.id,
          baselineSyncedAt: nowMs,
          lastSyncedAt: nowMs,
        );
      }
      return (
        authExpired: false,
        newMaterials: 0,
        newTasks: 0,
        courseId: null,
        htmlHash: null,
      );
    }

    // Ambil /mod/assign/index.php & /mod/quiz/index.php untuk deadline & status selesai.
    final assignIndexUrl =
        '$baseOrigin/mod/assign/index.php?id=${course.remoteCourseId}';
    final quizIndexUrl =
        '$baseOrigin/mod/quiz/index.php?id=${course.remoteCourseId}';
    final indexResponses = await Future.wait([
      _getHtml(site, assignIndexUrl, nowMs),
      _getHtml(site, quizIndexUrl, nowMs),
    ]);
    final assignResp = indexResponses[0];
    final quizResp = indexResponses[1];
    if (assignResp.authExpired || quizResp.authExpired) {
      return (
        authExpired: true,
        newMaterials: 0,
        newTasks: 0,
        courseId: null,
        htmlHash: null,
      );
    }

    final pageHash = _computeCourseHtmlHash(
      courseResp.html!,
      assignResp.html,
      quizResp.html,
    );
    final prevItems = await _academic.getItemsByCourse(course.id);
    final hasPendingTaskCheck = prevItems.any(
      (it) =>
          (it.moduleType == 'quiz' || it.moduleType == 'assign') &&
          it.itemUrl != null &&
          it.itemUrl!.isNotEmpty &&
          (!it.isSubmitted ||
              (it.submissionStatus == 'Ditutup' &&
                  it.dueAt != null &&
                  it.dueAt! > nowMs)),
    );

    if (course.baselineSyncedAt != null &&
        prevHtmlHash != null &&
        prevHtmlHash == pageHash) {
      // Short-circuit CPU & GC: isi HTML utama tidak berubah -> lewati parsing DOM.
      var taskUpdated = false;
      if (hasPendingTaskCheck) {
        final refreshed = await _recheckUnsubmittedHtmlTasks(
          site: site,
          course: course,
          prevItems: prevItems,
          nowMs: nowMs,
          forceRecheck: forceRecheckTasks,
        );
        if (refreshed.authExpired) {
          return (
            authExpired: true,
            newMaterials: 0,
            newTasks: 0,
            courseId: null,
            htmlHash: null,
          );
        }
        taskUpdated = refreshed.updated;
      }
      if (calendarEvents.isNotEmpty) {
        await _academic.upsertCourseItems(
          course,
          calendarEvents.values.toList(growable: false),
          nowMs,
        );
      }
      if (course.attendanceUrl != null && course.attendanceUrl!.isNotEmpty) {
        await _refreshAttendanceSessions(
          site: site,
          course: course,
          attUrl: course.attendanceUrl!,
          attCmid: course.attendanceCmid,
          nowMs: nowMs,
        );
      }
      await _academic.updateCourseSyncMetadata(
        course.id,
        attendanceCmid: course.attendanceCmid,
        attendanceUrl: course.attendanceUrl,
        lastSyncedAt: nowMs,
      );
      return (
        authExpired: false,
        newMaterials: 0,
        newTasks: taskUpdated ? 0 : 0,
        courseId: course.id,
        htmlHash: pageHash,
      );
    }

    final parsedCourse = SpadaParser.parseCourseViewHtml(
      course,
      courseResp.html!,
      baseUrl: site.baseUrl,
      nowMs: nowMs,
    );
    final assignItems = assignResp.html == null
        ? const <CourseItem>[]
        : SpadaParser.parseAssignIndexHtml(
            course,
            assignResp.html!,
            baseUrl: site.baseUrl,
            nowMs: nowMs,
          );
    final quizItems = quizResp.html == null
        ? const <CourseItem>[]
        : SpadaParser.parseQuizIndexHtml(
            course,
            quizResp.html!,
            baseUrl: site.baseUrl,
            nowMs: nowMs,
          );

    // Gabungkan CourseView + AssignIndex + QuizIndex + ActionEvents sebelum disimpan agar
    // notifikasi tugas baru langsung menyertakan deadline-nya.
    final mergedByCmid = <String, CourseItem>{};
    for (final item in parsedCourse.items) {
      mergedByCmid[item.remoteCmid] = item;
    }
    for (final a in <CourseItem>[...assignItems, ...quizItems]) {
      final prev = mergedByCmid[a.remoteCmid];
      final closedInCourse =
          parsedCourse.closedTaskCmids.contains(a.remoteCmid) &&
              a.itemUrl == null;
      mergedByCmid[a.remoteCmid] = prev == null
          ? a
          : prev.copyWith(
              title: a.title.isNotEmpty ? a.title : prev.title,
              sectionName: a.sectionName ?? prev.sectionName,
              itemUrl: a.itemUrl ?? prev.itemUrl,
              dueAt: a.dueAt ?? prev.dueAt,
              isSubmitted: closedInCourse ? true : a.isSubmitted,
              submissionStatus: closedInCourse
                  ? 'Ditutup'
                  : (a.submissionStatus ?? prev.submissionStatus),
            );
    }
    for (final ev in calendarEvents.values) {
      final prev = mergedByCmid[ev.remoteCmid];
      mergedByCmid[ev.remoteCmid] = prev == null
          ? ev
          : prev.copyWith(
              dueAt: prev.dueAt ?? ev.dueAt,
              itemUrl: prev.itemUrl ?? ev.itemUrl,
            );
    }

    // Jika ada kuis tanpa nilai di quiz/index.php atau tugas overdue/ditutup,
    // periksa halaman detailnya agar aktivitas yang sudah ditutup/tidak bisa
    // dibuka lagi otomatis ditandai selesai ('Ditutup'), sedangkan yang masih
    // terbuka tanpa jawaban/skor tetap ditandai belum selesai.
    final prevByCmid = <String, CourseItem>{
      for (final old in prevItems) old.remoteCmid: old,
    };
    const staleTaskAgeMs = 14 * 24 * 3600 * 1000;
    const staleRecheckMs = 24 * 3600 * 1000;

    for (final entry in mergedByCmid.entries.toList()) {
      final it = entry.value;
      if (it.moduleType != 'quiz' && it.moduleType != 'assign') continue;

      final cached = prevByCmid[entry.key];
      final recheckLegacyClosedAssign = cached != null &&
          it.moduleType == 'assign' &&
          cached.submissionStatus == 'Ditutup' &&
          it.itemUrl != null &&
          it.itemUrl!.isNotEmpty &&
          (forceRecheckTasks || (nowMs - cached.updatedAt) >= staleRecheckMs);
      final mayHaveReopened = (cached != null &&
              cached.submissionStatus == 'Ditutup' &&
              it.dueAt != null &&
              it.dueAt! > nowMs) ||
          recheckLegacyClosedAssign;
      final assignRevertedToUnsubmitted = cached != null &&
          cached.isSubmitted &&
          cached.submissionStatus != 'Ditutup' &&
          it.moduleType == 'assign' &&
          !it.isSubmitted &&
          it.submissionStatus != null;
      if (!it.isSubmitted &&
          cached != null &&
          cached.isSubmitted &&
          !mayHaveReopened &&
          !assignRevertedToUnsubmitted) {
        mergedByCmid[entry.key] = it.copyWith(
          isSubmitted: true,
          submissionStatus: cached.submissionStatus ??
              (it.moduleType == 'quiz' ? 'Selesai dikerjakan' : 'Submitted'),
        );
        continue;
      }

      if (it.isSubmitted && !mayHaveReopened) continue;
      if (it.itemUrl == null || it.itemUrl!.isEmpty) {
        mergedByCmid[entry.key] = it.copyWith(
          isSubmitted: true,
          submissionStatus: 'Ditutup',
        );
        continue;
      }

      if (it.moduleType == 'assign' &&
          !mayHaveReopened &&
          !assignRevertedToUnsubmitted &&
          (it.dueAt == null || it.dueAt! > nowMs)) {
        // Tugas masih dalam masa tenggat (belum lewat) dan sudah punya URL buka.
        continue;
      }

      if (!forceRecheckTasks &&
          cached != null &&
          it.dueAt != null &&
          (nowMs - it.dueAt!) > staleTaskAgeMs &&
          (nowMs - cached.updatedAt) < staleRecheckMs) {
        continue;
      }

      final detailResp = await _getHtml(site, it.itemUrl!, nowMs);
      if (detailResp.authExpired) {
        return (
          authExpired: true,
          newMaterials: 0,
          newTasks: 0,
          courseId: null,
          htmlHash: null,
        );
      }
      if (detailResp.httpStatus == 403 || detailResp.httpStatus == 404) {
        mergedByCmid[entry.key] = it.copyWith(
          isSubmitted: true,
          submissionStatus: 'Ditutup',
        );
        continue;
      }
      if (detailResp.html == null) continue;

      if (it.moduleType == 'quiz') {
        final parsedAttempt =
            SpadaParser.parseQuizViewAttemptHtml(detailResp.html!);
        if (parsedAttempt.isFinished) {
          mergedByCmid[entry.key] = it.copyWith(
            isSubmitted: true,
            submissionStatus:
                parsedAttempt.statusLabel ?? 'Selesai dikerjakan',
          );
        } else if (mayHaveReopened) {
          mergedByCmid[entry.key] = it.copyWith(
            isSubmitted: false,
            submissionStatus: parsedAttempt.statusLabel ?? 'Belum dikerjakan',
          );
        }
      } else {
        final parsedAssign =
            SpadaParser.parseAssignViewHtml(detailResp.html!);
        if (parsedAssign.isSubmitted || parsedAssign.isClosed) {
          mergedByCmid[entry.key] = it.copyWith(
            isSubmitted: true,
            submissionStatus: parsedAssign.statusLabel ?? 'Ditutup',
          );
        } else if (mayHaveReopened || assignRevertedToUnsubmitted) {
          mergedByCmid[entry.key] = it.copyWith(
            isSubmitted: false,
            submissionStatus: parsedAssign.statusLabel ?? 'Belum dikumpulkan',
          );
        }
      }
    }

    final diff = await _academic.upsertCourseItems(
      course,
      mergedByCmid.values.toList(growable: false),
      nowMs,
    );
    if (SpadaParser.hasCourseStructureHtml(courseResp.html!)) {
      try {
        final keepCmids = <String>{
          ...mergedByCmid.keys,
          ...parsedCourse.closedTaskCmids,
        };
        final deletedIds =
            await _academic.pruneMissingCourseItems(course.id, keepCmids);
        if (deletedIds.isNotEmpty) {
          await _evaluator.cancelAlarmsForItemIds(deletedIds);
        }
      } catch (_) {}
    }

    final attUrl = parsedCourse.attendanceUrl ?? course.attendanceUrl;
    final attCmid = parsedCourse.attendanceCmid ?? course.attendanceCmid;
    if (attUrl != null && attUrl.isNotEmpty) {
      await _refreshAttendanceSessions(
        site: site,
        course: course,
        attUrl: attUrl,
        attCmid: attCmid,
        nowMs: nowMs,
      );
    }

    if (course.baselineSyncedAt == null) {
      final updatedCourse = course.copyWith(
        attendanceCmid: attCmid,
        attendanceUrl: attUrl,
      );
      final existingScheds = await _academic.getSchedulesByCourse(course.id);
      if (existingScheds.isEmpty && course.isCurrentSemester) {
        await _academic.importSchedulesFromSessions(updatedCourse);
      }
      await _academic.updateCourseSyncMetadata(
        course.id,
        attendanceCmid: attCmid,
        attendanceUrl: attUrl,
        baselineSyncedAt: nowMs,
        lastSyncedAt: nowMs,
      );
    } else {
      await _academic.updateCourseSyncMetadata(
        course.id,
        attendanceCmid: attCmid,
        attendanceUrl: attUrl,
        lastSyncedAt: nowMs,
      );
      if (course.isCurrentSemester && course.monitorEnabled) {
        for (final mat in diff.newMaterials) {
          await _dispatchCourseItemAlert(
            site: site,
            course: course,
            item: mat,
            isTask: false,
          );
        }
        for (final task in diff.newTasks) {
          await _dispatchCourseItemAlert(
            site: site,
            course: course,
            item: task,
            isTask: true,
          );
        }
      }
    }

    final emitCounts = course.isCurrentSemester && course.monitorEnabled;
    return (
      authExpired: false,
      newMaterials: emitCounts ? diff.newMaterials.length : 0,
      newTasks: emitCounts ? diff.newTasks.length : 0,
      courseId: course.id,
      htmlHash: pageHash,
    );
  }

  Future<({bool authExpired, bool updated})> _recheckUnsubmittedHtmlTasks({
    required SiteProfile site,
    required SiteCourse course,
    required List<CourseItem> prevItems,
    required int nowMs,
    bool forceRecheck = false,
  }) async {
    const staleTaskAgeMs = 14 * 24 * 3600 * 1000;
    const staleRecheckMs = 24 * 3600 * 1000;
    final toSave = <CourseItem>[];
    for (final it in prevItems) {
      if (it.moduleType != 'quiz' && it.moduleType != 'assign') continue;
      final recheckLegacyClosedAssign = it.moduleType == 'assign' &&
          it.submissionStatus == 'Ditutup' &&
          it.itemUrl != null &&
          it.itemUrl!.isNotEmpty &&
          (forceRecheck || (nowMs - it.updatedAt) >= staleRecheckMs);
      final mayHaveReopened = (it.submissionStatus == 'Ditutup' &&
              it.dueAt != null &&
              it.dueAt! > nowMs) ||
          recheckLegacyClosedAssign;
      if (it.isSubmitted && !mayHaveReopened) continue;
      if (it.itemUrl == null || it.itemUrl!.isEmpty) {
        if (!it.isSubmitted) {
          toSave.add(it.copyWith(isSubmitted: true, submissionStatus: 'Ditutup'));
        }
        continue;
      }
      if (it.moduleType == 'assign' &&
          !mayHaveReopened &&
          (it.dueAt == null || it.dueAt! > nowMs)) {
        continue;
      }
      if (!forceRecheck &&
          it.dueAt != null &&
          (nowMs - it.dueAt!) > staleTaskAgeMs &&
          (nowMs - it.updatedAt) < staleRecheckMs) {
        continue;
      }
      final resp = await _getHtml(site, it.itemUrl!, nowMs);
      if (resp.authExpired) {
        return (authExpired: true, updated: false);
      }
      if (resp.httpStatus == 403 || resp.httpStatus == 404) {
        if (!it.isSubmitted || it.submissionStatus != 'Ditutup') {
          toSave.add(it.copyWith(isSubmitted: true, submissionStatus: 'Ditutup'));
        }
        continue;
      }
      if (resp.html == null) continue;
      if (it.moduleType == 'quiz') {
        final parsedAttempt = SpadaParser.parseQuizViewAttemptHtml(resp.html!);
        if (parsedAttempt.isFinished) {
          toSave.add(
            it.copyWith(
              isSubmitted: true,
              submissionStatus:
                  parsedAttempt.statusLabel ?? 'Selesai dikerjakan',
            ),
          );
        } else if (mayHaveReopened) {
          toSave.add(
            it.copyWith(
              isSubmitted: false,
              submissionStatus: parsedAttempt.statusLabel ?? 'Belum dikerjakan',
            ),
          );
        }
      } else {
        final parsedAssign = SpadaParser.parseAssignViewHtml(resp.html!);
        if (parsedAssign.isSubmitted || parsedAssign.isClosed) {
          toSave.add(
            it.copyWith(
              isSubmitted: true,
              submissionStatus: parsedAssign.statusLabel ?? 'Ditutup',
            ),
          );
        } else if (mayHaveReopened) {
          toSave.add(
            it.copyWith(
              isSubmitted: false,
              submissionStatus: parsedAssign.statusLabel ?? 'Belum dikumpulkan',
            ),
          );
        }
      }
    }
    if (toSave.isNotEmpty) {
      await _academic.upsertCourseItems(course, toSave, nowMs);
      return (authExpired: false, updated: true);
    }
    return (authExpired: false, updated: false);
  }

  Future<bool> _refreshAttendanceSessions({
    required SiteProfile site,
    required SiteCourse course,
    required String attUrl,
    required int? attCmid,
    required int nowMs,
  }) async {
    final allViewUri = Uri.tryParse(attUrl);
    if (allViewUri == null) return false;
    final params = Map<String, String>.from(allViewUri.queryParameters);
    params['view'] = '5';
    final fullAttUrl = allViewUri.replace(queryParameters: params).toString();
    final attResp = await _getHtml(site, fullAttUrl, nowMs);
    if (attResp.authExpired) return true;
    if (attResp.html != null &&
        SpadaParser.isValidAttendancePageHtml(attResp.html!)) {
      final sessions = SpadaParser.parseAttendanceSessionsHtml(
        course,
        cmid: (attCmid ?? '').toString(),
        html: attResp.html!,
        baseUrl: site.baseUrl,
      );
      await _academic.replaceAttendanceSessionsForCourse(course, sessions);
    }
    return false;
  }

  /// Penyapuan ringan khusus sesi presensi untuk matkul yang tidak terkena
  /// pindai penuh pada siklus delta, agar penambahan/penghapusan sesi acak
  /// oleh dosen pada hari lain ikut terdeteksi dalam 1 siklus latar.
  Future<bool> _sweepDeltaAttendanceSessions({
    required SiteProfile site,
    required List<SiteCourse> activeMonitored,
    required List<SiteCourse> alreadySynced,
    required int nowMs,
    bool ignoreMinAge = false,
  }) async {
    final syncedIds = alreadySynced.map((c) => c.id).toSet();
    final minAgeMs = const Duration(minutes: 4).inMilliseconds;
    final targets = activeMonitored
        .where(
          (c) =>
              !syncedIds.contains(c.id) &&
              c.baselineSyncedAt != null &&
              c.attendanceUrl != null &&
              c.attendanceUrl!.isNotEmpty &&
              (ignoreMinAge ||
                  c.lastSyncedAt == null ||
                  (nowMs - c.lastSyncedAt!) >= minAgeMs),
        )
        .toList(growable: false);
    if (targets.isEmpty) return false;

    var nextIdx = 0;
    var authExpiredHit = false;
    final workerCount = targets.length < 3 ? targets.length : 3;
    Future<void> runSweepWorker() async {
      while (true) {
        if (authExpiredHit ||
            _isCancelled(site.id) ||
            nextIdx >= targets.length) {
          return;
        }
        final course = targets[nextIdx++];
        try {
          final expired = await _refreshAttendanceSessions(
            site: site,
            course: course,
            attUrl: course.attendanceUrl!,
            attCmid: course.attendanceCmid,
            nowMs: nowMs,
          );
          if (expired) {
            authExpiredHit = true;
            return;
          }
          await _academic.updateCourseSyncMetadata(
            course.id,
            attendanceCmid: course.attendanceCmid,
            attendanceUrl: course.attendanceUrl,
            lastSyncedAt: nowMs,
          );
        } catch (_) {}
      }
    }

    await Future.wait<void>(
      List<Future<void>>.generate(workerCount, (_) => runSweepWorker()),
    );
    return authExpiredHit;
  }

  static String _computeCourseHtmlHash(
    String courseHtml,
    String? assignHtml,
    String? quizHtml,
  ) {
    final parts = <String>[
      _extractMainSlice(courseHtml),
      _extractMainSlice(assignHtml ?? ''),
      _extractMainSlice(quizHtml ?? ''),
    ];
    return HashUtils.sha256Hex(parts.join('\n--\n'));
  }

  static String _extractMainSlice(String html) {
    if (html.isEmpty) return '';
    var start = html.indexOf('id="region-main"');
    if (start < 0) start = html.indexOf('role="main"');
    if (start < 0) start = html.indexOf('class="generaltable"');
    if (start < 0) start = 0;
    var end = html.indexOf('id="page-footer"', start);
    if (end < 0) end = html.indexOf('<footer', start);
    final slice = end > start ? html.substring(start, end) : html.substring(start);
    return slice.replaceAll(RegExp(r'sesskey=[A-Za-z0-9_-]+'), 'sesskey=');
  }

  Future<void> _dispatchCourseItemAlert({
    required SiteProfile site,
    required SiteCourse course,
    required CourseItem item,
    required bool isTask,
  }) async {
    if (!course.isCurrentSemester || !course.monitorEnabled) return;
    final l10n = AppStrings.current;
    final dueText = isTask && item.dueAt != null
        ? l10n.deadlineSuffixReadable(_formatReadableDue(item.dueAt!))
        : '';
    final title = isTask
        ? '${l10n.notifNewTaskPrefix} · ${course.fullname}'
        : '${l10n.notifNewMaterialPrefix} · ${course.fullname}';
    final body = '${item.title}$dueText';
    final url = item.itemUrl ?? course.viewUrl;
    final cfg = await _safeReadSoundConfig();
    final courseSound = isTask
        ? (cfg != null
            ? cfg.resolveDeadlineSoonSound(course.deadlineSound)
            : (course.deadlineSound ?? NotificationChannels.soundUrgent))
        : (cfg != null
            ? cfg.resolveMaterialSound(course.materialSound)
            : (course.materialSound ?? NotificationChannels.soundDefault));

    try {
      final alreadyAlertedBySpada = _inbox != null &&
          item.remoteCmid.isNotEmpty &&
          await _inbox.hasOfficialActivityAlertForCmid(
            site.id,
            item.remoteCmid,
          );
      if (alreadyAlertedBySpada) {
        final nowMs = _clock();
        final extId = 'item:${item.remoteCmid}';
        await _inbox.insertIfNew(
          NotificationInboxItem(
            id: NotificationInboxItem.makeId(site.id, extId),
            siteId: site.id,
            origin: NotificationOrigin.appScanner,
            category: isTask
                ? NotificationCategory.task
                : NotificationCategory.material,
            externalId: extId,
            cmid: item.remoteCmid,
            courseId: course.id,
            courseName: course.fullname,
            title: title,
            body: body,
            targetUrl: url,
            isRead: false,
            createdAt: nowMs,
            receivedAt: nowMs,
          ),
        );
        return;
      }

      if (_router != null) {
        await _router.route(
          WebNotificationPayload(
            siteId: site.id,
            source: NotificationSource.rest,
            externalId: 'item:${item.remoteCmid}',
            title: title,
            body: body,
            targetUrl: url,
            tag: isTask ? 'task_new' : 'material_new',
            receivedAt: _clock(),
          ),
          siteName: null,
          fallbackSound: courseSound,
          fallbackChannelKind: isTask ? 'deadline' : 'material',
        );
        return;
      }

      await _localNotifs.showAcademicNotification(
        id: LocalNotificationService.academicNotificationId('new:${item.id}'),
        kind: isTask ? 'deadline' : 'material',
        soundResourceName: courseSound,
        title: title,
        body: body,
        siteId: site.id,
        targetUrl: url,
      );
      if (_inbox != null) {
        final nowMs = _clock();
        final extId = 'item:${item.remoteCmid}';
        await _inbox.insertIfNew(
          NotificationInboxItem(
            id: NotificationInboxItem.makeId(site.id, extId),
            siteId: site.id,
            origin: NotificationOrigin.appScanner,
            category: isTask
                ? NotificationCategory.task
                : NotificationCategory.material,
            externalId: extId,
            cmid: item.remoteCmid,
            courseId: course.id,
            courseName: course.fullname,
            title: title,
            body: body,
            targetUrl: url,
            isRead: false,
            createdAt: nowMs,
            receivedAt: nowMs,
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _notifySemesterChanged(
    SiteProfile site,
    CourseSemesterDiff diff,
  ) async {
    final l10n = AppStrings.current;
    final title = l10n.semesterCoursesUpdatedTitle;
    final body = l10n.semesterCoursesUpdatedBody(
      diff.activeCourses.length,
      diff.addedCourses.length,
      diff.archivedCount,
    );
    if (_router != null) {
      await _router.route(
        WebNotificationPayload(
          siteId: site.id,
          source: NotificationSource.rest,
          externalId:
              'semester:${diff.activeCourses.map((c) => c.remoteCourseId).join(",")}',
          title: title,
          body: body,
          targetUrl: site.keepAliveUrl,
          tag: 'semester_change',
          receivedAt: _clock(),
        ),
      );
      return;
    }
    final cfg = await _safeReadSoundConfig();
    final sound = cfg?.resolveGeneralSound() ?? NotificationChannels.soundMessage;
    try {
      await _localNotifs.showAcademicNotification(
        id: LocalNotificationService.academicNotificationId(
            'semester:${site.id}:${_clock() ~/ 60000}'),
        kind: 'material',
        soundResourceName: sound,
        title: title,
        body: body,
        siteId: site.id,
        targetUrl: site.keepAliveUrl,
      );
    } catch (_) {}
    try {
      await _logs?.add(
        siteId: site.id,
        type: SessionEventType.notifDispatched,
        message: body,
      );
    } catch (_) {}
  }

  Future<String?> _ensureSesskey(
    SiteProfile site,
    String baseOrigin,
    int nowMs,
  ) async {
    final meta = await _sites.readSessionMeta(site.id);
    final existing = meta?['sesskey']?.toString();
    if (existing != null && existing.isNotEmpty) return existing;
    return _refreshSesskeyFromDashboard(site, baseOrigin, nowMs);
  }

  Future<String?> _refreshSesskeyFromDashboard(
    SiteProfile site,
    String baseOrigin,
    int nowMs,
  ) async {
    final dashUrl = site.keepAliveUrl.isNotEmpty
        ? site.keepAliveUrl
        : '$baseOrigin/my/';
    final resp = await _getHtml(site, dashUrl, nowMs);
    if (resp.authExpired || resp.html == null) return null;
    final sesskey = KeepAliveWorker.extractSesskey(resp.html!);
    final userid = KeepAliveWorker.extractUserId(resp.html!);
    final displayName = KeepAliveWorker.extractUserFullname(resp.html!);
    final avatarUrl = SpadaAvatarHelper.extractAvatarUrlFromHtml(
      resp.html!,
      baseUrl: site.baseUrl,
    );
    if (sesskey == null || sesskey.isEmpty) return null;

    final existing = await _sites.readSessionMeta(site.id);
    final nextMeta = <String, dynamic>{
      if (existing != null) ...existing,
      'sesskey': sesskey,
      if (userid != null && userid.isNotEmpty) 'userid': userid,
      if (displayName != null && displayName.isNotEmpty)
        'displayName': displayName,
      if (avatarUrl != null && avatarUrl.isNotEmpty) 'avatarUrl': avatarUrl,
      'avatarChecked': true,
      'updatedAt': nowMs,
    };
    await _sites.saveSessionMeta(site.id, nextMeta);
    if (displayName != null && displayName.isNotEmpty) {
      try {
        // Tempelkan nama hanya ke NIM pemilik sesi aktif (`existing['username']`),
        // bukan ke akun default lain yang belum login.
        var ownerUsername = existing?['username']?.toString().trim();
        if (ownerUsername == null || ownerUsername.isEmpty) {
          final book = await _sites.readCredentialsBook(site.id);
          if (book.items.length == 1) {
            ownerUsername = book.items.first.username.trim();
          }
        }
        if (ownerUsername != null && ownerUsername.isNotEmpty) {
          await _sites.attachDisplayNameToCredential(
            site.id,
            ownerUsername,
            displayName,
          );
        }
      } catch (_) {}
    }
    return sesskey;
  }

  /// Mengirim beberapa panggilan Moodle `lib/ajax/service.php` dalam 1 HTTP POST
  /// array batch untuk memangkas round-trip radio. Jika server/proxy hanya
  /// mengembalikan sebagian elemen array, indeks yang kurang otomatis
  /// di-fallback ke panggilan tunggal `_callMoodleAjax`.
  Future<List<({bool authExpired, String? body, String? error})>>
      _callMoodleAjaxBatch({
    required SiteProfile site,
    required String baseOrigin,
    required String sesskey,
    required List<({String methodname, Map<String, Object?> args})> calls,
    required int nowMs,
  }) async {
    if (calls.isEmpty) return const [];
    if (calls.length == 1) {
      return [
        await _callMoodleAjax(
          site: site,
          baseOrigin: baseOrigin,
          sesskey: sesskey,
          methodname: calls[0].methodname,
          args: calls[0].args,
          nowMs: nowMs,
        ),
      ];
    }

    final infoParam =
        calls.map((c) => Uri.encodeQueryComponent(c.methodname)).join(',');
    final uri = Uri.parse(
      '$baseOrigin/lib/ajax/service.php?sesskey=${Uri.encodeQueryComponent(sesskey)}&info=$infoParam',
    );
    final cookieSet = await _sites.readCookies(site.id);
    final cookieHeader = cookieSet == null
        ? ''
        : SyncedCookie.buildCookieHeader(
            cookieSet.cookies,
            uri: uri,
            nowMs: nowMs,
          );
    final payload = jsonEncode(<Map<String, Object?>>[
      for (var i = 0; i < calls.length; i++)
        <String, Object?>{
          'index': i,
          'methodname': calls[i].methodname,
          'args': calls[i].args,
        },
    ]);

    final response = await _dio.postUri<String>(
      uri,
      data: payload,
      cancelToken: _cancelTokensBySite[site.id],
      options: Options(
        followRedirects: false,
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 500,
        headers: <String, Object>{
          'User-Agent': UserAgentHelper.ensureValid(site.userAgent),
          'Content-Type': 'application/json',
          'Accept': 'application/json,text/plain,*/*',
          if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
        },
      ),
    );

    final stats = _statsBySite[site.id];
    if (stats != null) {
      stats.requests++;
      stats.txBytes += 360 +
          uri.toString().length +
          cookieHeader.length +
          utf8.encode(payload).length;
      stats.rxBytes += 340 + utf8.encode(response.data ?? '').length;
    }

    final setCookies = response.headers.map['set-cookie'];
    if (setCookies != null && setCookies.isNotEmpty) {
      await KeepAliveWorker.mergeAndSaveCookies(
        _sites,
        site,
        cookieSet,
        setCookies,
        uri,
        nowMs,
      );
    }

    final code = response.statusCode ?? 0;
    final location = response.headers.value('location') ?? '';
    if (code == 401 ||
        (code >= 300 && code < 400 && _matchesLoginUrl(site, location))) {
      return List.filled(
        calls.length,
        (authExpired: true, body: null, error: 'HTTP $code'),
      );
    }
    if (code < 200 || code >= 300) {
      // Fallback aman ke panggilan tunggal jika proxy menolak multi-call array.
      final fallback = <({bool authExpired, String? body, String? error})>[];
      for (final c in calls) {
        fallback.add(
          await _callMoodleAjax(
            site: site,
            baseOrigin: baseOrigin,
            sesskey: sesskey,
            methodname: c.methodname,
            args: c.args,
            nowMs: nowMs,
          ),
        );
      }
      return fallback;
    }

    final data = response.data ?? '';
    if (data.trimLeft().startsWith('<')) {
      return List.filled(
        calls.length,
        (authExpired: true, body: null, error: 'HTML login'),
      );
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(data);
    } catch (_) {
      decoded = null;
    }
    if (decoded is! List) {
      return List.filled(
        calls.length,
        (authExpired: false, body: data, error: null),
      );
    }

    final results = <({bool authExpired, String? body, String? error})>[];
    for (var i = 0; i < calls.length; i++) {
      if (i < decoded.length) {
        results.add(
          (
            authExpired: false,
            body: jsonEncode(<Object?>[decoded[i]]),
            error: null,
          ),
        );
      } else {
        // Fallback otomatis untuk indeks yang tidak dikembalikan oleh server.
        results.add(
          await _callMoodleAjax(
            site: site,
            baseOrigin: baseOrigin,
            sesskey: sesskey,
            methodname: calls[i].methodname,
            args: calls[i].args,
            nowMs: nowMs,
          ),
        );
      }
    }
    return results;
  }

  Future<({bool authExpired, String? body, String? error})> _callMoodleAjax({
    required SiteProfile site,
    required String baseOrigin,
    required String sesskey,
    required String methodname,
    required Map<String, Object?> args,
    required int nowMs,
  }) async {
    final uri = Uri.parse(
      '$baseOrigin/lib/ajax/service.php?sesskey=${Uri.encodeQueryComponent(sesskey)}&info=${Uri.encodeQueryComponent(methodname)}',
    );
    final cookieSet = await _sites.readCookies(site.id);
    final cookieHeader = cookieSet == null
        ? ''
        : SyncedCookie.buildCookieHeader(
            cookieSet.cookies,
            uri: uri,
            nowMs: nowMs,
          );
    final payload = jsonEncode(<Map<String, Object?>>[
      <String, Object?>{
        'index': 0,
        'methodname': methodname,
        'args': args,
      },
    ]);
    final response = await _dio.postUri<String>(
      uri,
      data: payload,
      cancelToken: _cancelTokensBySite[site.id],
      options: Options(
        followRedirects: false,
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 500,
        headers: <String, Object>{
          'User-Agent': UserAgentHelper.ensureValid(site.userAgent),
          'Content-Type': 'application/json',
          'Accept': 'application/json,text/plain,*/*',
          if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
        },
      ),
    );
    final stats = _statsBySite[site.id];
    if (stats != null) {
      stats.requests++;
      stats.txBytes +=
          360 + uri.toString().length + cookieHeader.length + utf8.encode(payload).length;
      stats.rxBytes += 340 + utf8.encode(response.data ?? '').length;
    }

    final setCookies = response.headers.map['set-cookie'];
    if (setCookies != null && setCookies.isNotEmpty) {
      await KeepAliveWorker.mergeAndSaveCookies(
        _sites,
        site,
        cookieSet,
        setCookies,
        uri,
        nowMs,
      );
    }

    final code = response.statusCode ?? 0;
    final location = response.headers.value('location') ?? '';
    if (code == 401 ||
        (code >= 300 && code < 400 && _matchesLoginUrl(site, location))) {
      return (authExpired: true, body: null, error: 'HTTP $code');
    }
    if (code < 200 || code >= 300) {
      return (authExpired: false, body: null, error: 'HTTP $code');
    }
    final data = response.data ?? '';
    if (data.trimLeft().startsWith('<')) {
      return (authExpired: true, body: null, error: 'HTML login');
    }
    return (authExpired: false, body: data, error: null);
  }

  Future<({bool authExpired, String? html, int? httpStatus})> _getHtml(
    SiteProfile site,
    String url,
    int nowMs, {
    bool respectSiteCancel = true,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority) {
      return (authExpired: false, html: null, httpStatus: null);
    }
    final cookieSet = await _sites.readCookies(site.id);
    final cookieHeader = cookieSet == null
        ? ''
        : SyncedCookie.buildCookieHeader(
            cookieSet.cookies,
            uri: uri,
            nowMs: nowMs,
          );
    final response = await _dio.getUri<String>(
      uri,
      cancelToken: respectSiteCancel ? _cancelTokensBySite[site.id] : null,
      options: Options(
        followRedirects: false,
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 500,
        headers: <String, Object>{
          'User-Agent': UserAgentHelper.ensureValid(site.userAgent),
          'Accept': 'text/html,application/xhtml+xml,*/*',
          'Cache-Control': 'no-cache',
          'Pragma': 'no-cache',
          if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
        },
      ),
    );
    final stats = _statsBySite[site.id];
    if (stats != null) {
      stats.requests++;
      stats.txBytes += 320 + uri.toString().length + cookieHeader.length;
      stats.rxBytes += 340 + utf8.encode(response.data ?? '').length;
    }

    final setCookies = response.headers.map['set-cookie'];
    if (setCookies != null && setCookies.isNotEmpty) {
      await KeepAliveWorker.mergeAndSaveCookies(
        _sites,
        site,
        cookieSet,
        setCookies,
        uri,
        nowMs,
      );
    }

    final code = response.statusCode ?? 0;
    final location = response.headers.value('location') ?? '';
    if (code == 401 ||
        (code >= 300 && code < 400 && _matchesLoginUrl(site, location))) {
      return (authExpired: true, html: null, httpStatus: code);
    }
    if (code != 200) return (authExpired: false, html: null, httpStatus: code);
    final body = response.data ?? '';
    if (RegExp(
      r'''<input[^>]*type\s*=\s*["']?password\b''',
      caseSensitive: false,
    ).hasMatch(body)) {
      return (authExpired: true, html: null, httpStatus: code);
    }
    return (authExpired: false, html: body, httpStatus: code);
  }

  bool _matchesLoginUrl(SiteProfile site, String url) {
    final p = site.loginUrlPattern.trim();
    if (p.isEmpty) return false;
    try {
      return RegExp(p, caseSensitive: false).hasMatch(url);
    } on FormatException {
      return url.toLowerCase().contains(p.toLowerCase());
    }
  }

  static String _formatReadableDue(int dueMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(dueMs);
    return '${dt.day.toString().padLeft(2, '0')}/'
        '${dt.month.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }

  Future<Set<String>> _findCoursesWithUpcomingAttendance(
    String siteId,
    int nowMs,
  ) async {
    final result = <String>{};
    final nowDt = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final nowMin = nowDt.hour * 60 + nowDt.minute;

    final schedules = await _academic.getAllEnabledSchedulesForSite(siteId);
    for (final entry in schedules) {
      final s = entry.schedule;
      if (s.weekday != nowDt.weekday) continue;
      if (nowMin >= s.startMinute - 90 && nowMin <= s.endMinute + 15) {
        result.add(entry.course.id);
      }
    }

    final sessions = await _academic.getMonitorableAttendanceSessions(siteId);
    final endOfTodayMs = DateTime(
      nowDt.year,
      nowDt.month,
      nowDt.day,
      23,
      59,
      59,
      999,
    ).millisecondsSinceEpoch;
    for (final entry in sessions) {
      final s = entry.session;
      if (s.isRecordedPresent) continue;
      // Sertakan sesi terjadwal hari ini (termasuk bila masih beberapa jam lagi)
      // agar penghapusan sesi oleh dosen (mis. tgl 18 Des dihapus) segera
      // terdeteksi pada sinkronisasi latar belakang berikutnya.
      final inTodayWindow =
          s.startAt <= endOfTodayMs && s.endAt >= nowMs - 15 * 60000;
      final nearNow =
          nowMs >= s.startAt - const Duration(minutes: 90).inMilliseconds &&
              nowMs <= s.endAt + const Duration(minutes: 15).inMilliseconds;
      if (inTodayWindow || nearNow) {
        result.add(entry.course.id);
      }
    }
    return result;
  }

  Future<SpadaSyncOutcome?> _syncSiteViaWs({
    required SiteProfile site,
    required String baseOrigin,
    required int nowMs,
    required bool forceFullScan,
    bool forceAttendanceSweep = false,
    required Duration fullScanMinAge,
    required bool includePastSemesters,
    required _SyncScopeLabels labels,
    required _SyncHttpStats stats,
  }) async {
    final ws = _wsClient;
    if (ws == null) return null;

    final tok = await ws.ensureToken(site, nowMs: nowMs);
    stats.requests += tok.httpRequests;
    stats.rxBytes += tok.rxBytes;
    stats.txBytes += tok.txBytes;
    if (tok.token == null || tok.token!.isEmpty) {
      return null;
    }
    final userid = tok.userid;

    _emitProgress(
      site.id,
      SpadaSyncProgress(
        stage: SpadaSyncStage.fetchingCourses,
        message: labels.fetchingCoursesMessage,
        detail: labels.fetchingCoursesDetail,
      ),
    );
    final cancelToken = _cancelTokensBySite[site.id];
    final coursesRes = await ws.callRest(
      site,
      wsfunction: 'core_course_get_enrolled_courses_by_timeline_classification',
      params: const <String, Object?>{
        'offset': 0,
        'limit': 0,
        'classification': 'inprogress',
        'sort': 'fullname',
        'customfieldname': '',
        'customfieldvalue': '',
      },
      nowMs: nowMs,
      cancelToken: cancelToken,
    );
    _addWsStats(stats, coursesRes);
    if (!coursesRes.ok || coursesRes.rawJson == null) {
      if (coursesRes.isCancelled || _isCancelled(site.id)) {
        return SpadaSyncOutcome(
          cancelled: true,
          httpRequests: stats.requests,
          rxBytes: stats.rxBytes,
          txBytes: stats.txBytes,
        );
      }
      if (coursesRes.accessDenied || coursesRes.wsDisabled) {
        await ws.markWsUnavailable(site.id, nowMs: nowMs);
        return null;
      }
      if (coursesRes.tokenInvalid) {
        return null;
      }
      return SpadaSyncOutcome(
        httpRequests: stats.requests,
        rxBytes: stats.rxBytes,
        txBytes: stats.txBytes,
        errorMessage: coursesRes.isNetworkError
            ? _networkInterruptedMsg
            : (coursesRes.errorMessage ?? 'Gagal sinkron WS matkul.'),
      );
    }

    final parsedCourses =
        SpadaParser.parseEnrolledCoursesResponse(site.id, coursesRes.rawJson!);
    if (parsedCourses.authExpired || !parsedCourses.ok) {
      return null;
    }

    final semDiff =
        await _academic.upsertEnrolledCourses(site.id, parsedCourses.courses);
    if (semDiff.archivedCourses.isNotEmpty) {
      try {
        await _evaluator.cancelAlarmsForArchivedCourses(
          semDiff.archivedCourses,
        );
      } catch (_) {}
    }
    if (semDiff.hadPriorCourses &&
        (semDiff.addedCourses.isNotEmpty || semDiff.archivedCount > 0)) {
      await _notifySemesterChanged(site, semDiff);
    }
    final coursesForImages = <SiteCourse>[...semDiff.activeCourses];

    if (includePastSemesters) {
      final pastRes = await ws.callRest(
        site,
        wsfunction:
            'core_course_get_enrolled_courses_by_timeline_classification',
        params: const <String, Object?>{
          'offset': 0,
          'limit': 0,
          'classification': 'past',
          'sort': 'fullname',
          'customfieldname': '',
          'customfieldvalue': '',
        },
        nowMs: nowMs,
        cancelToken: cancelToken,
      );
      _addWsStats(stats, pastRes);
      if (pastRes.isCancelled || _isCancelled(site.id)) {
        return SpadaSyncOutcome(
          cancelled: true,
          httpRequests: stats.requests,
          rxBytes: stats.rxBytes,
          txBytes: stats.txBytes,
        );
      }
      if (pastRes.ok && pastRes.rawJson != null) {
        final parsedPast = SpadaParser.parseEnrolledCoursesResponse(
          site.id,
          pastRes.rawJson!,
          isCurrentSemester: false,
        );
        if (parsedPast.ok && parsedPast.courses.isNotEmpty) {
          final savedPast =
              await _academic.upsertPastCourses(site.id, parsedPast.courses);
          coursesForImages.addAll(savedPast);
        }
      }
    }

    if (coursesForImages.any((c) => c.courseImageUrl != null)) {
      await SpadaCourseImageHelper.syncCourseImagesToLocalCache(
        site: site,
        sites: _sites,
        academic: _academic,
        courses: coursesForImages,
        dio: _dio,
      );
    }

    final discoveredCount = await _resolveReportedCourseCount(
      site.id,
      includePastSemesters: includePastSemesters,
      activeCount: semDiff.activeCourses.length,
    );
    final nowSec = nowMs ~/ 1000;
    _emitProgress(
      site.id,
      SpadaSyncProgress(
        stage: SpadaSyncStage.fetchingTimeline,
        message: labels.fetchingTimelineMessage,
        detail: labels.timelineFoundDetail(discoveredCount),
        dataChanged: true,
      ),
    );
    final eventsRes = await ws.callRest(
      site,
      wsfunction: 'core_calendar_get_action_events_by_timesort',
      params: <String, Object?>{
        'timesortfrom': nowSec - 86400,
        'timesortto': nowSec + 120 * 86400,
        'limitnum': 50,
        'limittononsuspendedevents': true,
      },
      nowMs: nowMs,
      cancelToken: cancelToken,
    );
    _addWsStats(stats, eventsRes);
    if (eventsRes.isCancelled || _isCancelled(site.id)) {
      return SpadaSyncOutcome(
        cancelled: true,
        httpRequests: stats.requests,
        rxBytes: stats.rxBytes,
        txBytes: stats.txBytes,
      );
    }

    final calendarEventsByCourse = <String, Map<String, CourseItem>>{};
    if (eventsRes.ok && eventsRes.rawJson != null) {
      final parsedEvents = SpadaParser.parseActionEventsResponse(
        site.id,
        eventsRes.rawJson!,
        nowMs: nowMs,
      );
      for (final ev in parsedEvents) {
        calendarEventsByCourse
            .putIfAbsent(ev.courseId, () => <String, CourseItem>{})[
                ev.remoteCmid] = ev;
      }
    }

    var newMaterialsTotal = 0;
    var newTasksTotal = 0;

    final activeMonitored = semDiff.activeCourses
        .where((c) => c.monitorEnabled || c.baselineSyncedAt == null)
        .toList(growable: false);

    final sessionMeta = await _sites.readSessionMeta(site.id);
    final lastFullScanAt = (sessionMeta?['lastFullScanAt'] as num?)?.toInt();
    final isFullScanDue = forceFullScan ||
        lastFullScanAt == null ||
        (nowMs - lastFullScanAt) >= fullScanMinAge.inMilliseconds ||
        semDiff.hadPriorCourses && semDiff.addedCourses.isNotEmpty;

    List<SiteCourse> coursesToSync;
    if (isFullScanDue) {
      coursesToSync = activeMonitored;
    } else {
      final knownTaskDueByCmid = <String, int?>{
        for (final t in await _academic.getAllTasksForSite(site.id))
          t.item.remoteCmid: t.item.dueAt,
      };
      final coursesWithNewCalendarTask = <String>{};
      for (final entry in calendarEventsByCourse.entries) {
        final needsSync = entry.value.values.any((ev) {
          if (ev.category == CourseItemCategory.attendance) return true;
          if (!knownTaskDueByCmid.containsKey(ev.remoteCmid)) return true;
          return ev.dueAt != null &&
              knownTaskDueByCmid[ev.remoteCmid] != ev.dueAt;
        });
        if (needsSync) {
          coursesWithNewCalendarTask.add(entry.key);
        }
      }
      final soonAttendanceCourseIds = await _findCoursesWithUpcomingAttendance(
        site.id,
        nowMs,
      );

      coursesToSync = activeMonitored
          .where(
            (c) =>
                c.baselineSyncedAt == null ||
                coursesWithNewCalendarTask.contains(c.id) ||
                soonAttendanceCourseIds.contains(c.id),
          )
          .toList(growable: false);

      final calList = calendarEventsByCourse.values
          .expand((m) => m.values)
          .toList(growable: false);
      await _academic.applyCalendarDueEvents(site.id, calList, nowMs);
    }

    // Pemindaian baseline 1 kali (tanpa notifikasi) untuk arsip semester lampau
    // atau penyegaran ulang menyeluruh saat refresh manual di mode Semua.
    coursesToSync = await _appendPastCoursesToSync(
      site.id,
      coursesToSync,
      includePastSemesters: includePastSemesters,
      forceFullScan: forceFullScan,
    );

    final assignMetaByCmid = <String, _AssignWsMeta>{};
    final quizMetaByCmid = <String, _QuizWsMeta>{};
    if (coursesToSync.isNotEmpty) {
      final allCourseIds =
          coursesToSync.map((c) => c.remoteCourseId).toList(growable: false);
      for (var i = 0; i < allCourseIds.length; i += 15) {
        if (_isCancelled(site.id)) {
          return SpadaSyncOutcome(
            cancelled: true,
            httpRequests: stats.requests,
            rxBytes: stats.rxBytes,
            txBytes: stats.txBytes,
          );
        }
        final batchIds =
            allCourseIds.skip(i).take(15).toList(growable: false);
        final bulkRes = await Future.wait([
          ws.callRest(
            site,
            wsfunction: 'mod_assign_get_assignments',
            params: <String, Object?>{'courseids': batchIds},
            nowMs: nowMs,
            cancelToken: cancelToken,
          ),
          ws.callRest(
            site,
            wsfunction: 'mod_quiz_get_quizzes_by_courses',
            params: <String, Object?>{'courseids': batchIds},
            nowMs: nowMs,
            cancelToken: cancelToken,
          ),
        ]);
        _addWsStats(stats, bulkRes[0]);
        _addWsStats(stats, bulkRes[1]);
        if (bulkRes[0].isCancelled ||
            bulkRes[1].isCancelled ||
            _isCancelled(site.id)) {
          return SpadaSyncOutcome(
            cancelled: true,
            httpRequests: stats.requests,
            rxBytes: stats.rxBytes,
            txBytes: stats.txBytes,
          );
        }
        if (bulkRes[0].isNetworkError || bulkRes[1].isNetworkError) {
          return SpadaSyncOutcome(
            httpRequests: stats.requests,
            rxBytes: stats.rxBytes,
            txBytes: stats.txBytes,
            errorMessage: _networkInterruptedMsg,
          );
        }
        if (bulkRes[0].ok && bulkRes[0].rawJson != null) {
          assignMetaByCmid
              .addAll(SpadaParser.parseAssignmentsWsJson(bulkRes[0].rawJson!));
        }
        if (bulkRes[1].ok && bulkRes[1].rawJson != null) {
          quizMetaByCmid
              .addAll(SpadaParser.parseQuizzesWsJson(bulkRes[1].rawJson!));
        }
      }
    }

    final rawWsHashes = sessionMeta?['courseWsHashes'];
    final prevWsHashes = rawWsHashes is Map
        ? rawWsHashes.map((k, v) => MapEntry(k.toString(), v.toString()))
        : <String, String>{};
    final updatedWsHashes = Map<String, String>.from(prevWsHashes);
    var hashesChanged = false;

    if (coursesToSync.isNotEmpty) {
      _emitProgress(
        site.id,
        SpadaSyncProgress(
          stage: SpadaSyncStage.scanningCourses,
          message: labels.scanningMessage,
          detail: labels.scanningPrepDetail(coursesToSync.length),
          totalCourses: coursesToSync.length,
        ),
      );

      var nextIdx = 0;
      var doneCount = 0;
      var cancelledHit = false;
      var networkInterrupted = false;
      final workerCount = coursesToSync.length < 3 ? coursesToSync.length : 3;

      Future<void> runWsWorker() async {
        while (true) {
          if (cancelledHit || networkInterrupted || _isCancelled(site.id)) {
            if (_isCancelled(site.id)) cancelledHit = true;
            return;
          }
          if (nextIdx >= coursesToSync.length) return;
          final course = coursesToSync[nextIdx++];
          final r = await _syncSingleCourseViaWs(
            site: site,
            course: course,
            userid: userid,
            calendarEvents: calendarEventsByCourse[course.id] ??
                const <String, CourseItem>{},
            assignMetaByCmid: assignMetaByCmid,
            quizMetaByCmid: quizMetaByCmid,
            nowMs: nowMs,
            stats: stats,
            prevWsHash: prevWsHashes[course.id],
            forceRecheckTasks: forceFullScan,
          );
          if (r.cancelled || _isCancelled(site.id)) {
            cancelledHit = true;
            return;
          }
          if (r.networkError) {
            networkInterrupted = true;
            return;
          }
          newMaterialsTotal += r.newMaterials;
          newTasksTotal += r.newTasks;
          if (r.courseId != null &&
              r.wsHash != null &&
              r.wsHash != updatedWsHashes[r.courseId]) {
            updatedWsHashes[r.courseId!] = r.wsHash!;
            hashesChanged = true;
          }
          doneCount++;
          _emitProgress(
            site.id,
            SpadaSyncProgress(
              stage: SpadaSyncStage.scanningCourses,
              message: labels.scanningMessage,
              detail: AppStrings.current.syncCourseProgress(
                doneCount,
                coursesToSync.length,
                course.fullname,
              ),
              completedCourses: doneCount,
              totalCourses: coursesToSync.length,
              dataChanged: true,
            ),
          );
        }
      }

      await Future.wait<void>(
        List<Future<void>>.generate(workerCount, (_) => runWsWorker()),
      );
      if (cancelledHit || _isCancelled(site.id)) {
        return SpadaSyncOutcome(
          cancelled: true,
          httpRequests: stats.requests,
          rxBytes: stats.rxBytes,
          txBytes: stats.txBytes,
        );
      }
      if (networkInterrupted) {
        return SpadaSyncOutcome(
          httpRequests: stats.requests,
          rxBytes: stats.rxBytes,
          txBytes: stats.txBytes,
          errorMessage: _networkInterruptedMsg,
        );
      }
    }

    if (!isFullScanDue) {
      await _sweepDeltaAttendanceSessions(
        site: site,
        activeMonitored: activeMonitored,
        alreadySynced: coursesToSync,
        nowMs: nowMs,
        ignoreMinAge: forceAttendanceSweep,
      );
    }

    if (isFullScanDue || hashesChanged) {
      final latestMeta =
          await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
      await _sites.saveSessionMeta(site.id, <String, dynamic>{
        ...latestMeta,
        if (isFullScanDue) 'lastFullScanAt': nowMs,
        if (hashesChanged) 'courseWsHashes': updatedWsHashes,
      });
    }

    final l10n = AppStrings.current;
    _emitProgress(
      site.id,
      SpadaSyncProgress(
        stage: SpadaSyncStage.evaluatingReminders,
        message: l10n.syncBuildingReminders,
        detail: l10n.syncSavingLocal,
      ),
    );
    var remindersFired = 0;
    try {
      remindersFired = await _evaluator.evaluateSite(site);
      await _evaluator.syncBackupDeadlineAlarms(site);
    } catch (_) {}
    if (forceFullScan) {
      await ws.refreshProfileMetaIfNeeded(site, nowMs: nowMs);
      final latestMeta = await _sites.readSessionMeta(site.id);
      final urlToCache = latestMeta?['avatarUrl']?.toString();
      if (urlToCache != null && urlToCache.isNotEmpty) {
        await SpadaAvatarHelper.syncAvatarToLocalCache(
          site: site,
          sites: _sites,
          avatarUrl: urlToCache,
          dio: _dio,
        );
      }
    }
    if (stats.requests > 0) {
      try {
        final latestMeta =
            await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
        await _sites.saveSessionMeta(site.id, <String, dynamic>{
          ...latestMeta,
          'lastBgNetworkSyncAt': nowMs,
          'lastKeepAliveAt': nowMs,
        });
        unawaited(SchedulerChannel().recordNetworkSync(timeMs: nowMs));
      } catch (_) {}
    }
    final reportedCourseCount = await _resolveReportedCourseCount(
      site.id,
      includePastSemesters: includePastSemesters,
      activeCount: semDiff.activeCourses.length,
    );
    _emitProgress(
      site.id,
      SpadaSyncProgress(
        stage: SpadaSyncStage.done,
        message: l10n.syncDone,
        detail: l10n.syncCoursesUpdated(reportedCourseCount),
        completedCourses: coursesToSync.length,
        totalCourses: coursesToSync.length,
      ),
    );

    return SpadaSyncOutcome(
      ok: true,
      courseCount: reportedCourseCount,
      newMaterialCount: newMaterialsTotal,
      newTaskCount: newTasksTotal,
      remindersFired: remindersFired,
      httpRequests: stats.requests,
      rxBytes: stats.rxBytes,
      txBytes: stats.txBytes,
    );
  }

  Future<({bool ok, bool authExpired, String? errorMessage})?>
      _syncCourseOnDemandViaWs({
    required SiteProfile site,
    required SiteCourse course,
    required String baseOrigin,
    required int nowMs,
  }) async {
    final ws = _wsClient;
    if (ws == null) return null;

    final tok = await ws.ensureToken(site, nowMs: nowMs);
    if (tok.token == null || tok.token!.isEmpty) return null;

    final bulkRes = await Future.wait([
      ws.callRest(
        site,
        wsfunction: 'mod_assign_get_assignments',
        params: <String, Object?>{
          'courseids': <int>[course.remoteCourseId],
        },
        nowMs: nowMs,
      ),
      ws.callRest(
        site,
        wsfunction: 'mod_quiz_get_quizzes_by_courses',
        params: <String, Object?>{
          'courseids': <int>[course.remoteCourseId],
        },
        nowMs: nowMs,
      ),
    ]);
    final assignMeta = bulkRes[0].ok && bulkRes[0].rawJson != null
        ? SpadaParser.parseAssignmentsWsJson(bulkRes[0].rawJson!)
        : const <String, _AssignWsMeta>{};
    final quizMeta = bulkRes[1].ok && bulkRes[1].rawJson != null
        ? SpadaParser.parseQuizzesWsJson(bulkRes[1].rawJson!)
        : const <String, _QuizWsMeta>{};

    final res = await _syncSingleCourseViaWs(
      site: site,
      course: course,
      userid: tok.userid,
      calendarEvents: const <String, CourseItem>{},
      assignMetaByCmid: assignMeta,
      quizMetaByCmid: quizMeta,
      nowMs: nowMs,
      stats: _SyncHttpStats(),
      forceRecheckTasks: true,
    );
    if (res.fallbackRequired) return null;
    return (ok: true, authExpired: false, errorMessage: null);
  }

  Future<
      ({
        int newMaterials,
        int newTasks,
        String? courseId,
        String? wsHash,
        bool fallbackRequired,
        bool cancelled,
        bool networkError,
      })> _syncSingleCourseViaWs({
    required SiteProfile site,
    required SiteCourse course,
    required String? userid,
    required Map<String, CourseItem> calendarEvents,
    required Map<String, _AssignWsMeta> assignMetaByCmid,
    required Map<String, _QuizWsMeta> quizMetaByCmid,
    required int nowMs,
    required _SyncHttpStats stats,
    String? prevWsHash,
    bool forceRecheckTasks = false,
  }) async {
    final ws = _wsClient;
    if (ws == null) {
      return (
        newMaterials: 0,
        newTasks: 0,
        courseId: null,
        wsHash: null,
        fallbackRequired: true,
        cancelled: false,
        networkError: false,
      );
    }

    final cancelToken = _cancelTokensBySite[site.id];
    final contentsRes = await ws.callRest(
      site,
      wsfunction: 'core_course_get_contents',
      params: <String, Object?>{'courseid': course.remoteCourseId},
      nowMs: nowMs,
      cancelToken: cancelToken,
    );
    _addWsStats(stats, contentsRes);

    if (!contentsRes.ok || contentsRes.rawJson == null) {
      if (contentsRes.isCancelled || _isCancelled(site.id)) {
        return (
          newMaterials: 0,
          newTasks: 0,
          courseId: null,
          wsHash: null,
          fallbackRequired: false,
          cancelled: true,
          networkError: false,
        );
      }
      if (contentsRes.isNetworkError) {
        return (
          newMaterials: 0,
          newTasks: 0,
          courseId: null,
          wsHash: null,
          fallbackRequired: false,
          cancelled: false,
          networkError: true,
        );
      }
      if (contentsRes.accessDenied ||
          contentsRes.wsDisabled ||
          contentsRes.tokenInvalid) {
        final uri = Uri.tryParse(site.baseUrl);
        if (uri != null && uri.hasAuthority) {
          final origin = '${uri.scheme}://${uri.authority}';
          final legacy = await _syncSingleCourse(
            site: site,
            course: course,
            baseOrigin: origin,
            calendarEvents: calendarEvents,
            nowMs: nowMs,
            forceRecheckTasks: forceRecheckTasks,
          );
          if (!legacy.authExpired) {
            return (
              newMaterials: legacy.newMaterials,
              newTasks: legacy.newTasks,
              courseId: null,
              wsHash: null,
              fallbackRequired: false,
              cancelled: false,
              networkError: false,
            );
          }
        }
        if (!course.isCurrentSemester && course.baselineSyncedAt == null) {
          await _academic.updateCourseSyncMetadata(
            course.id,
            baselineSyncedAt: nowMs,
            lastSyncedAt: nowMs,
          );
          return (
            newMaterials: 0,
            newTasks: 0,
            courseId: null,
            wsHash: null,
            fallbackRequired: false,
            cancelled: false,
            networkError: false,
          );
        }
        return (
          newMaterials: 0,
          newTasks: 0,
          courseId: null,
          wsHash: null,
          fallbackRequired: true,
          cancelled: false,
          networkError: false,
        );
      }
      return (
        newMaterials: 0,
        newTasks: 0,
        courseId: null,
        wsHash: null,
        fallbackRequired: false,
        cancelled: false,
        networkError: false,
      );
    }

    final wsHash = HashUtils.sha256Hex(contentsRes.rawJson!);
    final prevItems = await _academic.getItemsByCourse(course.id);

    if (course.baselineSyncedAt != null &&
        prevWsHash != null &&
        prevWsHash == wsHash) {
      await _recheckPendingWsTasks(
        site: site,
        course: course,
        userid: userid,
        prevItems: prevItems,
        assignMetaByCmid: assignMetaByCmid,
        quizMetaByCmid: quizMetaByCmid,
        nowMs: nowMs,
        stats: stats,
        forceRecheck: forceRecheckTasks,
      );
      if (calendarEvents.isNotEmpty) {
        await _academic.upsertCourseItems(
          course,
          calendarEvents.values.toList(growable: false),
          nowMs,
        );
      }
      if (course.attendanceUrl != null && course.attendanceUrl!.isNotEmpty) {
        await _refreshAttendanceSessions(
          site: site,
          course: course,
          attUrl: course.attendanceUrl!,
          attCmid: course.attendanceCmid,
          nowMs: nowMs,
        );
      }
      await _academic.updateCourseSyncMetadata(
        course.id,
        attendanceCmid: course.attendanceCmid,
        attendanceUrl: course.attendanceUrl,
        lastSyncedAt: nowMs,
      );
      return (
        newMaterials: 0,
        newTasks: 0,
        courseId: course.id,
        wsHash: wsHash,
        fallbackRequired: false,
        cancelled: false,
        networkError: false,
      );
    }

    final parsedCourse = SpadaParser.parseCourseContentsWsJson(
      course,
      contentsRes.rawJson!,
      baseUrl: site.baseUrl,
      nowMs: nowMs,
    );
    if (parsedCourse == null) {
      return (
        newMaterials: 0,
        newTasks: 0,
        courseId: null,
        wsHash: null,
        fallbackRequired: false,
        cancelled: false,
        networkError: false,
      );
    }

    final mergedByCmid = <String, CourseItem>{};
    for (final item in parsedCourse.items) {
      var updated = item;
      final aMeta = assignMetaByCmid[item.remoteCmid];
      if (aMeta != null) {
        updated = updated.copyWith(
          title: aMeta.name.isNotEmpty ? aMeta.name : updated.title,
          dueAt: aMeta.dueAt ?? updated.dueAt,
        );
      }
      final qMeta = quizMetaByCmid[item.remoteCmid];
      if (qMeta != null) {
        updated = updated.copyWith(
          title: qMeta.name.isNotEmpty ? qMeta.name : updated.title,
          dueAt: qMeta.dueAt ?? updated.dueAt,
        );
      }
      mergedByCmid[item.remoteCmid] = updated;
    }
    for (final ev in calendarEvents.values) {
      final prev = mergedByCmid[ev.remoteCmid];
      mergedByCmid[ev.remoteCmid] = prev == null
          ? ev
          : prev.copyWith(
              dueAt: prev.dueAt ?? ev.dueAt,
              itemUrl: prev.itemUrl ?? ev.itemUrl,
            );
    }

    final prevByCmid = <String, CourseItem>{
      for (final old in prevItems) old.remoteCmid: old,
    };
    // Jika tugas/kuis sebelumnya tersimpan belum selesai namun kini
    // disembunyikan / tidak bisa dibuka lagi (`uservisible == false` atau tanpa
    // URL di `core_course_get_contents`), tandai otomatis sebagai ditutup.
    for (final closedCmid in parsedCourse.closedTaskCmids) {
      if (mergedByCmid.containsKey(closedCmid)) continue;
      final old = prevByCmid[closedCmid];
      if (old != null && !old.isSubmitted) {
        mergedByCmid[closedCmid] = old.copyWith(
          isSubmitted: true,
          submissionStatus: 'Ditutup',
        );
      }
    }

    const staleTaskAgeMs = 14 * 24 * 3600 * 1000;
    const staleRecheckMs = 24 * 3600 * 1000;

    for (final entry in mergedByCmid.entries.toList()) {
      final it = entry.value;
      if (it.moduleType != 'assign' && it.moduleType != 'quiz') continue;
      if (parsedCourse.closedTaskCmids.contains(entry.key)) continue;

      final cached = prevByCmid[entry.key];
      final recheckLegacyClosedAssign = cached != null &&
          it.moduleType == 'assign' &&
          cached.submissionStatus == 'Ditutup' &&
          it.itemUrl != null &&
          it.itemUrl!.isNotEmpty &&
          (forceRecheckTasks || (nowMs - cached.updatedAt) >= staleRecheckMs);
      final mayHaveReopened = (cached != null &&
              cached.submissionStatus == 'Ditutup' &&
              it.dueAt != null &&
              it.dueAt! > nowMs) ||
          recheckLegacyClosedAssign;
      if (cached != null && cached.isSubmitted && !mayHaveReopened) {
        mergedByCmid[entry.key] = it.copyWith(
          isSubmitted: true,
          submissionStatus: cached.submissionStatus ??
              (it.moduleType == 'quiz' ? 'Selesai dikerjakan' : 'Submitted'),
        );
        continue;
      }
      if (!forceRecheckTasks &&
          cached != null &&
          it.dueAt != null &&
          (nowMs - it.dueAt!) > staleTaskAgeMs &&
          (nowMs - cached.updatedAt) < staleRecheckMs) {
        continue;
      }

      if (it.moduleType == 'assign') {
        final aMeta = assignMetaByCmid[entry.key];
        if (aMeta != null) {
          final subRes = await ws.callRest(
            site,
            wsfunction: 'mod_assign_get_submission_status',
            params: <String, Object?>{'assignid': aMeta.assignId},
            nowMs: nowMs,
          );
          _addWsStats(stats, subRes);
          if (subRes.ok && subRes.rawJson != null) {
            final parsedSub = SpadaParser.parseAssignSubmissionStatusWs(
              subRes.rawJson!,
              nowMs: nowMs,
              cutoffAt: aMeta.cutoffAt,
              allowSubmissionsFromAt: aMeta.allowSubmissionsFromAt,
            );
            if (parsedSub.isSubmitted ||
                parsedSub.statusLabel != null ||
                mayHaveReopened) {
              mergedByCmid[entry.key] = it.copyWith(
                isSubmitted: parsedSub.isSubmitted,
                submissionStatus: parsedSub.statusLabel ??
                    (parsedSub.isSubmitted ? 'Ditutup' : 'Belum dikumpulkan'),
              );
            }
          } else if (subRes.accessDenied) {
            // Sesi valid (core_course_get_contents berhasil), namun tugas ini
            // secara khusus tidak dapat diakses lagi -> anggap ditutup/selesai.
            mergedByCmid[entry.key] = it.copyWith(
              isSubmitted: true,
              submissionStatus: 'Ditutup',
            );
          }
        }
      } else if (it.moduleType == 'quiz') {
        final qMeta = quizMetaByCmid[entry.key];
        if (qMeta != null && userid != null && userid.isNotEmpty) {
          final attRes = await ws.callRest(
            site,
            wsfunction: 'mod_quiz_get_user_attempts',
            params: <String, Object?>{
              'quizid': qMeta.quizId,
              'userid': userid,
              'status': 'all',
            },
            nowMs: nowMs,
          );
          _addWsStats(stats, attRes);
          if (attRes.ok && attRes.rawJson != null) {
            final parsedAttempt =
                SpadaParser.parseQuizUserAttemptsWs(attRes.rawJson!);
            final quizClosedByTime = !parsedAttempt.isFinished &&
                parsedAttempt.statusLabel != 'Sedang dikerjakan' &&
                qMeta.dueAt != null &&
                nowMs >= qMeta.dueAt!;
            if (parsedAttempt.isFinished) {
              mergedByCmid[entry.key] = it.copyWith(
                isSubmitted: true,
                submissionStatus:
                    parsedAttempt.statusLabel ?? 'Selesai dikerjakan',
              );
            } else if (quizClosedByTime) {
              mergedByCmid[entry.key] = it.copyWith(
                isSubmitted: true,
                submissionStatus: 'Ditutup',
              );
            } else if (parsedAttempt.statusLabel != null || mayHaveReopened) {
              mergedByCmid[entry.key] = it.copyWith(
                isSubmitted: false,
                submissionStatus:
                    parsedAttempt.statusLabel ?? 'Belum dikerjakan',
              );
            }
          } else if (attRes.accessDenied) {
            mergedByCmid[entry.key] = it.copyWith(
              isSubmitted: true,
              submissionStatus: 'Ditutup',
            );
          }
        } else if (qMeta != null && qMeta.dueAt != null && nowMs >= qMeta.dueAt!) {
          mergedByCmid[entry.key] = it.copyWith(
            isSubmitted: true,
            submissionStatus: 'Ditutup',
          );
        }
      }
    }

    final diff = await _academic.upsertCourseItems(
      course,
      mergedByCmid.values.toList(growable: false),
      nowMs,
    );
    try {
      final keepCmids = <String>{
        ...mergedByCmid.keys,
        ...parsedCourse.closedTaskCmids,
      };
      final deletedIds =
          await _academic.pruneMissingCourseItems(course.id, keepCmids);
      if (deletedIds.isNotEmpty) {
        await _evaluator.cancelAlarmsForItemIds(deletedIds);
      }
    } catch (_) {}

    final attUrl = parsedCourse.attendanceUrl ?? course.attendanceUrl;
    final attCmid = parsedCourse.attendanceCmid ?? course.attendanceCmid;
    if (attUrl != null && attUrl.isNotEmpty) {
      await _refreshAttendanceSessions(
        site: site,
        course: course,
        attUrl: attUrl,
        attCmid: attCmid,
        nowMs: nowMs,
      );
    }

    if (course.baselineSyncedAt == null) {
      final updatedCourse = course.copyWith(
        attendanceCmid: attCmid,
        attendanceUrl: attUrl,
      );
      final existingScheds = await _academic.getSchedulesByCourse(course.id);
      if (existingScheds.isEmpty && course.isCurrentSemester) {
        await _academic.importSchedulesFromSessions(updatedCourse);
      }
      await _academic.updateCourseSyncMetadata(
        course.id,
        attendanceCmid: attCmid,
        attendanceUrl: attUrl,
        baselineSyncedAt: nowMs,
        lastSyncedAt: nowMs,
      );
    } else {
      await _academic.updateCourseSyncMetadata(
        course.id,
        attendanceCmid: attCmid,
        attendanceUrl: attUrl,
        lastSyncedAt: nowMs,
      );
      if (course.isCurrentSemester && course.monitorEnabled) {
        for (final mat in diff.newMaterials) {
          await _dispatchCourseItemAlert(
            site: site,
            course: course,
            item: mat,
            isTask: false,
          );
        }
        for (final task in diff.newTasks) {
          await _dispatchCourseItemAlert(
            site: site,
            course: course,
            item: task,
            isTask: true,
          );
        }
      }
    }

    final emitCounts = course.isCurrentSemester && course.monitorEnabled;
    return (
      newMaterials: emitCounts ? diff.newMaterials.length : 0,
      newTasks: emitCounts ? diff.newTasks.length : 0,
      courseId: course.id,
      wsHash: wsHash,
      fallbackRequired: false,
      cancelled: false,
      networkError: false,
    );
  }

  Future<void> _recheckPendingWsTasks({
    required SiteProfile site,
    required SiteCourse course,
    required String? userid,
    required List<CourseItem> prevItems,
    required Map<String, _AssignWsMeta> assignMetaByCmid,
    required Map<String, _QuizWsMeta> quizMetaByCmid,
    required int nowMs,
    required _SyncHttpStats stats,
    bool forceRecheck = false,
  }) async {
    final ws = _wsClient;
    if (ws == null) return;
    const staleTaskAgeMs = 14 * 24 * 3600 * 1000;
    const staleRecheckMs = 24 * 3600 * 1000;
    final toSave = <CourseItem>[];

    for (final it in prevItems) {
      final aMeta = it.moduleType == 'assign'
          ? assignMetaByCmid[it.remoteCmid]
          : null;
      final qMeta =
          it.moduleType == 'quiz' ? quizMetaByCmid[it.remoteCmid] : null;
      final effectiveDueAt = aMeta?.dueAt ?? qMeta?.dueAt ?? it.dueAt;
      final mayHaveReopened = it.submissionStatus == 'Ditutup' &&
          effectiveDueAt != null &&
          effectiveDueAt > nowMs;
      if (it.isSubmitted && !mayHaveReopened) continue;
      if (!forceRecheck &&
          effectiveDueAt != null &&
          (nowMs - effectiveDueAt) > staleTaskAgeMs &&
          (nowMs - it.updatedAt) < staleRecheckMs) {
        continue;
      }

      if (it.moduleType == 'assign') {
        if (aMeta == null) continue;
        final subRes = await ws.callRest(
          site,
          wsfunction: 'mod_assign_get_submission_status',
          params: <String, Object?>{'assignid': aMeta.assignId},
          nowMs: nowMs,
        );
        _addWsStats(stats, subRes);
        if (subRes.ok && subRes.rawJson != null) {
          final parsedSub = SpadaParser.parseAssignSubmissionStatusWs(
            subRes.rawJson!,
            nowMs: nowMs,
            cutoffAt: aMeta.cutoffAt,
            allowSubmissionsFromAt: aMeta.allowSubmissionsFromAt,
          );
          final nextStatus = parsedSub.statusLabel ??
              (parsedSub.isSubmitted ? 'Ditutup' : 'Belum dikumpulkan');
          if (parsedSub.isSubmitted != it.isSubmitted ||
              nextStatus != it.submissionStatus ||
              effectiveDueAt != it.dueAt) {
            toSave.add(
              it.copyWith(
                dueAt: effectiveDueAt,
                isSubmitted: parsedSub.isSubmitted,
                submissionStatus: nextStatus,
              ),
            );
          }
        } else if (subRes.accessDenied && !it.isSubmitted) {
          toSave.add(
            it.copyWith(
              isSubmitted: true,
              submissionStatus: 'Ditutup',
            ),
          );
        }
      } else if (it.moduleType == 'quiz') {
        if (qMeta == null) continue;
        if (userid == null || userid.isEmpty) {
          if (qMeta.dueAt != null && nowMs >= qMeta.dueAt! && !it.isSubmitted) {
            toSave.add(
              it.copyWith(
                dueAt: effectiveDueAt,
                isSubmitted: true,
                submissionStatus: 'Ditutup',
              ),
            );
          }
          continue;
        }
        final attRes = await ws.callRest(
          site,
          wsfunction: 'mod_quiz_get_user_attempts',
          params: <String, Object?>{
            'quizid': qMeta.quizId,
            'userid': userid,
            'status': 'all',
          },
          nowMs: nowMs,
        );
        _addWsStats(stats, attRes);
        if (attRes.ok && attRes.rawJson != null) {
          final parsedAttempt =
              SpadaParser.parseQuizUserAttemptsWs(attRes.rawJson!);
          final quizClosedByTime = !parsedAttempt.isFinished &&
              parsedAttempt.statusLabel != 'Sedang dikerjakan' &&
              qMeta.dueAt != null &&
              nowMs >= qMeta.dueAt!;
          final nextSubmitted = parsedAttempt.isFinished || quizClosedByTime;
          final nextStatus = parsedAttempt.isFinished
              ? (parsedAttempt.statusLabel ?? 'Selesai dikerjakan')
              : (quizClosedByTime
                  ? 'Ditutup'
                  : (parsedAttempt.statusLabel ?? 'Belum dikerjakan'));
          if (nextSubmitted != it.isSubmitted ||
              nextStatus != it.submissionStatus ||
              effectiveDueAt != it.dueAt) {
            toSave.add(
              it.copyWith(
                dueAt: effectiveDueAt,
                isSubmitted: nextSubmitted,
                submissionStatus: nextStatus,
              ),
            );
          }
        } else if (attRes.accessDenied && !it.isSubmitted) {
          toSave.add(
            it.copyWith(
              isSubmitted: true,
              submissionStatus: 'Ditutup',
            ),
          );
        }
      }
    }

    if (toSave.isNotEmpty) {
      await _academic.upsertCourseItems(course, toSave, nowMs);
    }
  }

  static final Map<String, Uint8List> _authImageCache = <String, Uint8List>{};
  static const int _maxAuthImageCacheEntries = 80;

  /// Menghapus cache memori gambar terautentikasi milik satu situs (dipakai saat
  /// pengguna menyegarkan halaman Nilai atau Partisipan agar gambar terbaru ikut
  /// dimuat ulang dari server SPADA).
  static void clearAuthImageCacheForSite(String siteId) {
    final prefix = '$siteId|';
    _authImageCache.removeWhere((key, _) => key.startsWith(prefix));
  }

  /// Mengambil laporan nilai satu mata kuliah langsung dari halaman
  /// `/grade/report/user/index.php?id=<remoteCourseId>` (read-only).
  Future<CourseGradeFetchResult> fetchCourseGrades(
    SiteProfile site, {
    required int remoteCourseId,
    required String courseName,
  }) async {
    final l10n = AppStrings.current;
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return CourseGradeFetchResult(
        ok: false,
        errorMessage: l10n.invalidSiteUrl,
      );
    }
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();
    final url = '$baseOrigin/grade/report/user/index.php?id=$remoteCourseId';
    try {
      final res = await _getHtml(site, url, nowMs, respectSiteCancel: false);
      if (res.authExpired) {
        return CourseGradeFetchResult(
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredRelogin,
        );
      }
      if (res.html == null) {
        final code = res.httpStatus;
        return CourseGradeFetchResult(
          ok: false,
          errorMessage: code == 403
              ? l10n.gradesAccessNotOpened
              : l10n.failedLoadCourseGrades(code),
        );
      }
      final report = SpadaParser.parseGradesHtml(
        remoteCourseId,
        courseName,
        res.html!,
        nowMs: nowMs,
        baseOrigin: baseOrigin,
      );
      return CourseGradeFetchResult(ok: true, report: report);
    } on DioException catch (e) {
      final isTimeout = e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.connectionError;
      return CourseGradeFetchResult(
        ok: false,
        errorMessage: isTimeout
            ? l10n.connectionDroppedGrades
            : LogSanitizer.sanitizeError(e),
      );
    } catch (e) {
      return CourseGradeFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    }
  }

  /// Mengambil daftar partisipan satu mata kuliah langsung dari halaman
  /// `/user/index.php?id=<remoteCourseId>&perpage=5000` (read-only).
  Future<CourseParticipantsFetchResult> fetchCourseParticipants(
    SiteProfile site, {
    required int remoteCourseId,
    required String courseName,
  }) async {
    final l10n = AppStrings.current;
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return CourseParticipantsFetchResult(
        ok: false,
        errorMessage: l10n.invalidSiteUrl,
      );
    }
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();
    final url = '$baseOrigin/user/index.php?id=$remoteCourseId&perpage=5000';
    try {
      final res = await _getHtml(site, url, nowMs, respectSiteCancel: false);
      if (res.authExpired) {
        return CourseParticipantsFetchResult(
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredRelogin,
        );
      }
      if (res.html == null) {
        final code = res.httpStatus;
        return CourseParticipantsFetchResult(
          ok: false,
          errorMessage: code == 403
              ? l10n.participantsUnavailable
              : l10n.failedLoadCourseParticipants(code),
        );
      }
      final report = SpadaParser.parseParticipantsHtml(
        remoteCourseId,
        courseName,
        res.html!,
        nowMs: nowMs,
        baseOrigin: baseOrigin,
      );
      return CourseParticipantsFetchResult(ok: true, report: report);
    } on DioException catch (e) {
      final isTimeout = e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.connectionError;
      return CourseParticipantsFetchResult(
        ok: false,
        errorMessage: isTimeout
            ? l10n.connectionDroppedParticipants
            : LogSanitizer.sanitizeError(e),
      );
    } catch (e) {
      return CourseParticipantsFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    }
  }

  /// Mengunduh gambar terautentikasi dari SPADA (`pluginfile.php` foto profil
  /// partisipan atau lampiran gambar feedback nilai) menggunakan [Dio]
  /// ber-TLS ketat (`TlsTrustHelper`) + cookie sesi + cache memori terbatas.
  Future<Uint8List?> fetchAuthenticatedImageBytes(
    SiteProfile site,
    String imageUrl,
  ) async {
    final trimmed = imageUrl.trim();
    if (trimmed.isEmpty) return null;
    final cacheKey = '${site.id}|$trimmed';
    final cached = _authImageCache[cacheKey];
    if (cached != null) return cached;

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority) return null;
    final nowMs = _clock();
    try {
      final cookieSet = await _sites.readCookies(site.id);
      final cookieHeader = cookieSet == null
          ? ''
          : SyncedCookie.buildCookieHeader(
              cookieSet.cookies,
              uri: uri,
              nowMs: nowMs,
            );
      final resp = await _dio.getUri<List<int>>(
        uri,
        options: Options(
          followRedirects: true,
          maxRedirects: 3,
          responseType: ResponseType.bytes,
          validateStatus: (s) => s != null && s < 500,
          headers: <String, Object>{
            'User-Agent': UserAgentHelper.ensureValid(site.userAgent),
            'Accept': 'image/webp,image/png,image/jpeg,image/*,*/*;q=0.8',
            'Cache-Control': 'no-cache',
            'Pragma': 'no-cache',
            if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
          },
        ),
      );
      if ((resp.statusCode ?? 0) != 200 || resp.data == null) return null;
      final contentType =
          resp.headers.value('content-type')?.toLowerCase() ?? '';
      if (contentType.contains('text/html')) return null;
      final bytes = Uint8List.fromList(resp.data!);
      if (!SpadaAvatarHelper.looksLikeImageBytes(bytes)) return null;
      if (_authImageCache.length >= _maxAuthImageCacheEntries) {
        _authImageCache.remove(_authImageCache.keys.first);
      }
      _authImageCache[cacheKey] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// Mengambil daftar acara kalender akademik SPADA untuk bulan & tahun tertentu
  /// melalui `core_calendar_get_calendar_monthly_view` (read-only).
  Future<SpadaCalendarFetchResult> fetchCalendarMonth(
    SiteProfile site, {
    required int year,
    required int month,
  }) async {
    final l10n = AppStrings.current;
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return SpadaCalendarFetchResult(
        ok: false,
        errorMessage: l10n.invalidSiteUrl,
      );
    }
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();
    try {
      var sesskey = await _ensureSesskey(site, baseOrigin, nowMs);
      if (sesskey == null) {
        return SpadaCalendarFetchResult(
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredRelogin,
        );
      }

      final args = <String, Object?>{
        'year': year,
        'month': month,
        'courseid': 1,
        'categoryid': 0,
        'includenavigation': false,
        'mini': true,
      };
      var res = await _callMoodleAjax(
        site: site,
        baseOrigin: baseOrigin,
        sesskey: sesskey,
        methodname: 'core_calendar_get_calendar_monthly_view',
        args: args,
        nowMs: nowMs,
      );
      var parsed = res.body != null
          ? SpadaParser.parseCalendarMonthlyJson(
              site.id,
              res.body!,
              baseOrigin: baseOrigin,
            )
          : (
              ok: false,
              authExpired: res.authExpired,
              events: const <SpadaCalendarEvent>[],
            );

      if (res.authExpired || parsed.authExpired) {
        final refreshed =
            await _refreshSesskeyFromDashboard(site, baseOrigin, nowMs);
        if (refreshed == null) {
          return SpadaCalendarFetchResult(
            ok: false,
            authExpired: true,
            errorMessage: l10n.spadaSessionExpiredRelogin,
          );
        }
        res = await _callMoodleAjax(
          site: site,
          baseOrigin: baseOrigin,
          sesskey: refreshed,
          methodname: 'core_calendar_get_calendar_monthly_view',
          args: args,
          nowMs: nowMs,
        );
        parsed = res.body != null
            ? SpadaParser.parseCalendarMonthlyJson(
                site.id,
                res.body!,
                baseOrigin: baseOrigin,
              )
            : (
                ok: false,
                authExpired: res.authExpired,
                events: const <SpadaCalendarEvent>[],
              );
      }

      if (res.authExpired || parsed.authExpired) {
        return SpadaCalendarFetchResult(
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredRelogin,
        );
      }
      if (!parsed.ok) {
        return SpadaCalendarFetchResult(
          ok: false,
          errorMessage: res.error ?? l10n.failedLoadMonthlyCalendar,
        );
      }
      return SpadaCalendarFetchResult(
        ok: true,
        events: parsed.events,
        fetchedAt: nowMs,
      );
    } on DioException catch (e) {
      return SpadaCalendarFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    } catch (e) {
      return SpadaCalendarFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    }
  }

  /// Mengambil indeks forum & pengumuman mata kuliah dari `/mod/forum/index.php?id=...`.
  Future<CourseForumIndexFetchResult> fetchCourseForums(
    SiteProfile site, {
    required int remoteCourseId,
    required String courseName,
  }) async {
    final l10n = AppStrings.current;
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return CourseForumIndexFetchResult(
        ok: false,
        errorMessage: l10n.invalidSiteUrl,
      );
    }
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();
    final url = '$baseOrigin/mod/forum/index.php?id=$remoteCourseId';
    try {
      final res = await _getHtml(site, url, nowMs, respectSiteCancel: false);
      if (res.authExpired) {
        return CourseForumIndexFetchResult(
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredRelogin,
        );
      }
      if (res.html == null) {
        final code = res.httpStatus;
        return CourseForumIndexFetchResult(
          ok: false,
          errorMessage: code == 403
              ? l10n.forumClosedForCourse
              : l10n.failedLoadCourseForums(code),
        );
      }
      final report = SpadaParser.parseForumIndexHtml(
        remoteCourseId,
        courseName,
        res.html!,
        nowMs: nowMs,
        baseOrigin: baseOrigin,
      );
      return CourseForumIndexFetchResult(ok: true, report: report);
    } on DioException catch (e) {
      return CourseForumIndexFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    } catch (e) {
      return CourseForumIndexFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    }
  }

  /// Mengambil daftar topik diskusi dalam satu forum SPADA (`/mod/forum/view.php`).
  Future<CourseForumDiscussionsFetchResult> fetchForumDiscussions(
    SiteProfile site, {
    required int forumId,
    required String forumUrl,
    required String forumName,
  }) async {
    final l10n = AppStrings.current;
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return CourseForumDiscussionsFetchResult(
        ok: false,
        errorMessage: l10n.invalidSiteUrl,
      );
    }
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();
    final safeForumUrl = normalizeForumUrl(baseOrigin, forumUrl);
    try {
      final res =
          await _getHtml(site, safeForumUrl, nowMs, respectSiteCancel: false);
      if (res.authExpired) {
        return CourseForumDiscussionsFetchResult(
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredRelogin,
        );
      }
      if (res.html == null) {
        final code = res.httpStatus;
        return CourseForumDiscussionsFetchResult(
          ok: false,
          errorMessage: l10n.failedLoadForumTopicsHttp(code),
        );
      }
      final report = SpadaParser.parseForumDiscussionsHtml(
        forumId,
        forumName,
        res.html!,
        nowMs: nowMs,
        baseOrigin: baseOrigin,
      );
      return CourseForumDiscussionsFetchResult(ok: true, report: report);
    } on DioException catch (e) {
      return CourseForumDiscussionsFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    } catch (e) {
      return CourseForumDiscussionsFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    }
  }

  /// Memastikan URL relatif `/view.php?f=...` yang sempat tersimpan tanpa segmen
  /// `/mod/forum/` diarahkan ke `/mod/forum/view.php?...` agar tidak HTTP 404.
  static String normalizeForumUrl(String baseOrigin, String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return trimmed;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) return trimmed;
    if (parsed.path == '/view.php' || parsed.path == 'view.php') {
      return parsed
          .replace(path: '/mod/forum/view.php')
          .toString();
    }
    if (!parsed.hasScheme && trimmed.startsWith('view.php')) {
      return '$baseOrigin/mod/forum/$trimmed';
    }
    return trimmed;
  }

  /// Mengambil utas lengkap & balasan satu topik forum (`/mod/forum/discuss.php?d=...`).
  Future<CourseForumThreadFetchResult> fetchForumThread(
    SiteProfile site, {
    required int discussionId,
    required String discussionUrl,
    required String subject,
  }) async {
    final l10n = AppStrings.current;
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return CourseForumThreadFetchResult(
        ok: false,
        errorMessage: l10n.invalidSiteUrl,
      );
    }
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();
    try {
      final res = await _getHtml(
        site,
        discussionUrl,
        nowMs,
        respectSiteCancel: false,
      );
      if (res.authExpired) {
        return CourseForumThreadFetchResult(
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredRelogin,
        );
      }
      if (res.html == null) {
        final code = res.httpStatus;
        return CourseForumThreadFetchResult(
          ok: false,
          errorMessage: l10n.failedLoadForumThreadHttp(code),
        );
      }
      final report = SpadaParser.parseForumDiscussionPostsHtml(
        discussionId,
        subject,
        res.html!,
        nowMs: nowMs,
        baseOrigin: baseOrigin,
      );
      return CourseForumThreadFetchResult(ok: true, report: report);
    } on DioException catch (e) {
      return CourseForumThreadFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    } catch (e) {
      return CourseForumThreadFetchResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    }
  }

  /// Menarik notifikasi resmi lonceng SPADA (`message_popup_get_popup_notifications`
  /// dan `core_message_get_messages`) lalu menggabungkannya dengan kotak masuk lokal.
  Future<SpadaOfficialNotifSyncResult> syncOfficialNotifications(
    SiteProfile site, {
    required bool triggerPush,
    bool includeMessageHistory = true,
  }) async {
    final l10n = AppStrings.current;
    final combiner = _combiner;
    if (combiner == null) {
      return SpadaOfficialNotifSyncResult(
        ok: false,
        errorMessage: l10n.notifCombinerUnavailable,
      );
    }
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return SpadaOfficialNotifSyncResult(
        ok: false,
        errorMessage: l10n.invalidSiteUrl,
      );
    }
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();

    try {
      var meta = await _sites.readSessionMeta(site.id);
      var sesskey = meta?['sesskey']?.toString();
      var userid = meta?['userid']?.toString();
      if (sesskey == null ||
          sesskey.isEmpty ||
          userid == null ||
          userid.isEmpty) {
        sesskey = await _refreshSesskeyFromDashboard(site, baseOrigin, nowMs);
        meta = await _sites.readSessionMeta(site.id);
        userid = meta?['userid']?.toString();
      }
      if (sesskey == null ||
          sesskey.isEmpty ||
          userid == null ||
          userid.isEmpty) {
        return SpadaOfficialNotifSyncResult(
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredRelogin,
        );
      }

      final uidArg = int.tryParse(userid) ?? userid;
      final popupArgs = <String, Object?>{
        'limit': 30,
        'offset': 0,
        'useridto': uidArg,
      };
      var popupRes = await _callMoodleAjax(
        site: site,
        baseOrigin: baseOrigin,
        sesskey: sesskey,
        methodname: 'message_popup_get_popup_notifications',
        args: popupArgs,
        nowMs: nowMs,
      );
      var parsedPopup = popupRes.body != null
          ? SpadaParser.parsePopupNotificationsJson(
              popupRes.body!,
              baseOrigin: baseOrigin,
            )
          : (
              ok: false,
              authExpired: popupRes.authExpired,
              notifications: const <SpadaOfficialNotification>[],
            );

      if (popupRes.authExpired || parsedPopup.authExpired) {
        final refreshed =
            await _refreshSesskeyFromDashboard(site, baseOrigin, nowMs);
        if (refreshed == null) {
          return SpadaOfficialNotifSyncResult(
            ok: false,
            authExpired: true,
            errorMessage: l10n.spadaSessionExpiredRelogin,
          );
        }
        sesskey = refreshed;
        popupRes = await _callMoodleAjax(
          site: site,
          baseOrigin: baseOrigin,
          sesskey: sesskey,
          methodname: 'message_popup_get_popup_notifications',
          args: popupArgs,
          nowMs: nowMs,
        );
        parsedPopup = popupRes.body != null
            ? SpadaParser.parsePopupNotificationsJson(
                popupRes.body!,
                baseOrigin: baseOrigin,
              )
            : (
                ok: false,
                authExpired: popupRes.authExpired,
                notifications: const <SpadaOfficialNotification>[],
              );
      }

      if (popupRes.authExpired || parsedPopup.authExpired) {
        return SpadaOfficialNotifSyncResult(
          ok: false,
          authExpired: true,
          errorMessage: l10n.spadaSessionExpiredRelogin,
        );
      }

      final mergedById = <int, SpadaOfficialNotification>{};
      if (parsedPopup.ok) {
        for (final n in parsedPopup.notifications) {
          mergedById[n.remoteId] = n;
        }
      }

      if (includeMessageHistory) {
        try {
          final histRes = await _callMoodleAjax(
            site: site,
            baseOrigin: baseOrigin,
            sesskey: sesskey,
            methodname: 'core_message_get_messages',
            args: <String, Object?>{
              'useridto': uidArg,
              'useridfrom': 0,
              'type': 'notifications',
              'read': 2,
              'newestfirst': true,
              'limitfrom': 0,
              'limitnum': 30,
            },
            nowMs: nowMs,
          );
          if (histRes.body != null) {
            final parsedHist = SpadaParser.parsePopupNotificationsJson(
              histRes.body!,
              baseOrigin: baseOrigin,
            );
            if (parsedHist.ok) {
              for (final n in parsedHist.notifications) {
                mergedById.putIfAbsent(n.remoteId, () => n);
              }
            }
          }
        } catch (_) {}
      }

      if (!parsedPopup.ok && mergedById.isEmpty) {
        return SpadaOfficialNotifSyncResult(
          ok: false,
          errorMessage:
              popupRes.error ?? l10n.failedReadOfficialNotifs,
        );
      }

      return await combiner.ingestOfficialNotifications(
        site,
        mergedById.values.toList(growable: false),
        triggerPush: triggerPush,
        baseOrigin: baseOrigin,
      );
    } on DioException catch (e) {
      return SpadaOfficialNotifSyncResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    } catch (e) {
      return SpadaOfficialNotifSyncResult(
        ok: false,
        errorMessage: LogSanitizer.sanitizeError(e),
      );
    }
  }

  /// Menandai seluruh notifikasi di kotak masuk lokal & mencoba sinkronisasi
  /// status sudah dibaca ke lonceng resmi SPADA secara best-effort.
  Future<void> markAllNotificationsRead(SiteProfile site) async {
    await _inbox?.markAllRead(site.id);
    unawaited(_publishWidgetSnapshot(site));
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) return;
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();
    try {
      final meta = await _sites.readSessionMeta(site.id);
      final sesskey = meta?['sesskey']?.toString();
      final userid = meta?['userid']?.toString();
      if (sesskey == null ||
          sesskey.isEmpty ||
          userid == null ||
          userid.isEmpty) {
        return;
      }
      await _callMoodleAjax(
        site: site,
        baseOrigin: baseOrigin,
        sesskey: sesskey,
        methodname: 'core_message_mark_all_notifications_as_read',
        args: <String, Object?>{
          'useridto': int.tryParse(userid) ?? userid,
        },
        nowMs: nowMs,
      );
    } catch (_) {}
  }

  Future<void> _publishWidgetSnapshot(SiteProfile site) async {
    final inbox = _inbox;
    if (inbox == null) return;
    await WidgetBridgeChannel.instance.syncFromRepositories(
      sites: _sites,
      academic: _academic,
      inbox: inbox,
      readSecurityConfig:
          _readSoundConfig ?? () => SecureVaultService().readSecurityConfig(),
      siteIdOverride: site.id,
      nowMs: _clock(),
    );
  }

  static void _addWsStats(_SyncHttpStats stats, MoodleWsResult res) {
    stats.requests += res.httpRequests;
    stats.rxBytes += res.rxBytes;
    stats.txBytes += res.txBytes;
  }
}
