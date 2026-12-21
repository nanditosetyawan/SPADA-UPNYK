import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../constants/app_constants.dart';

/// Inisialisasi dan migrasi SQLite `webvault.db`.
class AppDatabase {
  AppDatabase({
    String? pathOverride,
    Future<Database> Function(String path)? databaseOpener,
    Future<String> Function()? databasesPathResolver,
  })  : _pathOverride = pathOverride,
        _databaseOpener = databaseOpener,
        _databasesPathResolver = databasesPathResolver;

  final String? _pathOverride;
  final Future<Database> Function(String path)? _databaseOpener;
  final Future<String> Function()? _databasesPathResolver;
  Database? _db;
  Future<Database>? _opening;

  bool get isOpen => _db?.isOpen ?? false;

  String? get databaseDirectory {
    final db = _db;
    if (db == null || !db.isOpen) return null;
    try {
      return p.dirname(db.path);
    } catch (_) {
      return null;
    }
  }

  static const String tableSiteProfiles = 'site_profiles';
  static const String tableNotificationRules = 'notification_rules';
  static const String tableSeenNotifications = 'seen_notifications';
  static const String tableSessionLogs = 'session_logs';
  static const String tableProxyProfiles = 'proxy_profiles';
  static const String tableSiteCourses = 'site_courses';
  static const String tableCourseItems = 'course_items';
  static const String tableAttendanceSessions = 'attendance_sessions';
  static const String tableAttendanceSchedules = 'attendance_schedules';
  static const String tableCustomSounds = 'custom_sounds';
  static const String tablePowerHourlyBuckets = 'power_hourly_buckets';
  static const String tablePowerKernelSnapshots = 'power_kernel_snapshots';
  static const String tableNotificationInbox = 'notification_inbox';
  static const String tablePendingBackupAlarms = 'pending_backup_alarms';

  Future<Database> get database {
    final existing = _db;
    if (existing != null && existing.isOpen) return Future.value(existing);
    return _opening ??= _open().whenComplete(() => _opening = null);
  }

  Future<Database> _open() async {
    final path = _pathOverride ??
        p.join(
          await (_databasesPathResolver?.call() ?? getDatabasesPath()),
          AppConstants.databaseName,
        );
    final opener = _databaseOpener;
    final db = opener != null
        ? await opener(path)
        : await openDatabase(
            path,
            version: AppConstants.databaseVersion,
            onConfigure: _onConfigure,
            onCreate: _onCreate,
            onUpgrade: _onUpgrade,
          );
    _db = db;
    return db;
  }

  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    // Aktifkan WAL & tuning flash Android secara aman; setiap PRAGMA dibungkus
    // try/catch agar tetap kompatibel dengan wrapper/mock database pengujian.
    for (final pragma in const <String>[
      'PRAGMA journal_mode = WAL',
      'PRAGMA synchronous = NORMAL',
      'PRAGMA temp_store = MEMORY',
      'PRAGMA cache_size = -4000',
      'PRAGMA mmap_size = 16777216',
    ]) {
      try {
        await db.rawQuery(pragma);
      } catch (_) {}
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    final batch = db.batch();
    for (final statement in _createStatements) {
      batch.execute(statement);
    }
    await batch.commit(noResult: true);
  }

