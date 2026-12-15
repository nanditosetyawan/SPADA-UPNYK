import 'package:flutter/foundation.dart';

import '../../core/constants/app_constants.dart';

const Object _unset = Object();

/// Mata kuliah terdaftar pada satu situs LMS (tabel `site_courses`).
@immutable
class SiteCourse {
  const SiteCourse({
    required this.id,
    required this.siteId,
    required this.remoteCourseId,
    required this.shortname,
    required this.fullname,
    this.semesterCode,
    required this.viewUrl,
    this.startDate,
    this.endDate,
    this.isCurrentSemester = true,
    this.monitorEnabled = true,
    this.attendanceCmid,
    this.attendanceUrl,
    this.attendanceSound,
    this.materialSound,
    this.deadlineSound,
    this.attendanceLeadMinutes = AppConstants.defaultAttendanceLeadMinutes,
    this.baselineSyncedAt,
    this.lastSyncedAt,
    this.courseImageUrl,
    this.courseImagePath,
    this.courseCategory,
    this.completionProgress,
  });

  final String id;
  final String siteId;
  final int remoteCourseId;
  final String shortname;
  final String fullname;
  final String? semesterCode;
  final String viewUrl;
  final int? startDate;
  final int? endDate;
  final bool isCurrentSemester;
  final bool monitorEnabled;
  final int? attendanceCmid;
  final String? attendanceUrl;
  final String? attendanceSound;
  final String? materialSound;
  final String? deadlineSound;
  final int attendanceLeadMinutes;
  final int? baselineSyncedAt;
  final int? lastSyncedAt;
  final String? courseImageUrl;
  final String? courseImagePath;
  final String? courseCategory;
  final int? completionProgress;

  static String makeId(String siteId, int remoteCourseId) =>
      '$siteId:$remoteCourseId';

  /// Mengekstrak kode semester seperti `20261` dari nama lengkap `(20261)`,
  /// kategori kursus, awalan shortname (`261...` -> `20261`), atau `startDateMs`.
  static String? extractSemesterCode({
    required String fullname,
    String? shortname,
    String? courseCategory,
    int? startDateMs,
  }) {
    final paren = RegExp(r'\((\d{5})\)').firstMatch(fullname);
    if (paren != null) return paren.group(1);
    if (courseCategory != null) {
      final catMatch =
          RegExp(r'\b(20\d{2}[123])\b').firstMatch(courseCategory);
      if (catMatch != null) return catMatch.group(1);
    }
    if (shortname != null) {
      final shortMatch = RegExp(r'^(\d{2})([123])').firstMatch(shortname.trim());
      if (shortMatch != null) {
        return '20${shortMatch.group(1)}${shortMatch.group(2)}';
      }
    }
    if (startDateMs != null && startDateMs > 0) {
      final dt = DateTime.fromMillisecondsSinceEpoch(startDateMs);
      if (dt.month >= 8) return '${dt.year}1';
      if (dt.month == 1) return '${dt.year - 1}1';
      return '${dt.year - 1}2';
    }
    return null;
  }

  /// Memformat kode semester `20261` menjadi label akademik terbaca.
  static String formatSemesterLabel(String code) {
    final match = RegExp(r'^(\d{4})([123])$').firstMatch(code.trim());
    if (match == null) return 'Semester $code';
    final year = int.parse(match.group(1)!);
    final term = match.group(2)!;
    final label = switch (term) {
      '1' => 'Gasal',
      '2' => 'Genap',
      _ => 'Antara',
    };
    return '$label $year/${year + 1} ($code)';
  }

  /// Memformat kode semester `20261` menjadi label tahun ajaran bersih tanpa
  /// kode angka di dalam kurung (mis. `Gasal 2026/2027`).
  static String formatSemesterYearLabel(String code) {
    final match = RegExp(r'^(\d{4})([123])$').firstMatch(code.trim());
    if (match == null) return code.trim();
    final year = int.parse(match.group(1)!);
    final term = match.group(2)!;
    final label = switch (term) {
      '1' => 'Gasal',
      '2' => 'Genap',
      _ => 'Antara',
    };
    return '$label $year/${year + 1}';
  }

