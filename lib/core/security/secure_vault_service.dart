import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../constants/app_constants.dart';
import '../constants/notification_channels.dart';
import '../l10n/app_strings.dart';
import '../utils/app_icon_channel.dart';

/// Profil konsumsi baterai Watchdog latar belakang.
enum WatchdogBatteryMode {
  saver('saver', 'Hemat (30 mnt)'),
  balanced('balanced', 'Sedang (15 mnt)'),
  fast10m('fast10m', 'Cepat (10 mnt)'),
  realtime('realtime', 'Agresif (5 mnt)');

  const WatchdogBatteryMode(this.value, this.label);
  final String value;
  final String label;

  static WatchdogBatteryMode parse(String? raw) =>
      WatchdogBatteryMode.values.firstWhere(
        (m) => m.value == raw,
        orElse: () => WatchdogBatteryMode.saver,
      );
}

/// Arsitektur mesin latar belakang:
/// - [ecoSleep]: Android JobScheduler + AlarmManager OS (tanpa notifikasi latar
///   dan tanpa PARTIAL_WAKE_LOCK permanen sehingga CPU masuk Deep Sleep).
/// - [foreground]: Foreground Service persisten (untuk cek ketat 10 menit / 5 menit).
enum WatchdogEngineMode {
  ecoSleep('eco_sleep', 'Auto-Cek Hemat: Job OS (15/30 mnt)'),
  foreground('foreground', 'Auto-Cek Aktif: Layanan Latar (5/10 mnt)');

  const WatchdogEngineMode(this.value, this.label);
  final String value;
  final String label;

  static WatchdogEngineMode parse(String? raw) =>
      WatchdogEngineMode.values.firstWhere(
        (m) => m.value == raw,
        orElse: () => WatchdogEngineMode.ecoSleep,
      );
}

/// Pilihan cepat frekuensi cek tugas & notifikasi di latar belakang.
enum BackgroundCheckPreset {
  eco30m(
    label: 'Hemat Baterai (Tiap 30 menit)',
    shortLabel: 'Tiap 30 mnt',
    description:
        'Job OS tiap 30 mnt tanpa notifikasi menempel. Paling irit baterai; alarm H-5 jam & presensi tetap tepat menitnya.',
    engineMode: WatchdogEngineMode.ecoSleep,
    batteryMode: WatchdogBatteryMode.saver,
  ),
  eco15m(
    label: 'Sedang (Tiap 15 menit)',
    shortLabel: 'Tiap 15 mnt',
    description:
        'Interval tercepat Job OS (15 mnt) tanpa notifikasi menempel di bilah status.',
    engineMode: WatchdogEngineMode.ecoSleep,
    batteryMode: WatchdogBatteryMode.balanced,
  ),
  fast10m(
    label: 'Cepat (Tiap 10 menit)',
    shortLabel: 'Tiap 10 mnt',
    description:
        'Layanan aktif mengecek tugas, sesi, dan notifikasi tepat setiap 10 menit.',
    engineMode: WatchdogEngineMode.foreground,
    batteryMode: WatchdogBatteryMode.fast10m,
  ),
  aggressive5m(
    label: 'Agresif (Tiap 5 menit)',
    shortLabel: 'Agresif 5 mnt',
    description:
        'Layanan aktif mengecek tugas, sesi, dan notifikasi tepat setiap 5 menit (baterai lebih boros).',
    engineMode: WatchdogEngineMode.foreground,
    batteryMode: WatchdogBatteryMode.realtime,
  );

  const BackgroundCheckPreset({
    required this.label,
    required this.shortLabel,
    required this.description,
    required this.engineMode,
    required this.batteryMode,
  });

  final String label;
  final String shortLabel;
  final String description;
  final WatchdogEngineMode engineMode;
  final WatchdogBatteryMode batteryMode;

  static BackgroundCheckPreset fromConfig(
    WatchdogEngineMode engine,
    WatchdogBatteryMode battery,
  ) {
    if (engine == WatchdogEngineMode.foreground) {
      if (battery == WatchdogBatteryMode.fast10m) {
        return BackgroundCheckPreset.fast10m;
      }
      return BackgroundCheckPreset.aggressive5m;
    }
    if (battery == WatchdogBatteryMode.saver) {
      return BackgroundCheckPreset.eco30m;
    }
    return BackgroundCheckPreset.eco15m;
  }
}

