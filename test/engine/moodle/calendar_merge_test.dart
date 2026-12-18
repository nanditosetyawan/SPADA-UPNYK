import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/spada_calendar_event.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/engine/moodle/academic_calendar_aggregator.dart';
import 'package:webvault/engine/moodle/spada_parser.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';
import 'package:webvault/presentation/widgets/priority_deadline_card.dart';
import 'package:webvault/presentation/widgets/spada_sync_dialog.dart';

class _MemVault extends SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig();
}

class _StubAcademicRepo extends AcademicRepository {
  _StubAcademicRepo(this.courses) : super(AppDatabase());
  final List<SiteCourse> courses;
  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      courses;
}

SiteProfile _demoSite() => SpadaPreset.createProfile(id: 'spada_cal', nowMs: 1);

SiteCourse _demoCourse({
  String id = 'c1',
  int remoteId = 101,
  String fullname = 'Basis Data Lanjut (20261)',
  bool isCurrentSemester = true,
}) =>
    SiteCourse(
      id: id,
      siteId: 'spada_cal',
      remoteCourseId: remoteId,
      shortname: 'BDL',
      fullname: fullname,
      semesterCode: isCurrentSemester ? '20261' : '20252',
      viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=$remoteId',
      attendanceUrl:
          'https://spada.upnyk.ac.id/mod/attendance/view.php?id=900$remoteId',
      isCurrentSemester: isCurrentSemester,
    );