  factory SiteCourse.fromMap(Map<String, Object?> map) {
    return SiteCourse(
      id: map['id']! as String,
      siteId: map['site_id']! as String,
      remoteCourseId: (map['remote_course_id']! as num).toInt(),
      shortname: map['shortname']! as String,
      fullname: map['fullname']! as String,
      semesterCode: map['semester_code'] as String?,
      viewUrl: map['view_url']! as String,
      startDate: (map['start_date'] as num?)?.toInt(),
      endDate: (map['end_date'] as num?)?.toInt(),
      isCurrentSemester:
          ((map['is_current_semester'] as num?)?.toInt() ?? 1) != 0,
      monitorEnabled: ((map['monitor_enabled'] as num?)?.toInt() ?? 1) != 0,
      attendanceCmid: (map['attendance_cmid'] as num?)?.toInt(),
      attendanceUrl: map['attendance_url'] as String?,
      attendanceSound: map['attendance_sound'] as String?,
      materialSound: map['material_sound'] as String?,
      deadlineSound: map['deadline_sound'] as String?,
      attendanceLeadMinutes:
          (map['attendance_lead_minutes'] as num?)?.toInt() ??
              AppConstants.defaultAttendanceLeadMinutes,
      baselineSyncedAt: (map['baseline_synced_at'] as num?)?.toInt(),
      lastSyncedAt: (map['last_synced_at'] as num?)?.toInt(),
      courseImageUrl: map['course_image_url'] as String?,
      courseImagePath: map['course_image_path'] as String?,
      courseCategory: map['course_category'] as String?,
      completionProgress: (map['completion_progress'] as num?)?.toInt(),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'site_id': siteId,
        'remote_course_id': remoteCourseId,
        'shortname': shortname,
        'fullname': fullname,
        'semester_code': semesterCode,
        'view_url': viewUrl,
        'start_date': startDate,
        'end_date': endDate,
        'is_current_semester': isCurrentSemester ? 1 : 0,
        'monitor_enabled': monitorEnabled ? 1 : 0,
        'attendance_cmid': attendanceCmid,
        'attendance_url': attendanceUrl,
        'attendance_sound': attendanceSound,
        'material_sound': materialSound,
        'deadline_sound': deadlineSound,
        'attendance_lead_minutes': attendanceLeadMinutes,
        'baseline_synced_at': baselineSyncedAt,
        'last_synced_at': lastSyncedAt,
        'course_image_url': courseImageUrl,
        'course_image_path': courseImagePath,
        'course_category': courseCategory,
        'completion_progress': completionProgress,
      };

  SiteCourse copyWith({
    String? id,
    String? siteId,
    int? remoteCourseId,
    String? shortname,
    String? fullname,
    Object? semesterCode = _unset,
    String? viewUrl,
    Object? startDate = _unset,
    Object? endDate = _unset,
    bool? isCurrentSemester,
    bool? monitorEnabled,
    Object? attendanceCmid = _unset,
    Object? attendanceUrl = _unset,
    Object? attendanceSound = _unset,
    Object? materialSound = _unset,
    Object? deadlineSound = _unset,
    int? attendanceLeadMinutes,
    Object? baselineSyncedAt = _unset,
    Object? lastSyncedAt = _unset,
    Object? courseImageUrl = _unset,
    Object? courseImagePath = _unset,
    Object? courseCategory = _unset,
    Object? completionProgress = _unset,
  }) {
    return SiteCourse(
      id: id ?? this.id,
      siteId: siteId ?? this.siteId,
      remoteCourseId: remoteCourseId ?? this.remoteCourseId,
      shortname: shortname ?? this.shortname,
      fullname: fullname ?? this.fullname,
      semesterCode: identical(semesterCode, _unset)
          ? this.semesterCode
          : semesterCode as String?,
      viewUrl: viewUrl ?? this.viewUrl,
      startDate:
          identical(startDate, _unset) ? this.startDate : startDate as int?,
      endDate: identical(endDate, _unset) ? this.endDate : endDate as int?,
      isCurrentSemester: isCurrentSemester ?? this.isCurrentSemester,
      monitorEnabled: monitorEnabled ?? this.monitorEnabled,
      attendanceCmid: identical(attendanceCmid, _unset)
          ? this.attendanceCmid
          : attendanceCmid as int?,
      attendanceUrl: identical(attendanceUrl, _unset)
          ? this.attendanceUrl
          : attendanceUrl as String?,
      attendanceSound: identical(attendanceSound, _unset)
          ? this.attendanceSound
          : attendanceSound as String?,
      materialSound: identical(materialSound, _unset)
          ? this.materialSound
          : materialSound as String?,
      deadlineSound: identical(deadlineSound, _unset)
          ? this.deadlineSound
          : deadlineSound as String?,
      attendanceLeadMinutes:
          attendanceLeadMinutes ?? this.attendanceLeadMinutes,
      baselineSyncedAt: identical(baselineSyncedAt, _unset)
          ? this.baselineSyncedAt
          : baselineSyncedAt as int?,
      lastSyncedAt: identical(lastSyncedAt, _unset)
          ? this.lastSyncedAt
          : lastSyncedAt as int?,
      courseImageUrl: identical(courseImageUrl, _unset)
          ? this.courseImageUrl
          : courseImageUrl as String?,
      courseImagePath: identical(courseImagePath, _unset)
          ? this.courseImagePath
          : courseImagePath as String?,
      courseCategory: identical(courseCategory, _unset)
          ? this.courseCategory
          : courseCategory as String?,
      completionProgress: identical(completionProgress, _unset)
          ? this.completionProgress
          : completionProgress as int?,
    );
  }
}

