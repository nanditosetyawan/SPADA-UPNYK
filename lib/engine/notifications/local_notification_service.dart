import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../core/constants/notification_channels.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/notifications/custom_sound_channel.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_icon_channel.dart';
import '../../data/models/notification_rule.dart';
import '../../data/models/web_notification_payload.dart';

/// Abstraksi pengiriman notifikasi lokal agar router mudah diuji tanpa plugin.
abstract class NotificationDispatcher {
  Future<void> dispatchNotification({
    required WebNotificationPayload payload,
    NotificationRule? rule,
    String? siteName,
  });

  Future<void> showManualActionRequired({
    required String siteId,
    required String siteName,
    String? reason,
    String? targetUrl,
  });
}

/// Callback saat pengguna mengetuk notifikasi lokal.
typedef NotificationTapCallback = void Function(String? payload);

/// Pengelola kanal dan tampilan notifikasi Android berbasis
/// `flutter_local_notifications`.
class LocalNotificationService implements NotificationDispatcher {
  static final LocalNotificationService instance = LocalNotificationService();

  /// Nama drawable monokrom khusus status bar / panel notifikasi Android
  /// (menggantikan ikon bawaan Flutter).
  static const String notificationSmallIcon = 'ic_stat_spada';

  LocalNotificationService({
    FlutterLocalNotificationsPlugin? plugin,
    AppIconChannel? appIconChannel,
    CustomSoundChannel? soundChannel,
    Future<bool> Function()? readUrgentMaxVolume,
    Future<({bool forceMaxVolume, bool cachedDndGranted})> Function()?
        readUrgentSettings,
    int Function()? clock,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _soundChannel = soundChannel ?? CustomSoundChannel(),
        _urgentMaxVolumeReader = readUrgentMaxVolume,
        _urgentSettingsReader = readUrgentSettings,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final FlutterLocalNotificationsPlugin _plugin;
  final CustomSoundChannel _soundChannel;
  Future<bool> Function()? _urgentMaxVolumeReader;
  Future<({bool forceMaxVolume, bool cachedDndGranted})> Function()?
      _urgentSettingsReader;
  final int Function() _clock;
  bool _initialized = false;
  bool _tzInitialized = false;
  bool _legacyChannelsCleaned = false;
  final Set<String> _ensuredAcademicChannels = <String>{};
  bool? _canExactAlarms;

  /// Menghubungkan pembaca preferensi `urgentForceMaxVolume` dari SecureVault
  /// pada setiap isolate (Main App, Watchdog foreground, & JobService).
  void configureUrgentMaxVolumeReader(Future<bool> Function() reader) {
    _urgentMaxVolumeReader = reader;
  }

  /// Menghubungkan pembaca preferensi boost & cache izin DND lintas isolate.
  void configureUrgentSettingsReader(
    Future<({bool forceMaxVolume, bool cachedDndGranted})> Function() reader,
  ) {
    _urgentSettingsReader = reader;
  }

  Future<({bool boostChannel, bool boostLive})> _resolveUrgentState(
    String sound,
  ) async {
    if (sound != NotificationChannels.soundUrgent) {
      return (boostChannel: false, boostLive: false);
    }
    var allowBoost = true;
    var cachedDndGranted = false;
    final fullReader = _urgentSettingsReader;
    if (fullReader != null) {
      try {
        final s = await fullReader();
        allowBoost = s.forceMaxVolume;
        cachedDndGranted = s.cachedDndGranted;
      } catch (_) {}
    } else {
      final reader = _urgentMaxVolumeReader;
      if (reader != null) {
        try {
          allowBoost = await reader();
        } catch (_) {}
      }
    }
    if (!allowBoost) {
      return (boostChannel: false, boostLive: false);
    }
    final probed = await _soundChannel.probeUrgentVolumePolicyAccess();
    final policyGranted = probed ?? cachedDndGranted;
    return (boostChannel: policyGranted, boostLive: true);
  }

  /// Hook kompatibilitas saat ikon aplikasi berubah. Ikon utama di posisi kiri
  /// panel notifikasi Android mengikuti ikon launcher aplikasi (`@mipmap/ic_launcher*`)
  /// tanpa menambah `largeIcon` ganda di sisi kanan notifikasi.
  Future<void> refreshAppIcon({String? iconId}) async {}

  AndroidFlutterLocalNotificationsPlugin? get _android {
    try {
      return _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
    } catch (_) {
      return null;
    }
  }

  /// Inisialisasi plugin dan daftarkan kanal sistem bawaan.
  Future<void> initialize({
    NotificationTapCallback? onTap,
    DidReceiveBackgroundNotificationResponseCallback? onBackgroundTap,
  }) async {
    if (_initialized) return;
    _ensureTimezoneInitialized();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings(notificationSmallIcon),
    );
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (response) {
        onTap?.call(response.payload);
      },
      onDidReceiveBackgroundNotificationResponse: onBackgroundTap,
    );
    await ensureBaseChannels();
    _canExactAlarms = null;
    _initialized = true;
  }

