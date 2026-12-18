import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/engine/moodle/spada_parser.dart';

void main() {
  const siteId = 'site-spada';
  const baseUrl = 'https://spada.upnyk.ac.id';
  final sampleCourse = SiteCourse(
    id: SiteCourse.makeId(siteId, 53875),
    siteId: siteId,
    remoteCourseId: 53875,
    shortname: '26121124124210342SI-A',
    fullname: 'Pemrograman Aplikasi Mobile SI-A (20261)',
    semesterCode: '20261',
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=53875',
  );

  group('SpadaParser AJAX', () {
    test('parseEnrolledCoursesResponse mengekstrak matkul & kode semester', () {
      final raw = jsonEncode([
        {
          'error': false,
          'data': {
            'courses': [
              {
                'id': 53875,
                'fullname': 'Pemrograman Aplikasi Mobile SI-A (20261)',
                'shortname': '26121124124210342SI-A',
                'startdate': 1786467600,
                'enddate': 1801414799,
                'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=53875',
                'hidden': false,
              },
              {
                'id': 53007,
                'fullname': 'Manajemen Hubungan Pelanggan SI-D (20261)',
                'shortname': '26121124124210362SI-D',
                'startdate': 1786467600,
                'enddate': 1801414799,
                'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=53007',
                'hidden': true,
              },
            ],
          },
        }
      ]);

      final res = SpadaParser.parseEnrolledCoursesResponse(siteId, raw);
      expect(res.ok, isTrue);
      expect(res.authExpired, isFalse);
      expect(res.courses, hasLength(2));
      expect(res.courses[0].semesterCode, '20261');
      expect(res.courses[0].monitorEnabled, isTrue);
      expect(res.courses[1].monitorEnabled, isFalse);
    });

    test('parseEnrolledCoursesResponse mendeteksi sesi kedaluwarsa & error AJAX', () {
      final htmlRedirect = SpadaParser.parseEnrolledCoursesResponse(
        siteId,
        '<html><form id="login"></form></html>',
      );
      expect(htmlRedirect.ok, isFalse);
      expect(htmlRedirect.authExpired, isTrue);

      final ajaxErr = SpadaParser.parseEnrolledCoursesResponse(
        siteId,
        jsonEncode([
          {
            'error': true,
            'exception': {'errorcode': 'servicerequireslogin'},
          }
        ]),
      );
      expect(ajaxErr.ok, isFalse);
      expect(ajaxErr.authExpired, isTrue);
    });

    test('parseActionEventsResponse membersihkan akhiran dan mengonversi waktu', () {
      final raw = jsonEncode([
        {
          'error': false,
          'data': {
            'events': [
              {
                'id': 1454374,
                'name': 'PENGUMPULAN UAS jatuh tempo',
                'modulename': 'assign',
                'timesort': 1796662740,
                'url': 'https://spada.upnyk.ac.id/mod/assign/view.php?id=851036',
                'course': {'id': 53007},
              },
              {
                'id': 1048747,
                'name': 'Chat Pagi',
                'modulename': 'chat',
                'timesort': 1797129660,
                'url': 'https://spada.upnyk.ac.id/mod/chat/view.php?id=653358',
                'course': {'id': 38285},
              },
            ],
          },
        }
      ]);

      final events =
          SpadaParser.parseActionEventsResponse(siteId, raw, nowMs: 1000);
      expect(events, hasLength(1));
      expect(events.first.remoteCmid, '851036');
      expect(events.first.title, 'PENGUMPULAN UAS');
      expect(events.first.dueAt, 1796662740 * 1000);
      expect(events.first.category, CourseItemCategory.task);
    });
  });

  group('SpadaParser HTML & Tanggal', () {
    test('parseCourseViewHtml membuang .accesshide & memetakan kategori', () {
      const html = '''
      <ul>
        <li id="section-1" class="section main">
          <h3 class="sectionname">Mobile API</h3>
          <ul class="section">
            <li id="module-805778" class="activity attendance modtype_attendance">
              <a class="aalink" href="/mod/attendance/view.php?id=805778">
                <span class="instancename">Presensi PAM <span class="accesshide">Attendance</span></span>
              </a>
            </li>
            <li id="module-833657" class="activity resource modtype_resource">
              <a class="aalink" href="/mod/resource/view.php?id=833657">
                <span class="instancename">Modul 07 - API <span class="accesshide">File</span></span>
              </a>
            </li>
            <li id="module-837200" class="activity assign modtype_assign">
              <a class="aalink" href="https://spada.upnyk.ac.id/mod/assign/view.php?id=837200">
                <span class="instancename">Upload Tugas Akhir <span class="accesshide">Assignment</span></span>
              </a>
            </li>
            <li id="module-839000" class="activity assign modtype_assign">
              <span class="instancename">ETS Terkunci <span class="accesshide">Assignment</span></span>
            </li>
          </ul>
        </li>
      </ul>
      ''';

      final page = SpadaParser.parseCourseViewHtml(
        sampleCourse,
        html,
        baseUrl: baseUrl,
        nowMs: 1000,
      );

      expect(page.attendanceCmid, 805778);
      expect(
        page.attendanceUrl,
        'https://spada.upnyk.ac.id/mod/attendance/view.php?id=805778',
      );
      expect(page.items, hasLength(4));
      expect(page.items[1].title, 'Modul 07 - API');
      expect(page.items[1].category, CourseItemCategory.material);
      expect(page.items[1].sectionName, 'Mobile API');
      expect(page.items[2].title, 'Upload Tugas Akhir');
      expect(page.items[2].category, CourseItemCategory.task);
      expect(page.items[3].itemUrl, isNull);
    });

    test('parseAssignIndexHtml mengurai status submit, tanggal EN/ID, dan baris pemisah', () {
      const html = '''
      <table class="generaltable">
        <tbody>
          <tr>
            <td>Mobile API</td>
            <td><a href="https://spada.upnyk.ac.id/mod/assign/view.php?id=837200">Upload Tugas Akhir</a></td>
            <td>Wednesday, 28 October 2026, 10:00 PM</td>
            <td>Submitted for grading</td>
            <td>-</td>
          </tr>
          <tr><td colspan="5"></td></tr>
          <tr>
            <td></td>
            <td><a href="/mod/assign/view.php?id=837201">Upload Laporan Akhir</a></td>
            <td>Senin, 14 Desember 2026, 23.59</td>
            <td>No submission</td>
            <td>-</td>
          </tr>
        </tbody>
      </table>
      ''';

      final items = SpadaParser.parseAssignIndexHtml(
        sampleCourse,
        html,
        baseUrl: baseUrl,
        nowMs: 1000,
      );

      expect(items, hasLength(2));
      expect(items[0].remoteCmid, '837200');
      expect(items[0].isSubmitted, isTrue);
      expect(
        items[0].dueAt,
        DateTime(2026, 10, 28, 22, 0).millisecondsSinceEpoch,
      );
      expect(items[1].sectionName, 'Mobile API');
      expect(items[1].isSubmitted, isFalse);
      expect(
        items[1].dueAt,
        DateTime(2026, 12, 14, 23, 59).millisecondsSinceEpoch,
      );
    });

    test('parseAttendanceSessionsHtml mengurai rentang jam AM/PM & link Submit attendance', () {
      const html = '''
      <table class="generaltable attwidth boxaligncenter">
        <thead>
          <tr><th>Date</th><th>Description</th><th>Status</th><th>Points</th><th>Remarks</th></tr>
        </thead>
        <tbody>
          <tr>
            <td>Wed 19 Aug 2026 1PM - 1:30PM</td>
            <td>Regular class session</td>
            <td>Present</td>
            <td>2 / 2</td>
            <td>Self-recorded</td>
          </tr>
          <tr>
            <td>Mon 14 Dec 2026 7:25AM - 8AM</td>
            <td>Regular class session</td>
            <td><a href="/mod/attendance/attendance.php?sessid=99&amp;sesskey=abc">Submit attendance</a></td>
            <td>? / 2</td>
            <td></td>
          </tr>
        </tbody>
      </table>
      ''';

      final sessions = SpadaParser.parseAttendanceSessionsHtml(
        sampleCourse,
        cmid: '805778',
        html: html,
        baseUrl: baseUrl,
      );

      expect(sessions, hasLength(2));
      expect(
        sessions[0].startAt,
        DateTime(2026, 8, 19, 13, 0).millisecondsSinceEpoch,
      );
      expect(
        sessions[0].endAt,
        DateTime(2026, 8, 19, 13, 30).millisecondsSinceEpoch,
      );
      expect(sessions[0].isRecordedPresent, isTrue);
      expect(sessions[0].canSubmitNow, isFalse);

      expect(
        sessions[1].startAt,
        DateTime(2026, 12, 14, 7, 25).millisecondsSinceEpoch,
      );
      expect(
        sessions[1].endAt,
        DateTime(2026, 12, 14, 8, 0).millisecondsSinceEpoch,
      );
      expect(sessions[1].canSubmitNow, isTrue);
      expect(
        sessions[1].submitUrl,
        'https://spada.upnyk.ac.id/mod/attendance/attendance.php?sessid=99&sesskey=abc',
      );
    });

    test('parseQuizIndexHtml membaca nilai selesai, URL relatif view.php, dan deadline kuis', () {
      const html = '''
      <table class="generaltable">
        <tbody>
          <tr>
            <td>ECPTS</td>
            <td><a href="view.php?id=836607">UTS-A</a></td>
            <td>Tuesday, 13 October 2026, 1:40 PM</td>
            <td>28.00/100.00</td>
          </tr>
          <tr><td colspan="4"></td></tr>
          <tr>
            <td></td>
            <td><a href="view.php?id=836632">UTS-B</a></td>
            <td>Tuesday, 13 October 2026, 1:40 PM</td>
            <td></td>
          </tr>
        </tbody>
      </table>
      ''';

      final quizzes = SpadaParser.parseQuizIndexHtml(
        sampleCourse,
        html,
        baseUrl: baseUrl,
        nowMs: 1000,
      );

      expect(quizzes, hasLength(2));
      expect(quizzes[0].moduleType, 'quiz');
      expect(quizzes[0].remoteCmid, '836607');
      expect(
        quizzes[0].itemUrl,
        'https://spada.upnyk.ac.id/mod/quiz/view.php?id=836607',
      );
      expect(quizzes[0].isSubmitted, isTrue);
      expect(quizzes[0].submissionStatus, contains('28.00/100.00'));
      expect(
        quizzes[0].dueAt,
        DateTime(2026, 10, 13, 13, 40).millisecondsSinceEpoch,
      );

      expect(quizzes[1].remoteCmid, '836632');
      expect(quizzes[1].isSubmitted, isFalse);
      expect(quizzes[1].submissionStatus, isNull);
    });

    test('parseQuizViewAttemptHtml mendeteksi kuis selesai meski tanpa nilai', () {
      const finishedHtml = '''
      <table class="quizattemptsummary">
        <tbody>
          <tr><td>Finished<span class="statedetails">Submitted Monday, 7 September 2026</span></td><td>-</td></tr>
        </tbody>
      </table>
      ''';
      final done = SpadaParser.parseQuizViewAttemptHtml(finishedHtml);
      expect(done.isFinished, isTrue);

      const inProgressHtml = '''
      <table class="quizattemptsummary">
        <tbody>
          <tr><td>In progress</td><td>-</td></tr>
        </tbody>
      </table>
      ''';
      final ongoing = SpadaParser.parseQuizViewAttemptHtml(inProgressHtml);
      expect(ongoing.isFinished, isFalse);
    });

    test('parseEnrolledCoursesResponse past semester & fallback startdate dinamis', () {
      final pastJson = jsonEncode([
        {
          'error': false,
          'data': {
            'courses': [
              {
                'id': 41001,
                'fullname': 'Basis Data SI-A',
                'shortname': 'BD-SIA',
                'coursecategory': 'Semester 20242',
                'startdate': 1739577600,
                'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=41001',
                'hidden': false,
              },
              {
                'id': 41002,
                'fullname': 'Etika Profesi',
                'shortname': 'EP-01',
                'startdate': DateTime(2025, 9, 1).millisecondsSinceEpoch ~/ 1000,
                'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=41002',
                'hidden': false,
              },
            ],
          },
        }
      ]);

      final res = SpadaParser.parseEnrolledCoursesResponse(
        siteId,
        pastJson,
        isCurrentSemester: false,
      );
      expect(res.ok, isTrue);
      expect(res.courses, hasLength(2));
      expect(res.courses[0].semesterCode, '20242');
      expect(res.courses[0].isCurrentSemester, isFalse);
      expect(res.courses[0].monitorEnabled, isFalse);
      expect(res.courses[1].semesterCode, '20251');
      expect(
        SiteCourse.formatSemesterLabel('20251'),
        'Gasal 2025/2026 (20251)',
      );
    });

    test('decode entitas HTML nama matkul & deteksi penggantian modul Attendance serta guard halaman invalid', () {
      final rawJson = jsonEncode([
        {
          'error': false,
          'data': {
            'courses': [
              {
                'id': 51000,
                'fullname': 'Praktikum Algoritma &amp; Struktur Data (20261)',
                'shortname': 'P-ASD &amp; S1',
                'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=51000',
                'hidden': false,
              },
            ],
          },
        }
      ]);
      final parsedCourses = SpadaParser.parseEnrolledCoursesResponse(siteId, rawJson);
      expect(parsedCourses.ok, isTrue);
      expect(
        parsedCourses.courses.single.fullname,
        'Praktikum Algoritma & Struktur Data (20261)',
      );
      expect(parsedCourses.courses.single.shortname, 'P-ASD & S1');

      final courseWithOldAtt = sampleCourse.copyWith(
        attendanceCmid: 11111,
        attendanceUrl: 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=11111',
      );
      const newCourseHtml = '''
      <div id="region-main">
        <li class="section main">
          <h3 class="sectionname">Presensi Baru</h3>
          <ul>
            <li id="module-99999" class="activity attendance modtype_attendance">
              <a class="aalink" href="/mod/attendance/view.php?id=99999">
                <span class="instancename">Presensi Baru</span>
              </a>
            </li>
          </ul>
        </li>
      </div>
      ''';
      final reparsed = SpadaParser.parseCourseViewHtml(
        courseWithOldAtt,
        newCourseHtml,
        baseUrl: baseUrl,
        nowMs: 1000,
      );
      expect(reparsed.attendanceCmid, 99999);
      expect(
        reparsed.attendanceUrl,
        'https://spada.upnyk.ac.id/mod/attendance/view.php?id=99999',
      );

      expect(
        SpadaParser.isValidAttendancePageHtml(
          '<div class="alert alert-danger">Maintenance sementara</div>',
        ),
        isFalse,
      );
      expect(
        SpadaParser.isValidAttendancePageHtml(
          '<div class="attfiltercontrols">All sessions</div>',
        ),
        isTrue,
      );
    });
  });
}

