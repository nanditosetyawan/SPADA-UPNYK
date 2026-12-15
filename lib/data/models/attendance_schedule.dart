import 'package:flutter/foundation.dart';

import '../../core/constants/app_constants.dart';

const Object _unset = Object();

/// Jadwal presensi mingguan independen per mata kuliah (`attendance_schedules`).
@immutable
class AttendanceSchedule {
  const AttendanceSchedule({
    required this.id,
    required this.siteId,
    required this.courseId,
    required this.weekday,
    required this.startMinute,
    required this.endMinute,
    this.leadMinutes = AppConstants.defaultAttendanceLeadMinutes,
    this.label,
    this.isEnabled = true,
    this.lastNotifiedDate,
    this.lastOpenNotifiedDate,
  });

  final String id;
  final String siteId;
  final String courseId;

  /// `1` (Senin) .. `7` (Minggu), sesuai [DateTime.weekday].
  final int weekday;

  /// Menit dari pukul 00:00 (0..1439).
  final int startMinute;

  /// Menit dari pukul 00:00 (0..1439).
  final int endMinute;
  final int leadMinutes;
  final String? label;
  final bool isEnabled;
  final String? lastNotifiedDate;
  final String? lastOpenNotifiedDate;

  String get weekdayName => weekdayLabel(weekday);

  String get timeRangeLabel =>
      '${formatMinute(startMinute)} - ${formatMinute(endMinute)}';

  static String weekdayLabel(int weekday) => switch (weekday) {
        DateTime.monday => 'Senin',
        DateTime.tuesday => 'Selasa',
        DateTime.wednesday => 'Rabu',
        DateTime.thursday => 'Kamis',
        DateTime.friday => 'Jumat',
        DateTime.saturday => 'Sabtu',
        DateTime.sunday => 'Minggu',
        _ => 'Hari $weekday',
      };

  static String formatMinute(int minuteOfDay) {
    final m = minuteOfDay.clamp(0, 1439);
    final hh = (m ~/ 60).toString().padLeft(2, '0');
    final mm = (m % 60).toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  factory AttendanceSchedule.fromMap(Map<String, Object?> map) {
    return AttendanceSchedule(
      id: map['id']! as String,
      siteId: map['site_id']! as String,
      courseId: map['course_id']! as String,
      weekday: (map['weekday']! as num).toInt(),
      startMinute: (map['start_minute']! as num).toInt(),
      endMinute: (map['end_minute']! as num).toInt(),
      leadMinutes: (map['lead_minutes'] as num?)?.toInt() ??
          AppConstants.defaultAttendanceLeadMinutes,
      label: map['label'] as String?,
      isEnabled: ((map['is_enabled'] as num?)?.toInt() ?? 1) != 0,
      lastNotifiedDate: map['last_notified_date'] as String?,
      lastOpenNotifiedDate: map['last_open_notified_date'] as String?,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'site_id': siteId,
        'course_id': courseId,
        'weekday': weekday,
        'start_minute': startMinute,
        'end_minute': endMinute,
        'lead_minutes': leadMinutes,
        'label': label,
        'is_enabled': isEnabled ? 1 : 0,
        'last_notified_date': lastNotifiedDate,
        'last_open_notified_date': lastOpenNotifiedDate,
      };

  AttendanceSchedule copyWith({
    String? id,
    String? siteId,
    String? courseId,
    int? weekday,
    int? startMinute,
    int? endMinute,
    int? leadMinutes,
    Object? label = _unset,
    bool? isEnabled,
    Object? lastNotifiedDate = _unset,
    Object? lastOpenNotifiedDate = _unset,
  }) {
    return AttendanceSchedule(
      id: id ?? this.id,
      siteId: siteId ?? this.siteId,
      courseId: courseId ?? this.courseId,
      weekday: weekday ?? this.weekday,
      startMinute: startMinute ?? this.startMinute,
      endMinute: endMinute ?? this.endMinute,
      leadMinutes: leadMinutes ?? this.leadMinutes,
      label: identical(label, _unset) ? this.label : label as String?,
      isEnabled: isEnabled ?? this.isEnabled,
      lastNotifiedDate: identical(lastNotifiedDate, _unset)
          ? this.lastNotifiedDate
          : lastNotifiedDate as String?,
      lastOpenNotifiedDate: identical(lastOpenNotifiedDate, _unset)
          ? this.lastOpenNotifiedDate
          : lastOpenNotifiedDate as String?,
    );
  }
}

