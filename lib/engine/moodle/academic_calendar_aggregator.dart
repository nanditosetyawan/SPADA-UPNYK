import 'package:flutter/foundation.dart';

import '../../data/models/site_course.dart';
import '../../data/models/spada_calendar_event.dart';
import '../../data/repositories/academic_repository.dart';

/// Jenis entri agenda harian dalam tampilan kalender akademik.
enum CalendarAgendaKind {
  attendanceSession,
  recurringSchedule,
  deadlineTask,
  calendarEvent,
}

/// Satu entri agenda tergabung untuk tanggal tertentu di Kalender Akademik.
@immutable
class CalendarAgendaEntry {
  const CalendarAgendaEntry({
    required this.id,
    required this.kind,
    required this.title,
    required this.courseName,
    required this.sortMinute,
    required this.timeLabel,
    this.statusLabel,
    this.isCompleted = false,
    this.isUrgent = false,
    this.isOpenNow = false,
    this.targetUrl,
    this.course,
    this.taskWithCourse,
    this.attendanceSession,
    this.schedule,
    this.remoteEvent,
  });

  final String id;
  final CalendarAgendaKind kind;
  final String title;
  final String courseName;
  final int sortMinute;
  final String timeLabel;
  final String? statusLabel;
  final bool isCompleted;
  final bool isUrgent;
  final bool isOpenNow;
  final String? targetUrl;
  final SiteCourse? course;
  final CourseTaskWithCourse? taskWithCourse;
  final AttendanceSessionWithCourse? attendanceSession;
  final AttendanceScheduleWithCourse? schedule;
  final SpadaCalendarEvent? remoteEvent;
}

/// Ringkasan satu hari pada grid kalender bulanan (dot indikator + agenda).
@immutable
class CalendarDaySummary {
  const CalendarDaySummary({
    required this.dayNumber,
    required this.hasClassOrAttendance,
    required this.hasPendingDeadline,
    required this.hasCompletedActivity,
    required this.entries,
  });

  final int dayNumber;
  final bool hasClassOrAttendance;
  final bool hasPendingDeadline;
  final bool hasCompletedActivity;
  final List<CalendarAgendaEntry> entries;
}

/// Penggabung murni seluruh sumber kalender akademik (jadwal presensi mingguan,
/// sesi presensi SPADA, tugas/kuis lokal, dan acara kalender bulanan SPADA)
/// dengan deduplikasi ketat per hari & `cmid`.
class AcademicCalendarAggregator {
  AcademicCalendarAggregator._();

  static const List<String> _monthNames = <String>[
    'Januari',
    'Februari',
    'Maret',
    'April',
    'Mei',
    'Juni',
    'Juli',
    'Agustus',
    'September',
    'Oktober',
    'November',
    'Desember',
  ];

  static const List<String> _weekdayNames = <String>[
    'Senin',
    'Selasa',
    'Rabu',
    'Kamis',
    'Jumat',
    'Sabtu',
    'Minggu',
  ];

  static String formatMonthYear(int year, int month) {
    final safeMonth = month.clamp(1, 12);
    return '${_monthNames[safeMonth - 1]} $year';
  }

  static String formatFullDay(DateTime date) {
    final wd = _weekdayNames[(date.weekday - 1).clamp(0, 6)];
    final mo = _monthNames[(date.month - 1).clamp(0, 11)];
    return '$wd, ${date.day} $mo ${date.year}';
  }