/// Konfigurasi keamanan & preferensi suara aplikasi (kunci `app_security_config`).
class AppSecurityConfig {
  static const Object _unset = Object();

  static String normalizeThemeMode(String? raw) =>
      (raw ?? '').trim().toLowerCase() == 'dark' ? 'dark' : 'light';

  const AppSecurityConfig({
    this.biometricEnabled = AppConstants.defaultBiometricEnabled,
    this.autoLockTimeoutSec = AppConstants.defaultAutoLockTimeoutSec,
    this.autoLockTimeoutUserSet = false,
    this.globalFlagSecure = AppConstants.defaultGlobalFlagSecure,
    this.batteryMode = WatchdogBatteryMode.saver,
    this.engineMode = WatchdogEngineMode.ecoSleep,
    this.wifiOnlySync = false,
    this.startupPermissionsPrompted = false,
    this.showAllSemesters = false,
    this.appIconId = AppIconCatalog.defaultId,
    this.themeMode = 'light',
    this.languageCode = 'id',
    this.globalNotifSound,
    this.materialNotifSound,
    this.deadlineSoonNotifSound,
    this.deadlineClosedNotifSound,
    this.attendanceNotifSound,
    this.urgentForceMaxVolume = true,
    this.urgentDndPolicyGrantedCached = false,
    this.termsAccepted = false,
    this.termsAcceptedAt = 0,
    this.preLoginTutorialDone = false,
    this.postLoginTutorialDone = false,
    this.autoSyncConfigured = false,
    this.autoSyncEnabled,
  });

  final bool biometricEnabled;
  final int autoLockTimeoutSec;
  final bool autoLockTimeoutUserSet;
  final bool globalFlagSecure;
  final WatchdogBatteryMode batteryMode;
  final WatchdogEngineMode engineMode;
  final bool wifiOnlySync;
  final bool startupPermissionsPrompted;

  /// Preferensi tampilan semester akademik (`false` = Semester Ini, `true` = Semua).
  final bool showAllSemesters;

  /// ID ikon aplikasi aktif (`AppIconCatalog.all`), default `'default'`.
  final String appIconId;

  /// Preferensi tema antarmuka (`'light'` = Terang, `'dark'` = Gelap).
  final String themeMode;

  bool get isDarkMode => themeMode == 'dark';

  /// Preferensi bahasa antarmuka (`'id'` = Indonesia, `'en'` = Inggris).
  final String languageCode;

  AppLanguage get language => AppLanguage.parse(languageCode);

  /// Suara global ("Setel Suara") untuk semua kategori yang tidak di-override.
  final String? globalNotifSound;

  /// Override per kategori (menimpa [globalNotifSound]).
  final String? materialNotifSound;
  final String? deadlineSoonNotifSound;
  final String? deadlineClosedNotifSound;
  final String? attendanceNotifSound;

  /// Jika aktif, notifikasi berkategori Mendesak (`notif_urgent`) berupaya
  /// menaikkan volume ke 100% sementara (mode Normal langsung aktif, mode Senyap/DND
  /// mengikuti izin resmi `ACCESS_NOTIFICATION_POLICY`).
  final bool urgentForceMaxVolume;

  /// Cache lokal status izin DND OS (`ACCESS_NOTIFICATION_POLICY`) untuk isolate
  /// latar tanpa MethodChannel (`WatchdogService`).
  final bool urgentDndPolicyGrantedCached;

  /// Persetujuan S&K wajib pada peluncuran pertama (tidak dapat di-uncheck).
  final bool termsAccepted;

  /// Timestamp milidetik saat user menyetujui S&K pertama kali.
  final int termsAcceptedAt;

  /// Status tutorial interaktif fase sebelum login (4 navbar + portal home).
  final bool preLoginTutorialDone;

  /// Status tutorial interaktif fase sesudah login (Profil -> Presensi -> Home).
  final bool postLoginTutorialDone;

