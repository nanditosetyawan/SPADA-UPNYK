import 'package:flutter/material.dart';

/// Bahasa antarmuka aplikasi (`'id'` = Indonesia, `'en'` = English).
enum AppLanguage {
  id('id'),
  en('en');

  const AppLanguage(this.code);
  final String code;

  static AppLanguage parse(String? raw) =>
      (raw ?? '').trim().toLowerCase() == 'en'
          ? AppLanguage.en
          : AppLanguage.id;

  static String normalizeCode(String? raw) => parse(raw).code;
}

/// Kumpulan teks antarmuka aplikasi ringan bebas dependensi eksternal
/// (`flutter_localizations`/`intl`) agar ukuran APK tetap ramping tanpa
/// kehilangan tipe statis maupun pembaruan instan saat bahasa diganti.
///
/// Catatan: data akademik yang berasal langsung dari server SPADA (nama matkul,
/// judul tugas/kuis, materi, pengumuman/forum, status presensi dosen, feedback
/// nilai, dan notifikasi resmi SPADA) tetap ditampilkan apa adanya.
class AppStrings {
  const AppStrings._(this.language);

  static const AppStrings id = AppStrings._(AppLanguage.id);
  static const AppStrings en = AppStrings._(AppLanguage.en);

  static AppStrings _current = id;
  static AppStrings get current => _current;

  static void setCurrent(AppLanguage language) {
    _current = forLanguage(language);
  }

  static AppStrings forLanguage(AppLanguage language) =>
      language == AppLanguage.en ? en : id;

  static AppStrings forCode(String? code) =>
      forLanguage(AppLanguage.parse(code));

  static AppStrings of(BuildContext context) => AppStringsScope.of(context);

  final AppLanguage language;

  bool get isEn => language == AppLanguage.en;
  String _t(String idText, String enText) => isEn ? enText : idText;

  // --- Umum & Navigasi ---
  String get appName => 'SPADA UPNYK';
  String get navHome => 'Home';
  String get navAttendance => _t('Presensi', 'Attendance');
  String get navServices => _t('Layanan', 'Services');
  String get navProfile => 'Profile';
  String get navLogin => 'Login';
  String get semNavHome => _t('Menu Home', 'Home Tab');
  String get semNavAttendance => _t('Menu Presensi Kuliah', 'Attendance Tab');
  String get semNavServices => _t('Menu Layanan dan Kontrol', 'Services Tab');
  String get semNavProfile => _t('Menu Profile', 'Profile Tab');
  String get semNavLogin => _t('Masuk akun SPADA', 'Sign in to SPADA');

  String get back => _t('Kembali', 'Back');
  String get close => _t('Tutup', 'Close');
  String get cancel => _t('Batal', 'Cancel');
  String get save => _t('Simpan', 'Save');
  String get delete => _t('Hapus', 'Delete');
  String get retry => _t('Coba lagi', 'Retry');
  String get retryTitle => _t('Coba Lagi', 'Try Again');
  String get reload => _t('Muat ulang', 'Reload');
  String get reloadTitle => _t('Muat Ulang', 'Reload');
  String get reset => 'Reset';
  String get proceed => _t('Lanjut', 'Continue');
  String get searchHint => 'Search';
  String get all => _t('Semua', 'All');
  String get requiredField => _t('Wajib diisi', 'Required');
  String get openSettings => _t('Pengaturan', 'Settings');
  String get openSpada => _t('Buka SPADA', 'Open SPADA');
  String get openInSpadaWeb => _t('Buka di SPADA Web', 'Open in SPADA Web');
  String get openInSpadaPortal => _t('Buka di Portal SPADA', 'Open in SPADA Portal');
  String get processingChange =>
      _t('Sedang memproses perubahan status...', 'Updating status...');
  String get sessionExpiredRelogin => _t(
        'Sesi SPADA habis. Silakan masuk kembali dulu.',
        'SPADA session expired. Please sign in again.',
      );
  String get failedToggleDone => _t(
        'Gagal mengubah status selesai di SPADA.',
        'Failed to update completion status on SPADA.',
      );

  // --- Mode Terjadwal / Semester / Waktu ---
  String semesterCodeFallback(String code) => 'Semester $code';

  String semesterLabel(String termCode, int year) {
    final name = switch (termCode) {
      '1' => _t('Gasal', 'Fall'),
      '2' => _t('Genap', 'Spring'),
      _ => _t('Antara', 'Short Term'),
    };
    return '$name $year/${year + 1}';
  }

