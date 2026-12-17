import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/telemetry/chipset_image_cache.dart';
import 'package:webvault/core/telemetry/chipset_visual_resolver.dart';
import 'package:webvault/core/telemetry/scheduler_channel.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/core/utils/haptic_bridge.dart';
import 'package:webvault/data/models/power_telemetry.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/device_specs_screen.dart';
import 'package:webvault/presentation/screens/services_hub_screen.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/battery_history_chart_card.dart';
import 'package:webvault/presentation/widgets/floating_dynamic_island_navbar.dart';
import 'package:webvault/presentation/widgets/soft_bounce_refresh.dart';
import 'package:webvault/presentation/widgets/soft_components.dart';

class _StubServiceStatusNotifier extends ServiceStatusNotifier {
  _StubServiceStatusNotifier({this.onTrigger});

  final VoidCallback? onTrigger;

  @override
  ServiceStatusState build() => ServiceStatusState(
        isRunning: true,
        activeSiteCount: 1,
        engineMode: WatchdogEngineMode.ecoSleep,
        batteryMode: WatchdogBatteryMode.saver,
        ecoStatus: EcoSchedulerStatus(
          scheduled: true,
          intervalMinutes: 30,
          lastRunAtMs: DateTime(2026, 12, 14, 1, 30).millisecondsSinceEpoch,
          lastDurationMs: 1400,
          lastResult: 'ok',
        ),
      );

  @override
  Future<void> refresh() async {}

  @override
  Future<void> triggerEcoSyncNow() async {
    onTrigger?.call();
  }
}

PowerReport24h _sampleReport({required bool isCharging}) {
  final now = DateTime(2026, 12, 14, 2, 15).millisecondsSinceEpoch;
  final live = PowerSnapshot(
    recordedAt: now,
    bootElapsedMs: 900000,
    procCpuMs: 3200,
    uidRxBytes: 42000,
    uidTxBytes: 9500,
    batteryPct: isCharging ? 78.0 : 62.0,
    chargeCounterUah: isCharging ? 3900000 : 3100000,
    currentNowUa: isCharging ? 1450000 : -240000,
    inferredCapacityMah: 5000,
    isCharging: isCharging,
    temperatureC: 33.4,
    voltageMv: 4120,
    pssKb: 65536,
    ignoringBatteryOpt: true,
    standbyBucket: 'active',
    networkType: 'wifi',
    chipsetName: 'MediaTek Dimensity 7300 (MT6878)',
    chipsetManufacturer: 'MediaTek',
    chipsetModel: 'MT6878',
    boardPlatform: 'mt6878',
    deviceModel: 'vivo V2602',
    cpuCores: 8,
    abi: 'arm64-v8a',
    totalRamMb: 8192,
  );
  return PowerReport24h(
    observedHours: 3.0,
    watchdogActiveHours: 0.0,
    keepAliveReqs: 6,
    restPollReqs: 6,
    academicSyncCycles: 2,
    academicHttpReqs: 12,
    reauthReqs: 0,
    reminderEvals: 4,
    effectiveCpuMs: 3200,
    kernelDeltaCpuMs: 3200,
    appRxBytes: 42000,
    appTxBytes: 9500,
    kernelDeltaRxBytes: 42000,
    kernelDeltaTxBytes: 9500,
    wifiEvents: 10,
    mobileEvents: 2,
    cpuMah: 0.28,
    radioMah: 0.92,
    wakeLockFloorMah: 0.0,
    totalEstimatedMah: 1.20,
    batteryCapacityMah: 5000,
    capacityIsMeasured: true,
    estimatedBatteryPct: 0.024,
    projected24hMah: 9.6,
    projected24hPct: 0.19,
    observedDischargeHours: 2.0,
    deviceDischargePct: 4.0,
    deviceDischargeMah: 200.0,
    hourlySeries: const <HourlyPowerPoint>[],
    liveSnapshot: live,
    batteryHistory: <BatteryLevelPoint>[
      BatteryLevelPoint(
        recordedAt: now - 3600000,
        batteryPct: 68.0,
        isCharging: false,
      ),
      BatteryLevelPoint(
        recordedAt: now - 1800000,
        batteryPct: 64.0,
        isCharging: false,
      ),
      BatteryLevelPoint(
        recordedAt: now,
        batteryPct: isCharging ? 78.0 : 62.0,
        isCharging: isCharging,
      ),
    ],
  );
}

