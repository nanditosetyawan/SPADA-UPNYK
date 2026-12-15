import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/floating_dynamic_island_navbar.dart';

void main() {
  List<DynamicIslandNavItem> sampleItems(String rightLabel, bool loggedIn) => [
        const DynamicIslandNavItem(
          label: 'Home',
          outlineIcon: AppIcons.navHomeOutline,
          fillIcon: AppIcons.navHomeFill,
        ),
        const DynamicIslandNavItem(
          label: 'Presensi',
          outlineIcon: AppIcons.navAttendanceOutline,
          fillIcon: AppIcons.navAttendanceFill,
        ),
        const DynamicIslandNavItem(
          label: 'Layanan',
          outlineIcon: AppIcons.navServicesOutline,
          fillIcon: AppIcons.navServicesFill,
        ),
        DynamicIslandNavItem(
          label: rightLabel,
          outlineIcon:
              loggedIn ? AppIcons.navProfileOutline : AppIcons.navLoginOutline,
          fillIcon:
              loggedIn ? AppIcons.navProfileFill : AppIcons.navLoginFill,
        ),
      ];

  testWidgets('render 4 tab, transisi Login -> username, dan target >= 44dp',
      (tester) async {
    var activeIndex = 0;
    var loggedIn = false;
    var rightLabel = 'Login';

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          return MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: FloatingDynamicIslandNavbar(
                  items: sampleItems(rightLabel, loggedIn),
                  currentIndex: activeIndex,
                  onTap: (idx) => setState(() => activeIndex = idx),
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Presensi'), findsOneWidget);
    expect(find.text('Layanan'), findsOneWidget);
    expect(find.text('Login'), findsOneWidget);

    // Pastikan setiap tombol memenuhi tinggi & lebar sentuh minimal 44dp (R-03).
    for (final label in ['Home', 'Presensi', 'Layanan', 'Login']) {
      final inkWell = find.ancestor(
        of: find.text(label),
        matching: find.byType(InkWell),
      );
      final size = tester.getSize(inkWell);
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));
    }

    // Uji perpindahan ke pojok kanan (edge spring) lalu ke tengah (middle spring).
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();
    expect(activeIndex, 3);

    await tester.tap(find.text('Presensi'));
    await tester.pumpAndSettle();
    expect(activeIndex, 1);

    // Uji pembaruan dinamis label kanan menjadi username setelah login.
    loggedIn = true;
    rightLabel = '123220001';
    final stateObj = tester.state<State>(find.byType(StatefulBuilder));
    // ignore: invalid_use_of_protected_member
    stateObj.setState(() {});
    await tester.pumpAndSettle();
    expect(find.text('123220001'), findsOneWidget);
    expect(find.text('Login'), findsNothing);
  });

  testWidgets('menghormati MediaQuery disableAnimations dan layar sempit 320px',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var index = 0;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (ctx, setState) => Align(
                alignment: Alignment.bottomCenter,
                child: FloatingDynamicIslandNavbar(
                  items: sampleItems('mahasiswa_panjang_sekali', true),
                  currentIndex: index,
                  onTap: (v) => setState(() => index = v),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('mahasiswa_panjang_sekali'));
    await tester.pump();
    expect(index, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'mengetuk ulang tab yang sudah aktif memicu animasi kenyal jelly kontinu sampai kembali ke skala 1.0',
      (tester) async {
    var activeIndex = 3;

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          return MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: FloatingDynamicIslandNavbar(
                  items: sampleItems('Profile', true),
                  currentIndex: activeIndex,
                  onTap: (idx) => setState(() => activeIndex = idx),
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    Transform activePillTransform() {
      final pill = find.byKey(const ValueKey<String>('navbar-active-jelly-pill'));
      return tester.widget<Transform>(
        find.descendant(of: pill, matching: find.byType(Transform)).first,
      );
    }

    // Skala awal tenang: sx = 1.0, sy = 1.0.
    final rest = activePillTransform();
    expect(rest.transform.storage[0], closeTo(1.0, 0.001));
    expect(rest.transform.storage[5], closeTo(1.0, 0.001));

    // Ketuk ulang "Profile" saat sudah berada di "Profile" -> langsung squashes melebar & memendek.
    await tester.tap(find.text('Profile'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    final squash = activePillTransform();
    expect(squash.transform.storage[0], greaterThan(1.05));
    expect(squash.transform.storage[5], lessThan(0.95));

    // Lanjut ~185ms lagi (total ~275ms) -> fase pantulan meninggi/memantul halus.
    await tester.pump(const Duration(milliseconds: 185));
    final rebound = activePillTransform();
    expect(rebound.transform.storage[0], lessThan(1.0));
    expect(rebound.transform.storage[5], greaterThan(1.0));

    // Ketuk lagi di tengah animasi (rapid double-tap) -> tetap mulus tanpa error & kembali ke 1.0 saat selesai.
    await tester.tap(find.text('Profile'));
    await tester.pump();
    final midCarry = activePillTransform();
    expect((midCarry.transform.storage[0] - rebound.transform.storage[0]).abs(), lessThan(0.05));

    await tester.pumpAndSettle();
    final settled = activePillTransform();
    expect(settled.transform.storage[0], closeTo(1.0, 0.001));
    expect(settled.transform.storage[5], closeTo(1.0, 0.001));
    expect(tester.takeException(), isNull);
  });
}