  String shortWeekday(int weekday) {
    const idDays = <String>['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];
    const enDays = <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final idx = (weekday - 1).clamp(0, 6);
    return isEn ? enDays[idx] : idDays[idx];
  }

  String fullWeekday(int weekday) {
    const idDays = <String>[
      'Senin',
      'Selasa',
      'Rabu',
      'Kamis',
      'Jumat',
      'Sabtu',
      'Minggu',
    ];
    const enDays = <String>[
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final idx = (weekday - 1).clamp(0, 6);
    return isEn ? enDays[idx] : idDays[idx];
  }

  String monthName(int month) {
    const idMonths = <String>[
      'Januari',
      'Februari',
      'Maret',
      'April',
      'Mei',
      'Juni',
      'Juli',
      'Agustus',
      'September',
      'Oktober',
      'November',
      'Desember',
    ];
    const enMonths = <String>[
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final idx = (month - 1).clamp(0, 11);
    return isEn ? enMonths[idx] : idMonths[idx];
  }

  String formatFullDay(DateTime date) =>
      '${fullWeekday(date.weekday)}, ${date.day} ${monthName(date.month)} ${date.year}';

  String formatMonthYear(int year, int month) =>
      '${monthName(month)} $year';

  String dayFallback(int weekday) =>
      isEn ? 'Day $weekday' : 'Hari $weekday';

  String get statusClosed => _t('Ditutup', 'Closed');
  String get statusSubmitted => _t('Sudah dikumpulkan', 'Submitted');
  String get statusMarkedDone => _t('Ditandai selesai', 'Marked done');
  String get statusNoDue => _t('Tanpa tenggat', 'No due date');
  String get statusNoDeadlineSet =>
      _t('Belum ada batas waktu', 'No deadline set');
  String get statusOverdue => _t('Sudah lewat batas waktu', 'Past due');

  String countdownRemainingDays(int days, int hours) =>
      isEn ? '${days}d ${hours}h left' : 'Sisa ${days}h ${hours}j';
  String countdownRemainingHours(int hours, int mins) =>
      isEn ? '${hours}h ${mins}m left' : 'Sisa ${hours}j ${mins}m';
  String countdownRemainingMins(int mins) =>
      isEn ? '${mins}m left' : 'Sisa ${mins}m';

  String localizedDeadlineStatus(
    String? raw, {
    required bool isSubmitted,
    required bool isManualDone,
  }) {
    if (isSubmitted) {
      return raw == 'Ditutup' ? statusClosed : statusSubmitted;
    }
    if (isManualDone) return statusMarkedDone;
    switch (raw?.trim()) {
      case 'Belum dikumpulkan':
        return _t('Belum dikumpulkan', 'Not submitted');
      case 'Belum dikerjakan':
        return _t('Belum dikerjakan', 'Not attempted');
      case 'Sedang dikerjakan':
        return _t('Sedang dikerjakan', 'In progress');
      case 'Selesai dikerjakan':
        return _t('Selesai dikerjakan', 'Completed');
      case 'Belum dibuka':
        return _t('Belum dibuka', 'Not open yet');
      case 'Ditutup':
        return statusClosed;
      case null:
      case '':
        return statusNoDue;
      default:
        return raw!;
    }
  }

  // --- Home Screen ---
  String get homeSubtitle =>
      _t('Portal akademik mahasiswa UPNVYK', 'UPNVYK student academic portal');
  String get spadaPortalTitle => 'SPADA UPN Veteran Yogyakarta';
  String get spadaPortalSubtitle => _t('Portal website', 'Web portal');
  String get searchBarHint =>
      _t('Cari mata kuliah atau tugas...', 'Search courses or tasks...');
  String get priorityDeadlines => _t('Deadline Prioritas', 'Priority Deadlines');
  String get seeAll => _t('Lihat', 'View');
  String get failedLoadTasks =>
      _t('Gagal memuat daftar tugas.', 'Failed to load task list.');
  String get noTasksPullRefresh => _t(
        'Belum ada tugas terdeteksi. Tarik ke bawah untuk sinkronisasi SPADA.',
        'No tasks detected yet. Pull down to sync SPADA.',
      );
  String get allTasksCompletedThisTerm => _t(
        'Semua tugas semester ini sudah selesai atau ditutup.',
        'All tasks this semester are done or closed.',
      );
  String get longPressDeadlineHint => _t(
        'Tekan & tahan kartu deadline untuk menandai selesai.',
        'Long press a deadline card to mark it done.',
      );
  String get allCoursesTitle => _t('Semua Mata Kuliah', 'All Courses');
  String get activeCoursesTitle => _t('Mata Kuliah Aktif', 'Active Courses');
  String coursesAvailableCount(int n) =>
      isEn ? '$n Available' : '$n Tersedia';
  String get failedLoadCoursesDb => _t(
        'Gagal memuat mata kuliah dari database lokal.',
        'Failed to load courses from local database.',
      );
  String get noSyncedDataTitle =>
      _t('Belum ada data tersinkron.', 'No synced data yet.');
  String get noSyncedDataDesc => _t(
        'Masuk lewat portal SPADA atau ketuk Sinkronkan untuk mengambil mata kuliah semester ini.',
        'Sign in via SPADA portal or tap Sync to fetch this semester\'s courses.',
      );
  String get syncNow => _t('Sinkronkan', 'Sync Now');
  String searchResultsCount(int count) =>
      isEn ? 'Search Results ($count)' : 'Hasil Pencarian ($count)';
  String relatedTasksCount(int count) =>
      isEn ? 'Related Tasks ($count)' : 'Tugas Terkait ($count)';
  String get relatedTasksTitle => _t('Tugas Terkait', 'Related Tasks');
  String noSearchMatches(String query) => isEn
      ? 'Nothing matched "$query".'
      : 'Tidak ada yang cocok dengan "$query".';
  String get tryAnotherKeyword => _t(
        'Ubah kata kunci pencarian untuk mencoba lagi.',
        'Try another search keyword.',
      );
  String get reloadingLocalDb => _t(
        'Database lokal sedang dimuat ulang',
        'Reloading local database',
      );
  String get notifInboxLabel => _t('Kotak Notifikasi', 'Notifications');
  String notifInboxUnreadLabel(int unread) => isEn
      ? 'Notifications ($unread unread)'
      : 'Kotak Notifikasi ($unread baru)';
  String get micPermissionNeeded => _t(
        'Izin mikrofon diperlukan untuk pencarian suara.',
        'Microphone permission is required for voice search.',
      );
  String get voicePromptHint => _t(
        'Sebutkan nama mata kuliah atau tugas',
        'Say a course name or assignment',
      );
  String snackTaskMarkedDone(String title) => isEn
      ? '"$title" marked done on SPADA.'
      : '"$title" ditandai selesai di SPADA.';
  String snackTaskUnmarked(String title) => isEn
      ? 'Done mark removed for "$title".'
      : 'Tanda selesai "$title" dibatalkan.';
  String get undo => _t('Urungkan', 'Undo');

  // --- Course Card ---
  String get attendanceOpenBadge => _t('Presensi Dibuka', 'Attendance Open');
  String courseTasksFraction(int done, int total) =>
      isEn ? '$done/$total tasks' : '$done/$total tugas';
  String get noTasksYet => _t('Belum ada tugas', 'No tasks yet');
  String courseMaterialsCount(int n) =>
      isEn ? (n == 1 ? '1 item' : '$n items') : '$n materi';
  String taskDuePrefix(String countdown) =>
      isEn ? 'Due $countdown' : 'Tenggat $countdown';

  // --- Deadline Focus / Cards / Courses Screen ---
  String get saving => _t('Menyimpan...', 'Saving...');
  String get markDone => _t('Tandai selesai', 'Mark as done');
  String get unmarkDone => _t('Batal tandai selesai', 'Unmark as done');
  String get tooltipMarkDone => _t('Tandai tugas selesai di SPADA', 'Mark task done on SPADA');
  String get tooltipUnmarkDone =>
      _t('Batalkan tanda selesai di SPADA', 'Remove completion mark on SPADA');
  String get viewList => _t('Daftar', 'List');
  String get viewCalendar => _t('Kalender', 'Calendar');
  String get sortDeadlines => _t('Urutkan deadline', 'Sort deadlines');
  String get closeSortMenu => _t('Tutup pilihan sortir', 'Close sort menu');
  String get sortAtoZ => _t('A ke Z', 'A to Z');
  String get sortZtoA => _t('Z ke A', 'Z to A');
  String get sortNewest => _t('Terbaru', 'Newest');
  String get sortOldest => _t('Terlama', 'Oldest');
  String get fetchingAllCourses => _t(
        'Mengambil semua mata kuliah dan arsip semester...',
        'Fetching all courses and past semesters...',
      );
  String get fetchingCurrentCourses => _t(
        'Mengambil mata kuliah semester aktif...',
        'Fetching active semester courses...',
      );
  String failedLoadWithErr(Object error) =>
      isEn ? 'Failed to load: $error' : 'Gagal memuat: $error';

  // --- Calendar ---
  String get prevMonth => _t('Bulan sebelumnya', 'Previous month');
  String get nextMonth => _t('Bulan berikutnya', 'Next month');
  String get today => _t('Hari ini', 'Today');
  String get legendClass => _t('Kuliah', 'Class');
  String get legendDeadline => _t('Deadline', 'Deadline');
  String get legendDone => _t('Selesai', 'Done');
  String get loadingMonthAgenda =>
      _t('Memuat agenda SPADA bulan ini...', 'Loading monthly SPADA agenda...');
  String get calendarSessionExpiredLocal => _t(
        'Sesi SPADA perlu disegarkan; menampilkan data lokal.',
        'SPADA session needs refresh; showing local data.',
      );
  String get calendarOfflineLocal => _t(
        'Menampilkan jadwal & deadline lokal (offline).',
        'Showing local schedules & deadlines (offline).',
      );
  String calendarSelectedDayHeader(DateTime date) =>
      '${today} · ${formatFullDay(date)}';
  String noAgendaForDay(int day) => isEn
      ? 'No classes or deadlines on day $day.'
      : 'Tidak ada jadwal kuliah atau deadline pada tanggal $day.';
  String get calAttendanceSession => _t('Sesi presensi', 'Attendance session');
  String get calClassSchedule => _t('Jadwal kuliah', 'Class schedule');
  String get calAgendaScheduled => _t('Agenda terjadwal', 'Scheduled event');
  String get calAttendanceOpen => _t('Presensi dibuka', 'Attendance open');
  String get calClassTitle => _t('Jadwal Kuliah', 'Class Schedule');
  String get calSessionTitle => _t('Sesi Presensi', 'Attendance Session');
  String get calEventTitle => _t('Agenda Kuliah', 'Course Event');
  String calDueAt(String hhmm) => isEn ? 'Due $hhmm' : 'Tenggat $hhmm';

  // --- Course Detail ---
  String get courseDetailTitle => _t('Detail Mata Kuliah', 'Course Details');
  String get syncThisCourseTooltip => _t(
        'Muat materi & tugas matkul ini',
        'Sync this course\'s materials & tasks',
      );
  String get failedLoadCourseContent =>
      _t('Gagal memuat isi matkul.', 'Failed to load course content.');
  String get courseNotFound =>
      _t('Mata kuliah tidak ditemukan.', 'Course not found.');
  String get courseWebPageBtn => _t('Halaman Matkul', 'Course Page');
  String get openAttendanceBtn => _t('Buka Presensi', 'Attendance');
  String get courseGradesBtn => _t('Nilai', 'Grades');
  String get courseParticipantsBtn => _t('Partisipan', 'Participants');
  String get courseForumBtn => _t('Forum & Pengumuman', 'Forum & News');
  String get attendanceSessionsTitle =>
      _t('Sesi Presensi SPADA', 'SPADA Attendance Sessions');
  String attendanceSessionsSummaryOpen(int present, int total, int openCount) =>
      isEn
          ? '$present/$total present · $openCount open now'
          : '$present/$total hadir · $openCount dibuka sekarang';
  String attendanceSessionsSummary(int present, int total) => isEn
      ? '$present/$total sessions recorded present'
      : '$present/$total sesi tercatat hadir';
  String get statusPresentFallback => _t('Hadir', 'Present');
  String get statusOpenFallback => _t('Dibuka', 'Open');
  String get statusPendingFallback => _t('Belum', 'Pending');
  String get fillNowBtn => _t('Isi Sekarang', 'Check In');
  String get tasksAndQuizzes => _t('Tugas & Kuis', 'Tasks & Quizzes');
  String pendingTasksMeta(int n) =>
      isEn ? '($n pending)' : '($n belum selesai)';
  String get noTasksOrQuizzes =>
      _t('Belum ada tugas atau kuis.', 'No tasks or quizzes yet.');
  String get courseMaterialsTitle => _t('Materi Kuliah', 'Course Materials');
  String get noMaterialsDetected =>
      _t('Belum ada materi terdeteksi.', 'No materials detected yet.');

  // --- Grades Screen ---
  String get gradesTitle => _t('Nilai Mata Kuliah', 'Course Grades');
  String get refreshGradesTooltip =>
      _t('Muat ulang nilai dari SPADA', 'Refresh grades from SPADA');
  String get failedLoadGradesTitle =>
      _t('Gagal memuat nilai', 'Failed to load grades');
  String get spadaSessionExpiredTitle =>
      _t('Sesi SPADA kedaluwarsa', 'SPADA session expired');
  String get reloginToViewGrades => _t(
        'Silakan masuk kembali ke SPADA untuk melihat laporan nilai.',
        'Please sign in to SPADA again to view grades.',
      );
  String get gradesUnavailableTitle =>
      _t('Laporan nilai belum dapat dimuat', 'Grades unavailable right now');
  String get spadaReadError => _t(
        'Terjadi gangguan saat membaca SPADA.',
        'Could not read data from SPADA.',
      );
  String get gradeBreakdownTitle => _t('Rincian Penilaian', 'Grade Breakdown');
  String get courseTotalTitle => _t('Total Nilai Mata Kuliah', 'Course Total');
  String gradedFraction(int graded, int total) =>
      isEn ? '$graded/$total graded' : '$graded/$total dinilai';
  String gradeRangeLabel(String range) =>
      isEn ? 'Range $range' : 'Rentang $range';
  String gradeLetterText(String letter) =>
      isEn ? 'Letter grade: $letter' : 'Nilai huruf: $letter';
  String feedbackItemsCount(int count) => isEn
      ? '$count items with lecturer feedback'
      : '$count item memiliki feedback dosen';
  String emptyPlaceholderValue(String raw) =>
      isEn ? '$raw (Empty)' : '$raw (Kosong)';
  String get categorySummaryLabel =>
      _t('Ringkasan kategori', 'Category summary');
  String get gradeWeightLabel => _t('Bobot', 'Weight');
  String get gradeRangeShortLabel => _t('Rentang', 'Range');
  String get gradeContributionLabel => _t('Kontribusi', 'Contribution');
  String get gradeLetterShortLabel => _t('Huruf', 'Letter');
  String get gradeRankLabel => _t('Peringkat', 'Rank');
  String get gradeAverageLabel => _t('Rata-rata', 'Average');
  String get lecturerFeedbackLabel =>
      _t('Feedback Dosen', 'Lecturer Feedback');
  String get failedLoadFeedbackImage => _t(
        'Lampiran gambar feedback tidak dapat dimuat.',
        'Could not load feedback image attachment.',
      );
  String get zoomFeedbackImage =>
      _t('Perbesar gambar feedback dosen', 'Enlarge feedback image');
  String get closeFeedbackPreview =>
      _t('Tutup pratinjau gambar feedback', 'Close feedback image preview');
  String get noFeedbackYet => _t(
        'Belum ada feedback dari dosen untuk item penilaian ini.',
        'No lecturer feedback for this item yet.',
      );
  String get openActivityInSpada =>
      _t('Buka Aktivitas di SPADA', 'Open Activity in SPADA');
  String get noGradesTitle =>
      _t('Belum ada rincian nilai', 'No grade items yet');
  String get noGradesDesc => _t(
        'Dosen belum mempublikasikan item penilaian pada mata kuliah ini.',
        'No grade items published for this course yet.',
      );

  // --- Participants Screen ---
  String get participantsTitle => _t('Partisipan', 'Participants');
  String get refreshParticipantsTooltip =>
      _t('Muat ulang partisipan dari SPADA', 'Refresh participants from SPADA');
  String get failedLoadParticipants =>
      _t('Gagal memuat partisipan', 'Failed to load participants');
  String get reloginToViewParticipants => _t(
        'Silakan masuk kembali ke SPADA untuk melihat daftar partisipan.',
        'Please sign in to SPADA again to view participants.',
      );
  String get participantsUnavailable => _t(
        'Daftar partisipan belum tersedia',
        'Participants list unavailable',
      );
  String get searchParticipantsHint => _t(
        'Cari nama, peran, atau grup...',
        'Search name, role, or group...',
      );
  String totalParticipantsFound(int count) => isEn
      ? '$count registered participants'
      : '$count partisipan terdaftar';
  String get noParticipantsTitle =>
      _t('Belum ada data partisipan', 'No participant data');
  String get noParticipantsDesc => _t(
        'Daftar peserta tidak ditampilkan untuk mata kuliah ini.',
        'Participant list is hidden or empty for this course.',
      );
  String noParticipantSearchMatch(String query) => isEn
      ? 'No participants match "$query".'
      : 'Tidak ada partisipan yang cocok dengan "$query".';
  String get roleLecturer => _t('Dosen', 'Lecturer');
  String get roleStudent => _t('Mahasiswa', 'Student');
  String get roleNonEditingLecturer => _t('Dosen Pengajar', 'Teaching Staff');
  String get roleManager => _t('Pengelola', 'Manager');
  String get roleMemberFallback => _t('Peserta', 'Participant');
  String get noGroupLabel => _t('Tanpa grup', 'No group');
  String get accessNotRecorded => _t('Belum tercatat', 'Not recorded');
  String get accessNever => _t('Belum pernah akses', 'Never accessed');
  String get accessJustNow => _t('Baru saja', 'Just now');
  String get closeAvatarPreview =>
      _t('Tutup pratinjau foto profil', 'Close profile photo preview');
  String zoomPhotoOf(String name) =>
      isEn ? 'Enlarge photo of $name' : 'Perbesar foto $name';

  String localizeParticipantAccess(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return accessNotRecorded;
    final lower = trimmed.toLowerCase();
    if (lower == 'never' || lower == 'tidak pernah') return accessNever;
    if (lower == 'now' || lower == 'sekarang') return accessJustNow;
    if (isEn) {
      final enText = trimmed
          .replaceAll(RegExp(r'\btahun\b', caseSensitive: false), 'years')
          .replaceAll(RegExp(r'\bbulan\b', caseSensitive: false), 'months')
          .replaceAll(RegExp(r'\bminggu\b', caseSensitive: false), 'weeks')
          .replaceAll(RegExp(r'\bhari\b', caseSensitive: false), 'days')
          .replaceAll(RegExp(r'\bjam\b', caseSensitive: false), 'hours')
          .replaceAll(RegExp(r'\bmenit\b', caseSensitive: false), 'mins')
          .replaceAll(RegExp(r'\bdetik\b', caseSensitive: false), 'secs');
      if (enText.toLowerCase().contains('ago') ||
          enText.toLowerCase().contains('lalu')) {
        return enText.replaceAll(
          RegExp(r'\blalu\b', caseSensitive: false),
          'ago',
        );
      }
      return '$enText ago';
    }
    final idText = trimmed
        .replaceAll(RegExp(r'\byears?\b', caseSensitive: false), 'tahun')
        .replaceAll(RegExp(r'\bmonths?\b', caseSensitive: false), 'bulan')
        .replaceAll(RegExp(r'\bweeks?\b', caseSensitive: false), 'minggu')
        .replaceAll(RegExp(r'\bdays?\b', caseSensitive: false), 'hari')
        .replaceAll(RegExp(r'\bhours?\b', caseSensitive: false), 'jam')
        .replaceAll(RegExp(r'\bmins?\b', caseSensitive: false), 'menit')
        .replaceAll(RegExp(r'\bminutes?\b', caseSensitive: false), 'menit')
        .replaceAll(RegExp(r'\bsecs?\b', caseSensitive: false), 'detik')
        .replaceAll(RegExp(r'\bseconds?\b', caseSensitive: false), 'detik');
    if (idText.toLowerCase().contains('lalu') ||
        idText.toLowerCase().contains('ago')) {
      return idText.replaceAll(
        RegExp(r'\bago\b', caseSensitive: false),
        'lalu',
      );
    }
    return '$idText lalu';
  }

  // --- Forum Screen ---
  String get forumTitle => _t('Forum & Pengumuman', 'Forum & Announcements');
  String get refreshForumTooltip =>
      _t('Muat ulang forum dari SPADA', 'Refresh forum from SPADA');
  String get failedLoadForumTitle =>
      _t('Forum belum dapat dimuat', 'Could not load forum');
  String get reloginToViewForum => _t(
        'Masuk kembali ke SPADA untuk membaca pengumuman & forum dosen.',
        'Sign in to SPADA again to read announcements and discussions.',
      );
  String get forumFetchError => _t(
        'Terjadi gangguan saat membaca halaman forum SPADA.',
        'Could not read the SPADA forum page.',
      );
  String get noForumsTitle => _t('Belum ada forum', 'No forums yet');
  String get noForumsDesc => _t(
        'Dosen belum membuat pengumuman atau ruang diskusi di mata kuliah ini.',
        'No announcement or discussion forums have been posted in this course yet.',
      );
  String get failedLoadTopicsTitle =>
      _t('Gagal memuat topik forum', 'Failed to load forum topics');
  String get reloginToContinue => _t(
        'Masuk kembali ke SPADA untuk melanjutkan.',
        'Sign in to SPADA again to continue.',
      );
  String get forumTopicsUnavailable =>
      _t('Topik forum tidak tersedia', 'Forum topics unavailable');
  String get networkErrorDesc =>
      _t('Terjadi gangguan jaringan.', 'A network error occurred.');
  String get pinnedLabel => _t('Disematkan', 'Pinned');
  String get lockedLabel => _t('Dikunci', 'Locked');
  String replyCountText(int n) =>
      isEn ? (n == 1 ? '· 1 reply' : '· $n replies') : '· $n balasan';
  String get threadTitle => _t('Utas Diskusi', 'Discussion Thread');
  String get refreshThreadTooltip =>
      _t('Muat ulang utas diskusi', 'Refresh discussion thread');
  String get failedLoadThreadTitle =>
      _t('Gagal memuat diskusi', 'Failed to load thread');
  String get reloginShort => _t('Masuk kembali ke SPADA.', 'Sign in to SPADA.');
  String get threadUnreadableTitle =>
      _t('Utas tidak dapat dibaca', 'Could not open thread');
  String get openAndReplySpada =>
      _t('Buka & Balas di SPADA Web', 'Open & Reply in SPADA Web');
  String noTopicsInForum(String forumName) => isEn
      ? 'No topics in $forumName yet'
      : 'Belum ada topik di $forumName';
  String get noForumPostsDesc => _t(
        'Belum ada kiriman dari dosen atau peserta di sini.',
        'No posts from lecturers or participants yet.',
      );

  // --- Attendance Hub ---
  String get attendanceTitle => _t('Presensi Kuliah', 'Attendance');
  String get attendanceSubtitle =>
      _t('Lihat statistik kehadiran anda', 'Track your class attendance');
  String get refreshAttendanceTooltip =>
      _t('Perbarui daftar presensi', 'Refresh attendance list');
  String get viewSyncProgressTooltip =>
      _t('Lihat progres sinkronisasi SPADA', 'View SPADA sync progress');
  String get syncAttendanceAllDesc => _t(
        'Memperbarui presensi semua semester dari SPADA',
        'Updating attendance for all semesters from SPADA',
      );
  String get syncAttendanceActiveDesc => _t(
        'Memperbarui presensi semester aktif dari SPADA',
        'Updating active semester attendance from SPADA',
      );
  String failedLoadLocalAttendance(Object e) => _t(
        'Gagal membaca riwayat presensi lokal.',
        'Failed to read local attendance records.',
      );
  String failedLoadAttendance(String err) => isEn
      ? 'Failed to load attendance data: $err'
      : 'Gagal memuat data presensi: $err';
  String attendanceStatsSummary(int coursesCount, int upcomingTotal) {
    if (upcomingTotal > 0) {
      return isEn
          ? 'From $coursesCount active courses · $upcomingTotal upcoming scheduled sessions.'
          : 'Terhimpun dari $coursesCount mata kuliah aktif · $upcomingTotal sesi terjadwal ke depan.';
    }
    return isEn
        ? 'From $coursesCount active courses.'
        : 'Terhimpun dari $coursesCount mata kuliah aktif.';
  }

  String attendanceUpcomingOnly(int upcomingTotal) => upcomingTotal > 0
      ? (isEn
          ? '$upcomingTotal upcoming attendance sessions haven\'t started yet.'
          : '$upcomingTotal sesi presensi terjadwal ke depan belum dimulai.')
      : _t(
          'Masuk SPADA dan sinkronkan mata kuliah yang memakai modul Attendance untuk melacak kehadiran.',
          'Sign in to SPADA and sync courses with Attendance to track sessions.',
        );
  String get attendanceHistoryTitle =>
      _t('Riwayat Presensi', 'Attendance Summary');
  String get attendanceRecorded => _t('Kehadiran tercatat', 'Recorded present');
  String get noSessionsYet => _t('Belum ada sesi', 'No sessions yet');
  String get presentCountLabel => _t('Hadir tercatat', 'Present');
  String get unrecordedOrOtherLabel => _t('Belum / lainnya', 'Pending / other');
  String sessionCountUnit(int n) =>
      isEn ? (n == 1 ? '1 session' : '$n sessions') : '$n sesi';
  String get openAttendanceNowTitle =>
      _t('Presensi Dibuka Sekarang', 'Open Attendance Now');
  String get fillAttendanceNowBtn =>
      _t('Isi Presensi Sekarang', 'Submit Attendance');
  String get reminderSchedulesTitle =>
      _t('Jadwal Pengingat', 'Reminder Schedules');
  String activeSchedulesCount(int count) =>
      isEn ? '$count active' : '$count aktif';
  String activeCoursesMeta(int count) =>
      isEn ? (count == 1 ? '1 course' : '$count courses') : '$count matkul';
  String get noAttendanceSchedulesYet =>
      _t('Belum ada jadwal presensi', 'No attendance schedules yet');
  String get syncSpadaForSchedulesDesc => _t(
        'Sinkronkan SPADA terlebih dahulu untuk menampilkan jadwal pengingat serta progres kehadiran tiap mata kuliah.',
        'Sync SPADA first to load reminder schedules and attendance progress per course.',
      );
  String get noActiveTermSchedules => _t(
        'Belum ada jadwal presensi pada semester aktif.',
        'No attendance schedules in active semester.',
      );
  String get pastTermsHistoryTitle => _t('Rekam Jejak', 'Past Terms');
  String totalCountLabel(int n) => '$n Total';
  String coursePresentSummary(int present, int total, int upcoming) {
    if (total > 0) {
      return upcoming > 0
          ? (isEn
              ? '$present/$total present · +$upcoming upcoming'
              : '$present/$total sesi hadir · +$upcoming terjadwal')
          : (isEn
              ? '$present/$total present'
              : '$present/$total sesi hadir');
    }
    if (upcoming > 0) {
      return isEn
          ? '$upcoming upcoming sessions'
          : '$upcoming sesi terjadwal ke depan';
    }
    return isEn
        ? 'No open session detected'
        : 'Belum terdeteksi modul presensi';
  }

  String get noOpenSessionHint =>
      _t('Belum ada sesi terbuka', 'No open sessions');
  String get noWeeklyScheduleDetected =>
      _t('Jadwal mingguan belum terdeteksi', 'No weekly schedule detected');
  String remindBeforeMinutes(int mins) => isEn
      ? 'Remind ${mins == 1 ? '1 min' : '$mins mins'} before'
      : 'Ingat $mins menit sebelumnya';
  String get openAttendanceInSpadaTooltip =>
      _t('Buka presensi di SPADA', 'Open attendance in SPADA');

  // --- Services Hub & Battery Chart & Device Specs ---
  String get servicesSubtitle =>
      _t('Pemantauan baterai & sistem', 'Battery & system monitor');
  String get reloadBatteryTooltip =>
      _t('Muat ulang data baterai', 'Reload battery metrics');
  String get readingBatteryTelemetry =>
      _t('Membaca telemetri baterai...', 'Reading battery telemetry...');
  String get telemetryUnavailable =>
      _t('Telemetri belum tersedia', 'Telemetry unavailable');
  String failedReadBattery(Object e) => isEn
      ? 'Failed to read battery metrics: $e'
      : 'Gagal membaca metrik baterai: $e';
  String get estimatedUsageTitle => _t('Estimasi Konsumsi', 'Estimated Usage');
  String fromBatteryCapacity(String pct, int mah) =>
      isEn ? '~$pct% of $mah mAh' : '~$pct% dari $mah mAh';
  String get projectionLabel => _t('Proyeksi', 'Projection');
  String get waitingSampleHint =>
      _t('Menunggu sampel ~5 mnt', 'Awaiting ~5m sample');
  String projectionPerDay(String mahStr, String pctStr) =>
      isEn ? '~$mahStr mAh / day (~$pctStr%)' : '~$mahStr mAh / hari (~$pctStr%)';
  String get cpuActiveLabel => _t('CPU Aktif', 'CPU Active');
  String get networkRadioLabel => _t('Radio Jaringan', 'Network Radio');
  String networkWakeBytes(int bursts, String bytesStr) =>
      isEn ? '$bursts wakes · $bytesStr' : '$bursts bangun · $bytesStr';
  String get backgroundWakeLockLabel => _t('WakeLock Latar', 'Background WakeLock');
  String get deepSleepActive => _t('Deep Sleep aktif', 'Deep Sleep active');
  String get osRestricted => _t('Dibatasi OS', 'OS Restricted');
  String activeDurationShort(String hours) =>
      isEn ? '$hours active' : '$hours aktif';
  String get effVeryLow => _t('Sangat Irit', 'Ultra Low');
  String get effLow => _t('Irit', 'Low');
  String get effModerate => _t('Sedang', 'Moderate');
  String get effHigh => _t('Tinggi', 'High');
  String get syncActivityTitle =>
      _t('Aktivitas Sinkronisasi & Request', 'Sync & Request Activity');
  String get keepAliveLabel => _t('Keep-Alive Sesi', 'Session Keep-Alive');
  String get notifPollLabel => _t('Polling Notifikasi', 'Notification Polling');
  String get spadaScanLabel => 'Scan SPADA';
  String scanCyclesStats(int cycles, int reqs) =>
      isEn ? '$cycles cycles ($reqs req)' : '$cycles siklus ($reqs req)';
  String get localRemindersLabel => _t('Pengingat Lokal', 'Local Reminders');
  String reminderChecksCount(int count) =>
      isEn ? (count == 1 ? '1 check' : '$count checks') : '$count kali cek';
  String get autoReauthLabel => _t('Auto Re-Auth Sesi', 'Session Auto Re-Auth');
  String timesCount(int count) =>
      isEn ? (count == 1 ? '1 time' : '$count times') : '$count kali';
  String get serviceUptimeLabel => _t('Durasi Layanan', 'Service Uptime');
  String get wifiCellularLabel => _t('Wi-Fi & Seluler', 'Wi-Fi & Cellular');
  String wifiMobileSummary(int wifi, int mobile, int mobPct) => isEn
      ? '$wifi Wi-Fi · $mobile Cellular ($mobPct%)'
      : '$wifi Wi-Fi · $mobile Seluler ($mobPct%)';
  String get checkDeviceBtn => _t('Check Perangkat', 'Device Specs');

  String formatDurationCompact(int ms) {
    if (ms <= 0) return isEn ? '0 s' : '0 dtk';
    if (ms < 1000) return '$ms ms';
    final secs = ms / 1000.0;
    if (secs < 60) {
      return isEn
          ? '${secs.toStringAsFixed(1)} s'
          : '${secs.toStringAsFixed(1)} dtk';
    }
    final mins = secs ~/ 60;
    final remSec = (secs % 60).round();
    return isEn ? '${mins}m ${remSec}s' : '${mins}m ${remSec}d';
  }

  String formatHoursCompact(double hours) {
    if (hours <= 0) return isEn ? '0 m' : '0 mnt';
    if (hours < 1) {
      return isEn
          ? '${(hours * 60).round()} m'
          : '${(hours * 60).round()} mnt';
    }
    return isEn
        ? '${hours.toStringAsFixed(1)} h'
        : '${hours.toStringAsFixed(1)} jam';
  }

  // Battery chart
  String get chartCharging => _t('Mengisi', 'Charging');
  String get chartBattery => _t('Baterai', 'Battery');
  String get chartRecordingHint => _t(
        'Merekam grafik naik-turun baterai otomatis',
        'Recording battery changes automatically',
      );
  String get chartDragHint => _t(
        'Geser dan ketuk untuk melihat',
        'Drag or tap chart to inspect',
      );
  String drainPerHour(int rate) =>
      isEn ? 'High drain · -$rate%/hr' : 'Boros · -$rate%/jam';
  String get closeHighlight => _t('Tutup sorotan', 'Dismiss highlight');
  String get nowLabel => _t('Kini', 'Now');

  // Device specs screen
  String get deviceSpecsTitle => _t('Spesifikasi Perangkat', 'Device Specs');
  String get deviceSpecsSubtitle =>
      _t('Chipset & detail perangkat keras', 'Chipset & hardware details');
  String failedLoadSpecs(Object e) => isEn
      ? 'Failed to load device specs: $e'
      : 'Gagal membaca spesifikasi perangkat: $e';
  String get cpuArchLabel => _t('CPU & Arsitektur', 'CPU & Architecture');
  String get deviceModelLabel => _t('Model Perangkat', 'Device Model');
  String get deviceRamLabel => _t('RAM Perangkat', 'Device RAM');
  String get socCodeLabel => _t('Kode SoC', 'SoC Code');
  String get unknownLabel => _t('Tidak diketahui', 'Unknown');
  String get notRunYet => _t('Belum berjalan', 'Not run yet');
  String get activeArchLabel => _t('Arsitektur Aktif', 'Active Architecture');
  String get lastJobSchedulerLabel =>
      _t('JobScheduler Terakhir', 'Last JobScheduler');
  String get lastJobResultLabel => _t('Hasil Job Terakhir', 'Last Job Result');
  String get testingJobLabel =>
      _t('Menjalankan uji job...', 'Running job check...');
  String get testJobNowBtn =>
      _t('Uji Bangun Job Sekarang', 'Run Wake Job Test');
  String get jobTestFinishedSnack => _t(
        'Uji bangun JobScheduler selesai dijalankan.',
        'JobScheduler wake test completed.',
      );
  String watchdogModeLabel(String modeValue) => modeValue == 'foreground'
      ? _t(
          'Auto-Cek Aktif: Layanan Latar (5/10 mnt)',
          'Active Auto-Check: Foreground Service (5/10m)',
        )
      : _t(
          'Auto-Cek Hemat: Job OS (15/30 mnt)',
          'Eco Auto-Check: OS JobScheduler (15/30m)',
        );
  String durationSecondsBracket(int durationMs) => durationMs > 0
      ? ' (${(durationMs / 1000.0).toStringAsFixed(1)} ${isEn ? 's' : 'dtk'})'
      : '';

  // --- Profile & Profile Detail ---
  String get profileHeaderAccount => _t('Profil Akun', 'Account Profile');
  String get profileHeaderLogin => _t('Masuk Akun', 'Sign In');
  String get studentDefaultName => _t('Mahasiswa SPADA', 'SPADA Student');
  String get spadaAccountDefault => _t('Akun SPADA', 'SPADA Account');
  String userNumberLabel(String id) => isEn ? 'User #$id' : 'Pengguna #$id';
  String lastCheckedLabel(String time) =>
      isEn ? 'Last checked: $time' : 'Terakhir diperiksa: $time';
  String get spadaSessionConnected =>
      _t('Sesi SPADA terhubung', 'SPADA session connected');
  String get signInForAutoSync =>
      _t('Masuk untuk sinkronisasi otomatis', 'Sign in to enable auto sync');
  String get pleaseSignInTitle => _t('Silahkan Login', 'Please Sign In');
  String get signInSpadaBtn => _t('Masuk SPADA UPNYK', 'Sign In to SPADA');
  String get credentialsTitle => _t('Kredensial', 'Credentials');
  String get credentialsSubtitle => _t(
        'Simpan otomatis kredensial anda',
        'Auto-save your sign-in credentials',
      );
  String get settingsTitle => _t('Setting', 'Settings');
  String get settingsSubtitleShort =>
      _t('Mesin & notifikasi', 'Engine, display & notifications');
  String get securityTitle => _t('Keamanan', 'Security');
  String get securitySubtitle =>
      _t('Lindungi data anda', 'Protect your app data');
  String get biometricLockTitle =>
      _t('Kunci biometrik / PIN', 'Biometric / PIN lock');
  String get blockScreenshotTitle =>
      _t('Blokir tangkapan layar', 'Block screenshots');
  String get logoutSessionBtn => _t('Keluar Sesi', 'Sign Out');
  String get loggingOutBtn => _t('Mengeluarkan sesi...', 'Signing out...');
  String get logoutDialogTitle =>
      _t('Keluar dari sesi SPADA?', 'Sign out from SPADA?');
  String get logoutDialogDesc => _t(
        'Cookie sesi aktif dan token latar akan dibersihkan dari perangkat. Data mata kuliah tersimpan tetap dipertahankan sampai Anda masuk kembali.',
        'Active session cookies and background tokens will be removed. Cached courses stay until you sign back in.',
      );
  String get sessionLoggedOutSnack =>
      _t('Sesi SPADA telah dikeluarkan.', 'Signed out of SPADA.');
  String get verifyingSpadaSession =>
      _t('Memverifikasi sesi SPADA...', 'Verifying SPADA session...');
  String get refreshingAllSemesters => _t(
        'Menyegarkan sesi untuk semua semester',
        'Refreshing session for all semesters',
      );
  String get refreshingActiveSemester => _t(
        'Menyegarkan sesi untuk semester aktif',
        'Refreshing session for active semester',
      );
  String failedLoadProfile(String err) => isEn
      ? 'Failed to load profile: $err'
      : 'Gagal memuat profil: $err';
  String get profileDetailTitle => _t('Data Diri', 'Personal Details');
  String get profileDetailSubtitle =>
      _t('Informasi akun SPADA', 'SPADA account info');
  String get fetchingProfileFromSpada =>
      _t('Mengambil data diri dari SPADA...', 'Fetching profile from SPADA...');
  String get profileUnavailable =>
      _t('Data diri belum tersedia.', 'Profile details unavailable.');
  String get profileFieldsNote => _t(
        'Menampilkan seluruh kolom yang terisi pada profil SPADA Anda.',
        'Showing all populated fields from your SPADA profile.',
      );
  String profileSectionLabel(String sectionValue) => switch (sectionValue) {
        'identity' => _t('Identitas', 'Identity'),
        'contact' => _t('Kontak & Alamat', 'Contact & Address'),
        'personal' => _t('Data Pribadi', 'Personal Details'),
        'activity' => _t('Aktivitas Akun', 'Account Activity'),
        _ => _t('Informasi Lainnya', 'Other Information'),
      };
  String get spadaUnresponsiveCached => _t(
        'Server SPADA sedang tidak merespons · menampilkan data tersimpan.',
        'SPADA server did not respond · showing cached data.',
      );
  String get spadaUnresponsiveRetry => _t(
        'Server SPADA sedang tidak merespons. Coba muat ulang beberapa saat lagi.',
        'SPADA server did not respond. Please reload shortly.',
      );
  String get spadaContactFailedCached => _t(
        'Gagal menghubungi server SPADA · menampilkan data tersimpan.',
        'Could not reach SPADA · showing cached data.',
      );
  String get spadaContactFailed =>
      _t('Gagal menghubungi server SPADA.', 'Could not reach SPADA server.');

  // --- Settings Screen (Expanded & Grouped) ---
  String get settingsPageSubtitle => _t(
        'Mesin, tampilan & notifikasi',
        'Engine, display & notifications',
      );
  String get settingsGroupSync => _t('Sinkronisasi Latar', 'Background Sync');
  String get settingsGroupAcademic =>
      _t('Cakupan Semester', 'Semester Scope');
  String get settingsGroupPreferences =>
      _t('Tampilan & Preferensi', 'Display & Preferences');
  String get settingsGroupSystem => _t('Sistem & Info', 'System & Info');
  String get autoCheckBackgroundTitle =>
      _t('Auto-Cek Latar', 'Background Auto-Check');
  String get engineSectionTitle => _t('Mesin', 'Engine');
  String get academicTitle => _t('Akademik', 'Academic');
  String get semesterViewLabel => _t('Tampilan Semester', 'Semester Scope');
  String get currentSemesterLabel => _t('Semester Ini', 'Current');
  String get currentSemesterDesc => _t(
        'Hanya mata kuliah semester aktif',
        'Active semester courses only',
      );
  String get allSemestersDesc => _t(
        'Semua semester yang pernah dilalui',
        'All enrolled semesters',
      );
  String get appIconRowTitle => _t('Icon Aplikasi', 'App Icon');
  String get themeLightLabel => _t('Terang', 'Light');
  String get themeDarkLabel => _t('Gelap', 'Dark');
  String themeToggleSemantic(String label) =>
      isEn ? 'App theme, $label' : 'Tema aplikasi, $label';
  String get notificationsRowTitle => _t('Notifikasi', 'Notifications');
  String get languageRowTitle => _t('Bahasa', 'Language');
  String get languageOptionId => _t('Indonesia', 'Indonesian');
  String get languageOptionEn => _t('Inggris', 'English');
  String get systemPermissionsRowTitle =>
      _t('Izin Sistem', 'System Permissions');
  String get sessionLogsRowTitle => _t('Log Sesi', 'Session Logs');
  String get termsShortTitle => _t('S&K', 'T&C');
  String get enginePresetEco => _t('Hemat', 'Eco');
  String get enginePresetBalanced => _t('Sedang', 'Balanced');
  String get enginePresetFast => _t('Cepat', 'Fast');
  String get enginePresetAggressive => _t('Agresif', 'Aggressive');
  String get engineDescEco => _t(
        'Cek tiap 30 menit saat layar mati',
        'Check every 30 mins when idle',
      );
  String get engineDescBalanced => _t(
        'Cek tiap 15 menit (seimbang)',
        'Check every 15 mins (balanced)',
      );
  String get engineDescFast => _t(
        'Layanan aktif & cek tiap 10 menit',
        'Active service every 10 mins',
      );
  String get engineDescAggressive => _t(
        'Layanan aktif & cek tiap 5 menit',
        'Active service every 5 mins',
      );
  String get loadingAllCoursesSemesters => _t(
        'Mengambil seluruh mata kuliah dari semua semester...',
        'Fetching courses across all semesters...',
      );

  // --- App Icon Picker ---
  String get appIconPickerSubtitle => _t(
        'Pilih tampilan ikon di layar utama',
        'Choose your home screen launcher icon',
      );
  String iconChangedSnack(String label) =>
      isEn ? 'App icon changed to $label.' : 'Ikon aplikasi diubah ke $label.';
  String get iconChangeFailedSnack => _t(
        'Gagal mengganti ikon aplikasi. Coba lagi.',
        'Failed to change app icon. Try again.',
      );
  String get iconUpdateDelayNote => _t(
        'Peluncur Android memperbarui ikon dalam 1 sampai 2 detik.',
        'Android launcher updates the icon in 1 to 2 seconds.',
      );
  String appIconSemantic(String label) => isEn ? '$label Icon' : 'Ikon $label';

  String iconLabel(String id, String fallback) {
    if (!isEn) return fallback;
    return switch (id) {
      'default' => 'Default',
      'dark' => 'Dark',
      'lebaran' => 'Lebaran',
      'lebaran_dark' => 'Lebaran Dark',
      'christmas' => 'Christmas',
      'christmas_dark' => 'Christmas Dark',
      'imlek' => 'Imlek',
      'imlek_dark' => 'Imlek Dark',
      _ => fallback,
    };
  }

  // --- Terms Screen ---
  String get termsTitle => _t('Syarat & Ketentuan', 'Terms & Conditions');
  String get termsReadApproveSubtitle => _t(
        'Baca & setujui sebelum melanjutkan',
        'Read & accept before continuing',
      );
  String get termsBrandName => 'SPADA UPNYK (Unofficial)';
  String get termsDeveloperCredit =>
      _t('Dikembangkan oleh Nandito Setyawan', 'Developed by Nandito Setyawan');
  String copyGithubSemantic(String url) =>
      isEn ? 'Copy GitHub link $url' : 'Salin tautan GitHub $url';
  String get githubCopiedSnack => _t(
        'Tautan GitHub disalin ke papan klip.',
        'GitHub link copied to clipboard.',
      );
  String get termsUsageHeading => _t('Ketentuan Penggunaan', 'Terms of Use');
  String get termsPara1 => _t(
        'Aplikasi ini dibuat sebagai proyek pribadi (unofficial), '
        'bukan berasal dari pihak resmi instansi terkait, dan '
        'tidak diperuntukkan untuk tujuan komersial.',
        'This app is built as an unofficial personal project, '
        'is not affiliated with any official university entity, and '
        'is not intended for commercial use.',
      );
  String get termsPara2 => _t(
        'Dilarang memperjual-belikan atau mendistribusikan ulang '
        'aplikasi ini untuk kepentingan komersial tanpa izin '
        'tertulis dari pengembang.',
        'Reselling or redistributing this app for commercial '
        'purposes without written permission from the developer '
        'is prohibited.',
      );
  String get termsPara3 => _t(
        'Dengan mengunduh dan menggunakan aplikasi ini, Anda '
        'menyetujui segala efek maupun akibat yang timbul dari '
        'penggunaannya serta membebaskan kreator dari segala '
        'bentuk tanggung jawab dan tuntutan.',
        'By downloading and using this app, you accept all effects '
        'and consequences resulting from its use and release the '
        'creator from any liability or claims.',
      );
  String get agreeAndContinue => _t('Setuju & Lanjutkan', 'Agree & Continue');
  String get termsConsentSemantic =>
      _t('Persetujuan Syarat dan Ketentuan', 'Terms and Conditions Consent');
  String get termsLockedCheckLabel => _t(
        'Saya telah membaca dan menyetujui S&K di atas.',
        'I have read and agreed to the Terms above.',
      );
  String get termsGateCheckLabel => _t(
        'Saya menyetujui S&K serta membebaskan kreator dari tanggung jawab.',
        'I agree to the Terms and release the creator from liability.',
      );

  // --- Auth Lock Screen ---
  String get lockHeadlineSuccess => _t('Berhasil dibuka', 'Unlocked');
  String get lockHeadlineUnavailable =>
      _t('Kunci perangkat belum aktif', 'Device lock unavailable');
  String get lockHeadlineFailed =>
      _t('Verifikasi gagal', 'Verification failed');
  String get lockHeadlineError =>
      _t('Sensor belum siap', 'Sensor not ready');
  String get lockHeadlineDefault =>
      _t('Akses SPADA terkunci', 'SPADA access locked');
  String get lockMsgSuccess => _t(
        'Identitas terverifikasi. Mengarahkan ke beranda SPADA UPNYK.',
        'Identity verified. Opening SPADA UPNYK home.',
      );
  String get lockMsgUnavailable => _t(
        'Atur kunci layar atau biometrik di pengaturan HP Anda agar data akademik tetap terlindungi.',
        'Set a screen lock or biometric in your device settings to keep academic data safe.',
      );
  String get lockMsgFailed => _t(
        'Verifikasi tidak cocok. Ketuk tombol di bawah untuk mencoba lagi.',
        'Verification did not match. Tap below to try again.',
      );
  String get lockMsgCancelled => _t(
        'Verifikasi dibatalkan. Ketuk tombol di bawah untuk mencoba lagi.',
        'Verification cancelled. Tap below to try again.',
      );
  String get lockMsgError => _t(
        'Verifikasi biometrik belum dapat dijalankan saat ini. Ketuk tombol di bawah untuk mencoba lagi.',
        'Biometric check cannot run right now. Tap below to try again.',
      );
  String get lockMsgDefault => _t(
        'Gunakan sidik jari atau kunci layar perangkat untuk melanjutkan ke SPADA UPNYK.',
        'Use fingerprint or device lock to continue to SPADA UPNYK.',
      );
  String get lockStatusUnlocked => _t('Terbuka', 'Unlocked');
  String get lockStatusNone => _t('Tanpa kunci', 'Unlocked');
  String get lockStatusFailed => _t('Gagal', 'Failed');
  String get lockStatusError => _t('Terganggu', 'Unavailable');
  String get lockStatusLocked => _t('Terkunci', 'Locked');
  String get lockTapCrestSemantic =>
      _t('Ketuk perisai untuk membuka kunci', 'Tap shield to unlock');
  String autoLockTimeoutNote(int minutes) => isEn
      ? 'Auto-locks after $minutes mins of inactivity.'
      : 'Terkunci otomatis setelah $minutes menit tidak dibuka.';
  String get continueWithoutLock =>
      _t('Lanjutkan tanpa kunci', 'Continue without lock');
  String get unlockButton => _t('Buka Kunci', 'Unlock');
  String get biometricPromptReason => _t(
        'Verifikasi identitas untuk membuka SPADA UPNYK',
        'Verify your identity to unlock SPADA UPNYK',
      );

  // --- Credentials Screen ---
  String verifyToUpdateCred(String user) => isEn
      ? 'Verify device to update credentials for $user'
      : 'Verifikasi perangkat untuk memperbarui kredensial $user';
  String verifyToEditCred(String user) => isEn
      ? 'Verify device to edit credentials for $user'
      : 'Verifikasi perangkat untuk mengedit kredensial $user';
  String failedSaveCred(String err) => isEn
      ? 'Failed to save credentials: $err'
      : 'Gagal menyimpan kredensial: $err';
  String failedUpdateCred(String err) => isEn
      ? 'Failed to update credentials: $err'
      : 'Gagal memperbarui kredensial: $err';
  String deleteUserTitle(String user) =>
      isEn ? 'Delete $user?' : 'Hapus $user?';
  String get addCredentialTitle => _t('Tambah Kredensial', 'Add Credentials');
  String get editCredentialTitle => _t('Edit Kredensial', 'Edit Credentials');
  String get longPressCredHint => _t(
        'Tekan & tahan kartu ini untuk membuka menu edit.',
        'Long press this card to open the edit menu.',
      );
  String get tapToAddLabel => _t('Klik untuk tambah', 'Tap to add');
  String deleteCredSemantic(String user) =>
      isEn ? 'Delete credentials for $user' : 'Hapus kredensial $user';
  String get nimLabel => 'NIM';
  String get enterSpadaNim => _t('Masukkan NIM SPADA', 'Enter SPADA NIM');
  String get passwordLabel => 'Password';
  String get enterPasswordHint => _t('Masukkan password', 'Enter password');
  String get showPassword => _t('Lihat password', 'Show password');
  String get hidePassword => _t('Sembunyikan password', 'Hide password');
  String get enableDeviceLockHint => _t(
        'Aktifkan kunci layar (PIN, pola, sandi, atau sidik jari) di Pengaturan HP.',
        'Enable device lock (PIN, pattern, password, or fingerprint) in phone Settings.',
      );
  String get authCancelledOrFailed => _t(
        'Verifikasi dibatalkan atau gagal. Coba lagi.',
        'Verification cancelled or failed. Try again.',
      );
  String get authUnavailableNow => _t(
        'Verifikasi perangkat belum dapat dijalankan saat ini.',
        'Device verification cannot run right now.',
      );
  String get verifyingLabel => _t('Verifikasi...', 'Verifying...');
  String get editLabel => 'Edit';

  // --- Notifications Inbox, Sound Sheet & Sound Picker ---
  String get inboxExpiredSnack => _t(
        'Sesi SPADA kedaluwarsa. Masuk ulang untuk menyegarkan notifikasi resmi.',
        'SPADA session expired. Sign in again to refresh official notifications.',
      );
  String get inboxRefreshFailedSnack => _t(
        'Gagal menyegarkan notifikasi SPADA.',
        'Failed to refresh SPADA notifications.',
      );
  String get refreshInboxTooltip => _t(
        'Muat ulang notifikasi dari SPADA',
        'Refresh notifications from SPADA',
      );
  String failedLoadInbox(String err) => isEn
      ? 'Failed to load notifications: $err'
      : 'Gagal memuat notifikasi: $err';
  String unreadCountText(int n) =>
      isEn ? '$n unread' : '$n belum dibaca';
  String get markAllRead => _t('Tandai semua dibaca', 'Mark all read');
  String get tabOfficialSpada => _t('Resmi SPADA', 'Official SPADA');
  String get tabReminders => _t('Pengingat', 'Reminders');
  String get timeJustNow => _t('Baru saja', 'Just now');
  String timeMinutesAgo(int m) => isEn ? '${m}m ago' : '$m mnt lalu';
  String timeHoursAgo(int h) => isEn ? '${h}h ago' : '$h jam lalu';
  String get emptyInboxAll => _t(
        'Belum ada riwayat notifikasi masuk. Tarik ke bawah untuk memeriksa lonceng SPADA.',
        'No notifications yet. Pull down to check for SPADA updates.',
      );
  String get emptyInboxOfficial => _t(
        'Belum ada notifikasi resmi SPADA (tanda terima tugas, forum, atau nilai).',
        'No official SPADA notifications (submissions, forum, or grades) yet.',
      );
  String get emptyInboxReminders => _t(
        'Belum ada riwayat pengingat deadline, materi baru, atau presensi dari aplikasi.',
        'No local deadline, material, or attendance reminders yet.',
      );

  // Sound sheet & picker
  String get setSoundLabel => _t('Setel Suara', 'Set Sound');
  String get useCategoryDefaults => _t(
        'Gunakan bawaan masing-masing kategori',
        'Use each category\'s default',
      );
  String get followGlobalSound => _t('Ikuti Setel Suara', 'Follow Default');
  String followGlobalSoundNamed(String label) =>
      isEn ? 'Follow Default ($label)' : 'Ikuti Setel Suara ($label)';
  String get soundMaterialTitle => _t('Materi Baru Masuk', 'New Course Material');
  String get soundDeadlineSoonTitle =>
      _t('H-5 Jam Sebelum Deadline', '5 Hours Before Deadline');
  String get soundDeadlineClosedTitle =>
      _t('Deadline Ditutup', 'Deadline Closed');
  String get soundAttendanceTitle =>
      _t('Jam Presensi Matkul', 'Class Attendance Time');
  String get pickMaterialSoundTitle =>
      _t('Suara Materi Baru Masuk', 'New Material Sound');
  String get pickDeadlineSoonSoundTitle =>
      _t('Suara H-5 Jam Sebelum Deadline', '5h Deadline Sound');
  String get pickDeadlineClosedSoundTitle =>
      _t('Suara Deadline Ditutup', 'Deadline Closed Sound');
  String get pickAttendanceSoundTitle =>
      _t('Suara Jam Presensi Matkul', 'Attendance Reminder Sound');
  String get cannotPlayAudio =>
      _t('Audio tidak dapat diputar.', 'Cannot play audio.');
  String get delayedTestQueuedSnack => _t(
        'Notifikasi uji akan muncul dalam 5 detik.',
        'A test notification will arrive in 5 seconds.',
      );
  String get delayedTestTitle =>
      _t('Pengingat Tunda 5 Detik · SPADA', '5s Delayed Test · SPADA');
  String get delayedTestBody => _t(
        'Notifikasi tetap masuk meski layar atau aplikasi terkunci.',
        'Notifications arrive even when the screen or app is locked.',
      );
  String get chooseFileBtn => _t('Pilih File', 'Choose File');
  String get changeBtn => _t('Ubah', 'Change');
  String get maxVolumeLabel => 'Volume 100%';
  String get maxVolumeDisabledSub => _t(
        'Nonaktif · mengikuti volume HP',
        'Off · follows device volume',
      );
  String get maxVolumeDndGrantedSub => _t(
        'Aktif · volume 100% & tembus Jangan Ganggu',
        'On · 100% volume & bypasses Do Not Disturb',
      );
  String get maxVolumeUrgentSub =>
      _t('Mode 100% saat mendesak', '100% volume on urgent alerts');
  String get testDelayedNotifTitle =>
      _t('Uji Notifikasi Tunda (5 detik lagi)', 'Test Delayed Alert (in 5s)');
  String get testDelayedNotifSub =>
      _t('Tekan untuk uji coba', 'Tap to test');
  String get pauseAudioTooltip => _t('Jeda suara', 'Pause audio');
  String get playAudioTooltip => _t('Putar suara', 'Play audio');

  String get pickAudioTitle => _t('Pilih Audio', 'Choose Audio');
  String get soundDefaultLabel => _t('Bawaan (Default)', 'Default');
  String get soundUrgentLabel => _t('Mendesak (Urgent)', 'Urgent');
  String get soundLightLabel => _t('Pesan (Ringan)', 'Light Ping');
  String get soundCustomLabel => _t('Audio Kustom', 'Custom Audio');
  String get soundSystemToneLabel => _t('Nada Sistem HP', 'Device System Tone');
  String get soundDefaultDesc =>
      _t('Lonceng notifikasi standar', 'Standard notification chime');
  String get soundUrgentDesc =>
      _t('Nada tegas berulang 3 kali', 'Distinct tone repeated 3 times');
  String get soundLightDesc =>
      _t('Nada ringan singkat', 'Short subtle notification');
  String get pickCustomFileBtn =>
      _t('Pilih File Audio (MP3/WAV)', 'Pick Audio File (MP3/WAV)');
  String get yourCustomAudioTitle => _t('Audio Kustom Anda', 'Your Custom Audio');
  String get noCustomAudioHint => _t(
        'Belum ada file audio kustom. Ketuk "Pilih File Audio" di atas.',
        'No custom audio files yet. Tap "Pick Audio File" above.',
      );
  String get customAudioSubtitle =>
      _t('File audio kustom', 'Custom audio file');
  String get builtInSoundsHeading =>
      _t('Suara Bawaan Aplikasi', 'Built-in App Sounds');
  String get stopPreviewTooltip =>
      _t('Hentikan pratinjau', 'Stop preview');
  String get playPreviewTooltip => _t('Putar pratinjau', 'Play preview');
  String get removeFromListTooltip =>
      _t('Hapus dari daftar', 'Remove from list');
  String get soundTutorialHint => _t(
        'Lihat opsi audio di sini atau tutup untuk melanjutkan tutorial.',
        'Preview sound options here or close to continue the tutorial.',
      );

  // --- Permissions & Session Logs & Notification Rules ---
  String get permissionsSubtitle => _t(
        'Notifikasi, latar belakang, & alarm',
        'Notifications, background & alarms',
      );
  String get permNotifTitle => _t('Izin Notifikasi', 'Notification Permission');
  String get permNotifDesc => _t(
        'Kompatibel Android 8 hingga terbaru agar pemberitahuan materi, tugas, dan presensi masuk tepat waktu.',
        'Required so material, deadline, and attendance alerts arrive on time.',
      );
  String get permAllowed => _t('Diizinkan', 'Allowed');
  String get permRequestBtn => _t('Minta izin', 'Allow');
  String get permEnableFromSettings => _t(
        'Aktifkan izin notifikasi lewat Pengaturan Aplikasi.',
        'Enable notification permission in App Settings.',
      );
  String get permBatteryTitle =>
      _t('Abaikan Optimasi Baterai', 'Ignore Battery Optimization');
  String get permBatteryDesc => _t(
        'Menjaga layanan latar dan pengingat tidak dihentikan paksa saat layar mati.',
        'Keeps background checks and reminders running when the screen is off.',
      );
  String get permOpenException => _t('Buka pengecualian', 'Open exception');
  String get permExactAlarmTitle =>
      _t('Alarm & Pengingat Tepat Waktu', 'Exact Alarms & Reminders');
  String get permExactAlarmDesc => _t(
        'Memastikan pengingat H-5 jam dan jam presensi matkul bunyi tepat menitnya.',
        'Ensures 5-hour deadline and attendance reminders fire on the exact minute.',
      );
  String get permAllowAlarm => _t('Izinkan alarm', 'Allow alarm');
  String backgroundActiveSites(int n) => isEn
      ? 'Background monitoring active ($n site).'
      : 'Pemantauan latar aktif ($n situs).';
  String get backgroundIdle => _t(
        'Pemantauan latar belum berjalan.',
        'Background monitoring is inactive.',
      );
  String get stopBtn => _t('Hentikan', 'Stop');
  String get startBtn => _t('Mulai', 'Start');
  String get openSystemAppSettings =>
      _t('Buka pengaturan aplikasi sistem', 'Open system app settings');
  String get statusInactive => _t('Belum Aktif', 'Inactive');

  String get cleanLogsTitle => _t('Bersihkan log sesi?', 'Clear session logs?');
  String cleanLogsDesc(String siteName) => isEn
      ? 'All logs for "$siteName" will be deleted.'
      : 'Seluruh riwayat untuk "$siteName" akan dihapus.';
  String get cleanLogsBtn => _t('Bersihkan', 'Clear');
  String get cleanLogsTooltip => _t('Bersihkan log', 'Clear logs');
  String failedLoadLogs(Object e) =>
      isEn ? 'Failed to load logs: $e' : 'Gagal memuat log: $e';
  String get noLogsForFilter => _t(
        'Belum ada catatan untuk filter ini.',
        'No entries for this filter yet.',
      );
  String get loadMoreBtn => _t('Muat lebih banyak', 'Load more');

  String rulesTitle(String siteName) => isEn
      ? 'Notification Rules · $siteName'
      : 'Aturan Notifikasi · $siteName';
  String get addRuleTooltip => _t('Tambah aturan', 'Add rule');
  String get deleteRuleTitle => _t('Hapus aturan?', 'Delete rule?');
  String deleteRuleDesc(String name) => isEn
      ? 'Rule "$name" and its channel will be deleted.'
      : 'Aturan "$name" dan kanalnya akan dihapus.';
  String get noKeywordRulesDesc => _t(
        'Belum ada aturan kata kunci. Notifikasi akan memakai nada standar.',
        'No keyword rules yet. Notifications use the default sound.',
      );
  String ruleSentTest(String channelId) => isEn
      ? 'Test notification sent ($channelId).'
      : 'Notifikasi uji dikirim ($channelId).';
  String get newRuleTitle => _t('Aturan baru', 'New rule');
  String get editRuleTitle => _t('Ubah aturan', 'Edit rule');
  String get ruleNameLabel => _t('Nama aturan', 'Rule name');
  String get ruleNameHint => _t('Mis. Tugas mendesak', 'e.g. Urgent tasks');
  String get ruleKeywordLabel =>
      _t('Kata kunci / Regex', 'Keywords / Regex');
  String get ruleKeywordHint =>
      _t('tugas, kuis, deadline', 'assignment, quiz, deadline');
  String get matchTargetLabel => _t('Target pencocokan', 'Match target');
  String get ruleSoundSheetTitle =>
      _t('Suara Aturan Notifikasi', 'Rule Notification Sound');
  String get ruleSoundFieldLabel =>
      _t('Suara notifikasi (bawaan / file HP)', 'Notification sound');
  String get rulePriorityLabel =>
      _t('Prioritas (lebih besar didahulukan)', 'Priority (higher runs first)');
  String get ruleVibrationSwitch =>
      _t('Aktifkan getaran', 'Enable vibration');
  String get testSoundBtn => _t('Uji bunyi', 'Test sound');

  // --- Search / Voice / Auth Dialogs / Sync Dialog / Credential Bar / Reauth / Browser ---
  String get listeningStatus => _t('Mendengarkan suara...', 'Listening...');
  String get clearSearchTooltip => _t('Hapus pencarian', 'Clear search');
  String get voiceSearchTooltip => _t('Cari dengan suara', 'Voice search');
  String get closeVoiceSearchTooltip =>
      _t('Tutup pencarian suara', 'Close voice search');
  String get speechUnavailable => _t(
        'Layanan pengenalan suara tidak tersedia di perangkat ini.',
        'Speech recognition is unavailable on this device.',
      );
  String get speechNotRecognized => _t(
        'Suara belum terbaca. Coba ucapkan lebih jelas.',
        'Could not hear clearly. Please speak again.',
      );
  String get speechFailed => _t(
        'Pengenalan suara gagal. Ketuk coba lagi.',
        'Voice recognition failed. Tap to retry.',
      );
  String get micPausedBg => _t(
        'Mikrofon dijeda saat aplikasi di latar belakang.',
        'Microphone paused while app is in background.',
      );
  String get preparingMic => _t('Menyiapkan mikrofon...', 'Preparing mic...');
  String get listeningShort => _t('Mendengarkan...', 'Listening...');
  String get processingSpeech => _t('Memproses...', 'Processing...');
  String get doneSpeech => _t('Selesai', 'Done');
  String get noSpeechReadShort =>
      _t('Suara belum terbaca.', 'No speech detected.');

  String get spadaInactiveTitle => _t('SPADA Belum Aktif', 'SPADA Not Signed In');
  String get pleaseLoginFirst =>
      _t('Silakan login terlebih dahulu', 'Please sign in first');
  String get loginAction => 'Login';
  String get loggingInSpada =>
      _t('Masuk ke akun SPADA...', 'Signing in to SPADA...');
  String accountLabel(String user) => isEn ? 'Account $user' : 'Akun $user';
  String autoLoginFailedWithMsg(String user, String msg) => isEn
      ? 'NIM $user: $msg Check Credentials or sign in via Web Portal.'
      : 'NIM $user: $msg Periksa sandi di Kredensial atau masuk lewat Portal Web.';
  String autoLoginFailedGeneric(String user) => isEn
      ? 'Auto-login for NIM $user failed. Check Credentials or sign in via Web Portal.'
      : 'Login otomatis NIM $user gagal. Periksa sandi di Kredensial atau masuk lewat Portal Web.';
  String get signInSpadaDialogTitle =>
      _t('Masuk Akun SPADA', 'Sign In to SPADA');
  String get pickSavedAccountSub => _t(
        'Pilih akun tersimpan untuk masuk otomatis',
        'Choose a saved account for auto sign-in',
      );
  String get useAnotherAccount =>
      _t('Masuk dengan akun lain', 'Sign in with another account');

  String get spadaAccountLabel => _t('Akun SPADA', 'SPADA Account');
  String get navSessionActive => _t('Sesi Aktif', 'Active');
  String get navSessionExpired => _t('Sesi Habis', 'Expired');
  String get navSessionRecovering => _t('Memulihkan', 'Recovering');
  String get navSessionManual => _t('Perlu Masuk Ulang', 'Relogin Needed');
  String get navSessionLoggedOut => _t('Belum Login', 'Signed Out');

  // Sync dialog & service progress
  String get processingSpadaData =>
      _t('Memproses data SPADA', 'Processing SPADA data');
  String get preparingYourSpadaData =>
      _t('Menyiapkan data SPADA Anda', 'Preparing your SPADA data');
  String get contactingAllSemesters => _t(
        'Menghubungi portal untuk semua semester',
        'Contacting portal for all semesters',
      );
  String get contactingActiveSemester => _t(
        'Menghubungi portal untuk semester aktif',
        'Contacting portal for active semester',
      );
  String get continueInBackground =>
      _t('Lanjutkan di Latar', 'Run in Background');
  String get syncSuccessTitle => _t('Sukses', 'Done');
  String get syncFailedTitle => _t('Sinkronisasi Gagal', 'Sync Failed');
  String get statCoursesLabel => _t('Mata Kuliah', 'Courses');
  String get statNewMaterialsLabel => _t('Materi Baru', 'New Materials');
  String get statNewTasksLabel => _t('Tugas Baru', 'New Tasks');
  String get failedConnectSpada =>
      _t('Gagal terhubung ke server SPADA.', 'Failed to reach SPADA server.');
  String get signInViaWebPortal =>
      _t('Masuk lewat Portal Web', 'Sign in via Web Portal');
  String syncSummaryMessage(int courses, int mats, int tasks) => isEn
      ? '$courses courses · $mats new materials · $tasks new tasks.'
      : '$courses mata kuliah · $mats materi baru · $tasks tugas baru.';
  String courseCountSubtitle(int courses) =>
      isEn ? (courses == 1 ? '1 course' : '$courses courses') : '$courses mata kuliah';

  // Browser screen & Credential bar & Reauth
  String updatePassPrompt(String siteName) => isEn
      ? 'Update password for $siteName?'
      : 'Perbarui kata sandi $siteName?';
  String savePassPrompt(String siteName) => isEn
      ? 'Save login for $siteName?'
      : 'Simpan login untuk $siteName?';
  String pendingAccountEncrypted(String user) => isEn
      ? 'Account: $user · Saved encrypted'
      : 'Akun: $user · Disimpan terenkripsi';
  String get neverSaveBtn => _t('Jangan', 'Not now');
  String fillAccountBtn(String user) => isEn ? 'Fill: $user' : 'Isi: $user';
  String get fillAndLoginBtn => _t('Isi & Masuk', 'Fill & Sign In');
  String get anotherAccountShort => _t('Akun lain', 'Other');
  String get noSavedLoginYet => _t(
        'Belum ada login tersimpan untuk akun ini.',
        'No saved credentials for this account yet.',
      );
  String get singleSignInTagline => _t(
        'Masuk sekali, tanpa login ulang',
        'Sign in once, stay signed in',
      );
  String get chooseAccountSemantic => _t('Pilih akun', 'Choose account');
  String get dismissSuggestionSemantic =>
      _t('Tutup saran', 'Dismiss suggestion');
  String get backToAppTooltip => _t('Kembali ke aplikasi', 'Back to app');
  String get backToAppBtn => _t('Kembali ke Aplikasi', 'Back to App');
  String get syncCookieNowTooltip =>
      _t('Sinkronkan cookie sekarang', 'Sync cookies now');
  String get resetAutoLoginTooltip =>
      _t('Reset auto-login', 'Reset auto-login');
  String get connectingSpada => _t('Menghubungkan ke SPADA...', 'Connecting to SPADA...');
  String get spadaSlowNotResponding =>
      _t('Server SPADA Belum Merespons', 'SPADA Server Not Responding');
  String get spadaSlowDesc => _t(
        'Server kampus sedang lambat atau maintenance. Anda dapat memuat ulang atau kembali dulu.',
        'Campus server is slow or under maintenance. Try reloading or go back for now.',
      );
  String get failedConnectSpadaTitle =>
      _t('Gagal Terhubung ke SPADA', 'Failed to Reach SPADA');
  String get spadaTimeoutError => _t(
        'Server SPADA UPNYK tidak merespons (timeout). Server kampus mungkin sedang sibuk atau maintenance.',
        'SPADA UPNYK timed out. Campus server may be busy or under maintenance.',
      );
  String get spadaUnreachableError => _t(
        'Tidak dapat menjangkau server SPADA. Periksa koneksi internet Anda lalu coba lagi.',
        'Cannot reach SPADA server. Check your internet connection and retry.',
      );
  String get spadaResetError => _t(
        'Koneksi ke server SPADA terputus. Coba muat ulang beberapa saat lagi.',
        'Connection to SPADA dropped. Try reloading in a moment.',
      );
  String failedLoadPage(String raw) => isEn
      ? 'Failed to load page: $raw'
      : 'Gagal memuat halaman: $raw';
  String credSavedAutoSnack(String siteName) => isEn
      ? 'Credentials for "$siteName" saved automatically.'
      : 'Kredensial untuk "$siteName" disimpan otomatis.';
  String get cookieSyncedSnack =>
      _t('Cookie tersinkron ke brankas.', 'Cookies synced to vault.');
  String get cookieNoneSnack =>
      _t('Belum ada cookie untuk disinkronkan.', 'No cookies to sync yet.');
  String get cookieFailedSnack =>
      _t('Sinkronisasi cookie gagal.', 'Cookie sync failed.');
  String get cookieUpToDateSnack =>
      _t('Cookie sudah terbaru.', 'Cookies are already up to date.');
  String get spadaConnectedSnack => _t(
        'Akun SPADA berhasil terhubung. Mengambil mata kuliah, tugas, dan presensi.',
        'SPADA connected. Fetching courses, tasks, and attendance.',
      );
  String spadaServerHttpError(int code) => isEn
      ? 'SPADA server issue (HTTP $code). Try again shortly.'
      : 'Server SPADA sedang gangguan (HTTP $code). Coba lagi beberapa saat.';
  String serverHttpError(int code) =>
      isEn ? 'Server returned HTTP $code.' : 'Server membalas HTTP $code.';
  String get pickVaultAccountTitle => _t(
        'Pilih akun tersimpan dari brankas',
        'Choose a saved account from the vault',
      );
  String get passwordHiddenNote => _t(
        'Password tidak ditampilkan demi keamanan.',
        'Passwords are hidden for security.',
      );
  String fromSiteLabel(String name) => isEn ? 'From: $name' : 'Dari: $name';
  String manualLoginNeeded(String reason) => isEn
      ? 'Manual login required ($reason).'
      : 'Login manual diperlukan ($reason).';
  String invalidTlsCert(String host, String detail) => isEn
      ? 'TLS certificate for $host is invalid ($detail).'
      : 'Sertifikat TLS $host tidak valid ($detail).';
  String accountWithNimSemantic(String name, String nim) =>
      isEn ? 'Account $name, ID $nim' : 'Akun $name, NIM $nim';
  String nimSemantic(String nim) => isEn ? 'ID $nim' : 'NIM $nim';
  String get speechAndroidOnly => _t(
        'Input suara hanya tersedia di perangkat Android.',
        'Voice input is only available on Android devices.',
      );
  String get speechInputUnavailable => _t(
        'Layanan input suara tidak tersedia di perangkat ini.',
        'Voice input service is unavailable on this device.',
      );
  String get reauthPreparing =>
      _t('Menyiapkan login ulang...', 'Preparing sign-in...');
  String get reauthFilling =>
      _t('Mengisi kredensial aman...', 'Filling saved credentials...');
  String get reauthSubmitting =>
      _t('Masuk ke portal SPADA...', 'Signing in to SPADA...');
  String get reauthVerifying =>
      _t('Memverifikasi sesi aktif...', 'Verifying active session...');
  String get reauthOverlayTitle =>
      _t('Memulihkan sesi SPADA', 'Restoring SPADA session');

  // --- Background / Notifications / Sync Messages ---
  String get notifNewMaterialPrefix => _t('Materi baru', 'New material');
  String get notifNewTaskPrefix => _t('Tugas baru', 'New task');
  String get notifDeadlineSoonTitle =>
      _t('5 Jam Menuju Deadline', '5 Hours to Deadline');
  String get notifDeadlineClosedTitle =>
      _t('Deadline Ditutup', 'Deadline Closed');
  String get notifAttendanceSoonTitle =>
      _t('Presensi Segera Buka', 'Attendance Opening Soon');
  String get notifAttendanceOpenTitle =>
      _t('Presensi Dibuka', 'Attendance Open');
  String get notifAttendanceClassTimePrefix =>
      _t('Jam Presensi', 'Class Attendance');
  String notifDeadlinePendingCount(String itemTitle, int pending) => isEn
      ? '$itemTitle ($pending pending tasks).'
      : '$itemTitle (${pending} tugas belum dikumpulkan).';
  String notifDeadlineUrgentRem(
    String itemTitle,
    String remLabel,
    int pending,
  ) =>
      isEn
          ? '$itemTitle, $remLabel left ($pending pending).'
          : '$itemTitle, sisa $remLabel ($pending tugas belum dikumpulkan).';
  String notifDeadlineExpiredBody(String itemTitle) => isEn
      ? '$itemTitle just passed its submission deadline.'
      : '$itemTitle baru saja melewati batas waktu pengumpulan.';
  String notifAttendanceSoonBody(String desc, int mins) => isEn
      ? '$desc opens in ~$mins mins.'
      : '$desc dibuka dalam ~$mins menit.';
  String notifAttendanceOpenBody(String desc, String range) => isEn
      ? '$desc ($range) is active. Tap to submit attendance.'
      : '$desc ($range) aktif. Ketuk untuk isi kehadiran.';
  String notifScheduleSoonTitle(String courseName, int mins) => isEn
      ? 'Attendance $courseName (in $mins min)'
      : 'Presensi $courseName ($mins mnt lagi)';
  String notifScheduleSoonBody(
    String dayName,
    String timeRange,
    String cleanLabel,
  ) =>
      isEn
          ? 'Schedule $dayName $timeRange${cleanLabel.isNotEmpty ? ' · $cleanLabel' : ''}.'
          : 'Jadwal $dayName $timeRange${cleanLabel.isNotEmpty ? ' · $cleanLabel' : ''}.';
  String notifScheduleNowBody(String timeRange) => isEn
      ? 'Schedule $timeRange is ongoing. Tap to open SPADA.'
      : 'Jadwal $timeRange sedang berlangsung. Ketuk untuk membuka SPADA.';

  String get syncFetchingAll =>
      _t('Mengambil semua mata kuliah...', 'Fetching all courses...');
  String get syncCheckingAll => _t(
        'Memeriksa semua mata kuliah dari semua semester',
        'Checking courses from all semesters',
      );
  String get syncFetchingCurrent => _t(
        'Mengambil mata kuliah semester aktif...',
        'Fetching active semester courses...',
      );
  String get syncCheckingCurrent => _t(
        'Memeriksa mata kuliah semester aktif',
        'Checking active semester courses',
      );
  String syncCourseProgress(int done, int total, String courseName) => isEn
      ? '$done of $total courses · $courseName'
      : '$done dari $total matkul · $courseName';
  String get syncBuildingReminders => _t(
        'Menyusun pengingat deadline & presensi...',
        'Building deadline & attendance reminders...',
      );
  String get syncSavingLocal => _t(
        'Menyimpan jadwal lokal & notifikasi',
        'Saving local schedules & alerts',
      );
  String get syncDone => _t('Sinkronisasi selesai', 'Sync complete');
  String syncCoursesUpdated(int count) => isEn
      ? (count == 1 ? '1 course updated' : '$count courses updated')
      : '$count mata kuliah diperbarui';
  String get contactingUpnykPortal => _t(
        'Menghubungi portal akademik UPNYK',
        'Contacting UPNYK academic portal',
      );
  String get fetchingAllTimelines => _t(
        'Mengambil jadwal semua semester...',
        'Fetching all semester timelines...',
      );
  String get fetchingCurrentTimeline => _t(
        'Mengambil jadwal semester aktif...',
        'Fetching active semester timeline...',
      );
  String get scanningAllMaterials => _t(
        'Memindai semua materi...',
        'Scanning all materials...',
      );
  String get scanningCurrentMaterials => _t(
        'Memindai materi semester aktif...',
        'Scanning active semester materials...',
      );
  String coursesFoundSummary(int count, bool includePast) => isEn
      ? '$count ${includePast ? 'total ' : 'active '}courses found'
      : '$count ${includePast ? 'semua mata kuliah' : 'mata kuliah semester aktif'} ditemukan';
  String preparingCoursesScan(int count, bool includePast) => isEn
      ? 'Preparing $count ${includePast ? '' : 'active '}courses'
      : 'Menyiapkan $count ${includePast ? 'mata kuliah dari semua semester' : 'mata kuliah semester aktif'}';
  String get syncConnectionDropped => _t(
        'Koneksi terputus di tengah sinkronisasi. Data yang sudah masuk tetap aman; ulangi saat sinyal stabil.',
        'Connection dropped mid-sync. Fetched data is safe; retry on a stronger signal.',
      );
  String get invalidSiteUrl =>
      _t('URL situs SPADA tidak valid.', 'Invalid SPADA site URL.');
  String get sessionExpiredOrNotLoggedIn => _t(
        'Sesi SPADA habis atau belum login.',
        'SPADA session expired or not signed in.',
      );
  String get spadaSessionExpiredShort =>
      _t('Sesi SPADA kedaluwarsa.', 'SPADA session expired.');
  String get spadaSessionExpiredRelogin => _t(
        'Sesi SPADA kedaluwarsa. Silakan masuk kembali.',
        'SPADA session expired. Please sign in again.',
      );
  String get unrecognizedCourseList => _t(
        'Respons daftar mata kuliah tidak dikenali.',
        'Unrecognized course list response.',
      );
  String get failedFetchCourseList =>
      _t('Gagal mengambil daftar matkul.', 'Failed to fetch course list.');
  String failedLoadCourseForums(int? code) => isEn
      ? 'Failed to load course forums${code != null ? ' (HTTP $code)' : ''}.'
      : 'Gagal memuat forum mata kuliah${code != null ? ' (HTTP $code)' : ''}.';
  String failedLoadForumTopicsHttp(int? code) => isEn
      ? 'Failed to load forum topics${code != null ? ' (HTTP $code)' : ''}.'
      : 'Gagal memuat topik forum${code != null ? ' (HTTP $code)' : ''}.';
  String failedLoadForumThreadHttp(int? code) => isEn
      ? 'Failed to load forum thread${code != null ? ' (HTTP $code)' : ''}.'
      : 'Gagal memuat diskusi forum${code != null ? ' (HTTP $code)' : ''}.';
  String get notMoodleSite =>
      _t('Situs bukan portal Moodle.', 'Site is not a Moodle portal.');
  String get taskQuizOnlyAction => _t(
        'Aksi ini hanya tersedia untuk tugas dan kuis.',
        'This action is only available for assignments and quizzes.',
      );
  String get taskIdNotReady => _t(
        'ID aktivitas tugas belum siap. Sinkronkan matkul dulu.',
        'Task activity ID is not ready. Sync the course first.',
      );
  String get gradesAccessNotOpened => _t(
        'Dosen belum membuka akses halaman nilai untuk mata kuliah ini.',
        'Grades have not been enabled by the lecturer yet.',
      );
  String failedLoadCourseGrades(int? code) => isEn
      ? 'Failed to load course grades${code != null ? ' (HTTP $code)' : ''}.'
      : 'Gagal memuat nilai mata kuliah${code != null ? ' (HTTP $code)' : ''}.';
  String get connectionDroppedGrades => _t(
        'Koneksi ke SPADA terputus saat memuat nilai. Coba lagi.',
        'Connection to SPADA dropped while loading grades. Try again.',
      );
  String get failedLoadMonthlyCalendar => _t(
        'Gagal memuat data kalender bulanan dari SPADA.',
        'Failed to load monthly calendar data from SPADA.',
      );
  String get forumClosedForCourse => _t(
        'Forum tidak terbuka untuk mata kuliah ini.',
        'Forum is unavailable for this course.',
      );
  String get notifCombinerUnavailable => _t(
        'Combiner notifikasi belum tersedia.',
        'Notification combiner is unavailable.',
      );
  String get failedReadOfficialNotifs => _t(
        'Gagal membaca notifikasi resmi dari SPADA.',
        'Failed to read official notifications from SPADA.',
      );
  String failedLoadCourseParticipants(int? code) => isEn
      ? 'Failed to load participants${code != null ? ' (HTTP $code)' : ''}.'
      : 'Gagal memuat daftar partisipan${code != null ? ' (HTTP $code)' : ''}.';
  String get connectionDroppedParticipants => _t(
        'Koneksi ke SPADA terputus saat memuat partisipan. Coba lagi.',
        'Connection to SPADA dropped while loading participants. Try again.',
      );
  String deadlineSuffixReadable(String formattedDue) =>
      isEn ? ', due $formattedDue' : ', deadline $formattedDue';
  String get semesterCoursesUpdatedTitle => _t(
        'Mata kuliah semester diperbarui',
        'Semester courses updated',
      );
  String semesterCoursesUpdatedBody(int active, int added, int archived) => isEn
      ? '$active active courses ($added new, $archived archived).'
      : '$active matkul aktif ($added baru, $archived diarsipkan).';

  // Background & Notifications & Profile Sync Service
  String get spadaNotLoggedInYet =>
      _t('Belum login SPADA.', 'Not signed in to SPADA.');
  String get syncCancelledMsg =>
      _t('Sinkronisasi dibatalkan.', 'Sync cancelled.');
  String get spadaSessionEndedRelogin => _t(
        'Sesi SPADA berakhir. Silakan login kembali.',
        'SPADA session ended. Please sign in again.',
      );
  String get sessionAutoRestored =>
      _t('Sesi dipulihkan otomatis.', 'Session restored automatically.');
  String get activeSessionExtended =>
      _t('Sesi aktif diperpanjang.', 'Active session extended.');
  String get siteNotifsFallbackTitle =>
      _t('Notifikasi Situs', 'Site Notifications');
  String get newNotifFallbackTitle =>
      _t('Notifikasi baru', 'New notification');
  String testRuleNotifTitle(String ruleName) =>
      isEn ? 'Sound test: $ruleName' : 'Uji suara: $ruleName';
  String get manualLoginOpenSite => _t(
        'Buka situs untuk login manual.',
        'Open site to sign in manually.',
      );
  String manualLoginNeededReason(String reason) => isEn
      ? 'Manual login required ($reason).'
      : 'Login manual dibutuhkan ($reason).';
  String siteSessionAttentionTitle(String siteName) =>
      isEn ? '$siteName: Session needs attention' : '$siteName: Sesi perlu perhatian';
  String get deadlineTaskChannelLabel => _t('Deadline Tugas', 'Task Deadlines');
  String get scheduleChannelLabel => _t('Jadwal Presensi', 'Class Schedule');
  String get materialTaskChannelLabel =>
      _t('Materi & Tugas Baru', 'New Materials & Tasks');
  String arFillFailed(String reason) =>
      isEn ? 'Form fill failed ($reason).' : 'Pengisian form gagal ($reason).';
  String hrHeadlessFillFailed(String reason) => isEn
      ? 'Headless fill failed ($reason).'
      : 'Pengisian headless gagal ($reason).';
  String get hrLoginNoResp => _t(
        'Halaman login tidak merespons.',
        'Login page did not respond.',
      );
  String get hrLoginLoadFail => _t(
        'Gagal memuat halaman login.',
        'Failed to load login page.',
      );
  String get hrCaptchaLog => _t(
        'CAPTCHA terdeteksi pada halaman login.',
        'CAPTCHA detected on login page.',
      );
  String get hrCaptchaMsg => _t(
        'CAPTCHA terdeteksi; login manual dibutuhkan.',
        'CAPTCHA detected; manual sign-in required.',
      );
  String get hrHtmlFormMissing => _t(
        'Form login HTML tidak ditemukan.',
        'HTML login form not found.',
      );
  String get hrHttpCircuitLog => _t(
        'Circuit breaker OPEN pada HTTP form reauth.',
        'Circuit breaker OPEN on HTTP form reauth.',
      );
  String get hrHttpStartLog =>
      _t('Memulai HTTP form reauth.', 'Starting HTTP form reauth.');
  String get hrTotpNeedLog => _t(
        'Kode TOTP diperlukan tetapi secret belum siap.',
        'TOTP code required but secret is missing.',
      );
  String get hrTotpBadMsg =>
      _t('Secret TOTP tidak valid.', 'Invalid TOTP secret.');
  String get hrSubmitFailHttpLog =>
      _t('Pengiriman form login gagal.', 'Login form submission failed.');
  String get hrSubmitFailHttpMsg =>
      _t('Gagal mengirim form.', 'Failed to submit form.');
  String hrLoginRejectedLog(int code) => isEn
      ? 'Login rejected by server (HTTP $code).'
      : 'Login ditolak server (HTTP $code).';
  String get hrLoginRejectedMsg => _t(
        'Kredensial ditolak atau butuh verifikasi tambahan.',
        'Credentials rejected or extra verification required.',
      );
  String get hrCookieNotReceivedLog => _t(
        'Cookie sesi baru tidak diterima.',
        'New session cookies were not received.',
      );
  String get hrEmptyCookieMsg => _t(
        'Cookie kosong pasca-login.',
        'Empty cookies after login.',
      );
  String get hrHttpSuccessLog =>
      _t('HTTP form reauth berhasil.', 'HTTP form reauth succeeded.');
  String get hrHttpRestoredMsg =>
      _t('Sesi dipulihkan via HTTP.', 'Session restored via HTTP.');
  String hrNetworkInterrupted(String typeName) => isEn
      ? 'Connection to SPADA interrupted ($typeName). Try again.'
      : 'Koneksi ke SPADA terganggu ($typeName). Coba lagi.';
  String get hrUnexpectedErrLog => _t(
        'Kesalahan tak terduga saat HTTP reauth.',
        'Unexpected error during HTTP reauth.',
      );
  String get hrFailedRecoverMsg =>
      _t('Gagal memulihkan sesi.', 'Failed to recover session.');
  String syncCourseStageDetail(int completed, int total, String cleanCourse) =>
      isEn
          ? '$completed/$total · $cleanCourse'
          : '$completed/$total · $cleanCourse';
  String evalLog5hSent(String course, String title) => isEn
      ? '5h reminder sent: $course - $title.'
      : 'Pengingat H-5 jam dikirim: $course - $title.';
  String evalLogClosedSent(String course, String title) => isEn
      ? 'Deadline closed alert: $course - $title.'
      : 'Notifikasi deadline ditutup: $course - $title.';
  String evalLogAttLead(String course, int minsLeft) => isEn
      ? 'Attendance reminder $course (in ${minsLeft}m).'
      : 'Pengingat presensi $course ($minsLeft mnt lagi).';
  String get spadaPortalSubtitleShort => 'SPADA UPNYK';
  String get academicNotifsChannelName =>
      _t('Notifikasi Akademik', 'Academic Notifications');
  String get bgServiceActiveTitle =>
      _t('WebVault aktif', 'WebVault active');
  String get bgServicePreparing => _t(
        'Menyiapkan pemantauan sesi...',
        'Preparing session monitor...',
      );
  String get bgJobSkippedActiveMode => _t(
        'Mode Layanan Aktif - JobScheduler dilewati',
        'Active Service mode - JobScheduler skipped',
      );
  String get bgNoActiveSites =>
      _t('Tidak ada situs aktif', 'No active sites');
  String get bgAutoLoginLimit => _t(
        'Batas percobaan auto-login tercapai; butuh login manual.',
        'Auto-login attempt limit reached; manual sign-in required.',
      );
  String bgSyncSummaryStats(int sites, int reqs, int notifs) => isEn
      ? '$sites sites · $reqs req · $notifs alerts'
      : '$sites situs · $reqs req · $notifs notif';
  String bgSiteRestoring(String name) =>
      isEn ? '$name: restoring session...' : '$name: memulihkan sesi...';
  String bgSiteRestored(String name) =>
      isEn ? '$name: session restored' : '$name: sesi dipulihkan';
  String bgSiteManualNeeded(String name) =>
      isEn ? '$name: manual login required' : '$name: login manual dibutuhkan';
  String bgNetworkChangedStatus(String netLabel) => isEn
      ? 'Network changed ($netLabel); checking session...'
      : 'Jaringan berubah ($netLabel); memeriksa sesi...';
  String bgNetworkChangedLog(String netLabel) => isEn
      ? 'Network switched to $netLabel; verifying session.'
      : 'Perpindahan jaringan ke $netLabel; verifikasi sesi.';
  String get bgSwitchedEco => _t('Beralih ke Mode Hemat', 'Switched to Eco mode');
  String bgLoadProfileFailed(String err) => isEn
      ? 'Failed to load site profile: $err'
      : 'Gagal memuat profil situs: $err';
  String bgPingActive(String siteName, String modeLabel) => isEn
      ? '$siteName: active ping ($modeLabel)'
      : '$siteName: ping aktif ($modeLabel)';
  String bgMonitoringSites(int count, String modeLabel) => isEn
      ? 'Monitoring $count sites · $modeLabel'
      : 'Memantau $count situs · $modeLabel';
  String get bgCircuitBreakerReset =>
      _t('Circuit breaker direset.', 'Circuit breaker reset.');
  String get bgServiceStopped =>
      _t('Layanan dihentikan', 'Service stopped');
  String get kaInvalidUrl =>
      _t('URL keep-alive tidak valid.', 'Invalid keep-alive URL.');
  String kaSessionLost(int code) => isEn
      ? 'Session disconnected during keep-alive (HTTP $code).'
      : 'Sesi terputus saat keep-alive (HTTP $code).';
  String kaSuccess(int code) => isEn
      ? 'Keep-alive succeeded (HTTP $code).'
      : 'Keep-alive berhasil (HTTP $code).';
  String kaServerResp(int code) =>
      isEn ? 'Server response HTTP $code.' : 'Respons server HTTP $code.';
  String get kaReqCancelled =>
      _t('Permintaan dibatalkan.', 'Request cancelled.');
  String kaNetworkFail(String msg) =>
      isEn ? 'Network failure: $msg' : 'Gagal jaringan: $msg';
  String get hrCircuitOpenLog => _t(
        'Circuit breaker OPEN pada headless reauth.',
        'Circuit breaker OPEN on headless reauth.',
      );
  String get hrCircuitOpenMsg =>
      _t('Circuit breaker OPEN.', 'Circuit breaker OPEN.');
  String hrStarting(int secs) => isEn
      ? 'Starting headless reauth (${secs}s timeout).'
      : 'Memulai headless reauth (batas $secs detik).';
  String get hrNoCredsLog => _t(
        'Kredensial belum tersimpan.',
        'No saved credentials found.',
      );
  String get hrNoCredsMsg =>
      _t('Kredensial kosong.', 'Credentials empty.');
  String hrTimeoutLog(int secs) => isEn
      ? 'Headless reauth exceeded ${secs}s timeout.'
      : 'Headless reauth melewati batas $secs detik.';
  String get hrTimeoutMsg =>
      _t('Timeout 20 detik tercapai.', '20-second timeout reached.');
  String get hrFailedLaunchLog => _t(
        'Headless reauth gagal dijalankan.',
        'Failed to start headless reauth.',
      );
  String get hrFailedLaunchMsg => _t(
        'Gagal menjalankan WebView headless.',
        'Failed to start headless WebView.',
      );
  String get hrNoFormLog => _t(
        'Form login tidak muncul di headless WebView.',
        'Login form did not appear in headless WebView.',
      );
  String get hrNoFormMsg => _t(
        'Form login tidak ditemukan.',
        'Login form not found.',
      );
  String get hrSubmitFailLog => _t(
        'Submit form headless gagal.',
        'Headless form submit failed.',
      );
  String get hrSubmitFailMsg =>
      _t('Submit gagal.', 'Submit failed.');
  String get hrStillLoginLog => _t(
        'Verifikasi keluar halaman login gagal.',
        'Could not verify redirect from the login page.',
      );
  String get hrStillLoginMsg =>
      _t('Masih di halaman login.', 'Still on login page.');
  String get hrNoCookieLog => _t(
        'Cookie sesi baru tidak ditemukan pasca-login.',
        'New session cookies not found after login.',
      );
  String get hrSuccessLog => _t(
        'Headless reauth berhasil dan cookie disinkronkan.',
        'Headless reauth succeeded and cookies synced.',
      );
  String get hrRestoredMsg => _t('Sesi dipulihkan.', 'Session restored.');
  String get arCircuitOpen => _t(
        'Circuit breaker OPEN, login manual dibutuhkan.',
        'Circuit breaker OPEN, manual sign-in required.',
      );
  String get arStartingLog => _t(
        'Memulai login ulang otomatis.',
        'Starting automatic sign-in.',
      );
  String arStillOnLogin(int secs) => isEn
      ? 'Still on login page after ${secs}s.'
      : 'Masih di halaman login setelah $secs detik.';
  String get arSuccessLog => _t(
        'Login ulang berhasil.',
        'Automatic sign-in succeeded.',
      );
  String get arUnexpectedErr => _t(
        'Kesalahan tak terduga saat login ulang.',
        'Unexpected error during sign-in.',
      );

  // --- Tutorial ---
  String get tutorialSkipBtn => 'SKIP';
  String get tutorialSkipTooltip => _t('Lewati tutorial', 'Skip tutorial');
  String get tutorialHoldChip => _t('Tahan', 'Hold');

  String tutHomeTitle() => _t('Beranda', 'Home');
  String tutHomeDesc() => _t(
        'Ketuk menu Home untuk ringkasan tugas & matkul.',
        'Tap Home for tasks and course summaries.',
      );
  String tutAttTitle() => _t('Presensi', 'Attendance');
  String tutAttDesc() => _t(
        'Ketuk Presensi untuk cek absensi aktif & jadwal.',
        'Tap Attendance to view active sessions & schedules.',
      );
  String tutSvcTitle() => _t('Layanan', 'Services');
  String tutSvcDesc() => _t(
        'Ketuk Layanan untuk memantau baterai & perangkat.',
        'Tap Services to monitor battery & device.',
      );
  String tutAccountTitle() => _t('Akun & Login', 'Account & Login');
  String tutAccountDesc() => _t(
        'Ketuk Akun untuk masuk, kredensial, dan setelan.',
        'Tap Account to sign in or manage credentials and settings.',
      );
  String tutReturnHomeTitle() => _t('Kembali ke Beranda', 'Back to Home');
  String tutReturnHomeDesc() => _t(
        'Ketuk Home untuk membuka pintu masuk SPADA.',
        'Tap Home to open the SPADA portal card.',
      );
  String tutPortalTitle() => 'Portal SPADA';
  String tutPortalDesc() => _t(
        'Ketuk portal ini untuk masuk ke akun SPADA dulu.',
        'Tap this portal card to sign in to SPADA first.',
      );
  String tutProfileMenuTitle() => _t('Menu Profil', 'Profile Tab');
  String tutProfileMenuDesc() => _t(
        'Ketuk Profil untuk atur kredensial dan setting.',
        'Tap Profile to manage credentials and settings.',
      );
  String tutCredDesc() => _t(
        'Ketuk Kredensial untuk kelola akun anti logout.',
        'Tap Credentials to manage saved sign-in accounts.',
      );
  String tutCredCardTitle(bool hasSaved) => hasSaved
      ? _t('Tekan & Tahan Kartu', 'Long Press Card')
      : _t('Tambah Kredensial', 'Add Credentials');
  String tutCredCardDesc(bool hasSaved) => hasSaved
      ? _t(
          'Tekan agak lama kartu ini untuk edit atau hapus akun.',
          'Long press this card to edit or remove the account.',
        )
      : _t(
          'Ketuk kotak ini jika ingin menyimpan akun SPADA.',
          'Tap here if you want to save your SPADA account.',
        );
  String tutBackToProfileDesc() => _t(
        'Ketuk tombol kembali menuju menu Profil.',
        'Tap Back to return to Profile.',
      );
  String tutSettingDesc() => _t(
        'Ketuk Setting untuk mesin latar dan notifikasi.',
        'Tap Settings for the background engine and alerts.',
      );
  String tutAutoSyncDesc() => _t(
        'Ketuk sakelar untuk menyalakan cek otomatis di latar.',
        'Toggle the switch to enable background auto-check.',
      );
  String tutEngineTitle() => _t('Mesin Pemindai', 'Sync Engine');
  String tutEngineDesc() => _t(
        'Pilih kecepatan cek latar yang diinginkan.',
        'Pick your preferred background check interval.',
      );
  String tutNotifDesc() => _t(
        'Ketuk Notifikasi untuk lihat contoh setelan suara.',
        'Tap Notifications to view sound customization.',
      );
  String tutCategoryTitle() => _t('Contoh Kategori', 'Sample Category');
  String tutCategoryDesc() => _t(
        'Ketuk Materi Baru Masuk untuk buka pilihan suaranya.',
        'Tap New Course Material to preview notification sounds.',
      );
  String tutSoundTitle() => _t('Atur Suara', 'Sound Options');
  String tutSoundDesc() => _t(
        'Lihat opsi audio di sini, lalu kembali untuk lanjut.',
        'Browse audio options here, then return to continue.',
      );
  String tutBackProfileCardTitle() =>
      _t('Kembali ke Profil', 'Back to Profile');
  String tutBackProfileCardDesc() => _t(
        'Ketuk kembali ke Profil untuk buka Data Diri.',
        'Go back to Profile to open Personal Details.',
      );
  String tutProfileDetailDesc() => _t(
        'Ketuk kartu profil ini untuk lihat data diri Anda.',
        'Tap this card to view your SPADA profile details.',
      );
  String tutProfileDetailBackDesc() => _t(
        'Data Diri lengkap ada di sini. Ketuk kembali.',
        'Your full SPADA profile appears here. Tap back.',
      );
  String tutGoAttendanceDesc() => _t(
        'Ketuk Presensi untuk melihat sesi & jadwal aktif.',
        'Tap Attendance to see active sessions & schedules.',
      );
  String tutGoHomeDesc() => _t(
        'Kembali ke Home untuk cek deadline & matkul.',
        'Return to Home to inspect deadlines & courses.',
      );
  String tutDeadlineTitle(bool hasPending) => hasPending
      ? _t('Mark Done Deadline', 'Mark Deadline Done')
      : _t('Bagian Deadline', 'Deadlines Section');
  String tutDeadlineDesc(bool hasPending) => hasPending
      ? _t(
          'Tekan & tahan kartu deadline untuk menandai selesai.',
          'Long press a deadline card to mark it done.',
        )
      : _t(
          'Tugas mendesak akan muncul di sini. Ketuk untuk lanjut.',
          'Urgent tasks appear here. Tap to continue.',
        );
  String tutCourseTitle() => _t('Mata Kuliah', 'Courses');
  String tutCourseDesc(bool hasCourse) => hasCourse
      ? _t(
          'Ketuk kartu matkul untuk materi, tugas, nilai, & peserta.',
          'Tap a course card for materials, tasks, grades & participants.',
        )
      : _t(
          'Daftar mata kuliah tampil di sini. Ketuk untuk selesai.',
          'Your course list appears here. Tap to finish.',
        );

  // --- Splash Screen (02 Logo Draw) ---
  String get splashTagline => _t(
        'PORTAL AKADEMIK UPNYK',
        'UPNYK ACADEMIC PORTAL',
      );
}

/// Propagator reaktif [AppStrings] ke seluruh subtree UI (termasuk route &
/// dialog) tanpa dependensi `flutter_localizations`.
class AppStringsScope extends InheritedWidget {
  const AppStringsScope({
    super.key,
    required this.strings,
    required super.child,
  });

  final AppStrings strings;

  static AppStrings of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppStringsScope>();
    return scope?.strings ?? AppStrings.current;
  }

  @override
  bool updateShouldNotify(AppStringsScope oldWidget) =>
      oldWidget.strings.language != strings.language;
}

extension AppStringsBuildContextX on BuildContext {
  AppStrings get l10n => AppStringsScope.of(this);
}