  /// Menandai apakah Auto-Cek Latar sudah dikonfigurasi oleh user/tutorial
  /// sehingga aplikasi baru selalu memulai sakelar dalam keadaan OFF.
  final bool autoSyncConfigured;

  /// Status ON/OFF eksplisit Auto-Cek Latar. Jika `null` (data versi lama),
  /// mengikuti [autoSyncConfigured] agar pengguna lama tidak terputus dan
  /// pengguna baru tetap memulai dalam kondisi OFF.
  final bool? autoSyncEnabled;

  bool get isAutoSyncEnabled => autoSyncEnabled ?? autoSyncConfigured;

  static String? _validSoundOrNull(Object? raw) {
    final s = raw?.toString().trim();
    if (s == null || s.isEmpty) return null;
    return NotificationChannels.isValidSoundValue(s) ? s : null;
  }

  /// Resolusi akhir suara notifikasi berdasarkan hierarki:
  /// override per-matkul -> override per-kategori -> Setel Suara massal -> bawaan.
  String resolveMaterialSound([String? courseSound]) =>
      _validSoundOrNull(courseSound) ??
      _validSoundOrNull(materialNotifSound) ??
      _validSoundOrNull(globalNotifSound) ??
      NotificationChannels.soundDefault;

  String resolveDeadlineSoonSound([String? courseSound]) =>
      _validSoundOrNull(courseSound) ??
      _validSoundOrNull(deadlineSoonNotifSound) ??
      _validSoundOrNull(globalNotifSound) ??
      NotificationChannels.soundUrgent;

  String resolveDeadlineClosedSound([String? courseSound]) =>
      _validSoundOrNull(courseSound) ??
      _validSoundOrNull(deadlineClosedNotifSound) ??
      _validSoundOrNull(globalNotifSound) ??
      NotificationChannels.soundUrgent;

  String resolveAttendanceSound([String? courseSound]) =>
      _validSoundOrNull(courseSound) ??
      _validSoundOrNull(attendanceNotifSound) ??
      _validSoundOrNull(globalNotifSound) ??
      NotificationChannels.soundMessage;

  String resolveGeneralSound() =>
      _validSoundOrNull(globalNotifSound) ?? NotificationChannels.soundDefault;

