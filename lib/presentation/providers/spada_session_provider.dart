import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/spada_preset.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../data/models/site_credentials.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/spada_user_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../../engine/background/http_form_reauth_runner.dart';
import '../../engine/background/keep_alive_worker.dart';
import '../../engine/moodle/moodle_mobile_ws_client.dart';
import '../../engine/moodle/spada_profile_service.dart';
import '../screens/browser_screen.dart';
import 'app_providers.dart';
import 'site_list_provider.dart';

/// Indeks tab aktif pada `FloatingDynamicIslandNavbar` (0=Home, 1=Presensi, 2=Layanan, 3=Profile/Login).
class SpadaTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) {
    if (index < 0 || index > 3 || state == index) return;
    state = index;
  }
}

final spadaTabProvider = NotifierProvider<SpadaTabNotifier, int>(
  SpadaTabNotifier.new,
);

/// Menyediakan profil tunggal SPADA UPNYK. Otomatis menginisialisasi preset SPADA
/// jika database masih kosong, sambil mempertahankan profil eksisting dari versi lama.
final spadaSiteProvider = FutureProvider<SiteProfile>((ref) async {
  final list = await ref.watch(siteListProvider.future);
  for (final s in list) {
    if (s.baseUrl.toLowerCase().contains('spada.upnyk.ac.id')) {
      return s;
    }
  }
  if (list.isNotEmpty) return list.first;

  final preset = SpadaPreset.createProfile(id: 'spada_upnyk');
  await ref.read(siteListProvider.notifier).add(preset);
  return preset;
});

/// Snapshot autentikasi dan identitas akun SPADA aktif untuk tab Profile/Login.
class SpadaAccountSnapshot {
  const SpadaAccountSnapshot({
    required this.site,
    required this.isLoggedIn,
    this.username,
    this.displayName,
    this.userid,
    this.avatarUrl,
    this.avatarPath,
    this.avatarBytes,
    this.lastKeepAliveAt,
    this.hasSavedCredentials = false,
    this.profileDetails,
  });

  final SiteProfile site;
  final bool isLoggedIn;
  final String? username;
  final String? displayName;
  final String? userid;
  final String? avatarUrl;
  final String? avatarPath;
  final Uint8List? avatarBytes;
  final int? lastKeepAliveAt;
  final bool hasSavedCredentials;
  final SpadaUserProfile? profileDetails;

  /// Label pendek yang tampil pada tombol paling kanan navbar (`Login` vs `Profile`).
  String get navLabel =>
      isLoggedIn ? AppStrings.current.navProfile : AppStrings.current.navLogin;

  /// Nama tampilan mahasiswa untuk halaman Profil (tanpa menampilkan NIM).
  String get profileDisplayName {
    final name = displayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    return AppStrings.current.studentDefaultName;
  }

  /// Nama tampilan lengkap untuk kartu identitas.
  String get primaryIdentity {
    if (displayName != null &&
        displayName!.trim().isNotEmpty &&
        username != null &&
        username!.trim().isNotEmpty) {
      return displayName!.trim();
    }
    if (username != null && username!.trim().isNotEmpty) {
      return username!.trim();
    }
    if (displayName != null && displayName!.trim().isNotEmpty) {
      return displayName!.trim();
    }
    if (userid != null && userid!.isNotEmpty) {
      return AppStrings.current.userNumberLabel(userid!);
    }
    return AppStrings.current.spadaAccountDefault;
  }
}

