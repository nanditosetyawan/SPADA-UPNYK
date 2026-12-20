import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service_platform_interface/flutter_background_service_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/l10n/app_strings.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/core/theme/theme_channel.dart';
import 'package:webvault/core/utils/app_icon_channel.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/watchdog_service.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/settings_screen.dart';

class _MemStorage extends FlutterSecureStorage {
  final Map<String, String> store = <String, String>{};

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      store[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      store.remove(key);
}

class _FakeBgServicePlatform extends FlutterBackgroundServicePlatform
    with MockPlatformInterfaceMixin {
  bool running = false;
  bool configured = false;
  bool autoStartOnBoot = false;
  int startCount = 0;
  int stopInvokes = 0;
  int reloadInvokes = 0;
  Duration startDelay = Duration.zero;
  Duration stopDelay = Duration.zero;
  bool _pendingStop = false;

  final Map<String, StreamController<Map<String, dynamic>?>> _streams =
      <String, StreamController<Map<String, dynamic>?>>{};

  StreamController<Map<String, dynamic>?> _ctrl(String method) =>
      _streams.putIfAbsent(
        method,
        () => StreamController<Map<String, dynamic>?>.broadcast(),
      );

  @override
  Future<bool> configure({
    required IosConfiguration iosConfiguration,
    required AndroidConfiguration androidConfiguration,
  }) async {
    configured = true;
    autoStartOnBoot = androidConfiguration.autoStartOnBoot;
    if (androidConfiguration.autoStart) {
      await start();
    }
    return true;
  }

  @override
  Future<bool> start() async {
    startCount++;
    _pendingStop = false;
    if (startDelay == Duration.zero) {
      running = true;
    } else {
      unawaited(
        Future<void>.delayed(startDelay).then((_) {
          if (!_pendingStop) running = true;
        }),
      );
    }
    return true;
  }

  @override
  Future<bool> isServiceRunning() async => running;

  @override
  void invoke(String method, [Map<String, dynamic>? arg]) {
    if (method == WatchdogService.cmdStopService) {
      stopInvokes++;
      _pendingStop = true;
      if (stopDelay == Duration.zero) {
        running = false;
        emit(WatchdogService.eventStatusUpdate, <String, dynamic>{
          'running': false,
          'activeSiteCount': 0,
          'message': 'Stopped',
        });
      } else {
        unawaited(
          Future<void>.delayed(stopDelay).then((_) {
            if (_pendingStop) {
              running = false;
              emit(WatchdogService.eventStatusUpdate, <String, dynamic>{
                'running': false,
                'activeSiteCount': 0,
                'message': 'Stopped',
              });
            }
          }),
        );
      }
    } else if (method == WatchdogService.cmdReloadSites) {
      reloadInvokes++;
    }
  }

  void emit(String method, Map<String, dynamic>? payload) {
    _ctrl(method).add(payload);
  }

  @override
  Stream<Map<String, dynamic>?> on(String method) => _ctrl(method).stream;

  Future<void> dispose() async {
    for (final c in _streams.values) {
      await c.close();
    }
  }
}

class _FakeSchedulerHarness {
  bool scheduled = false;
  bool enabledPref = false;
  bool explicitlyStopped = false;
  int intervalMinutes = 30;
  bool jobRunning = false;
  int scheduleCalls = 0;
  int cancelCalls = 0;
  int triggerImmediateCalls = 0;

  static const MethodChannel _channel = MethodChannel('webvault/scheduler');

