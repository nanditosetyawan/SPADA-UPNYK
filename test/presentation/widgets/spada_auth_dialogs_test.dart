import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/power_telemetry.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/power_telemetry_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/http_form_reauth_runner.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/spada_auth_dialogs.dart';

class _MemSiteRepo extends SiteRepository {
  _MemSiteRepo(this._site, this._items, {this.defaultUser})
      : super(AppDatabase(), SecureVaultService());

  final SiteProfile _site;
  final List<SiteCredentials> _items;
  String? defaultUser;
  Map<String, dynamic>? meta;
  bool cookiesCleared = false;

  @override
  Future<SiteProfile?> getById(String id) async =>
      id == _site.id ? _site : null;

  @override
  Future<List<SiteProfile>> getAll() async => <SiteProfile>[_site];

  @override
  Future<SavedCredentialsBook> readCredentialsBook(String siteId) async =>
      SavedCredentialsBook(
        items: List<SiteCredentials>.unmodifiable(_items),
        defaultUsername: defaultUser,
      );

  @override
  Future<SavedCredentialsBook> setDefaultCredential(
    String siteId,
    String username,
  ) async {
    defaultUser = username;
    return readCredentialsBook(siteId);
  }

  @override
  Future<void> attachDisplayNameToCredential(
    String siteId,
    String username,
    String displayName,
  ) async {
    final idx = _items.indexWhere((c) => c.username == username);
    if (idx >= 0) {
      _items[idx] = _items[idx].copyWith(displayName: displayName);
    }
  }

  @override
  Future<void> clearCookies(String siteId) async {
    cookiesCleared = true;
  }

  @override
  Future<void> clearSessionMeta(String siteId) async {
    meta = null;
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async => meta;

  @override
  Future<void> saveSessionMeta(
    String siteId,
    Map<String, dynamic> data,
  ) async {
    meta = data;
  }
}

class _FakeReauthRunner extends HttpFormReauthRunner {
  _FakeReauthRunner({
    required super.sites,
    required this.onReauth,
  }) : super(circuitBreaker: CircuitBreaker());

  final Future<HttpFormReauthResult> Function(SiteProfile site) onReauth;

