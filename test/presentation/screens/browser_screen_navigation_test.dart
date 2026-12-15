import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/notification_rule_repository.dart';
import 'package:webvault/data/repositories/session_log_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/webview/cookie_sync_manager.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/browser_session_provider.dart';
import 'package:webvault/presentation/screens/browser_screen.dart';

class _StubSiteRepository implements SiteRepository {
  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async => null;

  @override
  Future<SiteCredentials?> readCredentials(String siteId) async => null;

  @override
  Future<List<SiteProfile>> getAll() async => const <SiteProfile>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubCookieSyncManager implements CookieSyncManager {
  @override
  Future<CookieSyncResult> restoreToWebView(SiteProfile site) async =>
      CookieSyncResult.upToDate;

  @override
  Future<CookieSyncResult> syncFromWebView(
    SiteProfile site, {
    InAppWebViewController? controller,
  }) async =>
      CookieSyncResult.upToDate;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubNotifLogRepo implements NotificationLogRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubNotifRuleRepo implements NotificationRuleRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubSessionLogRepo implements SessionLogRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final site = SpadaPreset.createProfile(id: 'spada-browser-test');

  Widget buildApp(Widget home) {
    return ProviderScope(
      overrides: [
        siteRepositoryProvider.overrideWithValue(_StubSiteRepository()),
        cookieSyncManagerProvider.overrideWithValue(_StubCookieSyncManager()),
        notificationLogRepositoryProvider.overrideWithValue(_StubNotifLogRepo()),
        notificationRuleRepositoryProvider
            .overrideWithValue(_StubNotifRuleRepo()),
        sessionLogRepositoryProvider.overrideWithValue(_StubSessionLogRepo()),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: home,
      ),
    );
  }

  testWidgets(
    'tombol back kiri atas langsung keluar mode website menuju APK tanpa loop halaman web',
    (tester) async {
      await tester.pumpWidget(
        buildApp(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<bool>(
                        builder: (_) => BrowserScreen(
                          site: site,
                          breaker: CircuitBreaker(),
                          webContentBuilder: (_) => const Center(
                            child: Text('Konten Web SPADA Simulasi'),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Buka Mode Website'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Mode Website'));
      await tester.pumpAndSettle();
      expect(find.text('Konten Web SPADA Simulasi'), findsOneWidget);

      await tester.tap(find.byTooltip('Kembali ke aplikasi'));
      await tester.pumpAndSettle();

      expect(find.text('Konten Web SPADA Simulasi'), findsNothing);
      expect(find.text('Buka Mode Website'), findsOneWidget);
    },
  );

  testWidgets(
    'gestur back sistem Android (PopScope) juga langsung keluar ke APK',
    (tester) async {
      await tester.pumpWidget(
        buildApp(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<bool>(
                        builder: (_) => BrowserScreen(
                          site: site,
                          breaker: CircuitBreaker(),
                          webContentBuilder: (_) => const Center(
                            child: Text('Halaman Pasca Login Web'),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Buka Mode Website'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Mode Website'));
      await tester.pumpAndSettle();
      expect(find.text('Halaman Pasca Login Web'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('Halaman Pasca Login Web'), findsNothing);
      expect(find.text('Buka Mode Website'), findsOneWidget);
    },
  );
}
