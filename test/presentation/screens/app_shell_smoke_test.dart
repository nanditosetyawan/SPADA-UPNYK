import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/course_summary.dart';
import 'package:webvault/data/models/power_telemetry.dart';
import 'package:webvault/data/models/session_log_entry.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/session_log_repository.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/providers/service_status_provider.dart';
import 'package:webvault/presentation/providers/site_list_provider.dart';
import 'package:webvault/presentation/providers/spada_session_provider.dart';
import 'package:webvault/presentation/screens/app_shell.dart';
import 'package:webvault/presentation/screens/attendance_hub_screen.dart';
import 'package:webvault/presentation/screens/courses_screen.dart';
import 'package:webvault/presentation/screens/home_screen.dart';
import 'package:webvault/presentation/screens/profile_screen.dart';
import 'package:webvault/presentation/screens/services_hub_screen.dart';
import 'package:webvault/presentation/screens/session_logs_screen.dart';
import 'package:webvault/presentation/screens/settings_screen.dart';
import 'package:webvault/presentation/widgets/app_icon.dart';
import 'package:webvault/presentation/widgets/course_banner_card.dart';
import 'package:webvault/presentation/widgets/floating_dynamic_island_navbar.dart';
import 'package:webvault/presentation/widgets/priority_deadline_card.dart';
import 'package:webvault/presentation/widgets/soft_bounce_refresh.dart';
import 'package:webvault/presentation/widgets/soft_components.dart';
import 'package:webvault/presentation/widgets/spada_auth_dialogs.dart';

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

class _StubSessionLogRepo implements SessionLogRepository {
  _StubSessionLogRepo(this._rows);
  final List<SessionLogEntry> _rows;

  @override
  Future<List<SessionLogEntry>> getPage(
    String siteId, {
    int page = 0,
    int? pageSize,
  }) async =>
      page == 0 ? _rows : const <SessionLogEntry>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final site = SpadaPreset.createProfile(id: 'spada-test');
  final now = DateTime.now().millisecondsSinceEpoch;
  final course = SiteCourse(
    id: 'c1',
    siteId: site.id,
    remoteCourseId: 101,
    shortname: 'IF-261-IMK',
    fullname: 'Interaksi Manusia dan Komputer',
    semesterCode: '20261',
    viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=101',
    baselineSyncedAt: now,
  );
  final task = CourseTaskWithCourse(
    course: course,
    pendingCountInCourse: 1,
    item: CourseItem(
      id: 'item1',
      siteId: site.id,
      courseId: course.id,
      remoteCmid: '5001',
      moduleType: 'assign',
      category: CourseItemCategory.task,
      title: 'Laporan Usability Testing',
      dueAt: now + const Duration(hours: 3).inMilliseconds,
      firstSeenAt: now - 3600000,
      updatedAt: now,
    ),
  );
  final summary = CourseSummary(
    course: course,
    totalTasks: 2,
    pendingTasks: 1,
    materialCount: 4,
    scheduleCount: 1,
    nextDueAt: task.item.dueAt,
    nextDueTitle: task.item.title,
  );
  final session = AttendanceSessionWithCourse(
    course: course,
    session: AttendanceSession(
      id: 'att-1',
      siteId: site.id,
      courseId: course.id,
      cmid: '888',
      startAt: now - 3600000,
      endAt: now + 3600000,
      description: 'Pertemuan 4',
      statusText: 'Present',
      canSubmitNow: false,
    ),
  );
  final schedule = AttendanceScheduleWithCourse(
    course: course,
    schedule: AttendanceSchedule(
      id: 'sched-1',
      siteId: site.id,
      courseId: course.id,
      weekday: DateTime.monday,
      startMinute: 8 * 60,
      endMinute: 9 * 60 + 40,
      leadMinutes: 5,
    ),
  );

