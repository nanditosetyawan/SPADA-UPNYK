import 'dart:convert';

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
import 'package:webvault/presentation/widgets/soft_components.dart';
import 'package:webvault/presentation/widgets/spada_skeleton.dart';
import 'package:webvault/presentation/widgets/spada_sync_dialog.dart';

class _MemVault extends SecureVaultService {
  _MemVault({this.config = const AppSecurityConfig()});

  final AppSecurityConfig config;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async => config;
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

    test('mengklasifikasikan warna akses terakhir <=24 jam hijau, hari merah, lama abu-abu',
        () {
      expect(
        CourseParticipant.classifyLastAccessRecency('now'),
        ParticipantActivityRecency.recent,
      );
      expect(
        CourseParticipant.classifyLastAccessRecency('3 mins 14 secs'),
        ParticipantActivityRecency.recent,
      );
      expect(
        CourseParticipant.classifyLastAccessRecency('1 hour 4 mins'),
        ParticipantActivityRecency.recent,
      );
      expect(
        CourseParticipant.classifyLastAccessRecency('23 hours 59 mins'),
        ParticipantActivityRecency.recent,
      );
      expect(
        CourseParticipant.classifyLastAccessRecency('3 days 7 hours'),
        ParticipantActivityRecency.moderate,
      );
      expect(
        CourseParticipant.classifyLastAccessRecency('14 days'),
        ParticipantActivityRecency.moderate,
      );
      expect(
        CourseParticipant.classifyLastAccessRecency('15 days 18 hours'),
        ParticipantActivityRecency.stale,
      );
      expect(
        CourseParticipant.classifyLastAccessRecency('2 months 3 days'),
        ParticipantActivityRecency.stale,
      );
      expect(
        CourseParticipant.classifyLastAccessRecency('Never'),
        ParticipantActivityRecency.stale,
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
    testWidgets(
        'CourseGradesScreen merender feedback netral anti-slop, expand halus teks panjang, bingkai gambar min/max + lightbox tanpa redirect web, & refresh nyata',
        (tester) async {
      tester.view.physicalSize = const Size(340, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1x1 PNG valid untuk menguji bingkai gambar feedback & lightbox tanpa jaringan.
      final tinyPng = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      const feedbackImgUrl =
          'https://spada.upnyk.ac.id/pluginfile.php/1188752/grade/feedback/7876094/image.png';

      final site = SpadaPreset.createProfile(id: 'spada-grade-ui');
      const course = SiteCourse(
        id: 'spada-grade-ui:51365',
        siteId: 'spada-grade-ui',
        remoteCourseId: 51365,
        shortname: '261211',
        fullname: 'Praktikum Algoritma &amp; Struktur Data SI-A (20261)',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=51365',
      );

      const longFeedback =
          'Tambahkan variabel total untuk menampung jumlah seluruh mahasiswa agar data lama tidak tertimpa ketika proses input ulang dijalankan berulang kali di fungsi utama.';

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
            title: 'Tugas Struct',
            kind: CourseGradeRowKind.item,
            level: 2,
            moduleType: 'assign',
            itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=901',
            calculatedWeight: '30.00 %',
            grade: '92.00',
            range: '0 - 100',
            percentage: '92.00 %',
            feedback: longFeedback,
            contributionToCourseTotal: '27.60 %',
          ),
          CourseGradeRow(
            id: 'r2',
            title: 'Hasil Akhir',
            kind: CourseGradeRowKind.item,
            level: 2,
            moduleType: 'assign',
            itemUrl: 'https://spada.upnyk.ac.id/mod/assign/view.php?id=902',
            calculatedWeight: '20.00 %',
            grade: '-',
            range: '0 - 100',
            percentage: '-',
            feedbackImageUrls: <String>[feedbackImgUrl],
            contributionToCourseTotal: '-',
          ),
          CourseGradeRow(
            id: 'r3',
            title: 'Unggah Tugas 1',
            kind: CourseGradeRowKind.item,
            level: 2,
            moduleType: 'assign',
            calculatedWeight: '10.00 %',
            grade: '-',
            range: '0 - 100',
            percentage: '-',
            contributionToCourseTotal: '-',
          ),
        ],
      );

      var gradeFetchCount = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            courseGradesProvider((
              site: site,
              remoteCourseId: course.remoteCourseId,
              courseName: course.fullname,
            )).overrideWith(
              (ref) async {
                gradeFetchCount++;
                return CourseGradeFetchResult(ok: true, report: report);
              },
            ),
            spadaAuthImageBytesProvider((site: site, url: feedbackImgUrl))
                .overrideWith((ref) async => tinyPng),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CourseGradesScreen(site: site, course: course),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Subjudul HTML terdekode bersih (tidak ada &amp; mentah).
      expect(find.text('Nilai Mata Kuliah'), findsOneWidget);
      expect(
        find.text('Praktikum Algoritma & Struktur Data SI-A (20261)'),
        findsOneWidget,
      );
      expect(find.textContaining('&amp;'), findsNothing);
      expect(find.text('91.00'), findsOneWidget);
      expect(find.text('Tugas Struct'), findsOneWidget);
      expect(find.text('30.00 %'), findsOneWidget);
      expect(find.text('27.60 %'), findsOneWidget);

      // 2. Kotak feedback memakai warna netral (bgCanvas), bukan biru mencolok (infoBg).
      final feedbackContainer = tester.widget<Container>(
        find.byKey(const ValueKey<String>('grade_feedback_box_r1')),
      );
      final feedbackDeco = feedbackContainer.decoration! as BoxDecoration;
      expect(feedbackDeco.color, AppColors.bgCanvas);
      expect(feedbackDeco.color, isNot(AppColors.infoBg));

      // 3. Feedback panjang terpotong 2 baris lalu mengembang halus saat diketuk.
      final toggleFinder =
          find.byKey(const ValueKey<String>('grade_feedback_toggle_r1'));
      expect(toggleFinder, findsOneWidget);
      final collapsedHeight = tester
          .getSize(find.byKey(const ValueKey<String>('grade_feedback_box_r1')))
          .height;
      await tester.tap(toggleFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      final midHeight = tester
          .getSize(find.byKey(const ValueKey<String>('grade_feedback_box_r1')))
          .height;
      expect(midHeight, greaterThan(collapsedHeight));
      await tester.pumpAndSettle();
      final expandedHeight = tester
          .getSize(find.byKey(const ValueKey<String>('grade_feedback_box_r1')))
          .height;
      expect(expandedHeight, greaterThan(midHeight));

      // Ketuk ulang menutup kembali ke tinggi ringkas.
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      final recollapsedHeight = tester
          .getSize(find.byKey(const ValueKey<String>('grade_feedback_box_r1')))
          .height;
      expect((recollapsedHeight - collapsedHeight).abs(), lessThanOrEqualTo(1.0));

      // 4. Gambar feedback memiliki tinggi terikat [72..92], fit contain, dan ketuk buka lightbox (bukan web).
      final imgFinder = find.byKey(
        ValueKey<String>('grade_feedback_image_${feedbackImgUrl.hashCode}'),
      );
      await tester.scrollUntilVisible(
        imgFinder,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final imgFrameSize = tester.getSize(imgFinder);
      expect(imgFrameSize.height, greaterThanOrEqualTo(72.0));
      expect(imgFrameSize.height, lessThanOrEqualTo(92.0));
      final previewImage = tester.widget<Image>(
        find.descendant(of: imgFinder, matching: find.byType(Image)),
      );
      expect(previewImage.fit, BoxFit.contain);

      await tester.tap(imgFinder);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('grade_feedback_lightbox_image')),
        findsOneWidget,
      );
      expect(find.text('Buka Aktivitas di SPADA'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey<String>('grade_feedback_lightbox_close')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('grade_feedback_lightbox_image')),
        findsNothing,
      );

      // 5. Kartu tanpa feedback tampil bersih tanpa teks berulang di kartu daftar.
      await tester.scrollUntilVisible(
        find.text('Unggah Tugas 1'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Feedback: Belum ada catatan dosen'), findsNothing);

      // Ketuk item nilai membuka sheet detail (bukan langsung WebView).
      await tester.tap(find.text('Unggah Tugas 1'));
      await tester.pumpAndSettle();
      expect(
        find.text('Belum ada feedback dari dosen untuk item penilaian ini.'),
        findsOneWidget,
      );
      Navigator.of(tester.element(find.text('Unggah Tugas 1').first)).pop();
      await tester.pumpAndSettle();

      // 6. Tombol refresh kanan atas memuat ulang provider nilai secara nyata.
      expect(gradeFetchCount, 1);
      await tester.tap(find.byTooltip('Muat ulang nilai dari SPADA'));
      await tester.pumpAndSettle();
      expect(gradeFetchCount, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'CourseParticipantsScreen memakai PillSearchBar, segmen anti-slop angka terpilih saja, warna akses, dan lightbox foto kotak',
        (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1x1 PNG valid untuk menguji lightbox foto profil tanpa jaringan.
      final tinyPng = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      const dosenAvatarF1 =
          'https://spada.upnyk.ac.id/pluginfile.php/3679/user/icon/trema/f1?rev=4693';
      const dosenAvatarF3 =
          'https://spada.upnyk.ac.id/pluginfile.php/3679/user/icon/trema/f3?rev=4693';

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
        totalFound: 3,
        fetchedAt: 1700000000000,
        participants: const <CourseParticipant>[
          CourseParticipant(
            userId: 332,
            rawName: 'Juwairiah Juwairiah',
            displayName: 'Juwairiah',
            avatarUrl: dosenAvatarF1,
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
          CourseParticipant(
            userId: 32610,
            rawName: 'Luri Ayudia Anjani',
            displayName: 'Luri Ayudia Anjani',
            roles: <String>['Student'],
            lastAccess: '25 days 2 hours',
          ),
        ],
      );

      var partFetchCount = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            courseParticipantsProvider((
              site: site,
              remoteCourseId: course.remoteCourseId,
              courseName: course.fullname,
            )).overrideWith(
              (ref) async {
                partFetchCount++;
                return CourseParticipantsFetchResult(ok: true, report: report);
              },
            ),
            spadaAuthImageBytesProvider((site: site, url: dosenAvatarF1))
                .overrideWith((ref) async => tinyPng),
            spadaAuthImageBytesProvider((site: site, url: dosenAvatarF3))
                .overrideWith((ref) async => tinyPng),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: CourseParticipantsScreen(site: site, course: course),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Partisipan menyembunyikan kode semester `(20261)` di subjudul & refresh memuat ulang data.
      expect(find.text('Audit TI SI-A'), findsOneWidget);
      expect(find.textContaining('(20261)'), findsNothing);

      // Search bar identik dengan Home (`PillSearchBar`).
      expect(find.byType(PillSearchBar), findsOneWidget);
      expect(find.text('Partisipan'), findsOneWidget);
      expect(find.text('Juwairiah'), findsOneWidget);
      expect(find.text('Alif Shatrya Timurlangit'), findsOneWidget);

      // Angka filter hanya tampil di segmen terpilih (`Semua` = 3), bukan di `Dosen` / `Mahasiswa`.
      expect(find.byKey(const ValueKey<String>('seg_count_Semua_3')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('seg_count_Dosen_1')), findsNothing);
      expect(find.byKey(const ValueKey<String>('seg_count_Mahasiswa_2')), findsNothing);

      // Warna status akses terakhir: <=24j hijau, hari merah, lama abu-abu.
      final recentTxt = tester.widget<Text>(find.text('1 jam 4 menit lalu'));
      expect(recentTxt.style?.color, AppColors.deadlineSuccessText);
      final moderateTxt = tester.widget<Text>(find.text('3 hari 7 jam lalu'));
      expect(moderateTxt.style?.color, AppColors.dangerFg);

      // Ketuk foto profil -> membuka lightbox kotak tanpa frame + tombol silang.
      await tester.tap(find.byKey(const ValueKey<String>('participant_avatar_332')));
      await tester.pumpAndSettle();
      final imgRect = tester.getRect(
        find.byKey(const ValueKey<String>('avatar_lightbox_image')),
      );
      expect((imgRect.width - imgRect.height).abs(), lessThanOrEqualTo(1.0));
      await tester.tap(find.byKey(const ValueKey<String>('avatar_lightbox_close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('avatar_lightbox_image')), findsNothing);

      // Pindah ke segmen `Dosen`: angka muncul di `Dosen` dan hilang dari `Semua`.
      await tester.tap(find.byKey(const ValueKey<String>('role_seg_teacher')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('seg_count_Dosen_1')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('seg_count_Semua_3')), findsNothing);
      expect(find.text('Juwairiah'), findsOneWidget);
      expect(find.text('Alif Shatrya Timurlangit'), findsNothing);

      // Tombol refresh di kanan atas benar-benar memanggil ulang provider partisipan.
      expect(partFetchCount, 1);
      await tester.tap(find.byTooltip('Muat ulang partisipan dari SPADA'));
      await tester.pumpAndSettle();
      expect(partFetchCount, 2);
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

    testWidgets(
        'AttendanceHubScreen memisahkan Jadwal Pengingat aktif dan Rekam Jejak (<N> Total) saat Semua Semester aktif',
        (tester) async {
      tester.view.physicalSize = const Size(390, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now().millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-rekam-jejak')
          .copyWith(authStatus: AuthStatus.active);
      final activeCourse = SiteCourse(
        id: 'spada-rekam-jejak:1',
        siteId: site.id,
        remoteCourseId: 1,
        shortname: 'MK1',
        fullname: 'Audit TI SI-A (20261)',
        semesterCode: '20261',
        isCurrentSemester: true,
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=1',
        baselineSyncedAt: now,
      );
      final pastCourse1 = SiteCourse(
        id: 'spada-rekam-jejak:2',
        siteId: site.id,
        remoteCourseId: 2,
        shortname: 'MK2',
        fullname: 'Arsitektur SI/TI Perusahaan SI-B (20252)',
        semesterCode: '20252',
        isCurrentSemester: false,
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=2',
        baselineSyncedAt: now,
      );
      final pastCourse2 = SiteCourse(
        id: 'spada-rekam-jejak:3',
        siteId: site.id,
        remoteCourseId: 3,
        shortname: 'MK3',
        fullname: 'Manajemen Proses Bisnis SI-B (20252)',
        semesterCode: '20252',
        isCurrentSemester: false,
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=3',
        baselineSyncedAt: now,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(
              _MemVault(
                config: const AppSecurityConfig(showAllSemesters: true),
              ),
            ),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Dito',
              ),
            ),
            courseSummariesProvider((siteId: site.id, currentOnly: false))
                .overrideWith(
              (ref) async => <CourseSummary>[
                CourseSummary(
                  course: activeCourse,
                  totalTasks: 0,
                  pendingTasks: 0,
                  materialCount: 2,
                  scheduleCount: 1,
                ),
                CourseSummary(
                  course: pastCourse1,
                  totalTasks: 0,
                  pendingTasks: 0,
                  materialCount: 5,
                  scheduleCount: 0,
                ),
                CourseSummary(
                  course: pastCourse2,
                  totalTasks: 0,
                  pendingTasks: 0,
                  materialCount: 4,
                  scheduleCount: 0,
                ),
              ],
            ),
            siteAttendanceSessionsProvider(site.id).overrideWith(
              (ref) async => const <AttendanceSessionWithCourse>[],
            ),
            siteSchedulesProvider(site.id).overrideWith(
              (ref) async => <AttendanceScheduleWithCourse>[
                AttendanceScheduleWithCourse(
                  course: activeCourse,
                  schedule: AttendanceSchedule(
                    id: 'sch-active',
                    siteId: site.id,
                    courseId: activeCourse.id,
                    weekday: 1,
                    startMinute: 450,
                    endMinute: 570,
                    leadMinutes: 5,
                    isEnabled: true,
                  ),
                ),
              ],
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
        find.text('Rekam Jejak'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Jadwal Pengingat'), findsOneWidget);
      expect(find.text('1 aktif'), findsOneWidget);
      expect(find.text('Rekam Jejak'), findsOneWidget);
      expect(find.text('2 Total'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'CoursesScreen mengganti tombol kanan atas jadi sortir dengan pop-up 4 opsi dan mengurutkan kartu',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now().millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-sort-dl')
          .copyWith(authStatus: AuthStatus.active);
      final course = SiteCourse(
        id: 'spada-sort-dl:1',
        siteId: site.id,
        remoteCourseId: 1,
        shortname: 'MK1',
        fullname: 'Audit TI SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=1',
        baselineSyncedAt: now,
      );

      final dueDec10 = DateTime(2026, 12, 10, 23, 59).millisecondsSinceEpoch;
      final dueDec11 = DateTime(2026, 12, 11, 23, 59).millisecondsSinceEpoch;
      final taskDec10 = CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 4,
        item: CourseItem(
          id: 't-d10',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '99',
          moduleType: 'assign',
          category: CourseItemCategory.task,
          title: 'Overdue Tanggal 10',
          dueAt: dueDec10,
          firstSeenAt: now,
          updatedAt: now,
        ),
      );
      final taskDec11 = CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 4,
        item: CourseItem(
          id: 't-d11',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '100',
          moduleType: 'assign',
          category: CourseItemCategory.task,
          title: 'Overdue Tanggal 11',
          dueAt: dueDec11,
          firstSeenAt: now,
          updatedAt: now,
        ),
      );
      final taskAlpha = CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 4,
        item: CourseItem(
          id: 't-a',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '101',
          moduleType: 'assign',
          category: CourseItemCategory.task,
          title: 'Analisis Awal',
          dueAt: now + const Duration(hours: 6).inMilliseconds,
          firstSeenAt: now,
          updatedAt: now,
        ),
      );
      final taskZeta = CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 4,
        item: CourseItem(
          id: 't-z',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '102',
          moduleType: 'assign',
          category: CourseItemCategory.task,
          title: 'Zeta Laporan Akhir',
          dueAt: now + const Duration(hours: 48).inMilliseconds,
          firstSeenAt: now,
          updatedAt: now,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            academicRepositoryProvider
                .overrideWithValue(_StubAcademicRepo(<SiteCourse>[course])),
            secureVaultProvider.overrideWithValue(_MemVault()),
            siteTasksProvider((siteId: site.id, currentOnly: true)).overrideWith(
              (ref) async => <CourseTaskWithCourse>[
                taskZeta,
                taskDec11,
                taskAlpha,
                taskDec10,
              ],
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

      // Default Prioritas: overdue terlama (tgl 10) berada paling atas di atas tgl 11.
      expect(
        tester.getTopLeft(find.text('Overdue Tanggal 10')).dy,
        lessThan(tester.getTopLeft(find.text('Overdue Tanggal 11')).dy),
      );

      // Tombol kanan atas adalah tombol sortir dengan 4 label ringkas.
      expect(find.byKey(const ValueKey<String>('deadline_sort_button')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('deadline_sort_button')));
      await tester.pumpAndSettle();

      expect(find.text('A ke Z'), findsOneWidget);
      expect(find.text('Z ke A'), findsOneWidget);
      expect(find.text('Terbaru'), findsOneWidget);
      expect(find.text('Terlama'), findsOneWidget);
      expect(find.text('Terbaru ke Terlama'), findsNothing);
      expect(find.text('Terlama ke Terbaru'), findsNothing);

      // Pilih Z ke A -> `Zeta Laporan Akhir` naik di atas `Analisis Awal`.
      await tester.tap(find.text('Z ke A'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Zeta Laporan Akhir')).dy,
        lessThan(tester.getTopLeft(find.text('Analisis Awal')).dy),
      );

      // Pilih Terlama -> `Analisis Awal` (+6j) naik di atas `Zeta Laporan Akhir` (+48j).
      await tester.tap(find.byKey(const ValueKey<String>('deadline_sort_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terlama'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Analisis Awal')).dy,
        lessThan(tester.getTopLeft(find.text('Zeta Laporan Akhir')).dy),
      );

      // Pilih Terbaru -> `Zeta Laporan Akhir` (+48j) paling atas, di atas `Overdue Tanggal 10`.
      await tester.tap(find.byKey(const ValueKey<String>('deadline_sort_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terbaru'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Zeta Laporan Akhir')).dy,
        lessThan(tester.getTopLeft(find.text('Overdue Tanggal 10')).dy),
      );

      // Lepas filter dengan mengetuk ulang opsi aktif -> kembali ke urutan Prioritas awal.
      await tester.tap(find.byKey(const ValueKey<String>('deadline_sort_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terbaru'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Overdue Tanggal 10')).dy,
        lessThan(tester.getTopLeft(find.text('Zeta Laporan Akhir')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Overdue Tanggal 10')).dy,
        lessThan(tester.getTopLeft(find.text('Overdue Tanggal 11')).dy),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