final spadaAccountProvider =
    FutureProvider.autoDispose<SpadaAccountSnapshot>((ref) async {
  final site = await ref.watch(spadaSiteProvider.future);
  final repo = ref.watch(siteRepositoryProvider);

  SiteCredentials? creds;
  Map<String, dynamic>? meta;
  bool hasCookie = false;
  try {
    creds = await repo.readCredentials(site.id);
    meta = await repo.readSessionMeta(site.id);
    final cookieSet = await repo.readCookies(site.id);
    hasCookie = cookieSet != null && cookieSet.cookies.isNotEmpty;
  } catch (_) {}

  final metaUsername = meta?['username']?.toString().trim();
  final metaDisplayName = meta?['displayName']?.toString().trim();
  final metaUserid = meta?['userid']?.toString().trim();
  final metaAvatarUrl = meta?['avatarUrl']?.toString().trim();
  final rawAvatarPath = meta?['avatarPath']?.toString().trim();
  String? validAvatarPath;
  Uint8List? validAvatarBytes;
  if (rawAvatarPath != null && rawAvatarPath.isNotEmpty) {
    try {
      final f = File(rawAvatarPath);
      if (f.existsSync() && f.lengthSync() > 100) {
        validAvatarPath = rawAvatarPath;
        validAvatarBytes = await f.readAsBytes();
      }
    } catch (_) {}
  }
  final hasWsToken = (meta?['wsToken']?.toString().trim() ?? '').isNotEmpty;
  final lastKeepAlive = (meta?['lastKeepAliveAt'] as num?)?.toInt() ??
      (meta?['updatedAt'] as num?)?.toInt();

  final hasCreds = creds != null &&
      creds.username.trim().isNotEmpty &&
      creds.password.isNotEmpty;

  final isLoggedIn = site.authStatus == AuthStatus.active ||
      (site.authStatus == AuthStatus.unknown &&
          (hasWsToken || (hasCookie && metaUserid != null && metaUserid.isNotEmpty)));

  // Bersihkan status manualActionRequired palsu jika belum ada sesi/kredensial tersimpan.
  var effectiveSite = site;
  if (!hasCreds &&
      !hasCookie &&
      !hasWsToken &&
      site.authStatus == AuthStatus.manualActionRequired) {
    effectiveSite = site.copyWith(authStatus: AuthStatus.unknown);
    try {
      await repo.updateAuthStatus(site.id, AuthStatus.unknown);
    } catch (_) {}
  }

  final effectiveUsername = (metaUsername != null && metaUsername.isNotEmpty)
      ? metaUsername
      : (hasCreds ? creds.username.trim() : null);

  SpadaUserProfile? profileDetails;
  final rawDetails = meta?['profileDetails'];
  if (rawDetails is Map) {
    try {
      profileDetails =
          SpadaUserProfile.fromMap(rawDetails.cast<String, dynamic>());
    } catch (_) {}
  }

  return SpadaAccountSnapshot(
    site: effectiveSite,
    isLoggedIn: isLoggedIn,
    username: effectiveUsername,
    displayName: (metaDisplayName != null && metaDisplayName.isNotEmpty)
        ? metaDisplayName
        : null,
    userid: (metaUserid != null && metaUserid.isNotEmpty) ? metaUserid : null,
    avatarUrl:
        (metaAvatarUrl != null && metaAvatarUrl.isNotEmpty) ? metaAvatarUrl : null,
    avatarPath: validAvatarPath,
    avatarBytes: validAvatarBytes,
    lastKeepAliveAt: lastKeepAlive,
    hasSavedCredentials: hasCreds,
    profileDetails: profileDetails,
  );
});

/// Layanan pengambil data diri SPADA dan penyegar sesi (anti-logout) untuk
/// pull-to-refresh di halaman Profil & Data Diri.
final spadaProfileServiceProvider = Provider<SpadaProfileService>((ref) {
  final dio = TlsTrustHelper.createConfiguredDio();
  ref.onDispose(() => dio.close(force: true));
  final sites = ref.watch(siteRepositoryProvider);
  final logs = ref.watch(sessionLogRepositoryProvider);
  return SpadaProfileService(
    sites: sites,
    keepAlive: KeepAliveWorker(
      sites,
      dio: dio,
      logs: logs,
      freshClientPerPing: true,
    ),
    reauthRunner: HttpFormReauthRunner(
      sites: sites,
      circuitBreaker: BrowserScreen.sharedBreaker,
      dio: dio,
      logs: logs,
      freshClientPerAttempt: true,
    ),
    wsClient: MoodleMobileWsClient(sites: sites, sessionLogs: logs, dio: dio),
    dio: dio,
  );
});

/// Seluruh sesi presensi SPADA mengikuti pengaturan semester aktif/semua.
final siteAttendanceSessionsProvider = FutureProvider.autoDispose
    .family<List<AttendanceSessionWithCourse>, String>((ref, siteId) async {
  final showAllSemesters = await ref
      .watch(appSecurityConfigProvider.selectAsync((c) => c.showAllSemesters))
      .catchError((_) => false);
  return ref
      .watch(academicRepositoryProvider)
      .getAttendanceSessionsForSite(
        siteId,
        currentSemesterOnly: !showAllSemesters,
      );
});

/// Helper ringkas pemformat status autentikasi ke bahasa alami bebas jargon teknis.
String describeAuthStatus(AuthStatus status, [AppStrings? l10n]) {
  final s = l10n ?? AppStrings.current;
  return switch (status) {
    AuthStatus.active => s.navSessionActive,
    AuthStatus.expired => s.navSessionExpired,
    AuthStatus.reauthInProgress => s.navSessionRecovering,
    AuthStatus.manualActionRequired => s.navSessionManual,
    AuthStatus.unknown => s.navSessionLoggedOut,
  };
}
