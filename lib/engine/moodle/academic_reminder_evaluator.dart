import '../../core/constants/app_constants.dart';
import '../../core/constants/notification_channels.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/security/secure_vault_service.dart';
import '../../data/models/attendance_schedule.dart';
import '../../data/models/attendance_session.dart';
import '../../data/models/notification_inbox_item.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../../data/repositories/notification_inbox_repository.dart';
import '../../data/repositories/session_log_repository.dart';
import '../notifications/local_notification_service.dart';
import 'academic_calendar_aggregator.dart';
import 'spada_parser.dart';

typedef AcademicNotifyCallback = Future<void> Function({
  required int id,
  required String kind,
  required String soundResourceName,
  required String title,
  required String body,
  required String siteId,
  String? targetUrl,
});

typedef AcademicScheduleCallback = Future<void> Function({
  required int id,
  required int triggerAtMs,
  required String kind,
  required String soundResourceName,
  required String title,
  required String body,
  required String siteId,
  String? targetUrl,
});

typedef AcademicCancelCallback = Future<void> Function(int id);

/// Mengevaluasi pengingat berbasis waktu pada data akademik lokal SQLite:
/// 1. Pengingat tugas 5 jam sebelum deadline ditutup (`dueAt - 5h`),
/// 2. Peringatan saat deadline tugas ditutup (`dueAt`),
/// 3. Pengingat jam presensi tiap mata kuliah secara independen (sesi resmi SPADA
///    maupun jadwal mingguan khusus per matkul).
class AcademicReminderEvaluator {
  AcademicReminderEvaluator({
    required AcademicRepository academicRepo,
    LocalNotificationService? notificationService,
    NotificationInboxRepository? notificationInbox,
    SessionLogRepository? sessionLogs,
    Future<AppSecurityConfig> Function()? readSoundConfig,
    int Function()? clock,
    AcademicNotifyCallback? onNotify,
    AcademicScheduleCallback? onSchedule,
    AcademicCancelCallback? onCancel,
  })  : _repo = academicRepo,
        _notif = notificationService ?? LocalNotificationService.instance,
        _inbox = notificationInbox,
        _sessionLogs = sessionLogs,
        _readSoundConfig = readSoundConfig,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _onNotify = onNotify,
        _onSchedule = onSchedule,
        _onCancel = onCancel;

  final AcademicRepository _repo;
  final LocalNotificationService _notif;
  final NotificationInboxRepository? _inbox;
  final SessionLogRepository? _sessionLogs;
  final Future<AppSecurityConfig> Function()? _readSoundConfig;
  final int Function() _clock;
  final AcademicNotifyCallback? _onNotify;
  final AcademicScheduleCallback? _onSchedule;
  final AcademicCancelCallback? _onCancel;

  Future<AppSecurityConfig?> _safeReadSoundConfig() async {
    final reader = _readSoundConfig;
    if (reader == null) return null;
    try {
      return await reader();
    } catch (_) {
      return null;
    }
  }

  static int deadline5hId(String itemId) =>
      LocalNotificationService.academicNotificationId('deadline5h:$itemId');

  static int deadlineClosedId(String itemId) =>
      LocalNotificationService.academicNotificationId('deadlineClosed:$itemId');

  static int attendanceSessionLeadId(String sessionId) =>
      LocalNotificationService.academicNotificationId('attSessLead:$sessionId');

  static int attendanceSessionOpenId(String sessionId) =>
      LocalNotificationService.academicNotificationId('attSessOpen:$sessionId');

  static int attendanceScheduleLeadId(String schedId, String ymd) =>
      LocalNotificationService.academicNotificationId(
          'attSchedLead:$schedId:$ymd');

  static int attendanceScheduleOpenId(String schedId, String ymd) =>
      LocalNotificationService.academicNotificationId(
          'attSchedOpen:$schedId:$ymd');

