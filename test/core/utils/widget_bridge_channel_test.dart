import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/app.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/security/biometric_gate.dart';
import 'package:webvault/core/security/screen_security_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/theme_channel.dart';
import 'package:webvault/core/utils/app_icon_channel.dart';
import 'package:webvault/core/utils/widget_bridge_channel.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_inbox_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/app_shell.dart';
import 'package:webvault/presentation/screens/attendance_hub_screen.dart';
import 'package:webvault/presentation/screens/auth_lock_screen.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';

class _TestVault extends SecureVaultService {
  _TestVault(
    this._cfg, {
    int? lastUnlockedAtMs,
    int clockMs = 1700000000000,
    Completer<void>? readGate,
  })  : _lastUnlockedAtMs = lastUnlockedAtMs,
        _clockMs = clockMs,
        _readGate = readGate;

  AppSecurityConfig _cfg;
  int? _lastUnlockedAtMs;
  int _clockMs;
  Completer<void>? _readGate;

  @override
  int nowMs() => _clockMs;

  void advanceMs(int delta) => _clockMs += delta;

  set readGate(Completer<void>? gate) => _readGate = gate;

  @override
  Future<AppSecurityConfig> readSecurityConfig() async {
    final gate = _readGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    return _cfg;
  }

  @override
  Future<void> writeSecurityConfig(AppSecurityConfig config) async {
    _cfg = config;
  }

  @override
  Future<int?> readLastUnlockedAtMs() async => _lastUnlockedAtMs;

  @override
  Future<void> writeLastUnlockedAtMs(int value) async {
    _lastUnlockedAtMs = value;
  }

  @override
  Future<void> clearLastUnlockedAtMs() async {
    _lastUnlockedAtMs = null;
  }
}

class _FakeBiometricGate extends BiometricGate {
  _FakeBiometricGate({this.next = BiometricResult.cancelled});
  BiometricResult next;
  int calls = 0;

  @override
  Future<BiometricResult> authenticate({String reason = ''}) async {
    calls++;
    return next;
  }
}

class _NoopScreenSecurity extends ScreenSecurityChannel {
  @override
  Future<bool> restore({required bool globalFlagSecure}) async => true;
}

class _NoopThemeChannel extends ThemeChannel {
  @override
  Future<bool> setDarkMode(bool isDark) async => true;
}

class _StaticIconChannel extends AppIconChannel {
  @override
  Future<String?> getActiveIcon() async => AppIconCatalog.defaultId;
}

class _StubServiceStatusNotifier extends ServiceStatusNotifier {
  @override
  ServiceStatusState build() => const ServiceStatusState(
        isRunning: true,
        activeSiteCount: 1,
        notificationGranted: true,
        batteryOptimizationIgnored: true,
        exactAlarmGranted: true,
      );
}

class _StubSiteListNotifier extends SiteListNotifier {
  _StubSiteListNotifier(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> build() async => <SiteProfile>[_site];
}

class _FakeAcademicRepo implements AcademicRepository {
  _FakeAcademicRepo(this._course);
  final SiteCourse _course;

  @override
  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      <SiteCourse>[_course];

  @override
  Future<SiteCourse?> getCourseById(String courseId) async =>
      courseId == _course.id ? _course : null;

  @override
  Future<List<CourseTaskWithCourse>> getAllTasksForSite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async =>
      const <CourseTaskWithCourse>[];

  @override
  Future<List<AttendanceSessionWithCourse>> getAttendanceSessionsForSite(
    String siteId, {
    bool currentSemesterOnly = true,
    bool onlyMonitored = false,
  }) async =>
      const <AttendanceSessionWithCourse>[];

