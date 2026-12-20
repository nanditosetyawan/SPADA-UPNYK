import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../l10n/app_strings.dart';
import '../utils/hash_utils.dart';

/// Definisi kanal notifikasi sistem dan aset audio bawaan maupun kustom.
abstract final class NotificationChannels {
  /// Kanal untuk notifikasi permanen Foreground Service.
  static const String serviceChannelId = 'wv_service';
  static const String serviceChannelName = 'Layanan Latar Belakang';
  static const String serviceChannelDescription =
      'Menjaga sesi situs tetap aktif di latar belakang.';
  static const int serviceNotificationId = 888;

  /// Kanal untuk notifikasi progres sinkronisasi SPADA yang aktif & tidak
  /// dapat digeser hilang selama pengambilan data masih berlangsung.
  static const String syncProgressChannelId = 'wv_sync_progress';
  static const String syncProgressChannelName = 'Progres Sinkronisasi SPADA';
  static const String syncProgressChannelDescription =
      'Menampilkan progres pengambilan data SPADA yang sedang berjalan.';
  static const int syncProgressNotificationId = 889;

  /// Kanal untuk peringatan aksi manual (login ulang dibutuhkan).
  static const String alertChannelId = 'wv_alert_v2';
  static const String alertBoostedChannelId = 'wv_alert_v2_max';
  static const String alertChannelName = 'Peringatan Sesi';
  static const String alertChannelDescription =
      'Pemberitahuan ketika login manual dibutuhkan.';

  /// Aset audio bawaan di android/app/src/main/res/raw (tanpa ekstensi).
  static const String soundDefault = 'notif_default';
  static const String soundUrgent = 'notif_urgent';
  static const String soundMessage = 'notif_message';

  static const List<String> builtInSounds = <String>[
    soundDefault,
    soundUrgent,
    soundMessage,
  ];

  /// Kanal dasar bawaan untuk aturan notifikasi.
  static const String baseDefault = 'wv_default';
  static const String baseUrgent = 'wv_urgent';
  static const String baseMessage = 'wv_message';
  static const int defaultChannelVersion = 2;

  /// Kanal v1 lawas agar Android menghapus cache suara lama pasca-pembaruan APK.
  static const List<String> legacyChannelIds = <String>[
    'wv_default_v1',
    'wv_alert',
    'wv_acad_material_notif_default',
    'wv_acad_material_notif_urgent',
    'wv_acad_material_notif_message',
    'wv_acad_deadline_notif_default',
    'wv_acad_deadline_notif_urgent',
    'wv_acad_deadline_notif_message',
    'wv_acad_attendance_notif_default',
    'wv_acad_attendance_notif_urgent',
    'wv_acad_attendance_notif_message',
  ];

  /// ID kanal aktif: channel_base_id + '_v' + versi.
  static String versionedChannelId(String baseId, int version) =>
      '${baseId}_v$version';

  /// Menandakan apakah nilai suara berasal dari URI kustom perangkat (`content://...`).
  static bool isCustomUri(String sound) => sound.contains('://');

  static bool isValidSoundValue(String sound) =>
      isBuiltInSound(sound) || isCustomUri(sound);

  static AndroidNotificationSound androidSoundFromString(String sound) {
    if (isCustomUri(sound)) {
      return UriAndroidNotificationSound(sound);
    }
    final safe = isBuiltInSound(sound) ? sound : soundDefault;
    return RawResourceAndroidNotificationSound(safe);
  }

  /// ID kanal akademik berdasarkan kategori (`task`/`deadline`/`attendance`) dan suara.
  /// Suara URI kustom mendapat hash 12-karakter unik agar Android tidak memakai cache
  /// suara kanal lama ketika pengguna mengganti file audio.
  static String academicChannelId(
    String kind,
    String soundValue, {
    bool urgentMaxBoost = false,
  }) {
    if (isBuiltInSound(soundValue)) {
      final boostSuffix =
          (urgentMaxBoost && soundValue == soundUrgent) ? '_max' : '';
      return 'wv_acad_v2_${kind}_$soundValue$boostSuffix';
    }
    if (isCustomUri(soundValue)) {
      final hash = HashUtils.sha256Hex(soundValue).substring(0, 12);
      return 'wv_acad_v2_${kind}_u_$hash';
    }
    return 'wv_acad_v2_${kind}_$soundDefault';
  }

  static String displaySoundLabel(
    String? sound, {
    Map<String, String>? customLabels,
    String defaultBuiltIn = soundDefault,
  }) {
    final s = (sound == null || sound.trim().isEmpty) ? defaultBuiltIn : sound.trim();
    if (customLabels != null && customLabels.containsKey(s)) {
      return customLabels[s]!;
    }
    final l10n = AppStrings.current;
    if (s == soundDefault) return l10n.soundDefaultLabel;
    if (s == soundUrgent) return l10n.soundUrgentLabel;
    if (s == soundMessage) return l10n.soundLightLabel;
    if (isCustomUri(s)) return l10n.soundCustomLabel;
    return s;
  }

  static bool isBuiltInSound(String resourceName) =>
      builtInSounds.contains(resourceName);
}