  /// Membatalkan seluruh alarm OS (deadline H-5 jam, tutup, sesi presensi, dan
  /// jadwal mingguan 7 hari ke depan) milik mata kuliah yang baru diarsipkan
  /// saat pergantian semester agar nol notifikasi bocor dari semester lama.
  Future<void> cancelAlarmsForArchivedCourses(
    List<SiteCourse> archivedCourses,
  ) async {
    if (archivedCourses.isEmpty) return;
    final nowDt = DateTime.fromMillisecondsSinceEpoch(_clock());
    final baseDay = DateTime(nowDt.year, nowDt.month, nowDt.day);

    for (final course in archivedCourses) {
      try {
        final items = await _repo.getItemsByCourse(course.id);
        for (final it in items) {
          await _cancel(deadline5hId(it.id));
          await _cancel(deadlineClosedId(it.id));
        }
      } catch (_) {}

      try {
        final sessions = await _repo.getAttendanceSessionsByCourse(course.id);
        for (final s in sessions) {
          await _cancel(attendanceSessionLeadId(s.id));
          await _cancel(attendanceSessionOpenId(s.id));
        }
      } catch (_) {}

      try {
        final schedules = await _repo.getSchedulesByCourse(course.id);
        for (final sched in schedules) {
          for (var dayOffset = 0; dayOffset <= 7; dayOffset++) {
            final day = baseDay.add(Duration(days: dayOffset));
            if (day.weekday != sched.weekday) continue;
            final dayYmd = _formatYmd(day);
            await _cancel(attendanceScheduleLeadId(sched.id, dayYmd));
            await _cancel(attendanceScheduleOpenId(sched.id, dayYmd));
          }
        }
      } catch (_) {}
    }
  }

  /// Membatalkan alarm H-5 jam & alarm tutup untuk daftar item yang dihapus dosen.
  Future<void> cancelAlarmsForItemIds(List<String> itemIds) async {
    for (final id in itemIds) {
      await _cancel(deadline5hId(id));
      await _cancel(deadlineClosedId(id));
    }
  }

  /// Mengevaluasi seluruh pengingat tugas dan presensi yang jatuh tempo saat ini.
  Future<int> evaluateSite(SiteProfile site) async {
    final nowMs = _clock();
    try {
      await _inbox?.purgeExpired(site.id, nowMs);
      await _inbox?.reconcileDueBackupAlarms(site.id, nowMs);
    } catch (_) {}
    final cfg = await _safeReadSoundConfig();
    var fired = 0;
    fired += await _evaluateTaskDeadlines(site, nowMs, soundConfig: cfg);
    fired += await _evaluateAttendanceSessions(site, nowMs, soundConfig: cfg);
    fired += await _evaluateAttendanceSchedules(site, nowMs, soundConfig: cfg);
    return fired;
  }

  static bool _isAutoDetectedSchedule(AttendanceSchedule sched) {
    final raw = sched.label?.trim().toLowerCase() ?? '';
    return raw.isEmpty || raw == 'deteksi spada';
  }

  static String _cleanScheduleLabel(String? raw) {
    if (raw == null) return '';
    return AcademicCalendarAggregator.cleanAgendaLabel(raw);
  }

  /// Menentukan apakah jadwal mingguan berulang untuk [course] masih relevan
  /// pada tanggal [dayYmd] dibandingkan daftar sesi resmi SPADA mata kuliah.
  static bool shouldEvaluateScheduleForDay(
    SiteCourse course,
    AttendanceSchedule sched,
    String dayYmd,
    List<AttendanceSession>? courseSessions,
  ) {
    if (courseSessions == null || courseSessions.isEmpty) return true;
    final hasSessionOnDay = courseSessions.any((s) {
      final sdt = DateTime.fromMillisecondsSinceEpoch(s.startAt);
      return _formatYmd(sdt) == dayYmd;
    });
    if (hasSessionOnDay) return false;
    if (_isAutoDetectedSchedule(sched) && courseSessions.length >= 2) {
      return false;
    }
    return true;
  }

