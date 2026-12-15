import 'package:flutter/foundation.dart';

import 'attendance_session.dart';
import 'site_course.dart';

/// Ringkasan teragregasi satu mata kuliah untuk tampilan dashboard & daftar matkul.
@immutable
class CourseSummary {
  const CourseSummary({
    required this.course,
    required this.totalTasks,
    required this.pendingTasks,
    required this.materialCount,
    required this.scheduleCount,
    this.nextDueAt,
    this.nextDueTitle,
    this.openAttendanceSession,
    this.nextAttendanceStartAt,
  });

  final SiteCourse course;
  final int totalTasks;
  final int pendingTasks;
  final int materialCount;
  final int scheduleCount;
  final int? nextDueAt;
  final String? nextDueTitle;
  final AttendanceSession? openAttendanceSession;
  final int? nextAttendanceStartAt;
}

