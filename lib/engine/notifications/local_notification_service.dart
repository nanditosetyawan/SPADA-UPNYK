import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../core/constants/notification_channels.dart';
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
    int Function()? clock,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _appIconChannel = appIconChannel ?? const AppIconChannel(),
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final FlutterLocalNotificationsPlugin _plugin;
  final AppIconChannel _appIconChannel;
  final int Function() _clock;
  bool _initialized = false;
  bool _tzInitialized = false;
  final Set<String> _ensuredAcademicChannels = <String>{};
  bool? _canExactAlarms;
  String? _activeAppIconId;
  AndroidBitmap<Object>? _cachedLargeIcon;
  FilePathAndroidBitmap? _cachedFileLargeIcon;
  bool _largeIconLoaded = false;
  Future<void>? _largeIconInFlight;
  int _largeIconEpoch = 0;

  /// Menyegarkan cache `largeIcon` notifikasi agar selalu menampilkan logo
  /// aplikasi sesuai ikon aktif pilihan pengguna (Default, Gelap, Lebaran,
  /// Natal, Imlek, dst.).
  Future<void> refreshAppIcon({String? iconId}) async {
    if (iconId != null && AppIconCatalog.isValidId(iconId)) {
      _activeAppIconId = iconId;
    }
    _largeIconEpoch++;
    _cachedLargeIcon = null;
    _cachedFileLargeIcon = null;
    _largeIconLoaded = false;
    _largeIconInFlight = null;
    await _ensureLargeIconLoaded();
  }

  Future<void> _ensureLargeIconLoaded() {
    if (_largeIconLoaded) return Future<void>.value();
    final existing = _largeIconInFlight;
    if (existing != null) return existing;
    final epoch = _largeIconEpoch;
    final future = () async {
      FilePathAndroidBitmap? fileBmp;
      AndroidBitmap<Object>? anyBmp;
      try {
        final path = await _appIconChannel.getNotificationIconPath(
          iconId: _activeAppIconId,
        );
        if (path != null && path.isNotEmpty) {
          final file = File(path);
          if (file.existsSync() && file.lengthSync() > 100) {
            fileBmp = FilePathAndroidBitmap(path);
            anyBmp = fileBmp;
          }
        }
      } catch (_) {}

      if (anyBmp == null) {
        try {
          final opt = AppIconCatalog.byId(_activeAppIconId);
          final data = await rootBundle.load(opt.assetPath);
          final bytes = data.buffer.asUint8List();
          if (bytes.length > 100) {
            anyBmp = ByteArrayAndroidBitmap(bytes);
          }
        } catch (_) {}
      }

      if (epoch == _largeIconEpoch) {
        _cachedFileLargeIcon = fileBmp;
        _cachedLargeIcon = anyBmp;
        _largeIconLoaded = true;
      }
    }();
    _largeIconInFlight = future;
    return future.whenComplete(() {
      if (identical(_largeIconInFlight, future)) {
        _largeIconInFlight = null;
      }
    });
  }

  Future<AndroidBitmap<Object>?> _resolveLargeIcon({
    bool filePathOnly = false,
  }) async {
    await _ensureLargeIconLoaded();
    return filePathOnly ? _cachedFileLargeIcon : _cachedLargeIcon;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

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
    unawaited(refreshAppIcon());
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
        importance: Importance.high,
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
          1,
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
  Future<void> registerChannelForRule(NotificationRule rule) async {
    final android = _android;
    if (android == null) return;
    final vib = rule.vibrationPattern;
    await _createChannelSafe(
      android,
      AndroidNotificationChannel(
        rule.channelId,
        rule.ruleName,
        description: 'Notifikasi aturan "${rule.ruleName}".',
        importance: Importance.max,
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

    final channelId = rule?.channelId ??
        NotificationChannels.versionedChannelId(
          NotificationChannels.baseDefault,
          1,
        );
    final channelName = rule?.ruleName ?? 'Notifikasi Situs';
    final soundName =
        rule?.soundResourceName ?? NotificationChannels.soundDefault;
    final vib = rule?.vibrationPattern;

    if (rule != null) {
      await registerChannelForRule(rule);
    }

    final largeIcon = await _resolveLargeIcon();
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        icon: notificationSmallIcon,
        largeIcon: largeIcon,
        color: AppColors.accentBlue,
        importance: Importance.max,
        priority: Priority.high,
        sound: NotificationChannels.androidSoundFromString(soundName),
        enableVibration: true,
        vibrationPattern:
            (vib != null && vib.isNotEmpty) ? Int64List.fromList(vib) : null,
      ),
    );

    final prefix = (siteName != null && siteName.isNotEmpty) ? '[$siteName] ' : '';
    final title = payload.title.isEmpty
        ? (siteName ?? 'Notifikasi baru')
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
            largeIcon: largeIcon,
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
    await registerChannelForRule(rule);
    final vib = rule.vibrationPattern;
    final largeIcon = await _resolveLargeIcon();
    await _plugin.show(
      id: rule.id.hashCode & 0x7fffffff,
      title: 'Uji suara: ${rule.ruleName}',
      body:
          'Kanal ${rule.channelId} (${NotificationChannels.displaySoundLabel(rule.soundResourceName)})',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          rule.channelId,
          rule.ruleName,
          icon: notificationSmallIcon,
          largeIcon: largeIcon,
          color: AppColors.accentBlue,
          importance: Importance.max,
          priority: Priority.high,
          sound: NotificationChannels.androidSoundFromString(
            rule.soundResourceName,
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
    final detail = reason == null || reason.isEmpty
        ? 'Buka situs untuk login manual.'
        : 'Login manual dibutuhkan ($reason).';
    final largeIcon = await _resolveLargeIcon();
    try {
      await _plugin.show(
        id: ('manual_$siteId').hashCode & 0x7fffffff,
        title: '$siteName: Sesi perlu perhatian',
        body: detail,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            NotificationChannels.alertChannelId,
            NotificationChannels.alertChannelName,
            channelDescription: NotificationChannels.alertChannelDescription,
            icon: notificationSmallIcon,
            largeIcon: largeIcon,
            color: AppColors.accentBlue,
            importance: Importance.high,
            priority: Priority.high,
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
        id: ('manual_$siteId').hashCode & 0x7fffffff,
        title: '$siteName: Sesi perlu perhatian',
        body: detail,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            NotificationChannels.alertChannelId,
            NotificationChannels.alertChannelName,
            channelDescription: NotificationChannels.alertChannelDescription,
            icon: notificationSmallIcon,
            largeIcon: largeIcon,
            color: AppColors.accentBlue,
            importance: Importance.high,
            priority: Priority.high,
          ),
        ),
        payload: encodeDeepLink(siteId: siteId, targetUrl: targetUrl),
      );
    }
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
    final largeIcon = await _resolveLargeIcon();
    final androidDetails = AndroidNotificationDetails(
      NotificationChannels.syncProgressChannelId,
      NotificationChannels.syncProgressChannelName,
      channelDescription: NotificationChannels.syncProgressChannelDescription,
      icon: notificationSmallIcon,
      largeIcon: largeIcon,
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
    final seed =
        '${payload.siteId}:${payload.externalId ?? ''}:${payload.title}:${_clock()}';
    return seed.hashCode & 0x7fffffff;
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
  /// tugas dikumpulkan lebih awal.
  static int academicNotificationId(String seed) => seed.hashCode & 0x7fffffff;

  /// Mendaftarkan kanal suara akademik per kategori & aset audio.
  Future<String> ensureAcademicChannel({
    required String kind,
    required String soundResourceName,
  }) async {
    final sound = NotificationChannels.isValidSoundValue(soundResourceName)
        ? soundResourceName
        : NotificationChannels.soundDefault;
    final channelId = NotificationChannels.academicChannelId(kind, sound);
    if (_ensuredAcademicChannels.contains(channelId)) return channelId;
    final android = _android;
    if (android == null) return channelId;

    final channelName = switch (kind) {
      'deadline' => 'Deadline Tugas',
      'attendance' => 'Jadwal Presensi',
      _ => 'Materi & Tugas Baru',
    };
    final label = NotificationChannels.displaySoundLabel(sound);
    await _createChannelSafe(
      android,
      AndroidNotificationChannel(
        channelId,
        '$channelName ($label)',
        description: 'Notifikasi akademik per mata kuliah.',
        importance: Importance.max,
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
    final channelId = await ensureAcademicChannel(
      kind: kind,
      soundResourceName: sound,
    );
    final largeIcon = await _resolveLargeIcon();
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            'Notifikasi Akademik',
            icon: notificationSmallIcon,
            largeIcon: largeIcon,
            color: AppColors.accentBlue,
            importance: Importance.max,
            priority: Priority.high,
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
            'Notifikasi Akademik',
            icon: notificationSmallIcon,
            largeIcon: largeIcon,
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
    final channelId = await ensureAcademicChannel(
      kind: kind,
      soundResourceName: sound,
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

    final scheduledLargeIcon = await _resolveLargeIcon(filePathOnly: true);
    try {
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: scheduled,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            'Notifikasi Akademik',
            icon: notificationSmallIcon,
            largeIcon: scheduledLargeIcon,
            color: AppColors.accentBlue,
            importance: Importance.max,
            priority: Priority.high,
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
            'Notifikasi Akademik',
            icon: notificationSmallIcon,
            largeIcon: scheduledLargeIcon,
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