  @override
  Future<List<AttendanceScheduleWithCourse>> getAllEnabledSchedulesForSite(
    String siteId,
  ) async =>
      const <AttendanceScheduleWithCourse>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeSiteRepo implements SiteRepository {
  _FakeSiteRepo(this._site);
  final SiteProfile _site;

  @override
  Future<List<SiteProfile>> getAll() async => <SiteProfile>[_site];

  @override
  Future<SiteProfile?> getById(String id) async =>
      id == _site.id ? _site : null;

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async =>
      <String, dynamic>{'manualLogout': false, 'userid': '1'};

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeInboxRepo implements NotificationInboxRepository {
  @override
  Future<int> unreadCountForSite(String siteId) async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final site = SpadaPreset.createProfile(id: 'spada-widget-test')
      .copyWith(authStatus: AuthStatus.active);
  final course = SiteCourse(
    id: 'c-widget-1',
    siteId: site.id,
    remoteCourseId: 201,
    shortname: '261SI-A',
    fullname: 'Integrasi Aplikasi Korporasi SI-A (20261)',
    semesterCode: '20261',
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=201',
    baselineSyncedAt: 1700000000000,
  );

  group('WidgetBridgeChannel Snapshot Builder', () {
    test('buildSnapshotMap membersihkan seluruh data akademik saat logout / belum S&K', () {
      const nowMs = 1700000000000;
      final task = CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 1,
        item: CourseItem(
          id: 't1',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '10',
          moduleType: 'assign',
          category: CourseItemCategory.task,
          title: 'Tugas Rahasia Mahasiswa',
          dueAt: nowMs + 3600000,
          firstSeenAt: nowMs,
          updatedAt: nowMs,
        ),
      );
      final map = WidgetBridgeChannel.buildSnapshotMap(
        isLoggedIn: false,
        termsAccepted: true,
        languageCode: 'en',
        nowMs: nowMs,
        tasks: <CourseTaskWithCourse>[task],
        unreadInboxCount: 4,
      );

      expect(map['isLoggedIn'], isFalse);
      expect(map['termsAccepted'], isTrue);
      expect(map['languageCode'], 'en');
      expect(map['pendingTasksCount'], 0);
      expect(map['unreadInboxCount'], 0);
      expect(map['openAttendance'], isNull);
      expect(map['deadlines'], isEmpty);
      expect(map['schedules'], isEmpty);
    });

    test('buildSnapshotMap mengurutkan deadline, menghitung presensi %, & memfilter jadwal', () {
      const nowMs = 1700000000000;
      final upcomingNear = CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 2,
        item: CourseItem(
          id: 't-near',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '11',
          moduleType: 'assign',
          category: CourseItemCategory.task,
          title: 'Tugas Terdekat',
          dueAt: nowMs + 7200000,
          firstSeenAt: nowMs - 10000,
          updatedAt: nowMs,
        ),
      );
      final overdue = CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 2,
        item: CourseItem(
          id: 't-over',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '12',
          moduleType: 'assign',
          category: CourseItemCategory.task,
          title: 'Tugas Terlewat',
          dueAt: nowMs - 7200000,
          firstSeenAt: nowMs - 20000,
          updatedAt: nowMs,
        ),
      );
      final done = CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 2,
        item: CourseItem(
          id: 't-done',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '13',
          moduleType: 'assign',
          category: CourseItemCategory.task,
          title: 'Sudah Selesai',
          dueAt: nowMs + 3600000,
          isSubmitted: true,
          firstSeenAt: nowMs - 10000,
          updatedAt: nowMs,
        ),
      );

      final notMaterial = CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 2,
        item: CourseItem(
          id: 'm-1',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '14',
          moduleType: 'resource',
          category: CourseItemCategory.material,
          title: 'Slide Materi Pekan 6',
          dueAt: nowMs + 1800000,
          firstSeenAt: nowMs - 10000,
          updatedAt: nowMs,
        ),
      );

      final sessions = <AttendanceSessionWithCourse>[
        AttendanceSessionWithCourse(
          course: course,
          session: AttendanceSession(
            id: 's1',
            siteId: site.id,
            courseId: course.id,
            cmid: '30',
            startAt: nowMs - 86400000,
            endAt: nowMs - 82800000,
            description: 'Pertemuan 1',
            statusText: 'Present',
          ),
        ),
        AttendanceSessionWithCourse(
          course: course,
          session: AttendanceSession(
            id: 's2',
            siteId: site.id,
            courseId: course.id,
            cmid: '30',
            startAt: nowMs - 600000,
            endAt: nowMs + 3000000,
            description: 'Pertemuan 2',
            statusText: '?',
            canSubmitNow: true,
          ),
        ),
      ];
      final schedules = <AttendanceScheduleWithCourse>[
        AttendanceScheduleWithCourse(
          course: course,
          schedule: AttendanceSchedule(
            id: 'sch-1',
            siteId: site.id,
            courseId: course.id,
            weekday: DateTime.monday,
            startMinute: 9 * 60,
            endMinute: 10 * 60 + 40,
          ),
        ),
      ];

      final map = WidgetBridgeChannel.buildSnapshotMap(
        isLoggedIn: true,
        termsAccepted: true,
        languageCode: 'id',
        nowMs: nowMs,
        tasks: <CourseTaskWithCourse>[overdue, notMaterial, upcomingNear, done],
        sessions: sessions,
        schedules: schedules,
        unreadInboxCount: 3,
      );

      expect(map['isLoggedIn'], isTrue);
      expect(map['pendingTasksCount'], 2);
      expect(map['unreadInboxCount'], 3);
      expect(map['presentSessions'], 1);
      expect(map['totalElapsedSessions'], 2);
      expect(map['attendancePercent'], 50);

      final deadlines = map['deadlines']! as List<Object?>;
      expect(deadlines.length, 2);
      expect((deadlines[0]! as Map)['itemId'], 't-near');
      expect((deadlines[1]! as Map)['itemId'], 't-over');

      final open = map['openAttendance']! as Map<String, Object?>;
      expect(open['courseId'], course.id);
      expect(open['sessionTitle'], 'Pertemuan 2');

      final schedList = map['schedules']! as List<Object?>;
      expect(schedList.length, 1);
      final schedMap = schedList[0]! as Map<String, Object?>;
      expect(schedMap['attendedCount'], 1);
      expect(schedMap['totalSessions'], 2);
      expect(schedMap['doneToday'], isFalse);
      expect(schedMap['accentArgb'], isA<int>());
      expect((schedMap['accentArgb']! as int) != 0, isTrue);
    });

