import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../../data/models/attendance_session.dart';
import '../../data/models/course_grade_item.dart';
import '../../data/models/course_item.dart';
import '../../data/models/course_participant.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import 'spada_avatar_helper.dart';
import 'spada_course_image_helper.dart';

/// Hasil parsing daftar mata kuliah dari AJAX Moodle.
class ParsedCoursesResult {
  const ParsedCoursesResult({
    required this.ok,
    this.authExpired = false,
    this.courses = const <SiteCourse>[],
  });

  final bool ok;
  final bool authExpired;
  final List<SiteCourse> courses;
}

/// Hasil parsing halaman mata kuliah `/course/view.php?id=...`.
class ParsedCoursePage {
  const ParsedCoursePage({
    required this.items,
    this.attendanceCmid,
    this.attendanceUrl,
    this.closedTaskCmids = const <String>{},
  });

  final List<CourseItem> items;
  final int? attendanceCmid;
  final String? attendanceUrl;

  /// CMID tugas/kuis yang terdeteksi tidak bisa dibuka / terkunci / tersembunyi
  /// di halaman matkul sehingga tidak lagi dianggap belum selesai.
  final Set<String> closedTaskCmids;
}

/// Parser HTML, JSON AJAX, dan tanggal/jam untuk Moodle / SPADA UPNYK.
class SpadaParser {
  SpadaParser._();

  static const Map<String, int> _monthMap = <String, int>{
    'jan': 1,
    'january': 1,
    'januari': 1,
    'feb': 2,
    'february': 2,
    'februari': 2,
    'mar': 3,
    'march': 3,
    'maret': 3,
    'apr': 4,
    'april': 4,
    'may': 5,
    'mei': 5,
    'jun': 6,
    'june': 6,
    'juni': 6,
    'jul': 7,
    'july': 7,
    'juli': 7,
    'aug': 8,
    'august': 8,
    'agu': 8,
    'agustus': 8,
    'ags': 8,
    'sep': 9,
    'sept': 9,
    'september': 9,
    'oct': 10,
    'october': 10,
    'okt': 10,
    'oktober': 10,
    'nov': 11,
    'november': 11,
    'nop': 11,
    'nopember': 11,
    'dec': 12,
    'december': 12,
    'des': 12,
    'desember': 12,
  };

  /// Mengecek apakah profil situs ini merupakan portal Moodle/SPADA.
  static bool isMoodleSite(SiteProfile site) {
    final base = site.baseUrl.toLowerCase();
    final endpoint = (site.notificationEndpoint ?? '').toLowerCase();
    final keepAlive = site.keepAliveUrl.toLowerCase();
    return base.contains('spada') ||
        endpoint.contains('lib/ajax/service.php') ||
        (keepAlive.endsWith('/my/') &&
            site.loginUrlPattern.toLowerCase().contains('/login/index.php'));
  }

  /// Mengurai JSON respons `core_course_get_enrolled_courses_by_timeline_classification`
  /// (mendukung wrapper array `service.php` maupun objek langsung REST `server.php`).
  static ParsedCoursesResult parseEnrolledCoursesResponse(
    String siteId,
    String rawJson, {
    bool isCurrentSemester = true,
  }) {
    final unwrapped = _unwrapMoodleJsonObject(rawJson);
    if (unwrapped.authExpired) {
      return const ParsedCoursesResult(ok: false, authExpired: true);
    }
    final data = unwrapped.data;
    if (data == null || data['courses'] is! List) {
      return const ParsedCoursesResult(ok: false);
    }

    final rawCourses = data['courses'] as List;
    final parsed = <SiteCourse>[];
    for (final item in rawCourses) {
      if (item is! Map) continue;
      final remoteId = (item['id'] as num?)?.toInt();
      if (remoteId == null || remoteId <= 0) continue;
      final fullname = item['fullname']?.toString().trim() ?? '';
      final shortname = item['shortname']?.toString().trim() ?? '';
      final viewUrl = item['viewurl']?.toString().trim() ?? '';
      if (fullname.isEmpty || viewUrl.isEmpty) continue;

      final hidden = item['hidden'] == true;
      final startSec = (item['startdate'] as num?)?.toInt();
      final endSec = (item['enddate'] as num?)?.toInt();
      final startMs = startSec != null && startSec > 0 ? startSec * 1000 : null;
      final category = item['coursecategory']?.toString().trim();
      final courseImageUrl = SpadaCourseImageHelper.normalizeCourseImageUrl(
        item['courseimage']?.toString(),
        baseUrl: viewUrl,
      );
      final rawProgress = item['progress'];
      final completionProgress =
          (item['hasprogress'] == true && rawProgress is num)
              ? rawProgress.round().clamp(0, 100)
              : null;
      parsed.add(
        SiteCourse(
          id: SiteCourse.makeId(siteId, remoteId),
          siteId: siteId,
          remoteCourseId: remoteId,
          shortname: shortname,
          fullname: fullname,
          semesterCode: SiteCourse.extractSemesterCode(
            fullname: fullname,
            shortname: shortname,
            courseCategory: category,
            startDateMs: startMs,
          ),
          viewUrl: viewUrl,
          startDate: startMs,
          endDate: endSec != null && endSec > 0 ? endSec * 1000 : null,
          isCurrentSemester: isCurrentSemester,
          monitorEnabled: isCurrentSemester && !hidden,
          courseImageUrl: courseImageUrl,
          courseCategory:
              (category != null && category.isNotEmpty) ? category : null,
          completionProgress: completionProgress,
        ),
      );
    }

    return ParsedCoursesResult(ok: true, courses: parsed);
  }

  /// Mengurai respons `core_calendar_get_action_events_by_timesort`
  /// (mendukung wrapper `service.php` maupun objek REST `server.php`).
  static List<CourseItem> parseActionEventsResponse(
    String siteId,
    String rawJson, {
    required int nowMs,
  }) {
    final unwrapped = _unwrapMoodleJsonObject(rawJson);
    final data = unwrapped.data;
    if (data == null || data['events'] is! List) {
      return const <CourseItem>[];
    }

    final result = <CourseItem>[];
    for (final raw in data['events'] as List) {
      if (raw is! Map) continue;
      final courseMap = raw['course'];
      final remoteCourseId =
          courseMap is Map ? (courseMap['id'] as num?)?.toInt() : null;
      if (remoteCourseId == null || remoteCourseId <= 0) continue;

      final mod = raw['modulename']?.toString().trim().toLowerCase() ?? '';
      if (mod != 'assign' && mod != 'quiz') continue;

      final url = raw['url']?.toString().trim();
      final cmid = extractCmidFromUrl(url) ??
          'cal_${raw['id'] ?? raw['instance'] ?? nowMs}';
      final rawName = raw['name']?.toString().trim() ?? '';
      final title = _cleanCalendarEventTitle(rawName);
      if (title.isEmpty) continue;

      final timesort = (raw['timesort'] as num?)?.toInt() ??
          (raw['timestart'] as num?)?.toInt();
      final dueAt = (timesort != null && timesort > 0) ? timesort * 1000 : null;

      result.add(
        CourseItem(
          id: CourseItem.makeId(siteId, cmid),
          siteId: siteId,
          courseId: SiteCourse.makeId(siteId, remoteCourseId),
          remoteCmid: cmid,
          moduleType: mod,
          category: CourseItemCategory.fromModuleType(mod),
          title: title,
          itemUrl: url,
          dueAt: dueAt,
          firstSeenAt: nowMs,
          updatedAt: nowMs,
        ),
      );
    }
    return result;
  }

