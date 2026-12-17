import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/course_grade_item.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_participant.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/engine/moodle/spada_parser.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/attendance_hub_screen.dart';
import 'package:webvault/presentation/screens/course_grades_screen.dart';
import 'package:webvault/presentation/screens/course_participants_screen.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/widgets/course_banner_card.dart';
import 'package:webvault/presentation/widgets/priority_deadline_card.dart';
import 'package:webvault/presentation/widgets/spada_skeleton.dart';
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

void main() {
  group('deduplicateSpadaDisplayName', () {
    test('menyingkat nama ganda bawaan SPADA persis separuh tanpa salah potong',
        () {
      expect(
        deduplicateSpadaDisplayName(
          'ABELYO GIDHEONI GINTING M ABELYO GIDHEONI GINTING M',
        ),
        'ABELYO GIDHEONI GINTING M',
      );
      expect(
        deduplicateSpadaDisplayName(
          'Alif Shatrya Timurlangit Alif Shatrya Timurlangit',
        ),
        'Alif Shatrya Timurlangit',
      );
      expect(
        deduplicateSpadaDisplayName('AYU HANIFA AYU HANIFA'),
        'AYU HANIFA',
      );
      expect(
        deduplicateSpadaDisplayName('Juwairiah Juwairiah'),
        'Juwairiah',
      );
      expect(
        deduplicateSpadaDisplayName('ANDI JOKO Andi Joko'),
        'Andi Joko',
      );
    });

    test('tidak menyentuh nama yang sudah diperbaiki pemilik akun', () {
      expect(
        deduplicateSpadaDisplayName('Luri Ayudia Anjani'),
        'Luri Ayudia Anjani',
      );
      expect(
        deduplicateSpadaDisplayName('Grandis Nur Azizah'),
        'Grandis Nur Azizah',
      );
      expect(
        deduplicateSpadaDisplayName('DIMAS FEBRYANSYAH AL GHIFFARY'),
        'DIMAS FEBRYANSYAH AL GHIFFARY',
      );
      expect(
        deduplicateSpadaDisplayName('SYAHRUL ALFIANSYAH'),
        'SYAHRUL ALFIANSYAH',
      );
      expect(
        deduplicateSpadaDisplayName('Dr. Budi Santoso, S.Kom.'),
        'Dr. Budi Santoso, S.Kom.',
      );
      expect(
        deduplicateSpadaDisplayName('Andi Joko Putra'),
        'Andi Joko Putra',
      );
    });
  });

  group('SpadaParser.parseGradesHtml', () {
    test('mengurai semua kolom resmi Moodle termasuk feedback teks & gambar', () {
      const sampleHtml = '''
      <html><body>
      <table class="boxaligncenter generaltable user-grade">
        <thead>
          <tr>
            <th id="itemname" class="header column-itemname" colspan="2">Grade item</th>
            <th id="weight" class="header column-weight">Calculated weight</th>
            <th id="grade" class="header column-grade">Grade</th>
            <th id="range" class="header column-range">Range</th>
            <th id="percentage" class="header column-percentage">Percentage</th>
            <th id="feedback" class="header column-feedback">Feedback</th>
            <th id="contributiontocoursetotal" class="header column-contributiontocoursetotal">Contribution to course total</th>
          </tr>
        </thead>
        <tbody>
          <tr>
            <th id="cat_100" colspan="8" class="level1 category">Audit TI SI-A</th>
          </tr>
          <tr>
            <th id="row_1_1" class="level2 item">
              <a class="gradeitemheader" href="/mod/assign/view.php?id=901">
                <img class="icon itemicon" alt="Assignment" src="/theme/image.php/trema/assign/1/icon">Tugas 1 Audit
              </a>
            </th>
            <td class="column-weight">25.00 %</td>
            <td class="column-grade">90.00</td>
            <td class="column-range">0&ndash;100</td>
            <td class="column-percentage">90.00 %</td>
            <td class="column-feedback"><p dir="ltr">tambahkan var total<br />agar rapi</p></td>
            <td class="column-contributiontocoursetotal">22.50 %</td>
          </tr>
          <tr>
            <th id="row_2_1" class="level2 item">
              <span class="gradeitemheader">
                <img class="icon itemicon" alt="Quiz" src="/theme/image.php/trema/quiz/1/icon">Kuiz 2 (Manual)
              </span>
            </th>
            <td class="column-weight">0.00 %<br>( Empty )</td>
            <td class="column-grade">-</td>
            <td class="column-range">0&ndash;100</td>
            <td class="column-percentage">-</td>
            <td class="column-feedback">&nbsp;</td>
            <td class="column-contributiontocoursetotal">-</td>
          </tr>
          <tr>
            <th id="row_3_1" class="level2 item">
              <a class="gradeitemheader" href="/mod/assign/view.php?id=903">
                <img class="icon itemicon" alt="Assignment" src="/theme/image.php/trema/assign/1/icon">Tugas Screenshot
              </a>
            </th>
            <td class="column-weight">10.00 %</td>
            <td class="column-grade">85.00</td>
            <td class="column-range">0&ndash;100</td>
            <td class="column-percentage">85.00 %</td>
            <td class="column-feedback"><p><img src="https://spada.upnyk.ac.id/pluginfile.php/1188752/grade/feedback/7876094/image.png" class="img-fluid" /></p></td>
            <td class="column-contributiontocoursetotal">8.50 %</td>
          </tr>
          <tr>
            <th id="row_total" class="level1 baggt">
              <span class="gradeitemheader">Course total</span>
            </th>
            <td class="column-weight">-</td>
            <td class="column-grade">88.50</td>
            <td class="column-range">0&ndash;100</td>
            <td class="column-percentage">88.50 %</td>
            <td class="column-feedback">&nbsp;</td>
            <td class="column-contributiontocoursetotal">-</td>
          </tr>
        </tbody>
      </table>
      </body></html>
      ''';

      final report = SpadaParser.parseGradesHtml(
        51365,
        'Audit TI SI-A',
        sampleHtml,
        nowMs: 1700000000000,
      );

      expect(report.gradeItems.length, 3);
      expect(report.gradedItemCount, 2);
      expect(report.feedbackCount, 2);
      expect(report.courseTotal?.grade, '88.50');
      expect(report.courseTotal?.percentage, '88.50 %');
      expect(report.courseTotal?.percentageRatio, closeTo(0.885, 0.001));

      final first = report.gradeItems[0];
      expect(first.title, 'Tugas 1 Audit');
      expect(first.moduleType, 'assign');
      expect(first.itemUrl, 'https://spada.upnyk.ac.id/mod/assign/view.php?id=901');
      expect(first.calculatedWeight, '25.00 %');
      expect(first.weightIsEmpty, isFalse);
      expect(first.range, '0 - 100');
      expect(first.feedback, 'tambahkan var total\nagar rapi');
      expect(first.contributionToCourseTotal, '22.50 %');

      final second = report.gradeItems[1];
      expect(second.title, 'Kuiz 2 (Manual)');
      expect(second.itemUrl, isNull);
      expect(second.calculatedWeight, '0.00 %');
      expect(second.weightIsEmpty, isTrue);
      expect(second.hasScore, isFalse);
      expect(second.hasFeedback, isFalse);

      final third = report.gradeItems[2];
      expect(third.hasFeedback, isTrue);
      expect(third.feedback, isNull);
      expect(
        third.feedbackImageUrls,
        <String>[
          'https://spada.upnyk.ac.id/pluginfile.php/1188752/grade/feedback/7876094/image.png',
        ],
      );
    });
  });

  group('SpadaParser.parseParticipantsHtml', () {
    test('membedakan foto profil kustom vs default dan membersihkan nama ganda',
        () {
      const sampleHtml = '''
      <html><body>
        <p data-region="participant-count">3 participants found</p>
        <table id="participants">
          <thead>
            <tr>
              <th>First name / Surname</th>
              <th>Roles</th>
              <th>Groups</th>
              <th>Last access to course</th>
            </tr>
          </thead>
          <tbody>
            <tr>
              <th class="cell c0">
                <a href="https://spada.upnyk.ac.id/user/view.php?id=332&amp;course=51365">
                  <img class="userpicture" src="https://spada.upnyk.ac.id/pluginfile.php/3679/user/icon/trema/f2?rev=4693" />
                  Juwairiah Juwairiah
                </a>
              </th>
              <td class="cell c1">Teacher</td>
              <td class="cell c2">No groups</td>
              <td class="cell c3">1 hour 4 mins</td>
            </tr>
            <tr>
              <th class="cell c0">
                <a href="https://spada.upnyk.ac.id/user/view.php?id=32609&amp;course=51365">
                  <img class="userpicture defaultuserpic" src="https://spada.upnyk.ac.id/theme/image.php/trema/core/1796682662/u/f2" />
                  Alif Shatrya Timurlangit Alif Shatrya Timurlangit
                </a>
              </th>
              <td class="cell c1">Student</td>
              <td class="cell c2">Kelompok 1, Kelas A</td>
              <td class="cell c3">3 days 7 hours</td>
            </tr>
            <tr>
              <th class="cell c0">
                <a href="https://spada.upnyk.ac.id/user/view.php?id=32706&amp;course=51365">
                  <img class="userpicture" src="https://spada.upnyk.ac.id/pluginfile.php/990056/user/icon/trema/f2?rev=9302986" />
                  Muhammad Titan Deannova
                </a>
              </th>
              <td class="cell c1">Student</td>
              <td class="cell c2">No groups</td>
              <td class="cell c3">Never</td>
            </tr>
            <tr class="emptyrow"><td colspan="4"></td></tr>
          </tbody>
        </table>
      </body></html>
      ''';

      final report = SpadaParser.parseParticipantsHtml(
        51365,
        'Audit TI SI-A',
        sampleHtml,
        nowMs: 1700000000000,
      );

      expect(report.totalFound, 3);
      expect(report.participants.length, 3);
      expect(report.teacherCount, 1);
      expect(report.studentCount, 2);

      final dosen = report.participants[0];
      expect(dosen.userId, 332);
      expect(dosen.displayName, 'Juwairiah');
      expect(dosen.isTeacher, isTrue);
      expect(dosen.roleLabel, 'Dosen');
      expect(dosen.hasCustomAvatar, isTrue);
      expect(
        dosen.avatarUrl,
        'https://spada.upnyk.ac.id/pluginfile.php/3679/user/icon/trema/f1?rev=4693',
      );
      expect(dosen.groupLabel, 'Tanpa grup');
      expect(dosen.lastAccessLabel, '1 jam 4 menit lalu');

      final mhs1 = report.participants[1];
      expect(mhs1.displayName, 'Alif Shatrya Timurlangit');
      expect(mhs1.hasCustomAvatar, isFalse);
      expect(mhs1.avatarUrl, isNull);
      expect(mhs1.groups, <String>['Kelompok 1', 'Kelas A']);
      expect(mhs1.lastAccessLabel, '3 hari 7 jam lalu');

      final mhs2 = report.participants[2];
      expect(mhs2.displayName, 'Muhammad Titan Deannova');
      expect(mhs2.hasCustomAvatar, isTrue);
      expect(mhs2.lastAccessLabel, 'Belum pernah akses');
    });
  });

  group('CourseGradesScreen & CourseParticipantsScreen (300x640 narrow-safe)',
      () {
    testWidgets('CourseGradesScreen merender total, bobot, kontribusi & feedback',
        (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final site = SpadaPreset.createProfile(id: 'spada-grade-ui');
      const course = SiteCourse(
        id: 'spada-grade-ui:51365',
        siteId: 'spada-grade-ui',
        remoteCourseId: 51365,
        shortname: '261211',
        fullname: 'Audit TI SI-A (20261)',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=51365',
      );

      final report = CourseGradeReport(
        courseId: 51365,
        courseName: course.fullname,
        fetchedAt: 1700000000000,
        courseTotal: const CourseGradeRow(
          id: 'total',
          title: 'Course total',
          kind: CourseGradeRowKind.courseTotal,
          level: 1,
          grade: '91.00',
          range: '0 - 100',
          percentage: '91.00 %',
        ),
        rows: const <CourseGradeRow>[
          CourseGradeRow(
            id: 'r1',
            title: 'Tugas Audit ISO 25010',
            kind: CourseGradeRowKind.item,
            level: 2,
            moduleType: 'assign',
            calculatedWeight: '30.00 %',
            grade: '92.00',
            range: '0 - 100',
            percentage: '92.00 %',
            feedback: 'Analisis sangat rapi dan lengkap.',
            contributionToCourseTotal: '27.60 %',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            courseGradesProvider((
              site: site,
              remoteCourseId: course.remoteCourseId,
              courseName: course.fullname,
            )).overrideWith(
              (ref) async => CourseGradeFetchResult(ok: true, report: report),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CourseGradesScreen(site: site, course: course),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nilai Mata Kuliah'), findsOneWidget);
      expect(find.text('91.00'), findsOneWidget);
      expect(find.text('Tugas Audit ISO 25010'), findsOneWidget);
      expect(find.text('30.00 %'), findsOneWidget);
      expect(find.text('27.60 %'), findsOneWidget);
      expect(find.text('Feedback Dosen'), findsOneWidget);
      expect(find.text('Analisis sangat rapi dan lengkap.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'CourseParticipantsScreen menampilkan filter peran & pencarian bersih di 300x640',
        (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final site = SpadaPreset.createProfile(id: 'spada-part-ui');
      const course = SiteCourse(
        id: 'spada-part-ui:51365',
        siteId: 'spada-part-ui',
        remoteCourseId: 51365,
        shortname: '261211',
        fullname: 'Audit TI SI-A (20261)',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=51365',
      );

      final report = CourseParticipantsReport(
        courseId: 51365,
        courseName: course.fullname,
        totalFound: 2,
        fetchedAt: 1700000000000,
        participants: const <CourseParticipant>[
          CourseParticipant(
            userId: 332,
            rawName: 'Juwairiah Juwairiah',
            displayName: 'Juwairiah',
            roles: <String>['Teacher'],
            lastAccess: '1 hour 4 mins',
          ),
          CourseParticipant(
            userId: 32609,
            rawName: 'Alif Shatrya Timurlangit Alif Shatrya Timurlangit',
            displayName: 'Alif Shatrya Timurlangit',
            roles: <String>['Student'],
            groups: <String>['Kelompok 2'],
            lastAccess: '3 days 7 hours',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            courseParticipantsProvider((
              site: site,
              remoteCourseId: course.remoteCourseId,
              courseName: course.fullname,
            )).overrideWith(
              (ref) async =>
                  CourseParticipantsFetchResult(ok: true, report: report),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CourseParticipantsScreen(site: site, course: course),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Partisipan'), findsOneWidget);
      expect(find.text('Juwairiah'), findsOneWidget);
      expect(find.text('Alif Shatrya Timurlangit'), findsOneWidget);
      expect(find.text('Dosen (1)'), findsOneWidget);
      expect(find.text('Mahasiswa (1)'), findsOneWidget);
      expect(find.text('Kelompok 2'), findsOneWidget);

      await tester.tap(find.text('Dosen (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Juwairiah'), findsOneWidget);
      expect(find.text('Alif Shatrya Timurlangit'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('1-by-1 live progressive skeletons during background sync', () {
    tearDown(SpadaSyncSessionManager.resetForTest);

    testWidgets(
        'Home menampilkan 1 skeleton dulu lalu 1 kartu + 1 skeleton dan berhenti di batas 2 deadline',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now().millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-stream-home')
          .copyWith(authStatus: AuthStatus.active);
      final course1 = SiteCourse(
        id: 'spada-stream-home:1',
        siteId: site.id,
        remoteCourseId: 1,
        shortname: 'MK1',
        fullname: 'Audit TI SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=1',
        baselineSyncedAt: now,
      );
      final course2Pending = SiteCourse(
        id: 'spada-stream-home:2',
        siteId: site.id,
        remoteCourseId: 2,
        shortname: 'MK2',
        fullname: 'Etika Profesi TI SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=2',
        baselineSyncedAt: null,
      );
      CourseTaskWithCourse makeTask(int n) => CourseTaskWithCourse(
            course: course1,
            pendingCountInCourse: 2,
            item: CourseItem(
              id: 'st-$n',
              siteId: site.id,
              courseId: course1.id,
              remoteCmid: '${10 + n}',
              moduleType: 'assign',
              category: CourseItemCategory.task,
              title: 'Tugas Live $n',
              dueAt: now + Duration(hours: n * 6).inMilliseconds,
              firstSeenAt: now,
              updatedAt: now,
            ),
          );

      SpadaSyncSessionManager.isRunning.value = true;

      // Tahap 1: 1 deadline masuk & 1 matkul selesai (+ 1 matkul masih dipindai).
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVault()),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Dito',
              ),
            ),
            courseSummariesProvider((siteId: site.id, currentOnly: true))
                .overrideWith(
              (ref) async => <CourseSummary>[
                CourseSummary(
                  course: course1,
                  totalTasks: 2,
                  pendingTasks: 2,
                  materialCount: 4,
                  scheduleCount: 1,
                ),
                CourseSummary(
                  course: course2Pending,
                  totalTasks: 0,
                  pendingTasks: 0,
                  materialCount: 0,
                  scheduleCount: 0,
                ),
              ],
            ),
            siteTasksProvider((siteId: site.id, currentOnly: true)).overrideWith(
              (ref) async => <CourseTaskWithCourse>[makeTask(1)],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Scaffold(body: HomeScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PriorityDeadlineCard), findsOneWidget);
      expect(find.byType(DeadlineCardSkeleton), findsOneWidget);
      final homeScroll = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byType(CourseBannerCardSkeleton),
        220,
        scrollable: homeScroll,
      );
      await tester.pumpAndSettle();
      expect(find.byType(CourseBannerCard), findsOneWidget);
      expect(find.byType(CourseBannerCardSkeleton), findsOneWidget);

      // Tahap 2: 2 deadline sudah terisi -> skeleton deadline di Home langsung berhenti (0).
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey<String>('home-stream-stage-2'),
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVault()),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Dito',
              ),
            ),
            courseSummariesProvider((siteId: site.id, currentOnly: true))
                .overrideWith(
              (ref) async => <CourseSummary>[
                CourseSummary(
                  course: course1,
                  totalTasks: 2,
                  pendingTasks: 2,
                  materialCount: 4,
                  scheduleCount: 1,
                ),
                CourseSummary(
                  course: course2Pending,
                  totalTasks: 0,
                  pendingTasks: 0,
                  materialCount: 0,
                  scheduleCount: 0,
                ),
              ],
            ),
            siteTasksProvider((siteId: site.id, currentOnly: true)).overrideWith(
              (ref) async => <CourseTaskWithCourse>[makeTask(1), makeTask(2)],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Scaffold(body: HomeScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Deadline Prioritas'),
        -220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.byType(PriorityDeadlineCard), findsNWidgets(2));
      expect(find.byType(DeadlineCardSkeleton), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'CoursesScreen (Lihat Deadline) tetap tampilkan 1 skeleton ekor setelah 2 tugas saat sync berjalan',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now().millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-stream-sub')
          .copyWith(authStatus: AuthStatus.active);
      final course = SiteCourse(
        id: 'spada-stream-sub:1',
        siteId: site.id,
        remoteCourseId: 1,
        shortname: 'MK1',
        fullname: 'Audit TI SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=1',
        baselineSyncedAt: now,
      );
      CourseTaskWithCourse makeTask(int n) => CourseTaskWithCourse(
            course: course,
            pendingCountInCourse: 3,
            item: CourseItem(
              id: 'sub-$n',
              siteId: site.id,
              courseId: course.id,
              remoteCmid: '${20 + n}',
              moduleType: 'assign',
              category: CourseItemCategory.task,
              title: 'Tugas Lengkap $n',
              dueAt: now + Duration(hours: n * 6).inMilliseconds,
              firstSeenAt: now,
              updatedAt: now,
            ),
          );

      SpadaSyncSessionManager.isRunning.value = true;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            academicRepositoryProvider
                .overrideWithValue(_StubAcademicRepo(<SiteCourse>[course])),
            secureVaultProvider.overrideWithValue(_MemVault()),
            siteTasksProvider((siteId: site.id, currentOnly: true)).overrideWith(
              (ref) async => <CourseTaskWithCourse>[makeTask(1), makeTask(2)],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: CoursesScreen(site: site),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PriorityDeadlineCard), findsNWidgets(2));
      expect(find.byType(DeadlineCardSkeleton), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'AttendanceHubScreen menampilkan jadwal 1-per-1 + 1 skeleton ekor saat sync masih memindai matkul lain',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now().millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-stream-att')
          .copyWith(authStatus: AuthStatus.active);
      final courseReady = SiteCourse(
        id: 'spada-stream-att:1',
        siteId: site.id,
        remoteCourseId: 1,
        shortname: 'MK1',
        fullname: 'Audit TI SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=1',
        baselineSyncedAt: now,
      );
      final coursePending = SiteCourse(
        id: 'spada-stream-att:2',
        siteId: site.id,
        remoteCourseId: 2,
        shortname: 'MK2',
        fullname: 'Etika Profesi TI SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=2',
        baselineSyncedAt: null,
      );
      final sched = AttendanceScheduleWithCourse(
        course: courseReady,
        schedule: AttendanceSchedule(
          id: 'sch-1',
          siteId: site.id,
          courseId: courseReady.id,
          weekday: 1,
          startMinute: 450,
          endMinute: 570,
          leadMinutes: 5,
          isEnabled: true,
        ),
      );

      SpadaSyncSessionManager.isRunning.value = true;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVault()),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Dito',
              ),
            ),
            courseSummariesProvider((siteId: site.id, currentOnly: true))
                .overrideWith(
              (ref) async => <CourseSummary>[
                CourseSummary(
                  course: courseReady,
                  totalTasks: 0,
                  pendingTasks: 0,
                  materialCount: 1,
                  scheduleCount: 1,
                ),
                CourseSummary(
                  course: coursePending,
                  totalTasks: 0,
                  pendingTasks: 0,
                  materialCount: 0,
                  scheduleCount: 0,
                ),
              ],
            ),
            siteAttendanceSessionsProvider(site.id).overrideWith(
              (ref) async => const <AttendanceSessionWithCourse>[],
            ),
            siteSchedulesProvider(site.id).overrideWith(
              (ref) async => <AttendanceScheduleWithCourse>[sched],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Scaffold(body: AttendanceHubScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byType(AttendanceScheduleCardSkeleton),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Audit TI SI-A (20261)'), findsOneWidget);
      expect(find.text('Etika Profesi TI SI-A (20261)'), findsNothing);
      expect(find.byType(AttendanceScheduleCardSkeleton), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
