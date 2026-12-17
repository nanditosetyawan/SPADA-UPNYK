import 'package:flutter/services.dart';

/// Definisi satu varian ikon peluncur aplikasi SPADA UPNYK.
class AppIconOption {
  const AppIconOption({
    required this.id,
    required this.label,
    required this.assetPath,
    required this.isDark,
  });

  final String id;
  final String label;
  final String assetPath;
  final bool isDark;
}

/// Katalog resmi 8 ikon aplikasi yang selaras dengan `<activity-alias>` Android.
abstract final class AppIconCatalog {
  static const String defaultId = 'default';

  static const List<AppIconOption> all = <AppIconOption>[
    AppIconOption(
      id: 'default',
      label: 'Default',
      assetPath: 'assets/images/app_icons/app_icon_default.png',
      isDark: false,
    ),
    AppIconOption(
      id: 'dark',
      label: 'Gelap',
      assetPath: 'assets/images/app_icons/app_icon_dark.png',
      isDark: true,
    ),
    AppIconOption(
      id: 'lebaran',
      label: 'Lebaran',
      assetPath: 'assets/images/app_icons/app_icon_lebaran.png',
      isDark: false,
    ),
    AppIconOption(
      id: 'lebaran_dark',
      label: 'Lebaran Gelap',
      assetPath: 'assets/images/app_icons/app_icon_lebaran_dark.png',
      isDark: true,
    ),
    AppIconOption(
      id: 'christmas',
      label: 'Natal',
      assetPath: 'assets/images/app_icons/app_icon_christmas.png',
      isDark: false,
    ),
    AppIconOption(
      id: 'christmas_dark',
      label: 'Natal Gelap',
      assetPath: 'assets/images/app_icons/app_icon_christmas_dark.png',
      isDark: true,
    ),
    AppIconOption(
      id: 'imlek',
      label: 'Imlek',
      assetPath: 'assets/images/app_icons/app_icon_imlek.png',
      isDark: false,
    ),
    AppIconOption(
      id: 'imlek_dark',
      label: 'Imlek Gelap',
      assetPath: 'assets/images/app_icons/app_icon_imlek_dark.png',
      isDark: true,
    ),
  ];

  static bool isValidId(String? id) =>
      id != null && all.any((option) => option.id == id);

  static String normalizeId(String? id) =>
      isValidId(id) ? id! : defaultId;

  static AppIconOption byId(String? id) => all.firstWhere(
        (option) => option.id == id,
        orElse: () => all.first,
      );
}

/// Jembatan MethodChannel ke `AppIconManager.kt` untuk membaca dan mengubah
/// `<activity-alias>` ikon peluncur Android secara persisten.
class AppIconChannel {
  const AppIconChannel({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'webvault/app_icon';

  final MethodChannel _channel;

  /// Mengembalikan ID ikon aktif dari Android, atau `null` bila kanal native
  /// tidak tersedia (misalnya pada pengujian widget / non-Android).
  Future<String?> getActiveIcon() async {
    try {
      final raw = await _channel.invokeMethod<String>('getActiveIcon');
      if (raw == null || !AppIconCatalog.isValidId(raw)) return null;
      return raw;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Mengembalikan path berkas PNG lokal 192x192 dari ikon peluncur aktif
  /// untuk dipakai sebagai `largeIcon` notifikasi Android agar selalu mengikuti
  /// ikon aplikasi yang dipilih pengguna.
  Future<String?> getNotificationIconPath({String? iconId}) async {
    try {
      final raw = await _channel.invokeMethod<String>(
        'getNotificationIconPath',
        <String, Object?>{
          if (iconId != null && AppIconCatalog.isValidId(iconId))
            'iconId': iconId,
        },
      );
      if (raw == null || raw.isEmpty) return null;
      return raw;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Menerapkan ikon baru di peluncur Android.
  /// Mengembalikan `true` jika berhasil, `false` jika Android menolak,
  /// atau `null` jika berjalan tanpa kanal native (unit/widget test).
  Future<bool?> setActiveIcon(String iconId) async {
    if (!AppIconCatalog.isValidId(iconId)) return false;
    try {
      final applied = await _channel.invokeMethod<String>(
        'setActiveIcon',
        <String, Object?>{'iconId': iconId},
      );
      return applied == iconId;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return false;
    }
  }
}