    test('buildSnapshotMap menandai doneToday=true & memberi warna kategori per matkul berbeda', () {
      final todayMidday = DateTime(2026, 10, 12, 11, 30);
      final nowMs = todayMidday.millisecondsSinceEpoch;
      final courseB = SiteCourse(
        id: 'c-widget-2',
        siteId: site.id,
        remoteCourseId: 202,
        shortname: '261SI-B',
        fullname: 'Audit Sistem Informasi SI-B (20261)',
        semesterCode: '20261',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=202',
        baselineSyncedAt: 1700000000000,
      );

      final sessions = <AttendanceSessionWithCourse>[
        AttendanceSessionWithCourse(
          course: course,
          session: AttendanceSession(
            id: 's-today-1',
            siteId: site.id,
            courseId: course.id,
            cmid: '31',
            startAt: DateTime(2026, 10, 12, 8, 0).millisecondsSinceEpoch,
            endAt: DateTime(2026, 10, 12, 9, 40).millisecondsSinceEpoch,
            description: 'Pertemuan Hari Ini',
            statusText: 'Present',
          ),
        ),
        AttendanceSessionWithCourse(
          course: courseB,
          session: AttendanceSession(
            id: 's-yesterday-2',
            siteId: site.id,
            courseId: courseB.id,
            cmid: '32',
            startAt: DateTime(2026, 10, 11, 10, 0).millisecondsSinceEpoch,
            endAt: DateTime(2026, 10, 11, 11, 40).millisecondsSinceEpoch,
            description: 'Pertemuan Kemarin',
            statusText: 'Present',
          ),
        ),
      ];

      final schedules = <AttendanceScheduleWithCourse>[
        AttendanceScheduleWithCourse(
          course: course,
          schedule: AttendanceSchedule(
            id: 'sch-a',
            siteId: site.id,
            courseId: course.id,
            weekday: todayMidday.weekday,
            startMinute: 8 * 60,
            endMinute: 9 * 60 + 40,
          ),
        ),
        AttendanceScheduleWithCourse(
          course: courseB,
          schedule: AttendanceSchedule(
            id: 'sch-b',
            siteId: site.id,
            courseId: courseB.id,
            weekday: todayMidday.weekday,
            startMinute: 13 * 60,
            endMinute: 14 * 60 + 40,
          ),
        ),
      ];

      final map = WidgetBridgeChannel.buildSnapshotMap(
        isLoggedIn: true,
        termsAccepted: true,
        languageCode: 'id',
        nowMs: nowMs,
        sessions: sessions,
        schedules: schedules,
      );

      final schedList = (map['schedules']! as List<Object?>).cast<Map<String, Object?>>();
      expect(schedList.length, 2);
      expect(schedList[0]['courseId'], course.id);
      expect(schedList[0]['doneToday'], isTrue);
      expect(schedList[0]['hasSpadaSessions'], isTrue);
      expect(schedList[1]['courseId'], courseB.id);
      expect(schedList[1]['doneToday'], isFalse);
      expect(schedList[1]['hasSpadaSessions'], isTrue);
      expect(schedList[0]['accentArgb'], isNot(equals(schedList[1]['accentArgb'])));

      final exportedSessions =
          (map['sessions']! as List<Object?>).cast<Map<String, Object?>>();
      expect(exportedSessions.length, 2);
      expect(exportedSessions.first['done'], isTrue);
    });

