import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/biometric_gate.dart';
import 'package:webvault/core/security/screen_security_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/screens/credentials_screen.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/floating_dynamic_island_navbar.dart';
import 'package:webvault/presentation/widgets/soft_components.dart';

class _MemSiteRepo extends SiteRepository {
  _MemSiteRepo() : super(AppDatabase(), SecureVaultService());

  final List<SiteCredentials> _items = <SiteCredentials>[];
  String? _defaultUser;
  Map<String, dynamic>? _meta;

  @override
  Future<SavedCredentialsBook> readCredentialsBook(String siteId) async =>
      SavedCredentialsBook(
        items: List<SiteCredentials>.unmodifiable(_items),
        defaultUsername: _defaultUser,
      );

  @override
  Future<SavedCredentialsBook> upsertCredentialAccount(
    String siteId,
    SiteCredentials creds, {
    bool makeDefault = false,
  }) async {
    final idx = _items.indexWhere((c) => c.username == creds.username);
    if (idx >= 0) {
      _items[idx] = creds;
    } else {
      _items.add(creds);
    }
    if (makeDefault || _defaultUser == null) {
      _defaultUser = creds.username;
    }
    return readCredentialsBook(siteId);
  }

  @override
  Future<SavedCredentialsBook> setDefaultCredential(
    String siteId,
    String username,
  ) async {
    if (_items.any((c) => c.username == username)) {
      _defaultUser = username;
    }
    return readCredentialsBook(siteId);
  }

  @override
  Future<SavedCredentialsBook> removeCredentialAccount(
    String siteId,
    String username,
  ) async {
    _items.removeWhere((c) => c.username == username);
    if (_items.isEmpty) {
      _defaultUser = null;
    } else if (_defaultUser == username) {
      _defaultUser = _items.first.username;
    }
    return readCredentialsBook(siteId);
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async => _meta;

  @override
  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> m) async {
    _meta = m;
  }
}

class _NoopVault implements SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopScreenSecurity implements ScreenSecurityChannel {
  @override
  Future<bool> enable() async => true;

  @override
  Future<bool> disable() async => true;

  @override
  Future<bool> restore({required bool globalFlagSecure}) async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopSiteListNotifier extends SiteListNotifier {
  _NoopSiteListNotifier(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[_site];

  @override
  Future<void> refresh() async {}
}

class _NoopServiceStatusNotifier extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState();

  @override
  Future<void> reloadSitesIfRunning() async {}
}

class _FakeBiometricGate extends BiometricGate {
  _FakeBiometricGate({
    this.nextResult = BiometricResult.success,
    this.pendingCompleter,
  });

  BiometricResult nextResult;
  Completer<BiometricResult>? pendingCompleter;
  int calls = 0;
  final List<String> reasons = <String>[];

  @override
  Future<bool> isAvailable() async => nextResult != BiometricResult.unavailable;