  /// Memindai seluruh section dan aktivitas pada halaman `/course/view.php?id=...`.
  static ParsedCoursePage parseCourseViewHtml(
    SiteCourse course,
    String html, {
    required String baseUrl,
    required int nowMs,
  }) {
    final doc = html_parser.parse(html);
    final items = <CourseItem>[];
    final seenCmids = <String>{};
    final closedTaskCmids = <String>{};
    int? attendanceCmid = course.attendanceCmid;
    String? attendanceUrl = course.attendanceUrl;

    final baseUri = Uri.tryParse(baseUrl);
    final sections = doc.querySelectorAll('li.section.main, .section.main');
    for (final sec in sections) {
      final secTitleEl = sec.querySelector('.sectionname, .section-title');
      final secTitle = _normalizeWhitespace(secTitleEl?.text ?? '');

      for (final act in sec.querySelectorAll('li.activity')) {
        final link = act.querySelector('a.aalink, a[href*="/mod/"]');
        final rawHref = link?.attributes['href']?.trim();
        final resolvedUrl = _resolveUrl(baseUri, rawHref);

        final cmidFromId = _extractModuleIdAttr(act.id);
        final cmid = cmidFromId ?? extractCmidFromUrl(resolvedUrl);
        if (cmid == null || cmid.isEmpty || !seenCmids.add(cmid)) continue;

        final moduleType = _extractModuleType(act.classes, resolvedUrl);
        if (moduleType == 'label') continue;

        final title = _extractActivityTitle(act);
        if (title.isEmpty) continue;

        if (moduleType == 'attendance' && resolvedUrl != null) {
          attendanceCmid ??= int.tryParse(cmid);
          attendanceUrl ??= resolvedUrl;
        }

        final isTask = moduleType == 'assign' || moduleType == 'quiz';
        final availText = _normalizeWhitespace(
          act.querySelector('.availabilityinfo')?.text ?? '',
        );
        final cannotOpenPage = isTask &&
            resolvedUrl == null &&
            !_isFutureOpenAvailability(availText);
        if (cannotOpenPage) {
          closedTaskCmids.add(cmid);
        }

        final toggleBtn =
            act.querySelector('button[data-action="toggle-manual-completion"]');
        final hasManualToggle = toggleBtn != null;
        var manualCompleted = hasManualToggle &&
            (toggleBtn.attributes['data-toggletype'] ?? '')
                    .trim()
                    .toLowerCase() ==
                'manual:undo';
        if (!hasManualToggle) {
          final autoDone = act.querySelectorAll(
            '.automatic-completion-conditions .badge-success',
          );
          final autoPending = act.querySelectorAll(
            '.automatic-completion-conditions .badge-secondary, '
            '.automatic-completion-conditions .badge-danger',
          );
          if (autoDone.isNotEmpty && autoPending.isEmpty) {
            manualCompleted = true;
          }
        }

        items.add(
          CourseItem(
            id: CourseItem.makeId(course.siteId, cmid),
            siteId: course.siteId,
            courseId: course.id,
            remoteCmid: cmid,
            moduleType: moduleType,
            category: CourseItemCategory.fromModuleType(moduleType),
            sectionName: secTitle.isEmpty ? null : secTitle,
            title: title,
            itemUrl: resolvedUrl,
            isSubmitted: cannotOpenPage,
            submissionStatus: cannotOpenPage ? 'Ditutup' : null,
            manualCompleted: manualCompleted,
            canToggleCompletion: hasManualToggle,
            firstSeenAt: nowMs,
            updatedAt: nowMs,
          ),
        );
      }
    }

    return ParsedCoursePage(
      items: items,
      attendanceCmid: attendanceCmid,
      attendanceUrl: attendanceUrl,
      closedTaskCmids: closedTaskCmids,
    );
  }

  /// Memindai tabel daftar tugas pada `/mod/assign/index.php?id=<courseId>`.
  static List<CourseItem> parseAssignIndexHtml(
    SiteCourse course,
    String html, {
    required String baseUrl,
    required int nowMs,
  }) {
    final doc = html_parser.parse(html);
    final baseOrigin = _originOf(baseUrl);
    final pageUri = Uri.tryParse(
      '$baseOrigin/mod/assign/index.php?id=${course.remoteCourseId}',
    );
    final rows = doc.querySelectorAll('table.generaltable tbody tr');
    final result = <CourseItem>[];
    var currentSection = '';

    for (final tr in rows) {
      final cells = tr.querySelectorAll('td');
      if (cells.length < 4) continue;

      final secCandidate = _normalizeWhitespace(cells[0].text);
      if (secCandidate.isNotEmpty) {
        currentSection = secCandidate;
      }

      final titleCell = cells[1];
      final anchor = titleCell.querySelector('a[href]');
      final title = _normalizeWhitespace(anchor?.text ?? titleCell.text);
      if (title.isEmpty) continue;

      final resolvedUrl = _resolveUrl(pageUri, anchor?.attributes['href']);
      final cmid = extractCmidFromUrl(resolvedUrl);
      if (cmid == null || cmid.isEmpty) continue;

      final dueRaw = _normalizeWhitespace(cells[2].text);
      final dueAt = parseMoodleDateTime(dueRaw);
      final submissionText = _normalizeWhitespace(cells[3].text);
      final gradeText =
          cells.length >= 5 ? _normalizeWhitespace(cells[4].text) : '';
      final hasGrade = _hasNumericGrade(gradeText);
      final submittedByText = isSubmissionDone(submissionText);
      final submitted = submittedByText || hasGrade;
      final resolvedStatus = hasGrade && !submittedByText
          ? 'Dinilai ($gradeText)'
          : (submissionText.isEmpty ? null : submissionText);

      result.add(
        CourseItem(
          id: CourseItem.makeId(course.siteId, cmid),
          siteId: course.siteId,
          courseId: course.id,
          remoteCmid: cmid,
          moduleType: 'assign',
          category: CourseItemCategory.task,
          sectionName: currentSection.isEmpty ? null : currentSection,
          title: title,
          itemUrl: resolvedUrl,
          dueAt: dueAt,
          isSubmitted: submitted,
          submissionStatus: resolvedStatus,
          firstSeenAt: nowMs,
          updatedAt: nowMs,
        ),
      );
    }
    return result;
  }

  /// Memindai daftar kuis/ujian pada `/mod/quiz/index.php?id=<courseId>`.
  static List<CourseItem> parseQuizIndexHtml(
    SiteCourse course,
    String html, {
    required String baseUrl,
    required int nowMs,
  }) {
    final doc = html_parser.parse(html);
    final baseOrigin = _originOf(baseUrl);
    final pageUri = Uri.tryParse(
      '$baseOrigin/mod/quiz/index.php?id=${course.remoteCourseId}',
    );
    final rows = doc.querySelectorAll('table.generaltable tbody tr');
    final result = <CourseItem>[];
    var currentSection = '';

    for (final tr in rows) {
      final cells = tr.querySelectorAll('td');
      if (cells.length < 3) continue;

      final secCandidate = _normalizeWhitespace(cells[0].text);
      if (secCandidate.isNotEmpty) {
        currentSection = secCandidate;
      }

      final titleCell = cells[1];
      final anchor = titleCell.querySelector('a[href]');
      final title = _normalizeWhitespace(anchor?.text ?? titleCell.text);
      if (title.isEmpty) continue;

      final resolvedUrl = _resolveUrl(pageUri, anchor?.attributes['href']);
      final cmid = extractCmidFromUrl(resolvedUrl);
      if (cmid == null || cmid.isEmpty) continue;

      final closeRaw = _normalizeWhitespace(cells[2].text);
      final dueAt = parseMoodleDateTime(closeRaw);
      final gradeText =
          cells.length >= 4 ? _normalizeWhitespace(cells[3].text) : '';
      final hasGrade = _hasNumericGrade(gradeText);

      result.add(
        CourseItem(
          id: CourseItem.makeId(course.siteId, cmid),
          siteId: course.siteId,
          courseId: course.id,
          remoteCmid: cmid,
          moduleType: 'quiz',
          category: CourseItemCategory.task,
          sectionName: currentSection.isEmpty ? null : currentSection,
          title: title,
          itemUrl: resolvedUrl,
          dueAt: dueAt,
          isSubmitted: hasGrade,
          submissionStatus: hasGrade ? 'Selesai (Nilai: $gradeText)' : null,
          firstSeenAt: nowMs,
          updatedAt: nowMs,
        ),
      );
    }
    return result;
  }