void main() {
  group('Simulasi 10x Kalender Akademik & SpadaParser', () {
    test('Skenario 1: SpadaParser.parseCalendarMonthlyJson mengurai & deteksi authExpired',
        () {
      final expired = SpadaParser.parseCalendarMonthlyJson(
        'spada_cal',
        jsonEncode([
          {
            'error': true,
            'exception': {'errorcode': 'invalidsesskey'},
          }
        ]),
      );
      expect(expired.ok, isFalse);
      expect(expired.authExpired, isTrue);

      final startSec =
          DateTime(2026, 12, 18, 23, 55).millisecondsSinceEpoch ~/ 1000;
      final validJson = jsonEncode([
        {
          'error': false,
          'data': {
            'weeks': [
              {
                'days': [
                  {
                    'mday': 18,
                    'events': [
                      {
                        'id': 501,
                        'name': 'Tugas ER Diagram jatuh tempo',
                        'description': '<p>Upload <b>PDF</b></p>',
                        'component': 'mod_assign',
                        'modulename': 'assign',
                        'eventtype': 'due',
                        'timestart': startSec,
                        'timeduration': 0,
                        'url':
                            'https://spada.upnyk.ac.id/mod/assign/view.php?id=7701',
                        'course': {
                          'id': 101,
                          'fullname': 'Basis Data Lanjut (20261)',
                          'viewurl':
                              'https://spada.upnyk.ac.id/course/view.php?id=101',
                        },
                      },
                      // Duplikat event id pada batas minggu harus disaring.
                      {
                        'id': 501,
                        'name': 'Tugas ER Diagram jatuh tempo',
                        'timestart': startSec,
                        'timeduration': 0,
                        'url':
                            'https://spada.upnyk.ac.id/mod/assign/view.php?id=7701',
                      },
                    ],
                  },
                ],
              },
            ],
          },
        }
      ]);

      final parsed = SpadaParser.parseCalendarMonthlyJson(
        'spada_cal',
        validJson,
        baseOrigin: 'https://spada.upnyk.ac.id',
      );
      expect(parsed.ok, isTrue);
      expect(parsed.authExpired, isFalse);
      expect(parsed.events, hasLength(1));
      final ev = parsed.events.single;
      expect(ev.title, 'Tugas ER Diagram');
      expect(ev.description, 'Upload PDF');
      expect(ev.cmid, '7701');
      expect(ev.remoteCourseId, 101);
      expect(ev.isTaskEvent, isTrue);
    });

    test('Skenario 2-4: Kalender ikut tanggal sesi SPADA nyata, kosong usai kelas selesai, & jadwal non-SPADA tetap tampil',
        () {
      // Matkul 1 punya sesi SPADA yg berakhir 19 Nov 2026 (walaupun punya jadwal
      // mingguan Kamis di Tab Presensi -> di Kalender tgl 26 Nov & bulan berikutnya kosong).
      final courseWithAtt = _demoCourse();
      // Matkul 2 TIDAK punya modul/sesi presensi SPADA sama sekali -> pakai jadwal mingguan.
      final courseNoAtt = _demoCourse(
        id: 'course_no_att',
        remoteId: 202,
        fullname: 'Jaringan Komputer (20261)',
      );
      final nov19Sess = AttendanceSessionWithCourse(
        course: courseWithAtt,
        session: AttendanceSession(
          id: 'sess_nov19',
          siteId: 'spada_cal',
          courseId: courseWithAtt.id,
          cmid: '900101',
          startAt: DateTime(2026, 11, 19, 10, 0).millisecondsSinceEpoch,
          endAt: DateTime(2026, 11, 19, 12, 0).millisecondsSinceEpoch,
          description: 'Pertemuan 14',
          statusText: 'Present (2/2)',
        ),
      );
      final schedWithAtt = AttendanceScheduleWithCourse(
        course: courseWithAtt,
        schedule: AttendanceSchedule(
          id: 'sch_with_att',
          siteId: 'spada_cal',
          courseId: courseWithAtt.id,
          weekday: DateTime.thursday,
          startMinute: 10 * 60,
          endMinute: 12 * 60,
          label: 'Teori',
        ),
      );
      final schedNoAtt = AttendanceScheduleWithCourse(
        course: courseNoAtt,
        schedule: AttendanceSchedule(
          id: 'sch_no_att',
          siteId: 'spada_cal',
          courseId: courseNoAtt.id,
          weekday: DateTime.friday,
          startMinute: 14 * 60,
          endMinute: 15 * 60 + 40,
          label: 'Deteksi SPADA',
        ),
      );

      final novMap = AcademicCalendarAggregator.buildMonthMap(
        year: 2026,
        month: 11,
        tasks: const [],
        schedules: [schedWithAtt, schedNoAtt],
        attendanceSessions: [nov19Sess],
        spadaEvents: const [],
        nowMs: DateTime(2026, 11, 19, 9, 0).millisecondsSinceEpoch,
      );

      // 19 Nov (Kamis): ada sesi SPADA resmi.
      expect(novMap[19]!.entries, hasLength(1));
      expect(novMap[19]!.entries.single.kind, CalendarAgendaKind.attendanceSession);
      expect(novMap[19]!.entries.single.isCompleted, isTrue);
      // 26 Nov (Kamis): matkul 1 sudah selesai sesi presensinya -> KALENDER KOSONG!
      expect(novMap[26]!.entries, isEmpty);
      expect(novMap[26]!.hasClassOrAttendance, isFalse);

      // 20 Nov (Jumat): matkul 2 tanpa presensi SPADA -> jadwal mingguan tampil bersih.
      expect(novMap[20]!.entries, hasLength(1));
      expect(novMap[20]!.entries.single.kind, CalendarAgendaKind.recurringSchedule);
      expect(novMap[20]!.entries.single.title, 'Jadwal Kuliah');
      expect(novMap[20]!.entries.single.statusLabel, isNull);

      // Bulan Desember: sesi Nov 19 tetap terhitung lintas bulan sehingga Kamis Des tetap kosong!
      final decMap = AcademicCalendarAggregator.buildMonthMap(
        year: 2026,
        month: 12,
        tasks: const [],
        schedules: [schedWithAtt, schedNoAtt],
        attendanceSessions: [nov19Sess],
        spadaEvents: const [],
        nowMs: DateTime(2026, 12, 1, 9, 0).millisecondsSinceEpoch,
      );
      expect(decMap[3]!.entries, isEmpty); // Kamis 3 Des kosong!

      // Dosen tiba-tiba menambah sesi baru tgl 26 Nov -> Kalender langsung update tgl 26 Nov!
      final nov26Added = AttendanceSessionWithCourse(
        course: courseWithAtt,
        session: AttendanceSession(
          id: 'sess_nov26',
          siteId: 'spada_cal',
          courseId: courseWithAtt.id,
          cmid: '900101',
          startAt: DateTime(2026, 11, 26, 10, 0).millisecondsSinceEpoch,
          endAt: DateTime(2026, 11, 26, 12, 0).millisecondsSinceEpoch,
          description: 'Pertemuan Tambahan',
        ),
      );
      final novUpdated = AcademicCalendarAggregator.buildMonthMap(
        year: 2026,
        month: 11,
        tasks: const [],
        schedules: [schedWithAtt, schedNoAtt],
        attendanceSessions: [nov19Sess, nov26Added],
        spadaEvents: const [],
        nowMs: DateTime(2026, 11, 24, 9, 0).millisecondsSinceEpoch,
      );
      expect(novUpdated[26]!.entries, hasLength(1));
      expect(novUpdated[26]!.entries.single.title, 'Pertemuan Tambahan');
    });

    test('Skenario 5-8: Deduplikasi cmid tugas lokal vs kalender SPADA, status selesai, & isolasi semester lalu',
        () {
      final active = _demoCourse();
      final past = _demoCourse(
        id: 'past',
        remoteId: 999,
        fullname: 'Matkul Arsip (20252)',
        isCurrentSemester: false,
      );
      final nowMs = DateTime(2026, 12, 10, 12, 0).millisecondsSinceEpoch;
      final duePending = DateTime(2026, 12, 12, 23, 59).millisecondsSinceEpoch;
      final dueDone = DateTime(2026, 12, 14, 23, 59).millisecondsSinceEpoch;

      final localTasks = [
        CourseTaskWithCourse(
          course: active,
          item: CourseItem(
            id: 't_pending',
            siteId: 'spada_cal',
            courseId: active.id,
            remoteCmid: '7701',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'Tugas Normalisasi',
            dueAt: duePending,
            firstSeenAt: nowMs,
            updatedAt: nowMs,
          ),
          pendingCountInCourse: 1,
        ),
        CourseTaskWithCourse(
          course: active,
          item: CourseItem(
            id: 't_done',
            siteId: 'spada_cal',
            courseId: active.id,
            remoteCmid: '7702',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'Tugas Kelompok',
            dueAt: dueDone,
            manualCompleted: true,
            canToggleCompletion: true,
            firstSeenAt: nowMs,
            updatedAt: nowMs,
          ),
          pendingCountInCourse: 1,
        ),
        // Matkul semester lalu harus terisolasi dari kalender semester aktif.
        CourseTaskWithCourse(
          course: past,
          item: CourseItem(
            id: 't_past',
            siteId: 'spada_cal',
            courseId: past.id,
            remoteCmid: '7799',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'Tugas Semester Lalu',
            dueAt: duePending,
            firstSeenAt: nowMs,
            updatedAt: nowMs,
          ),
          pendingCountInCourse: 1,
        ),
      ];

      final spadaEvents = [
        // Duplikat cmid 7701 -> wajib tersaring.
        SpadaCalendarEvent(
          id: 901,
          siteId: 'spada_cal',
          title: 'Tugas Normalisasi',
          moduleName: 'assign',
          eventType: 'due',
          startAt: duePending,
          durationMs: 0,
          cmid: '7701',
        ),
        // Acara tambahan unik SPADA pada tanggal 20.
        SpadaCalendarEvent(
          id: 902,
          siteId: 'spada_cal',
          title: 'Responsi Lab',
          moduleName: 'quiz',
          eventType: 'close',
          startAt: DateTime(2026, 12, 20, 9, 0).millisecondsSinceEpoch,
          durationMs: 3600000,
          cmid: '7703',
        ),
      ];

      final map = AcademicCalendarAggregator.buildMonthMap(
        year: 2026,
        month: 12,
        tasks: localTasks,
        schedules: const [],
        attendanceSessions: const [],
        spadaEvents: spadaEvents,
        nowMs: nowMs,
      );

      expect(map[12]!.entries, hasLength(1));
      expect(map[12]!.hasPendingDeadline, isTrue);
      expect(map[12]!.hasCompletedActivity, isFalse);

      expect(map[14]!.entries, hasLength(1));
      expect(map[14]!.hasPendingDeadline, isFalse);
      expect(map[14]!.hasCompletedActivity, isTrue);

      expect(map[20]!.entries, hasLength(1));
      expect(map[20]!.entries.single.kind, CalendarAgendaKind.calendarEvent);

      // Uji tahun kabisat Februari 2028 (29 hari) & lintasan Desember->Januari.
      final feb2028 = AcademicCalendarAggregator.buildMonthMap(
        year: 2028,
        month: 2,
        tasks: const [],
        schedules: const [],
        attendanceSessions: const [],
        spadaEvents: const [],
        nowMs: nowMs,
      );
      expect(feb2028.containsKey(29), isTrue);
    });

    testWidgets(
      'Skenario 9-10: CoursesScreen toggle Daftar<->Kalender, bulan, & layar sempit 300x640',
      (tester) async {
        final site = _demoSite();
        final course = _demoCourse();
        final now = DateTime.now();
        final dueDate = DateTime(now.year, now.month, 15, 23, 55);

        await tester.binding.setSurfaceSize(const Size(300, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(_MemVault()),
              academicRepositoryProvider.overrideWithValue(
                _StubAcademicRepo([course]),
              ),
              spadaAccountProvider.overrideWith(
                (ref) async => SpadaAccountSnapshot(
                  site: site,
                  isLoggedIn: false,
                ),
              ),
              appSecurityConfigProvider.overrideWith(
                (ref) async => const AppSecurityConfig(),
              ),
              siteTasksProvider((siteId: site.id, currentOnly: true))
                  .overrideWith(
                (ref) async => [
                  CourseTaskWithCourse(
                    course: course,
                    item: CourseItem(
                      id: 'cal_t1',
                      siteId: site.id,
                      courseId: course.id,
                      remoteCmid: '881',
                      moduleType: 'assign',
                      category: CourseItemCategory.task,
                      title: 'Tugas Kalender Prioritas',
                      dueAt: dueDate.millisecondsSinceEpoch,
                      firstSeenAt: now.millisecondsSinceEpoch,
                      updatedAt: now.millisecondsSinceEpoch,
                    ),
                    pendingCountInCourse: 1,
                  ),
                ],
              ),
              siteSchedulesProvider(site.id).overrideWith(
                (ref) async => const <AttendanceScheduleWithCourse>[],
              ),
              siteAttendanceSessionsProvider(site.id).overrideWith(
                (ref) async => const <AttendanceSessionWithCourse>[],
              ),
              calendarMonthEventsProvider.overrideWith(
                (ref, arg) async => const SpadaCalendarFetchResult(
                  ok: true,
                  events: <SpadaCalendarEvent>[],
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(300, 640),
                  disableAnimations: true,
                ),
                child: CoursesScreen(site: site),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // Default tetap Daftar agar kompatibel penuh dengan alur lama.
        expect(find.byType(PriorityDeadlineCard), findsOneWidget);
        expect(find.byKey(const ValueKey('deadline_view_list_btn')),
            findsOneWidget);
        expect(find.byKey(const ValueKey('deadline_view_calendar_btn')),
            findsOneWidget);

        // Pindah ke Kalender: tombol sortir header menghilang bersih & grid tampil.
        await tester
            .tap(find.byKey(const ValueKey('deadline_view_calendar_btn')));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Urutkan deadline'), findsNothing);
        expect(find.textContaining('agenda'), findsNothing);
        expect(find.text('Kuliah'), findsOneWidget);
        expect(find.text('Deadline'), findsOneWidget);
        expect(find.text('Selesai'), findsOneWidget);
        expect(
          find.text(
            AcademicCalendarAggregator.formatMonthYear(now.year, now.month),
          ),
          findsOneWidget,
        );

        // Step bulan ke depan & kembali dengan tombol Hari ini saat header masih di atas.
        await tester.tap(find.byKey(const ValueKey('calendar_next_month_btn')));
        await tester.pumpAndSettle();
        final nextMonth = DateTime(now.year, now.month + 1);
        expect(
          find.text(
            AcademicCalendarAggregator.formatMonthYear(
              nextMonth.year,
              nextMonth.month,
            ),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('calendar_today_btn')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('calendar_today_btn')));
        await tester.pumpAndSettle();
        expect(
          find.text(
            AcademicCalendarAggregator.formatMonthYear(now.year, now.month),
          ),
          findsOneWidget,
        );

        // Pilih tanggal 15 tempat tugas berada & gulir ke kartu PriorityDeadlineCard.
        await tester.tap(find.byKey(const ValueKey('calendar_day_15')));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Tugas Kalender Prioritas'),
          160,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        expect(find.text('Tugas Kalender Prioritas'), findsOneWidget);

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Skenario 11-12: Dedup title tanpa cmid & Kalender otomatis update saat invalidateSpadaAcademicProviders',
      (tester) async {
        final course = _demoCourse();
        final now = DateTime.now();
        final dayDt = DateTime(now.year, now.month, 12, 10, 0);

        // Dedup berbasis judul + remoteCourseId saat URL kalender SPADA tidak memuat cmid.
        final dedupMap = AcademicCalendarAggregator.buildMonthMap(
          year: now.year,
          month: now.month,
          tasks: [
            CourseTaskWithCourse(
              course: course,
              item: CourseItem(
                id: 'local_norm',
                siteId: 'spada_cal',
                courseId: course.id,
                remoteCmid: '7701',
                moduleType: 'assign',
                category: CourseItemCategory.task,
                title: 'Tugas Normalisasi',
                dueAt: dayDt.millisecondsSinceEpoch,
                firstSeenAt: now.millisecondsSinceEpoch,
                updatedAt: now.millisecondsSinceEpoch,
              ),
              pendingCountInCourse: 1,
            ),
          ],
          schedules: const [],
          attendanceSessions: const [],
          spadaEvents: [
            SpadaCalendarEvent(
              id: 8881,
              siteId: 'spada_cal',
              title: 'Tugas Normalisasi',
              moduleName: 'assign',
              eventType: 'due',
              remoteCourseId: 101,
              courseName: 'Basis Data Lanjut (20261)',
              startAt: dayDt.millisecondsSinceEpoch,
              durationMs: 0,
              cmid: null,
            ),
          ],
          nowMs: now.millisecondsSinceEpoch,
        );
        expect(dedupMap[12]!.entries, hasLength(1));

        // Live auto-refresh pada Kalender saat invalidateSpadaAcademicProviders dipanggil.
        final site = _demoSite();
        var liveEvents = <SpadaCalendarEvent>[];
        late WidgetRef capturedRef;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(_MemVault()),
              academicRepositoryProvider.overrideWithValue(
                _StubAcademicRepo([course]),
              ),
              spadaAccountProvider.overrideWith(
                (ref) async => SpadaAccountSnapshot(
                  site: site,
                  isLoggedIn: false,
                ),
              ),
              appSecurityConfigProvider.overrideWith(
                (ref) async => const AppSecurityConfig(),
              ),
              siteTasksProvider.overrideWith(
                (ref, arg) async => const <CourseTaskWithCourse>[],
              ),
              siteSchedulesProvider(site.id).overrideWith(
                (ref) async => const <AttendanceScheduleWithCourse>[],
              ),
              siteAttendanceSessionsProvider(site.id).overrideWith(
                (ref) async => const <AttendanceSessionWithCourse>[],
              ),
              calendarMonthEventsProvider.overrideWith(
                (ref, arg) async => SpadaCalendarFetchResult(
                  ok: true,
                  events: List<SpadaCalendarEvent>.of(liveEvents),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Consumer(
                builder: (context, ref, _) {
                  capturedRef = ref;
                  return CoursesScreen(site: site, initialCalendar: true);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(ValueKey('calendar_day_${now.day}')));
        await tester.pumpAndSettle();
        expect(find.text('Ujian Akhir Semester Live'), findsNothing);

        // Simulasikan data baru masuk dari SPADA lalu invalidate provider akademik.
        liveEvents = [
          SpadaCalendarEvent(
            id: 9901,
            siteId: site.id,
            title: 'Ujian Akhir Semester Live',
            moduleName: 'quiz',
            eventType: 'close',
            remoteCourseId: 101,
            courseName: 'Basis Data Lanjut (20261)',
            startAt: DateTime(now.year, now.month, now.day, 14, 0)
                .millisecondsSinceEpoch,
            durationMs: 3600000,
          ),
        ];
        invalidateSpadaAcademicProviders(capturedRef, site.id);
        await tester.pumpAndSettle();

        expect(find.text('Ujian Akhir Semester Live'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