  /// Menghitung jeda bangun terpendek hingga pemicu deadline/presensi berikutnya.
  ///
  /// Saat tidak ada event dekat, Watchdog tidur hingga [maxDelay] agar hemat
  /// baterai, lalu bangun tepat saat mendekati H-5 jam / tutup / jam presensi.
  Future<Duration> nextWakeDelay(
    SiteProfile site, {
    Duration minDelay = AppConstants.academicReminderCheckInterval,
    Duration maxDelay = AppConstants.academicReminderMaxIdleInterval,
  }) async {
    final nowMs = _clock();
    final minMs = minDelay.inMilliseconds;
    final maxMs = maxDelay.inMilliseconds;
    final leadMs = AppConstants.deadlineLeadNoticeDuration.inMilliseconds;

    int? earliestMs;
    void consider(int ts) {
      if (ts <= nowMs) return;
      if (earliestMs == null || ts < earliestMs!) {
        earliestMs = ts;
      }
    }

    final tasks = await _repo.getTasksNeedingDeadlineCheck(site.id);
    for (final t in tasks) {
      final item = t.item;
      final dueAt = item.dueAt;
      if (dueAt == null || item.isCompleted) continue;

      final trigger5h = dueAt - leadMs;
      if (item.reminded5hAt == null && nowMs < dueAt) {
        if (trigger5h <= nowMs) return minDelay;
        consider(trigger5h);
      }
      if (item.remindedClosedAt == null) {
        if (dueAt <= nowMs) return minDelay;
        consider(dueAt);
      }
    }

    final sessions = await _repo.getMonitorableAttendanceSessions(site.id);
    final recordedTodayCourses = <String>{};
    final sessionsByCourse = <String, List<AttendanceSession>>{};
    final nowDt = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final todayYmd = _formatYmd(nowDt);

    for (final entry in sessions) {
      final s = entry.session;
      sessionsByCourse
          .putIfAbsent(entry.course.id, () => <AttendanceSession>[])
          .add(s);
      if (s.isRecordedPresent) {
        final sdt = DateTime.fromMillisecondsSinceEpoch(s.startAt);
        if (_formatYmd(sdt) == todayYmd) {
          recordedTodayCourses.add(entry.course.id);
        }
        continue;
      }
      final attLeadMs = entry.course.attendanceLeadMinutes * 60000;
      if (attLeadMs > 0 && s.remindedLeadAt == null && nowMs < s.startAt) {
        final leadAt = s.startAt - attLeadMs;
        if (leadAt <= nowMs) return minDelay;
        consider(leadAt);
      }
      if (s.remindedOpenAt == null && nowMs <= s.endAt) {
        if (s.canSubmitNow || s.isOpenAt(nowMs)) return minDelay;
        consider(s.startAt);
      }
    }

    final schedules = await _repo.getAllEnabledSchedulesForSite(site.id);
    final baseDay = DateTime(nowDt.year, nowDt.month, nowDt.day);
    for (final entry in schedules) {
      final sched = entry.schedule;
      for (var dayOffset = 0; dayOffset <= 7; dayOffset++) {
        final day = baseDay.add(Duration(days: dayOffset));
        if (day.weekday != sched.weekday) continue;
        final dayYmd = _formatYmd(day);
        if (dayOffset == 0 && recordedTodayCourses.contains(entry.course.id)) {
          continue;
        }
        if (!shouldEvaluateScheduleForDay(
          entry.course,
          sched,
          dayYmd,
          sessionsByCourse[entry.course.id],
        )) {
          continue;
        }
        final openDt = DateTime(
          day.year,
          day.month,
          day.day,
          sched.startMinute ~/ 60,
          sched.startMinute % 60,
        );
        final openMs = openDt.millisecondsSinceEpoch;
        if (sched.leadMinutes > 0 && sched.lastNotifiedDate != dayYmd) {
          final leadAt = openMs - sched.leadMinutes * 60000;
          if (leadAt > nowMs) consider(leadAt);
        }
        if (sched.lastOpenNotifiedDate != dayYmd && openMs > nowMs) {
          consider(openMs);
        }
      }
    }

    if (earliestMs == null) return maxDelay;
    var waitMs = earliestMs! - nowMs;
    if (waitMs > minMs && waitMs + 2000 <= maxMs) {
      waitMs += 2000;
    }
    return Duration(milliseconds: waitMs.clamp(minMs, maxMs));
  }

