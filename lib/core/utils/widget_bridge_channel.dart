import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../data/models/course_item.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../../data/repositories/notification_inbox_repository.dart';
import '../../data/repositories/site_repository.dart';
import '../constants/app_constants.dart';
import '../security/secure_vault_service.dart';
import '../theme/app_tokens.dart';

/// Aksi navigasi yang dikirim oleh Android Homescreen Widget saat diketuk.
@immutable
class WidgetLaunchAction {
  const WidgetLaunchAction({
    required this.action,
    this.courseId,
  });

  final String action;
  final String? courseId;

  static WidgetLaunchAction? fromDynamic(Object? raw) {
    if (raw is! Map) return null;
    final action = raw['action']?.toString().trim();
    if (action == null || action.isEmpty) return null;
    final courseId = raw['courseId']?.toString().trim();
    return WidgetLaunchAction(
      action: action,
      courseId: (courseId == null || courseId.isEmpty) ? null : courseId,
    );
  }
}

/// Jembatan sinkronisasi ringkas antara Flutter (DB & preferensi lokal) dengan
/// Android Homescreen Widget (`AppWidgetProvider` + `RemoteViews`).
///
/// Snapshot tidak pernah menyimpan kredensial, NIM, password, token, maupun
/// cookie sesi; saat pengguna logout/belum login, widget langsung dibersihkan.
class WidgetBridgeChannel {
  WidgetBridgeChannel({
    MethodChannel? channel,
    Future<String> Function()? databasesPathResolver,
  })  : _channel = channel ?? const MethodChannel(AppConstants.widgetChannelName),
        _databasesPathResolver = databasesPathResolver;

  static final WidgetBridgeChannel instance = WidgetBridgeChannel();
  static const String _snapshotFileName = 'spada_widget_snapshot.json';

  final MethodChannel _channel;
  final Future<String> Function()? _databasesPathResolver;
  Future<void>? _syncQueue;

  Future<void> _enqueueSync(Future<void> Function() task) {
    final prev = _syncQueue;
    final run = prev == null
        ? Future<void>.sync(task)
        : prev.catchError((_) {}).then((_) => task());
    late final Future<void> tracked;
    tracked = run.catchError((_) {}).whenComplete(() {
      if (identical(_syncQueue, tracked)) {
        _syncQueue = null;
      }
    });
    _syncQueue = tracked;
    return tracked;
  }

