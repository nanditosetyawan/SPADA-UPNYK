import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

    testWidgets(
      'submit IME Cari melepas fokus bersih dan ketuk ulang pertama kali langsung fokus kembali tanpa langsung menutup',
      (tester) async {
        final ctrl = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(() {
          ctrl.dispose();
          focusNode.dispose();
        });

        String submitted = '';

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: Column(
                children: [
                  const SizedBox(height: 40),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: GlowSearchBar(
                      controller: ctrl,
                      focusNode: focusNode,
                      hintText: 'Cari mata kuliah atau tugas...',
                      onSubmitted: (v) => submitted = v,
                      onClear: () => ctrl.clear(),
                    ),
                  ),
                  const Expanded(child: SizedBox.expand()),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Ketuk pertama -> fokus aktif -> ketik "tugas" -> tekan tombol Cari di keyboard.
        await tester.tap(find.byType(TextField));
        await tester.pump(const Duration(milliseconds: 50));
        expect(focusNode.hasFocus, isTrue);

        await tester.enterText(find.byType(TextField), 'tugas');
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(submitted, 'tugas');
        expect(focusNode.hasFocus, isFalse);

        // 2. Ketuk ulang sekali pada TextField -> fokus langsung aktif & tidak langsung tertutup.
        await tester.tap(find.byType(TextField));
        await tester.pump(const Duration(milliseconds: 80));
        expect(focusNode.hasFocus, isTrue);
        await tester.pump(const Duration(milliseconds: 400));
        expect(focusNode.hasFocus, isTrue);

        // 3. Submit lagi lalu ketuk ulang pada ikon kaca pembesar di sisi kiri kapsul:
        //    TapRegion grup yang sama mencegah onTapOutside mematikan fokus.
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isFalse);

        final searchIconFinder = find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.search,
        );
        await tester.tap(searchIconFinder);
        await tester.pump(const Duration(milliseconds: 80));
        expect(focusNode.hasFocus, isTrue);
        await tester.pump(const Duration(milliseconds: 400));
        expect(focusNode.hasFocus, isTrue);

        // 4. Ketuk luar kapsul tetap menutup fokus secara bersih.
        await tester.tapAt(const Offset(160, 460));
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ketukan pertama saat idle menjaga EditableTextState & keyboard tetap terbuka melewati t=1.0 (360ms), dan tombol X langsung menghapus teks + composing tanpa memantulkan keyboard',
      (tester) async {
        final ctrl = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(() {
          ctrl.dispose();
          focusNode.dispose();
        });

        var clearCalls = 0;
        String latestChanged = '';

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: Column(
                children: [
                  const SizedBox(height: 40),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: GlowSearchBar(
                      controller: ctrl,
                      focusNode: focusNode,
                      hintText: 'Cari mata kuliah atau tugas...',
                      onChanged: (v) => latestChanged = v,
                      onClear: () => clearCalls++,
                      onVoiceSearch: () {},
                    ),
                  ),
                  const Expanded(child: SizedBox.expand()),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final editableBefore =
            tester.state<EditableTextState>(find.byType(EditableText));

        // 1. Ketuk pertama dari kondisi idle: fokus aktif + keyboard terbuka.
        await tester.tap(find.byType(TextField));
        await tester.pump(const Duration(milliseconds: 60));
        expect(focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        // 2. Lewati t == 1.0 (360ms focus-in selesai) dan 1 siklus denyut penuh:
        //    EditableTextState harus tetap instance identik & keyboard TIDAK boleh tertutup!
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          identical(
            tester.state<EditableTextState>(find.byType(EditableText)),
            editableBefore,
          ),
          isTrue,
        );
        expect(focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        await tester.pump(const Duration(milliseconds: 600));
        expect(focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        // 3. Ketik kata dengan Android IME composing range aktif lalu ketuk tombol silang (X).
        ctrl.value = const TextEditingValue(
          text: 'tugas',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('search-clear-button')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('search-clear-button')),
        );
        await tester.pump(const Duration(milliseconds: 80));

        // Teks & composing langsung kosong bersih, onClear dipanggil, fokus & keyboard tetap stabil.
        expect(ctrl.text, isEmpty);
        expect(ctrl.value.composing, TextRange.empty);
        expect(ctrl.value.selection, const TextSelection.collapsed(offset: 0));
        expect(latestChanged, isEmpty);
        expect(clearCalls, 1);
        expect(focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(
          identical(
            tester.state<EditableTextState>(find.byType(EditableText)),
            editableBefore,
          ),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'mengetuk tombol overlay TextFieldTapRegion (Cut/Copy/Paste/Select all) tidak melepas fokus atau membatalkan seleksi',
      (tester) async {
        final ctrl = TextEditingController(text: 'dasar-dasar pemrograman');
        final focusNode = FocusNode();
        addTearDown(() {
          ctrl.dispose();
          focusNode.dispose();
        });

        var selectAllFired = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: Column(
                children: [
                  const SizedBox(height: 24),
                  // Simulasi overlay toolbar Cut/Copy/Paste/Select all bawaan
                  // Flutter yang dibungkus TextFieldTapRegion (groupId EditableText).
                  TextFieldTapRegion(
                    child: TextButton(
                      key: const ValueKey<String>('mock-toolbar-select-all'),
                      onPressed: () {
                        selectAllFired = true;
                        ctrl.selection = TextSelection(
                          baseOffset: 0,
                          extentOffset: ctrl.text.length,
                        );
                      },
                      child: const Text('Select all'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: GlowSearchBar(
                      controller: ctrl,
                      focusNode: focusNode,
                      hintText: 'Cari...',
                    ),
                  ),
                  const Expanded(child: SizedBox.expand()),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(TextField));
        await tester.pump(const Duration(milliseconds: 200));
        expect(focusNode.hasFocus, isTrue);

        ctrl.selection = const TextSelection(baseOffset: 12, extentOffset: 23);
        await tester.pump();

        // Ketuk tombol toolbar di luar bounding box GlowSearchBar namun di dalam TextFieldTapRegion.
        await tester.tap(
          find.byKey(const ValueKey<String>('mock-toolbar-select-all')),
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(selectAllFired, isTrue);
        expect(focusNode.hasFocus, isTrue);
        expect(ctrl.selection.baseOffset, 0);
        expect(ctrl.selection.extentOffset, ctrl.text.length);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'toolbar Android asli Flutter (Select all, Copy, Cut) bekerja tanpa melepas fokus atau menghapus pilihan',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        String? clipboardText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<Object?, Object?>?;
              clipboardText = args?['text'] as String?;
              return null;
            }
            if (call.method == 'Clipboard.getData') {
              return clipboardText == null
                  ? null
                  : <String, Object?>{'text': clipboardText};
            }
            if (call.method == 'Clipboard.hasStrings') {
              return <String, Object?>{'value': clipboardText != null};
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        final ctrl = TextEditingController(text: 'dasar-dasar pemrograman');
        final focusNode = FocusNode();
        addTearDown(() {
          ctrl.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: Column(
                children: [
                  const SizedBox(height: 120),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: GlowSearchBar(
                      controller: ctrl,
                      focusNode: focusNode,
                      hintText: 'Cari...',
                    ),
                  ),
                  const Expanded(child: SizedBox.expand()),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(TextField));
        await tester.pump(const Duration(milliseconds: 220));
        expect(focusNode.hasFocus, isTrue);

        // Blok sebagian teks lalu tampilkan AdaptiveTextSelectionToolbar Android asli.
        ctrl.selection = const TextSelection(baseOffset: 12, extentOffset: 19);
        await tester.pump();
        final editableState =
            tester.state<EditableTextState>(find.byType(EditableText));
        editableState.showToolbar();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('Cut'), findsOneWidget);
        expect(find.text('Select all'), findsOneWidget);

        // 1. Ketuk Select all pada toolbar asli -> fokus tetap hidup & seluruh teks terblok.
        await tester.tap(find.text('Select all'));
        await tester.pump(const Duration(milliseconds: 250));
        expect(focusNode.hasFocus, isTrue);
        expect(ctrl.selection.baseOffset, 0);
        expect(ctrl.selection.extentOffset, ctrl.text.length);

        // 2. Ketuk Copy -> isi clipboard terisi penuh & fokus tetap aktif.
        editableState.showToolbar();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.text('Copy'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(clipboardText, 'dasar-dasar pemrograman');
        expect(focusNode.hasFocus, isTrue);

        // 3. Blok kembali & ketuk Cut -> teks terpotong ke clipboard & fokus tetap aktif.
        ctrl.selection = const TextSelection(baseOffset: 0, extentOffset: 12);
        await tester.pump();
        editableState.showToolbar();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.text('Cut'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(clipboardText, 'dasar-dasar ');
        expect(ctrl.text, 'pemrograman');
        expect(focusNode.hasFocus, isTrue);

        // 4. Ketuk area luar search bar tetap melepas fokus secara bersih.
        await tester.tapAt(const Offset(160, 500));
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'mendukung ketik 1 karakter dan teks sangat panjang (>300 karakter) tanpa batas dengan tinggi tetap terkunci 52dp',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ctrl = TextEditingController();
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(20),
                child: GlowSearchBar(
                  controller: ctrl,
                  hintText: 'Cari...',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final boxFinder = find.byKey(const ValueKey<String>('glow-search-bar-box'));
        expect(tester.getSize(boxFinder).height, 52.0);

        await tester.enterText(find.byType(TextField), 'm');
        await tester.pump();
        expect(tester.getSize(boxFinder).height, 52.0);

        final longText =
            'Sistem Informasi Manajemen Hubungan Pelanggan dan Rekayasa Perangkat Lunak ' * 5;
        expect(longText.length, greaterThan(300));
        await tester.enterText(find.byType(TextField), longText);
        await tester.pump();

        expect(ctrl.text, longText);
        final tf = tester.widget<TextField>(find.byType(TextField));
        expect(tf.maxLength, isNull);
        expect(tf.maxLines, 1);
        expect(tester.getSize(boxFinder).height, 52.0);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