  static String cleanCourseTitle(String raw) => raw
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll(RegExp(r'\s*\(\s*\d{4,6}\s*\)\s*$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Membersihkan label internal lama seperti `(Deteksi SPADA)` agar teks agenda
  /// kalender tetap bersih dan natural.
  static String cleanAgendaLabel(String raw) => raw
      .replaceAll(
        RegExp(r'\s*\(\s*deteksi\s+spada\s*\)\s*', caseSensitive: false),
        ' ',
      )
      .replaceAll(
        RegExp(r'\bdeteksi\s+spada\b', caseSensitive: false),
        '',
      )
      .replaceAll(RegExp(r'\s*\(\s*\)\s*'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Map<int, CalendarDaySummary> buildMonthMap({
    required int year,
    required int month,
    required List<CourseTaskWithCourse> tasks,
    required List<AttendanceScheduleWithCourse> schedules,
    required List<AttendanceSessionWithCourse> attendanceSessions,
    required List<SpadaCalendarEvent> spadaEvents,
    required int nowMs,
  }) {
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final entriesByDay = <int, List<CalendarAgendaEntry>>{
      for (var d = 1; d <= daysInMonth; d++) d: <CalendarAgendaEntry>[],
    };
    final hasClassByDay = <int, bool>{};
    final hasPendingByDay = <int, bool>{};
    final hasDoneByDay = <int, bool>{};

    // Indeks untuk mencegah duplikasi lintas sumber pada hari yang sama.
    final sessionMinutesByDayAndCourse = <String, List<int>>{};
    final sessionTimestamps = <String>{};
    final sessionCountByCourse = <String, int>{};
    final seenTaskCmidsByDay = <int, Set<String>>{};
    final seenTaskTitlesByDay = <int, Set<String>>{};
    final taskCompletedByCmid = <String, bool>{};

    for (final t in tasks) {
      if (t.item.remoteCmid.isNotEmpty) {
        taskCompletedByCmid[t.item.remoteCmid] = t.item.isCompleted;
      }
    }

    // 1. Sesi presensi resmi SPADA. Hitung total sesi per matkul di seluruh
    //    bulan lebih dulu agar bulan setelah kelas selesai tidak dimunculkan lagi
    //    sebagai jadwal mingguan berulang di Kalender.
    for (final sEntry in attendanceSessions) {
      if (!sEntry.course.isCurrentSemester) continue;
      sessionCountByCourse[sEntry.course.id] =
          (sessionCountByCourse[sEntry.course.id] ?? 0) + 1;
      final s = sEntry.session;
      final dt = DateTime.fromMillisecondsSinceEpoch(s.startAt);
      if (dt.year != year || dt.month != month) continue;

      final day = dt.day;
      final minuteOfDay = dt.hour * 60 + dt.minute;
      final endDt = DateTime.fromMillisecondsSinceEpoch(s.endAt);
      final timeLabel =
          '${_hhmm(dt.hour, dt.minute)} - ${_hhmm(endDt.hour, endDt.minute)}';
      final isPresent = s.isCountedAsPresent || s.isRecordedPresent;
      final isOpen = s.canSubmitNow || s.isOpenAt(nowMs);

      hasClassByDay[day] = true;
      if (isPresent) hasDoneByDay[day] = true;

      sessionMinutesByDayAndCourse
          .putIfAbsent('$day:${sEntry.course.id}', () => <int>[])
          .add(minuteOfDay);
      sessionTimestamps
          .add('$day:${sEntry.course.remoteCourseId}:${s.startAt}');

      final cleanedDesc = cleanAgendaLabel(s.description);
      entriesByDay[day]!.add(
        CalendarAgendaEntry(
          id: 'att_sess_${s.id}',
          kind: CalendarAgendaKind.attendanceSession,
          title: cleanedDesc.isNotEmpty ? cleanedDesc : 'Sesi Presensi',
          courseName: cleanCourseTitle(sEntry.course.fullname),
          sortMinute: minuteOfDay,
          timeLabel: timeLabel,
          statusLabel: isPresent
              ? (s.statusText ?? 'Hadir')
              : (isOpen ? 'Presensi dibuka' : null),
          isCompleted: isPresent,
          isOpenNow: isOpen,
          targetUrl:
              s.submitUrl ?? sEntry.course.attendanceUrl ?? sEntry.course.viewUrl,
          course: sEntry.course,
          attendanceSession: sEntry,
        ),
      );
    }

    // 2. Jadwal presensi mingguan berulang: hanya dipakai di Kalender bila
    //    matkul BELUM memiliki sesi presensi resmi SPADA sama sekali.
    //    Begitu SPADA menyediakan sesi presensi, Kalender 100% mengikuti
    //    tanggal sesi SPADA (tanggal setelah presensi berakhir tampil kosong),
    //    sedangkan tab Presensi -> Jadwal Pengingat tetap tampil utuh sepanjang
    //    semester aktif.
    for (final schedEntry in schedules) {
      if (!schedEntry.course.isCurrentSemester) continue;
      final sched = schedEntry.schedule;
      if (!sched.isEnabled) continue;

      final courseSessionsCount = sessionCountByCourse[schedEntry.course.id] ?? 0;
      if (courseSessionsCount >= 1) {
        continue;
      }

      for (var day = 1; day <= daysInMonth; day++) {
        final date = DateTime(year, month, day);
        if (date.weekday != sched.weekday) continue;

        final existingMins =
            sessionMinutesByDayAndCourse['$day:${schedEntry.course.id}'];
        final collidesWithSession = existingMins != null &&
            existingMins.any((m) => (m - sched.startMinute).abs() <= 90);
        if (collidesWithSession) continue;

        hasClassByDay[day] = true;
        final customLabel = cleanAgendaLabel(sched.label ?? '');
        final title =
            customLabel.isNotEmpty ? customLabel : 'Jadwal Kuliah';

        entriesByDay[day]!.add(
          CalendarAgendaEntry(
            id: 'sched_${sched.id}_$day',
            kind: CalendarAgendaKind.recurringSchedule,
            title: title,
            courseName: cleanCourseTitle(schedEntry.course.fullname),
            sortMinute: sched.startMinute,
            timeLabel: sched.timeRangeLabel,
            statusLabel: null,
            targetUrl: schedEntry.course.attendanceUrl ?? schedEntry.course.viewUrl,
            course: schedEntry.course,
            schedule: schedEntry,
          ),
        );
      }
    }

    // 3. Tugas & kuis lokal dari SQLite.
    for (final taskEntry in tasks) {
      if (!taskEntry.course.isCurrentSemester) continue;
      final item = taskEntry.item;
      final dueAt = item.dueAt;
      if (dueAt == null) continue;
      final dt = DateTime.fromMillisecondsSinceEpoch(dueAt);
      if (dt.year != year || dt.month != month) continue;

      final day = dt.day;
      if (item.remoteCmid.isNotEmpty) {
        seenTaskCmidsByDay.putIfAbsent(day, () => <String>{}).add(item.remoteCmid);
      }
      final titleKey =
          '${taskEntry.course.remoteCourseId}:${cleanCourseTitle(item.title).toLowerCase()}';
      seenTaskTitlesByDay.putIfAbsent(day, () => <String>{}).add(titleKey);
      if (item.isCompleted) {
        hasDoneByDay[day] = true;
      } else {
        hasPendingByDay[day] = true;
      }

      final cleanedTaskTitle = cleanAgendaLabel(item.title);
      entriesByDay[day]!.add(
        CalendarAgendaEntry(
          id: 'task_${item.id}',
          kind: CalendarAgendaKind.deadlineTask,
          title:
              cleanedTaskTitle.isNotEmpty ? cleanedTaskTitle : item.title.trim(),
          courseName: cleanCourseTitle(taskEntry.course.fullname),
          sortMinute: dt.hour * 60 + dt.minute,
          timeLabel: 'Tenggat ${_hhmm(dt.hour, dt.minute)}',
          isCompleted: item.isCompleted,
          isUrgent: !item.isCompleted && dueAt <= nowMs + 24 * 3600 * 1000,
          targetUrl: item.itemUrl ?? taskEntry.course.viewUrl,
          course: taskEntry.course,
          taskWithCourse: taskEntry,
        ),
      );
    }

    // 4. Acara tambahan dari kalender bulanan SPADA (hanya jika belum terwakili).
    for (final ev in spadaEvents) {
      final dt = DateTime.fromMillisecondsSinceEpoch(ev.startAt);
      if (dt.year != year || dt.month != month) continue;
      final day = dt.day;

      if (ev.cmid != null &&
          (seenTaskCmidsByDay[day]?.contains(ev.cmid) ?? false)) {
        continue;
      }
      final evTitleKey =
          '${ev.remoteCourseId ?? 0}:${cleanCourseTitle(ev.title).toLowerCase()}';
      if (ev.remoteCourseId != null &&
          (seenTaskTitlesByDay[day]?.contains(evTitleKey) ?? false)) {
        continue;
      }
      if (ev.isAttendanceEvent &&
          ev.remoteCourseId != null &&
          sessionTimestamps.contains('$day:${ev.remoteCourseId}:${ev.startAt}')) {
        continue;
      }

      final completedFromLocal =
          ev.cmid != null ? (taskCompletedByCmid[ev.cmid] ?? false) : false;
      final completed = ev.isCompleted || completedFromLocal;

      if (ev.isAttendanceEvent) {
        hasClassByDay[day] = true;
      } else if (completed) {
        hasDoneByDay[day] = true;
      } else if (ev.isTaskEvent) {
        hasPendingByDay[day] = true;
      } else {
        hasClassByDay[day] = true;
      }

      final timeStr = ev.durationMs > 0
          ? () {
              final endDt = DateTime.fromMillisecondsSinceEpoch(ev.endAt);
              return '${_hhmm(dt.hour, dt.minute)} - ${_hhmm(endDt.hour, endDt.minute)}';
            }()
          : _hhmm(dt.hour, dt.minute);

      final cleanedEventTitle = cleanAgendaLabel(ev.title);
      entriesByDay[day]!.add(
        CalendarAgendaEntry(
          id: 'spada_cal_${ev.id}_$day',
          kind: CalendarAgendaKind.calendarEvent,
          title:
              cleanedEventTitle.isNotEmpty ? cleanedEventTitle : ev.title.trim(),
          courseName: ev.courseName != null && ev.courseName!.isNotEmpty
              ? cleanCourseTitle(ev.courseName!)
              : 'Agenda Kuliah',
          sortMinute: dt.hour * 60 + dt.minute,
          timeLabel: timeStr,
          statusLabel: null,
          isCompleted: completed,
          isUrgent: ev.isTaskEvent && !completed && ev.startAt <= nowMs + 24 * 3600 * 1000,
          targetUrl: ev.targetUrl,
          remoteEvent: ev,
        ),
      );
    }

    final result = <int, CalendarDaySummary>{};
    for (var day = 1; day <= daysInMonth; day++) {
      final list = entriesByDay[day]!
        ..sort((a, b) => a.sortMinute.compareTo(b.sortMinute));
      result[day] = CalendarDaySummary(
        dayNumber: day,
        hasClassOrAttendance: hasClassByDay[day] ?? false,
        hasPendingDeadline: hasPendingByDay[day] ?? false,
        hasCompletedActivity: hasDoneByDay[day] ?? false,
        entries: List<CalendarAgendaEntry>.unmodifiable(list),
      );
    }
    return result;
  }

  static String _hhmm(int hour, int minute) =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}
