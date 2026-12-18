import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/core/utils/app_icon_channel.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/app_icon_picker_screen.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/screens/settings_screen.dart';
import 'package:webvault/presentation/screens/terms_screen.dart';

class _MemVaultService extends SecureVaultService {
  _MemVaultService({AppSecurityConfig? initial})
      : _config = initial ?? const AppSecurityConfig();

  AppSecurityConfig _config;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async => _config;

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig config) async {
    _config = config;
  }
}

class _FakeAppIconChannel extends AppIconChannel {
  _FakeAppIconChannel();

  String activeId = AppIconCatalog.defaultId;
  final List<String> setCalls = <String>[];
  bool failNextSet = false;

  @override
  Future<String?> getActiveIcon() async => activeId;

  @override
  Future<bool?> setActiveIcon(String iconId) async {
    setCalls.add(iconId);
    if (failNextSet) {
      failNextSet = false;
      return false;
    }
    activeId = iconId;
    return true;
  }
}

class _StubServiceStatusNotifier extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState(
        isRunning: true,
        activeSiteCount: 1,
        notificationGranted: true,
        batteryOptimizationIgnored: true,
        exactAlarmGranted: true,
      );
}

SiteProfile _demoSite() => SpadaPreset.createProfile(
      id: 'site-spada-icon-test',
      nowMs: 1700000000000,
    ).copyWith(authStatus: AuthStatus.active);

void main() {
  test('8 cleaned app icon assets, notification vector S, and keep.xml exist',
      () {
    expect(AppIconCatalog.all.length, 8);
    expect(
      AppIconCatalog.all.map((e) => e.id).toSet().length,
      8,
    );
    for (final option in AppIconCatalog.all) {
      expect(
        File(option.assetPath).existsSync(),
        isTrue,
        reason: 'Missing asset ${option.assetPath}',
      );
    }

    expect(LocalNotificationService.notificationSmallIcon, 'ic_stat_spada');
    expect(
      File('android/app/src/main/res/drawable/ic_stat_spada.xml').existsSync(),
      isTrue,
    );
    expect(
      File('android/app/src/main/res/drawable/ic_bg_service_small.xml')
          .existsSync(),
      isTrue,
    );
    final keepXml =
        File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
    expect(keepXml, contains('@drawable/ic_stat_spada'));
    expect(keepXml, contains('@drawable/ic_bg_service_small'));
  });

  testWidgets(
    'HomeScreen SPADA UPNYK display title uses LemonMilk Medium without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final site = _demoSite();
      final vault = _MemVaultService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(vault),
            spadaAccountProvider.overrideWith(
              (ref) async => SpadaAccountSnapshot(
                site: site,
                isLoggedIn: true,
                username: '124240083',
                displayName: 'Dito',
              ),
            ),
            courseSummariesProvider((siteId: site.id, currentOnly: true))
                .overrideWith(
              (ref) async => const <CourseSummary>[],
            ),
            siteTasksProvider((siteId: site.id, currentOnly: true)).overrideWith(
              (ref) async => const <CourseTaskWithCourse>[],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const Scaffold(
              body: HomeScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final titleText = tester.widget<Text>(find.text('SPADA UPNYK'));
      expect(titleText.style?.fontFamily, 'LemonMilk');
      expect(titleText.style?.fontWeight, FontWeight.w500);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SettingsScreen places Icon Aplikasi above Notifikasi and opens picker',
    (tester) async {
      final site = _demoSite();
      final vault = _MemVaultService();
      final channel = _FakeAppIconChannel();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(vault),
            appIconChannelProvider.overrideWithValue(channel),
            serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: SettingsScreen(site: site),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Notifikasi'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final iconFinder = find.text('Icon Aplikasi');
      final notifFinder = find.text('Notifikasi');
      expect(iconFinder, findsOneWidget);
      expect(notifFinder, findsOneWidget);
      expect(
        tester.getTopLeft(iconFinder).dy,
        lessThan(tester.getTopLeft(notifFinder).dy),
      );

      await tester.tap(iconFinder);
      await tester.pumpAndSettle();

      expect(find.byType(AppIconPickerScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('app_icon_selected_default')),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AppIconPickerScreen lays out 3 columns, persists choice across restarts, and fits 300dp',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final vault = _MemVaultService();
      final channel = _FakeAppIconChannel();

      Widget buildApp() => ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(vault),
              appIconChannelProvider.overrideWithValue(channel),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.2),
                ),
                child: child!,
              ),
              home: const AppIconPickerScreen(),
            ),
          );

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      // Default aktif pada awal.
      expect(find.byKey(const ValueKey('app_icon_selected_default')),
          findsOneWidget);

      // Verifikasi baris 1 berisi 3 ikon sejajar horizontal (Default, Gelap, Lebaran)
      // dan ikon ke-4 (Lebaran Gelap) turun ke baris 2 di bawahnya.
      final yDefault = tester.getTopLeft(find.text('Default')).dy;
      final yDark = tester.getTopLeft(find.text('Gelap')).dy;
      final yLebaran = tester.getTopLeft(find.text('Lebaran')).dy;
      final yLebaranDark = tester.getTopLeft(find.text('Lebaran Gelap')).dy;
      expect((yDefault - yDark).abs(), lessThan(2.0));
      expect((yDefault - yLebaran).abs(), lessThan(2.0));
      expect(yLebaranDark, greaterThan(yDefault + 40));

      // Pilih "Lebaran Gelap" -> persist ke channel & vault.
      await tester.tap(find.text('Lebaran Gelap'));
      await tester.pumpAndSettle();

      expect(channel.activeId, 'lebaran_dark');
      expect(channel.setCalls, ['lebaran_dark']);
      expect((await vault.readSecurityConfig()).appIconId, 'lebaran_dark');
      expect(find.byKey(const ValueKey('app_icon_selected_lebaran_dark')),
          findsOneWidget);

      // Simulasi buka ulang aplikasi dengan ProviderScope baru:
      // pilihan TIDAK boleh kembali ke default!
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('app_icon_selected_lebaran_dark')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('app_icon_selected_default')),
          findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TermsScreen di Setting S&K menampilkan logo SPADA secara dinamis mengikuti pilihan icon aplikasi',
    (tester) async {
      final vault = _MemVaultService(
        initial: const AppSecurityConfig(
          termsAccepted: true,
          termsAcceptedAt: 1700000000000,
          appIconId: 'default',
        ),
      );
      final channel = _FakeAppIconChannel();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureVaultProvider.overrideWithValue(vault),
            appIconChannelProvider.overrideWithValue(channel),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const TermsScreen(isOnboardingGate: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      String displayedAsset() {
        final img = tester.widget<Image>(
          find.byWidgetPredicate(
            (w) =>
                w is Image &&
                w.image is AssetImage &&
                (w.image as AssetImage)
                    .assetName
                    .startsWith('assets/images/app_icons/'),
          ),
        );
        return (img.image as AssetImage).assetName;
      }

      expect(
        displayedAsset(),
        'assets/images/app_icons/app_icon_default.png',
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(TermsScreen)),
      );
      await container.read(activeAppIconProvider.notifier).selectIcon('imlek_dark');
      await tester.pumpAndSettle();

      expect(
        displayedAsset(),
        'assets/images/app_icons/app_icon_imlek_dark.png',
      );

      await container.read(activeAppIconProvider.notifier).selectIcon('christmas');
      await tester.pumpAndSettle();

      expect(
        displayedAsset(),
        'assets/images/app_icons/app_icon_christmas.png',
      );
    },
  );
}