    test(
      'buildSnapshotMap mengecualikan sesi lampau yg sudah selesai & membedakan matkul tanpa modul presensi SPADA',
      () {
        final today = DateTime(2026, 12, 21, 10, 0);
        final nowMs = today.millisecondsSinceEpoch;
        final finishedCourse = course;
        final activeCourse = SiteCourse(
          id: 'c-active-today',
          siteId: site.id,
          remoteCourseId: 301,
          shortname: '261SI-C',
          fullname: 'Praktikum Aktif SI-C (20261)',
          semesterCode: '20261',
          viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=301',
          attendanceUrl: 'https://spada.upnyk.ac.id/mod/attendance/view.php?id=88',
          baselineSyncedAt: nowMs - 10000,
        );
        final manualOnlyCourse = SiteCourse(
          id: 'c-manual-only',
          siteId: site.id,
          remoteCourseId: 302,
          shortname: '261SI-D',
          fullname: 'Seminar Manual SI-D (20261)',
          semesterCode: '20261',
          viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=302',
          baselineSyncedAt: nowMs - 10000,
        );

        final sessions = <AttendanceSessionWithCourse>[
          // Sesi 14 hari lalu: matkul sudah selesai semua presensinya.
          AttendanceSessionWithCourse(
            course: finishedCourse,
            session: AttendanceSession(
              id: 's-old',
              siteId: site.id,
              courseId: finishedCourse.id,
              cmid: '40',
              startAt: today
                  .subtract(const Duration(days: 14))
                  .millisecondsSinceEpoch,
              endAt: today
                  .subtract(const Duration(days: 14))
                  .add(const Duration(hours: 2))
                  .millisecondsSinceEpoch,
              description: 'Pertemuan Terakhir',
              statusText: 'Present',
            ),
          ),
          // Sesi hari ini masih berlangsung/aktif.
          AttendanceSessionWithCourse(
            course: activeCourse,
            session: AttendanceSession(
              id: 's-active',
              siteId: site.id,
              courseId: activeCourse.id,
              cmid: '41',
              startAt: DateTime(2026, 12, 21, 13, 0).millisecondsSinceEpoch,
              endAt: DateTime(2026, 12, 21, 14, 40).millisecondsSinceEpoch,
              description: 'Pertemuan 16',
              statusText: '?',
            ),
          ),
        ];
        final schedules = <AttendanceScheduleWithCourse>[
          AttendanceScheduleWithCourse(
            course: finishedCourse,
            schedule: AttendanceSchedule(
              id: 'sch-fin',
              siteId: site.id,
              courseId: finishedCourse.id,
              weekday: DateTime.monday,
              startMinute: 8 * 60,
              endMinute: 9 * 60 + 40,
            ),
          ),
          AttendanceScheduleWithCourse(
            course: activeCourse,
            schedule: AttendanceSchedule(
              id: 'sch-act',
              siteId: site.id,
              courseId: activeCourse.id,
              weekday: DateTime.monday,
              startMinute: 13 * 60,
              endMinute: 14 * 60 + 40,
            ),
          ),
          AttendanceScheduleWithCourse(
            course: manualOnlyCourse,
            schedule: AttendanceSchedule(
              id: 'sch-man',
              siteId: site.id,
              courseId: manualOnlyCourse.id,
              weekday: DateTime.monday,
              startMinute: 15 * 60,
              endMinute: 16 * 60 + 40,
              label: 'Jadwal Manual',
            ),
          ),
        ];

        final map = WidgetBridgeChannel.buildSnapshotMap(
          isLoggedIn: true,
          termsAccepted: true,
          languageCode: 'en',
          nowMs: nowMs,
          sessions: sessions,
          schedules: schedules,
        );

        expect(map['languageCode'], 'en');
        final schedList =
            (map['schedules']! as List<Object?>).cast<Map<String, Object?>>();
        expect(schedList[0]['hasSpadaSessions'], isTrue);
        expect(schedList[1]['hasSpadaSessions'], isTrue);
        expect(schedList[2]['hasSpadaSessions'], isFalse);

        // Hanya sesi hari ini/terkini yg masuk daftar `sessions` (sesi 14 hari lalu tidak bocor).
        final exportedSessions =
            (map['sessions']! as List<Object?>).cast<Map<String, Object?>>();
        expect(exportedSessions.length, 1);
        expect(exportedSessions.single['courseId'], activeCourse.id);
      },
    );