  /// Menjadwalkan atau membatalkan alarm cadangan OS (`AlarmManager`) untuk
  /// tugas belum dikumpulkan, sesi presensi SPADA, dan jadwal presensi mingguan.
  /// Dengan ini, pengingat H-5 jam dan jam presensi tetap bunyi tepat waktu
  /// meski aplikasi/engine dalam mode tidur tanpa WakeLock 24 jam.
  Future<void> syncBackupDeadlineAlarms(SiteProfile site) async {
    final nowMs = _clock();
    try {
      await _inbox?.purgeExpired(site.id, nowMs);
      await _inbox?.reconcileDueBackupAlarms(site.id, nowMs);
    } catch (_) {}
    final cfg = await _safeReadSoundConfig();
    final horizonMs = nowMs + const Duration(days: 7).inMilliseconds;
    final expectedAlarmIds = <int>{};
    final allTasks = await _repo.getAllTasksForSite(site.id);
    for (final entry in allTasks) {
      final id5h = deadline5hId(entry.item.id);
      final idClosed = deadlineClosedId(entry.item.id);
      final dueAt = entry.item.dueAt;

      if (!entry.course.isCurrentSemester ||
          !entry.course.monitorEnabled ||
          entry.item.isCompleted ||
          dueAt == null) {
        await _cancel(id5h);
        await _cancel(idClosed);
        continue;
      }

      final sound5h = cfg != null
          ? cfg.resolveDeadlineSoonSound(entry.course.deadlineSound)
          : (entry.course.deadlineSound ?? NotificationChannels.soundUrgent);
      final soundClosed = cfg != null
          ? cfg.resolveDeadlineClosedSound(entry.course.deadlineSound)
          : (entry.course.deadlineSound ?? NotificationChannels.soundUrgent);
      final trigger5h =
          dueAt - AppConstants.deadlineLeadNoticeDuration.inMilliseconds;
      if (entry.item.reminded5hAt == null &&
          trigger5h > nowMs + 5000 &&
          trigger5h <= horizonMs) {
        expectedAlarmIds.add(id5h);
        final l10n = AppStrings.current;
        await _schedule(
          id: id5h,
          triggerAtMs: trigger5h,
          kind: 'deadline',
          soundResourceName: sound5h,
          title: '${l10n.notifDeadlineSoonTitle} · ${entry.course.fullname}',
          body: l10n.notifDeadlinePendingCount(
            entry.item.title,
            entry.pendingCountInCourse,
          ),
          siteId: site.id,
          targetUrl: entry.item.itemUrl ?? entry.course.viewUrl,
          courseId: entry.course.id,
          courseName: AcademicCalendarAggregator.cleanCourseTitle(
            entry.course.fullname,
          ),
        );
      } else {
        await _cancel(id5h);
      }

      if (entry.item.remindedClosedAt == null &&
          dueAt > nowMs + 5000 &&
          dueAt <= horizonMs) {
        expectedAlarmIds.add(idClosed);
        final l10n = AppStrings.current;
        await _schedule(
          id: idClosed,
          triggerAtMs: dueAt,
          kind: 'deadline',
          soundResourceName: soundClosed,
          title: '${l10n.notifDeadlineClosedTitle} · ${entry.course.fullname}',
          body: l10n.notifDeadlineExpiredBody(entry.item.title),
          siteId: site.id,
          targetUrl: entry.item.itemUrl ?? entry.course.viewUrl,
          courseId: entry.course.id,
          courseName: AcademicCalendarAggregator.cleanCourseTitle(
            entry.course.fullname,
          ),
        );
      } else {
        await _cancel(idClosed);
      }
    }

    // Alarm OS untuk sesi presensi resmi SPADA.
    final nowDt = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final todayYmd = _formatYmd(nowDt);
    final sessions = await _repo.getMonitorableAttendanceSessions(site.id);
    final recordedTodayCourses = <String>{};
    final sessionsByCourse = <String, List<AttendanceSession>>{};

    for (final entry in sessions) {
      final course = entry.course;
      final s = entry.session;
      sessionsByCourse
          .putIfAbsent(course.id, () => <AttendanceSession>[])
          .add(s);
      final idLead = attendanceSessionLeadId(s.id);
      final idOpen = attendanceSessionOpenId(s.id);

      if (s.isRecordedPresent) {
        final sdt = DateTime.fromMillisecondsSinceEpoch(s.startAt);
        if (_formatYmd(sdt) == todayYmd) recordedTodayCourses.add(course.id);
        await _cancel(idLead);
        await _cancel(idOpen);
        continue;
      }

      if (!course.isCurrentSemester ||
          !course.monitorEnabled ||
          s.startAt > horizonMs) {
        await _cancel(idLead);
        await _cancel(idOpen);
        continue;
      }

      final sound = cfg != null
          ? cfg.resolveAttendanceSound(course.attendanceSound)
          : (course.attendanceSound ?? NotificationChannels.soundUrgent);
      final target = s.submitUrl ?? course.attendanceUrl ?? course.viewUrl;
      final cleanCourse = AcademicCalendarAggregator.cleanCourseTitle(
        course.fullname,
      );
      final leadMs = course.attendanceLeadMinutes * 60000;
      final triggerLead = s.startAt - leadMs;

      if (leadMs > 0 &&
          s.remindedLeadAt == null &&
          triggerLead > nowMs + 5000) {
        expectedAlarmIds.add(idLead);
        await _schedule(
          id: idLead,
          triggerAtMs: triggerLead,
          kind: 'attendance',
          soundResourceName: sound,
          title: 'Presensi Segera Buka · ${course.fullname}',
          body:
              '${s.description} dibuka dalam ~${course.attendanceLeadMinutes} menit.',
          siteId: site.id,
          targetUrl: target,
          courseId: course.id,
          courseName: cleanCourse,
        );
      } else {
        await _cancel(idLead);
      }

      if (s.remindedOpenAt == null && s.startAt > nowMs + 5000) {
        expectedAlarmIds.add(idOpen);
        final timeRange =
            '${_formatClock(s.startAt)} - ${_formatClock(s.endAt)}';
        final l10n = AppStrings.current;
        await _schedule(
          id: idOpen,
          triggerAtMs: s.startAt,
          kind: 'attendance',
          soundResourceName: sound,
          title: '${l10n.notifAttendanceOpenTitle} · ${course.fullname}',
          body: l10n.notifAttendanceOpenBody(s.description, timeRange),
          siteId: site.id,
          targetUrl: target,
          courseId: course.id,
          courseName: cleanCourse,
        );
      } else {
        await _cancel(idOpen);
      }
    }

    // Alarm OS untuk jadwal presensi mingguan independen 7 hari ke depan.
    final schedules = await _repo.getAllEnabledSchedulesForSite(site.id);
    final baseDay = DateTime(nowDt.year, nowDt.month, nowDt.day);
    for (final entry in schedules) {
      final course = entry.course;
      final sched = entry.schedule;
      final sound = cfg != null
          ? cfg.resolveAttendanceSound(course.attendanceSound)
          : (course.attendanceSound ?? NotificationChannels.soundUrgent);
      final target = course.attendanceUrl ?? course.viewUrl;
      final cleanCourse = AcademicCalendarAggregator.cleanCourseTitle(
        course.fullname,
      );
      final cleanLabel = _cleanScheduleLabel(sched.label);

      for (var dayOffset = 0; dayOffset <= 7; dayOffset++) {
        final day = baseDay.add(Duration(days: dayOffset));
        if (day.weekday != sched.weekday) continue;
        final dayYmd = _formatYmd(day);
        final idLead = attendanceScheduleLeadId(sched.id, dayYmd);
        final idOpen = attendanceScheduleOpenId(sched.id, dayYmd);

        if ((dayOffset == 0 && recordedTodayCourses.contains(course.id)) ||
            !shouldEvaluateScheduleForDay(
              course,
              sched,
              dayYmd,
              sessionsByCourse[course.id],
            )) {
          await _cancel(idLead);
          await _cancel(idOpen);
          continue;
        }

        final openDt = DateTime(
          day.year,
          day.month,
          day.day,
          sched.startMinute ~/ 60,
          sched.startMinute % 60,
        );
        final openMs = openDt.millisecondsSinceEpoch;
        final leadMs = openMs - sched.leadMinutes * 60000;

        if (sched.leadMinutes > 0 &&
            sched.lastNotifiedDate != dayYmd &&
            leadMs > nowMs + 5000) {
          expectedAlarmIds.add(idLead);
          final l10n = AppStrings.current;
          await _schedule(
            id: idLead,
            triggerAtMs: leadMs,
            kind: 'attendance',
            soundResourceName: sound,
            title: l10n.notifScheduleSoonTitle(
              course.fullname,
              sched.leadMinutes,
            ),
            body: l10n.notifScheduleSoonBody(
              sched.weekdayName,
              sched.timeRangeLabel,
              cleanLabel,
            ),
            siteId: site.id,
            targetUrl: target,
            courseId: course.id,
            courseName: cleanCourse,
          );
        } else {
          await _cancel(idLead);
        }

        if (sched.lastOpenNotifiedDate != dayYmd && openMs > nowMs + 5000) {
          expectedAlarmIds.add(idOpen);
          final l10n = AppStrings.current;
          await _schedule(
            id: idOpen,
            triggerAtMs: openMs,
            kind: 'attendance',
            soundResourceName: sound,
            title: '${l10n.notifAttendanceClassTimePrefix} ${course.fullname}',
            body: l10n.notifScheduleNowBody(sched.timeRangeLabel),
            siteId: site.id,
            targetUrl: target,
            courseId: course.id,
            courseName: cleanCourse,
          );
        } else {
          await _cancel(idOpen);
        }
      }
    }

    // Batalkan alarm yatim (mis. sesi 18 Des dihapus dosen atau matkul selesai).
    try {
      final staleIds = await _inbox?.deletePendingBackupAlarmsExcept(
        site.id,
        expectedAlarmIds,
      );
      if (staleIds != null) {
        for (final staleId in staleIds) {
          await _cancel(staleId);
        }
      }
    } catch (_) {}
  }

