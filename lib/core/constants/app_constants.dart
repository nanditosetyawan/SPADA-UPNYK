/// Konstanta global aplikasi WebVault.
abstract final class AppConstants {
  static const String appName = 'SPADA UPNYK';

  // Database
  static const String databaseName = 'webvault.db';
  static const int databaseVersion = 9;

  // Sinkronisasi akademik Moodle/SPADA & pengingat deadline/presensi.
  static const Duration academicSyncInterval = Duration(minutes: 20);
  static const Duration academicSyncNightInterval = Duration(minutes: 60);
  static const Duration fullCourseScanInterval = Duration(minutes: 120);
  static const Duration fullCourseScanNightInterval = Duration(minutes: 240);
  static const Duration academicReminderCheckInterval = Duration(seconds: 30);
  static const Duration academicReminderMaxIdleInterval = Duration(minutes: 15);
  static const Duration deadlineLeadNoticeDuration = Duration(hours: 5);
  static const int defaultAttendanceLeadMinutes = 5;
  static const int defaultEcoJobIntervalMinutes = 30;

  // Method channel native (harus sama dengan MainActivity.kt).
  static const String secureChannelName = 'webvault/secure';
  static const String soundChannelName = 'webvault/sounds';
  static const String themeChannelName = 'webvault/theme';
  static const String widgetChannelName = 'webvault/widget';

  // Nama handler JavaScript bridge.
  static const String jsHandlerWebNotification = 'onWebNotification';
  static const String jsHandlerAuthExpired = 'onAuthExpired';

  // Default profil situs (hemat baterai & tetap jauh di bawah timeout sesi 2 jam).
  static const int defaultKeepAliveIntervalSec = 900;
  static const int defaultNotificationPollIntervalSec = 120;
  static const String defaultNotificationMode = 'js_api';
  static const String defaultHttpMethod = 'GET';

  // Jaringan.
  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 20);
  static const Duration sendTimeout = Duration(seconds: 15);
  static const Duration headlessReauthTimeout = Duration(seconds: 20);

  // Circuit breaker auto-login: maksimal 2 percobaan dalam jendela geser 60 detik.
  static const int circuitBreakerMaxAttempts = 2;
  static const Duration circuitBreakerWindow = Duration(seconds: 60);

  // Jitter interval ping: +/- 20% dari interval dasar.
  static const double jitterRatio = 0.2;

  // Retensi data.
  static const int sessionLogMaxRowsPerSite = 500;
  static const Duration seenNotificationRetention = Duration(days: 30);
  static const int logPageSize = 50;

  // Keamanan aplikasi & profil baterai Watchdog.
  static const int defaultAutoLockTimeoutSec = 600;
  static const bool defaultBiometricEnabled = false;
  static const bool defaultGlobalFlagSecure = false;
  static const String defaultBatteryMode = 'saver';
}