    test('buildSnapshotMap menyertakan hingga 20 deadline aktif untuk ListView scrollable', () {
      const nowMs = 1700000000000;
      final manyTasks = <CourseTaskWithCourse>[
        for (var i = 0; i < 24; i++)
          CourseTaskWithCourse(
            course: course,
            pendingCountInCourse: 24,
            item: CourseItem(
              id: 't-$i',
              siteId: site.id,
              courseId: course.id,
              remoteCmid: '${100 + i}',
              moduleType: 'assign',
              category: CourseItemCategory.task,
              title: 'Tugas Scrollable #$i',
              dueAt: nowMs + (i + 1) * 3600000,
              firstSeenAt: nowMs,
              updatedAt: nowMs,
            ),
          ),
      ];

      final map = WidgetBridgeChannel.buildSnapshotMap(
        isLoggedIn: true,
        termsAccepted: true,
        languageCode: 'id',
        nowMs: nowMs,
        tasks: manyTasks,
      );

      final deadlines = map['deadlines']! as List<Object?>;
      expect(map['pendingTasksCount'], 24);
      expect(deadlines.length, 20);
      expect((deadlines.first! as Map)['itemId'], 't-0');
      expect((deadlines.last! as Map)['itemId'], 't-19');
    });

    test('publishSnapshotMap menulis JSON atomik & mengirim ke MethodChannel webvault/widget', () async {
      final tmpDir = Directory.systemTemp.createTempSync('spada_widget_bridge_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      String? capturedJson;
      const ch = MethodChannel('webvault/widget_unit');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'updateSnapshot') {
          capturedJson = (call.arguments as Map)['json'] as String?;
          return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ch, null);
      });