  static const MethodChannel _permChannel =
      MethodChannel('flutter.baseflow.com/permissions/methods');

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_permChannel, (MethodCall call) async {
      switch (call.method) {
        case 'checkPermissionStatus':
          return 1; // granted
        case 'requestPermissions':
          final list = (call.arguments as List<dynamic>?) ?? const <dynamic>[];
          return <int, int>{
            for (final item in list)
              if (item is int) item: 1,
          };
      }
      return 0;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (MethodCall call) async {
      switch (call.method) {
        case 'schedulePeriodic':
          scheduleCalls++;
          final args = call.arguments as Map<dynamic, dynamic>? ?? const {};
          intervalMinutes = (args['intervalMinutes'] as num?)?.toInt() ?? 30;
          scheduled = true;
          enabledPref = true;
          explicitlyStopped = false;
          return true;
        case 'cancelPeriodic':
          cancelCalls++;
          scheduled = false;
          enabledPref = false;
          explicitlyStopped = true;
          return true;
        case 'triggerImmediate':
          triggerImmediateCalls++;
          return true;
        case 'getStatus':
          return <String, Object?>{
            'scheduled': scheduled,
            'enabledPref': enabledPref,
            'explicitlyStopped': explicitlyStopped,
            'intervalMinutes': intervalMinutes,
            'wifiOnly': false,
            'lastRunAtMs': 0,
            'lastDurationMs': 0,
            'lastResult': null,
            'jobRunning': jobRunning,
          };
      }
      return null;
    });
  }

  void uninstall() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_permChannel, null);
  }
}

