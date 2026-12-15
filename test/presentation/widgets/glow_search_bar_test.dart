import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/glow_search_bar.dart';

void main() {
  group('GlowSearchBar ("05 GLOW" 5-Layer Optical Bloom)', () {
    testWidgets(
      'idle putih bersih, fokus-in 310ms dengan glow semi-transparan berdenyut, fokus-out 220ms berhenti bersih, dan stabilitas 100% diam',
      (tester) async {
        tester.view.physicalSize = const Size(300, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ctrl = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(() {
          ctrl.dispose();
          focusNode.dispose();
        });

        String changedText = '';
        String submittedText = '';
        var voiceCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: Column(
                children: [
                  const SizedBox(height: 40),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: GlowSearchBar(
                      controller: ctrl,
                      focusNode: focusNode,
                      hintText: 'Search',
                      onChanged: (v) => changedText = v,
                      onSubmitted: (v) => submittedText = v,
                      onClear: () => ctrl.clear(),
                      onVoiceSearch: () => voiceCalls++,
                    ),
                  ),
                  const Expanded(child: SizedBox.expand()),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Bebas clipping: Stack memakai Clip.none & OuterGlowPainter di luar ClipRRect.
        final stack = tester.widget<Stack>(
          find.byKey(const ValueKey<String>('glow-search-bar-stack')),
        );
        expect(stack.clipBehavior, Clip.none);
        expect(
          find.ancestor(
            of: find.byKey(const ValueKey<String>('glow-search-outer-painter')),
            matching: find.byType(ClipRRect),
          ),
          findsNothing,
        );
        expect(
          find.ancestor(
            of: find.byKey(const ValueKey<String>('glow-search-inner-painter')),
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );

        // 2. Idle state di latar terang: kapsul putih & ikon gelap kontras tinggi.
        final searchIconFinder = find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.search,
        );
        final micIconFinder = find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.micFill,
        );
        expect(searchIconFinder, findsOneWidget);
        expect(micIconFinder, findsOneWidget);
        expect(
          tester.widget<AppSvgIcon>(searchIconFinder).color,
          GlowSearchColors.lightBgForegroundIdle,
        );
        expect(
          tester.widget<AppSvgIcon>(micIconFinder).color,
          GlowSearchColors.lightBgForegroundIdle,
        );

        final boxFinder =
            find.byKey(const ValueKey<String>('glow-search-bar-box'));
        final idleRect = tester.getRect(boxFinder);
        expect(idleRect.height, 52.0);

        // 3. Focus-In (360ms easeOutCubic) mendarat di Peak 1 lalu bernapas ~1.04s:
        await tester.tap(find.byType(TextField));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(tester.getRect(boxFinder), idleRect);

        // Setelah 380ms, Focus-In selesai di Peak 1 dan warna aktif tercapai,
        // lalu outer halo mulai berdenyut (~520ms ke trough, ~520ms ke peak)
        // sementara kapsul utama tetap 100% diam.
        await tester.pump(const Duration(milliseconds: 240));
        expect(
          tester.widget<AppSvgIcon>(searchIconFinder).color,
          GlowSearchColors.lightBgForegroundActive,
        );
        expect(
          tester.widget<AppSvgIcon>(micIconFinder).color,
          GlowSearchColors.lightBgForegroundActive,
        );
        expect(tester.getRect(boxFinder), idleRect);

        // Lewati 1 siklus napas penuh (trough + peak 2): kapsul tetap diam.
        await tester.pump(const Duration(milliseconds: 520));
        expect(tester.getRect(boxFinder), idleRect);
        await tester.pump(const Duration(milliseconds: 520));
        expect(tester.getRect(boxFinder), idleRect);

        // 4. Event handler onChanged, onSubmitted, onVoiceSearch, onClear tetap utuh.
        await tester.enterText(find.byType(TextField), 'Basis Data');
        await tester.pump();
        expect(changedText, 'Basis Data');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expect(submittedText, 'Basis Data');

        await tester.tap(
          find.byKey(const ValueKey<String>('search-voice-mic-button')),
        );
        await tester.pump();
        expect(voiceCalls, 1);

        await tester.tap(find.byTooltip('Hapus pencarian'));
        await tester.pump();
        expect(ctrl.text, isEmpty);

        // 5. Focus-Out asimetris (220ms): ketuk area luar memadamkan glow & menghentikan denyutan.
        await tester.tapAt(const Offset(150, 480));
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isFalse);
        expect(
          tester.widget<AppSvgIcon>(searchIconFinder).color,
          GlowSearchColors.lightBgForegroundIdle,
        );
        expect(tester.getRect(boxFinder), idleRect);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
