import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/notification_channels.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/notifications/custom_sound_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/custom_sound.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/notification_sound_sheet.dart';
import 'package:webvault/presentation/widgets/sound_picker_sheet.dart';

class _MemVault extends SecureVaultService {
  AppSecurityConfig config = const AppSecurityConfig();

  @override
  Future<AppSecurityConfig> readSecurityConfig() async => config;

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig next) async {
    config = next;
  }
}

class _MemAcademicRepo extends AcademicRepository {
  _MemAcademicRepo() : super(AppDatabase());

  final List<CustomSound> sounds = <CustomSound>[
    const CustomSound(
      id: 'cs-1',
      title: 'Bel Kampus.mp3',
      uri: 'content://media/external/audio/media/777',
      createdAt: 1000,
    ),
  ];

  @override
  Future<List<CustomSound>> getCustomSounds() async => List.of(sounds);
}

class _FakeCustomSoundChannel extends CustomSoundChannel {
  final StreamController<String> _done = StreamController<String>.broadcast();
  final List<String> played = <String>[];
  int stopCount = 0;
  bool policyGranted = false;
  int openedPolicySettingsCount = 0;

  @override
  Stream<String> get onPreviewCompleted => _done.stream;

  @override
  Future<bool?> probeUrgentVolumePolicyAccess() async => policyGranted;

  @override
  Future<bool> canOverrideUrgentVolume() async => policyGranted;

  @override
  Future<bool> openUrgentVolumeSettings() async {
    openedPolicySettingsCount++;
    return true;
  }

  @override
  Future<bool> previewSound(String sound) async {
    played.add(sound);
    return true;
  }

  @override
  Future<void> stopPreview() async {
    stopCount++;
  }

  void complete(String sound) => _done.add(sound);
}

