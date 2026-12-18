import 'package:flutter/foundation.dart';

/// Acara kalender akademik SPADA dari `core_calendar_get_calendar_monthly_view`.
@immutable
class SpadaCalendarEvent {
  const SpadaCalendarEvent({
    required this.id,
    required this.siteId,
    required this.title,
    this.description = '',
    this.component = '',
    this.moduleName = '',
    this.eventType = '',
    this.remoteCourseId,
    this.courseName,
    required this.startAt,
    required this.durationMs,
    this.cmid,
    this.targetUrl,
    this.isCompleted = false,
  });

  final int id;
  final String siteId;
  final String title;
  final String description;
  final String component;
  final String moduleName;
  final String eventType;
  final int? remoteCourseId;
  final String? courseName;
  final int startAt;
  final int durationMs;
  final String? cmid;
  final String? targetUrl;
  final bool isCompleted;

  int get endAt => startAt + (durationMs > 0 ? durationMs : 0);

  bool get isTaskEvent =>
      moduleName == 'assign' ||
      moduleName == 'quiz' ||
      eventType == 'due' ||
      eventType == 'close';

  bool get isAttendanceEvent =>
      moduleName == 'attendance' || eventType == 'attendance';
}

/// Hasil pembacaan acara kalender bulanan SPADA (read-only).
@immutable
class SpadaCalendarFetchResult {
  const SpadaCalendarFetchResult({
    required this.ok,
    this.authExpired = false,
    this.events = const <SpadaCalendarEvent>[],
    this.errorMessage,
    this.fetchedAt,
  });

  final bool ok;
  final bool authExpired;
  final List<SpadaCalendarEvent> events;
  final String? errorMessage;
  final int? fetchedAt;
}
