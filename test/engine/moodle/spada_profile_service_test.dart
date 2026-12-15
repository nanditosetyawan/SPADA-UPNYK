import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/core/security/screen_security_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/models/spada_user_profile.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/background/http_form_reauth_runner.dart';
import 'package:webvault/engine/background/keep_alive_worker.dart';
import 'package:webvault/engine/moodle/spada_profile_service.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/profile_detail_screen.dart';
import 'package:webvault/presentation/screens/profile_screen.dart';
import 'package:webvault/presentation/widgets/floating_dynamic_island_navbar.dart';

class _MemSiteRepo extends SiteRepository {
  _MemSiteRepo(this.site, {this.creds, this.meta})
      : super(AppDatabase(), SecureVaultService());

  SiteProfile site;
  SiteCredentials? creds;
  SyncedCookieSet? cookies;
  Map<String, dynamic>? meta;

  @override
  Future<List<SiteProfile>> getAll() async => [site];

  @override
  Future<SiteProfile?> getById(String id) async => id == site.id ? site : null;

  @override
  Future<SiteCredentials?> readCredentials(String siteId) async => creds;

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async => cookies;

  @override
  Future<void> saveCookies(String siteId, SyncedCookieSet set) async {
    cookies = set;
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async => meta;

  @override
  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> m) async {
    meta = Map<String, dynamic>.of(m);
  }

  @override
  Future<void> updateAuthStatus(String id, AuthStatus status) async {
    site = site.copyWith(authStatus: status);
  }
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);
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

class _NoopVault extends SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig();
}

class _NoopScreenSecurity extends ScreenSecurityChannel {
  @override
  Future<bool> restore({required bool globalFlagSecure}) async => true;
}

class _StubServiceStatusNotifier extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState(
        isRunning: true,
        activeSiteCount: 1,
      );
}

class _StaticSiteListNotifier extends SiteListNotifier {
  _StaticSiteListNotifier(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => [_site];

  @override
  Future<void> refresh() async {
    state = AsyncData([_site]);
  }
}

class _FakeProfileService extends SpadaProfileService {
  _FakeProfileService({
    required this.profileToReturn,
    required SiteRepository sites,
  }) : super(
          sites: sites,
          keepAlive: KeepAliveWorker(sites),
          reauthRunner: HttpFormReauthRunner(
            sites: sites,
            circuitBreaker: CircuitBreaker(),
          ),
        );

  final SpadaUserProfile profileToReturn;
  int fetchCalls = 0;
  int refreshCalls = 0;

  @override
  Future<SpadaUserProfile?> fetchProfile(
    SiteProfile site, {
    bool allowReauth = true,
  }) async {
    fetchCalls++;
    return profileToReturn;
  }

  @override
  Future<ProfileRefreshOutcome> refreshSessionAndProfile(
    SiteProfile site, {
    bool waitForProfile = false,
  }) async {
    refreshCalls++;
    return ProfileRefreshOutcome(
      sessionActive: true,
      reauthenticated: false,
      profile: profileToReturn,
      message: 'Sesi aktif diperpanjang.',
    );
  }
}

class _SpySyncService implements SpadaSyncService {
  int calls = 0;
  bool? lastForceFullScan;
  bool? lastIncludePast;

