import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/constants/notification_channels.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/notification_inbox_item.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_inbox_repository.dart';
import 'package:webvault/engine/moodle/academic_reminder_evaluator.dart';

class _FakeAcademicRepo extends AcademicRepository {
  _FakeAcademicRepo() : super(AppDatabase());

  final List<CourseTaskWithCourse> tasks = <CourseTaskWithCourse>[];
  final List<AttendanceSessionWithCourse> sessions =
      <AttendanceSessionWithCourse>[];
  final List<AttendanceScheduleWithCourse> schedules =
      <AttendanceScheduleWithCourse>[];

  final Set<String> reminded5h = <String>{};
  final Set<String> remindedClosed = <String>{};
  final Set<String> remindedSessLead = <String>{};
  final Set<String> remindedSessOpen = <String>{};
  final Map<String, String> schedLeadDates = <String, String>{};
  final Map<String, String> schedOpenDates = <String, String>{};

  @override
  Future<List<CourseTaskWithCourse>> getTasksNeedingDeadlineCheck(
    String siteId,
  ) async =>
      tasks
          .where((t) =>
              t.course.siteId == siteId &&
              t.course.monitorEnabled &&
              !t.item.isSubmitted &&
              t.item.dueAt != null)
          .toList();

  @override
  Future<List<CourseTaskWithCourse>> getAllTasksForSite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      tasks;

  @override
  Future<void> markTask5hReminded(String itemId, int timestampMs) async {
    reminded5h.add(itemId);
    for (var i = 0; i < tasks.length; i++) {
      if (tasks[i].item.id == itemId) {
        tasks[i] = CourseTaskWithCourse(
          course: tasks[i].course,
          item: tasks[i].item.copyWith(reminded5hAt: timestampMs),
          pendingCountInCourse: tasks[i].pendingCountInCourse,
        );
      }
    }
  }

  @override
  Future<void> markTaskClosedReminded(String itemId, int timestampMs) async {
    remindedClosed.add(itemId);
    for (var i = 0; i < tasks.length; i++) {
      if (tasks[i].item.id == itemId) {
        tasks[i] = CourseTaskWithCourse(
          course: tasks[i].course,
          item: tasks[i].item.copyWith(remindedClosedAt: timestampMs),
          pendingCountInCourse: tasks[i].pendingCountInCourse,
        );
      }
    }
  }

  @override
  Future<List<AttendanceSessionWithCourse>> getMonitorableAttendanceSessions(
    String siteId,
  ) async =>
      sessions;

  @override
  Future<void> markAttendanceSessionLeadReminded(
    String sessionId,
    int timestampMs,
  ) async {
    remindedSessLead.add(sessionId);
    for (var i = 0; i < sessions.length; i++) {
      if (sessions[i].session.id == sessionId) {
        sessions[i] = AttendanceSessionWithCourse(
          course: sessions[i].course,
          session: sessions[i].session.copyWith(remindedLeadAt: timestampMs),
        );
      }
    }
  }

  @override
  Future<void> markAttendanceSessionOpenReminded(
    String sessionId,
    int timestampMs,
  ) async {
    remindedSessOpen.add(sessionId);
    for (var i = 0; i < sessions.length; i++) {
      if (sessions[i].session.id == sessionId) {
        sessions[i] = AttendanceSessionWithCourse(
          course: sessions[i].course,
          session: sessions[i].session.copyWith(remindedOpenAt: timestampMs),
        );
      }
    }
  }

  @override
  Future<List<AttendanceScheduleWithCourse>> getAllEnabledSchedulesForSite(
    String siteId,
  ) async =>
      schedules;

  @override
  Future<void> markScheduleLeadNotified(String scheduleId, String ymdDate) async {
    schedLeadDates[scheduleId] = ymdDate;
    for (var i = 0; i < schedules.length; i++) {
      if (schedules[i].schedule.id == scheduleId) {
        schedules[i] = AttendanceScheduleWithCourse(
          course: schedules[i].course,
          schedule: schedules[i].schedule.copyWith(lastNotifiedDate: ymdDate),
        );
      }
    }
  }

