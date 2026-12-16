import 'dart:math' as math;
import 'dart:typed_data';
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

      // 1b. Uji langsung output murni shader (tanpa garis sutra/bentuk putih)
      //     agar kehalusan gradasi dan kemiringan ~14°..30° terverifikasi ketat.
      final pureShaderCheck = await tester.runAsync(() async {
        const w = 350.0;
        const h = 110.0;
        Future<Uint8List> renderPhase(double phase) async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, w, h));
          final sh = program.fragmentShader();
          try {
            void setCol(int idx, Color c) {
              sh.setFloat(idx, c.r);
              sh.setFloat(idx + 1, c.g);
              sh.setFloat(idx + 2, c.b);
            }
            sh.setFloat(0, w);
            sh.setFloat(1, h);
            sh.setFloat(2, phase);
            sh.setFloat(3, 0.0);
            sh.setFloat(4, 0.5);
            setCol(5, AppColors.portalTopBase);
            setCol(8, AppColors.portalWashSky);
            setCol(11, AppColors.portalWashPeriwinkle);
            setCol(14, AppColors.portalWashApricot);
            setCol(17, AppColors.portalWashBlueGlow);
            setCol(20, AppColors.surfaceCard);
            canvas.drawRect(
              const Rect.fromLTWH(0, 0, w, h),
              Paint()..shader = sh,
            );
          } finally {
            sh.dispose();
          }
          final pic = recorder.endRecording();
          final img = await pic.toImage(w.toInt(), h.toInt());
          try {
            final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
            return bd!.buffer.asUint8List();
          } finally {
            img.dispose();
            pic.dispose();
          }
        }

        var maxGradientStep = 0;
        var maxVerticalMeltStep = 0;
        var minOrange = 999;
        var minSky = 999;
        var minPeri = 999;
        var maxOrangeClusters = 0;
        final orangeXs = <double>[];
        final orangeYs = <double>[];
        for (final phase in <double>[
          0.0,
          0.125,
          0.25,
          0.375,
          0.5,
          0.625,
          0.75,
          0.875,
        ]) {
          final px = await renderPhase(phase);
          List<int> at(int x, int y) {
            final o = (y * w.toInt() + x) * 4;
            return <int>[px[o], px[o + 1], px[o + 2]];
          }
          // Kehalusan langkah demi langkah di sepanjang garis diagonal murni.
          for (var i = 1; i <= 100; i++) {
            final x0 = (10 + (w - 20) * (i - 1) / 100).round();
            final y0 = (8 + 52 * (i - 1) / 100).round();
            final x1 = (10 + (w - 20) * i / 100).round();
            final y1 = (8 + 52 * i / 100).round();
            final a = at(x0, y0);
            final b = at(x1, y1);
            for (var ch = 0; ch < 3; ch++) {
              final d = (b[ch] - a[ch]).abs();
              if (d > maxGradientStep) maxGradientStep = d;
            }
          }
          // Kehalusan peluruhan vertikal menuju putih (1 piksel demi 1 piksel)
          // agar tidak tampak seperti garis blur sempit, dan baris paling bawah
          // murni #FFFFFF.
          for (final sampleX in <int>[70, 175, 280]) {
            for (var y = 1; y < h.toInt(); y++) {
              final prev = at(sampleX, y - 1);
              final curr = at(sampleX, y);
              for (var ch = 0; ch < 3; ch++) {
                final d = (curr[ch] - prev[ch]).abs();
                if (d > maxVerticalMeltStep) maxVerticalMeltStep = d;
              }
            }
            final bottomPx = at(sampleX, h.toInt() - 1);
            expect(bottomPx[0], 255);
            expect(bottomPx[1], 255);
            expect(bottomPx[2], 255);
          }
          // Puncak tiap warna + pastikan hanya ada TEPAT 1 gugus oren kontras
          // serta oren benar-benar turun mengunjungi sisi bawah dekat gradasi putih.
          var orangeScore = -999;
          var skyScore = -999;
          var periScore = -999;
          var orangeX = 0;
          var orangeY = 0;
          var clusters = 0;
          var inOrangeCol = false;
          for (var x = 2; x < w.toInt() - 2; x += 2) {
            var colMaxOrange = -999;
            for (var y = 2; y < 82; y += 2) {
              final c = at(x, y);
              final o = c[0] - c[2];
              final s = c[1] - c[0];
              final pw = c[2] - c[1];
              if (o > colMaxOrange) colMaxOrange = o;
              if (o > orangeScore) {
                orangeScore = o;
                orangeX = x;
                orangeY = y;
              }
              if (s > skyScore) skyScore = s;
              if (pw > periScore) periScore = pw;
            }
            final isStrongOrangeCol = colMaxOrange > 50;
            if (isStrongOrangeCol && !inOrangeCol) {
              clusters++;
            }
            inOrangeCol = isStrongOrangeCol;
          }
          if (clusters > maxOrangeClusters) maxOrangeClusters = clusters;
          if (orangeScore < minOrange) minOrange = orangeScore;
          if (skyScore < minSky) minSky = skyScore;
          if (periScore < minPeri) minPeri = periScore;
          orangeXs.add(orangeX.toDouble());
          orangeYs.add(orangeY.toDouble());
        }
        final orangeTravelSpan =
            orangeXs.reduce(math.max) - orangeXs.reduce(math.min);
        final maxOrangeY = orangeYs.reduce(math.max);
        final minOrangeY = orangeYs.reduce(math.min);
        return (
          maxGradientStep: maxGradientStep,
          maxVerticalMeltStep: maxVerticalMeltStep,
          minOrange: minOrange,
          minSky: minSky,
          minPeri: minPeri,
          maxOrangeClusters: maxOrangeClusters,
          orangeTravelSpan: orangeTravelSpan,
          maxOrangeY: maxOrangeY,
          minOrangeY: minOrangeY,
        );
      });
      expect(pureShaderCheck!.maxGradientStep, lessThanOrEqualTo(8));
      // Peluruhan vertikal 1px->1px wajib ekstra halus (<= 5/255) tanpa efek garis blur.
      expect(pureShaderCheck.maxVerticalMeltStep, lessThanOrEqualTo(5));
      // Ketiga warna selalu hadir di SETIAP fase (tidak ada yang pucat/hilang).
      expect(pureShaderCheck.minOrange, greaterThan(65));
      expect(pureShaderCheck.minSky, greaterThan(35));
      expect(pureShaderCheck.minPeri, greaterThan(30));
      // WAJIB tepat 1 sorotan oren kontras (tidak pernah terpecah jadi 2).
      expect(pureShaderCheck.maxOrangeClusters, 1);
      // Area jelajah sorotan oren tunggal luas dari kiri ke kanan (> 190px dari 350px)
      // dan turun mengunjungi zona bawah dekat gradasi putih (maxOrangeY >= 56).
      expect(pureShaderCheck.orangeTravelSpan, greaterThan(190));
      expect(pureShaderCheck.maxOrangeY, greaterThanOrEqualTo(56));
      expect(pureShaderCheck.minOrangeY, lessThanOrEqualTo(36));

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
          // Sampel diagonal kiri-atas -> kanan-bawah kanopi (101 titik)
          // agar selaras dengan pita miring ~22° sekaligus cek kehalusan gradasi.
          row: <List<int>>[
            for (var i = 0; i <= 100; i++)
              pixelAt(0.04 + 0.92 * i / 100, 0.05 + 0.30 * i / 100),
          ],
        );
      }

      final p0 = await sampleAt(0.0);
      final pQ = await sampleAt(0.25);
      final pHalf = await sampleAt(0.5);
      final pTQ = await sampleAt(0.75);
      final p1 = await sampleAt(1.0);

      // Kehadiran ketiga warna & gerak mandiri sudah diuji pada output murni
      // shader di atas; di sini cukup pastikan kanopi benar-benar berwarna &
      // bervariasi di setiap fase pada render widget penuh (DPR 3.0).
      for (final p in <dynamic>[p0, pQ, pHalf, pTQ]) {
        final row = p.row as List<List<int>>;
        final rs = row.map((c) => c[0]).toList();
        final bs = row.map((c) => c[2]).toList();
        expect(rs.reduce(math.max) - rs.reduce(math.min), greaterThan(15));
        expect(row.every((c) => c[3] == 255), isTrue);
        expect(bs.reduce(math.max), greaterThan(200));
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