  @override
  Future<SpadaSyncOutcome> syncSite(
    SiteProfile site, {
    bool forceFullScan = true,
    Duration fullScanMinAge = const Duration(hours: 6),
    bool includePastSemesters = false,
    void Function(SpadaSyncProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    calls++;
    lastForceFullScan = forceFullScan;
    lastIncludePast = includePastSemesters;
    onProgress?.call(
      SpadaSyncProgress(
        stage: SpadaSyncStage.scanningCourses,
        message: includePastSemesters
            ? 'Memindai semua materi...'
            : 'Memindai materi semester aktif...',
        detail: '1 dari 1 matkul · IMK',
        completedCourses: 1,
        totalCourses: 1,
      ),
    );
    return const SpadaSyncOutcome(ok: true, courseCount: 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('SpadaProfileService parser & anti-logout refresh', () {
    test('parseProfileViewHtml & parseProfileEditHtml mengekstrak alamat, tanggal lahir, & identitas', () {
      const viewHtml = '''
        <div class="page-header-headings"><h1>SULTANNANG NANDITO SETIYAWAN</h1></div>
        <section class="node_category">
          <h3>User details</h3>
          <dl>
            <dt>Email address</dt><dd><a href="mailto:124240083@student.upnyk.ac.id">124240083@student.upnyk.ac.id</a></dd>
            <dt>Country</dt><dd>Indonesia</dd>
            <dt>City/town</dt><dd>Yogyakarta</dd>
          </dl>
        </section>
        <section class="node_category">
          <h3>Login activity</h3>
          <dl>
            <dt>First access to site</dt><dd>Monday, 19 August 2024, 08:15 AM</dd>
          </dl>
        </section>
        <section class="node_category">
          <h3>Course details</h3>
          <dl><dt>Course profiles</dt><dd>Audit TI</dd></dl>
        </section>
      ''';

      const editHtml = '''
        <form>
          <input name="firstname" value="SULTANNANG NANDITO" />
          <input name="lastname" value="SETIYAWAN" />
          <input name="email" value="124240083@student.upnyk.ac.id" />
          <input name="idnumber" value="124240083" />
          <input name="institution" value="UPN Veteran Yogyakarta" />
          <input name="department" value="Sistem Informasi" />
          <input name="address" value="Jl. Ring Road Utara No. 104 Sleman" />
          <input name="phone1" value="081234567890" />
          <select name="country">
            <option value="ID" selected>Indonesia</option>
          </select>
          <div id="fitem_id_profile_field_tgllahir">
            <label for="id_profile_field_tgllahir_day">Tanggal Lahir</label>
            <input type="checkbox" name="profile_field_tgllahir[enabled]" checked />
            <select id="id_profile_field_tgllahir_day" name="profile_field_tgllahir[day]">
              <option value="14" selected>14</option>
            </select>
            <select name="profile_field_tgllahir[month]">
              <option value="5" selected>Mei</option>
            </select>
            <select name="profile_field_tgllahir[year]">
              <option value="2005" selected>2005</option>
            </select>
          </div>
        </form>
      ''';

      final view = SpadaProfileService.parseProfileViewHtml(viewHtml);
      final edit = SpadaProfileService.parseProfileEditHtml(editHtml);
      final merged = SpadaProfileService.mergeFields([...view.fields, ...edit.fields]);

      String? valueOf(String key) {
        for (final f in merged) {
          if (f.key == key) return f.value;
        }
        return null;
      }

      expect(view.fullName, 'SULTANNANG NANDITO SETIYAWAN');
      expect(valueOf('email'), '124240083@student.upnyk.ac.id');
      expect(valueOf('address'), 'Jl. Ring Road Utara No. 104 Sleman');
      expect(valueOf('city'), 'Yogyakarta');
      expect(valueOf('country'), 'Indonesia');
      expect(valueOf('phone1'), '081234567890');
      expect(valueOf('institution'), 'UPN Veteran Yogyakarta');
      expect(valueOf('department'), 'Sistem Informasi');
      expect(valueOf('birthdate'), '14 Mei 2005');
      expect(valueOf('firstaccess'), 'Monday, 19 August 2024, 08:15 AM');
      // Course details harus diabaikan.
      expect(merged.any((f) => f.value.contains('Audit TI')), isFalse);
    });

    test('refreshSessionAndProfile memulihkan sesi kedaluwarsa secara otomatis (anti-logout)', () async {
      final site = SpadaPreset.createProfile(id: 'spada-pull');
      final repo = _MemSiteRepo(
        site,
        creds: const SiteCredentials(
          username: '124240083',
          password: 'secret',
          updatedAt: 1000,
        ),
        meta: <String, dynamic>{'userid': '42'},
      );

      var loggedIn = false;
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((opts) async {
          final p = opts.uri.path;
          if (p == '/my/' && !loggedIn) {
            return ResponseBody.fromString(
              '',
              303,
              headers: {
                'location': ['https://spada.upnyk.ac.id/login/index.php'],
              },
            );
          }
          if (p == '/my/' && loggedIn) {
            return ResponseBody.fromString(
              '<html><script>M.cfg={"sesskey":"sk999","userid":42};</script>'
              '<a href="/login/logout.php?sesskey=sk999">Log out</a></html>',
              200,
            );
          }
          if (p == '/login/index.php' && opts.method == 'GET') {
            return ResponseBody.fromString(
              '<form id="login" action="https://spada.upnyk.ac.id/login/index.php" method="post">'
              '<input type="hidden" name="logintoken" value="tok123" />'
              '<input id="username" type="text" name="username" />'
              '<input id="password" type="password" name="password" /></form>',
              200,
              headers: {
                'set-cookie': ['MoodleSession=pre1; path=/'],
              },
            );
          }
          if (p == '/login/index.php' && opts.method == 'POST') {
            loggedIn = true;
            return ResponseBody.fromString(
              '',
              303,
              headers: {
                'location': ['https://spada.upnyk.ac.id/my/'],
                'set-cookie': ['MoodleSession=fresh999; path=/'],
              },
            );
          }
          if (p == '/user/profile.php') {
            return ResponseBody.fromString(
              '<div class="page-header-headings"><h1>SULTANNANG</h1></div>'
              '<section class="node_category"><h3>User details</h3>'
              '<dl><dt>City/town</dt><dd>Sleman</dd></dl></section>',
              200,
            );
          }
          if (p == '/user/edit.php' && !opts.uri.queryParameters.containsKey('ok')) {
            return ResponseBody.fromString(
              '',
              303,
              headers: {
                'location': ['https://spada.upnyk.ac.id/user/edit.php?id=42&course=1&ok=1'],
              },
            );
          }
          if (p == '/user/edit.php') {
            return ResponseBody.fromString(
              '<div id="fitem_id_address"><div class="form-control-static">Jl. Babarsari No. 2 Yogyakarta</div></div>',
              200,
            );
          }
          return ResponseBody.fromString('<html></html>', 200);
        });

      final service = SpadaProfileService(
        sites: repo,
        keepAlive: KeepAliveWorker(repo, dio: dio, clock: () => 50000),
        reauthRunner: HttpFormReauthRunner(
          sites: repo,
          circuitBreaker: CircuitBreaker(),
          dio: dio,
          clock: () => 50000,
        ),
        dio: dio,
        clock: () => 50000,
      );

      final outcome = await service.refreshSessionAndProfile(
        site,
        waitForProfile: true,
      );
      expect(outcome.sessionActive, isTrue);
      expect(outcome.reauthenticated, isTrue);
      expect(outcome.profile?.fullName, 'SULTANNANG');
      expect(
        outcome.profile?.fields.any(
          (f) => f.key == 'address' && f.value == 'Jl. Babarsari No. 2 Yogyakarta',
        ),
        isTrue,
      );
      expect(repo.meta?['lastKeepAliveAt'], 50000);
    });
  });

  testWidgets(
    'Ketuk card profil membuka Data Diri tanpa badge Sesi Aktif & pull-to-refresh memicu keep-alive',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final site = SpadaPreset.createProfile(id: 'spada-ui')
          .copyWith(authStatus: AuthStatus.active);
      final repo = _MemSiteRepo(site);
      const mockProfile = SpadaUserProfile(
        fullName: 'SULTANNANG NANDITO SETIYAWAN',
        username: '124240083',
        email: '124240083@student.upnyk.ac.id',
        fields: [
          SpadaProfileField(
            key: 'fullname',
            label: 'Nama Lengkap',
            value: 'SULTANNANG NANDITO SETIYAWAN',
            section: SpadaProfileSection.identity,
          ),
          SpadaProfileField(
            key: 'address',
            label: 'Alamat',
            value: 'Jl. Ring Road Utara No. 104 Condongcatur Sleman',
            section: SpadaProfileSection.contact,
          ),
          SpadaProfileField(
            key: 'birthdate',
            label: 'Tanggal Lahir',
            value: '14 Mei 2005',
            section: SpadaProfileSection.personal,
          ),
        ],
      );
      final fakeService = _FakeProfileService(
        profileToReturn: mockProfile,
        sites: repo,
      );
      final spySync = _SpySyncService();
      final snapshot = SpadaAccountSnapshot(
        site: site,
        isLoggedIn: true,
        username: '124240083',
        displayName: 'SULTANNANG NANDITO SETIYAWAN',
        lastKeepAliveAt: DateTime(2026, 12, 14, 1, 30).millisecondsSinceEpoch,
        hasSavedCredentials: true,
        profileDetails: mockProfile,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            screenSecurityChannelProvider
                .overrideWithValue(_NoopScreenSecurity()),
            siteListProvider.overrideWith(() => _StaticSiteListNotifier(site)),
            serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
            spadaAccountProvider.overrideWith((ref) async => snapshot),
            spadaProfileServiceProvider.overrideWithValue(fakeService),
            spadaSyncServiceProvider.overrideWithValue(spySync),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const Scaffold(body: ProfileScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Badge 'Sesi Aktif' dihapus dan digantikan NIM tepat di bawah nama.
      expect(find.text('Sesi Aktif'), findsNothing);
      expect(find.text('SULTANNANG NANDITO SETIYAWAN'), findsOneWidget);
      expect(find.text('124240083'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('124240083')).dy,
        greaterThan(tester.getBottomLeft(find.text('SULTANNANG NANDITO SETIYAWAN')).dy),
      );

      // Tarik ringan ke bawah (pull-to-refresh elastis) -> anti-logout + sync sesuai Akademik (Semester Ini).
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 130));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));
      expect(fakeService.refreshCalls, 1);
      expect(spySync.calls, 1);
      expect(spySync.lastForceFullScan, isTrue);
      expect(spySync.lastIncludePast, isFalse);
      expect(find.text('Lanjut'), findsOneWidget);
      await tester.tap(find.text('Lanjut'));
      await tester.pumpAndSettle();

      // Ketuk kartu profil -> masuk ke halaman Data Diri tanpa bottom navbar.
      await tester.tap(find.text('SULTANNANG NANDITO SETIYAWAN'));
      await tester.pumpAndSettle();

      expect(find.byType(ProfileDetailScreen), findsOneWidget);
      expect(find.byType(FloatingDynamicIslandNavbar), findsNothing);
      expect(find.text('Data Diri'), findsOneWidget);
      expect(find.text('Identitas'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('14 Mei 2005'),
        200,
        scrollable: find.descendant(
          of: find.byType(ProfileDetailScreen),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Kontak & Alamat'), findsOneWidget);
      expect(find.text('Data Pribadi'), findsOneWidget);
      expect(
        find.text('Jl. Ring Road Utara No. 104 Condongcatur Sleman'),
        findsOneWidget,
      );
      expect(find.text('14 Mei 2005'), findsOneWidget);
      expect(fakeService.fetchCalls, greaterThanOrEqualTo(1));
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'fetchProfile TIDAK menimpa cache Data Diri saat server SPADA timeout',
    () async {
      final site = SpadaPreset.createProfile(id: 'spada-timeout');
      final existingProfile = SpadaUserProfile(
        fullName: 'SULTANNANG NANDITO SETIYAWAN',
        username: '124240083',
        email: '124240083@student.upnyk.ac.id',
        fields: const <SpadaProfileField>[
          SpadaProfileField(
            key: 'fullname',
            label: 'Nama Lengkap',
            value: 'SULTANNANG NANDITO SETIYAWAN',
            section: SpadaProfileSection.identity,
          ),
          SpadaProfileField(
            key: 'email',
            label: 'Email',
            value: '124240083@student.upnyk.ac.id',
            section: SpadaProfileSection.contact,
          ),
          SpadaProfileField(
            key: 'city',
            label: 'Kota',
            value: 'Yogyakarta',
            section: SpadaProfileSection.contact,
          ),
          SpadaProfileField(
            key: 'firstaccess',
            label: 'Pertama Kali Masuk',
            value: 'Monday, 19 August 2024',
            section: SpadaProfileSection.activity,
          ),
        ],
      );
      final repo = _MemSiteRepo(
        site,
        meta: <String, dynamic>{
          'userid': '42',
          'username': '124240083',
          'displayName': 'SULTANNANG NANDITO SETIYAWAN',
          'profileDetails': existingProfile.toMap(),
        },
      );
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((opts) async {
          throw DioException(
            requestOptions: opts,
            type: DioExceptionType.receiveTimeout,
            message: 'The read operation timed out',
          );
        });

      final service = SpadaProfileService(
        sites: repo,
        keepAlive: KeepAliveWorker(repo, dio: dio),
        reauthRunner: HttpFormReauthRunner(
          sites: repo,
          circuitBreaker: CircuitBreaker(),
          dio: dio,
        ),
        dio: dio,
      );

      final result = await service.fetchProfile(site);
      expect(result, isNull);

      final cachedAfter = await service.readCachedProfile(site.id);
      expect(cachedAfter, isNotNull);
      expect(cachedAfter!.email, '124240083@student.upnyk.ac.id');
      expect(
        cachedAfter.fields.any((f) => f.key == 'city' && f.value == 'Yogyakarta'),
        isTrue,
      );
      expect(
        cachedAfter.fields.any((f) => f.key == 'firstaccess'),
        isTrue,
      );
    },
  );
}