  /// Membaca aksi awal apabila aplikasi dibuka dari ketukan widget dalam
  /// kondisi *cold start*.
  Future<WidgetLaunchAction?> getInitialAction() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('getInitialAction');
      return WidgetLaunchAction.fromDynamic(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Mendengarkan aksi ketukan widget saat aplikasi sudah hidup (*warm resume*).
  void setActionHandler(void Function(WidgetLaunchAction action)? handler) {
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onWidgetAction') return;
      final parsed = WidgetLaunchAction.fromDynamic(call.arguments);
      if (parsed != null) handler(parsed);
    });
  }

  Future<bool> refreshWidgets() async {
    try {
      final res = await _channel.invokeMethod<bool>('refreshWidgets');
      return res ?? true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Membangun JSON snapshot ringkas yang siap dikonsumsi Kotlin `SpadaWidgetStore`.
  static Map<String, Object?> buildSnapshotMap({
    required bool isLoggedIn,
    required bool termsAccepted,
    required String languageCode,
    required int nowMs,
    List<CourseTaskWithCourse> tasks = const <CourseTaskWithCourse>[],
    List<AttendanceSessionWithCourse> sessions =
        const <AttendanceSessionWithCourse>[],
    List<AttendanceScheduleWithCourse> schedules =
        const <AttendanceScheduleWithCourse>[],
    int unreadInboxCount = 0,
  }) {
    if (!termsAccepted || !isLoggedIn) {
      return <String, Object?>{
        'isLoggedIn': false,
        'termsAccepted': termsAccepted,
        'languageCode': languageCode,
        'updatedAtMs': nowMs,
        'attendancePercent': 0,
        'presentSessions': 0,
        'totalElapsedSessions': 0,
        'pendingTasksCount': 0,
        'unreadInboxCount': 0,
        'openAttendance': null,
        'deadlines': const <Object?>[],
        'schedules': const <Object?>[],
        'sessions': const <Object?>[],
      };
    }

    final pending = tasks
        .where((t) =>
            t.item.category == CourseItemCategory.task && !t.item.isCompleted)
        .toList(growable: false)
      ..sort((a, b) {
        int rank(CourseTaskWithCourse t) {
          final due = t.item.dueAt;
          if (due != null && due >= nowMs) return 0;
          if (due != null) return 1;
          return 2;
        }

        final r = rank(a).compareTo(rank(b));
        if (r != 0) return r;
        return (a.item.dueAt ?? 0).compareTo(b.item.dueAt ?? 0);
      });

    final deadlinesJson = <Map<String, Object?>>[
      for (final entry in pending.take(20))
        <String, Object?>{
          'itemId': entry.item.id,
          'courseId': entry.course.id,
          'title': entry.item.title,
          'courseName': entry.course.fullname,
          'dueAtMs': entry.item.dueAt,
        },
    ];

    final elapsedSessions = sessions
        .where((e) => e.session.isElapsedForPercentage(nowMs))
        .toList(growable: false);
    final presentCount =
        elapsedSessions.where((e) => e.session.isCountedAsPresent).length;
    final totalElapsed = elapsedSessions.length;
    final pct = totalElapsed > 0 ? ((presentCount * 100) / totalElapsed).round() : 0;

    final openCandidate = sessions
        .where((e) => e.session.canSubmitNow || e.session.isOpenAt(nowMs))
        .where((e) => !e.session.isRecordedPresent)
        .toList(growable: false);
    final openFirst = openCandidate.isNotEmpty ? openCandidate.first : null;

    final attendedByCourse = <String, int>{};
    final elapsedByCourse = <String, int>{};
    final coursesWithSpadaSessions = <String>{};
    final nowLocal = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final todayMidnightMs =
        DateTime(nowLocal.year, nowLocal.month, nowLocal.day)
            .millisecondsSinceEpoch;
    final windowStartMs =
        todayMidnightMs - const Duration(days: 1).inMilliseconds;
    final windowEndMs =
        todayMidnightMs + const Duration(days: 14).inMilliseconds;
    final doneTodayCourseIds = <String>{};
    for (final s in sessions) {
      if (s.course.isCurrentSemester) {
        coursesWithSpadaSessions.add(s.course.id);
      }
      if (s.session.isRecordedPresent && s.session.startAt > 0) {
        final sDate = DateTime.fromMillisecondsSinceEpoch(s.session.startAt);
        final sameDay = sDate.year == nowLocal.year &&
            sDate.month == nowLocal.month &&
            sDate.day == nowLocal.day;
        if (sameDay) {
          doneTodayCourseIds.add(s.course.id);
        }
      }
    }
    for (final s in elapsedSessions) {
      elapsedByCourse.update(s.course.id, (v) => v + 1, ifAbsent: () => 1);
      if (s.session.isCountedAsPresent) {
        attendedByCourse.update(s.course.id, (v) => v + 1, ifAbsent: () => 1);
      }
    }

    final courseColorIndex = <String, int>{};
    var nextColorIdx = 0;
    int colorArgbFor(String courseId) {
      final idx = courseColorIndex.putIfAbsent(courseId, () => nextColorIdx++);
      return AppColors.categoryAt(idx).toARGB32();
    }

    bool usesSpadaAttendance(AttendanceScheduleWithCourse s) {
      if (coursesWithSpadaSessions.contains(s.course.id)) return true;
      final rawLabel = s.schedule.label?.trim().toLowerCase() ?? '';
      final autoDetected = rawLabel.isEmpty || rawLabel == 'deteksi spada';
      final hasSyncedAttModule = s.course.baselineSyncedAt != null &&
          (s.course.attendanceUrl?.trim().isNotEmpty ?? false);
      return autoDetected && hasSyncedAttModule;
    }

    final schedulesJson = <Map<String, Object?>>[
      for (final s in schedules)
        if (s.course.isCurrentSemester)
          <String, Object?>{
            'courseId': s.course.id,
            'weekday': s.schedule.weekday,
            'startMinute': s.schedule.startMinute,
            'endMinute': s.schedule.endMinute,
            'courseName': s.course.fullname,
            'attendedCount': attendedByCourse[s.course.id] ?? 0,
            'totalSessions': elapsedByCourse[s.course.id] ?? 0,
            'doneToday': doneTodayCourseIds.contains(s.course.id),
            'hasSpadaSessions': usesSpadaAttendance(s),
            'accentArgb': colorArgbFor(s.course.id),
          },
    ];

    final sessionsJson = <Map<String, Object?>>[
      for (final s in sessions)
        if (s.course.isCurrentSemester &&
            (s.session.canSubmitNow ||
                (s.session.endAt >= windowStartMs &&
                    s.session.startAt <= windowEndMs)))
          <String, Object?>{
            'courseId': s.course.id,
            'courseName': s.course.fullname,
            'startAtMs': s.session.startAt,
            'endAtMs': s.session.endAt,
            'done': s.session.isRecordedPresent || s.session.isCountedAsPresent,
            'openNow': s.session.canSubmitNow || s.session.isOpenAt(nowMs),
            'accentArgb': colorArgbFor(s.course.id),
          },
    ];

    return <String, Object?>{
      'isLoggedIn': true,
      'termsAccepted': true,
      'languageCode': languageCode,
      'updatedAtMs': nowMs,
      'attendancePercent': pct,
      'presentSessions': presentCount,
      'totalElapsedSessions': totalElapsed,
      'pendingTasksCount': pending.length,
      'unreadInboxCount': unreadInboxCount < 0 ? 0 : unreadInboxCount,
      'openAttendance': openFirst == null
          ? null
          : <String, Object?>{
              'courseId': openFirst.course.id,
              'courseName': openFirst.course.fullname,
              'sessionTitle': openFirst.session.description,
              'startAtMs': openFirst.session.startAt,
              'endAtMs': openFirst.session.endAt,
            },
      'deadlines': deadlinesJson,
      'schedules': schedulesJson,
      'sessions': sessionsJson,
    };
  }

  Future<void> publishSnapshotMap(
    Map<String, Object?> map, {
    String? databaseDirectory,
  }) async {
    final rawJson = jsonEncode(map);
    try {
      String? dbDir = databaseDirectory;
      if ((dbDir == null || dbDir.isEmpty) && _databasesPathResolver != null) {
        dbDir = await _databasesPathResolver();
      }
      if (dbDir != null && dbDir.isNotEmpty) {
        final target = File(p.join(dbDir, _snapshotFileName));
        final tmp = File(p.join(dbDir, '$_snapshotFileName.tmp'));
        await tmp.writeAsString(rawJson, flush: true);
        if (await target.exists()) {
          await target.delete();
        }
        await tmp.rename(target.path);
      }
    } catch (_) {
      // Abaikan kegagalan I/O pada lingkungan uji tanpa disk DB.
    }
    try {
      await _channel.invokeMethod<bool>(
        'updateSnapshot',
        <String, Object?>{'json': rawJson},
      );
    } catch (_) {
      // Abaikan saat berada di unit test atau isolate tanpa binding Activity.
    }
  }

  /// Memperbarui snapshot widget secara aman & terurut dari repositori lokal.
  Future<void> syncFromRepositories({
    required SiteRepository sites,
    required AcademicRepository academic,
    required NotificationInboxRepository inbox,
    required Future<AppSecurityConfig> Function() readSecurityConfig,
    String? siteIdOverride,
    int? nowMs,
  }) {
    return _enqueueSync(() async {
      var hasDb = false;
      String? openDir;
      try {
        hasDb = academic.hasOpenDatabase == true;
        openDir = academic.openDatabaseDirectory;
      } catch (_) {}
      if (!hasDb && _databasesPathResolver == null) return;

      final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
      final cfg = await readSecurityConfig();

      SiteProfile? site;
      if (siteIdOverride != null && siteIdOverride.isNotEmpty) {
        site = await sites.getById(siteIdOverride);
      }
      if (site == null) {
        final allSites = await sites.getAll();
        for (final s in allSites) {
          if (s.baseUrl.toLowerCase().contains('spada.upnyk.ac.id')) {
            site = s;
            break;
          }
        }
        site ??= allSites.isNotEmpty ? allSites.first : null;
      }

      if (site == null || !cfg.termsAccepted) {
        await publishSnapshotMap(
          buildSnapshotMap(
            isLoggedIn: false,
            termsAccepted: cfg.termsAccepted,
            languageCode: cfg.languageCode,
            nowMs: ts,
          ),
          databaseDirectory: openDir,
        );
        return;
      }

      final meta = await sites.readSessionMeta(site.id);
      final cookieSet = await sites.readCookies(site.id);
      final isManualLogout = meta?['manualLogout'] == true;
      final hasWsToken =
          (meta?['wsToken']?.toString().trim() ?? '').isNotEmpty;
      final hasCookie = cookieSet != null && cookieSet.cookies.isNotEmpty;
      final userid = meta?['userid']?.toString().trim() ?? '';
      final isLoggedIn = !isManualLogout &&
          (site.authStatus == AuthStatus.active ||
              (site.authStatus == AuthStatus.unknown &&
                  (hasWsToken || (hasCookie && userid.isNotEmpty))));

      if (!isLoggedIn) {
        await publishSnapshotMap(
          buildSnapshotMap(
            isLoggedIn: false,
            termsAccepted: cfg.termsAccepted,
            languageCode: cfg.languageCode,
            nowMs: ts,
          ),
          databaseDirectory: openDir,
        );
        return;
      }

      final tasksFuture = academic.getAllTasksForSite(
        site.id,
        currentSemesterOnly: true,
      );
      final sessionsFuture = academic.getAttendanceSessionsForSite(
        site.id,
        currentSemesterOnly: !cfg.showAllSemesters,
      );
      final schedulesFuture = academic.getAllEnabledSchedulesForSite(site.id);
      final unreadFuture = inbox.unreadCountForSite(site.id).catchError((_) => 0);

      final results = await Future.wait<Object>(<Future<Object>>[
        tasksFuture,
        sessionsFuture,
        schedulesFuture,
        unreadFuture,
      ]);

      await publishSnapshotMap(
        buildSnapshotMap(
          isLoggedIn: true,
          termsAccepted: true,
          languageCode: cfg.languageCode,
          nowMs: ts,
          tasks: results[0] as List<CourseTaskWithCourse>,
          sessions: results[1] as List<AttendanceSessionWithCourse>,
          schedules: results[2] as List<AttendanceScheduleWithCourse>,
          unreadInboxCount: results[3] as int,
        ),
        databaseDirectory: openDir,
      );
    });
  }

  /// Menghapus seluruh info akademik dari snapshot widget saat logout/reset.
  Future<void> clearSnapshot({
    Future<AppSecurityConfig> Function()? readSecurityConfig,
    String? databaseDirectory,
    int? nowMs,
  }) {
    return _enqueueSync(() async {
      final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
      var termsAccepted = true;
      var lang = 'id';
      if (readSecurityConfig != null) {
        try {
          final cfg = await readSecurityConfig();
          termsAccepted = cfg.termsAccepted;
          lang = cfg.languageCode;
        } catch (_) {}
      }
      await publishSnapshotMap(
        buildSnapshotMap(
          isLoggedIn: false,
          termsAccepted: termsAccepted,
          languageCode: lang,
          nowMs: ts,
        ),
        databaseDirectory: databaseDirectory,
      );
    });
  }
}