  Widget buildTestApp({
    required bool loggedIn,
    String displayName = 'Dito Mahasiswa',
    Uint8List? avatarBytes,
  }) {
    final activeSite = site.copyWith(
      authStatus: loggedIn ? AuthStatus.active : AuthStatus.unknown,
    );
    final account = SpadaAccountSnapshot(
      site: activeSite,
      isLoggedIn: loggedIn,
      username: loggedIn ? '123220045' : null,
      displayName: loggedIn ? displayName : null,
      avatarBytes: avatarBytes,
      lastKeepAliveAt:
          loggedIn ? DateTime(2026, 12, 13, 22, 30).millisecondsSinceEpoch : null,
      hasSavedCredentials: loggedIn,
    );

    return ProviderScope(
      overrides: [
        powerSnapshotLifecycleProvider.overrideWithValue(null),
        serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
        siteListProvider.overrideWith(() => _StubSiteListNotifier(activeSite)),
        spadaSiteProvider.overrideWith((ref) async => activeSite),
        spadaAccountProvider.overrideWith((ref) async => account),
        appSecurityConfigProvider.overrideWith(
          (ref) async => const AppSecurityConfig(
            termsAccepted: true,
            preLoginTutorialDone: true,
            postLoginTutorialDone: true,
          ),
        ),
        courseSummariesProvider.overrideWith(
          (ref, arg) async => <CourseSummary>[summary],
        ),
        siteTasksProvider.overrideWith(
          (ref, arg) async => <CourseTaskWithCourse>[task],
        ),
        siteSchedulesProvider.overrideWith(
          (ref, id) async => <AttendanceScheduleWithCourse>[schedule],
        ),
        siteAttendanceSessionsProvider.overrideWith(
          (ref, id) async => <AttendanceSessionWithCourse>[session],
        ),
        powerReport24hProvider.overrideWith(
          (ref) async => const PowerReport24h(
            observedHours: 2.0,
            totalEstimatedMah: 1.45,
            estimatedBatteryPct: 0.03,
            batteryCapacityMah: 5000,
            capacityIsMeasured: true,
            projected24hMah: 17.4,
            projected24hPct: 0.35,
            cpuMah: 0.4,
            radioMah: 0.9,
            wakeLockFloorMah: 0.0,
            keepAliveReqs: 4,
            restPollReqs: 4,
            academicSyncCycles: 2,
            academicHttpReqs: 6,
            reminderEvals: 2,
            reauthReqs: 0,
            watchdogActiveHours: 0.0,
            wifiEvents: 6,
            mobileEvents: 0,
            effectiveCpuMs: 2500,
            kernelDeltaCpuMs: 2500,
            appRxBytes: 24000,
            appTxBytes: 4000,
            kernelDeltaRxBytes: 24000,
            kernelDeltaTxBytes: 4000,
            deviceDischargePct: 2.0,
            deviceDischargeMah: 100.0,
            observedDischargeHours: 2.0,
            hourlySeries: <HourlyPowerPoint>[],
            liveSnapshot: null,
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child ?? const SizedBox.shrink(),
        ),
        home: const AppShell(),
      ),
    );
  }

  testWidgets('navigasi 4 tab lengkap & state Login saat belum masuk',
      (tester) async {
    await tester.pumpWidget(buildTestApp(loggedIn: false));
    await tester.pumpAndSettle();

    // Home tanpa burger & avatar, menampilkan Deadline Prioritas di luar kartu & tombol Lihat.
    expect(find.text('SPADA UPNYK'), findsOneWidget);
    expect(find.byIcon(Icons.menu), findsNothing);
    expect(find.byType(CircleAvatar), findsNothing);
    expect(find.text('Deadline Prioritas'), findsOneWidget);
    expect(find.text('Tugas Mendekati Tenggat'), findsNothing);
    expect(find.text('Laporan Usability Testing'), findsOneWidget);
    // Judul tugas tidak dipotong ellipsis dan menampilkan nama mata kuliah penuh.
    final taskTitleWidget = tester.widget<Text>(
      find.text('Laporan Usability Testing'),
    );
    expect(taskTitleWidget.maxLines, isNull);
    expect(taskTitleWidget.overflow, isNot(TextOverflow.ellipsis));
    // Gulir ke bawah untuk melihat seksi Mata Kuliah Aktif dalam kartu banner besar, tanpa badge blm/jadwal, & penghitung "1 Tersedia" warna biru non-tombol rata kanan.
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -380));
    await tester.pumpAndSettle();
    expect(find.text('Interaksi Manusia dan Komputer'), findsWidgets);
    expect(find.byType(CourseBannerCard), findsAtLeastNWidgets(1));
    expect(find.textContaining('blm'), findsNothing);
    expect(find.text('Semua Semester'), findsNothing);
    final countFinder = find.text('1 Tersedia');
    expect(countFinder, findsOneWidget);
    expect(
      find.ancestor(of: countFinder, matching: find.byType(TextButton)),
      findsNothing,
    );
    expect(
      tester.widget<Text>(countFinder).style?.color,
      AppColors.accentBlue,
    );
    final countRect = tester.getRect(countFinder);
    final headingRect = tester.getRect(find.text('Mata Kuliah Aktif'));
    expect(countRect.left, greaterThan(headingRect.right));
    expect((countRect.center.dy - headingRect.center.dy).abs(), lessThan(8));
    // Tab kanan bawah bertuliskan Login saat belum autentikasi.
    expect(find.text('Login'), findsOneWidget);

    // Pindah ke Menu 2: Presensi
    await tester.tap(find.text('Presensi').last);
    await tester.pumpAndSettle();
    expect(find.text('Presensi Kuliah'), findsOneWidget);
    expect(find.text('100%'), findsWidgets);
    // Jadwal Pengingat terpadu membungkus tiap matkul dalam SoftCard individual
    // beserta progres sesi hadir, tanpa seksi duplikat Presensi Per Mata Kuliah.
    final attendanceScroll = find.descendant(
      of: find.byType(AttendanceHubScreen),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Jadwal Pengingat'),
      250,
      scrollable: attendanceScroll.first,
    );
    await tester.drag(attendanceScroll.first, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(find.text('Presensi Per Mata Kuliah'), findsNothing);
    expect(find.textContaining('sesi hadir'), findsAtLeastNWidgets(1));
    expect(
      find.descendant(
        of: find.byType(AttendanceHubScreen),
        matching: find.byType(LinearProgressIndicator),
      ),
      findsAtLeastNWidgets(1),
    );
    expect(find.textContaining('1 jadwal'), findsNothing);

    // Pindah ke Menu 3: Layanan (langsung menampilkan grafik baterai, konsumsi, aktivitas, metrik, & Check Perangkat).
    await tester.tap(find.text('Layanan').last);
    await tester.pumpAndSettle();
    expect(find.text('Layanan'), findsWidgets);
    expect(find.textContaining('Auto-Cek'), findsNothing);
    expect(find.text('Setting Mesin & Notifikasi'), findsNothing);
    expect(find.text('Estimasi Konsumsi'), findsOneWidget);
    expect(find.text('Cek Tugas & Notif Sekarang'), findsNothing);
    final servicesScroll = find.descendant(
      of: find.byType(ServicesHubScreen),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Aktivitas Sinkronisasi & Request'),
      250,
      scrollable: servicesScroll.first,
    );
    expect(find.text('Aktivitas Sinkronisasi & Request'), findsOneWidget);
    expect(find.textContaining('24 Jam'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Check Perangkat'),
      250,
      scrollable: servicesScroll.first,
    );
    expect(find.text('Metrik Keras Perangkat & Kernel OS'), findsNothing);
    expect(find.text('Check Perangkat'), findsOneWidget);

    // Pindah ke Menu 4: Login (avatar user, Silahkan Login, tanpa badge Belum Login, tombol Masuk SPADA UPNYK + ikon login kiri).
    await tester.tap(find.text('Login').last);
    await tester.pumpAndSettle();
    expect(find.text('Silahkan Login'), findsOneWidget);
    expect(find.text('Belum Terhubung'), findsNothing);
    expect(find.text('Belum Login'), findsNothing);
    expect(find.text('Reset Batas Auto-Login'), findsNothing);
    expect(find.text('Masuk SPADA UPNYK'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is AppSvgIcon && w.asset == AppIcons.userAvatar,
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(PrimaryGradientButton, 'Masuk SPADA UPNYK'),
        matching: find.byWidgetPredicate(
          (w) => w is AppSvgIcon && w.asset == AppIcons.navLoginFill,
        ),
      ),
      findsOneWidget,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'gerbang belum login mencegah tembus ke CoursesScreen & menampilkan pop-up terpadu',
      (tester) async {
    await tester.pumpWidget(buildTestApp(loggedIn: false));
    await tester.pumpAndSettle();

    Future<void> expectUnifiedGateAndClose() async {
      expect(find.text('SPADA Belum Aktif'), findsOneWidget);
      expect(find.text('Silakan login terlebih dahulu'), findsOneWidget);
      expect(find.text('Login'), findsWidgets);
      expect(find.byType(CoursesScreen), findsNothing);
      await tester.tap(find.byType(MinimalDialogCloseButton));
      await tester.pumpAndSettle();
      expect(find.text('SPADA Belum Aktif'), findsNothing);
    }

    // 1. Tarik ke bawah di Home untuk memicu sinkronisasi SPADA -> pop-up gerbang.
    final homeScroll = find.descendant(
      of: find.byType(HomeScreen),
      matching: find.byType(CustomScrollView),
    );
    await tester.drag(homeScroll.first, const Offset(0, 180));
    await tester.pumpAndSettle();
    await expectUnifiedGateAndClose();

    // 2. Klik banner Portal Website (Matkul, Presensi, Auto-Cek telah dihapus).
    expect(find.text('Matkul'), findsNothing);
    expect(find.text('Auto-Cek'), findsNothing);
    await tester.tap(find.text('SPADA UPN Veteran Yogyakarta').first);
    await tester.pumpAndSettle();
    await expectUnifiedGateAndClose();

    // 3. Klik Lihat pada Deadline Prioritas (satu-satunya tombol Lihat di Home).
    expect(find.text('Lihat'), findsOneWidget);
    await tester.tap(find.text('Lihat').first);
    await tester.pumpAndSettle();
    await expectUnifiedGateAndClose();

    // 4. Seksi Mata Kuliah Aktif tampil langsung di Home tanpa tombol Lihat redundan.
    await tester.scrollUntilVisible(
      find.text('Mata Kuliah Aktif'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Mata Kuliah Aktif'), findsOneWidget);

    // 5. Pindah ke tab Presensi dan klik reload kanan atas -> pop-up sama.
    await tester.tap(find.text('Presensi').last);
    await tester.pumpAndSettle();
    final attReload = find.descendant(
      of: find.byType(AttendanceHubScreen),
      matching: find.byType(SoftCircleIconButton),
    );
    await tester.tap(attReload.first);
    await tester.pumpAndSettle();
    await expectUnifiedGateAndClose();

    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'menampilkan label Profile di navbar, profil tanpa NIM, avatar asli, & Logout di bawah saat login',
      (tester) async {
    final pngBytes = Uint8List.fromList(const <int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
      0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
      0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00,
      0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);

    await tester.pumpWidget(
      buildTestApp(
        loggedIn: true,
        displayName: 'Dito Pradana Putra Pratama Mahasiswa UPNYK',
        avatarBytes: pngBytes,
      ),
    );
    await tester.pumpAndSettle();

    // Navbar kanan atas menampilkan label "Profile" (bukan NIM).
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('123220045'), findsNothing);
    expect(find.text('Login'), findsNothing);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();

    expect(find.text('Profil Akun'), findsOneWidget);
    expect(find.text('Profil Akun SPADA'), findsNothing);
    expect(find.textContaining('Terakhir diperiksa:'), findsOneWidget);
    expect(
      find.text('Dito Pradana Putra Pratama Mahasiswa UPNYK'),
      findsOneWidget,
    );
    expect(find.text('123220045'), findsOneWidget);
    expect(find.text('Sesi Aktif'), findsNothing);
    expect(find.text('Buka Portal SPADA'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ProfileScreen),
        matching: find.byType(SoftBounceRefreshScrollView),
      ),
      findsOneWidget,
    );

    // Card Kredensial, card Setting (di atas Keamanan), dan card Keamanan tertutup default.
    expect(find.text('Kredensial'), findsOneWidget);
    expect(find.text('Simpan otomatis kredensial anda'), findsOneWidget);
    expect(find.text('Setting'), findsOneWidget);
    expect(find.text('Mesin & notifikasi'), findsOneWidget);
    expect(find.text('Keamanan'), findsOneWidget);
    expect(find.text('Lindungi data anda'), findsOneWidget);
    expect(find.text('Hemat'), findsNothing);
    expect(find.text('Kunci biometrik / PIN'), findsNothing);
    expect(find.text('Blokir tangkapan layar'), findsNothing);

    final settingTop = tester.getTopLeft(find.text('Setting')).dy;
    final securityTop = tester.getTopLeft(find.text('Keamanan')).dy;
    expect(settingTop, lessThan(securityTop));

    final profileTitleTop = tester.getTopLeft(find.text('Profil Akun')).dy;

    // Buka card Setting -> menavigasi ke halaman SettingsScreen terpisah (tanpa navbar, ketinggian sejajar).
    final profileScroll = find.descendant(
      of: find.byType(ProfileScreen),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Setting'),
      250,
      scrollable: profileScroll.first,
    );
    await tester.tap(find.text('Setting'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byType(FloatingDynamicIslandNavbar), findsNothing);
    final settingHeaderTop = tester
        .getTopLeft(
          find.descendant(
            of: find.byType(SoftSubPageHeader),
            matching: find.text('Setting'),
          ),
        )
        .dy;
    expect(settingHeaderTop, greaterThanOrEqualTo(profileTitleTop));
    expect(find.text('Mesin'), findsOneWidget);
    expect(find.text('Hemat'), findsOneWidget);
    expect(find.text('Sedang'), findsOneWidget);
    expect(find.text('Cepat'), findsOneWidget);
    expect(find.text('Agresif'), findsOneWidget);
    expect(find.text('Cek tiap 30 menit saat layar mati'), findsOneWidget);
    expect(find.text('Layanan aktif & cek tiap 10 menit'), findsOneWidget);
    expect(find.text('Aturan Suara Notifikasi'), findsNothing);
    expect(find.text('Uji Bunyi Notifikasi'), findsNothing);
    final settingsScroll = find.descendant(
      of: find.byType(SettingsScreen),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Notifikasi'),
      180,
      scrollable: settingsScroll.first,
    );
    expect(find.text('Notifikasi'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Log Sesi'),
      180,
      scrollable: settingsScroll.first,
    );
    expect(find.text('Izin Sistem'), findsOneWidget);
    expect(find.text('Log Sesi'), findsOneWidget);
    expect(find.textContaining('Wi-Fi'), findsNothing);

    // Kembali ke ProfileScreen lalu buka card Keamanan.
    await tester.tap(find.byType(SoftCircleIconButton).first);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsNothing);

    // Klik card Keamanan -> slide down membuka dua opsi tanpa deskripsi.
    await tester.scrollUntilVisible(
      find.text('Keamanan'),
      250,
      scrollable: profileScroll.first,
    );
    await tester.tap(find.text('Keamanan'));
    await tester.pumpAndSettle();
    expect(find.text('Kunci biometrik / PIN'), findsOneWidget);
    expect(find.text('Blokir tangkapan layar'), findsOneWidget);

    // Tombol Keluar Sesi berada di bagian paling bawah dan dapat digulir jelas di atas navbar.
    await tester.scrollUntilVisible(
      find.text('Keluar Sesi'),
      300,
      scrollable: profileScroll.first,
    );
    expect(find.text('Keluar Sesi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('layout bebas overflow pada layar sempit 300x640 di 4 tab',
      (tester) async {
    tester.view.physicalSize = const Size(300, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildTestApp(loggedIn: true));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Presensi').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Layanan').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Profile').last);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'pencarian Home menyembunyikan akses cepat & tenggat sehingga hasil naik ke atas',
      (tester) async {
    await tester.pumpWidget(buildTestApp(loggedIn: true));
    await tester.pumpAndSettle();

    expect(find.text('SPADA UPN Veteran Yogyakarta'), findsOneWidget);
    expect(find.text('Portal website'), findsOneWidget);
    expect(find.text('Deadline Prioritas'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Interaksi');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Hasil Pencarian (1)'), findsOneWidget);
    expect(find.text('Interaksi Manusia dan Komputer'), findsWidgets);
    expect(find.text('SPADA UPN Veteran Yogyakarta'), findsNothing);
    expect(find.text('Deadline Prioritas'), findsNothing);

    // Reset mengembalikan blok akses cepat & tenggat.
    await tester.tap(find.text('Reset'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('SPADA UPN Veteran Yogyakarta'), findsOneWidget);
    expect(find.text('Deadline Prioritas'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SessionLogsScreen memakai judul Log Sesi tanpa akhiran situs & memberi jarak waktu',
      (tester) async {
    final logRepo = _StubSessionLogRepo(<SessionLogEntry>[
      SessionLogEntry(
        id: 1,
        siteId: site.id,
        eventType: SessionEventType.keepAliveFail,
        httpStatus: 303,
        message: 'Sesi terputus saat keep-alive (HTTP 303).',
        createdAt: DateTime(2026, 12, 13, 23, 44).millisecondsSinceEpoch,
      ),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionLogRepositoryProvider.overrideWithValue(logRepo),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: SessionLogsScreen(site: site),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Log Sesi'), findsOneWidget);
    expect(find.textContaining('Log Sesi ·'), findsNothing);
    expect(find.text('KEEP_ALIVE_FAIL [HTTP 303]'), findsOneWidget);
    final labelRight =
        tester.getTopRight(find.text('KEEP_ALIVE_FAIL [HTTP 303]')).dx;
    final timeLeft = tester.getTopLeft(find.text('13/12 23:44:00')).dx;
    expect(timeLeft - labelRight, greaterThanOrEqualTo(8));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'pencarian tugas tampilkan semua hasil (>5) dengan PriorityDeadlineCard tanpa kotak kosong palsu & Back kembali ke beranda idle',
      (tester) async {
    final manyTasks = List<CourseTaskWithCourse>.generate(
      12,
      (i) => CourseTaskWithCourse(
        course: course,
        pendingCountInCourse: 12,
        item: CourseItem(
          id: 'ws-$i',
          siteId: site.id,
          courseId: course.id,
          remoteCmid: '${7000 + i}',
          moduleType: 'assign',
          category: CourseItemCategory.task,
          title: 'Worksheet ${i + 1} (Tugas Kelompok)',
          sectionName: 'Pertemuan ${i + 1}',
          dueAt: now + (i + 1) * 3600000,
          isSubmitted: i >= 9,
          manualCompleted: i == 8,
          firstSeenAt: now - 3600000,
          updatedAt: now,
        ),
      ),
    );
    final activeSite = site.copyWith(authStatus: AuthStatus.active);
    final account = SpadaAccountSnapshot(
      site: activeSite,
      isLoggedIn: true,
      username: '123220045',
      displayName: 'Dito Mahasiswa',
      hasSavedCredentials: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          powerSnapshotLifecycleProvider.overrideWithValue(null),
          serviceStatusProvider.overrideWith(_StubServiceStatusNotifier.new),
          siteListProvider.overrideWith(() => _StubSiteListNotifier(activeSite)),
          spadaSiteProvider.overrideWith((ref) async => activeSite),
          spadaAccountProvider.overrideWith((ref) async => account),
          appSecurityConfigProvider.overrideWith(
            (ref) async => const AppSecurityConfig(
              termsAccepted: true,
              preLoginTutorialDone: true,
              postLoginTutorialDone: true,
            ),
          ),
          courseSummariesProvider.overrideWith(
            (ref, arg) async => <CourseSummary>[summary],
          ),
          siteTasksProvider.overrideWith((ref, arg) async => manyTasks),
          siteSchedulesProvider.overrideWith(
            (ref, id) async => <AttendanceScheduleWithCourse>[schedule],
          ),
          siteAttendanceSessionsProvider.overrideWith(
            (ref, id) async => <AttendanceSessionWithCourse>[session],
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child ?? const SizedBox.shrink(),
          ),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Cari "worksheet": 0 matkul cocok, 12 tugas cocok.
    await tester.enterText(find.byType(TextField), 'worksheet');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Tidak boleh menampilkan kotak kosong palsu "Hasil Pencarian (0)" / "Tidak ada yang cocok".
    expect(find.text('Hasil Pencarian (0)'), findsNothing);
    expect(find.textContaining('Tidak ada yang cocok'), findsNothing);
    expect(find.text('Tugas Terkait (12)'), findsOneWidget);
    expect(find.text('Reset'), findsOneWidget);

    // Seluruh 12 tugas dirender sebagai PriorityDeadlineCard (tidak terpotong 5).
    expect(find.byType(PriorityDeadlineCard), findsAtLeastNWidgets(1));
    expect(find.text('Worksheet 1 (Tugas Kelompok)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Worksheet 12 (Tugas Kelompok)'),
      280,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Worksheet 12 (Tugas Kelompok)'), findsOneWidget);

    // Simulasikan tombol Back sistem / gestur slide Android saat sedang mencari:
    // Navigator.maybePop() mengembalikan true (= ditangani PopScope, TIDAK keluar
    // aplikasi) lalu membersihkan pencarian dan mengembalikan scroll ke beranda idle.
    final nav = Navigator.of(tester.element(find.byType(AppShell)));
    final handledBySearchPopScope = await nav.maybePop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(handledBySearchPopScope, isTrue);
    expect(find.text('SPADA UPN Veteran Yogyakarta'), findsOneWidget);
    expect(find.text('Deadline Prioritas'), findsOneWidget);
    expect(find.text('Tugas Terkait (12)'), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, isEmpty);

    // Back kedua dari beranda idle mengembalikan false (bubble ke OS untuk keluar).
    final handledWhenIdle = await nav.maybePop();
    await tester.pump();
    expect(handledWhenIdle, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'showAutoDismissSnackBar otomatis menghilang setelah 7 detik meski punya tombol Urungkan dan accessibleNavigation aktif',
      (tester) async {
    late ScaffoldMessengerState messenger;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(accessibleNavigation: true),
          child: child ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              messenger = ScaffoldMessenger.of(context);
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final timer = showAutoDismissSnackBar(
      messenger,
      duration: const Duration(seconds: 7),
      snackBar: SnackBar(
        content: const Text('"Worksheet 2" ditandai selesai di SPADA.'),
        action: SnackBarAction(
          label: 'Urungkan',
          onPressed: () {},
        ),
      ),
    );
    addTearDown(() => timer?.cancel());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('"Worksheet 2" ditandai selesai di SPADA.'), findsOneWidget);
    expect(find.text('Urungkan'), findsOneWidget);

    // Pada detik ke-6 masih tampil.
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('"Worksheet 2" ditandai selesai di SPADA.'), findsOneWidget);

    // Setelah melewati detik ke-7 otomatis tertutup bersih.
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('"Worksheet 2" ditandai selesai di SPADA.'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