class _MockChipAdapter implements HttpClientAdapter {
  _MockChipAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

final Uint8List _tinyValidPng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  group('ChipsetVisualResolver & ChipsetImageCache', () {
    test('memetakan seluruh vendor utama ke URL PNG/WebP resmi + fallback WebP offline', () {
      final d7300 = ChipsetVisualResolver.resolveFromMetadata(
        manufacturer: 'MediaTek',
        chipsetName: 'MediaTek Dimensity 7300 (MT6878)',
        chipsetModel: 'MT6878',
      );
      expect(d7300.assetPath, 'assets/images/chipsets/chip_mediatek.webp');
      expect(d7300.onlineCacheKey, 'mtk_d7300');
      expect(
        d7300.onlineImageUrl,
        contains('MediaTek_Dimensity_7300_EN_Transparent_Front_0324.png'),
      );

      final g99 = ChipsetVisualResolver.resolveFromMetadata(
        manufacturer: 'MediaTek',
        chipsetModel: 'MT6789',
      );
      expect(g99.onlineImageUrl, contains('Helio-G99.png'));

      final sdElite = ChipsetVisualResolver.resolveFromMetadata(
        manufacturer: 'QTI',
        chipsetModel: 'SM8750',
      );
      expect(sdElite.assetPath, 'assets/images/chipsets/chip_qualcomm.webp');
      expect(sdElite.onlineImageUrl, contains('badge-8-elite-smaller-shadow'));

      final sd8g3 = ChipsetVisualResolver.resolveFromMetadata(
        manufacturer: 'QTI',
        chipsetModel: 'SM8650',
      );
      expect(sd8g3.onlineImageUrl, contains('snapdragon-8-gen-3'));

      final sd695 = ChipsetVisualResolver.resolveFromMetadata(
        manufacturer: 'Qualcomm',
        chipsetModel: 'SM6375',
      );
      expect(sd695.onlineImageUrl, contains('snapdragon-chip'));

      final exynos = ChipsetVisualResolver.resolveFromMetadata(
        chipsetModel: 'S5E9945',
      );
      expect(exynos.assetPath, 'assets/images/chipsets/chip_samsung.webp');
      expect(exynos.onlineImageUrl, contains('5-exynos-brand-chip-front@2x.png'));

      final tensor = ChipsetVisualResolver.resolveFromMetadata(
        chipsetName: 'Google Tensor G3',
      );
      expect(tensor.assetPath, 'assets/images/chipsets/chip_google.webp');
      expect(tensor.onlineImageUrl, contains('chip_google_tensor'));

      final unisoc = ChipsetVisualResolver.resolveFromMetadata(
        chipsetModel: 'UMS9230',
      );
      expect(unisoc.assetPath, 'assets/images/chipsets/chip_unisoc.webp');
      expect(unisoc.onlineImageUrl, isNull);

      final kirin = ChipsetVisualResolver.resolveFromMetadata(
        chipsetName: 'HiSilicon Kirin 9000S',
      );
      expect(kirin.assetPath, 'assets/images/chipsets/chip_hisilicon.webp');
      expect(kirin.onlineImageUrl, isNull);

      final generic = ChipsetVisualResolver.resolveFromMetadata(
        chipsetName: 'Custom RISC-V SoC',
      );
      expect(generic.assetPath, 'assets/images/chipsets/chip_generic.webp');
      expect(generic.onlineImageUrl, isNull);
    });

    test('mendeteksi chipset iPhone / Apple Silicon & bebas salah vendor Android', () {
      final ip15Pro = ChipsetVisualResolver.resolveAppleChipFromMetadata(
        deviceModel: 'iPhone16,1',
      );
      expect(ip15Pro, isNotNull);
      expect(ip15Pro!.chipName, 'Apple A17 Pro');
      expect(ip15Pro.socCode, 'T8130');
      expect(ip15Pro.marketingModel, 'iPhone 15 Pro');
      expect(
        ChipsetVisualResolver.resolveFromMetadata(deviceModel: 'iPhone16,1')
            .familyKey,
        'apple',
      );

      final ip16Pro = ChipsetVisualResolver.resolveAppleChipFromMetadata(
        deviceModel: 'iPhone17,1',
      );
      expect(ip16Pro!.chipName, 'Apple A18 Pro');
      expect(ip16Pro.socCode, 'T8140P');
      expect(ip16Pro.marketingModel, 'iPhone 16 Pro');

      final ip16 = ChipsetVisualResolver.resolveAppleChipFromMetadata(
        deviceModel: 'iPhone17,3',
      );
      expect(ip16!.chipName, 'Apple A18');
      expect(ip16.marketingModel, 'iPhone 16');

      final ip17Pro = ChipsetVisualResolver.resolveAppleChipFromMetadata(
        deviceModel: 'iPhone18,1',
      );
      expect(ip17Pro!.chipName, 'Apple A19 Pro');
      expect(ip17Pro.socCode, 'T8150P');

      final ipAir = ChipsetVisualResolver.resolveAppleChipFromMetadata(
        deviceModel: 'iPhone18,4',
      );
      expect(ipAir!.chipName, 'Apple A19 Pro');
      expect(ipAir.marketingModel, 'iPhone Air');

      final byPartCode = ChipsetVisualResolver.resolveAppleChipFromMetadata(
        chipsetModel: 'T8120',
      );
      expect(byPartCode!.chipName, 'Apple A16 Bionic');

      final m3Pro = ChipsetVisualResolver.resolveAppleChipFromMetadata(
        chipsetName: 'Apple M3 Pro',
      );
      expect(m3Pro!.chipName, 'Apple M3 Pro');
      expect(m3Pro.cpuCores, 12);
      expect(m3Pro.abi, 'arm64e');

      // Guard lintas vendor: Samsung + Unisoc tetap Unisoc, Samsung SM-T8130 + Qualcomm tetap Qualcomm.
      final samsungUnisoc = ChipsetVisualResolver.resolveFromMetadata(
        deviceModel: 'samsung SM-A035F',
        chipsetModel: 'UMS9230',
      );
      expect(samsungUnisoc.familyKey, 'unisoc');

      final samsungTabQcm = ChipsetVisualResolver.resolveFromMetadata(
        deviceModel: 'samsung SM-T8130',
        manufacturer: 'Qualcomm',
        chipsetModel: 'SM8650',
      );
      expect(samsungTabQcm.familyKey, 'qualcomm');
    });

    test('ChipsetImageCache mengunduh 1x lalu membaca dari cache disk tanpa jaringan', () async {
      final tmp = await Directory.systemTemp.createTemp('chip_cache_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      var networkHits = 0;
      final dio = Dio()
        ..httpClientAdapter = _MockChipAdapter((opts) async {
          networkHits++;
          return ResponseBody.fromBytes(
            _tinyValidPng,
            200,
            headers: <String, List<String>>{
              'content-type': <String>['image/png'],
            },
          );
        });

      final profile = ChipsetVisualResolver.resolveFromMetadata(
        chipsetModel: 'MT6878',
      );

      final cache1 = ChipsetImageCache(
        dio: dio,
        cacheDirProvider: () async => tmp,
      );
      final first = await cache1.loadForProfile(profile);
      expect(first, isNotNull);
      expect(networkHits, 1);

      // Instansiasi ulang (simulasi restart aplikasi): harus baca disk tanpa HTTP.
      final cache2 = ChipsetImageCache(
        dio: dio,
        cacheDirProvider: () async => tmp,
      );
      final second = await cache2.loadForProfile(profile);
      expect(second, isNotNull);
      expect(second!.length, _tinyValidPng.length);
      expect(networkHits, 1);
    });
  });

  group('ServicesHubScreen & DeviceSpecsScreen', () {
    testWidgets(
      'menampilkan grafik baterai auto-detek cas, urutan kartu, reload berputar, & navigasi Check Perangkat',
      (tester) async {
        var reloadReads = 0;
        var triggeredJob = false;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              serviceStatusProvider.overrideWith(
                () => _StubServiceStatusNotifier(
                  onTrigger: () => triggeredJob = true,
                ),
              ),
              powerReport24hProvider.overrideWith((ref) async {
                reloadReads++;
                return _sampleReport(isCharging: true);
              }),
              chipsetOnlineImageProvider.overrideWith(
                (ref, profile) async => _tinyValidPng,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(390, 844),
                  disableAnimations: false,
                ),
                child: Scaffold(body: ServicesHubScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Grafik baterai langsung muncul + status auto-detek Mengisi.
        expect(find.byType(BatteryHistoryChartCard), findsOneWidget);
        expect(find.text('78%'), findsOneWidget);
        expect(find.text('Mengisi'), findsOneWidget);

        // 2. Card Estimasi Konsumsi berada di bawah grafik.
        expect(find.text('Estimasi Konsumsi'), findsOneWidget);
        expect(find.text('Proyeksi'), findsOneWidget);
        expect(find.text('CPU Aktif'), findsOneWidget);
        expect(find.text('Radio Jaringan'), findsOneWidget);
        expect(find.text('WakeLock Latar'), findsOneWidget);

        // 3. Tombol reload kanan atas memicu putaran ikon & memuat ulang provider.
        final beforeReads = reloadReads;
        await tester.tap(find.byTooltip('Muat ulang data baterai'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(RotationTransition), findsWidgets);
        await tester.pumpAndSettle();
        expect(reloadReads, greaterThan(beforeReads));

        // 4. Scroll ke bawah -> Aktivitas (tanpa "24 jam"), Metrik Keras, & tombol Check Perangkat.
        final scrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('Aktivitas Sinkronisasi & Request'),
          250,
          scrollable: scrollable,
        );
        expect(find.text('Aktivitas Sinkronisasi & Request'), findsOneWidget);
        expect(find.textContaining('24 jam'), findsNothing);
        expect(find.textContaining('24 Jam'), findsNothing);

        await tester.scrollUntilVisible(
          find.text('Check Perangkat'),
          250,
          scrollable: scrollable,
        );
        await tester.ensureVisible(find.text('Check Perangkat'));
        await tester.pumpAndSettle();
        expect(find.text('Metrik Keras Perangkat & Kernel OS'), findsNothing);
        expect(find.text('Check Perangkat'), findsOneWidget);

        // 5. Ketuk Check Perangkat -> membuka Spesifikasi Perangkat tanpa bottom navbar.
        await tester.tap(find.text('Check Perangkat'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        expect(find.byType(DeviceSpecsScreen), findsOneWidget);
        expect(find.byType(FloatingDynamicIslandNavbar), findsNothing);
        expect(find.text('Spesifikasi Perangkat'), findsOneWidget);
        expect(find.text('MediaTek Dimensity 7300 (MT6878)'), findsOneWidget);
        expect(find.text('CPU & Arsitektur'), findsOneWidget);
        expect(find.text('8 Core (arm64-v8a)'), findsOneWidget);
        expect(find.text('Model Perangkat'), findsOneWidget);
        expect(find.text('vivo V2602'), findsOneWidget);
        expect(find.text('RAM Perangkat'), findsOneWidget);
        expect(find.text('8.0 GB (8192 MB)'), findsOneWidget);
        expect(find.text('Kode SoC'), findsOneWidget);
        expect(find.text('MT6878'), findsOneWidget);

        // 6. Scroll ke card Arsitektur Aktif + tombol Uji Bangun Job Sekarang.
        final specScroll = find.descendant(
          of: find.byType(DeviceSpecsScreen),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.text('Uji Bangun Job Sekarang'),
          200,
          scrollable: specScroll.first,
        );
        await tester.ensureVisible(find.text('Uji Bangun Job Sekarang'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Arsitektur Aktif'), findsOneWidget);
        await tester.tap(find.text('Uji Bangun Job Sekarang'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(triggeredJob, isTrue);

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'bebas overflow pada layar sempit 300x640 untuk Layanan & Spesifikasi Perangkat',
      (tester) async {
        tester.view.physicalSize = const Size(300, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              spadaTabProvider.overrideWith(SpadaTabNotifier.new),
              serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
              powerReport24hProvider.overrideWith(
                (ref) async => _sampleReport(isCharging: false),
              ),
              chipsetOnlineImageProvider.overrideWith(
                (ref, profile) async => null,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const Scaffold(body: ServicesHubScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('62%'), findsOneWidget);
        expect(find.text('Baterai'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Check Perangkat'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('Check Perangkat'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Check Perangkat'));
        await tester.pumpAndSettle();

        expect(find.byType(DeviceSpecsScreen), findsOneWidget);
        expect(find.text('MediaTek Dimensity 7300 (MT6878)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'grafik baterai mendukung geser horizontal, tap sorot rentang jam (% & mAh), seret sorotan, dan bounce pull-to-refresh handoff',
      (tester) async {
        final baseTime = DateTime(2026, 12, 14, 10, 0).millisecondsSinceEpoch;
        final history = <BatteryLevelPoint>[
          for (var i = 0; i < 10; i++)
            BatteryLevelPoint(
              recordedAt: baseTime + i * 3600000,
              batteryPct: i < 6 ? (80.0 - i * 4.0) : (60.0 + (i - 5) * 6.0),
              isCharging: i >= 6,
              chargeCounterUah:
                  ((i < 6 ? (80.0 - i * 4.0) : (60.0 + (i - 5) * 6.0)) * 50000)
                      .round(),
            ),
        ];
        final richReport = _sampleReport(isCharging: true);
        final reportWithSeries = PowerReport24h(
          observedHours: richReport.observedHours,
          watchdogActiveHours: richReport.watchdogActiveHours,
          keepAliveReqs: richReport.keepAliveReqs,
          restPollReqs: richReport.restPollReqs,
          academicSyncCycles: richReport.academicSyncCycles,
          academicHttpReqs: richReport.academicHttpReqs,
          reauthReqs: richReport.reauthReqs,
          reminderEvals: richReport.reminderEvals,
          effectiveCpuMs: richReport.effectiveCpuMs,
          kernelDeltaCpuMs: richReport.kernelDeltaCpuMs,
          appRxBytes: richReport.appRxBytes,
          appTxBytes: richReport.appTxBytes,
          kernelDeltaRxBytes: richReport.kernelDeltaRxBytes,
          kernelDeltaTxBytes: richReport.kernelDeltaTxBytes,
          wifiEvents: richReport.wifiEvents,
          mobileEvents: richReport.mobileEvents,
          cpuMah: richReport.cpuMah,
          radioMah: richReport.radioMah,
          wakeLockFloorMah: richReport.wakeLockFloorMah,
          totalEstimatedMah: richReport.totalEstimatedMah,
          batteryCapacityMah: richReport.batteryCapacityMah,
          capacityIsMeasured: richReport.capacityIsMeasured,
          estimatedBatteryPct: richReport.estimatedBatteryPct,
          projected24hMah: richReport.projected24hMah,
          projected24hPct: richReport.projected24hPct,
          observedDischargeHours: richReport.observedDischargeHours,
          deviceDischargePct: richReport.deviceDischargePct,
          deviceDischargeMah: richReport.deviceDischargeMah,
          hourlySeries: richReport.hourlySeries,
          liveSnapshot: richReport.liveSnapshot,
          batteryHistory: history,
        );

        var reloadCount = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              spadaTabProvider.overrideWith(SpadaTabNotifier.new),
              serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
              powerReport24hProvider.overrideWith((ref) async {
                reloadCount++;
                return reportWithSeries;
              }),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(390, 844),
                  disableAnimations: true,
                ),
                child: Scaffold(body: ServicesHubScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SoftBounceRefreshScrollView), findsOneWidget);
        expect(find.text('Geser dan ketuk untuk melihat'), findsOneWidget);

        var hapticTicks = 0;
        HapticBridge.resetForTest();
        HapticBridge.debugOnTick = ({required bool strong}) => hapticTicks++;
        addTearDown(HapticBridge.resetForTest);

        // Ketuk grafik -> muncul ringkasan rentang jam (% & mAh) + handle seret sorotan.
        final chartFinder = find.descendant(
          of: find.byType(BatteryHistoryChartCard),
          matching: find.byType(CustomPaint),
        );
        await tester.tap(chartFinder.first);
        await tester.pumpAndSettle();

        expect(hapticTicks, greaterThanOrEqualTo(1));
        expect(find.text('Geser dan ketuk untuk melihat'), findsOneWidget);
        final summaryFinder = find.byKey(
          const ValueKey<String>('battery-highlight-summary'),
        );
        expect(summaryFinder, findsOneWidget);
        expect(find.textContaining('mAh'), findsWidgets);
        final dragHandle = find.byKey(
          const ValueKey<String>('battery-highlight-drag-handle'),
        );
        expect(dragHandle, findsOneWidget);

        final beforeRange = tester
            .widgetList<Text>(
              find.descendant(of: summaryFinder, matching: find.byType(Text)),
            )
            .first
            .data;

        // Tipe Seret 2: seret sorotan halus ke kiri -> rentang jam bergeser & memicu getar.
        final ticksBeforeDrag = hapticTicks;
        HapticBridge.resetForTest();
        HapticBridge.debugOnTick = ({required bool strong}) => hapticTicks++;
        await tester.drag(dragHandle, const Offset(-130, 0));
        await tester.pumpAndSettle();

        final afterRange = tester
            .widgetList<Text>(
              find.descendant(of: summaryFinder, matching: find.byType(Text)),
            )
            .first
            .data;
        expect(afterRange, isNot(equals(beforeRange)));
        expect(hapticTicks, greaterThan(ticksBeforeDrag));

        // Tarik ke bawah pada halaman Layanan -> memicu handoff reload ke tombol kanan atas.
        final beforeReload = reloadCount;
        await tester.drag(find.text('Layanan'), const Offset(0, 140));
        await tester.pumpAndSettle();
        expect(reloadCount, greaterThan(beforeReload));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ekspansi tinggi kartu grafik baterai berjalan halus saat ketuk & tutup, dan PillSearchBar memakai 05 Glow 5-layer dengan cari di kiri & mic speech-to-text di kanan',
      (tester) async {
        final report = _sampleReport(isCharging: false);
        final searchCtrl = TextEditingController();
        addTearDown(searchCtrl.dispose);
        var voiceTriggered = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              backgroundColor: AppColors.bgCanvas,
              body: ListView(
                padding: const EdgeInsets.all(28),
                children: [
                  PillSearchBar(
                    controller: searchCtrl,
                    hintText: 'Cari mata kuliah atau tugas...',
                    onChanged: (_) {},
                    onVoiceSearch: () {
                      voiceTriggered = true;
                      searchCtrl.text = 'Algoritma';
                    },
                  ),
                  const SizedBox(height: 28),
                  BatteryHistoryChartCard(report: report),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verifikasi 5-layer 05 Glow terpasang bebas clipping (Stack Clip.none).
        final glowStack = tester.widget<Stack>(
          find.byKey(const ValueKey<String>('glow-search-bar-stack')),
        );
        expect(glowStack.clipBehavior, Clip.none);
        expect(
          find.byKey(const ValueKey<String>('glow-search-outer-painter')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('glow-search-inner-painter')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('glow-search-core-painter')),
          findsOneWidget,
        );

        // Ikon kaca pembesar di KIRI TextField dan tombol mic solid di KANAN TextField.
        final searchIconFinder = find.descendant(
          of: find.byType(PillSearchBar),
          matching: find.byWidgetPredicate(
            (w) => w is AppSvgIcon && w.asset == AppIcons.search,
          ),
        );
        final micButtonFinder =
            find.byKey(const ValueKey<String>('search-voice-mic-button'));
        final textFieldFinder = find.byType(TextField);
        expect(searchIconFinder, findsOneWidget);
        expect(micButtonFinder, findsOneWidget);
        expect(
          tester.getCenter(searchIconFinder).dx,
          lessThan(tester.getCenter(textFieldFinder).dx),
        );
        expect(
          tester.getCenter(micButtonFinder).dx,
          greaterThan(tester.getCenter(textFieldFinder).dx),
        );

        // Ketuk tombol mic -> memicu Speech-to-Text dan mengisi teks pencarian.
        await tester.tap(micButtonFinder);
        await tester.pumpAndSettle();
        expect(voiceTriggered, isTrue);
        expect(searchCtrl.text, 'Algoritma');

        // Fokus ke TextField -> kapsul tetap 100% stabil ukuran & posisi (52dp).
        final boxFinder =
            find.byKey(const ValueKey<String>('glow-search-bar-box'));
        final idleRect = tester.getRect(boxFinder);
        expect(idleRect.height, 52.0);
        await tester.tap(textFieldFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.getRect(boxFinder), idleRect);

        // Ketuk area luar untuk unfocus -> animasi berhenti bersih.
        await tester.tapAt(const Offset(20, 500));
        await tester.pumpAndSettle();

        // Ketuk grafik baterai dengan animasi aktif -> tinggi kartu membesar halus.
        final chartCard = find.byType(BatteryHistoryChartCard);
        final initialHeight = tester.getSize(chartCard).height;
        final chartPaint = find.descendant(
          of: chartCard,
          matching: find.byType(CustomPaint),
        );
        await tester.tap(chartPaint.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        final midHeight = tester.getSize(chartCard).height;
        await tester.pumpAndSettle();
        final expandedHeight = tester.getSize(chartCard).height;

        expect(midHeight, greaterThan(initialHeight));
        expect(expandedHeight, greaterThan(midHeight));
        expect(
          find.byKey(const ValueKey<String>('battery-highlight-summary')),
          findsOneWidget,
        );

        // Tutup sorotan -> tinggi kartu kembali menyusut halus ke tinggi awal.
        await tester.tap(find.bySemanticsLabel('Tutup sorotan'));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(chartCard).height,
          closeTo(initialHeight, 0.5),
        );
        expect(tester.takeException(), isNull);
      },
    );

    test('klasifikasi segmen merah boros baterai (>= 18%/jam & >= 3% & >= 5 mnt)', () {
      const t0 = 1765680000000;
      BatteryLevelPoint pt(int offsetMin, double pct, {bool charging = false}) =>
          BatteryLevelPoint(
            recordedAt: t0 + offsetMin * 60 * 1000,
            batteryPct: pct,
            isCharging: charging,
          );

      // Pemakaian normal: -10%/jam & -17%/jam -> bukan boros.
      expect(
        BatteryHistoryChartCard.isHeavyDrainSegment(pt(0, 80), pt(60, 70)),
        isFalse,
      );
      expect(
        BatteryHistoryChartCard.isHeavyDrainSegment(pt(0, 80), pt(60, 63)),
        isFalse,
      );
      // Tepat batas 18%/jam -> boros.
      expect(
        BatteryHistoryChartCard.isHeavyDrainSegment(pt(0, 80), pt(60, 62)),
        isTrue,
      );
      expect(
        BatteryHistoryChartCard.drainRatePctPerHour(pt(0, 80), pt(60, 62)),
        closeTo(18.0, 0.01),
      );
      // Anti false-positive pembulatan 1-2% di interval 10 menit -> bukan boros.
      expect(
        BatteryHistoryChartCard.isHeavyDrainSegment(pt(0, 80), pt(10, 78)),
        isFalse,
      );
      // Penurunan tajam 3% dalam 10 menit (= 18%/jam) -> boros.
      expect(
        BatteryHistoryChartCard.isHeavyDrainSegment(pt(0, 80), pt(10, 77)),
        isTrue,
      );
      // Noise singkat < 5 menit -> bukan boros.
      expect(
        BatteryHistoryChartCard.isHeavyDrainSegment(pt(0, 80), pt(3, 77)),
        isFalse,
      );
      // Sedang mengisi -> bukan boros.
      expect(
        BatteryHistoryChartCard.isHeavyDrainSegment(
          pt(0, 80, charging: true),
          pt(30, 65, charging: true),
        ),
        isFalse,
      );
      // Baru cabut charger lalu turun drastis 15% dalam 30 menit (30%/jam) -> boros.
      expect(
        BatteryHistoryChartCard.isHeavyDrainSegment(
          pt(0, 90, charging: true),
          pt(30, 75, charging: false),
        ),
        isTrue,
      );
    });

    testWidgets(
      'grafik baterai hanya menampilkan indikator boros merah pada segmen yang menukik tajam',
      (tester) async {
        final t0 = DateTime(2026, 12, 14, 10, 0).millisecondsSinceEpoch;
        final base = _sampleReport(isCharging: false);

        PowerReport24h withHistory(List<BatteryLevelPoint> history) =>
            PowerReport24h(
              observedHours: base.observedHours,
              watchdogActiveHours: base.watchdogActiveHours,
              keepAliveReqs: base.keepAliveReqs,
              restPollReqs: base.restPollReqs,
              academicSyncCycles: base.academicSyncCycles,
              academicHttpReqs: base.academicHttpReqs,
              reauthReqs: base.reauthReqs,
              reminderEvals: base.reminderEvals,
              effectiveCpuMs: base.effectiveCpuMs,
              kernelDeltaCpuMs: base.kernelDeltaCpuMs,
              appRxBytes: base.appRxBytes,
              appTxBytes: base.appTxBytes,
              kernelDeltaRxBytes: base.kernelDeltaRxBytes,
              kernelDeltaTxBytes: base.kernelDeltaTxBytes,
              wifiEvents: base.wifiEvents,
              mobileEvents: base.mobileEvents,
              cpuMah: base.cpuMah,
              radioMah: base.radioMah,
              wakeLockFloorMah: base.wakeLockFloorMah,
              totalEstimatedMah: base.totalEstimatedMah,
              batteryCapacityMah: base.batteryCapacityMah,
              capacityIsMeasured: base.capacityIsMeasured,
              estimatedBatteryPct: base.estimatedBatteryPct,
              projected24hMah: base.projected24hMah,
              projected24hPct: base.projected24hPct,
              observedDischargeHours: base.observedDischargeHours,
              deviceDischargePct: base.deviceDischargePct,
              deviceDischargeMah: base.deviceDischargeMah,
              hourlySeries: base.hourlySeries,
              liveSnapshot: base.liveSnapshot,
              batteryHistory: history,
            );

        // 1. Seri turun normal (-4%/jam) -> tidak ada teks Boros saat disorot.
        final normalReport = withHistory(<BatteryLevelPoint>[
          BatteryLevelPoint(recordedAt: t0, batteryPct: 84, isCharging: false),
          BatteryLevelPoint(
            recordedAt: t0 + 3600000,
            batteryPct: 80,
            isCharging: false,
          ),
        ]);
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey<String>('normal-chart-app'),
            theme: AppTheme.light(),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  BatteryHistoryChartCard(
                    key: const ValueKey<String>('normal-chart'),
                    report: normalReport,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final normalPaint = find.descendant(
          of: find.byType(BatteryHistoryChartCard),
          matching: find.byType(CustomPaint),
        );
        await tester.tap(normalPaint.last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('battery-highlight-summary')),
          findsOneWidget,
        );
        expect(find.textContaining('Boros'), findsNothing);

        // 2. Seri menukik tajam (-12% dalam 30 menit = -24%/jam) -> muncul badge Boros.
        final steepReport = withHistory(<BatteryLevelPoint>[
          BatteryLevelPoint(recordedAt: t0, batteryPct: 90, isCharging: false),
          BatteryLevelPoint(
            recordedAt: t0 + 1800000,
            batteryPct: 78,
            isCharging: false,
          ),
        ]);
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey<String>('steep-chart-app'),
            theme: AppTheme.light(),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  BatteryHistoryChartCard(
                    key: const ValueKey<String>('steep-chart'),
                    report: steepReport,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final steepPaint = find.descendant(
          of: find.byType(BatteryHistoryChartCard),
          matching: find.byType(CustomPaint),
        );
        await tester.tap(steepPaint.last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('battery-highlight-summary')),
          findsOneWidget,
        );
        expect(find.text('Boros · -24%/jam'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'DeviceSpecsScreen merender spesifikasi iPhone (Apple Silicon) & fallback Android parsial tanpa error di layar sempit 300x640',
      (tester) async {
        tester.view.physicalSize = const Size(300, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final base = _sampleReport(isCharging: false);
        final now = base.liveSnapshot!.recordedAt;

        PowerReport24h withLive(PowerSnapshot live) => PowerReport24h(
              observedHours: base.observedHours,
              watchdogActiveHours: base.watchdogActiveHours,
              keepAliveReqs: base.keepAliveReqs,
              restPollReqs: base.restPollReqs,
              academicSyncCycles: base.academicSyncCycles,
              academicHttpReqs: base.academicHttpReqs,
              reauthReqs: base.reauthReqs,
              reminderEvals: base.reminderEvals,
              effectiveCpuMs: base.effectiveCpuMs,
              kernelDeltaCpuMs: base.kernelDeltaCpuMs,
              appRxBytes: base.appRxBytes,
              appTxBytes: base.appTxBytes,
              kernelDeltaRxBytes: base.kernelDeltaRxBytes,
              kernelDeltaTxBytes: base.kernelDeltaTxBytes,
              wifiEvents: base.wifiEvents,
              mobileEvents: base.mobileEvents,
              cpuMah: base.cpuMah,
              radioMah: base.radioMah,
              wakeLockFloorMah: base.wakeLockFloorMah,
              totalEstimatedMah: base.totalEstimatedMah,
              batteryCapacityMah: base.batteryCapacityMah,
              capacityIsMeasured: base.capacityIsMeasured,
              estimatedBatteryPct: base.estimatedBatteryPct,
              projected24hMah: base.projected24hMah,
              projected24hPct: base.projected24hPct,
              observedDischargeHours: base.observedDischargeHours,
              deviceDischargePct: base.deviceDischargePct,
              deviceDischargeMah: base.deviceDischargeMah,
              hourlySeries: base.hourlySeries,
              liveSnapshot: live,
              batteryHistory: base.batteryHistory,
            );

        // 1. Skenario iPhone 16 Pro (hw.machine = iPhone17,1).
        final iphoneSnap = PowerSnapshot(
          recordedAt: now,
          bootElapsedMs: 1000,
          procCpuMs: 100,
          uidRxBytes: 0,
          uidTxBytes: 0,
          batteryPct: 80,
          isCharging: false,
          temperatureC: 31,
          voltageMv: 4100,
          pssKb: 50000,
          ignoringBatteryOpt: true,
          standbyBucket: 'active',
          networkType: 'wifi',
          deviceModel: 'iPhone17,1',
        );
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('iphone-specs-scope'),
            overrides: [
              serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
              powerReport24hProvider.overrideWith(
                (ref) async => withLive(iphoneSnap),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const DeviceSpecsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('offline_apple_vector')),
          findsOneWidget,
        );
        expect(find.text('Apple A18 Pro'), findsOneWidget);
        expect(find.text('6 Core (arm64e)'), findsOneWidget);
        expect(find.text('iPhone 16 Pro (iPhone17,1)'), findsOneWidget);
        expect(find.text('8.0 GB (8192 MB)'), findsOneWidget);
        expect(find.text('T8140P'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Skenario Android parsial (metadata OEM minim/unknown) -> aman tanpa error.
        final partialAndroidSnap = PowerSnapshot(
          recordedAt: now,
          bootElapsedMs: 1000,
          procCpuMs: 100,
          uidRxBytes: 0,
          uidTxBytes: 0,
          batteryPct: 70,
          isCharging: false,
          temperatureC: 30,
          voltageMv: 4000,
          pssKb: 40000,
          ignoringBatteryOpt: true,
          standbyBucket: 'active',
          networkType: 'wifi',
          chipsetName: '',
          chipsetModel: 'unknown',
          boardPlatform: 'mt6878',
          deviceModel: 'Generic Android',
          cpuCores: 0,
          abi: '',
          totalRamMb: 0,
        );
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('partial-android-specs-scope'),
            overrides: [
              serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
              powerReport24hProvider.overrideWith(
                (ref) async => withLive(partialAndroidSnap),
              ),
              chipsetOnlineImageProvider.overrideWith(
                (ref, profile) async => null,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const DeviceSpecsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Mobile SoC'), findsOneWidget);
        expect(find.text('Generic Android'), findsOneWidget);
        expect(find.text('mt6878'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