class _StubSiteRepo implements SiteRepository {
  _StubSiteRepo(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> getActive() async => <SiteProfile>[_site];

  @override
  Future<List<SiteProfile>> getAll() async => <SiteProfile>[_site];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubSiteList extends SiteListNotifier {
  _StubSiteList(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[_site];
}

class _NoopThemeChannel extends ThemeChannel {
  @override
  Future<bool> setDarkMode(bool isDark) async => true;
}

class _NoopAppIconChannel extends AppIconChannel {
  @override
  Future<String?> getActiveIcon() async => AppIconCatalog.defaultId;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final site = SpadaPreset.createProfile(id: 'spada-sync-e2e')
      .copyWith(authStatus: AuthStatus.active);

  late _FakeBgServicePlatform fakeBg;
  late _FakeSchedulerHarness scheduler;
  late _MemStorage storage;
  late SecureVaultService vault;

  setUp(() async {
    fakeBg = _FakeBgServicePlatform();
    FlutterBackgroundServicePlatform.instance = fakeBg;

    scheduler = _FakeSchedulerHarness()..install();
    storage = _MemStorage();
    vault = SecureVaultService(storage: storage, cacheTtl: Duration.zero);
    await vault.writeSecurityConfig(
      const AppSecurityConfig(
        termsAccepted: true,
        preLoginTutorialDone: true,
        postLoginTutorialDone: true,
        autoSyncConfigured: false,
      ),
    );
  });

  tearDown(() async {
    scheduler.uninstall();
    await fakeBg.dispose();
  });

  ProviderContainer createContainer() {
    return ProviderContainer(
      overrides: [
        initialSecurityConfigProvider.overrideWithValue(
          const AppSecurityConfig(
            termsAccepted: true,
            preLoginTutorialDone: true,
            postLoginTutorialDone: true,
            autoSyncConfigured: false,
          ),
        ),
        secureVaultProvider.overrideWithValue(vault),
        siteRepositoryProvider.overrideWithValue(_StubSiteRepo(site)),
        siteListProvider.overrideWith(() => _StubSiteList(site)),
        themeChannelProvider.overrideWithValue(_NoopThemeChannel()),
        appIconChannelProvider.overrideWithValue(_NoopAppIconChannel()),
        spadaAccountProvider.overrideWith(
          (ref) async => SpadaAccountSnapshot(
            site: site,
            isLoggedIn: true,
            username: '124240083',
            displayName: 'Dito',
            hasSavedCredentials: true,
          ),
        ),
      ],
    );
  }

  group('Auto-Cek Latar & Pergantian Mode E2E', () {
    test(
      'AppSecurityConfig menyimpan autoSyncEnabled eksplisit & kompatibel data lama',
      () {
        const fresh = AppSecurityConfig();
        expect(fresh.autoSyncConfigured, isFalse);
        expect(fresh.autoSyncEnabled, isNull);
        expect(fresh.isAutoSyncEnabled, isFalse);

        final legacyDone = AppSecurityConfig.fromMap(
          const <String, dynamic>{'postLoginTutorialDone': true},
        );
        expect(legacyDone.isAutoSyncEnabled, isTrue);

        final turnedOff = legacyDone.copyWith(
          autoSyncConfigured: true,
          autoSyncEnabled: false,
          engineMode: WatchdogEngineMode.foreground,
          batteryMode: WatchdogBatteryMode.realtime,
        );
        final roundTrip = AppSecurityConfig.fromMap(turnedOff.toMap());
        expect(roundTrip.isAutoSyncEnabled, isFalse);
        expect(roundTrip.engineMode, WatchdogEngineMode.foreground);
        expect(roundTrip.batteryMode, WatchdogBatteryMode.realtime);
      },
    );

    test(
      'siklus lengkap Hemat -> Agresif -> OFF -> ON -> Hemat + ON -> OFF -> ON lancar tanpa bocor',
      () async {
        // Simulasikan lag Android saat start/stop ForegroundService (~150ms)
        fakeBg.startDelay = const Duration(milliseconds: 150);
        fakeBg.stopDelay = const Duration(milliseconds: 150);

        final container = createContainer();
        addTearDown(container.dispose);

        final notifier = container.read(serviceStatusProvider.notifier);
        await notifier.refresh();

        var st = container.read(serviceStatusProvider);
        expect(st.isRunning, isFalse);
        expect(st.checkPreset, BackgroundCheckPreset.eco30m);

        // 1. OFF -> ON (Hemat 30m): JobScheduler nyala, Foreground mati
        await notifier.toggle();
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isTrue);
        expect(st.isBusy, isFalse);
        expect(st.checkPreset, BackgroundCheckPreset.eco30m);
        expect(
          scheduler.scheduled,
          isTrue,
          reason: 'busy=${container.read(serviceStatusProvider).isBusy} schedCalls=${scheduler.scheduleCalls} cancelCalls=${scheduler.cancelCalls} notifGranted=${container.read(serviceStatusProvider).notificationGranted}',
        );
        expect(scheduler.intervalMinutes, 30);
        expect(fakeBg.running, isFalse);

        // 2. ON -> OFF -> ON (tetap di Hemat)
        await notifier.toggle();
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isFalse);
        expect(scheduler.scheduled, isFalse);
        expect(scheduler.explicitlyStopped, isTrue);
        expect((await vault.readSecurityConfig()).isAutoSyncEnabled, isFalse);

        await notifier.toggle();
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isTrue);
        expect(
          scheduler.scheduled,
          isTrue,
          reason: 'busy=${container.read(serviceStatusProvider).isBusy} schedCalls=${scheduler.scheduleCalls} cancelCalls=${scheduler.cancelCalls} notifGranted=${container.read(serviceStatusProvider).notificationGranted}',
        );
        expect(scheduler.intervalMinutes, 30);
        expect((await vault.readSecurityConfig()).isAutoSyncEnabled, isTrue);

        // 3. Hemat -> Agresif (5m): JobScheduler dibatalkan, Foreground Service menyala
        await notifier.applyCheckPreset(BackgroundCheckPreset.aggressive5m);
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isTrue);
        expect(st.isBusy, isFalse);
        expect(st.checkPreset, BackgroundCheckPreset.aggressive5m);
        expect(scheduler.scheduled, isFalse);
        expect(scheduler.explicitlyStopped, isTrue);
        expect(fakeBg.running, isTrue);
        expect(fakeBg.autoStartOnBoot, isTrue);

        // 4. Agresif -> Cepat -> Agresif: tetap pakai service berjalan via reloadSites (tanpa restart sia-sia)
        final startsBeforeReload = fakeBg.startCount;
        await notifier.applyCheckPreset(BackgroundCheckPreset.fast10m);
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isTrue);
        expect(st.checkPreset, BackgroundCheckPreset.fast10m);
        expect(fakeBg.startCount, startsBeforeReload);
        expect(fakeBg.reloadInvokes, greaterThanOrEqualTo(1));

        await notifier.applyCheckPreset(BackgroundCheckPreset.aggressive5m);
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isTrue);
        expect(st.checkPreset, BackgroundCheckPreset.aggressive5m);

        // 5. Agresif -> OFF: matikan foreground & autoStartOnBoot=false
        await notifier.toggle();
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isFalse);
        expect(st.isBusy, isFalse);
        expect(fakeBg.running, isFalse);
        expect(fakeBg.autoStartOnBoot, isFalse);
        expect(scheduler.scheduled, isFalse);
        final afterOffCfg = await vault.readSecurityConfig();
        expect(afterOffCfg.isAutoSyncEnabled, isFalse);
        expect(afterOffCfg.engineMode, WatchdogEngineMode.foreground);
        expect(afterOffCfg.batteryMode, WatchdogBatteryMode.realtime);