  factory AppSecurityConfig.fromMap(Map<String, dynamic> map) {
    final rawTimeout = (map['autoLockTimeoutSec'] as num?)?.toInt();
    final userSetTimeout = map['autoLockTimeoutUserSet'] as bool? ?? false;
    final effectiveTimeoutSec = rawTimeout == null
        ? AppConstants.defaultAutoLockTimeoutSec
        : (!userSetTimeout &&
                rawTimeout < AppConstants.defaultAutoLockTimeoutSec
            ? AppConstants.defaultAutoLockTimeoutSec
            : rawTimeout.clamp(60, 86400));

    return AppSecurityConfig(
      biometricEnabled:
          map['biometricEnabled'] as bool? ?? AppConstants.defaultBiometricEnabled,
      autoLockTimeoutSec: effectiveTimeoutSec,
      autoLockTimeoutUserSet: userSetTimeout,
      globalFlagSecure:
          map['globalFlagSecure'] as bool? ?? AppConstants.defaultGlobalFlagSecure,
      batteryMode: WatchdogBatteryMode.parse(map['batteryMode'] as String?),
      engineMode: WatchdogEngineMode.parse(map['engineMode'] as String?),
      wifiOnlySync: map['wifiOnlySync'] as bool? ?? false,
      startupPermissionsPrompted:
          map['startupPermissionsPrompted'] as bool? ?? false,
      showAllSemesters: map['showAllSemesters'] as bool? ?? false,
      appIconId: AppIconCatalog.normalizeId(map['appIconId'] as String?),
      themeMode: normalizeThemeMode(map['themeMode'] as String?),
      languageCode: AppLanguage.normalizeCode(map['languageCode'] as String?),
      globalNotifSound: _validSoundOrNull(map['globalNotifSound']),
      materialNotifSound: _validSoundOrNull(map['materialNotifSound']),
      deadlineSoonNotifSound: _validSoundOrNull(map['deadlineSoonNotifSound']),
      deadlineClosedNotifSound:
          _validSoundOrNull(map['deadlineClosedNotifSound']),
      attendanceNotifSound: _validSoundOrNull(map['attendanceNotifSound']),
      urgentForceMaxVolume: map['urgentForceMaxVolume'] as bool? ?? true,
      urgentDndPolicyGrantedCached:
          map['urgentDndPolicyGrantedCached'] as bool? ?? false,
      termsAccepted: map['termsAccepted'] as bool? ?? false,
      termsAcceptedAt: (map['termsAcceptedAt'] as num?)?.toInt() ?? 0,
      preLoginTutorialDone: map['preLoginTutorialDone'] as bool? ?? false,
      postLoginTutorialDone: map['postLoginTutorialDone'] as bool? ?? false,
      autoSyncConfigured: map['autoSyncConfigured'] as bool? ??
          (map['postLoginTutorialDone'] as bool? ?? false),
      autoSyncEnabled: map['autoSyncEnabled'] as bool?,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'biometricEnabled': biometricEnabled,
        'autoLockTimeoutSec': autoLockTimeoutSec,
        if (autoLockTimeoutUserSet) 'autoLockTimeoutUserSet': true,
        'globalFlagSecure': globalFlagSecure,
        'batteryMode': batteryMode.value,
        'engineMode': engineMode.value,
        'wifiOnlySync': wifiOnlySync,
        'startupPermissionsPrompted': startupPermissionsPrompted,
        'showAllSemesters': showAllSemesters,
        'appIconId': appIconId,
        'themeMode': themeMode,
        'languageCode': languageCode,
        if (globalNotifSound != null) 'globalNotifSound': globalNotifSound,
        if (materialNotifSound != null) 'materialNotifSound': materialNotifSound,
        if (deadlineSoonNotifSound != null)
          'deadlineSoonNotifSound': deadlineSoonNotifSound,
        if (deadlineClosedNotifSound != null)
          'deadlineClosedNotifSound': deadlineClosedNotifSound,
        if (attendanceNotifSound != null)
          'attendanceNotifSound': attendanceNotifSound,
        'urgentForceMaxVolume': urgentForceMaxVolume,
        if (urgentDndPolicyGrantedCached)
          'urgentDndPolicyGrantedCached': true,
        'termsAccepted': termsAccepted,
        if (termsAcceptedAt > 0) 'termsAcceptedAt': termsAcceptedAt,
        'preLoginTutorialDone': preLoginTutorialDone,
        'postLoginTutorialDone': postLoginTutorialDone,
        'autoSyncConfigured': autoSyncConfigured,
        if (autoSyncEnabled != null) 'autoSyncEnabled': autoSyncEnabled,
      };

  AppSecurityConfig copyWith({
    bool? biometricEnabled,
    int? autoLockTimeoutSec,
    bool? autoLockTimeoutUserSet,
    bool? globalFlagSecure,
    WatchdogBatteryMode? batteryMode,
    WatchdogEngineMode? engineMode,
    bool? wifiOnlySync,
    bool? startupPermissionsPrompted,
    bool? showAllSemesters,
    String? appIconId,
    String? themeMode,
    String? languageCode,
    Object? globalNotifSound = _unset,
    Object? materialNotifSound = _unset,
    Object? deadlineSoonNotifSound = _unset,
    Object? deadlineClosedNotifSound = _unset,
    Object? attendanceNotifSound = _unset,
    bool? urgentForceMaxVolume,
    bool? urgentDndPolicyGrantedCached,
    bool? termsAccepted,
    int? termsAcceptedAt,
    bool? preLoginTutorialDone,
    bool? postLoginTutorialDone,
    bool? autoSyncConfigured,
    Object? autoSyncEnabled = _unset,
  }) {
    return AppSecurityConfig(
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      autoLockTimeoutSec: autoLockTimeoutSec ?? this.autoLockTimeoutSec,
      autoLockTimeoutUserSet:
          autoLockTimeoutUserSet ?? this.autoLockTimeoutUserSet,
      globalFlagSecure: globalFlagSecure ?? this.globalFlagSecure,
      batteryMode: batteryMode ?? this.batteryMode,
      engineMode: engineMode ?? this.engineMode,
      wifiOnlySync: wifiOnlySync ?? this.wifiOnlySync,
      startupPermissionsPrompted:
          startupPermissionsPrompted ?? this.startupPermissionsPrompted,
      showAllSemesters: showAllSemesters ?? this.showAllSemesters,
      appIconId: appIconId != null
          ? AppIconCatalog.normalizeId(appIconId)
          : this.appIconId,
      themeMode: themeMode != null
          ? normalizeThemeMode(themeMode)
          : this.themeMode,
      languageCode: languageCode != null
          ? AppLanguage.normalizeCode(languageCode)
          : this.languageCode,
      globalNotifSound: identical(globalNotifSound, _unset)
          ? this.globalNotifSound
          : globalNotifSound as String?,
      materialNotifSound: identical(materialNotifSound, _unset)
          ? this.materialNotifSound
          : materialNotifSound as String?,
      deadlineSoonNotifSound: identical(deadlineSoonNotifSound, _unset)
          ? this.deadlineSoonNotifSound
          : deadlineSoonNotifSound as String?,
      deadlineClosedNotifSound: identical(deadlineClosedNotifSound, _unset)
          ? this.deadlineClosedNotifSound
          : deadlineClosedNotifSound as String?,
      attendanceNotifSound: identical(attendanceNotifSound, _unset)
          ? this.attendanceNotifSound
          : attendanceNotifSound as String?,
      urgentForceMaxVolume: urgentForceMaxVolume ?? this.urgentForceMaxVolume,
      urgentDndPolicyGrantedCached:
          urgentDndPolicyGrantedCached ?? this.urgentDndPolicyGrantedCached,
      termsAccepted: termsAccepted ?? this.termsAccepted,
      termsAcceptedAt: termsAcceptedAt ?? this.termsAcceptedAt,
      preLoginTutorialDone: preLoginTutorialDone ?? this.preLoginTutorialDone,
      postLoginTutorialDone:
          postLoginTutorialDone ?? this.postLoginTutorialDone,
      autoSyncConfigured: autoSyncConfigured ?? this.autoSyncConfigured,
      autoSyncEnabled: identical(autoSyncEnabled, _unset)
          ? this.autoSyncEnabled
          : autoSyncEnabled as bool?,
    );
  }

  @override
  String toString() =>
      'AppSecurityConfig(biometric: $biometricEnabled, lock: ${autoLockTimeoutSec}s, secure: $globalFlagSecure, battery: ${batteryMode.value}, engine: ${engineMode.value}, startupPerm: $startupPermissionsPrompted, allSemesters: $showAllSemesters, icon: $appIconId)';
}

/// Pembungkus flutter_secure_storage (Android Keystore) untuk data rahasia.
///
/// Menyimpan JSON per kunci: `cred_[siteId]`, `cookies_[siteId]`,
/// `proxy_cred_[id]`, dan `app_security_config`.
class SecureVaultService {
  SecureVaultService({
    FlutterSecureStorage? storage,
    Duration cacheTtl = const Duration(seconds: 5),
    int Function()? clock,
  })  : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(resetOnError: false),
            ),
        _cacheTtlMs = cacheTtl.inMilliseconds,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final FlutterSecureStorage _storage;
  final int _cacheTtlMs;
  final int Function() _clock;
  final Map<String, ({String? raw, int cachedAtMs})> _rawCache =
      <String, ({String? raw, int cachedAtMs})>{};