void main() {
  test('AppSecurityConfig mewarisi Setel Suara & menimpa per kategori', () {
    const empty = AppSecurityConfig();
    expect(empty.resolveMaterialSound(), NotificationChannels.soundDefault);
    expect(empty.resolveDeadlineSoonSound(), NotificationChannels.soundUrgent);
    expect(empty.resolveAttendanceSound(), NotificationChannels.soundMessage);

    final mass = empty.copyWith(
      globalNotifSound: 'content://media/external/audio/media/50',
    );
    expect(mass.resolveMaterialSound(), 'content://media/external/audio/media/50');
    expect(mass.resolveDeadlineSoonSound(), 'content://media/external/audio/media/50');
    expect(mass.resolveDeadlineClosedSound(), 'content://media/external/audio/media/50');
    expect(mass.resolveAttendanceSound(), 'content://media/external/audio/media/50');
    expect(mass.resolveGeneralSound(), 'content://media/external/audio/media/50');

    final overridden = mass.copyWith(
      materialNotifSound: NotificationChannels.soundUrgent,
    );
    expect(overridden.resolveMaterialSound(), NotificationChannels.soundUrgent);
    expect(
      overridden.resolveDeadlineSoonSound(),
      'content://media/external/audio/media/50',
    );
    expect(
      overridden.resolveMaterialSound('content://media/external/audio/media/99'),
      'content://media/external/audio/media/99',
    );

    final cleared = overridden.copyWith(materialNotifSound: null);
    expect(cleared.materialNotifSound, isNull);
    expect(cleared.resolveMaterialSound(), 'content://media/external/audio/media/50');
  });

  testWidgets(
    'Notifikasi sheet mendukung Setel Suara tanpa deskripsi, penimpaan materi + tombol play/pause, serta picker rata kiri',
    (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final vault = _MemVault();
      final repo = _MemAcademicRepo();
      final audio = _FakeCustomSoundChannel();
      final site = SpadaPreset.createProfile(id: 'spada-notif-test');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(vault),
            academicRepositoryProvider.overrideWithValue(repo),
            customSoundChannelProvider.overrideWithValue(audio),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) => Center(
                  child: ElevatedButton(
                    onPressed: () =>
                        showNotificationSoundSettingsSheet(ctx, ref, site),
                    child: const Text('Buka Notifikasi'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Notifikasi'));
      await tester.pumpAndSettle();

      // Judul & teks bersih tanpa "Simulasi" maupun deskripsi pada Setel Suara.
      expect(find.text('Notifikasi'), findsOneWidget);
      expect(find.text('Setel Suara'), findsOneWidget);
      expect(find.text('Pakai bawaan tiap kategori'), findsNothing);
      expect(find.textContaining('Simulasi'), findsNothing);
      expect(find.text('Materi Baru Masuk'), findsOneWidget);
      expect(find.text('H-5 Jam Sebelum Deadline'), findsOneWidget);
      expect(find.text('Deadline Ditutup'), findsOneWidget);
      expect(find.text('Jam Presensi Matkul'), findsOneWidget);

      // Belum ada suara khusus kategori -> tidak ada tombol play/pause di sisi kanan.
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is AppSvgIcon &&
              (w.asset == AppIcons.play || w.asset == AppIcons.pause),
        ),
        findsNothing,
      );

      // Setel Suara massal ke Bel Kampus.mp3 -> menimpa keempat kategori.
      await tester.tap(find.text('Pilih File'));
      await tester.pumpAndSettle();

      // Cek rata kiri header & batas kiri tombol pada sheet Pilih Audio.
      final pickerTitleX = tester.getTopLeft(find.text('Setel Suara').last).dx;
      final fileBtnX = tester
          .getTopLeft(
            find.ancestor(
              of: find.text('Pilih File Audio (MP3/WAV)'),
              matching: find.byWidgetPredicate((w) => w is FilledButton),
            ),
          )
          .dx;
      final sysBtnX = tester
          .getTopLeft(
            find.ancestor(
              of: find.text('Nada Sistem HP'),
              matching: find.byWidgetPredicate((w) => w is OutlinedButton),
            ),
          )
          .dx;
      expect((fileBtnX - pickerTitleX).abs(), lessThanOrEqualTo(2));
      expect((sysBtnX - pickerTitleX).abs(), lessThanOrEqualTo(2));

      await tester.tap(find.text('Bel Kampus.mp3'));
      await tester.pumpAndSettle();

      expect(vault.config.globalNotifSound, repo.sounds.first.uri);
      // Kartu teratas langsung menampilkan nama file terpilih (bukan 'Setel Suara' lagi).
      expect(find.text('Setel Suara'), findsNothing);
      final topSoundText = tester.widget<Text>(find.text('Bel Kampus.mp3'));
      expect(topSoundText.maxLines, 1);
      expect(topSoundText.overflow, TextOverflow.ellipsis);
      expect(find.text('Ikuti Setel Suara (Bel Kampus.mp3)'), findsNWidgets(4));
      // Tetap belum ada tombol play/pause per kategori karena belum disetel khusus.
      expect(
        find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.play,
        ),
        findsNothing,
      );

      // Klik Materi Baru Masuk -> pilih Mendesak (Urgent) untuk menimpa Setel Suara.
      await tester.tap(find.text('Materi Baru Masuk'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mendesak (Urgent)'));
      await tester.pumpAndSettle();

      expect(vault.config.materialNotifSound, NotificationChannels.soundUrgent);
      expect(find.text('Ikuti Setel Suara (Bel Kampus.mp3)'), findsNWidgets(3));
      expect(find.text('Mendesak (Urgent)'), findsOneWidget);

      // Tepat 1 tombol Play muncul di sisi kanan Materi Baru Masuk.
      final playFinder = find.byWidgetPredicate(
        (w) => w is AppSvgIcon && w.asset == AppIcons.play,
      );
      final pauseFinder = find.byWidgetPredicate(
        (w) => w is AppSvgIcon && w.asset == AppIcons.pause,
      );
      expect(playFinder, findsOneWidget);
      expect(pauseFinder, findsNothing);

      // Ketuk Play -> ikon berubah menjadi Pause.
      await tester.tap(find.byTooltip('Putar suara'));
      await tester.pumpAndSettle();
      expect(audio.played.last, NotificationChannels.soundUrgent);
      expect(pauseFinder, findsOneWidget);
      expect(playFinder, findsNothing);

      // Simulasikan audio selesai dari native -> kembali otomatis ke Play.
      audio.complete(NotificationChannels.soundUrgent);
      await tester.pumpAndSettle();
      expect(playFinder, findsOneWidget);
      expect(pauseFinder, findsNothing);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SoundPickerSheet rata kiri & aman tanpa overflow di layar sempit 300dp',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _MemAcademicRepo();
      final audio = _FakeCustomSoundChannel();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            academicRepositoryProvider.overrideWithValue(repo),
            customSoundChannelProvider.overrideWithValue(audio),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) => ElevatedButton(
                  onPressed: () => showSoundPickerSheet(
                    ctx,
                    ref,
                    currentSound: NotificationChannels.soundDefault,
                    title: 'Pilih Audio',
                  ),
                  child: const Text('Picker'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Picker'));
      await tester.pumpAndSettle();

      expect(find.text('Pilih Audio'), findsOneWidget);
      expect(find.text('Bawaan (Default)'), findsOneWidget);
      expect(find.text('Lonceng notifikasi standar'), findsOneWidget);
      expect(find.text('Nada tegas berulang 3 kali'), findsOneWidget);
      expect(find.text('Nada ringan singkat'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'nama file audio panjang pada kartu Setel Suara memendek dengan ellipsis tanpa overflow di 300dp',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const longTitle =
          'Nada_Notifikasi_Khusus_Mahasiswa_SPADA_UPNYK_2026_Final.mp3';
      const longUri = 'content://media/external/audio/media/999';
      final vault = _MemVault()
        ..config = const AppSecurityConfig(globalNotifSound: longUri);
      final repo = _MemAcademicRepo()
        ..sounds.add(
          const CustomSound(
            id: 'cs-long',
            title: longTitle,
            uri: longUri,
            createdAt: 2000,
          ),
        );
      final audio = _FakeCustomSoundChannel();
      final site = SpadaPreset.createProfile(id: 'spada-long-sound');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(vault),
            academicRepositoryProvider.overrideWithValue(repo),
            customSoundChannelProvider.overrideWithValue(audio),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) => ElevatedButton(
                  onPressed: () =>
                      showNotificationSoundSettingsSheet(ctx, ref, site),
                  child: const Text('Buka'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka'));
      await tester.pumpAndSettle();

      expect(find.text('Setel Suara'), findsNothing);
      final titleWidget = tester.widget<Text>(find.text(longTitle));
      expect(titleWidget.maxLines, 1);
      expect(titleWidget.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saklar Volume 100% saat Mendesak & pintasan izin Jangan Ganggu tersimpan konsisten',
    (tester) async {
      final vault = _MemVault();
      final repo = _MemAcademicRepo();
      final audio = _FakeCustomSoundChannel()..policyGranted = false;
      final site = SpadaPreset.createProfile(id: 'spada-vol-test');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(vault),
            academicRepositoryProvider.overrideWithValue(repo),
            customSoundChannelProvider.overrideWithValue(audio),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) => Center(
                  child: ElevatedButton(
                    onPressed: () =>
                        showNotificationSoundSettingsSheet(ctx, ref, site),
                    child: const Text('Buka'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka'));
      await tester.pumpAndSettle();

      expect(find.text('Volume 100% saat Mendesak'), findsOneWidget);
      expect(
        find.text('Mode normal 100% · ketuk untuk izin DND'),
        findsOneWidget,
      );

      // Ketuk baris saat izin DND belum diberikan -> buka pengaturan DND sistem.
      await tester.tap(
        find.byKey(const ValueKey<String>('notif_urgent_max_vol_row')),
      );
      await tester.pumpAndSettle();
      expect(audio.openedPolicySettingsCount, 1);

      // Matikan saklar -> urgentForceMaxVolume tersimpan false.
      await tester.tap(
        find.byKey(const ValueKey<String>('notif_urgent_max_vol_switch')),
      );
      await tester.pumpAndSettle();
      expect(vault.config.urgentForceMaxVolume, isFalse);
      expect(
        find.text('Nonaktif · mengikuti volume HP saat ini'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}