  Future<int> _evaluateTaskDeadlines(
    SiteProfile site,
    int nowMs, {
    AppSecurityConfig? soundConfig,
  }) async {
    final tasks = await _repo.getTasksNeedingDeadlineCheck(site.id);
    final leadMs = AppConstants.deadlineLeadNoticeDuration.inMilliseconds;
    var count = 0;

    for (final t in tasks) {
      final item = t.item;
      final course = t.course;
      final dueAt = item.dueAt;
      if (dueAt == null || item.isCompleted) continue;

      final deadlineSoonSound = soundConfig != null
          ? soundConfig.resolveDeadlineSoonSound(course.deadlineSound)
          : (course.deadlineSound ?? NotificationChannels.soundUrgent);
      final deadlineClosedSound = soundConfig != null
          ? soundConfig.resolveDeadlineClosedSound(course.deadlineSound)
          : (course.deadlineSound ?? NotificationChannels.soundUrgent);
      if (nowMs >= dueAt - leadMs &&
          nowMs < dueAt &&
          item.reminded5hAt == null) {
        final nid = deadline5hId(item.id);
        await _cancel(nid);
        final remMs = dueAt - nowMs;
        final l10n = AppStrings.current;
        final hours = remMs ~/ 3600000;
        final mins = (remMs % 3600000) ~/ 60000;
        final remLabel =
            hours > 0 ? '${hours}${l10n.isEn ? 'h' : 'j'} ${mins}m' : '${mins}m';
        await _notify(
          id: nid,
          kind: 'deadline',
          soundResourceName: deadlineSoonSound,
          title: '${l10n.notifDeadlineSoonTitle} · ${course.fullname}',
          body: l10n.notifDeadlineUrgentRem(
            item.title,
            remLabel,
            t.pendingCountInCourse,
          ),
          siteId: site.id,
          targetUrl: item.itemUrl ?? course.viewUrl,
          courseId: course.id,
          courseName: AcademicCalendarAggregator.cleanCourseTitle(
            course.fullname,
          ),
        );
        await _repo.markTask5hReminded(item.id, nowMs);
        await _log(
          site.id,
          l10n.evalLog5hSent(course.fullname, item.title),
        );
        count++;
      } else if (nowMs >= dueAt && item.remindedClosedAt == null) {
        final nid = deadlineClosedId(item.id);
        await _cancel(nid);
        final recentlyClosed =
            (nowMs - dueAt) <= const Duration(hours: 6).inMilliseconds;
        if (recentlyClosed || item.firstSeenAt < dueAt) {
          final l10n = AppStrings.current;
          await _notify(
            id: nid,
            kind: 'deadline',
            soundResourceName: deadlineClosedSound,
            title: '${l10n.notifDeadlineClosedTitle} · ${course.fullname}',
            body: l10n.notifDeadlineExpiredBody(item.title),
            siteId: site.id,
            targetUrl: item.itemUrl ?? course.viewUrl,
            courseId: course.id,
            courseName: AcademicCalendarAggregator.cleanCourseTitle(
              course.fullname,
            ),
          );
          await _log(
            site.id,
            l10n.evalLogClosedSent(course.fullname, item.title),
          );
          count++;
        }
        await _repo.markTaskClosedReminded(item.id, nowMs);
      }
    }
    return count;
  }

