import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/presentation/widgets/course_banner_card.dart';

void main() {
  final now = DateTime.now().millisecondsSinceEpoch;

  CourseSummary makeSummary({
    required int id,
    required String fullname,
    String shortname = '26112400133-SI-A',
    String? imagePath,
    String? category = 'S1 Sistem Informasi',
    int totalTasks = 4,
    int pendingTasks = 1,
    int materialCount = 7,
    int? nextDueAt,
    String? nextDueTitle,
    AttendanceSession? openAttendance,
  }) {
    return CourseSummary(
      course: SiteCourse(
        id: 'spada:$id',
        siteId: 'spada',
        remoteCourseId: id,
        shortname: shortname,
        fullname: fullname,
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=$id',
        courseImagePath: imagePath,
        courseCategory: category,
        baselineSyncedAt: now,
      ),
      totalTasks: totalTasks,
      pendingTasks: pendingTasks,
      materialCount: materialCount,
      scheduleCount: 1,
      nextDueAt: nextDueAt,
      nextDueTitle: nextDueTitle,
      openAttendanceSession: openAttendance,
    );
  }

  group('CourseBannerCard', () {
    testWidgets(
      'ukuran kartu besar (>=200dp), judul membungkus multi-baris, tinggi optik seragam untuk 1 vs 2 baris, dan tanpa teks sesi presensi/jadwal',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final shortTitle = makeSummary(
          id: 1,
          fullname: 'Basis Data',
          shortname: '26112400133-SI-A',
          nextDueAt: now + const Duration(hours: 20).inMilliseconds,
          nextDueTitle: 'Tugas Normalisasi',
        );
        final mediumTitle = makeSummary(
          id: 2,
          fullname: 'Interaksi Manusia Komputer',
          shortname: '26112400134-SI-B',
        );
        final longTitle = makeSummary(
          id: 3,
          fullname:
              'Pengembangan Aplikasi Perangkat Bergerak Lintas Platform Berbasis Komponen Modern Semester Genap',
          shortname: '26112400135-SI-A',
          nextDueAt: now + const Duration(hours: 3).inMilliseconds,
          nextDueTitle: 'Demo Proyek Akhir',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  CourseBannerCard(
                    key: const ValueKey('short'),
                    summary: shortTitle,
                    accentColor: AppColors.accentBlue,
                    nowMs: now,
                    onTap: () {},
                  ),
                  CourseBannerCard(
                    key: const ValueKey('medium'),
                    summary: mediumTitle,
                    accentColor: AppColors.accentPurple,
                    nowMs: now,
                    onTap: () {},
                  ),
                  CourseBannerCard(
                    key: const ValueKey('long'),
                    summary: longTitle,
                    accentColor: AppColors.accentOrange,
                    nowMs: now,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final shortHeight =
            tester.getSize(find.byKey(const ValueKey('short'))).height;
        final mediumHeight =
            tester.getSize(find.byKey(const ValueKey('medium'))).height;
        final longHeight =
            tester.getSize(find.byKey(const ValueKey('long'))).height;

        // Dasar kartu besar (~2x kartu lama ~84dp -> >= 200dp).
        expect(shortHeight, greaterThanOrEqualTo(200));
        expect(mediumHeight, greaterThanOrEqualTo(200));
        // Judul sangat panjang melebar lembut tanpa overflow.
        expect(longHeight, greaterThanOrEqualTo(mediumHeight));

        // Menampilkan tugas, materi, kode matkul, dan tenggat — BUKAN sesi hadir/jadwal.
        expect(find.text('26112400133-SI-A'), findsOneWidget);
        expect(find.text('26112400134-SI-B'), findsOneWidget);
        expect(find.text('S1 Sistem Informasi'), findsNWidgets(3));
        expect(find.text('3/4 tugas'), findsNWidgets(3));
        expect(find.text('7 materi'), findsNWidgets(3));
        expect(find.textContaining('Tugas Normalisasi'), findsOneWidget);
        expect(find.textContaining('sesi hadir'), findsNothing);
        expect(find.textContaining('jadwal'), findsNothing);

        // Posisi kode shortname di bawah S1 Sistem Informasi & tidak mepet tugas/materi (>= 20dp).
        final mediumCard = find.byKey(const ValueKey('medium'));
        final catRect = tester.getRect(
          find.descendant(
            of: mediumCard,
            matching: find.text('S1 Sistem Informasi'),
          ),
        );
        final codeRect = tester.getRect(
          find.descendant(
            of: mediumCard,
            matching: find.text('26112400134-SI-B'),
          ),
        );
        final metricsRect = tester.getRect(
          find.descendant(of: mediumCard, matching: find.text('3/4 tugas')),
        );
        expect(codeRect.top, greaterThanOrEqualTo(catRect.bottom));
        // Jarak kode ke baris tugas/materi seukuran ~1 ikon tugas (12-20dp).
        expect(metricsRect.top - codeRect.bottom, greaterThanOrEqualTo(12));
        expect(metricsRect.top - codeRect.bottom, lessThanOrEqualTo(20));

        // Pada judul panjang + deadline, jarak ke baris tugas tetap >= 12dp tanpa menumpuk.
        final longCard = find.byKey(const ValueKey('long'));
        final longDeadlineRect = tester.getRect(
          find.descendant(
            of: longCard,
            matching: find.textContaining('Demo Proyek Akhir'),
          ),
        );
        final longMetricsRect = tester.getRect(
          find.descendant(of: longCard, matching: find.text('3/4 tugas')),
        );
        expect(
          longMetricsRect.top - longDeadlineRect.bottom,
          greaterThanOrEqualTo(12),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'tag semester rata kanan atas banner terpisah dari shortname & bebas overflow di layar sempit 300x640',
      (tester) async {
        tester.view.physicalSize = const Size(300, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tmpDir = Directory.systemTemp.createTempSync('course_img_test');
        addTearDown(() {
          if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
        });
        final imgFile = File('${tmpDir.path}/banner.png');
        const tinyPngB64 =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
        imgFile.writeAsBytesSync(base64Decode(tinyPngB64), flush: true);

        var tapped = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  CourseBannerCard(
                    key: const ValueKey('narrow'),
                    summary: makeSummary(
                      id: 99,
                      fullname:
                          'Keamanan Sistem Informasi dan Kriptografi Terapan',
                      shortname: '26112400199-SI-A',
                      imagePath: imgFile.path,
                      nextDueAt: now + const Duration(hours: 2).inMilliseconds,
                      nextDueTitle: 'Audit Kerentanan Web Aplikasi',
                      openAttendance: AttendanceSession(
                        id: 'att:99',
                        siteId: 'spada',
                        courseId: 'spada:99',
                        cmid: '500',
                        startAt: now,
                        endAt: now + const Duration(hours: 1).inMilliseconds,
                        description: 'Pertemuan 5',
                        canSubmitNow: true,
                        submitUrl:
                            'https://spada.upnyk.ac.id/mod/attendance/view.php?id=500',
                      ),
                    ),
                    accentColor: AppColors.accentBlue,
                    nowMs: now,
                    showSemesterTag: true,
                    onTap: () => tapped = true,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byType(Image), findsOneWidget);
        final cardRect = tester.getRect(find.byKey(const ValueKey('narrow')));
        final semFinder = find.text('Gasal 2026/2027 (20261)');
        expect(semFinder, findsOneWidget);
        final semRect = tester.getRect(semFinder);
        final presensiRect = tester.getRect(find.text('Presensi Dibuka'));

        // Semester pill berada di sisi atas banner & rata kanan kartu.
        expect(semRect.top, lessThan(cardRect.top + CourseBannerCard.bannerHeight));
        expect(semRect.right, greaterThan(cardRect.center.dx));
        expect((cardRect.right - semRect.right).abs(), lessThanOrEqualTo(28));
        // Presensi Dibuka tetap di sisi kiri tanpa bertabrakan.
        expect(presensiRect.left, lessThan(semRect.left));
        // Shortname tidak bergabung lagi dengan tag semester.
        expect(find.textContaining('26112400199-SI-A ·'), findsNothing);
        expect(find.text('26112400199-SI-A'), findsOneWidget);

        await tester.tap(find.byType(CourseBannerCard));
        await tester.pump();
        expect(tapped, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'matkul 0 tugas yg sudah tersinkron tampil 100% (meski Moodle completionProgress=0), sedangkan matkul belum disinkron atau masih punya tugas tidak pernah bocor ke 100%',
      (tester) async {
        final syncedNoTasks = CourseSummary(
          course: SiteCourse(
            id: 'spada:201',
            siteId: 'spada',
            remoteCourseId: 201,
            shortname: '26121124124210393SI-B',
            fullname: 'Desain Pengalaman Pengguna SI-B (20261)',
            semesterCode: '20261',
            viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=201',
            courseCategory: 'S1 Sistem Informasi',
            completionProgress: 0,
            baselineSyncedAt: now,
          ),
          totalTasks: 0,
          pendingTasks: 0,
          materialCount: 13,
          scheduleCount: 1,
        );
        final unsyncedCourse = CourseSummary(
          course: SiteCourse(
            id: 'spada:202',
            siteId: 'spada',
            remoteCourseId: 202,
            shortname: '26121124124210394SI-A',
            fullname: 'Mata Kuliah Belum Dipindai',
            semesterCode: '20261',
            viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=202',
            baselineSyncedAt: null,
          ),
          totalTasks: 0,
          pendingTasks: 0,
          materialCount: 0,
          scheduleCount: 0,
        );
        final activeWithTasks = makeSummary(
          id: 203,
          fullname: 'Audit TI SI-A (20261)',
          totalTasks: 5,
          pendingTasks: 5,
          materialCount: 10,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  CourseBannerCard(
                    key: const ValueKey('synced-zero'),
                    summary: syncedNoTasks,
                    accentColor: AppColors.accentPurple,
                    nowMs: now,
                    onTap: () {},
                  ),
                  CourseBannerCard(
                    key: const ValueKey('unsynced'),
                    summary: unsyncedCourse,
                    accentColor: AppColors.accentBlue,
                    nowMs: now,
                    onTap: () {},
                  ),
                  CourseBannerCard(
                    key: const ValueKey('with-tasks'),
                    summary: activeWithTasks,
                    accentColor: AppColors.accentOrange,
                    nowMs: now,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Sudah tersinkron + 0 tugas ("Belum ada tugas") -> 100% penuh.
        final zeroCard = find.byKey(const ValueKey('synced-zero'));
        expect(
          find.descendant(of: zeroCard, matching: find.text('Belum ada tugas')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: zeroCard, matching: find.text('100%')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.descendant(
                  of: zeroCard,
                  matching: find.byType(LinearProgressIndicator),
                ),
              )
              .value,
          1.0,
        );

        // 2. Belum pernah disinkron (baselineSyncedAt == null) -> JANGAN bocor ke 100%.
        final unsyncedCard = find.byKey(const ValueKey('unsynced'));
        expect(
          find.descendant(of: unsyncedCard, matching: find.text('100%')),
          findsNothing,
        );
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.descendant(
                  of: unsyncedCard,
                  matching: find.byType(LinearProgressIndicator),
                ),
              )
              .value,
          0.0,
        );

        // 3. Punya 5 tugas belum selesai -> wajib 0%, TIDAK boleh bocor 100%.
        final tasksCard = find.byKey(const ValueKey('with-tasks'));
        expect(
          find.descendant(of: tasksCard, matching: find.text('0/5 tugas')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: tasksCard, matching: find.text('0%')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: tasksCard, matching: find.text('100%')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}

