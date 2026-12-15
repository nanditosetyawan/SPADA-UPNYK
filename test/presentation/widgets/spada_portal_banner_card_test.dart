import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/priority_deadline_card.dart';
import 'package:webvault/presentation/widgets/soft_components.dart';
import 'package:webvault/presentation/widgets/spada_portal_banner_card.dart';

void main() {
  testWidgets(
    'SpadaPortalBannerCard berlebar penuh, memakai Coolicons globe + perisai polos lebih kecil dari font, teks membungkus di 320dp, dan beranimasi otomatis',
    (tester) async {
      var tapped = false;

      // 1. Lebar normal HP (390dp) dengan animasi aktif sejak dibuka.
      tester.view.physicalSize = const Size(390, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            backgroundColor: AppColors.bgCanvas,
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: SpadaPortalBannerCard(
                onTap: () => tapped = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      final cardSize = tester.getSize(find.byType(SpadaPortalBannerCard));
      expect(cardSize.width, closeTo(350, 1.0));
      expect(cardSize.height, greaterThanOrEqualTo(184));

      // Tanpa bayangan drop shadow di kartu banner.
      final outerBox = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(SpadaPortalBannerCard),
          matching: find.byType(DecoratedBox),
        ).first,
      );
      final decoration = outerBox.decoration as BoxDecoration;
      expect(decoration.boxShadow, isNull);

      // Teks judul & subjudul non-bold tipis.
      final titleWidget = tester.widget<Text>(
        find.text('SPADA UPN Veteran Yogyakarta'),
      );
      final subtitleWidget = tester.widget<Text>(find.text('Portal website'));
      expect(subtitleWidget.style?.fontWeight, FontWeight.w400);
      expect(
        (subtitleWidget.style?.fontSize ?? 12.5),
        lessThan(titleWidget.style?.fontSize ?? 17),
      );

      // Tanpa ikon Material bawaan dan tanpa ikon globe di kiri; hanya perisai polos kanan atas.
      expect(find.byType(Icon), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.globe,
        ),
        findsNothing,
      );
      final shieldIcon = tester.widget<AppSvgIcon>(
        find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.shieldPlain,
        ),
      );
      expect(
        shieldIcon.size,
        lessThan(titleWidget.style?.fontSize ?? 17),
      );

      // Interaktif saat ditekan.
      await tester.tap(find.byType(SpadaPortalBannerCard));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tapped, isTrue);

      // 2. Layar sempit (320dp): judul turun baris dengan rapi tanpa overflow.
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            backgroundColor: AppColors.bgCanvas,
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: SpadaPortalBannerCard(
                onTap: () {},
                debugPhase: 0.25,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final narrowCardSize = tester.getSize(find.byType(SpadaPortalBannerCard));
      expect(narrowCardSize.width, closeTo(280, 1.0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PriorityDeadlineCard tanpa bayangan & badge, segitiga polos di kanan atas, status batas waktu di kiri atas, tanggal deadline di bawah',
    (tester) async {
      final now = DateTime(2026, 12, 15, 10, 0).millisecondsSinceEpoch;
      final dueAt = DateTime(2026, 12, 14, 23, 59).millisecondsSinceEpoch;
      final course = SiteCourse(
        id: 'c1',
        siteId: 's1',
        remoteCourseId: 1,
        shortname: 'IF-261-AT',
        fullname: 'Audit TI SI-A (20261)',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=1',
      );
      final item = CourseItem(
        id: 'i1',
        courseId: course.id,
        siteId: 's1',
        remoteCmid: '401',
        moduleType: 'assign',
        category: CourseItemCategory.task,
        title: 'Worksheet 1 (Tugas Kelompok Analisis Sistem)',
        dueAt: dueAt,
        isSubmitted: false,
        firstSeenAt: now,
        updatedAt: now,
      );

      tester.view.physicalSize = const Size(390, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            backgroundColor: AppColors.bgCanvas,
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  SpadaPortalBannerCard(onTap: () {}, debugPhase: 0.2),
                  const SizedBox(height: 16),
                  PriorityDeadlineCard(
                    entry: CourseTaskWithCourse(
                      item: item.copyWith(title: 'Tugas 1'),
                      course: course,
                      pendingCountInCourse: 1,
                    ),
                    nowMs: now,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Start width & end width kartu Deadline Prioritas harus sama persis
      // dengan kartu Portal Website meski judulnya pendek.
      final portalRect = tester.getRect(find.byType(SpadaPortalBannerCard));
      final cardRect = tester.getRect(find.byType(PriorityDeadlineCard));
      expect(cardRect.left, closeTo(portalRect.left, 0.5));
      expect(cardRect.right, closeTo(portalRect.right, 0.5));
      expect(cardRect.width, closeTo(350, 1.0));
      expect(cardRect.height, greaterThanOrEqualTo(158));

      // Tanpa bayangan & tanpa badge pil (StatusPill).
      final outerBox = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(PriorityDeadlineCard),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect((outerBox.decoration as BoxDecoration).boxShadow, isNull);
      expect(find.byType(StatusPill), findsNothing);
      expect(find.byType(CategoryBadge), findsNothing);

      // Posisi vertikal: status 'Sudah lewat...' di atas, judul + matkul turun
      // mendekati tanggal di sisi bawah.
      final statusRect = tester.getRect(find.textContaining('Sudah lewat'));
      final titleRect = tester.getRect(find.text('Tugas 1'));
      final courseRect = tester.getRect(find.text('Audit TI SI-A (20261)'));
      final dateRect = tester.getRect(find.text(formatEpochReadable(dueAt)));
      final warningRect = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.warning,
        ),
      );

      expect(statusRect.top, lessThan(titleRect.top));
      expect(titleRect.bottom, lessThan(courseRect.top));
      expect(courseRect.bottom, lessThan(dateRect.top));
      expect(
        dateRect.top - courseRect.bottom,
        lessThan(titleRect.top - statusRect.bottom),
      );
      // Ikon segitiga berada di sudut kanan atas.
      expect(warningRect.center.dx, greaterThan(cardRect.center.dx));
      expect(warningRect.top, lessThan(titleRect.top));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'GLSL shader portal_liquid_canopy.frag terkompilasi, terikat 23 uniform, mulus pada DPR 3.0, loop seamless 0==1, dan tidak bocor ke area putih bawah',
    (tester) async {
      // 1. Verifikasi program shader benar-benar termuat dari asset bundle
      //    dan seluruh 23 slot uniform (0..22) valid tanpa exception.
      final program = await tester.runAsync(
        () => ui.FragmentProgram.fromAsset('shaders/portal_liquid_canopy.frag'),
      );
      expect(program, isNotNull);
      final rawShader = program!.fragmentShader();
      addTearDown(rawShader.dispose);
      for (var i = 0; i <= 22; i++) {
        rawShader.setFloat(i, 0.5);
      }

      // 2. Uji render aktual pada devicePixelRatio 3.0 (setara vivo V2602)
      //    di beberapa fase untuk memastikan:
      //    - Kanopi atas berwarna pastel cair (bukan hitam/putih kosong)
      //    - Warna berubah halus antar fase (0.0 vs 0.50)
      //    - Fase 0.0 == Fase 1.0 (loop 100% seamless)
      //    - Bidang putih bawah (x=90%, y=80%) tetap murni #FFFFFF
      tester.view.physicalSize = const Size(390 * 3, 640 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      final boundaryKey = GlobalKey();

      Future<
          ({
            List<int> topLeftSample,
            List<int> topRightSample,
            List<int> bottomRightSample,
            List<List<int>> row,
          })> sampleAt(
        double phase,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: Padding(
                padding: const EdgeInsets.all(20),
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: SpadaPortalBannerCard(
                    onTap: () {},
                    debugPhase: phase,
                  ),
                ),
              ),
            ),
          ),
        );
        // Beri waktu async FragmentProgram.fromAsset selesai & repaint.
        await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 50),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final boundary = boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final rgba = await tester.runAsync(() async {
          final img = await boundary.toImage(pixelRatio: 3.0);
          try {
            final bytes = await img.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            return (
              width: img.width,
              height: img.height,
              data: bytes!.buffer.asUint8List(),
            );
          } finally {
            img.dispose();
          }
        });

        List<int> pixelAt(double fx, double fy) {
          final px = (rgba!.width * fx).round().clamp(0, rgba.width - 1);
          final py = (rgba.height * fy).round().clamp(0, rgba.height - 1);
          final off = (py * rgba.width + px) * 4;
          return <int>[
            rgba.data[off],
            rgba.data[off + 1],
            rgba.data[off + 2],
            rgba.data[off + 3],
          ];
        }

        return (
          // Area atas kiri (x=14%, y=20%) & atas kanan (x=86%, y=20%).
          topLeftSample: pixelAt(0.14, 0.20),
          topRightSample: pixelAt(0.86, 0.20),
          // Area kanan bawah (x=90%, y=80%) — bidang putih bebas teks.
          bottomRightSample: pixelAt(0.90, 0.80),
          // Satu baris penuh kiri->kanan (101 titik) untuk uji kehalusan gradasi.
          row: <List<int>>[
            for (var i = 0; i <= 100; i++) pixelAt(0.02 + 0.96 * i / 100, 0.15),
          ],
        );
      }

      bool isOrange(List<int> c) => c[0] - c[2] > 45;
      bool isBlue(List<int> c) => c[2] - c[0] > 30;

      final p0 = await sampleAt(0.0);
      final pQ = await sampleAt(0.25);
      final pHalf = await sampleAt(0.5);
      final pTQ = await sampleAt(0.75);
      final p1 = await sampleAt(1.0);

      // Di SETIAP fase ketiga warna selalu hadir bersamaan (tidak pernah ada
      // posisi satu warna minim/hilang) & gradasi antar-tetangga sangat halus.
      for (final p in <dynamic>[p0, pQ, pHalf, pTQ]) {
        final row = p.row as List<List<int>>;
        expect(row.any(isOrange), isTrue);
        expect(row.any(isBlue), isTrue);
        expect(
          row.any((c) => c[1] - c[0] > 8 && c[2] > 235 && c[0] < 175),
          isTrue,
          reason: 'biru muda (cyan lembut) harus selalu hadir',
        );
        final orangeShare = row.where(isOrange).length / row.length;
        final blueShare = row.where(isBlue).length / row.length;
        expect(orangeShare, greaterThan(0.12));
        expect(blueShare, greaterThan(0.25));
        // Gradasi halus: loncatan tajam hanya boleh muncul dari garis tipis
        // putih (sutra/bentuk tipis) yang menyilang baris, bukan dari warna.
        var sharp = 0;
        var worstSmooth = 0;
        for (var i = 1; i < row.length; i++) {
          for (var ch = 0; ch < 3; ch++) {
            final d = (row[i][ch] - row[i - 1][ch]).abs();
            if (d > 12) {
              sharp++;
            } else if (d > worstSmooth) {
              worstSmooth = d;
            }
          }
        }
        expect(sharp, lessThanOrEqualTo(12), reason: 'gradasi warna bertabrakan');
      }

      // Warna benar-benar bergeser antar fase.
      var moved = 0;
      for (var i = 0; i < p0.row.length; i++) {
        moved += (p0.row[i][0] - pHalf.row[i][0]).abs();
      }
      expect(moved / p0.row.length, greaterThan(8));

      // Loop seamless: fase 0.0 dan fase 1.0 identik (toleransi dither).
      for (var i = 0; i < p0.row.length; i += 10) {
        for (var ch = 0; ch < 3; ch++) {
          expect(
            (p0.row[i][ch] - p1.row[i][ch]).abs(),
            lessThanOrEqualTo(2),
          );
        }
      }

      // Area putih bawah 100% putih murni (#FFFFFF) di semua fase (tidak bocor).
      for (final sample in <List<int>>[
        p0.bottomRightSample,
        pHalf.bottomRightSample,
        p1.bottomRightSample,
      ]) {
        expect(sample[0], 255);
        expect(sample[1], 255);
        expect(sample[2], 255);
      }
      expect(tester.takeException(), isNull);
    },
  );
}