  Future<int> _evaluateAttendanceSessions(
    SiteProfile site,
    int nowMs, {
    AppSecurityConfig? soundConfig,
  }) async {
    final sessions = await _repo.getMonitorableAttendanceSessions(site.id);
    var count = 0;

    for (final entry in sessions) {
      final course = entry.course;
      final s = entry.session;
      if (s.isRecordedPresent) continue;

      final sound = soundConfig != null
          ? soundConfig.resolveAttendanceSound(course.attendanceSound)
          : (course.attendanceSound ?? NotificationChannels.soundUrgent);
      final leadMs = course.attendanceLeadMinutes * 60000;
      final target = s.submitUrl ?? course.attendanceUrl ?? course.viewUrl;

      if (leadMs > 0 &&
          nowMs >= s.startAt - leadMs &&
          nowMs < s.startAt &&
          s.remindedLeadAt == null) {
        final minsLeft = ((s.startAt - nowMs) / 60000).ceil();
        final l10n = AppStrings.current;
        await _notify(
          id: attendanceSessionLeadId(s.id),
          kind: 'attendance',
          soundResourceName: sound,
          title: '${l10n.notifAttendanceSoonTitle} · ${course.fullname}',
          body: l10n.notifAttendanceSoonBody(s.description, minsLeft),
          siteId: site.id,
          targetUrl: target,
          courseId: course.id,
          courseName: AcademicCalendarAggregator.cleanCourseTitle(
            course.fullname,
          ),
        );
        await _repo.markAttendanceSessionLeadReminded(s.id, nowMs);
        await _log(
          site.id,
          l10n.evalLogAttLead(course.fullname, minsLeft),
        );
        count++;
      }

      if ((s.canSubmitNow || s.isOpenAt(nowMs)) && s.remindedOpenAt == null) {
        final timeRange =
            '${_formatClock(s.startAt)} - ${_formatClock(s.endAt)}';
        final l10n = AppStrings.current;
        await _notify(
          id: attendanceSessionOpenId(s.id),
          kind: 'attendance',
          soundResourceName: sound,
          title: '${l10n.notifAttendanceOpenTitle} · ${course.fullname}',
          body: l10n.notifAttendanceOpenBody(s.description, timeRange),
          siteId: site.id,
          targetUrl: target,
          courseId: course.id,
          courseName: AcademicCalendarAggregator.cleanCourseTitle(
            course.fullname,
          ),
        );
        await _repo.markAttendanceSessionOpenReminded(s.id, nowMs);
        await _log(
          site.id,
          'Presensi terbuka dikirim: ${course.fullname} ($timeRange).',
        );
        count++;
      }
    }
    return count;
  }

