import 'package:flutter/material.dart';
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
      await tester.pumpAndSettle();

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
      await tester.pumpAndSettle();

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
}