        // Stale event & refresh() pasca OFF TIDAK BOLEH membalikkan sakelar jadi ON!
        fakeBg.emit(WatchdogService.eventStatusUpdate, <String, dynamic>{
          'running': true,
          'activeSiteCount': 1,
          'message': 'Stale event',
        });
        await notifier.refresh();
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isFalse);

        // 6. OFF -> ON lagi: otomatis menyalakan kembali Agresif terakhir
        await notifier.toggle();
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isTrue);
        expect(st.checkPreset, BackgroundCheckPreset.aggressive5m);
        expect(fakeBg.running, isTrue);
        expect(fakeBg.autoStartOnBoot, isTrue);
        expect(scheduler.scheduled, isFalse);

        // 7. Agresif -> Hemat: Foreground mati bersih (autoStartOnBoot=false), JobScheduler 30m aktif
        await notifier.applyCheckPreset(BackgroundCheckPreset.eco30m);
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isTrue);
        expect(st.isBusy, isFalse);
        expect(st.checkPreset, BackgroundCheckPreset.eco30m);
        expect(fakeBg.running, isFalse);
        expect(fakeBg.autoStartOnBoot, isFalse);
        expect(
          scheduler.scheduled,
          isTrue,
          reason: 'busy=${container.read(serviceStatusProvider).isBusy} schedCalls=${scheduler.scheduleCalls} cancelCalls=${scheduler.cancelCalls} notifGranted=${container.read(serviceStatusProvider).notificationGranted}',
        );
        expect(scheduler.intervalMinutes, 30);

        // 8. Stress ketukan beruntun tanpa menunggu: Hemat -> Agresif -> Sedang -> OFF -> ON
        scheduler.jobRunning = true; // simulasi job lama sempat aktif sesaat saat cancel
        final f1 = notifier.applyCheckPreset(BackgroundCheckPreset.aggressive5m);
        final f2 = notifier.applyCheckPreset(BackgroundCheckPreset.eco15m);
        final f3 = notifier.stop();
        await Future.wait(<Future<void>>[f1, f2, f3]);
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isFalse);
        expect(st.isBusy, isFalse);
        expect(scheduler.scheduled, isFalse);
        expect(fakeBg.running, isFalse);

        // Terakhir ON lagi -> Sedang (15m) aktif mulus
        await notifier.start();
        st = container.read(serviceStatusProvider);
        expect(st.isRunning, isTrue);
        expect(st.checkPreset, BackgroundCheckPreset.eco15m);
        expect(
          scheduler.scheduled,
          isTrue,
          reason: 'busy=${container.read(serviceStatusProvider).isBusy} schedCalls=${scheduler.scheduleCalls} cancelCalls=${scheduler.cancelCalls} notifGranted=${container.read(serviceStatusProvider).notificationGranted}',
        );
        expect(scheduler.intervalMinutes, 15);
        expect(fakeBg.running, isFalse);
      },
    );

    testWidgets(
      'SettingsScreen UI end-to-end: toggle OFF -> ON -> Hemat -> Agresif -> OFF -> ON -> Hemat mulus & bebas crash',
      (tester) async {
        fakeBg.startDelay = const Duration(milliseconds: 40);
        fakeBg.stopDelay = const Duration(milliseconds: 40);

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              initialSecurityConfigProvider.overrideWithValue(
                const AppSecurityConfig(
                  termsAccepted: true,
                  preLoginTutorialDone: true,
                  postLoginTutorialDone: true,
                  autoSyncConfigured: false,
                ),
              ),
              secureVaultProvider.overrideWithValue(vault),
              siteRepositoryProvider.overrideWithValue(_StubSiteRepo(site)),
              siteListProvider.overrideWith(() => _StubSiteList(site)),
              themeChannelProvider.overrideWithValue(_NoopThemeChannel()),
              appIconChannelProvider.overrideWithValue(_NoopAppIconChannel()),
              spadaAccountProvider.overrideWith(
                (ref) async => SpadaAccountSnapshot(
                  site: site,
                  isLoggedIn: true,
                  username: '124240083',
                  displayName: 'Dito',
                  hasSavedCredentials: true,
                ),
              ),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                final lang = ref.watch(appLanguageProvider);
                AppStrings.setCurrent(lang);
                return AppStringsScope(
                  strings: AppStrings.forLanguage(lang),
                  child: MaterialApp(
                    theme: AppTheme.light(),
                    home: SettingsScreen(site: site),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(SettingsScreen)),
        );

        Future<void> pumpAsyncOp() async {
          await tester.pump();
          for (var i = 0; i < 60; i++) {
            await tester.pump(const Duration(milliseconds: 50));
            if (!container.read(serviceStatusProvider).isBusy) break;
          }
          await tester.pumpAndSettle();
        }
        await pumpAsyncOp();
        expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

        // Tap Switch -> ON (Hemat)
        await tester.tap(find.text('Auto-Cek Latar'));
        await pumpAsyncOp();
        expect(
          container.read(serviceStatusProvider).isRunning,
          isTrue,
          reason: 'busy=${container.read(serviceStatusProvider).isBusy} schedCalls=${scheduler.scheduleCalls}',
        );
        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
        expect(find.text('Agresif'), findsOneWidget);
        expect(
          scheduler.scheduled,
          isTrue,
          reason: 'busy=${container.read(serviceStatusProvider).isBusy} schedCalls=${scheduler.scheduleCalls} cancelCalls=${scheduler.cancelCalls} notifGranted=${container.read(serviceStatusProvider).notificationGranted}',
        );
        expect(scheduler.intervalMinutes, 30);

        // Tap Agresif
        await tester.ensureVisible(find.text('Agresif'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Agresif'));
        await pumpAsyncOp();
        expect(
          container.read(serviceStatusProvider).checkPreset,
          BackgroundCheckPreset.aggressive5m,
          reason: 'fgRunning=${fakeBg.running} starts=${fakeBg.startCount} busy=${container.read(serviceStatusProvider).isBusy}',
        );
        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
        expect(fakeBg.running, isTrue);
        expect(scheduler.scheduled, isFalse);

        // Tap Switch -> OFF
        await tester.ensureVisible(find.text('Auto-Cek Latar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Auto-Cek Latar'));
        await pumpAsyncOp();
        expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
        expect(fakeBg.running, isFalse);

        // Tap Switch -> ON lagi (Agresif langsung pulih)
        await tester.tap(find.text('Auto-Cek Latar'));
        await pumpAsyncOp();
        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
        expect(fakeBg.running, isTrue);
        expect(scheduler.scheduled, isFalse);

        // Tap Hemat lagi -> kembali eco 30m
        await tester.ensureVisible(find.text('Hemat'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hemat'));
        await pumpAsyncOp();
        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
        expect(fakeBg.running, isFalse);
        expect(
          scheduler.scheduled,
          isTrue,
          reason: 'busy=${container.read(serviceStatusProvider).isBusy} schedCalls=${scheduler.scheduleCalls} cancelCalls=${scheduler.cancelCalls} notifGranted=${container.read(serviceStatusProvider).notificationGranted}',
        );
        expect(scheduler.intervalMinutes, 30);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
