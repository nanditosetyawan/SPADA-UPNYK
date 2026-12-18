import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_grade_item.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_participant.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/screens/course_detail_screen.dart';
import 'package:webvault/presentation/screens/course_grades_screen.dart';
import 'package:webvault/presentation/screens/course_participants_screen.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/course_banner_card.dart';
import 'package:webvault/presentation/widgets/priority_deadline_card.dart';
import 'package:webvault/presentation/widgets/soft_components.dart';
import 'package:webvault/presentation/widgets/task_manual_done_button.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';

class _MemVault extends SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig();
}

void main() {
  testWidgets(
    'CourseDetailScreen menghapus toggle pantau & pengaturan notif per matkul, menampilkan tahun ajaran di bawah kode, & aman di 300x640',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-detail-test');
      final course = SiteCourse(
        id: 'spada-detail-test:101',
        siteId: site.id,
        remoteCourseId: 101,
        shortname: '26121124124210403SI-A',
        fullname: 'Audit TI SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=101',
        attendanceUrl: 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=9',
        baselineSyncedAt: now,
      );

      final detail = CourseDetailData(
        course: course,
        items: <CourseItem>[
          CourseItem(
            id: 't1',
            siteId: site.id,
            courseId: course.id,
            remoteCmid: '10',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'Worksheet 1 Audit Sistem Informasi',
            dueAt: now + const Duration(hours: 12).inMilliseconds,
            firstSeenAt: now,
            updatedAt: now,
          ),
          CourseItem(
            id: 'm1',
            siteId: site.id,
            courseId: course.id,
            remoteCmid: '11',
            moduleType: 'resource',
            category: CourseItemCategory.material,
            title: 'Slide Pertemuan 1',
            sectionName: 'Pertemuan 1',
            firstSeenAt: now,
            updatedAt: now,
          ),
          CourseItem(
            id: 'm2',
            siteId: site.id,
            courseId: course.id,
            remoteCmid: '12',
            moduleType: 'url',
            category: CourseItemCategory.material,
            title: 'Referensi ISO 25010',
            sectionName: 'Pertemuan 2',
            firstSeenAt: now,
            updatedAt: now,
          ),
        ],
        sessions: <AttendanceSession>[
          AttendanceSession(
            id: 's1',
            siteId: site.id,
            courseId: course.id,
            cmid: '9',
            startAt: now - 3600000,
            endAt: now - 1800000,
            description: 'Pertemuan 1',
            statusText: 'Hadir',
          ),
        ],
        schedules: const <AttendanceSchedule>[],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            courseDetailProvider(course.id).overrideWith((ref) async => detail),
            courseGradesProvider((
              site: site,
              remoteCourseId: course.remoteCourseId,
              courseName: course.fullname,
            )).overrideWith(
              (ref) async => CourseGradeFetchResult(
                ok: true,
                report: CourseGradeReport(
                  courseId: course.remoteCourseId,
                  courseName: course.fullname,
                  rows: const <CourseGradeRow>[],
                  fetchedAt: now,
                ),
              ),
            ),
            courseParticipantsProvider((
              site: site,
              remoteCourseId: course.remoteCourseId,
              courseName: course.fullname,
            )).overrideWith(
              (ref) async => CourseParticipantsFetchResult(
                ok: true,
                report: CourseParticipantsReport(
                  courseId: course.remoteCourseId,
                  courseName: course.fullname,
                  participants: const <CourseParticipant>[],
                  totalFound: 0,
                  fetchedAt: now,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CourseDetailScreen(site: site, courseId: course.id),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Tidak ada lagi tombol pantau notifikasi, pengaturan notif per matkul,
      // tombol fisik TaskManualDoneButton, ExpansionTile, atau ListTile bawaan.
      expect(find.text('Pantau notifikasi matkul ini'), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(find.byType(ListTile), findsNothing);
      expect(find.byType(TaskManualDoneButton), findsNothing);
      expect(find.text('Presensi & Nada Notifikasi Matkul'), findsNothing);
      expect(find.text('Tambah Jadwal Mingguan'), findsNothing);
      expect(find.text('Deteksi dari SPADA'), findsNothing);
      expect(find.textContaining('Ingat sebelum buka'), findsNothing);
      expect(find.textContaining('Semester 20261'), findsNothing);

      // Tahun ajaran tampil bersih di bawah kode matkul (bukan di kanannya).
      final codeRect = tester.getRect(find.text('26121124124210403SI-A'));
      final yearRect = tester.getRect(find.text('Gasal 2026/2027'));
      expect(yearRect.top, greaterThanOrEqualTo(codeRect.bottom));
      expect((yearRect.left - codeRect.left).abs(), lessThanOrEqualTo(1.0));

      // Konten utama hadir: Halaman Matkul pakai bookOpen, Sesi Presensi SPADA
      // tanpa angka dalam kurung, dan heading Tugas & Kuis hanya belum selesai.
      expect(find.text('Halaman Matkul'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.bookOpen,
        ),
        findsOneWidget,
      );
      expect(find.text('Buka Presensi'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('course_detail_grades_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('course_detail_participants_btn')), findsOneWidget);
      expect(find.text('Nilai'), findsOneWidget);
      expect(find.text('Partisipan'), findsOneWidget);
      expect(find.text('Sesi Presensi SPADA'), findsOneWidget);
      expect(find.text('Sesi Presensi SPADA (1)'), findsNothing);

      // Ketuk akordeon sesi presensi kustom untuk membuka daftar sesi berikon.
      await tester.tap(find.text('Sesi Presensi SPADA'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Pertemuan 1'), findsOneWidget);
      expect(find.text('Hadir'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is AppSvgIcon &&
              w.asset == AppIcons.wavyCheck &&
              w.color == AppColors.deadlineSuccessIcon,
        ),
        findsAtLeastNWidgets(1),
      );

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('Tugas & Kuis (1 belum selesai)'),
        140,
        scrollable: scrollable,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Tugas & Kuis (1 belum selesai)'), findsOneWidget);
      // Penanda dalam kurung memakai font DMMono yang lebih kecil dari judul.
      final tasksRichText = tester.widget<Text>(
        find.text('Tugas & Kuis (1 belum selesai)'),
      );
      final tasksMetaSpan =
          (tasksRichText.textSpan! as TextSpan).children!.last as TextSpan;
      expect(tasksMetaSpan.style?.fontFamily, AppTextStyles.metaTagFamily);
      expect(tasksMetaSpan.style?.fontSize, lessThan(14));
      expect(find.textContaining('total'), findsNothing);
      expect(find.byType(PriorityDeadlineCard), findsOneWidget);
      expect(find.text('Worksheet 1 Audit Sistem Informasi'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Referensi ISO 25010'),
        180,
        scrollable: scrollable,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Materi Kuliah (2)'), findsOneWidget);
      // Setiap materi berada di kartu individualnya sendiri tanpa tambahan teks.
      expect(
        find.byKey(const ValueKey<String>('detail_material_card_m1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('detail_material_card_m2')),
        findsOneWidget,
      );
      final matGap = tester
              .getTopLeft(
                find.byKey(const ValueKey<String>('detail_material_card_m2')),
              )
              .dy -
          tester
              .getBottomLeft(
                find.byKey(const ValueKey<String>('detail_material_card_m1')),
              )
              .dy;
      expect(matGap, closeTo(6.0, 0.5));
      expect(
        find.ancestor(
          of: find.text('Materi Kuliah (2)'),
          matching: find.byType(SoftCard),
        ),
        findsNothing,
      );
      expect(find.text('Slide Pertemuan 1'), findsOneWidget);
      expect(find.text('Referensi ISO 25010'), findsOneWidget);
      expect(find.text('Pertemuan 1'), findsWidgets);
      expect(find.textContaining('Tautan'), findsNothing);
      expect(find.textContaining('URL'), findsNothing);
      expect(find.textContaining('Berkas'), findsNothing);
      expect(find.textContaining('RESOURCE'), findsNothing);

      // Gulir kembali ke atas dan uji navigasi ke Nilai & Partisipan.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('course_detail_grades_btn')),
        -220,
        scrollable: scrollable,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.byKey(const ValueKey<String>('course_detail_grades_btn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(CourseGradesScreen), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(CourseGradesScreen),
          matching: find.byTooltip('Kembali'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();

      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('course_detail_participants_btn')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('course_detail_participants_btn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(CourseParticipantsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeScreen Deadline Prioritas dibatasi maks 2 kartu besar individual dengan judul membungkus & nama matkul penuh',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-home-dl').copyWith(
        authStatus: AuthStatus.active,
      );
      final course = SiteCourse(
        id: 'spada-home-dl:1',
        siteId: site.id,
        remoteCourseId: 1,
        shortname: '26121124124210362SI-D',
        fullname: 'Rekayasa Kebutuhan Perangkat Lunak',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=1',
        baselineSyncedAt: now,
      );

      CourseTaskWithCourse makeTask(int n, String title, int dueOffsetMs) =>
          CourseTaskWithCourse(
            course: course,
            pendingCountInCourse: 3,
            item: CourseItem(
              id: 'task-$n',
              siteId: site.id,
              courseId: course.id,
              remoteCmid: '${100 + n}',
              moduleType: 'assign',
              category: CourseItemCategory.task,
              title: title,
              dueAt: now + dueOffsetMs,
              firstSeenAt: now,
              updatedAt: now,
            ),
          );

      final tasks = <CourseTaskWithCourse>[
        makeTask(
          1,
          'Worksheet 1 (Tugas Kelompok Analisis Kebutuhan Pengguna Lengkap)',
          -const Duration(hours: 12).inMilliseconds,
        ),
        makeTask(
          2,
          'Worksheet 2 (Tugas Kelompok Validasi Spesifikasi Sistem)',
          -const Duration(hours: 6).inMilliseconds,
        ),
        makeTask(
          3,
          'Worksheet 3 (Tidak Boleh Muncul Karena Maksimal 2)',
          -const Duration(hours: 2).inMilliseconds,
        ),
      ];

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
                .overrideWith((ref) async => const <CourseSummary>[]),
            siteTasksProvider((siteId: site.id, currentOnly: true))
                .overrideWith((ref) async => tasks),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child ?? const SizedBox.shrink(),
            ),
            home: const Scaffold(body: HomeScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Deadline Prioritas'), findsOneWidget);
      expect(find.text('Tugas Mendekati Tenggat'), findsNothing);
      expect(find.text('Lihat'), findsWidgets);

      // Maksimal 2 kartu ditampilkan.
      expect(
        find.text(
          'Worksheet 1 (Tugas Kelompok Analisis Kebutuhan Pengguna Lengkap)',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Worksheet 2 (Tugas Kelompok Validasi Spesifikasi Sistem)'),
        findsOneWidget,
      );
      expect(
        find.text('Worksheet 3 (Tidak Boleh Muncul Karena Maksimal 2)'),
        findsNothing,
      );

      // Menampilkan nama mata kuliah (bukan kode 261211...), tanpa label StatusPill, & Sudah lewat tidak terpotong.
      expect(find.text('Rekayasa Kebutuhan Perangkat Lunak'), findsNWidgets(2));
      expect(find.textContaining('26121124124210362SI-D'), findsNothing);
      expect(find.textContaining('Sudah lewat'), findsNWidgets(2));
      expect(find.text('Lewat'), findsNothing);
      expect(find.text('Segera'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CourseDetailScreen menyembunyikan penanda (0 belum selesai) saat semua tugas sudah selesai/ditutup',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-detail-done');
      final course = SiteCourse(
        id: 'spada-detail-done:202',
        siteId: site.id,
        remoteCourseId: 202,
        shortname: '26121124124210633SI-A',
        fullname: 'Integrasi Aplikasi Korporasi SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=202',
        baselineSyncedAt: now,
      );

      final detail = CourseDetailData(
        course: course,
        items: <CourseItem>[
          CourseItem(
            id: 'done-1',
            siteId: site.id,
            courseId: course.id,
            remoteCmid: '501',
            moduleType: 'assign',
            category: CourseItemCategory.task,
            title: 'ETS',
            isSubmitted: true,
            submissionStatus: 'closed',
            firstSeenAt: now,
            updatedAt: now,
          ),
        ],
        sessions: const <AttendanceSession>[],
        schedules: const <AttendanceSchedule>[],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            courseDetailProvider(course.id).overrideWith((ref) async => detail),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CourseDetailScreen(site: site, courseId: course.id),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Tugas & Kuis'), findsOneWidget);
      expect(find.text('ETS'), findsOneWidget);
      expect(find.textContaining('0 belum selesai'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CourseDetailScreen dan CourseGradesScreen mempertahankan warna ungu matkul dari Home & menghapus latar persen total nilai',
    (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final site = SpadaPreset.createProfile(id: 'spada-color-test');
      final course0 = SiteCourse(
        id: 'spada-color-test:100',
        siteId: site.id,
        remoteCourseId: 100,
        shortname: 'IF-100',
        fullname: 'Audit TI SI-A (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=100',
        baselineSyncedAt: now,
      );
      // remoteCourseId = 105 (% 5 == 0 -> biru bila pakai modulo ID, harus ungu sesuai index 1 di Home!)
      final course1Purple = SiteCourse(
        id: 'spada-color-test:105',
        siteId: site.id,
        remoteCourseId: 105,
        shortname: 'IF-105',
        fullname: 'Desain Pengalaman Pengguna SI-B (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=105',
        baselineSyncedAt: now,
      );
      final summaries = <CourseSummary>[
        CourseSummary(
          course: course0,
          totalTasks: 1,
          pendingTasks: 0,
          materialCount: 1,
          scheduleCount: 0,
        ),
        CourseSummary(
          course: course1Purple,
          totalTasks: 0,
          pendingTasks: 0,
          materialCount: 13,
          scheduleCount: 0,
        ),
      ];
      final detail = CourseDetailData(
        course: course1Purple,
        items: const <CourseItem>[],
        sessions: const <AttendanceSession>[],
        schedules: const <AttendanceSchedule>[],
      );
      final gradeReport = CourseGradeReport(
        courseId: course1Purple.remoteCourseId,
        courseName: course1Purple.fullname,
        fetchedAt: now,
        courseTotal: const CourseGradeRow(
          id: 'total',
          title: 'Course total',
          kind: CourseGradeRowKind.courseTotal,
          level: 1,
          grade: '100.00',
          range: '0 - 100',
          percentage: '100.00 %',
        ),
        rows: const <CourseGradeRow>[
          CourseGradeRow(
            id: 'r1',
            title: 'Presensi Kuliah',
            kind: CourseGradeRowKind.item,
            level: 2,
            moduleType: 'attendance',
            calculatedWeight: '100.00 %',
            grade: '100.00',
            range: '0 - 100',
            percentage: '100.00 %',
            contributionToCourseTotal: '100.00 %',
          ),
        ],
      );

      final activeSite = site.copyWith(authStatus: AuthStatus.active);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(_MemVault()),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: activeSite,
                isLoggedIn: true,
              ),
            ),
            courseSummariesProvider(
              (siteId: site.id, currentOnly: true),
            ).overrideWith((ref) async => summaries),
            courseDetailProvider(course1Purple.id)
                .overrideWith((ref) async => detail),
            courseGradesProvider((
              site: activeSite,
              remoteCourseId: course1Purple.remoteCourseId,
              courseName: course1Purple.fullname,
            )).overrideWith(
              (ref) async => CourseGradeFetchResult(
                ok: true,
                report: gradeReport,
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CourseDetailScreen(
              site: site,
              courseId: course1Purple.id,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final canopy = tester.widget<CourseCoverCanopy>(
        find.byType(CourseCoverCanopy),
      );
      expect(canopy.accentColor, AppColors.accentPurple);

      // Buka Nilai -> hero card total nilai ikut ungu tanpa latar kotak di 100.00 %.
      await tester.tap(find.byKey(const ValueKey('course_detail_grades_btn')));
      await tester.pumpAndSettle();
      expect(find.byType(CourseGradesScreen), findsOneWidget);

      final progress = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(
        (progress.valueColor as AlwaysStoppedAnimation<Color>).value,
        AppColors.accentPurple,
      );

      final pctFinder = find.byKey(
        const ValueKey<String>('grade_total_percentage_text'),
      );
      expect(pctFinder, findsOneWidget);
      final pctText = tester.widget<Text>(pctFinder);
      expect(pctText.style?.color, AppColors.accentPurpleFg);
      // Pastikan tidak ada Container ber-background infoBg membungkus angka persen total nilai.
      expect(
        find.ancestor(
          of: pctFinder,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).color == AppColors.infoBg,
          ),
        ),
        findsNothing,
      );
    },
  );
}