  Future<int> _evaluateAttendanceSchedules(
    SiteProfile site,
    int nowMs, {
    AppSecurityConfig? soundConfig,
  }) async {
    final schedules = await _repo.getAllEnabledSchedulesForSite(site.id);
    if (schedules.isEmpty) return 0;

    final nowDt = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final todayYmd = _formatYmd(nowDt);
    final weekday = nowDt.weekday;
    final nowMin = nowDt.hour * 60 + nowDt.minute;

    // Jika sesi SPADA hari ini untuk matkul terkait sudah berstatus Present,
    // jangan ganggu pengguna lagi.
    final spadaSessions = await _repo.getMonitorableAttendanceSessions(site.id);
    final recordedTodayCourses = <String>{};
    final sessionsByCourse = <String, List<AttendanceSession>>{};
    for (final entry in spadaSessions) {
      sessionsByCourse
          .putIfAbsent(entry.course.id, () => <AttendanceSession>[])
          .add(entry.session);
      if (!entry.session.isRecordedPresent) continue;
      final sdt = DateTime.fromMillisecondsSinceEpoch(entry.session.startAt);
      if (_formatYmd(sdt) == todayYmd) {
        recordedTodayCourses.add(entry.course.id);
      }
    }

    var count = 0;
    for (final entry in schedules) {
      final course = entry.course;
      final sched = entry.schedule;
      if (sched.weekday != weekday ||
          recordedTodayCourses.contains(course.id) ||
          !shouldEvaluateScheduleForDay(
            course,
            sched,
            todayYmd,
            sessionsByCourse[course.id],
          )) {
        continue;
      }

      final sound = soundConfig != null
          ? soundConfig.resolveAttendanceSound(course.attendanceSound)
          : (course.attendanceSound ?? NotificationChannels.soundUrgent);
      final target = course.attendanceUrl ?? course.viewUrl;
      final cleanCourse = AcademicCalendarAggregator.cleanCourseTitle(
        course.fullname,
      );
      final cleanLabel = _cleanScheduleLabel(sched.label);
      final lead = sched.leadMinutes;

      if (lead > 0 &&
          nowMin >= sched.startMinute - lead &&
          nowMin < sched.startMinute &&
          sched.lastNotifiedDate != todayYmd) {
        final minsLeft = sched.startMinute - nowMin;
        final l10n = AppStrings.current;
        await _notify(
          id: attendanceScheduleLeadId(sched.id, todayYmd),
          kind: 'attendance',
          soundResourceName: sound,
          title: l10n.notifScheduleSoonTitle(course.fullname, minsLeft),
          body: l10n.notifScheduleSoonBody(
            sched.weekdayName,
            sched.timeRangeLabel,
            cleanLabel,
          ),
          siteId: site.id,
          targetUrl: target,
          courseId: course.id,
          courseName: cleanCourse,
        );
        await _repo.markScheduleLeadNotified(sched.id, todayYmd);
        count++;
      }

      if (nowMin >= sched.startMinute &&
          nowMin <= sched.endMinute &&
          sched.lastOpenNotifiedDate != todayYmd) {
        final l10n = AppStrings.current;
        await _notify(
          id: attendanceScheduleOpenId(sched.id, todayYmd),
          kind: 'attendance',
          soundResourceName: sound,
          title: '${l10n.notifAttendanceClassTimePrefix} ${course.fullname}',
          body: l10n.notifScheduleNowBody(sched.timeRangeLabel),
          siteId: site.id,
          targetUrl: target,
          courseId: course.id,
          courseName: cleanCourse,
        );
        await _repo.markScheduleOpenNotified(sched.id, todayYmd);
        count++;
      }
    }
    return count;
  }