  static const String _credPrefix = 'cred_';
  static const String _credListPrefix = 'cred_list_';
  static const String _cookiesPrefix = 'cookies_';
  static const String _wvSyncPrefix = 'wv_sync_ts_';
  static const String _sessionMetaPrefix = 'session_meta_';
  static const String _proxyCredPrefix = 'proxy_cred_';
  static const String _securityConfigKey = 'app_security_config';
  static const String _lastUnlockedAtKey = 'last_unlocked_activity_ms';

  /// Sumber waktu deterministik milik brankas (memudahkan pengujian auto-lock).
  int nowMs() => _clock();

  static String credKey(String siteId) => '$_credPrefix$siteId';
  static String credListKey(String siteId) => '$_credListPrefix$siteId';
  static String cookiesKey(String siteId) => '$_cookiesPrefix$siteId';
  static String webViewSyncKey(String siteId) => '$_wvSyncPrefix$siteId';
  static String sessionMetaKey(String siteId) => '$_sessionMetaPrefix$siteId';
  static String proxyCredKey(String proxyId) => '$_proxyCredPrefix$proxyId';

  // --- Kredensial: {username, password, totpSecret?, updatedAt} ---

  /// Membersihkan seluruh cache memori brankas (mis. saat aplikasi dikunci).
  void clearMemoryCache() => _rawCache.clear();

