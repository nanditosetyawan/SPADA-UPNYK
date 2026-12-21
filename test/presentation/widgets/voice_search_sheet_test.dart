import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/core/utils/speech_search_channel.dart';
import 'package:webvault/presentation/widgets/voice_search_sheet.dart';

class _FakeSpeechChannel extends SpeechSearchChannel {
  _FakeSpeechChannel();

  final StreamController<SpeechStreamEvent> controller =
      StreamController<SpeechStreamEvent>.broadcast();
  int startCalls = 0;
  int stopCalls = 0;
  int cancelCalls = 0;
  bool startSucceeds = true;

  @override
  Stream<SpeechStreamEvent> get events => controller.stream;

  @override
  Future<bool> isStreamAvailable() async => true;

  @override
  Future<bool> startStream({String locale = 'id-ID'}) async {
    startCalls++;
    return startSucceeds;
  }

  @override
  Future<void> stopStream() async {
    stopCalls++;
  }

  @override
  Future<void> cancelStream() async {
    cancelCalls++;
  }

  void dispose() => controller.close();
}

void main() {
  group('SpeechStreamEvent & VoiceSearchSheet', () {
    test('normalizeRmsDb memetakan dB Android ke rentang 0.0..1.0 dengan aman', () {
      expect(SpeechStreamEvent.normalizeRmsDb(-2.0), 0.0);
      expect(SpeechStreamEvent.normalizeRmsDb(0.8), 0.0);
      expect(SpeechStreamEvent.normalizeRmsDb(5.2), closeTo(0.5, 0.01));
      expect(SpeechStreamEvent.normalizeRmsDb(12.0), 1.0);
      expect(SpeechStreamEvent.normalizeRmsDb(double.nan), 0.0);
    });

    testWidgets(
      'tampil sebagai pop-up di tengah layar dengan aura warna-warni, 5 titik bercahaya, tanpa tombol Selesai/Gunakan Teks, dan mengembalikan teks akhir tanpa overflow di 300dp',
      (tester) async {
        tester.view.physicalSize = const Size(300, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fake = _FakeSpeechChannel();
        addTearDown(fake.dispose);

        String? capturedResult;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      capturedResult = await showVoiceSearchSheet(
                        context: context,
                        channel: fake,
                      );
                    },
                    child: const Text('Buka Mic'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Buka Mic'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(fake.startCalls, 1);
        final cardFinder =
            find.byKey(const ValueKey<String>('voice-search-sheet-card'));
        expect(cardFinder, findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('voice-sheet-top-aura')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('voice-kinetic-dots')),
          findsOneWidget,
        );

        // Pop-up berada di tengah layar (bukan menempel dasar layar).
        final cardCenterY = tester.getCenter(cardFinder).dy;
        expect(cardCenterY, closeTo(320.0, 24.0));
        expect(find.text('Selesai'), findsNothing);
        expect(find.text('Gunakan Teks'), findsNothing);

        // Siap mendengarkan -> kirim suara RMS tinggi + teks parsial.
        fake.controller.add(
          const SpeechStreamEvent(type: SpeechStreamEventType.ready),
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.text('Mendengarkan...'), findsOneWidget);

        fake.controller.add(
          const SpeechStreamEvent(
            type: SpeechStreamEventType.rms,
            rmsLevel: 0.85,
          ),
        );
        fake.controller.add(
          const SpeechStreamEvent(
            type: SpeechStreamEventType.partial,
            text: 'Algoritma',
          ),
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.text('Algoritma'), findsOneWidget);
        expect(find.text('Gunakan Teks'), findsNothing);
        expect(find.text('Selesai'), findsNothing);

        // Akhir bicara -> status memproses -> hasil final menutup pop-up otomatis.
        fake.controller.add(
          const SpeechStreamEvent(type: SpeechStreamEventType.endOfSpeech),
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.text('Memproses...'), findsOneWidget);

        fake.controller.add(
          const SpeechStreamEvent(
            type: SpeechStreamEventType.result,
            text: 'Algoritma Pemrograman',
          ),
        );
        await tester.pump(const Duration(milliseconds: 280));
        await tester.pumpAndSettle();

        expect(capturedResult, 'Algoritma Pemrograman');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'menampilkan Coba Lagi saat suara tidak terdengar dan tombol silang membatalkan stream dengan bersih',
      (tester) async {
        final fake = _FakeSpeechChannel();
        addTearDown(fake.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showVoiceSearchSheet(
                      context: context,
                      channel: fake,
                    ),
                    child: const Text('Buka Mic'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Buka Mic'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(fake.startCalls, 1);

        // Simulasikan error NO_MATCH -> muncul tombol Coba Lagi.
        fake.controller.add(
          const SpeechStreamEvent(
            type: SpeechStreamEventType.error,
            errorCode: 'NO_MATCH',
            errorMessage: 'Suara belum terbaca. Coba ucapkan lebih jelas.',
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          find.text('Suara belum terbaca. Coba ucapkan lebih jelas.'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('voice-sheet-retry')),
          findsOneWidget,
        );

        // Ketuk Coba Lagi -> memanggil startStream lagi.
        await tester.tap(
          find.byKey(const ValueKey<String>('voice-sheet-retry')),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(fake.startCalls, 2);

        // Ketuk tutup -> cancelStream terpanggil & sheet tertutup.
        await tester.tap(
          find.byKey(const ValueKey<String>('voice-sheet-close')),
        );
        await tester.pumpAndSettle();
        expect(fake.cancelCalls, greaterThanOrEqualTo(1));
        expect(
          find.byKey(const ValueKey<String>('voice-search-sheet-card')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'menampilkan transkrip suara panjang (>250 karakter) secara utuh dalam area gulir tanpa overflow maupun pemotongan',
      (tester) async {
        tester.view.physicalSize = const Size(300, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fake = _FakeSpeechChannel();
        addTearDown(fake.dispose);

        String? capturedResult;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      capturedResult = await showVoiceSearchSheet(
                        context: context,
                        channel: fake,
                      );
                    },
                    child: const Text('Buka Mic'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Buka Mic'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));

        final longSpoken =
            'Tolong carikan tugas laporan praktikum sistem operasi jaringan komputer dan manajemen proyek teknologi informasi semester ganjil ' * 2;
        expect(longSpoken.length, greaterThan(250));

        fake.controller.add(
          SpeechStreamEvent(
            type: SpeechStreamEventType.partial,
            text: longSpoken,
          ),
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(
          find.byKey(const ValueKey<String>('voice-transcript-scroll')),
          findsOneWidget,
        );
        expect(find.text(longSpoken.trim()), findsOneWidget);
        expect(tester.takeException(), isNull);

        fake.controller.add(
          SpeechStreamEvent(
            type: SpeechStreamEventType.result,
            text: longSpoken,
          ),
        );
        await tester.pump(const Duration(milliseconds: 280));
        await tester.pumpAndSettle();

        expect(capturedResult, longSpoken.trim());
        expect(tester.takeException(), isNull);
      },
    );
  });
}