  /// Memeriksa status tugas dari `/mod/assign/view.php?id=<cmid>` untuk
  /// memastikan apakah tugas masih bisa dikerjakan, sudah dikumpulkan/dinilai,
  /// atau sudah ditutup/tidak bisa dibuka lagi.
  static ({bool isSubmitted, bool isClosed, String? statusLabel})
      parseAssignViewHtml(String html) {
    final doc = html_parser.parse(html);
    final mainRegion =
        doc.querySelector('#region-main, [role="main"]') ?? doc.body;
    final mainText = _normalizeWhitespace(mainRegion?.text ?? '').toLowerCase();

    // 1. Cek banner error / pembatasan akses (halaman tidak bisa dibuka).
    final errBanners = doc.querySelectorAll(
      '.errormessage, #notice, .alert-danger, .box.errorbox, .generalbox.errorbox',
    );
    for (final el in errBanners) {
      final t = _normalizeWhitespace(el.text).toLowerCase();
      if (_containsClosedOrRestrictedPhrase(t) &&
          !_isFutureOpenAvailability(t)) {
        return (isSubmitted: true, isClosed: true, statusLabel: 'Ditutup');
      }
    }

    // 2. Cek tabel status pengumpulan & nilai (skor).
    final statusTables = doc.querySelectorAll(
      '.submissionstatustable table, .feedbacktable table, table.generaltable',
    );
    for (final table in statusTables) {
      for (final tr in table.querySelectorAll('tr')) {
        final cells = tr.querySelectorAll('th, td');
        if (cells.length < 2) continue;
        final label = _normalizeWhitespace(cells[0].text).toLowerCase();
        final value = _normalizeWhitespace(cells[1].text);
        if (label.contains('submission status') ||
            label.contains('status pengajuan') ||
            label.contains('status pengiriman')) {
          if (isSubmissionDone(value)) {
            return (isSubmitted: true, isClosed: false, statusLabel: value);
          }
        }
        if ((label == 'grade' ||
                label == 'nilai' ||
                label.contains('final grade') ||
                label.contains('nilai akhir')) &&
            _hasNumericGrade(value)) {
          return (
            isSubmitted: true,
            isClosed: false,
            statusLabel: 'Dinilai ($value)',
          );
        }
      }
    }

    // 3. Cek apakah masih ada tombol aktif untuk mengirim/mengubah jawaban.
    var hasActiveSubmitControl = false;
    for (final form in doc.querySelectorAll('form[action]')) {
      final action = (form.attributes['action'] ?? '').toLowerCase();
      if (action.contains('editsubmission') ||
          action.contains('action=submit')) {
        hasActiveSubmitControl = true;
        break;
      }
    }
    if (!hasActiveSubmitControl) {
      for (final el in doc.querySelectorAll(
        'a[href*="action=editsubmission"], a[href*="action=submit"], '
        '.submissionaction button, .submissionaction input[type="submit"], '
        '#region-main button, #region-main input[type="submit"]',
      )) {
        final text = _normalizeWhitespace(
          '${el.text} ${el.attributes['value'] ?? ''}',
        ).toLowerCase();
        if (text.contains('add submission') ||
            text.contains('edit submission') ||
            text.contains('submit assignment') ||
            text.contains('tambahkan pengajuan') ||
            text.contains('tambah pengajuan') ||
            text.contains('edit pengajuan') ||
            text.contains('ubah pengajuan') ||
            text.contains('kirim tugas')) {
          hasActiveSubmitControl = true;
          break;
        }
      }
    }

    if (hasActiveSubmitControl) {
      return (isSubmitted: false, isClosed: false, statusLabel: 'Belum dikumpulkan');
    }

    if (_isFutureOpenAvailability(mainText)) {
      return (isSubmitted: false, isClosed: false, statusLabel: 'Belum dibuka');
    }

    // Jika halaman tugas masih bisa dibuka dan menampilkan tabel status
    // pengumpulan (mis. "No attempt" / "Belum ada pengajuan") tanpa jawaban
    // dan tanpa nilai, JANGAN menandainya selesai meski tombol "Add submission"
    // sudah hilang karena lewat cut-off. Tugas kosong hanya dianggap selesai
    // bila pengguna benar-benar mengumpulkan/mendapat nilai atau mengklik
    // "Mark as done".
    final hasSubmissionTable = statusTables.isNotEmpty ||
        mainText.contains('submission status') ||
        mainText.contains('status pengajuan') ||
        mainText.contains('status pengiriman');
    if (hasSubmissionTable) {
      return (
        isSubmitted: false,
        isClosed: false,
        statusLabel: 'Belum dikumpulkan',
      );
    }

    if (_containsClosedOrRestrictedPhrase(mainText)) {
      return (isSubmitted: true, isClosed: true, statusLabel: 'Ditutup');
    }
    return (isSubmitted: false, isClosed: false, statusLabel: null);
  }

  /// Memeriksa status penyelesaian ujian dari `/mod/quiz/view.php?id=<cmid>`
  /// ketika nilai belum muncul di `quiz/index.php` atau kuis sudah ditutup.
  static ({bool isFinished, String? statusLabel}) parseQuizViewAttemptHtml(
    String html,
  ) {
    final doc = html_parser.parse(html);
    final attemptRows =
        doc.querySelectorAll('table.quizattemptsummary tbody tr');
    var hasFinished = false;
    var hasInProgress = false;

    for (final tr in attemptRows) {
      final rowText = _normalizeWhitespace(tr.text).toLowerCase();
      if (rowText.contains('in progress') ||
          rowText.contains('sedang berlangsung') ||
          rowText.contains('sedang dikerjakan')) {
        hasInProgress = true;
      }
      if (rowText.contains('finished') ||
          rowText.contains('submitted') ||
          rowText.contains('selesai') ||
          rowText.contains('dikumpulkan')) {
        hasFinished = true;
      }
    }

    final feedbackText = _normalizeWhitespace(
      doc.querySelector('#feedback, .quizgradefeedback')?.text ?? '',
    );
    final hasStartButton = doc
        .querySelectorAll(
          '.quizstartbuttondiv button, .quizstartbuttondiv input[type="submit"]',
        )
        .isNotEmpty;

    if (hasFinished && !hasInProgress) {
      return (
        isFinished: true,
        statusLabel: feedbackText.isNotEmpty
            ? feedbackText
            : (hasStartButton ? 'Selesai dikerjakan' : 'Selesai (Terkunci)'),
      );
    }

    if (!hasInProgress && !hasStartButton) {
      final mainRegion =
          doc.querySelector('#region-main, [role="main"]') ?? doc.body;
      final mainText =
          _normalizeWhitespace(mainRegion?.text ?? '').toLowerCase();
      if (_isFutureOpenAvailability(mainText)) {
        return (isFinished: false, statusLabel: 'Belum dibuka');
      }
      if (_containsQuizClosedPhrase(mainText) ||
          _containsClosedOrRestrictedPhrase(mainText)) {
        return (isFinished: true, statusLabel: 'Ditutup');
      }
    }
    return (isFinished: false, statusLabel: null);
  }