  /// Payload dari notifikasi yang meluncurkan aplikasi dari kondisi mati.
  Future<String?> getLaunchPayload() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return details.notificationResponse?.payload;
  }

  static bool _isInvalidSoundError(Object e) =>
      e is PlatformException && e.code == 'invalid_sound';

  Future<void> _createChannelSafe(
    AndroidFlutterLocalNotificationsPlugin android,
    AndroidNotificationChannel channel,
  ) async {
    try {
      await android.createNotificationChannel(channel);
    } on PlatformException catch (e) {
      if (!_isInvalidSoundError(e) || channel.sound == null) rethrow;
      // Fallback ke suara sistem bila aset raw/URI tidak ditemukan pada OS.
      await android.createNotificationChannel(
        AndroidNotificationChannel(
          channel.id,
          channel.name,
          description: channel.description,
          importance: channel.importance,
          playSound: channel.playSound,
          enableVibration: channel.enableVibration,
          vibrationPattern: channel.vibrationPattern,
          showBadge: channel.showBadge,
        ),
      );
    }
  }

  /// Memastikan kanal layanan latar belakang, peringatan, dan bawaan ada.
  Future<void> ensureBaseChannels() async {
    final android = _android;
    if (android == null) return;

    if (!_legacyChannelsCleaned) {
      _legacyChannelsCleaned = true;
      for (final oldId in NotificationChannels.legacyChannelIds) {
        try {
          await android.deleteNotificationChannel(channelId: oldId);
        } catch (_) {}
      }
    }

    await _createChannelSafe(
      android,
      const AndroidNotificationChannel(
        NotificationChannels.serviceChannelId,
        NotificationChannels.serviceChannelName,
        description: NotificationChannels.serviceChannelDescription,
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
        showBadge: false,
      ),
    );

    await _createChannelSafe(
      android,
      const AndroidNotificationChannel(
        NotificationChannels.syncProgressChannelId,
        NotificationChannels.syncProgressChannelName,
        description: NotificationChannels.syncProgressChannelDescription,
        importance: Importance.defaultImportance,
        playSound: false,
        enableVibration: false,
        showBadge: false,
      ),
    );

    await _createChannelSafe(
      android,
      const AndroidNotificationChannel(
        NotificationChannels.alertChannelId,
        NotificationChannels.alertChannelName,
        description: NotificationChannels.alertChannelDescription,
        importance: Importance.max,
        sound: RawResourceAndroidNotificationSound(
          NotificationChannels.soundUrgent,
        ),
      ),
    );

    await _createChannelSafe(
      android,
      const AndroidNotificationChannel(
        NotificationChannels.alertBoostedChannelId,
        '${NotificationChannels.alertChannelName} (Maks)',
        description: NotificationChannels.alertChannelDescription,
        importance: Importance.max,
        bypassDnd: true,
        audioAttributesUsage: AudioAttributesUsage.alarm,
        sound: RawResourceAndroidNotificationSound(
          NotificationChannels.soundUrgent,
        ),
      ),
    );

    await _createChannelSafe(
      android,
      AndroidNotificationChannel(
        NotificationChannels.versionedChannelId(
          NotificationChannels.baseDefault,
          NotificationChannels.defaultChannelVersion,
        ),
        'Notifikasi Situs',
        description: 'Notifikasi bawaan dari situs yang dipantau.',
        importance: Importance.max,
        sound: const RawResourceAndroidNotificationSound(
          NotificationChannels.soundDefault,
        ),
      ),
    );
  }

  /// Menghapus kanal Android lama (wajib sebelum mengganti versi suara).
  Future<void> deleteChannel(String channelId) async {
    final android = _android;
    if (android == null) return;
    await android.deleteNotificationChannel(channelId: channelId);
  }

  /// Mendaftarkan kanal Android berversi untuk suatu aturan notifikasi.
  Future<void> registerChannelForRule(
    NotificationRule rule, {
    bool? urgentMaxBoost,
  }) async {
    final android = _android;
    if (android == null) return;
    final vib = rule.vibrationPattern;
    final useMaxChannel = rule.soundResourceName ==
            NotificationChannels.soundUrgent &&
        (urgentMaxBoost ??
            (await _resolveUrgentState(rule.soundResourceName)).boostChannel);
    await _createChannelSafe(
      android,
      AndroidNotificationChannel(
        rule.channelId,
        rule.ruleName,
        description: 'Notifikasi aturan "${rule.ruleName}".',
        importance: Importance.max,
        bypassDnd: useMaxChannel,
        audioAttributesUsage: useMaxChannel
            ? AudioAttributesUsage.alarm
            : AudioAttributesUsage.notification,
        sound: NotificationChannels.androidSoundFromString(
          rule.soundResourceName,
        ),
        enableVibration: true,
        vibrationPattern:
            (vib != null && vib.isNotEmpty) ? Int64List.fromList(vib) : null,
      ),
    );
  }

  /// Memastikan seluruh kanal untuk aturan yang sudah ada terdaftar.
  Future<void> syncRuleChannels(Iterable<NotificationRule> rules) async {
    for (final rule in rules) {
      await registerChannelForRule(rule);
    }
  }

  @override
  Future<void> dispatchNotification({
    required WebNotificationPayload payload,
    NotificationRule? rule,
    String? siteName,
  }) async {
    if (!_initialized) await initialize();

    final soundName =
        rule?.soundResourceName ?? NotificationChannels.soundDefault;
    final urgentState = await _resolveUrgentState(soundName);
    if (urgentState.boostLive) {
      await _soundChannel.boostUrgentVolume(
        allowDndBypass: urgentState.boostChannel,
      );
    }

    final effectiveRule = (urgentState.boostChannel &&
            rule != null &&
            rule.id.startsWith('course_'))
        ? rule.copyWith(channelBaseId: '${rule.channelBaseId}_max')
        : rule;
    final channelId = effectiveRule?.channelId ??
        NotificationChannels.versionedChannelId(
          NotificationChannels.baseDefault,
          NotificationChannels.defaultChannelVersion,
        );
    final channelName =
        effectiveRule?.ruleName ?? AppStrings.current.siteNotifsFallbackTitle;
    final vib = effectiveRule?.vibrationPattern;

    if (effectiveRule != null) {
      await registerChannelForRule(
        effectiveRule,
        urgentMaxBoost: urgentState.boostChannel,
      );
    }

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        icon: notificationSmallIcon,
        color: AppColors.accentBlue,
        importance: Importance.max,
        priority: Priority.high,
        channelBypassDnd: urgentState.boostChannel,
        audioAttributesUsage: urgentState.boostChannel
            ? AudioAttributesUsage.alarm
            : AudioAttributesUsage.notification,
        sound: NotificationChannels.androidSoundFromString(soundName),
        enableVibration: true,
        vibrationPattern:
            (vib != null && vib.isNotEmpty) ? Int64List.fromList(vib) : null,
      ),
    );

    final l10n = AppStrings.current;
    final prefix = (siteName != null && siteName.isNotEmpty) ? '[$siteName] ' : '';
    final title = payload.title.isEmpty
        ? (siteName ?? l10n.newNotifFallbackTitle)
        : '$prefix${payload.title}';
    final deepLink = encodeDeepLink(
      siteId: payload.siteId,
      targetUrl: payload.targetUrl,
    );

    try {
      await _plugin.show(
        id: _notificationIdFor(payload),
        title: title,
        body: payload.body,
        notificationDetails: details,
        payload: deepLink,
      );
    } on PlatformException catch (e) {
      if (!_isInvalidSoundError(e)) rethrow;
      await _plugin.show(
        id: _notificationIdFor(payload),
        title: title,
        body: payload.body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            channelName,
            icon: notificationSmallIcon,
            color: AppColors.accentBlue,
            importance: Importance.max,
            priority: Priority.high,
            enableVibration: true,
            vibrationPattern: (vib != null && vib.isNotEmpty)
                ? Int64List.fromList(vib)
                : null,
          ),
        ),
        payload: deepLink,
      );
    }
  }

  /// Menampilkan notifikasi uji bunyi untuk satu aturan.
  Future<void> showTestNotification(NotificationRule rule) async {
    if (!_initialized) await initialize();
    final urgentState = await _resolveUrgentState(rule.soundResourceName);
    if (urgentState.boostLive) {
      await _soundChannel.boostUrgentVolume(
        allowDndBypass: urgentState.boostChannel,
      );
    }
    final effectiveRule = (urgentState.boostChannel &&
            rule.soundResourceName == NotificationChannels.soundUrgent)
        ? rule.copyWith(channelBaseId: '${rule.channelBaseId}_max')
        : rule;
    await registerChannelForRule(
      effectiveRule,
      urgentMaxBoost: urgentState.boostChannel,
    );
    final vib = effectiveRule.vibrationPattern;
    await _plugin.show(
      id: _nonReservedNotificationId(effectiveRule.id.hashCode),
      title: AppStrings.current.testRuleNotifTitle(effectiveRule.ruleName),
      body:
          'Kanal ${effectiveRule.channelId} (${NotificationChannels.displaySoundLabel(effectiveRule.soundResourceName)})',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          effectiveRule.channelId,
          effectiveRule.ruleName,
          icon: notificationSmallIcon,
          color: AppColors.accentBlue,
          importance: Importance.max,
          priority: Priority.high,
          channelBypassDnd: urgentState.boostChannel,
          audioAttributesUsage: urgentState.boostChannel
              ? AudioAttributesUsage.alarm
              : AudioAttributesUsage.notification,
          sound: NotificationChannels.androidSoundFromString(
            effectiveRule.soundResourceName,
          ),
          enableVibration: true,
          vibrationPattern:
              (vib != null && vib.isNotEmpty) ? Int64List.fromList(vib) : null,
        ),
      ),
    );
  }

  @override
  Future<void> showManualActionRequired({
    required String siteId,
    required String siteName,
    String? reason,
    String? targetUrl,
  }) async {
    if (!_initialized) await initialize();
    final urgentState = await _resolveUrgentState(NotificationChannels.soundUrgent);
    if (urgentState.boostLive) {
      await _soundChannel.boostUrgentVolume(
        allowDndBypass: urgentState.boostChannel,
      );
    }
    final alertChannel = urgentState.boostChannel
        ? NotificationChannels.alertBoostedChannelId
        : NotificationChannels.alertChannelId;
    final l10n = AppStrings.current;
    final detail = reason == null || reason.isEmpty
        ? l10n.manualLoginOpenSite
        : l10n.manualLoginNeededReason(reason);
    try {
      await _plugin.show(
        id: _nonReservedNotificationId(('manual_$siteId').hashCode),
        title: l10n.siteSessionAttentionTitle(siteName),
        body: detail,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            alertChannel,
            NotificationChannels.alertChannelName,
            channelDescription: NotificationChannels.alertChannelDescription,
            icon: notificationSmallIcon,
            color: AppColors.accentBlue,
            importance: Importance.max,
            priority: Priority.high,
            channelBypassDnd: urgentState.boostChannel,
            audioAttributesUsage: urgentState.boostChannel
                ? AudioAttributesUsage.alarm
                : AudioAttributesUsage.notification,
            sound: const RawResourceAndroidNotificationSound(
              NotificationChannels.soundUrgent,
            ),
          ),
        ),
        payload: encodeDeepLink(siteId: siteId, targetUrl: targetUrl),
      );
    } on PlatformException catch (e) {
      if (!_isInvalidSoundError(e)) rethrow;
      await _plugin.show(
        id: _nonReservedNotificationId(('manual_$siteId').hashCode),
        title: l10n.siteSessionAttentionTitle(siteName),
        body: detail,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            alertChannel,
            NotificationChannels.alertChannelName,
            channelDescription: NotificationChannels.alertChannelDescription,
            icon: notificationSmallIcon,
            color: AppColors.accentBlue,
            importance: Importance.max,
            priority: Priority.high,
          ),
        ),
        payload: encodeDeepLink(siteId: siteId, targetUrl: targetUrl),
      );
    }
  }

  /// Menghapus notifikasi "Sesi perlu perhatian" ketika sesi sudah pulih/keluar.
  Future<void> cancelManualActionRequired(String siteId) async {
    if (!_initialized) return;
    try {
      await _plugin.cancel(
        id: _nonReservedNotificationId(('manual_$siteId').hashCode),
      );
    } catch (_) {}
  }

  /// Aksi payload khusus saat notifikasi progres sinkronisasi diketuk agar
  /// aplikasi langsung membuka kembali pop-up progres aktif.
  static const String syncProgressAction = 'open_sync_progress';

  /// Menyusun string JSON deep-link untuk payload klik notifikasi.
  static String encodeDeepLink({
    required String siteId,
    String? targetUrl,
    String? action,
  }) =>
      jsonEncode(<String, Object?>{
        'siteId': siteId,
        'targetUrl': targetUrl,
        if (action != null) 'action': action,
      });

  /// Mengurai payload deep-link menjadi `(siteId, targetUrl, action)`.
  static ({String siteId, String? targetUrl, String? action})? decodeDeepLink(
    String? raw,
  ) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final siteId = decoded['siteId'] as String?;
      if (siteId == null || siteId.isEmpty) return null;
      final targetUrl = decoded['targetUrl'] as String?;
      final action = decoded['action'] as String?;
      return (siteId: siteId, targetUrl: targetUrl, action: action);
    } on FormatException {
      return null;
    }
  }

  /// Menampilkan / memperbarui notifikasi progres sinkronisasi Android yang
  /// dikunci sebagai layanan foreground `dataSync` sehingga tidak dapat digeser
  /// hilang hingga proses selesai atau dibatalkan, serta membuka kembali pop-up
  /// progres saat diketuk.
  Future<void> showSyncProgressNotification({
    required String siteId,
    required String title,
    required String body,
    required int progressPercent,
  }) async {
    try {
      if (!_initialized) await initialize();
    } catch (_) {
      return;
    }
    final pct = progressPercent.clamp(0, 100);
    final androidDetails = AndroidNotificationDetails(
      NotificationChannels.syncProgressChannelId,
      NotificationChannels.syncProgressChannelName,
      channelDescription: NotificationChannels.syncProgressChannelDescription,
      icon: notificationSmallIcon,
      color: AppColors.accentBlue,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      ongoing: true,
      autoCancel: false,
      onlyAlertOnce: true,
      playSound: false,
      enableVibration: false,
      silent: true,
      showProgress: true,
      maxProgress: 100,
      progress: pct,
      subText: '$pct%',
      category: AndroidNotificationCategory.progress,
    );
    final payload = encodeDeepLink(
      siteId: siteId,
      action: syncProgressAction,
    );
    final android = _android;
    if (android != null) {
      try {
        await android.startForegroundService(
          id: NotificationChannels.syncProgressNotificationId,
          title: title,
          body: body,
          notificationDetails: androidDetails,
          payload: payload,
          startType: AndroidServiceStartType.startNotSticky,
          foregroundServiceTypes: const <AndroidServiceForegroundType>{
            AndroidServiceForegroundType.foregroundServiceTypeDataSync,
          },
        );
        return;
      } catch (_) {
        // Fallback aman ke notifikasi ongoing standar bila OS menahan FGS.
      }
    }
    try {
      await _plugin.show(
        id: NotificationChannels.syncProgressNotificationId,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(android: androidDetails),
        payload: payload,
      );
    } catch (_) {}
  }

  /// Menghapus notifikasi progres sinkronisasi segera saat proses selesai
  /// atau dibatalkan pengguna.
  Future<void> dismissSyncProgressNotification() async {
    try {
      await _android?.stopForegroundService();
    } catch (_) {}
    try {
      await _plugin.cancel(id: NotificationChannels.syncProgressNotificationId);
    } catch (_) {}
  }

  int _notificationIdFor(WebNotificationPayload payload) {
    final ext = payload.externalId?.trim() ?? '';
    final seed = ext.isNotEmpty
        ? '${payload.siteId}:$ext'
        : '${payload.siteId}:${payload.title}:${_clock()}';
    return _nonReservedNotificationId(seed.hashCode);
  }

  static int _nonReservedNotificationId(int rawHash) {
    final positive = rawHash & 0x7fffffff;
    return positive < 10000 ? positive + 10000 : positive;
  }

  void _ensureTimezoneInitialized() {
    if (_tzInitialized) return;
    tz_data.initializeTimeZones();
    try {
      tz.setLocalLocation(tz.getLocation('Asia/Jakarta'));
    } catch (_) {
      tz.setLocalLocation(tz.UTC);
    }
    _tzInitialized = true;
  }

  /// ID stabil untuk alarm/notifikasi akademik agar dapat dibatalkan saat
  /// tugas dikumpulkan lebih awal (aman dari benturan ID layanan `888`/`889`).
  static int academicNotificationId(String seed) =>
      _nonReservedNotificationId(seed.hashCode);

  /// Mendaftarkan kanal suara akademik per kategori & aset audio.
  Future<String> ensureAcademicChannel({
    required String kind,
    required String soundResourceName,
    bool urgentMaxBoost = false,
  }) async {
    final sound = NotificationChannels.isValidSoundValue(soundResourceName)
        ? soundResourceName
        : NotificationChannels.soundDefault;
    final useMaxChannel =
        urgentMaxBoost && sound == NotificationChannels.soundUrgent;
    final channelId = NotificationChannels.academicChannelId(
      kind,
      sound,
      urgentMaxBoost: useMaxChannel,
    );
    if (_ensuredAcademicChannels.contains(channelId)) return channelId;
    final android = _android;
    if (android == null) return channelId;

    final l10n = AppStrings.current;
    final channelName = switch (kind) {
      'deadline' => l10n.deadlineTaskChannelLabel,
      'attendance' => l10n.scheduleChannelLabel,
      _ => l10n.materialTaskChannelLabel,
    };
    final label = NotificationChannels.displaySoundLabel(sound);
    await _createChannelSafe(
      android,
      AndroidNotificationChannel(
        channelId,
        '$channelName ($label)',
        description: 'Notifikasi akademik per mata kuliah.',
        importance: Importance.max,
        bypassDnd: useMaxChannel,
        audioAttributesUsage: useMaxChannel
            ? AudioAttributesUsage.alarm
            : AudioAttributesUsage.notification,
        sound: NotificationChannels.androidSoundFromString(sound),
        enableVibration: true,
      ),
    );
    _ensuredAcademicChannels.add(channelId);
    return channelId;
  }

  /// Menampilkan notifikasi akademik instan (materi baru, tugas, T-5h, presensi).
  Future<void> showAcademicNotification({
    required int id,
    required String kind,
    required String soundResourceName,
    required String title,
    required String body,
    required String siteId,
    String? targetUrl,
  }) async {
    if (!_initialized) await initialize();
    final sound = NotificationChannels.isValidSoundValue(soundResourceName)
        ? soundResourceName
        : NotificationChannels.soundDefault;
    final urgentState = await _resolveUrgentState(sound);
    if (urgentState.boostLive) {
      await _soundChannel.boostUrgentVolume(
        allowDndBypass: urgentState.boostChannel,
      );
    }
    final channelId = await ensureAcademicChannel(
      kind: kind,
      soundResourceName: sound,
      urgentMaxBoost: urgentState.boostChannel,
    );
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            AppStrings.current.academicNotifsChannelName,
            icon: notificationSmallIcon,
            color: AppColors.accentBlue,
            importance: Importance.max,
            priority: Priority.high,
            channelBypassDnd: urgentState.boostChannel,
            audioAttributesUsage: urgentState.boostChannel
                ? AudioAttributesUsage.alarm
                : AudioAttributesUsage.notification,
            sound: NotificationChannels.androidSoundFromString(sound),
            enableVibration: true,
          ),
        ),
        payload: encodeDeepLink(siteId: siteId, targetUrl: targetUrl),
      );
    } on PlatformException catch (e) {
      if (!_isInvalidSoundError(e)) rethrow;
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            AppStrings.current.academicNotifsChannelName,
            icon: notificationSmallIcon,
            color: AppColors.accentBlue,
            importance: Importance.max,
            priority: Priority.high,
            enableVibration: true,
          ),
        ),
        payload: encodeDeepLink(siteId: siteId, targetUrl: targetUrl),
      );
    }
  }

  /// Menjadwalkan pengingat deadline OS sebagai cadangan saat background loop
  /// sedang tidak aktif (mode inexactAllowWhileIdle agar bebas izin tambahan).
  Future<void> scheduleAcademicReminder({
    required int id,
    required int triggerAtMs,
    required String kind,
    required String soundResourceName,
    required String title,
    required String body,
    required String siteId,
    String? targetUrl,
  }) async {
    if (!_initialized) await initialize();
    _ensureTimezoneInitialized();
    final now = _clock();
    if (triggerAtMs <= now + 5000) return;

    final sound = NotificationChannels.isValidSoundValue(soundResourceName)
        ? soundResourceName
        : NotificationChannels.soundDefault;
    final urgentState = await _resolveUrgentState(sound);
    final channelId = await ensureAcademicChannel(
      kind: kind,
      soundResourceName: sound,
      urgentMaxBoost: urgentState.boostChannel,
    );
    final scheduled =
        tz.TZDateTime.fromMillisecondsSinceEpoch(tz.local, triggerAtMs);
    var scheduleMode = AndroidScheduleMode.inexactAllowWhileIdle;
    try {
      final canExact = _canExactAlarms ??=
          (await _android?.canScheduleExactNotifications() ?? false);
      if (canExact) {
        scheduleMode = AndroidScheduleMode.exactAllowWhileIdle;
      }
    } catch (_) {}

    try {
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: scheduled,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            AppStrings.current.academicNotifsChannelName,
            icon: notificationSmallIcon,
            color: AppColors.accentBlue,
            importance: Importance.max,
            priority: Priority.high,
            channelBypassDnd: urgentState.boostChannel,
            audioAttributesUsage: urgentState.boostChannel
                ? AudioAttributesUsage.alarm
                : AudioAttributesUsage.notification,
            sound: NotificationChannels.androidSoundFromString(sound),
            enableVibration: true,
          ),
        ),
        androidScheduleMode: scheduleMode,
        payload: encodeDeepLink(siteId: siteId, targetUrl: targetUrl),
      );
    } on PlatformException catch (e) {
      if (!_isInvalidSoundError(e)) rethrow;
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: scheduled,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            AppStrings.current.academicNotifsChannelName,
            icon: notificationSmallIcon,
            color: AppColors.accentBlue,
            importance: Importance.max,
            priority: Priority.high,
            enableVibration: true,
          ),
        ),
        androidScheduleMode: scheduleMode,
        payload: encodeDeepLink(siteId: siteId, targetUrl: targetUrl),
      );
    }
  }

  Future<void> cancelNotification(int id) async {
    try {
      await _plugin.cancel(id: id);
    } catch (_) {}
  }

  /// Membatalkan seluruh notifikasi aktif & alarm terjadwal (mis. saat logout
  /// atau berpindah akun agar pengingat akun lama tidak bocor).
  Future<void> cancelAllNotifications() async {
    try {
      await _plugin.cancelAll();
    } catch (_) {}
  }
}