      final bridge = WidgetBridgeChannel(
        channel: ch,
        databasesPathResolver: () async => tmpDir.path,
      );

      await bridge.publishSnapshotMap(
        WidgetBridgeChannel.buildSnapshotMap(
          isLoggedIn: true,
          termsAccepted: true,
          languageCode: 'id',
          nowMs: 1700000000000,
          unreadInboxCount: 2,
        ),
      );

      expect(capturedJson, isNotNull);
      final diskFile = File('${tmpDir.path}/spada_widget_snapshot.json');
      expect(diskFile.existsSync(), isTrue);
      final parsed = jsonDecode(diskFile.readAsStringSync()) as Map<String, dynamic>;
      expect(parsed['unreadInboxCount'], 2);
      expect(parsed['isLoggedIn'], isTrue);
    });
  });

  group('Widget Lock-on-Entry & Navigation Keamanan', () {
    Widget buildHarness({
      required _TestVault vault,
      required AppSecurityConfig initialConfig,
      required _FakeBiometricGate bio,
      required WidgetBridgeChannel bridge,
    }) {
      return ProviderScope(
        overrides: [
          startupSplashEnabledProvider.overrideWithValue(false),
          initialSecurityConfigProvider.overrideWithValue(initialConfig),
          secureVaultProvider.overrideWithValue(vault),
          appSecurityConfigProvider.overrideWith((ref) async => initialConfig),
          biometricGateProvider.overrideWithValue(bio),
          screenSecurityChannelProvider.overrideWithValue(_NoopScreenSecurity()),
          themeChannelProvider.overrideWithValue(_NoopThemeChannel()),
          appIconChannelProvider.overrideWithValue(_StaticIconChannel()),
          widgetBridgeProvider.overrideWithValue(bridge),
          powerSnapshotLifecycleProvider.overrideWithValue(null),
          academicRepositoryProvider.overrideWithValue(_FakeAcademicRepo(course)),
          siteRepositoryProvider.overrideWithValue(_FakeSiteRepo(site)),
          notificationInboxRepositoryProvider.overrideWithValue(_FakeInboxRepo()),
          serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
          siteListProvider.overrideWith(() => _StubSiteListNotifier(site)),
          spadaSiteProvider.overrideWith((ref) async => site),
          spadaAccountProvider.overrideWith(
            (ref) async => SpadaAccountSnapshot(
              site: site,
              isLoggedIn: true,
              username: '124240000',
              displayName: 'Mahasiswa Uji',
              hasSavedCredentials: true,
            ),
          ),
          courseSummariesProvider.overrideWith(
            (ref, arg) async => <CourseSummary>[
              CourseSummary(
                course: course,
                totalTasks: 1,
                pendingTasks: 1,
                materialCount: 1,
                scheduleCount: 0,
              ),
            ],
          ),
          siteTasksProvider.overrideWith(
            (ref, arg) async => <CourseTaskWithCourse>[],
          ),
          siteSchedulesProvider.overrideWith(
            (ref, id) async => <AttendanceScheduleWithCourse>[],
          ),
          siteAttendanceSessionsProvider.overrideWith(
            (ref, id) async => <AttendanceSessionWithCourse>[],
          ),
          unreadInboxCountProvider.overrideWith((ref, id) async => 0),
        ],
        child: const WebVaultApp(),
      );
    }

    testWidgets(
      'Cold start dari klik widget saat sesi terkunci: tahan di AuthLockScreen, baru buka target setelah PIN/biometrik lolos',
      (tester) async {
        const ch = MethodChannel('webvault/widget_lock_test');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ch, (call) async {
          if (call.method == 'getInitialAction') {
            return <String, Object?>{'action': 'open_deadlines'};
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(ch, null);
        });

        const cfg = AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
          biometricEnabled: true,
          autoLockTimeoutSec: 600,
        );
        // Sesi sudah melewati 10 menit (lastUnlockedAtMs = 15 menit lalu).
        final vault = _TestVault(
          cfg,
          clockMs: 1700000000000,
          lastUnlockedAtMs: 1700000000000 - 900000,
        );
        final bio = _FakeBiometricGate(next: BiometricResult.cancelled);
        final bridge = WidgetBridgeChannel(channel: ch);

        await tester.pumpWidget(
          buildHarness(
            vault: vault,
            initialConfig: cfg,
            bio: bio,
            bridge: bridge,
          ),
        );
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        // AuthLockScreen tampil, CoursesScreen (Deadline Prioritas) BELUM terbuka!
        expect(find.byType(AuthLockScreen), findsOneWidget);
        expect(find.byType(CoursesScreen), findsNothing);

        // Sekarang user berhasil membuka kunci biometrik/PIN.
        bio.next = BiometricResult.success;
        await tester.tap(find.text('Buka Kunci'));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(find.byType(AuthLockScreen), findsNothing);
        expect(find.byType(CoursesScreen), findsOneWidget);
      },
    );

    testWidgets(
      'Warm resume dari klik widget saat masih di grace window (<10m): langsung pindah ke tab Presensi tanpa minta kunci',
      (tester) async {
        const ch = MethodChannel('webvault/widget_warm_test');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ch, (call) async => null);
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(ch, null);
        });

        const cfg = AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
          biometricEnabled: true,
          autoLockTimeoutSec: 600,
        );
        final vault = _TestVault(
          cfg,
          clockMs: 1700000000000,
          lastUnlockedAtMs: 1700000000000 - 60000,
        );
        final bio = _FakeBiometricGate(next: BiometricResult.success);
        final bridge = WidgetBridgeChannel(channel: ch);

        await tester.pumpWidget(
          buildHarness(
            vault: vault,
            initialConfig: cfg,
            bio: bio,
            bridge: bridge,
          ),
        );
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        // Unlock awal -> Home tab (0).
        expect(find.byType(AppShell), findsOneWidget);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(AppShell)),
        );
        expect(container.read(spadaTabProvider), 0);

        // Simulasikan pindah ke Homescreen (resumed -> inactive -> hidden -> paused)
        // selama 2 menit (< 10 menit), lalu ketuk widget Presensi.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        vault.advanceMs(120000);

        // Kirim onWidgetAction tepat sebelum resumed (seperti onNewIntent Android).
        final encoded = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onWidgetAction', <String, Object?>{
            'action': 'open_attendance',
          }),
        );
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          ch.name,
          encoded,
          (_) {},
        );
        await tester.pump();

        // Masih di Home selama pausedAt belum di-clear oleh resumed.
        expect(container.read(spadaTabProvider), 0);

        // Now Android onResume runs (paused -> hidden -> inactive -> resumed).
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(find.byType(AuthLockScreen), findsNothing);
        expect(container.read(spadaTabProvider), 1);
        expect(find.byType(AttendanceHubScreen), findsOneWidget);
      },
    );

    testWidgets(
      'Warm resume dari klik widget setelah melewati timeout (>=10m): wajib tampil AuthLockScreen dahulu sebelum pindah ke Presensi',
      (tester) async {
        const ch = MethodChannel('webvault/widget_relock_test');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ch, (call) async => null);
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(ch, null);
        });

        const cfg = AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
          biometricEnabled: true,
          autoLockTimeoutSec: 600,
        );
        final vault = _TestVault(
          cfg,
          clockMs: 1700000000000,
          lastUnlockedAtMs: 1700000000000 - 30000,
        );
        final bio = _FakeBiometricGate(next: BiometricResult.success);
        final bridge = WidgetBridgeChannel(channel: ch);

        await tester.pumpWidget(
          buildHarness(
            vault: vault,
            initialConfig: cfg,
            bio: bio,
            bridge: bridge,
          ),
        );
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        final container = ProviderScope.containerOf(
          tester.element(find.byType(AppShell)),
        );

        // Paused selama 15 menit (>= 600 detik).
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        vault.advanceMs(900000);

        // Ketuk widget Presensi (onNewIntent datang lebih dulu).
        final encoded = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onWidgetAction', <String, Object?>{
            'action': 'open_attendance',
          }),
        );
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          ch.name,
          encoded,
          (_) {},
        );
        await tester.pump();

        // Resumed: grace window habis -> AuthLockScreen langsung muncul,
        // tab BELUM berpindah sebelum kunci dibuka!
        bio.next = BiometricResult.cancelled;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(find.byType(AuthLockScreen), findsOneWidget);
        expect(container.read(spadaTabProvider), 0);

        // Sekarang kunci dibuka -> langsung mendarat ke tab Presensi (1)!
        bio.next = BiometricResult.success;
        await tester.tap(find.text('Buka Kunci'));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(find.byType(AuthLockScreen), findsNothing);
        expect(container.read(spadaTabProvider), 1);
      },
    );

    testWidgets(
      'Warm resume + onWidgetAction saat readSecurityConfig masih tertunda: tab tetap tertahan sampai AuthLockScreen muncul',
      (tester) async {
        const ch = MethodChannel('webvault/widget_relock_race_test');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ch, (call) async => null);
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(ch, null);
        });

        const cfg = AppSecurityConfig(
          termsAccepted: true,
          preLoginTutorialDone: true,
          postLoginTutorialDone: true,
          biometricEnabled: true,
          autoLockTimeoutSec: 600,
        );
        final vault = _TestVault(
          cfg,
          clockMs: 1700000000000,
          lastUnlockedAtMs: 1700000000000 - 30000,
        );
        final bio = _FakeBiometricGate(next: BiometricResult.success);
        final bridge = WidgetBridgeChannel(channel: ch);

        await tester.pumpWidget(
          buildHarness(
            vault: vault,
            initialConfig: cfg,
            bio: bio,
            bridge: bridge,
          ),
        );
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        final container = ProviderScope.containerOf(
          tester.element(find.byType(AppShell)),
        );
        expect(container.read(spadaTabProvider), 0);

        // Masuk ke background selama 15 menit.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        vault.advanceMs(900000);

        // Tahan pembacaan Keystore agar mensimulasikan jeda async saat resume.
        final slowRead = Completer<void>();
        vault.readGate = slowRead;
        bio.next = BiometricResult.cancelled;

        // Resumed terjadi lebih dulu dari onNewIntent, saat readSecurityConfig masih menunggu.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();

        final encoded = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onWidgetAction', <String, Object?>{
            'action': 'open_attendance',
          }),
        );
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          ch.name,
          encoded,
          (_) {},
        );
        await tester.pump();

        // Kritis: tab Presensi tidak boleh terbuka selama cek relock Keystore belum selesai!
        expect(container.read(spadaTabProvider), 0);

        // Setelah pembacaan Keystore selesai -> AuthLockScreen langsung mengunci aplikasi.
        slowRead.complete();
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.byType(AuthLockScreen), findsOneWidget);
        expect(container.read(spadaTabProvider), 0);

        // Setelah kunci dibuka -> mendarat ke tab Presensi (1).
        bio.next = BiometricResult.success;
        await tester.tap(find.text('Buka Kunci'));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.byType(AuthLockScreen), findsNothing);
        expect(container.read(spadaTabProvider), 1);
      },
    );
  });
}