  @override
  Future<void> markScheduleOpenNotified(String scheduleId, String ymdDate) async {
    schedOpenDates[scheduleId] = ymdDate;
    for (var i = 0; i < schedules.length; i++) {
      if (schedules[i].schedule.id == scheduleId) {
        schedules[i] = AttendanceScheduleWithCourse(
          course: schedules[i].course,
          schedule:
              schedules[i].schedule.copyWith(lastOpenNotifiedDate: ymdDate),
        );
      }
    }
  }
}

void main() {
  final site = SiteProfile(
    id: 'spada-1',
    name: 'SPADA',
    baseUrl: 'https://spada.upnyk.ac.id',
    loginUrlPattern: '/login/index.php',
    usernameSelector: '#username',
    passwordSelector: '#password',
    submitSelector: '#loginbtn',
    userAgent: 'Mozilla/5.0 Chrome/131.0.0.0 Mobile Safari/537.36',
    keepAliveUrl: 'https://spada.upnyk.ac.id/my/',
    createdAt: 1,
    updatedAt: 1,
  );

  final courseA = SiteCourse(
    id: 'spada-1:51365',
    siteId: 'spada-1',
    remoteCourseId: 51365,
    shortname: '261SI-A',
    fullname: 'Audit TI SI-A (20261)',
    semesterCode: '20261',
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=51365',
    attendanceSound: NotificationChannels.soundUrgent,
    attendanceLeadMinutes: 5,
  );

  final courseB = SiteCourse(
    id: 'spada-1:51790',
    siteId: 'spada-1',
    remoteCourseId: 51790,
    shortname: '261SI-B',
    fullname: 'Desain UX SI-B (20261)',
    semesterCode: '20261',
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=51790',
    attendanceSound: NotificationChannels.soundMessage,
    attendanceLeadMinutes: 10,
  );

  group('AcademicReminderEvaluator', () {
    test('mengirim H-5 jam lalu Deadline Ditutup tanpa duplikasi', () async {
      final repo = _FakeAcademicRepo();
      final due = DateTime(2026, 12, 14, 15, 0);
      final seen = DateTime(2026, 12, 14, 8, 0);
      repo.tasks.add(
        CourseTaskWithCourse(
          course: courseA,
          item: CourseItem(
            id: 'spada-1:9001',
            siteId: 'spada-1',
            courseId: courseA.id,
            remoteCmid: '9001',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'Worksheet Audit 1',
            dueAt: due.millisecondsSinceEpoch,
            firstSeenAt: seen.millisecondsSinceEpoch,
            updatedAt: seen.millisecondsSinceEpoch,
          ),
          pendingCountInCourse: 2,
        ),
      );

      final sent = <({String title, String body, String sound})>[];
      final cancelled = <int>[];
      var now = DateTime(2026, 12, 14, 9, 59); // >5 jam sebelum 15:00

      final evaluator = AcademicReminderEvaluator(
        academicRepo: repo,
        clock: () => now.millisecondsSinceEpoch,
        onNotify: ({
          required id,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {
          sent.add((title: title, body: body, sound: soundResourceName));
        },
        onCancel: (id) async => cancelled.add(id),
      );

      // 5j 1m sebelumnya -> belum mengirim.
      expect(await evaluator.evaluateSite(site), 0);
      expect(sent, isEmpty);

      // Tepat 5 jam sebelum deadline (10:00) -> kirim H-5j.
      now = DateTime(2026, 12, 14, 10, 0);
      expect(await evaluator.evaluateSite(site), 1);
      expect(sent.single.title, contains('5 Jam Menuju Deadline'));
      expect(sent.single.body, contains('2 tugas belum dikumpulkan'));
      expect(cancelled, contains(AcademicReminderEvaluator.deadline5hId('spada-1:9001')));

      // Cek 1 jam kemudian (11:00) -> tidak duplikat.
      now = DateTime(2026, 12, 14, 11, 0);
      expect(await evaluator.evaluateSite(site), 0);

      // Saat deadline ditutup (15:00) -> kirim notif tutup sekali.
      now = DateTime(2026, 12, 14, 15, 0);
      expect(await evaluator.evaluateSite(site), 1);
      expect(sent.last.title, contains('Deadline Ditutup'));
      expect(await evaluator.evaluateSite(site), 0);
    });

    test('tidak mengirim alarm saat tugas sudah disubmit & membatalkan cadangan', () async {
      final repo = _FakeAcademicRepo();
      final due = DateTime(2026, 12, 14, 15, 0);
      repo.tasks.add(
        CourseTaskWithCourse(
          course: courseA,
          item: CourseItem(
            id: 'spada-1:9002',
            siteId: 'spada-1',
            courseId: courseA.id,
            remoteCmid: '9002',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'Tugas Sudah Kumpul',
            dueAt: due.millisecondsSinceEpoch,
            isSubmitted: true,
            submissionStatus: 'Submitted for grading',
            firstSeenAt: 1000,
            updatedAt: 1000,
          ),
          pendingCountInCourse: 0,
        ),
      );

      final cancelled = <int>[];
      final evaluator = AcademicReminderEvaluator(
        academicRepo: repo,
        clock: () => DateTime(2026, 12, 14, 10, 5).millisecondsSinceEpoch,
        onNotify: ({
          required id,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {
          fail('Tidak boleh mengirim pengingat untuk tugas sudah dikumpulkan');
        },
        onCancel: (id) async => cancelled.add(id),
      );

      expect(await evaluator.evaluateSite(site), 0);
      await evaluator.syncBackupDeadlineAlarms(site);
      expect(
        cancelled,
        containsAll([
          AcademicReminderEvaluator.deadline5hId('spada-1:9002'),
          AcademicReminderEvaluator.deadlineClosedId('spada-1:9002'),
        ]),
      );
    });

    test('presensi tiap matkul berjalan independen dengan suara & jam masing-masing', () async {
      final repo = _FakeAcademicRepo();
      // Senin 07:25 - 08:00 (lead 5m -> 07:20) untuk Audit TI.
      repo.schedules.add(
        AttendanceScheduleWithCourse(
          course: courseA,
          schedule: AttendanceSchedule(
            id: 'sched-a',
            siteId: site.id,
            courseId: courseA.id,
            weekday: DateTime.monday,
            startMinute: 7 * 60 + 25,
            endMinute: 8 * 60,
            leadMinutes: 5,
          ),
        ),
      );
      // Rabu 13:00 - 13:30 (lead 10m -> 12:50) untuk Desain UX.
      repo.schedules.add(
        AttendanceScheduleWithCourse(
          course: courseB,
          schedule: AttendanceSchedule(
            id: 'sched-b',
            siteId: site.id,
            courseId: courseB.id,
            weekday: DateTime.wednesday,
            startMinute: 13 * 60,
            endMinute: 13 * 60 + 30,
            leadMinutes: 10,
          ),
        ),
      );

      final sent = <({String title, String sound})>[];
      var now = DateTime(2026, 12, 14, 7, 20); // Senin 07:20

      final evaluator = AcademicReminderEvaluator(
        academicRepo: repo,
        clock: () => now.millisecondsSinceEpoch,
        onNotify: ({
          required id,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {
          sent.add((title: title, sound: soundResourceName));
        },
      );

      expect(await evaluator.evaluateSite(site), 1);
      expect(sent.single.title, contains('Audit TI'));
      expect(sent.single.sound, NotificationChannels.soundUrgent);

      // Senin 07:26 -> jam presensi terbuka untuk Audit TI.
      now = DateTime(2026, 12, 14, 7, 26);
      expect(await evaluator.evaluateSite(site), 1);
      expect(sent.last.title, contains('Jam Presensi Audit TI'));

      // Rabu 12:52 -> giliran Desain UX dengan suara notif_message.
      now = DateTime(2026, 12, 16, 12, 52);
      expect(await evaluator.evaluateSite(site), 1);
      expect(sent.last.title, contains('Desain UX'));
      expect(sent.last.sound, NotificationChannels.soundMessage);
    });

    test('sesi presensi SPADA canSubmitNow memicu notifikasi langsung', () async {
      final repo = _FakeAcademicRepo();
      final now = DateTime(2026, 12, 16, 13, 5);
      repo.sessions.add(
        AttendanceSessionWithCourse(
          course: courseB,
          session: AttendanceSession(
            id: 'sess-1',
            siteId: site.id,
            courseId: courseB.id,
            cmid: '804834',
            startAt: DateTime(2026, 12, 16, 13, 0).millisecondsSinceEpoch,
            endAt: DateTime(2026, 12, 16, 13, 30).millisecondsSinceEpoch,
            description: 'Regular class session',
            statusText: 'Submit attendance',
            canSubmitNow: true,
            submitUrl:
                'https://spada.upnyk.ac.id/mod/attendance/attendance.php?sessid=12',
          ),
        ),
      );

      String? openedUrl;
      final evaluator = AcademicReminderEvaluator(
        academicRepo: repo,
        clock: () => now.millisecondsSinceEpoch,
        onNotify: ({
          required id,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {
          openedUrl = targetUrl;
        },
      );

      expect(await evaluator.evaluateSite(site), 1);
      expect(
        openedUrl,
        'https://spada.upnyk.ac.id/mod/attendance/attendance.php?sessid=12',
      );
    });

    test('nextWakeDelay tidur hingga 15 menit jika jauh, bangun tepat mendekati H-5 jam', () async {
      final repo = _FakeAcademicRepo();
      final now = DateTime(2026, 12, 16, 10, 0);
      final dueFar = now.add(const Duration(hours: 8)).millisecondsSinceEpoch;
      repo.tasks.add(
        CourseTaskWithCourse(
          course: courseA,
          pendingCountInCourse: 1,
          item: CourseItem(
            id: 't-far',
            siteId: site.id,
            courseId: courseA.id,
            remoteCmid: 'cm-far',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'Tugas Jauh',
            dueAt: dueFar,
            firstSeenAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        ),
      );

      var clockMs = now.millisecondsSinceEpoch;
      final evaluator = AcademicReminderEvaluator(
        academicRepo: repo,
        clock: () => clockMs,
      );

      // Jeda ke H-5 jam = 3 jam -> tidur maksimal 15 menit agar hemat CPU.
      expect(
        await evaluator.nextWakeDelay(site),
        const Duration(minutes: 15),
      );

      // Ketika tinggal 4 menit menuju H-5 jam, tidur tepat ~4m 2s (bukan polling 30s).
      final trigger5h = dueFar - const Duration(hours: 5).inMilliseconds;
      clockMs = trigger5h - const Duration(minutes: 4).inMilliseconds;
      expect(
        await evaluator.nextWakeDelay(site),
        const Duration(minutes: 4, seconds: 2),
      );

      // Saat tidak ada item aktif lagi, kembali ke tidur panjang 15 menit.
      repo.tasks.clear();
      expect(
        await evaluator.nextWakeDelay(site),
        const Duration(minutes: 15),
      );
    });

    test('syncBackupDeadlineAlarms menjadwalkan alarm OS untuk presensi & jadwal mingguan', () async {
      final repo = _FakeAcademicRepo();
      // Senin 14 Des 2026 jam 07:00
      final now = DateTime(2026, 12, 14, 7, 0);
      final sessStart = DateTime(2026, 12, 14, 10, 0).millisecondsSinceEpoch;
      final sessEnd = DateTime(2026, 12, 14, 10, 30).millisecondsSinceEpoch;

      repo.sessions.add(
        AttendanceSessionWithCourse(
          course: courseA,
          session: AttendanceSession(
            id: 'sess-att-1',
            siteId: site.id,
            courseId: courseA.id,
            cmid: '101',
            startAt: sessStart,
            endAt: sessEnd,
            description: 'Sesi Kuliah',
          ),
        ),
      );

      repo.schedules.add(
        AttendanceScheduleWithCourse(
          course: courseB,
          schedule: AttendanceSchedule(
            id: 'sched-b-1',
            siteId: site.id,
            courseId: courseB.id,
            weekday: DateTime.monday,
            startMinute: 13 * 60,
            endMinute: 13 * 60 + 30,
            leadMinutes: 5,
          ),
        ),
      );

      final scheduled = <({int id, int at, String title, String sound})>[];
      final cancelled = <int>[];
      final evaluator = AcademicReminderEvaluator(
        academicRepo: repo,
        clock: () => now.millisecondsSinceEpoch,
        onSchedule: ({
          required id,
          required triggerAtMs,
          required kind,
          required soundResourceName,
          required title,
          required body,
          required siteId,
          targetUrl,
        }) async {
          scheduled.add(
            (id: id, at: triggerAtMs, title: title, sound: soundResourceName),
          );
        },
        onCancel: (id) async => cancelled.add(id),
      );

      await evaluator.syncBackupDeadlineAlarms(site);

      // Harus menjadwalkan lead + open untuk session SPADA serta jadwal mingguan (hari ini + minggu depan).
      expect(
        scheduled.any((e) => e.title.contains('Presensi Segera Buka')),
        isTrue,
      );
      expect(
        scheduled.any((e) => e.title.contains('Presensi Dibuka')),
        isTrue,
      );
      expect(
        scheduled.any((e) => e.title.contains('Jam Presensi Desain UX')),
        isTrue,
      );
    });

    test(
      'regresi IAK: jadwal Deteksi SPADA di 18 Des diabaikan jika matkul punya >=2 sesi SPADA yg berakhir 11 Des & alarm yatim dibatalkan',
      () async {
        final repo = _FakeAcademicRepo();
        final inbox = _TestInboxRepo()..staleIdsOnDelete = <int>[998877];
        final iakCourse = SiteCourse(
          id: 'spada-1:52490',
          siteId: 'spada-1',
          remoteCourseId: 52490,
          shortname: '261IAK',
          fullname: 'Integrasi Aplikasi Korporasi SI-A (20261)',
          semesterCode: '20261',
          viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=52490',
          attendanceSound: NotificationChannels.soundUrgent,
          attendanceLeadMinutes: 5,
        );

        final sessDec4Start = DateTime(2026, 12, 4, 12, 50).millisecondsSinceEpoch;
        final sessDec11Start = DateTime(2026, 12, 11, 13, 0).millisecondsSinceEpoch;
        repo.sessions.addAll(<AttendanceSessionWithCourse>[
          AttendanceSessionWithCourse(
            course: iakCourse,
            session: AttendanceSession(
              id: 'iak-15',
              siteId: site.id,
              courseId: iakCourse.id,
              cmid: '100',
              startAt: sessDec4Start,
              endAt: sessDec4Start + 40 * 60 * 1000,
              description: 'Pertemuan 15',
              statusText: 'Present',
            ),
          ),
          AttendanceSessionWithCourse(
            course: iakCourse,
            session: AttendanceSession(
              id: 'iak-16',
              siteId: site.id,
              courseId: iakCourse.id,
              cmid: '100',
              startAt: sessDec11Start,
              endAt: sessDec11Start + 60 * 60 * 1000,
              description: 'Pertemuan 16',
              statusText: 'Present',
            ),
          ),
        ]);

        final friDec18 = DateTime(2026, 12, 18, 12, 46); // Jumat, lewat 11 Des
        final autoSchedule = AttendanceSchedule(
          id: 'sched-iak-auto',
          siteId: site.id,
          courseId: iakCourse.id,
          weekday: DateTime.friday,
          startMinute: 12 * 60 + 50,
          endMinute: 13 * 60 + 30,
          label: 'Deteksi SPADA',
          leadMinutes: 5,
          isEnabled: true,
        );
        repo.schedules.add(
          AttendanceScheduleWithCourse(course: iakCourse, schedule: autoSchedule),
        );

        expect(
          AcademicReminderEvaluator.shouldEvaluateScheduleForDay(
            iakCourse,
            autoSchedule,
            '2026-12-18',
            repo.sessions.map((e) => e.session).toList(),
          ),
          isFalse,
        );

        final notified = <String>[];
        final scheduled = <String>[];
        final cancelled = <int>[];

        final eval = AcademicReminderEvaluator(
          academicRepo: repo,
          notificationInbox: inbox,
          clock: () => friDec18.millisecondsSinceEpoch,
          onNotify: ({
            required id,
            required kind,
            required soundResourceName,
            required title,
            required body,
            required siteId,
            targetUrl,
          }) async {
            notified.add(title);
          },
          onSchedule: ({
            required id,
            required triggerAtMs,
            required kind,
            required soundResourceName,
            required title,
            required body,
            required siteId,
            targetUrl,
          }) async {
            scheduled.add(title);
          },
          onCancel: (id) async => cancelled.add(id),
        );

        await eval.evaluateSite(site);
        await eval.syncBackupDeadlineAlarms(site);

        expect(notified, isEmpty);
        expect(scheduled, isEmpty);
        expect(cancelled, contains(998877));
      },
    );

    test(
      'pengingat presensi membersihkan label Deteksi SPADA dan menulis ke notification_inbox',
      () async {
        final repo = _FakeAcademicRepo();
        final inbox = _TestInboxRepo();
        final now = DateTime(2026, 12, 18, 12, 46);

        repo.schedules.add(
          AttendanceScheduleWithCourse(
            course: courseA,
            schedule: AttendanceSchedule(
              id: 'sched-manual-1',
              siteId: site.id,
              courseId: courseA.id,
              weekday: DateTime.friday,
              startMinute: 12 * 60 + 50,
              endMinute: 13 * 60 + 30,
              label: 'Deteksi SPADA',
              leadMinutes: 5,
              isEnabled: true,
            ),
          ),
        );

        final bodies = <String>[];
        final eval = AcademicReminderEvaluator(
          academicRepo: repo,
          notificationInbox: inbox,
          clock: () => now.millisecondsSinceEpoch,
          onNotify: ({
            required id,
            required kind,
            required soundResourceName,
            required title,
            required body,
            required siteId,
            targetUrl,
          }) async {
            bodies.add(body);
          },
          onSchedule: ({
            required id,
            required triggerAtMs,
            required kind,
            required soundResourceName,
            required title,
            required body,
            required siteId,
            targetUrl,
          }) async {},
          onCancel: (_) async {},
        );

        await eval.evaluateSite(site);

        expect(bodies, hasLength(1));
        expect(bodies.single.toLowerCase(), isNot(contains('deteksi spada')));
        expect(inbox.insertedItems, hasLength(1));
        expect(inbox.insertedItems.single.origin, NotificationOrigin.appReminder);
        expect(inbox.insertedItems.single.courseId, courseA.id);
      },
    );
  });
}

class _TestInboxRepo extends NotificationInboxRepository {
  _TestInboxRepo() : super(AppDatabase());

  final List<NotificationInboxItem> insertedItems = <NotificationInboxItem>[];
  List<int> staleIdsOnDelete = <int>[];

  @override
  Future<int> reconcileDueBackupAlarms(
    String siteId,
    int nowMs, {
    Duration maxAge = const Duration(days: 14),
  }) async =>
      0;

  @override
  Future<bool> insertIfNew(NotificationInboxItem item) async {
    if (insertedItems.any((e) => e.id == item.id)) return false;
    insertedItems.add(item);
    return true;
  }

  @override
  Future<int> insertAllSilent(List<NotificationInboxItem> items) async {
    insertedItems.addAll(items);
    return items.length;
  }

  @override
  Future<void> upsertPendingBackupAlarm({
    required int alarmId,
    required String siteId,
    required NotificationCategory category,
    String? courseId,
    String? courseName,
    required String title,
    required String body,
    String? targetUrl,
    required int triggerAtMs,
  }) async {}

  @override
  Future<void> removePendingBackupAlarm(int alarmId) async {}

  @override
  Future<List<int>> deletePendingBackupAlarmsExcept(
    String siteId,
    Set<int> keepIds,
  ) async =>
      staleIdsOnDelete;
}