  /// Migrasi bertahap. Tambahkan entri baru untuk setiap kenaikan versi,
  /// kunci = versi tujuan.
  static final Map<int, List<String>> _migrations = <int, List<String>>{
    2: _v2Statements,
    3: _v3Statements,
    4: _v4Statements,
    5: _v5Statements,
    6: _v6Statements,
    7: _v7Statements,
    8: _v8Statements,
    9: _v9Statements,
  };

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    for (var v = oldVersion + 1; v <= newVersion; v++) {
      final statements = _migrations[v];
      if (statements == null) continue;
      for (final s in statements) {
        await db.execute(s);
      }
    }
  }

  /// Membuka ulang referensi SQLite (mis. saat pemulihan error database tertutup).
  Future<Database> reopen() async {
    _db = null;
    return database;
  }

  Future<void> close({bool force = false}) async {
    final db = _db;
    _db = null;
    // SqflitePlugin berbagi singleInstance databaseId antar-FlutterEngine dalam
    // satu proses Android. Hanya tutup handle fisik bila force atau pathOverride (test).
    if ((force || _pathOverride != null) && db != null && db.isOpen) {
      await db.close();
    }
  }

  static const List<String> _createStatements = <String>[
    '''
CREATE TABLE proxy_profiles (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  scheme TEXT NOT NULL,
  host TEXT NOT NULL,
  port INTEGER NOT NULL,
  requires_auth INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
)''',
    '''
CREATE TABLE site_profiles (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  base_url TEXT NOT NULL,
  login_url_pattern TEXT NOT NULL,
  username_selector TEXT NOT NULL,
  password_selector TEXT NOT NULL,
  submit_selector TEXT NOT NULL,
  totp_selector TEXT,
  user_agent TEXT NOT NULL,
  keep_alive_url TEXT NOT NULL,
  keep_alive_interval_sec INTEGER NOT NULL DEFAULT 480,
  notification_mode TEXT NOT NULL DEFAULT 'js_api',
  notification_endpoint TEXT,
  notification_http_method TEXT DEFAULT 'GET',
  notification_json_mapping TEXT,
  notification_dom_selector TEXT,
  notification_poll_interval_sec INTEGER NOT NULL DEFAULT 45,
  custom_userscript TEXT,
  proxy_profile_id TEXT REFERENCES proxy_profiles(id) ON DELETE SET NULL,
  auth_status TEXT NOT NULL DEFAULT 'UNKNOWN',
  is_active INTEGER NOT NULL DEFAULT 1,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
)''',
    '''
CREATE TABLE notification_rules (
  id TEXT PRIMARY KEY,
  site_id TEXT NOT NULL REFERENCES site_profiles(id) ON DELETE CASCADE,
  rule_name TEXT NOT NULL,
  keyword_pattern TEXT NOT NULL,
  match_target TEXT NOT NULL DEFAULT 'both',
  channel_base_id TEXT NOT NULL,
  channel_version INTEGER NOT NULL DEFAULT 1,
  sound_resource_name TEXT NOT NULL,
  vibration_pattern TEXT,
  priority INTEGER NOT NULL DEFAULT 0,
  is_enabled INTEGER NOT NULL DEFAULT 1
)''',
    '''
CREATE TABLE seen_notifications (
  hash_id TEXT PRIMARY KEY,
  site_id TEXT NOT NULL REFERENCES site_profiles(id) ON DELETE CASCADE,
  external_id TEXT,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  target_url TEXT,
  seen_at INTEGER NOT NULL
)''',
    'CREATE INDEX idx_seen_site_time ON seen_notifications(site_id, seen_at DESC)',
    '''
CREATE TABLE session_logs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  site_id TEXT NOT NULL REFERENCES site_profiles(id) ON DELETE CASCADE,
  event_type TEXT NOT NULL,
  http_status INTEGER,
  message TEXT NOT NULL,
  created_at INTEGER NOT NULL
)''',
    'CREATE INDEX idx_logs_site_time ON session_logs(site_id, created_at DESC)',
    ..._v2Statements,
    ..._v3Statements,
    ..._v4Statements,
    ..._v5Statements,
    ..._v6Statements,
    ..._v7Statements,
    ..._v8Statements,
    ..._v9Statements,
  ];

  static const List<String> _v9Statements = <String>[
    'ALTER TABLE notification_inbox ADD COLUMN expires_at INTEGER NOT NULL DEFAULT 0',
    'CREATE INDEX IF NOT EXISTS idx_inbox_site_expires ON notification_inbox(site_id, expires_at ASC)',
    "UPDATE notification_inbox SET body = REPLACE(body, ' • Deteksi SPADA.', '.') WHERE origin != 'spada_official'",
    "UPDATE notification_inbox SET body = REPLACE(body, ' • Deteksi SPADA', '') WHERE origin != 'spada_official'",
    "UPDATE notification_inbox SET body = REPLACE(body, ' • ', ', ') WHERE origin != 'spada_official'",
    "UPDATE pending_backup_alarms SET body = REPLACE(body, ' • Deteksi SPADA.', '.')",
    "UPDATE pending_backup_alarms SET body = REPLACE(body, ' • Deteksi SPADA', '')",
    "UPDATE pending_backup_alarms SET body = REPLACE(body, ' • ', ', ')",
  ];

  static const List<String> _v8Statements = <String>[
    '''
CREATE TABLE IF NOT EXISTS pending_backup_alarms (
  alarm_id INTEGER PRIMARY KEY,
  site_id TEXT NOT NULL REFERENCES site_profiles(id) ON DELETE CASCADE,
  category TEXT NOT NULL,
  course_id TEXT,
  course_name TEXT,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  target_url TEXT,
  trigger_at_ms INTEGER NOT NULL
)''',
    'CREATE INDEX IF NOT EXISTS idx_pending_alarms_site_time ON pending_backup_alarms(site_id, trigger_at_ms ASC)',
  ];

  static const List<String> _v7Statements = <String>[
    '''
CREATE TABLE IF NOT EXISTS notification_inbox (
  id TEXT PRIMARY KEY,
  site_id TEXT NOT NULL REFERENCES site_profiles(id) ON DELETE CASCADE,
  origin TEXT NOT NULL,
  category TEXT NOT NULL,
  external_id TEXT NOT NULL,
  cmid TEXT,
  course_id TEXT,
  course_name TEXT,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  target_url TEXT,
  remote_notification_id INTEGER,
  is_read INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  received_at INTEGER NOT NULL
)''',
    'CREATE UNIQUE INDEX IF NOT EXISTS idx_inbox_site_ext ON notification_inbox(site_id, external_id)',
    'CREATE INDEX IF NOT EXISTS idx_inbox_site_time ON notification_inbox(site_id, created_at DESC)',
    'CREATE INDEX IF NOT EXISTS idx_inbox_site_read ON notification_inbox(site_id, is_read, created_at DESC)',
  ];

  static const List<String> _v6Statements = <String>[
    'ALTER TABLE course_items ADD COLUMN manual_completed INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE course_items ADD COLUMN can_toggle_completion INTEGER NOT NULL DEFAULT 0',
  ];

  static const List<String> _v5Statements = <String>[
    'ALTER TABLE site_courses ADD COLUMN course_image_url TEXT',
    'ALTER TABLE site_courses ADD COLUMN course_image_path TEXT',
    'ALTER TABLE site_courses ADD COLUMN course_category TEXT',
    'ALTER TABLE site_courses ADD COLUMN completion_progress INTEGER',
  ];

  static const List<String> _v4Statements = <String>[
    '''
CREATE TABLE IF NOT EXISTS power_hourly_buckets (
  bucket_hour_ms INTEGER PRIMARY KEY,
  keep_alive_reqs INTEGER NOT NULL DEFAULT 0,
  rest_poll_reqs INTEGER NOT NULL DEFAULT 0,
  academic_sync_cycles INTEGER NOT NULL DEFAULT 0,
  academic_http_reqs INTEGER NOT NULL DEFAULT 0,
  reauth_reqs INTEGER NOT NULL DEFAULT 0,
  reminder_evals INTEGER NOT NULL DEFAULT 0,
  work_cpu_ms INTEGER NOT NULL DEFAULT 0,
  rx_bytes INTEGER NOT NULL DEFAULT 0,
  tx_bytes INTEGER NOT NULL DEFAULT 0,
  wifi_events INTEGER NOT NULL DEFAULT 0,
  mobile_events INTEGER NOT NULL DEFAULT 0,
  watchdog_heartbeat_ms INTEGER NOT NULL DEFAULT 0,
  battery_mode TEXT NOT NULL DEFAULT 'saver'
)''',
    '''
CREATE TABLE IF NOT EXISTS power_kernel_snapshots (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  recorded_at INTEGER NOT NULL,
  boot_elapsed_ms INTEGER NOT NULL,
  proc_cpu_ms INTEGER NOT NULL,
  uid_rx_bytes INTEGER NOT NULL,
  uid_tx_bytes INTEGER NOT NULL,
  battery_pct REAL NOT NULL,
  charge_counter_uah INTEGER,
  current_ua INTEGER,
  is_charging INTEGER NOT NULL DEFAULT 0,
  pss_kb INTEGER NOT NULL DEFAULT 0,
  network_type TEXT NOT NULL DEFAULT 'none'
)''',
    'CREATE INDEX IF NOT EXISTS idx_power_snap_time ON power_kernel_snapshots(recorded_at DESC)',
  ];

  static const List<String> _v3Statements = <String>[
    '''
CREATE TABLE IF NOT EXISTS custom_sounds (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  uri TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL
)''',
    'ALTER TABLE site_courses ADD COLUMN material_sound TEXT',
    'ALTER TABLE site_courses ADD COLUMN deadline_sound TEXT',
  ];

  static const List<String> _v2Statements = <String>[
    '''
CREATE TABLE IF NOT EXISTS site_courses (
  id TEXT PRIMARY KEY,
  site_id TEXT NOT NULL REFERENCES site_profiles(id) ON DELETE CASCADE,
  remote_course_id INTEGER NOT NULL,
  shortname TEXT NOT NULL,
  fullname TEXT NOT NULL,
  semester_code TEXT,
  view_url TEXT NOT NULL,
  start_date INTEGER,
  end_date INTEGER,
  is_current_semester INTEGER NOT NULL DEFAULT 1,
  monitor_enabled INTEGER NOT NULL DEFAULT 1,
  attendance_cmid INTEGER,
  attendance_url TEXT,
  attendance_sound TEXT,
  attendance_lead_minutes INTEGER NOT NULL DEFAULT 5,
  baseline_synced_at INTEGER,
  last_synced_at INTEGER,
  UNIQUE(site_id, remote_course_id)
)''',
    'CREATE INDEX IF NOT EXISTS idx_courses_site_active ON site_courses(site_id, is_current_semester, monitor_enabled)',
    '''
CREATE TABLE IF NOT EXISTS course_items (
  id TEXT PRIMARY KEY,
  site_id TEXT NOT NULL REFERENCES site_profiles(id) ON DELETE CASCADE,
  course_id TEXT NOT NULL REFERENCES site_courses(id) ON DELETE CASCADE,
  remote_cmid TEXT NOT NULL,
  module_type TEXT NOT NULL,
  category TEXT NOT NULL,
  section_name TEXT,
  title TEXT NOT NULL,
  item_url TEXT,
  due_at INTEGER,
  is_submitted INTEGER NOT NULL DEFAULT 0,
  submission_status TEXT,
  reminded_5h_at INTEGER,
  reminded_closed_at INTEGER,
  first_seen_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  UNIQUE(site_id, remote_cmid)
)''',
    'CREATE INDEX IF NOT EXISTS idx_items_course_cat ON course_items(course_id, category)',
    'CREATE INDEX IF NOT EXISTS idx_items_due ON course_items(site_id, due_at)',
    '''
CREATE TABLE IF NOT EXISTS attendance_sessions (
  id TEXT PRIMARY KEY,
  site_id TEXT NOT NULL REFERENCES site_profiles(id) ON DELETE CASCADE,
  course_id TEXT NOT NULL REFERENCES site_courses(id) ON DELETE CASCADE,
  cmid TEXT NOT NULL,
  start_at INTEGER NOT NULL,
  end_at INTEGER NOT NULL,
  description TEXT NOT NULL,
  status_text TEXT,
  can_submit_now INTEGER NOT NULL DEFAULT 0,
  submit_url TEXT,
  reminded_lead_at INTEGER,
  reminded_open_at INTEGER,
  UNIQUE(course_id, start_at, end_at)
)''',
    'CREATE INDEX IF NOT EXISTS idx_att_sessions_time ON attendance_sessions(site_id, start_at, end_at)',
    '''
CREATE TABLE IF NOT EXISTS attendance_schedules (
  id TEXT PRIMARY KEY,
  site_id TEXT NOT NULL REFERENCES site_profiles(id) ON DELETE CASCADE,
  course_id TEXT NOT NULL REFERENCES site_courses(id) ON DELETE CASCADE,
  weekday INTEGER NOT NULL,
  start_minute INTEGER NOT NULL,
  end_minute INTEGER NOT NULL,
  lead_minutes INTEGER NOT NULL DEFAULT 5,
  label TEXT,
  is_enabled INTEGER NOT NULL DEFAULT 1,
  last_notified_date TEXT,
  last_open_notified_date TEXT
)''',
    'CREATE INDEX IF NOT EXISTS idx_att_sched_site ON attendance_schedules(site_id, weekday, is_enabled)',
  ];
}
