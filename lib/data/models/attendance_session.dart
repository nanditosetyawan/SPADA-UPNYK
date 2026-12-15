import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Sesi presensi resmi hasil pembacaan `/mod/attendance/view.php` (`attendance_sessions`).
@immutable
class AttendanceSession {
  const AttendanceSession({
    required this.id,
    required this.siteId,
    required this.courseId,
    required this.cmid,
    required this.startAt,
    required this.endAt,
    required this.description,
    this.statusText,
    this.canSubmitNow = false,
    this.submitUrl,
    this.remindedLeadAt,
    this.remindedOpenAt,
  });

  final String id;
  final String siteId;
  final String courseId;
  final String cmid;
  final int startAt;
  final int endAt;
  final String description;
  final String? statusText;
  final bool canSubmitNow;
  final String? submitUrl;
  final int? remindedLeadAt;
  final int? remindedOpenAt;

  static String makeId(String courseId, int startAt, int endAt) =>
      '$courseId:$startAt:$endAt';

  bool get isRecordedPresent {
    final s = (statusText ?? '').trim().toLowerCase();
    return s == 'present' ||
        s == 'hadir' ||
        s == 'late' ||
        s == 'terlambat' ||
        s == 'excused' ||
        s == 'izin' ||
        s == 'absent' ||
        s == 'alpha' ||
        s == 'alpa';
  }

  bool isOpenAt(int nowMs) => nowMs >= startAt && nowMs <= endAt;

  factory AttendanceSession.fromMap(Map<String, Object?> map) {
    return AttendanceSession(
      id: map['id']! as String,
      siteId: map['site_id']! as String,
      courseId: map['course_id']! as String,
      cmid: map['cmid']! as String,
      startAt: (map['start_at']! as num).toInt(),
      endAt: (map['end_at']! as num).toInt(),
      description: map['description']! as String,
      statusText: map['status_text'] as String?,
      canSubmitNow: ((map['can_submit_now'] as num?)?.toInt() ?? 0) != 0,
      submitUrl: map['submit_url'] as String?,
      remindedLeadAt: (map['reminded_lead_at'] as num?)?.toInt(),
      remindedOpenAt: (map['reminded_open_at'] as num?)?.toInt(),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'site_id': siteId,
        'course_id': courseId,
        'cmid': cmid,
        'start_at': startAt,
        'end_at': endAt,
        'description': description,
        'status_text': statusText,
        'can_submit_now': canSubmitNow ? 1 : 0,
        'submit_url': submitUrl,
        'reminded_lead_at': remindedLeadAt,
        'reminded_open_at': remindedOpenAt,
      };

  AttendanceSession copyWith({
    String? id,
    String? siteId,
    String? courseId,
    String? cmid,
    int? startAt,
    int? endAt,
    String? description,
    Object? statusText = _unset,
    bool? canSubmitNow,
    Object? submitUrl = _unset,
    Object? remindedLeadAt = _unset,
    Object? remindedOpenAt = _unset,
  }) {
    return AttendanceSession(
      id: id ?? this.id,
      siteId: siteId ?? this.siteId,
      courseId: courseId ?? this.courseId,
      cmid: cmid ?? this.cmid,
      startAt: startAt ?? this.startAt,
      endAt: endAt ?? this.endAt,
      description: description ?? this.description,
      statusText: identical(statusText, _unset)
          ? this.statusText
          : statusText as String?,
      canSubmitNow: canSubmitNow ?? this.canSubmitNow,
      submitUrl:
          identical(submitUrl, _unset) ? this.submitUrl : submitUrl as String?,
      remindedLeadAt: identical(remindedLeadAt, _unset)
          ? this.remindedLeadAt
          : remindedLeadAt as int?,
      remindedOpenAt: identical(remindedOpenAt, _unset)
          ? this.remindedOpenAt
          : remindedOpenAt as int?,
    );
  }
}