  /// Menghapus cache memori untuk satu situs agar sinkronisasi lintas isolate
  /// selalu membaca nilai terbaru dari Keystore.
  void invalidateSiteCache(String siteId) {
    _rawCache.remove(credKey(siteId));
    _rawCache.remove(credListKey(siteId));
    _rawCache.remove(cookiesKey(siteId));
    _rawCache.remove(webViewSyncKey(siteId));
    _rawCache.remove(sessionMetaKey(siteId));
  }

  Future<void> writeCredentials(String siteId, Map<String, dynamic> data) =>
      _writeJson(credKey(siteId), data);

  Future<Map<String, dynamic>?> readCredentials(String siteId) =>
      _readJson(credKey(siteId));

  Future<void> deleteCredentials(String siteId) =>
      _deleteRaw(credKey(siteId));

  Future<void> writeCredentialList(String siteId, Map<String, dynamic> data) =>
      _writeJson(credListKey(siteId), data);

  Future<Map<String, dynamic>?> readCredentialList(String siteId) =>
      _readJson(credListKey(siteId));

  Future<void> deleteCredentialList(String siteId) =>
      _deleteRaw(credListKey(siteId));

  // --- Cookie: {syncedAt, domain, cookies: [...]} ---

  Future<void> writeCookies(String siteId, Map<String, dynamic> data) =>
      _writeJson(cookiesKey(siteId), data);

  Future<Map<String, dynamic>?> readCookies(String siteId) =>
      _readJson(cookiesKey(siteId));

  Future<void> deleteCookies(String siteId) =>
      _deleteRaw(cookiesKey(siteId));

  // --- Timestamp sinkronisasi WebView terakhir ---

  Future<int?> readWebViewSyncAt(String siteId) async {
    final raw = await _readRaw(webViewSyncKey(siteId));
    if (raw == null || raw.isEmpty) return null;
    return int.tryParse(raw);
  }

  Future<void> writeWebViewSyncAt(String siteId, int timestampMs) =>
      _writeRaw(webViewSyncKey(siteId), '$timestampMs');

  Future<void> deleteWebViewSyncAt(String siteId) =>
      _deleteRaw(webViewSyncKey(siteId));

  // --- Metadata sesi dinamis (mis. sesskey Moodle) ---

  Future<void> writeSessionMeta(String siteId, Map<String, dynamic> data) =>
      _writeJson(sessionMetaKey(siteId), data);

  Future<Map<String, dynamic>?> readSessionMeta(String siteId) =>
      _readJson(sessionMetaKey(siteId));

  Future<void> deleteSessionMeta(String siteId) =>
      _deleteRaw(sessionMetaKey(siteId));

  // --- Kredensial proxy ---

  Future<void> writeProxyCredentials(
          String proxyId, Map<String, dynamic> data) =>
      _writeJson(proxyCredKey(proxyId), data);

  Future<Map<String, dynamic>?> readProxyCredentials(String proxyId) =>
      _readJson(proxyCredKey(proxyId));

  Future<void> deleteProxyCredentials(String proxyId) =>
      _deleteRaw(proxyCredKey(proxyId));

  // --- Konfigurasi keamanan aplikasi ---

  Future<void>? _securityConfigQueue;

  Future<AppSecurityConfig> readSecurityConfig() async {
    final map = await _readJson(_securityConfigKey);
    return map == null ? const AppSecurityConfig() : AppSecurityConfig.fromMap(map);
  }

  Future<void> writeSecurityConfig(AppSecurityConfig config) =>
      _writeJson(_securityConfigKey, config.toMap());