  @override
  Future<HttpFormReauthResult> reauthenticate(
    SiteProfile site, {
    CancelToken? cancelToken,
  }) =>
      onReauth(site);
}

class _FakeSyncService implements SpadaSyncService {
  @override
  Future<SpadaSyncOutcome> syncSite(
    SiteProfile site, {
    bool forceFullScan = true,
    Duration fullScanMinAge = const Duration(minutes: 60),
    bool includePastSemesters = false,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async =>
      const SpadaSyncOutcome(
        ok: true,
        courseCount: 11,
        newMaterialCount: 0,
        newTaskCount: 0,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubServiceStatus extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState();

  @override
  Future<void> refresh() async {}
}

class _StubSiteList extends SiteListNotifier {
  _StubSiteList(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[_site];

  @override
  Future<void> refresh() async {}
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

void main() {
  final site = SpadaPreset.createProfile(id: 'spada-auth-test');

  testWidgets(
    'pop-up SPADA Belum Aktif -> Login -> Ant Design dropdown (tanpa password) -> Lanjut auto-login + sync',
    (tester) async {
      final repo = _MemSiteRepo(
        site,
        <SiteCredentials>[
          const SiteCredentials(
            username: '123220045',
            password: 'super-secret-password',
            displayName: 'Dito Mahasiswa',
            updatedAt: 1,
          ),
          const SiteCredentials(
            username: '123220099',
            password: 'another-secret-password',
            displayName: 'Akun Kedua',
            updatedAt: 2,
          ),
        ],
        defaultUser: '123220045',
      );
      var reauthedUserDuringCall = '';

      final runner = _FakeReauthRunner(
        sites: repo,
        onReauth: (s) async {
          reauthedUserDuringCall = repo.defaultUser ?? '';
          // Isi sessionMeta supaya _syncAfterHttpAutoLogin tidak panggil jaringan.
          await repo.saveSessionMeta(s.id, <String, dynamic>{
            'displayName': 'Akun Kedua',
            'avatarUrl': 'https://spada.upnyk.ac.id/avatar.png',
          });
          return const HttpFormReauthResult(
            status: HttpFormReauthStatus.success,
            message: 'OK',
          );
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            spadaAutoLoginRunnerProvider.overrideWithValue(runner),
            spadaSyncServiceProvider.overrideWithValue(_FakeSyncService()),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            powerTelemetryRepositoryProvider.overrideWithValue(_NoopPowerRepo()),
            serviceStatusProvider.overrideWith(_StubServiceStatus.new),
            siteListProvider.overrideWith(() => _StubSiteList(site)),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => Center(
                  child: ElevatedButton(
                    onPressed: () => showSpadaLoginRequiredDialog(
                      context: context,
                      ref: ref,
                      site: site,
                    ),
                    child: const Text('Buka Gerbang'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Gerbang'));
      await tester.pumpAndSettle();

      // Verifikasi desain pop-up belum login.
      expect(find.text('SPADA Belum Aktif'), findsOneWidget);
      expect(find.text('Silakan login terlebih dahulu'), findsOneWidget);
      expect(find.text('Tutup'), findsNothing);
      expect(find.byType(MinimalDialogCloseButton), findsOneWidget);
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

      // Klik Login -> muncul dropdown Ant Design berisi nama + NIM tanpa password.
      await tester.tap(find.text('Login'));
      await tester.pumpAndSettle();

      expect(find.text('Masuk Akun SPADA'), findsOneWidget);
      expect(find.text('Dito Mahasiswa'), findsOneWidget);
      expect(find.text('123220045'), findsOneWidget);
      expect(find.text('super-secret-password'), findsNothing);
      expect(find.text('another-secret-password'), findsNothing);

      // Buka dropdown & pilih akun kedua.
      await tester.tap(find.text('123220045'));
      await tester.pumpAndSettle();

      expect(find.text('Akun Kedua'), findsOneWidget);
      expect(find.text('123220099'), findsOneWidget);
      await tester.tap(find.text('Akun Kedua'));
      await tester.pumpAndSettle();

      // Klik Lanjut -> setDefaultCredential(123220099) -> reauth -> auto-sync.
      await tester.tap(find.text('Lanjut'));
      await tester.pumpAndSettle();

      expect(repo.defaultUser, '123220099');
      expect(reauthedUserDuringCall, '123220099');
      expect(
        find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.checkCircle,
        ),
        findsOneWidget,
      );
      expect(find.text('11'), findsOneWidget);
      expect(find.text('Mata Kuliah'), findsOneWidget);
      expect(find.text('Materi Baru'), findsOneWidget);
      expect(find.text('Tugas Baru'), findsOneWidget);
      expect(find.text('Lanjut'), findsOneWidget);
      expect(find.text('Data SPADA Terbaru'), findsNothing);
      expect(find.text('Selesai'), findsNothing);
      await tester.tap(find.text('Lanjut'));
      await tester.pumpAndSettle();
      expect(find.text('Mata Kuliah'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'spadaAutoLoginRunnerProvider tidak ter-autoDispose saat dipanggil via ref.read lintas jeda async',
    (tester) async {
      final repo = _MemSiteRepo(site, const <SiteCredentials>[]);
      final container = ProviderContainer(
        overrides: [
          siteRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      final firstRead = container.read(spadaAutoLoginRunnerProvider);
      await tester.pump(const Duration(milliseconds: 50));
      final secondRead = container.read(spadaAutoLoginRunnerProvider);

      expect(identical(firstRead, secondRead), isTrue);
    },
  );

  testWidgets(
    'akun baru tanpa displayName tampil Unknown di dropdown dan saat login jadi Default + update nama hanya untuk NIM tsb',
    (tester) async {
      final repo = _MemSiteRepo(
        site,
        <SiteCredentials>[
          const SiteCredentials(
            username: '124240083',
            password: 'pw1',
            displayName: 'SULTANNANG NANDITO SETIYAWAN',
            updatedAt: 1,
          ),
          const SiteCredentials(
            username: '124240018',
            password: 'pw2',
            updatedAt: 2,
          ),
        ],
        defaultUser: '124240083',
      )..meta = <String, dynamic>{
          'username': '124240083',
          'displayName': 'SULTANNANG NANDITO SETIYAWAN',
          'wsToken': 'old_token_83',
          'wsTokenUsername': '124240083',
        };

      final runner = _FakeReauthRunner(
        sites: repo,
        onReauth: (s) async {
          // Saat berpindah akun dari 124240083 -> 124240018, metadata & cookie
          // akun lama wajib sudah dibersihkan sebelum reauth.
          expect(repo.cookiesCleared, isTrue);
          expect(repo.meta?['displayName'], isNull);
          expect(repo.meta?['wsToken'], isNull);
          await repo.saveSessionMeta(s.id, <String, dynamic>{
            'username': '124240018',
            'displayName': 'MAHASISWA DUA',
            'avatarUrl': 'https://spada.upnyk.ac.id/avatar18.png',
          });
          return const HttpFormReauthResult(
            status: HttpFormReauthStatus.success,
            message: 'OK',
          );
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            spadaAutoLoginRunnerProvider.overrideWithValue(runner),
            spadaSyncServiceProvider.overrideWithValue(_FakeSyncService()),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            powerTelemetryRepositoryProvider.overrideWithValue(_NoopPowerRepo()),
            serviceStatusProvider.overrideWith(_StubServiceStatus.new),
            siteListProvider.overrideWith(() => _StubSiteList(site)),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => Center(
                  child: ElevatedButton(
                    onPressed: () => startSpadaLoginFlow(
                      context: context,
                      ref: ref,
                      site: site,
                    ),
                    child: const Text('Masuk'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Masuk'));
      await tester.pumpAndSettle();

      // Buka dropdown -> akun 124240018 wajib tampil "Tidak diketahui" sebelum login.
      await tester.tap(find.text('124240083'));
      await tester.pumpAndSettle();
      expect(find.text('Tidak diketahui'), findsOneWidget);
      expect(find.text('124240018'), findsOneWidget);

      await tester.tap(find.text('124240018'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lanjut'));
      await tester.pumpAndSettle();

      // Setelah login sukses sebagai 124240018:
      // 1) 124240018 otomatis menjadi Default.
      // 2) Nama 124240018 berubah jadi nama asli, nama 124240083 tidak berubah.
      expect(repo.defaultUser, '124240018');
      final book = await repo.readCredentialsBook(site.id);
      expect(
        book.items.firstWhere((c) => c.username == '124240083').displayName,
        'SULTANNANG NANDITO SETIYAWAN',
      );
      expect(
        book.items.firstWhere((c) => c.username == '124240018').displayName,
        'MAHASISWA DUA',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