  @override
  Future<BiometricResult> authenticate({
    String reason = 'Verifikasi identitas untuk membuka WebVault',
  }) async {
    calls++;
    reasons.add(reason);
    if (pendingCompleter != null) {
      return pendingCompleter!.future;
    }
    return nextResult;
  }
}

void main() {
  final site = SpadaPreset.createProfile(id: 'spada-cred-screen');

  testWidgets(
    'CredentialsScreen tampil tanpa navbar, mendukung tombol putus-putus, pop-up tanpa 2FA, dan pilih default',
    (tester) async {
      final repo = _MemSiteRepo();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            screenSecurityChannelProvider
                .overrideWithValue(_NoopScreenSecurity()),
            siteListProvider.overrideWith(() => _NoopSiteListNotifier(site)),
            serviceStatusProvider.overrideWith(_NoopServiceStatusNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CredentialsScreen(site: site),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tanpa bottom navbar, menampilkan kartu tombol garis putus-putus.
      expect(find.byType(FloatingDynamicIslandNavbar), findsNothing);
      expect(find.text('Kredensial'), findsOneWidget);
      expect(find.text('Klik untuk tambah'), findsOneWidget);

      // Klik tombol tambah -> pop-up hanya NIM & Password (tidak ada 2FA).
      await tester.tap(find.text('Klik untuk tambah'));
      await tester.pumpAndSettle();

      expect(find.text('Tambah Kredensial'), findsOneWidget);
      expect(find.text('NIM'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.textContaining('2FA'), findsNothing);
      expect(find.textContaining('TOTP'), findsNothing);

      await tester.enterText(find.byType(TextFormField).at(0), '123220010');
      await tester.enterText(find.byType(TextFormField).at(1), 'sandi-satu');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();

      expect(find.text('Tidak diketahui'), findsOneWidget);
      expect(find.text('123220010'), findsOneWidget);
      expect(find.text('Default'), findsOneWidget);
      expect(find.byType(StatusPill), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.check,
        ),
        findsNothing,
      );
      final defaultTextWidget = tester.widget<Text>(find.text('Default'));
      expect(defaultTextWidget.style?.color, Colors.white);

      // Tambah kredensial kedua & pilih sebagai akun default.
      await tester.tap(find.text('Klik untuk tambah'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), '123220020');
      await tester.enterText(find.byType(TextFormField).at(1), 'sandi-dua');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();

      expect(find.text('Tidak diketahui'), findsNWidgets(2));
      expect(find.text('123220010'), findsOneWidget);
      expect(find.text('123220020'), findsOneWidget);
      // Pita atas 'Default' masih di kartu pertama sebelum kartu kedua dipilih.
      expect(
        tester.getCenter(find.text('Default')).dy,
        lessThan(tester.getTopLeft(find.text('123220010')).dy),
      );

      // Simulasikan sesi aktif saat ini milik 123220010; mengubah Default di
      // Kredensial tidak boleh menimpa pemilik sesi aktif di sessionMeta.
      await repo.saveSessionMeta(site.id, <String, dynamic>{
        'username': '123220010',
        'displayName': 'SULTANNANG NANDITO SETIYAWAN',
      });

      await tester.tap(find.text('123220020'));
      await tester.pumpAndSettle();

      final book = await repo.readCredentialsBook(site.id);
      expect(book.defaultUsername, '123220020');
      final metaAfterDefaultChange = await repo.readSessionMeta(site.id);
      expect(metaAfterDefaultChange?['username'], '123220010');
      expect(find.text('Default'), findsOneWidget);
      expect(
        tester.getCenter(find.text('Default')).dy,
        greaterThan(tester.getBottomLeft(find.text('123220010')).dy),
      );
      expect(
        tester.getCenter(find.text('Default')).dy,
        lessThan(tester.getTopLeft(find.text('123220020')).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'kartu default aman pada layar sempit 300dp tanpa overflow nama panjang',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _MemSiteRepo();
      final now = DateTime(2026, 12, 14).millisecondsSinceEpoch;
      await repo.upsertCredentialAccount(
        site.id,
        SiteCredentials(
          username: '124240083',
          password: 'secret',
          displayName: 'SULTANNANG NANDITO SETIYAWAN',
          updatedAt: now,
        ),
        makeDefault: true,
      );
      await repo.upsertCredentialAccount(
        site.id,
        SiteCredentials(
          username: 'vvb',
          password: 'secret2',
          updatedAt: now,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            screenSecurityChannelProvider
                .overrideWithValue(_NoopScreenSecurity()),
            siteListProvider.overrideWith(() => _NoopSiteListNotifier(site)),
            serviceStatusProvider.overrideWith(_NoopServiceStatusNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CredentialsScreen(site: site),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('SULTANNANG NANDITO SETIYAWAN'), findsOneWidget);
      expect(find.text('124240083'), findsOneWidget);
      expect(find.text('Tidak diketahui'), findsOneWidget);
      expect(find.text('vvb'), findsOneWidget);
      expect(find.text('Default'), findsOneWidget);
      expect(
        tester.getBottomRight(find.text('Default')).dy,
        lessThanOrEqualTo(
          tester.getTopLeft(find.text('SULTANNANG NANDITO SETIYAWAN')).dy,
        ),
      );
      // Teks 'Default' rata kiri sejajar tepat dengan nama mahasiswa di bawahnya.
      expect(
        (tester.getTopLeft(find.text('Default')).dx -
                tester
                    .getTopLeft(find.text('SULTANNANG NANDITO SETIYAWAN'))
                    .dx)
            .abs(),
        lessThanOrEqualTo(1.0),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'long-press kartu menampilkan sorotan blur ala WhatsApp iOS + tombol Edit fly, tap luar tutup, tap Edit buka pop-up silang kiri atas & Save',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _MemSiteRepo();
      final gate = _FakeBiometricGate(nextResult: BiometricResult.success);
      final now = DateTime(2026, 12, 14).millisecondsSinceEpoch;
      await repo.upsertCredentialAccount(
        site.id,
        SiteCredentials(
          username: '124240083',
          password: 'password-lama',
          displayName: 'SULTANNANG NANDITO SETIYAWAN',
          updatedAt: now,
        ),
        makeDefault: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            biometricGateProvider.overrideWithValue(gate),
            screenSecurityChannelProvider
                .overrideWithValue(_NoopScreenSecurity()),
            siteListProvider.overrideWith(() => _NoopSiteListNotifier(site)),
            serviceStatusProvider.overrideWith(_NoopServiceStatusNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CredentialsScreen(site: site),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Long-press kartu 124240083 -> latar blur + kartu terhighlight + tombol Edit fly.
      await tester.longPress(find.text('124240083'));
      await tester.pumpAndSettle();

      final blurBackdrop =
          find.byKey(const ValueKey<String>('credential-blur-backdrop'));
      final highlightedCard =
          find.byKey(const ValueKey<String>('credential-highlighted-card'));
      final flyEditBtn =
          find.byKey(const ValueKey<String>('credential-fly-edit-button'));

      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(blurBackdrop, findsOneWidget);
      expect(highlightedCard, findsOneWidget);
      expect(flyEditBtn, findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
      expect(gate.calls, 0);

      // 2. Ketuk tepat di atas kartu yang disorot -> TIDAK menutup mode blur.
      await tester.tap(highlightedCard);
      await tester.pumpAndSettle();
      expect(highlightedCard, findsOneWidget);
      expect(flyEditBtn, findsOneWidget);

      // 3. Ketuk bebas di area blur luar (bawah layar) -> langsung kembali ke layar biasa.
      await tester.tapAt(const Offset(150, 580));
      await tester.pumpAndSettle();
      expect(blurBackdrop, findsNothing);
      expect(flyEditBtn, findsNothing);

      // 4. Long-press lagi -> ketuk tombol Edit fly -> wajib lewat BiometricGate ->
      //    tetap di mode blur, muncul pop-up sederhana dengan silang di KIRI ATAS & tombol Save.
      await tester.longPress(find.text('124240083'));
      await tester.pumpAndSettle();
      await tester.tap(flyEditBtn);
      await tester.pumpAndSettle();

      expect(gate.calls, 1);

      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('credential-edit-popup')),
        findsOneWidget,
      );
      final closeBtn =
          find.byKey(const ValueKey<String>('credential-edit-close'));
      final editTitle = find.text('Edit Kredensial');
      expect(closeBtn, findsOneWidget);
      expect(editTitle, findsOneWidget);
      // Ikon silang berada di kiri atas (sebelah kiri judul).
      expect(
        tester.getTopLeft(closeBtn).dx,
        lessThan(tester.getTopLeft(editTitle).dx),
      );
      expect(find.text('Simpan'), findsOneWidget);

      // 5. Ubah password lalu tekan Simpan -> tersimpan & menutup overlay blur.
      await tester.enterText(find.byType(TextFormField).at(1), 'password-baru-99');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();

      expect(blurBackdrop, findsNothing);
      final updatedBook = await repo.readCredentialsBook(site.id);
      expect(updatedBook.defaultUsername, '124240083');
      final saved = updatedBook.items.firstWhere((c) => c.username == '124240083');
      expect(saved.password, 'password-baru-99');
      expect(saved.displayName, 'SULTANNANG NANDITO SETIYAWAN');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'edit akun B saat default di A mendukung ikon mata lihat sandi dan tidak membocorkan perubahan atau default ke akun A',
    (tester) async {
      final repo = _MemSiteRepo();
      final gate = _FakeBiometricGate(nextResult: BiometricResult.success);
      final now = DateTime(2026, 12, 14).millisecondsSinceEpoch;
      await repo.upsertCredentialAccount(
        site.id,
        SiteCredentials(
          username: '124240083',
          password: 'sandi-akun-A',
          displayName: 'SULTANNANG NANDITO SETIYAWAN',
          updatedAt: now,
        ),
        makeDefault: true,
      );
      await repo.upsertCredentialAccount(
        site.id,
        SiteCredentials(
          username: '124240018',
          password: 'sandi-akun-B',
          displayName: 'MAHASISWA B',
          updatedAt: now,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            biometricGateProvider.overrideWithValue(gate),
            screenSecurityChannelProvider
                .overrideWithValue(_NoopScreenSecurity()),
            siteListProvider.overrideWith(() => _NoopSiteListNotifier(site)),
            serviceStatusProvider.overrideWith(_NoopServiceStatusNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CredentialsScreen(site: site),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Long-press akun B (124240018) sementara Default masih di akun A (124240083).
      await tester.longPress(find.text('124240018'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('credential-fly-edit-button')),
      );
      await tester.pumpAndSettle();
      expect(gate.calls, 1);

      // Awalnya sandi B tersembunyi (obscureText = true), ketuk ikon mata untuk lihat.
      final editableFinder = find.descendant(
        of: find.byType(TextFormField).at(1),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(editableFinder).obscureText, isTrue);

      await tester.tap(find.byTooltip('Lihat password'));
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(editableFinder).obscureText, isFalse);
      expect(find.byTooltip('Sembunyikan password'), findsOneWidget);

      // Ubah sandi akun B lalu tekan Simpan.
      await tester.enterText(find.byType(TextFormField).at(1), 'sandi-B-baru');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();

      // Pastikan Default tetap di A, sandi & nama A utuh, dan hanya sandi B yang berubah.
      final book = await repo.readCredentialsBook(site.id);
      expect(book.defaultUsername, '124240083');
      final akunA = book.items.firstWhere((c) => c.username == '124240083');
      final akunB = book.items.firstWhere((c) => c.username == '124240018');
      expect(akunA.password, 'sandi-akun-A');
      expect(akunA.displayName, 'SULTANNANG NANDITO SETIYAWAN');
      expect(akunB.password, 'sandi-B-baru');
      expect(akunB.displayName, 'MAHASISWA B');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'anti-bypass Edit fail-closed saat verifikasi gagal, dibatalkan, atau HP tanpa kunci layar (baik saat belum login maupun sudah login)',
    (tester) async {
      tester.view.physicalSize = const Size(300, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final authState in [AuthStatus.unknown, AuthStatus.active]) {
        final targetSite = site.copyWith(authStatus: authState);
        final repo = _MemSiteRepo();
        final gate = _FakeBiometricGate(nextResult: BiometricResult.failed);
        final now = DateTime(2026, 12, 14).millisecondsSinceEpoch;
        await repo.upsertCredentialAccount(
          targetSite.id,
          SiteCredentials(
            username: '124240083',
            password: 'rahasia-super-aman',
            displayName: 'SULTANNANG NANDITO SETIYAWAN',
            updatedAt: now,
          ),
          makeDefault: true,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              siteRepositoryProvider.overrideWithValue(repo),
              secureVaultProvider.overrideWithValue(_NoopVault()),
              biometricGateProvider.overrideWithValue(gate),
              screenSecurityChannelProvider
                  .overrideWithValue(_NoopScreenSecurity()),
              siteListProvider
                  .overrideWith(() => _NoopSiteListNotifier(targetSite)),
              serviceStatusProvider
                  .overrideWith(_NoopServiceStatusNotifier.new),
            ],
            child: MaterialApp(
              key: ValueKey<AuthStatus>(authState),
              theme: AppTheme.light(),
              home: CredentialsScreen(site: targetSite),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.longPress(find.text('124240083'));
        await tester.pumpAndSettle();
        // Sebelum auth sukses, sandi TIDAK boleh ada di widget tree.
        expect(find.text('rahasia-super-aman'), findsNothing);

        // 1. Verifikasi dibatalkan / gagal -> pop-up Edit TIDAK terbuka.
        await tester.tap(
          find.byKey(const ValueKey<String>('credential-fly-edit-button')),
        );
        await tester.pumpAndSettle();

        expect(gate.calls, 1);
        expect(
          find.byKey(const ValueKey<String>('credential-edit-popup')),
          findsNothing,
        );
        expect(find.text('rahasia-super-aman'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('credential-auth-notice')),
          findsOneWidget,
        );
        expect(
          find.text('Verifikasi dibatalkan atau gagal. Coba lagi.'),
          findsOneWidget,
        );

        // 2. Perangkat tanpa kunci layar -> tetap FAIL-CLOSED (tidak boleh bypass).
        gate.nextResult = BiometricResult.unavailable;
        await tester.tap(
          find.byKey(const ValueKey<String>('credential-fly-edit-button')),
        );
        await tester.pumpAndSettle();

        expect(gate.calls, 2);
        expect(
          find.byKey(const ValueKey<String>('credential-edit-popup')),
          findsNothing,
        );
        expect(find.text('rahasia-super-aman'), findsNothing);
        expect(
          find.text(
            'Aktifkan kunci layar (PIN, pola, sandi, atau sidik jari) di Pengaturan HP.',
          ),
          findsOneWidget,
        );

        // 3. Error hardware -> tetap FAIL-CLOSED.
        gate.nextResult = BiometricResult.error;
        await tester.tap(
          find.byKey(const ValueKey<String>('credential-fly-edit-button')),
        );
        await tester.pumpAndSettle();

        expect(gate.calls, 3);
        expect(
          find.byKey(const ValueKey<String>('credential-edit-popup')),
          findsNothing,
        );
        expect(find.text('rahasia-super-aman'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'anti-bypass: double-tap Edit saat verifikasi berjalan dikunci dan timpa NIM eksisting via tombol Tambah wajib verifikasi',
    (tester) async {
      final repo = _MemSiteRepo();
      final completer = Completer<BiometricResult>();
      final gate = _FakeBiometricGate(pendingCompleter: completer);
      final now = DateTime(2026, 12, 14).millisecondsSinceEpoch;
      await repo.upsertCredentialAccount(
        site.id,
        SiteCredentials(
          username: '124240083',
          password: 'sandi-asli-terkunci',
          displayName: 'SULTANNANG NANDITO SETIYAWAN',
          updatedAt: now,
        ),
        makeDefault: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            siteRepositoryProvider.overrideWithValue(repo),
            secureVaultProvider.overrideWithValue(_NoopVault()),
            biometricGateProvider.overrideWithValue(gate),
            screenSecurityChannelProvider
                .overrideWithValue(_NoopScreenSecurity()),
            siteListProvider.overrideWith(() => _NoopSiteListNotifier(site)),
            serviceStatusProvider.overrideWith(_NoopServiceStatusNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: CredentialsScreen(site: site),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Long-press & double-tap Edit saat verifikasi masih menunggu -> hanya 1 panggilan auth.
      await tester.longPress(find.text('124240083'));
      await tester.pumpAndSettle();
      final flyEditBtn =
          find.byKey(const ValueKey<String>('credential-fly-edit-button'));
      await tester.tap(flyEditBtn);
      await tester.pump();
      await tester.tap(flyEditBtn);
      await tester.pump();

      expect(gate.calls, 1);
      expect(
        find.byKey(const ValueKey<String>('credential-edit-popup')),
        findsNothing,
      );

      // Selesaikan dengan failed lalu tutup overlay blur.
      completer.complete(BiometricResult.failed);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('credential-edit-popup')),
        findsNothing,
      );
      await tester.tapAt(const Offset(150, 580));
      await tester.pumpAndSettle();

      // 2. Coba bypass dengan menimpa NIM 124240083 lewat tombol "Klik untuk tambah".
      gate.pendingCompleter = null;
      gate.nextResult = BiometricResult.failed;
      await tester.tap(find.text('Klik untuk tambah'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), '124240083');
      await tester.enterText(find.byType(TextFormField).at(1), 'sandi-palsu');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();

      // Harus memanggil verifikasi dan MENOLAK menimpa sandi asli.
      expect(gate.calls, 2);
      final bookAfterBlockedOverwrite = await repo.readCredentialsBook(site.id);
      expect(
        bookAfterBlockedOverwrite.items
            .where((c) => c.username == '124240083')
            .firstOrNull
            ?.password,
        'sandi-asli-terkunci',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