  /// Memperbarui [AppSecurityConfig] secara berurutan (serialized read-modify-write)
  /// agar penulisan bersamaan seperti tutorial dan Auto-Cek Latar tidak saling menimpa.
  Future<AppSecurityConfig> updateSecurityConfig(
    AppSecurityConfig Function(AppSecurityConfig current) transform,
  ) {
    final completer = Completer<AppSecurityConfig>();
    Future<void> runStep() async {
      try {
        final cur = await readSecurityConfig();
        final next = transform(cur);
        await writeSecurityConfig(next);
        if (!completer.isCompleted) {
          completer.complete(next);
        }
      } catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      }
    }

    final prev = _securityConfigQueue;
    final current = prev == null
        ? Future<void>.sync(runStep)
        : prev.catchError((_) {}).then((_) => runStep());
    late final Future<void> tracked;
    tracked = current.whenComplete(() {
      if (identical(_securityConfigQueue, tracked)) {
        _securityConfigQueue = null;
      }
    });
    _securityConfigQueue = tracked;
    return completer.future;
  }

  // --- Timestamp aktivitas terakhir saat aplikasi tidak terkunci ---

  Future<int?> readLastUnlockedAtMs() async {
    final raw = await _readRaw(_lastUnlockedAtKey);
    if (raw == null || raw.isEmpty) return null;
    return int.tryParse(raw);
  }

  Future<void> writeLastUnlockedAtMs(int timestampMs) =>
      _writeRaw(_lastUnlockedAtKey, '$timestampMs');

  Future<void> clearLastUnlockedAtMs() => _deleteRaw(_lastUnlockedAtKey);

  // --- Penghapusan atomik ---

  /// Menghapus kredensial dan cookie satu situs. Jika salah satu penghapusan
  /// gagal, nilai yang sudah terhapus dipulihkan lalu error dilempar ulang.
  Future<void> deleteSiteData(String siteId) async {
    final credK = credKey(siteId);
    final credListK = credListKey(siteId);
    final cookK = cookiesKey(siteId);
    final syncK = webViewSyncKey(siteId);
    final metaK = sessionMetaKey(siteId);
    final credBackup = await _storage.read(key: credK);
    final credListBackup = await _storage.read(key: credListK);
    final cookBackup = await _storage.read(key: cookK);
    final syncBackup = await _storage.read(key: syncK);
    final metaBackup = await _storage.read(key: metaK);
    try {
      await _storage.delete(key: credK);
      await _storage.delete(key: credListK);
      await _storage.delete(key: cookK);
      await _storage.delete(key: syncK);
      await _storage.delete(key: metaK);
    } catch (_) {
      await _restore(credK, credBackup);
      await _restore(credListK, credListBackup);
      await _restore(cookK, cookBackup);
      await _restore(syncK, syncBackup);
      await _restore(metaK, metaBackup);
      rethrow;
    } finally {
      invalidateSiteCache(siteId);
    }
  }

  /// Menghapus seluruh isi brankas.
  Future<void> wipeAll() async {
    _rawCache.clear();
    await _storage.deleteAll();
  }

  Future<void> _restore(String key, String? value) async {
    if (value == null) return;
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {
      // Pemulihan best-effort; error asli tetap dilempar oleh pemanggil.
    }
  }

  Future<String?> _readRaw(String key) async {
    if (_cacheTtlMs > 0) {
      final cached = _rawCache[key];
      if (cached != null && _clock() - cached.cachedAtMs <= _cacheTtlMs) {
        return cached.raw;
      }
    }
    final raw = await _storage.read(key: key);
    if (_cacheTtlMs > 0) {
      _rawCache[key] = (raw: raw, cachedAtMs: _clock());
    }
    return raw;
  }

  Future<void> _writeRaw(String key, String value) async {
    await _storage.write(key: key, value: value);
    if (_cacheTtlMs > 0) {
      _rawCache[key] = (raw: value, cachedAtMs: _clock());
    }
  }

  Future<void> _deleteRaw(String key) async {
    _rawCache.remove(key);
    await _storage.delete(key: key);
  }

  Future<void> _writeJson(String key, Map<String, dynamic> data) =>
      _writeRaw(key, jsonEncode(data));

  Future<Map<String, dynamic>?> _readJson(String key) async {
    final raw = await _readRaw(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }
}
