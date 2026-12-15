import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/power_telemetry.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/power_telemetry_repository.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/soft_components.dart';
import 'package:webvault/presentation/widgets/spada_auth_dialogs.dart';
import 'package:webvault/presentation/widgets/spada_sync_dialog.dart';

class _ControlledSyncService implements SpadaSyncService {
  _ControlledSyncService(this._handler);

  final Future<SpadaSyncOutcome> Function(
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  ) _handler;

  @override
  Future<SpadaSyncOutcome> syncSite(
    SiteProfile site, {
    bool forceFullScan = true,
    Duration fullScanMinAge = const Duration(minutes: 60),
    bool includePastSemesters = false,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) =>
      _handler(onProgress, cancelToken);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopVault implements SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopPowerRepo implements PowerTelemetryRepository {
  @override
  Future<void> recordWorkEvent({
    required PowerWorkType type,
    int httpReqs = 0,
    int rxBytes = 0,
    int txBytes = 0,
    int workMs = 0,
    bool onMobileData = false,
    bool countNetworkEvent = true,
    int heartbeatMs = 0,
    String batteryMode = 'saver',
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopServiceStatusNotifier extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState();

  @override
  Future<void> triggerEcoSyncNow() async {}
}

class _SpyLocalNotificationService implements LocalNotificationService {
  final List<({String siteId, String title, String body, int progressPercent})>
      progressUpdates =
      <({String siteId, String title, String body, int progressPercent})>[];
  int dismissCalls = 0;

  @override
  Future<void> showSyncProgressNotification({
    required String siteId,
    required String title,
    required String body,
    required int progressPercent,
  }) async {
    progressUpdates.add((
      siteId: siteId,
      title: title,
      body: body,
      progressPercent: progressPercent,
    ));
  }

  @override
  Future<void> dismissSyncProgressNotification() async {
    dismissCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TriggerHost extends ConsumerWidget {
  const _TriggerHost({
    required this.site,
    this.includePastSemesters,
    this.silentOnAuthError = false,
    this.onExitToApp,
    this.onOpenBrowser,
    this.onResult,
  });

  final SiteProfile site;
  final bool? includePastSemesters;
  final bool silentOnAuthError;
  final Future<void> Function()? onExitToApp;
  final VoidCallback? onOpenBrowser;
  final ValueChanged<SpadaSyncOutcome?>? onResult;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        actions: [
          ValueListenableBuilder<bool>(
            valueListenable: SpadaSyncSessionManager.isRunning,
            builder: (context, syncRunning, _) => SoftCircleIconButton(
              icon: AppIcons.sync,
              tooltip: 'Sinkronkan sekarang',
              busy: syncRunning,
              onPressed: () {},
              onBusyPressed: () => reopenActiveSpadaSyncDialog(context),
            ),
          ),
        ],
      ),
      body: Center(
        child: ElevatedButton(
          onPressed: () async {
            final res = await runSpadaSyncWithDialog(
              context: context,
              ref: ref,
              site: site,
              includePastSemesters: includePastSemesters,
              silentOnAuthError: silentOnAuthError,
              onExitToApp: onExitToApp,
              onOpenBrowser: onOpenBrowser,
            );
            onResult?.call(res);
          },
          child: const Text('Mulai Sync'),
        ),
      ),
    );
  }
}

void main() {
  final site = SpadaPreset.createProfile(id: 'spada-dialog-test');

  tearDown(SpadaSyncSessionManager.resetForTest);

  Widget wrapHost(
    _ControlledSyncService sync,
    Widget child, {
    _SpyLocalNotificationService? notifSpy,
  }) {
    final spy = notifSpy ?? _SpyLocalNotificationService();
    return ProviderScope(
      overrides: [
        spadaSyncServiceProvider.overrideWithValue(sync),
        secureVaultProvider.overrideWithValue(_NoopVault()),
        powerTelemetryRepositoryProvider.overrideWithValue(_NoopPowerRepo()),
        serviceStatusProvider.overrideWith(_NoopServiceStatusNotifier.new),
        localNotificationServiceProvider.overrideWithValue(spy),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: child,
      ),
    );
  }

  testWidgets(
    'pop-up menampilkan progres per tahap, ringkasan nyata, dan tombol Lihat di Aplikasi',
    (tester) async {
      final completer = Completer<SpadaSyncOutcome>();
      void Function(SpadaSyncProgress)? emitProgress;
      var exitedToApp = false;

      final sync = _ControlledSyncService((onProgress, _) {
        emitProgress = onProgress;
        return completer.future;
      });

      await tester.pumpWidget(
        wrapHost(
          sync,
          _TriggerHost(
            site: site,
            onExitToApp: () async {
              exitedToApp = true;
            },
          ),
        ),
      );

      await tester.tap(find.text('Mulai Sync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Memverifikasi sesi SPADA...'), findsOneWidget);

      emitProgress?.call(
        const SpadaSyncProgress(
          stage: SpadaSyncStage.scanningCourses,
          message: 'Memindai materi semester aktif...',
          detail: '4 dari 8 matkul · Kecerdasan Buatan',
          completedCourses: 4,
          totalCourses: 8,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Memindai materi semester aktif...'), findsOneWidget);
      expect(find.text('4 dari 8 matkul · Kecerdasan Buatan'), findsOneWidget);
      expect(find.text('69%'), findsOneWidget);

      completer.complete(
        const SpadaSyncOutcome(
          ok: true,
          courseCount: 8,
          newMaterialCount: 2,
          newTaskCount: 1,
        ),
      );
      await tester.pumpAndSettle();

      final checkIcon = tester.widget<AppSvgIcon>(
        find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.checkCircle,
        ),
      );
      expect(checkIcon.size, greaterThanOrEqualTo(48));
      expect(find.text('Sukses'), findsOneWidget);
      expect(find.text('Data SPADA Terbaru'), findsNothing);
      expect(find.text('Selesai'), findsNothing);
      expect(find.text('Mata Kuliah'), findsOneWidget);
      expect(find.text('Materi Baru'), findsOneWidget);
      expect(find.text('Tugas Baru'), findsOneWidget);
      expect(find.text('8'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('Lanjut'), findsOneWidget);
      expect(find.text('Lihat di Aplikasi'), findsNothing);
      expect(find.text('Tetap di Website'), findsNothing);

      await tester.tap(find.text('Lanjut'));
      await tester.pumpAndSettle();

      expect(exitedToApp, isTrue);
      expect(find.text('Mata Kuliah'), findsNothing);
    },
  );

  testWidgets(
    'Lanjutkan di Latar menutup pop-up lebih awal tanpa menghentikan sync',
    (tester) async {
      final completer = Completer<SpadaSyncOutcome>();
      SpadaSyncOutcome? finalResult;

      final sync = _ControlledSyncService((_, _) => completer.future);

      await tester.pumpWidget(
        wrapHost(
          sync,
          _TriggerHost(
            site: site,
            onResult: (r) => finalResult = r,
          ),
        ),
      );

      await tester.tap(find.text('Mulai Sync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Lanjutkan di Latar'), findsOneWidget);
      await tester.tap(find.text('Lanjutkan di Latar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Lanjutkan di Latar'), findsNothing);
      expect(finalResult, isNull);

      completer.complete(const SpadaSyncOutcome(ok: true, courseCount: 5));
      await tester.pumpAndSettle();

      expect(finalResult?.ok, isTrue);
      expect(finalResult?.courseCount, 5);
    },
  );

  testWidgets(
    'authExpired menutup otomatis saat silentOnAuthError=true dan tampil saat false',
    (tester) async {
      final silentSync = _ControlledSyncService(
        (_, _) async => const SpadaSyncOutcome(authExpired: true),
      );
      SpadaSyncOutcome? silentResult = const SpadaSyncOutcome(ok: true);

      await tester.pumpWidget(
        wrapHost(
          silentSync,
          _TriggerHost(
            site: site,
            silentOnAuthError: true,
            onResult: (r) => silentResult = r,
          ),
        ),
      );

      await tester.tap(find.text('Mulai Sync'));
      await tester.pumpAndSettle();
      expect(silentResult, isNull);
      expect(find.text('SPADA Belum Aktif'), findsNothing);

      var openedPortal = false;
      await tester.pumpWidget(
        wrapHost(
          silentSync,
          _TriggerHost(
            site: site,
            silentOnAuthError: false,
            onOpenBrowser: () => openedPortal = true,
          ),
        ),
      );

      await tester.tap(find.text('Mulai Sync'));
      await tester.pumpAndSettle();
      expect(find.text('SPADA Belum Aktif'), findsOneWidget);
      expect(find.text('Silakan login terlebih dahulu'), findsOneWidget);
      expect(find.text('Tutup'), findsNothing);
      expect(find.text('Login'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byWidgetPredicate(
            (w) => w is AppSvgIcon && w.asset == AppIcons.navLoginFill,
          ),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Login'));
      await tester.pumpAndSettle();
      expect(openedPortal, isTrue);
    },
  );

  testWidgets(
    'tombol Batalkan dihapus dan tombol silang X membatalkan CancelToken serta menghapus notifikasi',
    (tester) async {
      final completer = Completer<SpadaSyncOutcome>();
      final notifSpy = _SpyLocalNotificationService();
      CancelToken? capturedToken;
      SpadaSyncOutcome? finalResult = const SpadaSyncOutcome(ok: true);

      final sync = _ControlledSyncService((_, token) {
        capturedToken = token;
        token?.whenCancel.then((_) {
          if (!completer.isCompleted) {
            completer.complete(const SpadaSyncOutcome(cancelled: true));
          }
        });
        return completer.future;
      });

      await tester.pumpWidget(
        wrapHost(
          sync,
          _TriggerHost(
            site: site,
            onResult: (r) => finalResult = r,
          ),
          notifSpy: notifSpy,
        ),
      );

      await tester.tap(find.text('Mulai Sync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Batalkan'), findsNothing);
      expect(find.text('Lanjutkan di Latar'), findsOneWidget);
      expect(notifSpy.progressUpdates, isNotEmpty);
      expect(SpadaSyncSessionManager.isRunning.value, isTrue);

      await tester.tap(find.byType(MinimalDialogCloseButton));
      await tester.pumpAndSettle();

      expect(capturedToken?.isCancelled, isTrue);
      expect(finalResult, isNull);
      expect(notifSpy.dismissCalls, greaterThanOrEqualTo(1));
      expect(SpadaSyncSessionManager.isRunning.value, isFalse);
      expect(find.text('Sinkronisasi Gagal'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'notifikasi progres ongoing aktif selama sync dan tap ikon reload berputar atau notifikasi membuka pop-up lagi (mode Semua)',
    (tester) async {
      final completer = Completer<SpadaSyncOutcome>();
      final notifSpy = _SpyLocalNotificationService();
      void Function(SpadaSyncProgress)? emitProgress;
      var syncCalls = 0;

      final sync = _ControlledSyncService((onProgress, _) {
        syncCalls++;
        emitProgress = onProgress;
        return completer.future;
      });

      await tester.pumpWidget(
        wrapHost(
          sync,
          _TriggerHost(
            site: site,
            includePastSemesters: true,
          ),
          notifSpy: notifSpy,
        ),
      );

      await tester.tap(find.text('Mulai Sync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(syncCalls, 1);
      expect(notifSpy.progressUpdates.length, 1);
      expect(
        notifSpy.progressUpdates.first.body,
        contains('semua semester'),
      );
      expect(SpadaSyncSessionManager.isRunning.value, isTrue);

      // Minimalkan ke latar.
      await tester.tap(find.text('Lanjutkan di Latar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(Dialog), findsNothing);
      expect(SpadaSyncSessionManager.isRunning.value, isTrue);
      expect(notifSpy.dismissCalls, 0);

      // Progres berjalan di latar memperbarui notifikasi ongoing.
      emitProgress?.call(
        const SpadaSyncProgress(
          stage: SpadaSyncStage.scanningCourses,
          message: 'Memindai semua materi...',
          detail: '5 dari 10 matkul · Basis Data',
          completedCourses: 5,
          totalCourses: 10,
        ),
      );
      await tester.pump();

      expect(notifSpy.progressUpdates.last.title, 'Memindai semua materi...');
      expect(
        notifSpy.progressUpdates.last.body,
        '5 dari 10 matkul · Basis Data',
      );
      expect(notifSpy.progressUpdates.last.progressPercent, 69);

      // Ketuk ikon reload yang sedang berputar di kanan atas -> pop-up terbuka lagi.
      await tester.tap(find.byType(SoftCircleIconButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(syncCalls, 1);
      expect(find.text('Memindai semua materi...'), findsOneWidget);
      expect(find.text('5 dari 10 matkul · Basis Data'), findsOneWidget);
      expect(find.text('69%'), findsOneWidget);
      expect(find.text('Batalkan'), findsNothing);

      // Minimalkan lagi lalu simulasikan ketukan notifikasi Android (reopenActiveSpadaSyncDialog).
      await tester.tap(find.text('Lanjutkan di Latar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(Dialog), findsNothing);

      final hostContext = tester.element(find.byType(_TriggerHost));
      unawaited(reopenActiveSpadaSyncDialog(hostContext));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Memindai semua materi...'), findsOneWidget);

      // Selesaikan sinkronisasi -> notifikasi ongoing dihapus otomatis.
      completer.complete(
        const SpadaSyncOutcome(
          ok: true,
          courseCount: 10,
          newMaterialCount: 1,
          newTaskCount: 0,
        ),
      );
      await tester.pumpAndSettle();

      expect(notifSpy.dismissCalls, greaterThanOrEqualTo(1));
      expect(SpadaSyncSessionManager.isRunning.value, isFalse);
      expect(find.text('Sukses'), findsOneWidget);

      // Verifikasi deep-link action notifikasi progres.
      final encoded = LocalNotificationService.encodeDeepLink(
        siteId: site.id,
        action: LocalNotificationService.syncProgressAction,
      );
      final decoded = LocalNotificationService.decodeDeepLink(encoded);
      expect(decoded?.siteId, site.id);
      expect(decoded?.action, LocalNotificationService.syncProgressAction);
    },
  );
}

