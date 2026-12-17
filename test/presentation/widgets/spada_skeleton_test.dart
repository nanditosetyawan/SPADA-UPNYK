import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/presentation/widgets/spada_skeleton.dart';

void main() {
  group('SpadaSkeleton shimmer layouts (300x640 narrow-safe & reducedMotion)', () {
    for (final entry in <String, Widget>{
      'HomePageSkeleton': const HomePageSkeleton(),
      'AttendancePageSkeleton': const AttendancePageSkeleton(),
      'ProfilePageSkeleton': const ProfilePageSkeleton(),
      'DeadlineListSkeleton': const DeadlineListSkeleton(),
      'CourseDetailPageSkeleton': const CourseDetailPageSkeleton(),
    }.entries) {
      testWidgets('${entry.key} merender bersih tanpa overflow di 300x640',
          (tester) async {
        tester.view.physicalSize = const Size(300, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: entry.value,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SpadaShimmer), findsAtLeastNWidgets(1));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