  /// Mengurai respons `core_completion_update_activity_completion_status_manually`
  /// dari `/lib/ajax/service.php` Moodle 3.11.
  static ({bool ok, bool authExpired, String? errorMessage})
      parseManualCompletionUpdateResponse(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty || trimmed.startsWith('<')) {
      return (ok: false, authExpired: true, errorMessage: 'Sesi SPADA berakhir.');
    }
    try {
      final decoded = jsonDecode(trimmed);
      Map<Object?, Object?>? entry;
      if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
        entry = (decoded.first as Map).cast<Object?, Object?>();
      } else if (decoded is Map) {
        entry = decoded.cast<Object?, Object?>();
      }
      if (entry == null) {
        return (
          ok: false,
          authExpired: false,
          errorMessage: 'Respons SPADA tidak dikenali.',
        );
      }
      if (entry['error'] == true || entry['exception'] != null) {
        final exc = entry['exception'];
        final errCode = (exc is Map ? exc['errorcode'] : entry['errorcode'])
                ?.toString()
                .toLowerCase() ??
            '';
        final errMsg = (exc is Map ? exc['message'] : entry['message'])
                ?.toString()
                .trim() ??
            'Gagal memperbarui status selesai.';
        final isAuth = errCode == 'servicerequireslogin' ||
            errCode == 'invalidsesskey' ||
            errCode == 'requireloginerror';
        return (ok: false, authExpired: isAuth, errorMessage: errMsg);
      }
      final data = entry['data'];
      if (data is Map && data['status'] == true) {
        return (ok: true, authExpired: false, errorMessage: null);
      }
      if (entry['status'] == true) {
        return (ok: true, authExpired: false, errorMessage: null);
      }
      return (
        ok: false,
        authExpired: false,
        errorMessage: 'SPADA menolak pembaruan status selesai.',
      );
    } on FormatException {
      return (
        ok: false,
        authExpired: false,
        errorMessage: 'Format respons SPADA tidak valid.',
      );
    }
  }

  /// Memindai sesi presensi dari `/mod/attendance/view.php?id=<cmid>&view=5`.
  static List<AttendanceSession> parseAttendanceSessionsHtml(
    SiteCourse course, {
    required String cmid,
    required String html,
    required String baseUrl,
  }) {
    final doc = html_parser.parse(html);
    final baseUri = Uri.tryParse(baseUrl);
    final tables = doc.querySelectorAll('table.generaltable');
    final result = <AttendanceSession>[];
    final seenRanges = <String>{};

    for (final table in tables) {
      final headers = table
          .querySelectorAll('thead th, tr:first-child th')
          .map((e) => e.text.toLowerCase())
          .join('|');
      if (!headers.contains('date') && !headers.contains('tanggal')) continue;

      for (final tr in table.querySelectorAll('tbody tr')) {
        final cells = tr.querySelectorAll('td');
        if (cells.length < 3) continue;

        final dateText = _normalizeWhitespace(cells[0].text);
        final range = parseAttendanceDateRange(dateText);
        if (range == null) continue;

        final dedupeKey = '${range.$1}:${range.$2}';
        if (!seenRanges.add(dedupeKey)) continue;

        final description = _normalizeWhitespace(cells[1].text);
        final statusText = _normalizeWhitespace(cells[2].text);
        final submitAnchor = tr.querySelector('a[href*="attendance.php"]');
        final submitUrl =
            _resolveUrl(baseUri, submitAnchor?.attributes['href']);

        result.add(
          AttendanceSession(
            id: AttendanceSession.makeId(course.id, range.$1, range.$2),
            siteId: course.siteId,
            courseId: course.id,
            cmid: cmid,
            startAt: range.$1,
            endAt: range.$2,
            description:
                description.isEmpty ? 'Sesi presensi' : description,
            statusText: statusText.isEmpty ? null : statusText,
            canSubmitNow: submitUrl != null,
            submitUrl: submitUrl,
          ),
        );
      }
    }
    return result;
  }

  /// Mengecek apakah status pengumpulan menandakan tugas sudah dikumpulkan.
  static bool isSubmissionDone(String statusText) {
    final low = statusText.trim().toLowerCase();
    if (low.isEmpty || low == '-') return false;
    if (low.contains('not submitted') ||
        low.contains('no submission') ||
        low.contains('no attempt') ||
        low.contains('draft') ||
        low.contains('belum') ||
        low.contains('tidak ada pengajuan') ||
        low.contains('draf')) {
      return false;
    }
    return low.contains('submitted') ||
        low.contains('diserahkan') ||
        low.contains('dikumpulkan');
  }

  /// Mengurai format tanggal tugas Moodle (`Saturday, 29 August 2026, 12:00 PM`
  /// maupun format Indonesia `Sabtu, 29 Agustus 2026, 12.00`) menjadi epoch ms.
  static int? parseMoodleDateTime(String raw) {
    final text = _normalizeWhitespace(raw);
    if (text.isEmpty || text == '-') return null;

    final m = RegExp(
      r'(\d{1,2})\s+([A-Za-z]+)\s+(\d{4})[,\s]+(\d{1,2})[:.](\d{2})(?:\s*(AM|PM))?',
      caseSensitive: false,
    ).firstMatch(text);
    if (m == null) return null;

    final day = int.tryParse(m.group(1)!);
    final month = _monthMap[m.group(2)!.toLowerCase()];
    final year = int.tryParse(m.group(3)!);
    var hour = int.tryParse(m.group(4)!);
    final minute = int.tryParse(m.group(5)!);
    final ampm = m.group(6)?.toUpperCase();

    if (day == null || month == null || year == null || hour == null || minute == null) {
      return null;
    }
    if (ampm == 'AM' && hour == 12) hour = 0;
    if (ampm == 'PM' && hour < 12) hour += 12;

    return DateTime(year, month, day, hour, minute).millisecondsSinceEpoch;
  }

  /// Mengurai rentang waktu presensi (`Wed 19 Aug 2026 1PM - 1:30PM`,
  /// `Mon 7 Dec 2026 7:25AM - 10AM`, dll.) menjadi `(startAtMs, endAtMs)`.
  static (int, int)? parseAttendanceDateRange(String raw) {
    final text = _normalizeWhitespace(raw);
    if (text.isEmpty) return null;

    final m = RegExp(
      r'(?:[A-Za-z]+,?\s+)?(\d{1,2})\s+([A-Za-z]+)\s+(\d{4})\s+'
      r'(\d{1,2})(?:[:.](\d{2}))?\s*(AM|PM)?\s*-\s*'
      r'(?:(?:[A-Za-z]+,?\s+)?(\d{1,2})\s+([A-Za-z]+)\s+(\d{4})\s+)?'
      r'(\d{1,2})(?:[:.](\d{2}))?\s*(AM|PM)?',
      caseSensitive: false,
    ).firstMatch(text);
    if (m == null) return null;

    final sDay = int.tryParse(m.group(1)!);
    final sMonth = _monthMap[m.group(2)!.toLowerCase()];
    final sYear = int.tryParse(m.group(3)!);
    final sHourRaw = int.tryParse(m.group(4)!);
    final sMin = int.tryParse(m.group(5) ?? '0');
    final sAmPm = m.group(6)?.toUpperCase();

    final eDay = m.group(7) != null ? int.tryParse(m.group(7)!) : sDay;
    final eMonth = m.group(8) != null ? _monthMap[m.group(8)!.toLowerCase()] : sMonth;
    final eYear = m.group(9) != null ? int.tryParse(m.group(9)!) : sYear;
    final eHourRaw = int.tryParse(m.group(10)!);
    final eMin = int.tryParse(m.group(11) ?? '0');
    final eAmPm = m.group(12)?.toUpperCase() ?? sAmPm;

    if (sDay == null ||
        sMonth == null ||
        sYear == null ||
        sHourRaw == null ||
        sMin == null ||
        eDay == null ||
        eMonth == null ||
        eYear == null ||
        eHourRaw == null ||
        eMin == null) {
      return null;
    }

    var sHour = sHourRaw;
    if (sAmPm == 'AM' && sHour == 12) sHour = 0;
    if (sAmPm == 'PM' && sHour < 12) sHour += 12;

    var eHour = eHourRaw;
    if (eAmPm == 'AM' && eHour == 12) eHour = 0;
    if (eAmPm == 'PM' && eHour < 12) eHour += 12;

    final start = DateTime(sYear, sMonth, sDay, sHour, sMin);
    var end = DateTime(eYear, eMonth, eDay, eHour, eMin);
    if (!end.isAfter(start) && m.group(7) == null) {
      end = end.add(const Duration(minutes: 1));
    }
    return (start.millisecondsSinceEpoch, end.millisecondsSinceEpoch);
  }

  static String? extractCmidFromUrl(String? url) {
    if (url == null || url.isEmpty) return null;
    final uri = Uri.tryParse(url);
    final id = uri?.queryParameters['id'];
    if (id != null && id.isNotEmpty) return id;
    final match = RegExp(r'[?&]id=(\d+)').firstMatch(url);
    return match?.group(1);
  }

  static String? _extractModuleIdAttr(String idAttr) {
    final m = RegExp(r'^module-(\d+)$').firstMatch(idAttr.trim());
    return m?.group(1);
  }

  static String _extractModuleType(
    Iterable<String> classes,
    String? resolvedUrl,
  ) {
    for (final c in classes) {
      if (c.startsWith('modtype_')) {
        return c.substring('modtype_'.length).toLowerCase();
      }
    }
    if (resolvedUrl != null) {
      final m = RegExp(r'/mod/([a-z0-9_]+)/', caseSensitive: false)
          .firstMatch(resolvedUrl);
      if (m != null) return m.group(1)!.toLowerCase();
    }
    return 'other';
  }

  static String _extractActivityTitle(Element act) {
    final inst = act.querySelector('.instancename');
    if (inst != null) {
      final clone = inst.clone(true);
      for (final hidden in clone.querySelectorAll('.accesshide')) {
        hidden.remove();
      }
      final cleaned = _normalizeWhitespace(clone.text);
      if (cleaned.isNotEmpty) return cleaned;
    }
    final fallbackLink = act.querySelector('a.aalink, a[href*="/mod/"]');
    if (fallbackLink != null) {
      final clone = fallbackLink.clone(true);
      for (final hidden in clone.querySelectorAll('.accesshide')) {
        hidden.remove();
      }
      return _normalizeWhitespace(clone.text);
    }
    return _normalizeWhitespace(act.text);
  }

  static String _cleanCalendarEventTitle(String raw) {
    return raw
        .replaceFirst(
          RegExp(
            r'\s+(?:is due|jatuh tempo|closes|opens|ditutup|dibuka)$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  static String? _resolveUrl(Uri? base, String? rawHref) {
    if (rawHref == null) return null;
    final trimmed = rawHref.trim();
    if (trimmed.isEmpty || trimmed == '#') return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) return null;
    if (parsed.hasScheme) return parsed.toString();
    return base?.resolveUri(parsed).toString();
  }

  static String _originOf(String baseUrl) {
    final uri = Uri.tryParse(baseUrl);
    if (uri != null && uri.hasAuthority) {
      return '${uri.scheme}://${uri.authority}';
    }
    return baseUrl;
  }

  static bool _hasWsFeedbackGrade(Object? feedback) {
    if (feedback is! Map) return false;
    final gradeDisplay = feedback['gradefordisplay']?.toString() ?? '';
    if (_hasNumericGrade(gradeDisplay)) return true;
    final gradeMap = feedback['grade'];
    if (gradeMap is Map) {
      final rawGrade = gradeMap['grade']?.toString().trim() ?? '';
      final parsed = double.tryParse(rawGrade);
      if (parsed != null && parsed >= 0) return true;
    }
    return false;
  }

  static bool _isFutureOpenAvailability(String text) {
    final low = text.trim().toLowerCase();
    if (low.isEmpty) return false;
    if (low.contains('will not be available until') ||
        low.contains('tidak akan tersedia hingga') ||
        low.contains('will accept submissions from') ||
        low.contains('akan menerima pengajuan') ||
        low.contains('allow submissions from') ||
        low.contains('belum dibuka') ||
        low.contains('akan dibuka pada')) {
      return true;
    }
    final mentionsClose = low.contains('closed on') ||
        low.contains('this quiz closed') ||
        low.contains('kuis ini ditutup') ||
        low.contains('kuis telah ditutup') ||
        low.contains('available until') ||
        low.contains('tersedia hingga') ||
        low.contains('no longer accepting') ||
        low.contains('tidak lagi menerima');
    if (mentionsClose) return false;
    return low.contains('available from') || low.contains('tersedia mulai');
  }

  static bool _containsClosedOrRestrictedPhrase(String low) {
    if (low.isEmpty) return false;
    return low.contains('not available') ||
        low.contains('tidak tersedia') ||
        low.contains('restricted') ||
        low.contains('dibatasi') ||
        low.contains('do not have permission') ||
        low.contains('tidak memiliki izin') ||
        low.contains('cannot access') ||
        low.contains('tidak dapat mengakses') ||
        low.contains('no longer accepting') ||
        low.contains('tidak lagi menerima') ||
        low.contains('cut-off date') ||
        low.contains('batas akhir pengumpulan') ||
        low.contains('submission locked') ||
        low.contains('pengajuan terkunci') ||
        low.contains('terkunci');
  }

  static bool _containsQuizClosedPhrase(String low) {
    if (low.isEmpty) return false;
    return low.contains('this quiz closed') ||
        low.contains('quiz closed on') ||
        low.contains('kuis ini ditutup') ||
        low.contains('kuis telah ditutup') ||
        low.contains('no more attempts') ||
        low.contains('tidak ada lagi percobaan') ||
        low.contains('cannot attempt') ||
        low.contains('tidak dapat mengerjakan') ||
        low.contains('not currently available');
  }

  static bool _hasNumericGrade(String raw) {
    final t = raw.trim();
    if (t.isEmpty || t == '-') return false;
    return RegExp(r'\d').hasMatch(t);
  }

  /// Mengurai respons `core_course_get_contents` (REST WS JSON) menjadi
  /// daftar [CourseItem] + URL/CMID presensi tanpa memerlukan DOM HTML parser.
  static ParsedCoursePage? parseCourseContentsWsJson(
    SiteCourse course,
    String rawJson, {
    required String baseUrl,
    required int nowMs,
  }) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty || trimmed.startsWith('<')) return null;

    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      return null;
    }
    if (decoded is Map) {
      return null;
    }
    if (decoded is! List) {
      return null;
    }

    final baseUri = Uri.tryParse(baseUrl);
    final origin = _originOf(baseUrl);
    final items = <CourseItem>[];
    final seenCmids = <String>{};
    final closedTaskCmids = <String>{};
    int? attendanceCmid;
    String? attendanceUrl;

    for (final rawSection in decoded) {
      if (rawSection is! Map) continue;
      final sectionName =
          _decodeBasicHtmlEntities(rawSection['name']?.toString() ?? '');
      final modules = rawSection['modules'];
      if (modules is! List) continue;

      for (final rawMod in modules) {
        if (rawMod is! Map) continue;
        final cmidInt = (rawMod['id'] as num?)?.toInt();
        final modType =
            (rawMod['modname']?.toString() ?? '').trim().toLowerCase();
        final isTask = modType == 'assign' || modType == 'quiz';
        final rawUrl = rawMod['url']?.toString().trim();
        final availInfo = _decodeBasicHtmlEntities(
          rawMod['availabilityinfo']?.toString() ?? '',
        );

        final hiddenOrUnavailable =
            rawMod['uservisible'] == false || rawMod['visible'] == false;
        if (hiddenOrUnavailable || (isTask && (rawUrl == null || rawUrl.isEmpty))) {
          if (isTask &&
              cmidInt != null &&
              cmidInt > 0 &&
              !_isFutureOpenAvailability(availInfo)) {
            closedTaskCmids.add(cmidInt.toString());
          }
          continue;
        }
        if (cmidInt == null || cmidInt <= 0) continue;
        final cmid = cmidInt.toString();

        if (modType.isEmpty || modType == 'label') continue;

        final url = _resolveUrl(baseUri, rawUrl) ??
            '$origin/mod/$modType/view.php?id=$cmid';

        if (modType == 'attendance') {
          attendanceCmid ??= cmidInt;
          attendanceUrl ??= url;
        }

        if (!seenCmids.add(cmid)) continue;

        final title =
            _decodeBasicHtmlEntities(rawMod['name']?.toString() ?? '');
        if (title.isEmpty) continue;

        int? dueAt;
        final dates = rawMod['dates'];
        if (dates is List) {
          for (final d in dates) {
            if (d is! Map) continue;
            final dataid = d['dataid']?.toString() ?? '';
            if (dataid == 'duedate' || dataid == 'timeclose') {
              final ts = (d['timestamp'] as num?)?.toInt();
              if (ts != null && ts > 0) {
                dueAt = ts * 1000;
                break;
              }
            }
          }
        }

        final completionType = (rawMod['completion'] as num?)?.toInt();
        final hasManualToggle = completionType == 1;
        final completionData = rawMod['completiondata'];
        final completionState = completionData is Map
            ? (completionData['state'] as num?)?.toInt()
            : null;
        final manualCompleted = completionState == 1 || completionState == 2;

        items.add(
          CourseItem(
            id: CourseItem.makeId(course.siteId, cmid),
            siteId: course.siteId,
            courseId: course.id,
            remoteCmid: cmid,
            moduleType: modType,
            category: CourseItemCategory.fromModuleType(modType),
            sectionName: sectionName.isEmpty ? null : sectionName,
            title: title,
            itemUrl: url,
            dueAt: dueAt,
            manualCompleted: manualCompleted,
            canToggleCompletion: hasManualToggle,
            firstSeenAt: nowMs,
            updatedAt: nowMs,
          ),
        );
      }
    }

    return ParsedCoursePage(
      items: items,
      attendanceCmid: attendanceCmid,
      attendanceUrl: attendanceUrl,
      closedTaskCmids: closedTaskCmids,
    );
  }

  /// Mengurai respons `mod_assign_get_assignments` menjadi peta `cmid -> metadata tugas`.
  static Map<
      String,
      ({
        int assignId,
        int cmid,
        String name,
        int? dueAt,
        int? cutoffAt,
        int? allowSubmissionsFromAt,
      })> parseAssignmentsWsJson(String rawJson) {
    final unwrapped = _unwrapMoodleJsonObject(rawJson);
    final data = unwrapped.data;
    if (data == null || data['courses'] is! List) {
      return const <String,
          ({
            int assignId,
            int cmid,
            String name,
            int? dueAt,
            int? cutoffAt,
            int? allowSubmissionsFromAt,
          })>{};
    }

    final result = <String,
        ({
          int assignId,
          int cmid,
          String name,
          int? dueAt,
          int? cutoffAt,
          int? allowSubmissionsFromAt,
        })>{};
    for (final c in data['courses'] as List) {
      if (c is! Map || c['assignments'] is! List) continue;
      for (final a in c['assignments'] as List) {
        if (a is! Map) continue;
        final assignId = (a['id'] as num?)?.toInt();
        final cmid = (a['cmid'] as num?)?.toInt();
        if (assignId == null || cmid == null || cmid <= 0) continue;
        final dueSec = (a['duedate'] as num?)?.toInt();
        final dueAt =
            (dueSec != null && dueSec > 0) ? dueSec * 1000 : null;
        final cutoffSec = (a['cutoffdate'] as num?)?.toInt();
        final cutoffAt =
            (cutoffSec != null && cutoffSec > 0) ? cutoffSec * 1000 : null;
        final allowFromSec = (a['allowsubmissionsfromdate'] as num?)?.toInt();
        final allowSubmissionsFromAt =
            (allowFromSec != null && allowFromSec > 0)
                ? allowFromSec * 1000
                : null;
        final name = _decodeBasicHtmlEntities(a['name']?.toString() ?? '');
        result[cmid.toString()] = (
          assignId: assignId,
          cmid: cmid,
          name: name,
          dueAt: dueAt,
          cutoffAt: cutoffAt,
          allowSubmissionsFromAt: allowSubmissionsFromAt,
        );
      }
    }
    return result;
  }

  /// Mengurai respons `mod_assign_get_submission_status`:
  /// - Sudah dikumpulkan (`submitted`) atau sudah ada skor/nilai (`graded` /
  ///   `feedback.grade`) -> selesai (`isSubmitted: true`).
  /// - Terkunci (`locked`), pengumpulan dinonaktifkan (`submissionsenabled: false`),
  ///   atau tidak bisa edit/submit lagi (`canedit == false && cansubmit == false`,
  ///   atau lewat `cutoffdate`) selama bukan tugas yang belum dibuka -> dianggap
  ///   selesai (`isSubmitted: true, statusLabel: 'Ditutup'`).
  /// - Masih bisa dibuka & diisi tanpa jawaban/skor -> belum selesai (`false`).
  static ({bool isSubmitted, String? statusLabel}) parseAssignSubmissionStatusWs(
    String rawJson, {
    int? nowMs,
    int? cutoffAt,
    int? allowSubmissionsFromAt,
  }) {
    final unwrapped = _unwrapMoodleJsonObject(rawJson);
    final data = unwrapped.data;
    if (data == null) return (isSubmitted: false, statusLabel: null);

    final lastAttempt = data['lastattempt'];
    if (lastAttempt is! Map) return (isSubmitted: false, statusLabel: null);

    final sub = lastAttempt['submission'];
    final teamSub = lastAttempt['teamsubmission'];
    final rawStatus = (sub is Map ? sub['status'] : null) ??
        (teamSub is Map ? teamSub['status'] : null);
    final status = rawStatus?.toString().trim().toLowerCase() ?? '';
    final graded = lastAttempt['graded'] == true;
    final hasFeedbackGrade = _hasWsFeedbackGrade(data['feedback']);

    if (status == 'submitted') {
      return (isSubmitted: true, statusLabel: 'Submitted');
    }
    if ((graded || hasFeedbackGrade) && status != 'draft') {
      return (isSubmitted: true, statusLabel: 'Dinilai / Selesai');
    }

    // Jika tugas memang belum dibuka (tanggal mulai di masa depan), jangan
    // keliru menandainya sebagai ditutup.
    if (allowSubmissionsFromAt != null &&
        nowMs != null &&
        nowMs < allowSubmissionsFromAt) {
      return (isSubmitted: false, statusLabel: 'Belum dibuka');
    }

    final locked = lastAttempt['locked'] == true;
    final submissionsEnabled = lastAttempt['submissionsenabled'];

    // Hanya anggap ditutup/selesai jika aktivitas benar-benar dikunci dosen
    // atau pengumpulan dinonaktifkan. Bila sekadar melewati cut-off tanpa
    // jawaban (`status == 'new'`), tetap dianggap belum selesai sampai user
    // mengumpulkan, mendapat nilai, atau menandai "Mark as done".
    if (locked || submissionsEnabled == false) {
      return (isSubmitted: true, statusLabel: 'Ditutup');
    }

    if (status == 'draft') {
      return (isSubmitted: false, statusLabel: 'Draft');
    }
    return (
      isSubmitted: false,
      statusLabel: status.isEmpty || status == 'new'
          ? 'Belum dikumpulkan'
          : status,
    );
  }

  /// Mengurai respons `mod_quiz_get_quizzes_by_courses` menjadi peta `cmid -> metadata kuis`.
  static Map<
      String,
      ({int quizId, int cmid, String name, int? dueAt, int? openAt})>
      parseQuizzesWsJson(String rawJson) {
    final unwrapped = _unwrapMoodleJsonObject(rawJson);
    final data = unwrapped.data;
    if (data == null || data['quizzes'] is! List) {
      return const <String,
          ({int quizId, int cmid, String name, int? dueAt, int? openAt})>{};
    }

    final result = <String,
        ({int quizId, int cmid, String name, int? dueAt, int? openAt})>{};
    for (final q in data['quizzes'] as List) {
      if (q is! Map) continue;
      final quizId = (q['id'] as num?)?.toInt();
      final cmid = (q['coursemodule'] as num?)?.toInt();
      if (quizId == null || cmid == null || cmid <= 0) continue;
      final closeSec = (q['timeclose'] as num?)?.toInt();
      final dueAt =
          (closeSec != null && closeSec > 0) ? closeSec * 1000 : null;
      final openSec = (q['timeopen'] as num?)?.toInt();
      final openAt =
          (openSec != null && openSec > 0) ? openSec * 1000 : null;
      final name = _decodeBasicHtmlEntities(q['name']?.toString() ?? '');
      result[cmid.toString()] = (
        quizId: quizId,
        cmid: cmid,
        name: name,
        dueAt: dueAt,
        openAt: openAt,
      );
    }
    return result;
  }

  /// Mengurai respons `mod_quiz_get_user_attempts`.
  static ({bool isFinished, String? statusLabel}) parseQuizUserAttemptsWs(
    String rawJson,
  ) {
    final unwrapped = _unwrapMoodleJsonObject(rawJson);
    final data = unwrapped.data;
    if (data == null || data['attempts'] is! List) {
      return (isFinished: false, statusLabel: null);
    }

    var hasInProgress = false;
    for (final a in data['attempts'] as List) {
      if (a is! Map) continue;
      final state = a['state']?.toString().trim().toLowerCase() ?? '';
      final finishSec = (a['timefinish'] as num?)?.toInt() ?? 0;
      if (state == 'finished' || (finishSec > 0 && state != 'inprogress')) {
        return (isFinished: true, statusLabel: 'Selesai dikerjakan');
      }
      if (state == 'inprogress') {
        hasInProgress = true;
      }
    }
    return (
      isFinished: false,
      statusLabel: hasInProgress ? 'Sedang dikerjakan' : null,
    );
  }

  static ({bool authExpired, Map<Object?, Object?>? data})
      _unwrapMoodleJsonObject(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty || trimmed.startsWith('<')) {
      return (authExpired: true, data: null);
    }

    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      return (authExpired: false, data: null);
    }

    if (decoded is List) {
      if (decoded.isEmpty || decoded.first is! Map) {
        return (authExpired: false, data: null);
      }
      final first = (decoded.first as Map).cast<Object?, Object?>();
      if (first['error'] == true) {
        final exc = first['exception'];
        final errorCode =
            (exc is Map ? exc['errorcode']?.toString() : null) ?? '';
        final isAuth = errorCode == 'servicerequireslogin' ||
            errorCode == 'requireloginerror' ||
            errorCode == 'invalidsesskey' ||
            errorCode == 'invalidtoken' ||
            errorCode == 'expiredtoken';
        return (authExpired: isAuth, data: null);
      }
      final data = first['data'];
      return (
        authExpired: false,
        data: data is Map ? data.cast<Object?, Object?>() : null,
      );
    }

    if (decoded is Map) {
      final map = decoded.cast<Object?, Object?>();
      if (map['exception'] != null || map['errorcode'] != null) {
        final errCode = map['errorcode']?.toString() ?? '';
        final isAuth = errCode == 'invalidtoken' ||
            errCode == 'expiredtoken' ||
            errCode == 'servicerequireslogin' ||
            errCode == 'requireloginerror';
        return (authExpired: isAuth, data: null);
      }
      return (authExpired: false, data: map);
    }

    return (authExpired: false, data: null);
  }

  static String _decodeBasicHtmlEntities(String raw) {
    if (raw.isEmpty) return '';
    return _normalizeWhitespace(
      raw
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#039;', "'")
          .replaceAll('&#39;', "'")
          .replaceAll('&nbsp;', ' '),
    );
  }

  /// Mengurai tabel laporan nilai SPADA (`/grade/report/user/index.php?id=...`).
  ///
  /// Menangkap seluruh kolom resmi Moodle 3.11 (`Grade item`, `Calculated weight`,
  /// `Grade`, `Range`, `Percentage`, `Feedback` termasuk gambar umpan balik,
  /// `Contribution to course total`, serta kolom opsional seperti `Letter grade`,
  /// `Rank`, dan `Average`), baik untuk item bertautan (`a.gradeitemheader`)
  /// maupun item manual/non-tautan (`span.gradeitemheader`).
  static CourseGradeReport parseGradesHtml(
    int courseId,
    String courseName,
    String html, {
    required int nowMs,
    String baseOrigin = 'https://spada.upnyk.ac.id',
  }) {
    final doc = html_parser.parse(html);
    final baseUri = Uri.tryParse(baseOrigin);
    final table = doc.querySelector('table.user-grade') ??
        doc.querySelector('table.generaltable.user-grade') ??
        doc.querySelectorAll('table').cast<Element?>().firstWhere(
              (t) =>
                  t != null &&
                  (t.querySelector('td.column-grade') != null ||
                      t.querySelector('th.column-itemname') != null),
              orElse: () => null,
            );

    if (table == null) {
      return CourseGradeReport(
        courseId: courseId,
        courseName: courseName,
        rows: const <CourseGradeRow>[],
        fetchedAt: nowMs,
      );
    }

    final availableColumns = <String>[];
    for (final th in table.querySelectorAll('thead th')) {
      final cls = th.classes;
      for (final name in cls) {
        if (name.startsWith('column-') && !availableColumns.contains(name)) {
          availableColumns.add(name);
        }
      }
    }

    final rows = <CourseGradeRow>[];
    CourseGradeRow? courseTotal;
    var rowSeq = 0;

    for (final tr in table.querySelectorAll('tbody tr')) {
      if (tr.classes.contains('spacer')) continue;
      final headerCell = tr.querySelector('th');
      if (headerCell == null) continue;

      final thClasses = headerCell.classes;
      final levelMatch = RegExp(r'\blevel(\d+)\b').firstMatch(
        headerCell.attributes['class'] ?? '',
      );
      final level = int.tryParse(levelMatch?.group(1) ?? '') ?? 1;

      final isTotalRow = thClasses.contains('baggt') ||
          thClasses.contains('baggb') ||
          tr.classes.contains('baggt') ||
          tr.classes.contains('baggb');
      final gradeCell = _findGradeCell(tr, 'grade', 'grade');
      final colspan = int.tryParse(headerCell.attributes['colspan'] ?? '') ?? 1;

      final CourseGradeRowKind kind;
      if (isTotalRow) {
        kind = level <= 1
            ? CourseGradeRowKind.courseTotal
            : CourseGradeRowKind.categoryTotal;
      } else if (headerCell.id.startsWith('cat_') ||
          (gradeCell == null &&
              (thClasses.contains('category') || colspan > 1))) {
        kind = CourseGradeRowKind.category;
      } else {
        kind = CourseGradeRowKind.item;
      }

      final linkEl = headerCell.querySelector('a.gradeitemheader') ??
          headerCell.querySelector('a');
      final spanEl = headerCell.querySelector('span.gradeitemheader');
      final titleSource = linkEl ?? spanEl ?? headerCell;
      final title = _cleanElementTextWithoutHidden(titleSource);
      final itemUrl = _resolveUrl(baseUri, linkEl?.attributes['href']);
      final moduleType = _extractGradeModuleType(headerCell);

      final weightCell = _findGradeCell(tr, 'weight', 'weight');
      final rawWeight = _cleanGradeCellText(weightCell);
      final weightIsEmpty = rawWeight != null &&
          RegExp(r'\(\s*(?:empty|kosong)\s*\)', caseSensitive: false)
              .hasMatch(rawWeight);
      final calculatedWeight = rawWeight == null
          ? null
          : _normalizeWhitespace(
              rawWeight.replaceAll(
                RegExp(r'\(\s*(?:empty|kosong)\s*\)', caseSensitive: false),
                '',
              ),
            );

      final grade = _cleanGradeCellText(gradeCell);
      final rawRange = _cleanGradeCellText(_findGradeCell(tr, 'range', 'range'));
      final range = rawRange == null
          ? null
          : _normalizeWhitespace(
              rawRange
                  .replaceAll('\u2013', ' - ')
                  .replaceAll('\u2014', ' - '),
            );
      final percentage =
          _cleanGradeCellText(_findGradeCell(tr, 'percentage', 'percentage'));
      final contribution = _cleanGradeCellText(
        _findGradeCell(
          tr,
          'contributiontocoursetotal',
          'contributiontocoursetotal',
        ),
      );
      final letterGrade =
          _cleanGradeCellText(_findGradeCell(tr, 'lettergrade', 'lettergrade'));
      final rank = _cleanGradeCellText(_findGradeCell(tr, 'rank', 'rank'));
      final average =
          _cleanGradeCellText(_findGradeCell(tr, 'average', 'average'));

      final feedbackCell = _findGradeCell(tr, 'feedback', 'feedback');
      final feedbackExtracted = _extractFeedbackCell(feedbackCell, baseUri);

      if (title.isEmpty &&
          grade == null &&
          (calculatedWeight == null || calculatedWeight.isEmpty) &&
          feedbackExtracted.text == null &&
          feedbackExtracted.imageUrls.isEmpty) {
        continue;
      }

      final rowId = headerCell.id.trim().isNotEmpty
          ? headerCell.id.trim()
          : 'grade_row_${rowSeq++}';
      final row = CourseGradeRow(
        id: rowId,
        title: title.isEmpty ? 'Item Nilai' : title,
        kind: kind,
        level: level,
        moduleType: moduleType,
        itemUrl: itemUrl,
        calculatedWeight:
            (calculatedWeight != null && calculatedWeight.isNotEmpty)
                ? calculatedWeight
                : null,
        weightIsEmpty: weightIsEmpty,
        grade: grade,
        range: range,
        percentage: percentage,
        feedback: feedbackExtracted.text,
        feedbackImageUrls: feedbackExtracted.imageUrls,
        contributionToCourseTotal: contribution,
        letterGrade: letterGrade,
        rank: rank,
        average: average,
      );
      rows.add(row);
      if (kind == CourseGradeRowKind.courseTotal) {
        courseTotal = row;
      }
    }

    return CourseGradeReport(
      courseId: courseId,
      courseName: courseName,
      rows: rows,
      fetchedAt: nowMs,
      courseTotal: courseTotal,
      availableColumns: availableColumns,
    );
  }

  /// Mengurai tabel daftar partisipan SPADA (`/user/index.php?id=...&perpage=5000`).
  ///
  /// Membedakan foto profil kustom (`pluginfile.php/.../user/icon/...`) dari
  /// avatar bawaan (`defaultuserpic` / `theme/image.php/.../u/f*`) serta
  /// membersihkan duplikasi nama bawaan akun SPADA melalui
  /// [deduplicateSpadaDisplayName] tanpa mengubah nama yang sudah normal.
  static CourseParticipantsReport parseParticipantsHtml(
    int courseId,
    String courseName,
    String html, {
    required int nowMs,
    String baseOrigin = 'https://spada.upnyk.ac.id',
  }) {
    final doc = html_parser.parse(html);
    final baseUri = Uri.tryParse(baseOrigin);

    var totalFound = 0;
    final countEl = doc.querySelector('[data-region="participant-count"]');
    if (countEl != null) {
      final m = RegExp(r'(\d+)').firstMatch(countEl.text);
      if (m != null) {
        totalFound = int.tryParse(m.group(1) ?? '') ?? 0;
      }
    }

    final table = doc.querySelector('table#participants') ??
        doc.querySelector('table.userlist');
    if (table == null) {
      return CourseParticipantsReport(
        courseId: courseId,
        courseName: courseName,
        participants: const <CourseParticipant>[],
        totalFound: totalFound,
        fetchedAt: nowMs,
      );
    }

    // Petakan indeks kolom dari header agar kebal terhadap kolom checkbox dosen.
    final headerCells = table.querySelectorAll('thead tr th');
    int? rolesIdx;
    int? groupsIdx;
    int? lastAccessIdx;
    for (var i = 0; i < headerCells.length; i++) {
      final txt = _normalizeWhitespace(headerCells[i].text).toLowerCase();
      if (txt.contains('role') || txt.contains('peran')) {
        rolesIdx = i;
      } else if (txt.contains('group') || txt.contains('grup')) {
        groupsIdx = i;
      } else if (txt.contains('last access') ||
          txt.contains('akses terakhir')) {
        lastAccessIdx = i;
      }
    }

    final participants = <CourseParticipant>[];
    for (final tr in table.querySelectorAll('tbody tr')) {
      if (tr.classes.contains('emptyrow')) continue;
      final cells = tr.children
          .where((el) => el.localName == 'td' || el.localName == 'th')
          .toList(growable: false);
      if (cells.isEmpty) continue;

      Element? userLink;
      var nameColIdx = -1;
      for (var i = 0; i < cells.length; i++) {
        final link = cells[i].querySelector('a[href*="/user/view.php"]');
        if (link != null) {
          userLink = link;
          nameColIdx = i;
          break;
        }
      }
      if (userLink == null || nameColIdx < 0) continue;

      final nameCell = cells[nameColIdx];
      final rawName = _cleanParticipantName(userLink);
      if (rawName.isEmpty) continue;
      final displayName = deduplicateSpadaDisplayName(rawName);

      final profileUrl = _resolveUrl(baseUri, userLink.attributes['href']);
      final userId = profileUrl == null
          ? null
          : int.tryParse(Uri.tryParse(profileUrl)?.queryParameters['id'] ?? '');

      final avatarImg = nameCell.querySelector('img.userpicture') ??
          nameCell.querySelector('img');
      final avatarUrl = avatarImg == null
          ? null
          : SpadaAvatarHelper.normalizeHighResAvatarUrl(
              avatarImg.attributes['src'],
              fallbackClassAttr: avatarImg.attributes['class'],
              baseUrl: baseOrigin,
            );

      final resolvedRolesIdx = rolesIdx ?? (nameColIdx + 1);
      final resolvedGroupsIdx = groupsIdx ?? (nameColIdx + 2);
      final resolvedLastAccessIdx = lastAccessIdx ?? (nameColIdx + 3);

      final rolesRaw = resolvedRolesIdx < cells.length
          ? _cleanCellWithoutControls(cells[resolvedRolesIdx])
          : '';
      final roles = rolesRaw.isEmpty
          ? const <String>[]
          : rolesRaw
              .split(',')
              .map((s) => _normalizeWhitespace(s))
              .where((s) => s.isNotEmpty)
              .toList(growable: false);

      final groupsRaw = resolvedGroupsIdx < cells.length
          ? _cleanCellWithoutControls(cells[resolvedGroupsIdx])
          : '';
      final groupsLower = groupsRaw.toLowerCase();
      final groups = (groupsRaw.isEmpty ||
              groupsLower == 'no groups' ||
              groupsLower == 'tidak ada grup' ||
              groupsLower == 'none' ||
              groupsLower == '-')
          ? const <String>[]
          : groupsRaw
              .split(',')
              .map((s) => _normalizeWhitespace(s))
              .where((s) => s.isNotEmpty)
              .toList(growable: false);

      final lastAccess = resolvedLastAccessIdx < cells.length
          ? _cleanCellWithoutControls(cells[resolvedLastAccessIdx])
          : '';

      participants.add(
        CourseParticipant(
          userId: userId,
          rawName: rawName,
          displayName: displayName,
          profileUrl: profileUrl,
          avatarUrl: avatarUrl,
          roles: roles,
          groups: groups,
          lastAccess: lastAccess,
        ),
      );
    }

    return CourseParticipantsReport(
      courseId: courseId,
      courseName: courseName,
      participants: participants,
      totalFound: totalFound > 0 ? totalFound : participants.length,
      fetchedAt: nowMs,
    );
  }

  static Element? _findGradeCell(
    Element tr,
    String columnClass,
    String headerToken,
  ) {
    final direct = tr.querySelector('td.column-$columnClass');
    if (direct != null) return direct;
    for (final td in tr.querySelectorAll('td')) {
      final headers = (td.attributes['headers'] ?? '').toLowerCase();
      if (headers.split(RegExp(r'\s+')).any((h) => h == headerToken)) {
        return td;
      }
    }
    return null;
  }

  static String? _cleanGradeCellText(Element? cell) {
    if (cell == null) return null;
    final text = _normalizeWhitespace(
      cell.text.replaceAll('\u00A0', ' '),
    );
    if (text.isEmpty) return null;
    return text;
  }

  static String _cleanElementTextWithoutHidden(Element source) {
    final clone = source.clone(true);
    for (final hidden
        in clone.querySelectorAll('.accesshide, .sr-only, .visually-hidden')) {
      hidden.remove();
    }
    return _normalizeWhitespace(clone.text.replaceAll('\u00A0', ' '));
  }

  static String _cleanParticipantName(Element link) {
    final clone = link.clone(true);
    for (final hidden in clone.querySelectorAll(
      '.accesshide, .sr-only, .visually-hidden, .userinitials',
    )) {
      hidden.remove();
    }
    return _normalizeWhitespace(clone.text.replaceAll('\u00A0', ' '));
  }

  static String _cleanCellWithoutControls(Element cell) {
    final clone = cell.clone(true);
    for (final noise in clone.querySelectorAll(
      '.accesshide, .sr-only, .visually-hidden, .quickediticon, a[data-action]',
    )) {
      noise.remove();
    }
    return _normalizeWhitespace(clone.text.replaceAll('\u00A0', ' '));
  }

  static String? _extractGradeModuleType(Element headerCell) {
    final icon = headerCell.querySelector('img.itemicon') ??
        headerCell.querySelector('img');
    if (icon == null) return null;
    final alt = (icon.attributes['alt'] ?? icon.attributes['title'] ?? '')
        .trim()
        .toLowerCase();
    final src = (icon.attributes['src'] ?? '').toLowerCase();
    final combined = '$alt $src';
    if (combined.contains('assign')) return 'assign';
    if (combined.contains('quiz') || combined.contains('kuis')) return 'quiz';
    if (combined.contains('attendance') || combined.contains('presensi')) {
      return 'attendance';
    }
    if (combined.contains('forum')) return 'forum';
    if (combined.contains('workshop')) return 'workshop';
    if (combined.contains('lesson')) return 'lesson';
    if (combined.contains('manual')) return 'manual';
    return alt.isNotEmpty ? alt : null;
  }

  static ({String? text, List<String> imageUrls}) _extractFeedbackCell(
    Element? cell,
    Uri? baseUri,
  ) {
    if (cell == null) {
      return (text: null, imageUrls: const <String>[]);
    }
    final imageUrls = <String>[];
    for (final img in cell.querySelectorAll('img')) {
      final resolved = _resolveUrl(baseUri, img.attributes['src']);
      if (resolved == null) continue;
      final lower = resolved.toLowerCase();
      if (lower.contains('spacer.gif') || lower.startsWith('data:')) continue;
      if (!imageUrls.contains(resolved)) {
        imageUrls.add(resolved);
      }
    }

    final rawHtml = cell.innerHtml;
    if (rawHtml.trim().isEmpty) {
      return (text: null, imageUrls: imageUrls);
    }
    final withNewlines = rawHtml
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(
          RegExp(r'</(?:p|div|li|tr|h[1-6])>', caseSensitive: false),
          '\n',
        )
        .replaceAll(RegExp(r'<li\b[^>]*>', caseSensitive: false), '- ');
    final stripped = html_parser.parseFragment(withNewlines).text ?? '';
    final lines = stripped
        .replaceAll('\u00A0', ' ')
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
        .toList(growable: false);

    final buf = StringBuffer();
    var lastBlank = true;
    for (final line in lines) {
      if (line.isEmpty) {
        if (!lastBlank) {
          buf.writeln();
          lastBlank = true;
        }
      } else {
        if (buf.isNotEmpty && !lastBlank) {
          buf.writeln();
        }
        buf.write(line);
        lastBlank = false;
      }
    }
    final cleaned = buf.toString().trim();
    final text = (cleaned.isEmpty || cleaned == '-') ? null : cleaned;
    return (text: text, imageUrls: imageUrls);
  }

  static String _normalizeWhitespace(String raw) =>
      raw.replaceAll(RegExp(r'\s+'), ' ').trim();
}