  Future<void> _notify({
    required int id,
    required String kind,
    required String soundResourceName,
    required String title,
    required String body,
    required String siteId,
    String? targetUrl,
    String? courseId,
    String? courseName,
  }) async {
    await _recordReminderToInbox(
      id: id,
      kind: kind,
      title: title,
      body: body,
      siteId: siteId,
      targetUrl: targetUrl,
      courseId: courseId,
      courseName: courseName,
    );
    if (_onNotify != null) {
      await _onNotify(
        id: id,
        kind: kind,
        soundResourceName: soundResourceName,
        title: title,
        body: body,
        siteId: siteId,
        targetUrl: targetUrl,
      );
      return;
    }
    try {
      await _notif.showAcademicNotification(
        id: id,
        kind: kind,
        soundResourceName: soundResourceName,
        title: title,
        body: body,
        siteId: siteId,
        targetUrl: targetUrl,
      );
    } catch (_) {
      // Kegagalan plugin notifikasi OS tidak boleh menggagalkan sinkronisasi data.
    }
  }

  Future<void> _recordReminderToInbox({
    required int id,
    required String kind,
    required String title,
    required String body,
    required String siteId,
    String? targetUrl,
    String? courseId,
    String? courseName,
  }) async {
    final inbox = _inbox;
    if (inbox == null) return;
    try {
      final nowMs = _clock();
      final extId = 'eval:$siteId:$id';
      final cmid = SpadaParser.extractCmidFromUrl(targetUrl);
      final cleanTitle = NotificationInboxItem.cleanReminderText(title);
      final cleanBody = NotificationInboxItem.cleanReminderText(body);
      await inbox.insertIfNew(
        NotificationInboxItem(
          id: NotificationInboxItem.makeId(siteId, extId),
          siteId: siteId,
          origin: NotificationOrigin.appReminder,
          category: kind == 'attendance'
              ? NotificationCategory.attendance
              : NotificationCategory.task,
          externalId: extId,
          cmid: cmid,
          courseId: courseId,
          courseName: courseName,
          title: cleanTitle,
          body: NotificationInboxItem.capBodyText(cleanBody),
          targetUrl: targetUrl,
          isRead: false,
          createdAt: nowMs,
          receivedAt: nowMs,
          expiresAt: NotificationInboxItem.computeOneMonthExpiryMs(nowMs),
        ),
      );
    } catch (_) {}
  }

  Future<void> _schedule({
    required int id,
    required int triggerAtMs,
    required String kind,
    required String soundResourceName,
    required String title,
    required String body,
    required String siteId,
    String? targetUrl,
    String? courseId,
    String? courseName,
  }) async {
    try {
      await _inbox?.upsertPendingBackupAlarm(
        alarmId: id,
        siteId: siteId,
        category: kind == 'attendance'
            ? NotificationCategory.attendance
            : NotificationCategory.task,
        courseId: courseId,
        courseName: courseName,
        title: NotificationInboxItem.cleanReminderText(title),
        body: NotificationInboxItem.capBodyText(
          NotificationInboxItem.cleanReminderText(body),
        ),
        targetUrl: targetUrl,
        triggerAtMs: triggerAtMs,
      );
    } catch (_) {}
    if (_onSchedule != null) {
      await _onSchedule(
        id: id,
        triggerAtMs: triggerAtMs,
        kind: kind,
        soundResourceName: soundResourceName,
        title: title,
        body: body,
        siteId: siteId,
        targetUrl: targetUrl,
      );
      return;
    }
    try {
      await _notif.scheduleAcademicReminder(
        id: id,
        triggerAtMs: triggerAtMs,
        kind: kind,
        soundResourceName: soundResourceName,
        title: title,
        body: body,
        siteId: siteId,
        targetUrl: targetUrl,
      );
    } catch (_) {
      // Abaikan pada platform/test tanpa dukungan AlarmManager.
    }
  }

  Future<void> _cancel(int id) async {
    try {
      await _inbox?.removePendingBackupAlarm(id);
    } catch (_) {}
    if (_onCancel != null) {
      await _onCancel(id);
      return;
    }
    await _notif.cancelNotification(id);
  }

  Future<void> _log(String siteId, String msg) async {
    try {
      await _sessionLogs?.add(
        siteId: siteId,
        type: SessionEventType.notifDispatched,
        message: msg,
      );
    } catch (_) {}
  }

  static String _formatYmd(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-'
      '${dt.month.toString().padLeft(2, '0')}-'
      '${dt.day.toString().padLeft(2, '0')}';

  static String _formatClock(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }
}
