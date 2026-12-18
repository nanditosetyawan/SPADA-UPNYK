import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notifications/custom_sound_channel.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../data/models/attendance_schedule.dart';
import '../../data/models/attendance_session.dart';
import '../../data/models/course_forum.dart';
import '../../data/models/course_grade_item.dart';
import '../../data/models/course_item.dart';
import '../../data/models/course_participant.dart';
import '../../data/models/course_summary.dart';
import '../../data/models/custom_sound.dart';
import '../../data/models/notification_inbox_item.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/spada_calendar_event.dart';
import '../../data/repositories/academic_repository.dart';
import '../../engine/moodle/academic_reminder_evaluator.dart';
import '../../engine/moodle/moodle_mobile_ws_client.dart';
import '../../engine/moodle/spada_sync_service.dart';
import '../../engine/notifications/notification_router.dart';
import '../../engine/notifications/spada_notification_combiner.dart';
import 'app_providers.dart';

/// Detail lengkap satu mata kuliah untuk [CourseDetailScreen].
class CourseDetailData {
  const CourseDetailData({
    required this.course,
    required this.items,
    required this.sessions,
    required this.schedules,
  });

  final SiteCourse course;
  final List<CourseItem> items;
  final List<AttendanceSession> sessions;
  final List<AttendanceSchedule> schedules;
}

final academicReminderEvaluatorProvider =
    Provider<AcademicReminderEvaluator>((ref) {
  final vault = ref.watch(secureVaultProvider);
  return AcademicReminderEvaluator(
    academicRepo: ref.watch(academicRepositoryProvider),
    notificationService: ref.watch(localNotificationServiceProvider),
    notificationInbox: ref.watch(notificationInboxRepositoryProvider),
    sessionLogs: ref.watch(sessionLogRepositoryProvider),
    readSoundConfig: vault.readSecurityConfig,
  );
});

final spadaSyncServiceProvider = Provider<SpadaSyncService>((ref) {
  final notifService = ref.watch(localNotificationServiceProvider);
  final sessionLogs = ref.watch(sessionLogRepositoryProvider);
  final vault = ref.watch(secureVaultProvider);
  final inboxRepo = ref.watch(notificationInboxRepositoryProvider);
  final academicRepo = ref.watch(academicRepositoryProvider);
  final sharedDio = TlsTrustHelper.createConfiguredDio();
  ref.onDispose(() => sharedDio.close(force: true));
  final router = NotificationRouter(
    notificationLogs: ref.watch(notificationLogRepositoryProvider),
    rules: ref.watch(notificationRuleRepositoryProvider),
    dispatcher: notifService,
    notificationInbox: inboxRepo,
    sessionLogs: sessionLogs,
    defaultFallbackSound: () async =>
        (await vault.readSecurityConfig()).resolveGeneralSound(),
  );
  final siteRepo = ref.watch(siteRepositoryProvider);
  final combiner = SpadaNotificationCombiner(
    sites: siteRepo,
    academicRepo: academicRepo,
    inboxRepo: inboxRepo,
    router: router,
    readSoundConfig: vault.readSecurityConfig,
  );
  final wsClient = MoodleMobileWsClient(
    sites: siteRepo,
    sessionLogs: sessionLogs,
    dio: sharedDio,
  );
  return SpadaSyncService(
    sites: siteRepo,
    academicRepo: academicRepo,
    router: router,
    evaluator: ref.watch(academicReminderEvaluatorProvider),
    notificationInbox: inboxRepo,
    notificationCombiner: combiner,
    sessionLogs: sessionLogs,
    localNotifs: notifService,
    wsClient: wsClient,
    dio: sharedDio,
    readSoundConfig: vault.readSecurityConfig,
  );
});

final courseSummariesProvider = FutureProvider.autoDispose
    .family<List<CourseSummary>, ({String siteId, bool currentOnly})>(
        (ref, arg) {
  return ref
      .watch(academicRepositoryProvider)
      .getCourseSummaries(arg.siteId, currentSemesterOnly: arg.currentOnly);
});

final siteTasksProvider = FutureProvider.autoDispose
    .family<List<CourseTaskWithCourse>, ({String siteId, bool currentOnly})>(
        (ref, arg) {
  return ref
      .watch(academicRepositoryProvider)
      .getAllTasksForSite(arg.siteId, currentSemesterOnly: arg.currentOnly);
});

final customSoundChannelProvider = Provider<CustomSoundChannel>(
  (ref) => CustomSoundChannel(),
);

final customSoundsProvider =
    FutureProvider.autoDispose<List<CustomSound>>((ref) {
  return ref.watch(academicRepositoryProvider).getCustomSounds();
});

final customSoundLabelsProvider =
    FutureProvider.autoDispose<Map<String, String>>((ref) async {
  final list = await ref.watch(customSoundsProvider.future);
  return <String, String>{for (final s in list) s.uri: s.title};
});

final siteSchedulesProvider = FutureProvider.autoDispose
    .family<List<AttendanceScheduleWithCourse>, String>((ref, siteId) {
  return ref
      .watch(academicRepositoryProvider)
      .getAllEnabledSchedulesForSite(siteId);
});

final courseDetailProvider = FutureProvider.autoDispose
    .family<CourseDetailData?, String>((ref, courseId) async {
  final repo = ref.watch(academicRepositoryProvider);
  final course = await repo.getCourseById(courseId);
  if (course == null) return null;
  final results = await Future.wait<Object>([
    repo.getItemsByCourse(courseId),
    repo.getAttendanceSessionsByCourse(courseId),
    repo.getSchedulesByCourse(courseId),
  ]);
  return CourseDetailData(
    course: course,
    items: results[0] as List<CourseItem>,
    sessions: results[1] as List<AttendanceSession>,
    schedules: results[2] as List<AttendanceSchedule>,
  );
});

final courseGradesProvider = FutureProvider.autoDispose.family<
    CourseGradeFetchResult,
    ({SiteProfile site, int remoteCourseId, String courseName})>((ref, arg) {
  return ref.watch(spadaSyncServiceProvider).fetchCourseGrades(
        arg.site,
        remoteCourseId: arg.remoteCourseId,
        courseName: arg.courseName,
      );
});

final courseParticipantsProvider = FutureProvider.autoDispose.family<
    CourseParticipantsFetchResult,
    ({SiteProfile site, int remoteCourseId, String courseName})>((ref, arg) {
  return ref.watch(spadaSyncServiceProvider).fetchCourseParticipants(
        arg.site,
        remoteCourseId: arg.remoteCourseId,
        courseName: arg.courseName,
      );
});

final spadaAuthImageBytesProvider = FutureProvider.autoDispose
    .family<List<int>?, ({SiteProfile site, String url})>((ref, arg) {
  return ref
      .watch(spadaSyncServiceProvider)
      .fetchAuthenticatedImageBytes(arg.site, arg.url);
});

final calendarMonthEventsProvider = FutureProvider.autoDispose.family<
    SpadaCalendarFetchResult,
    ({SiteProfile site, int year, int month})>((ref, arg) {
  return ref.watch(spadaSyncServiceProvider).fetchCalendarMonth(
        arg.site,
        year: arg.year,
        month: arg.month,
      );
});

final courseForumsProvider = FutureProvider.autoDispose.family<
    CourseForumIndexFetchResult,
    ({SiteProfile site, int remoteCourseId, String courseName})>((ref, arg) {
  return ref.watch(spadaSyncServiceProvider).fetchCourseForums(
        arg.site,
        remoteCourseId: arg.remoteCourseId,
        courseName: arg.courseName,
      );
});

final forumDiscussionsProvider = FutureProvider.autoDispose.family<
    CourseForumDiscussionsFetchResult,
    ({
      SiteProfile site,
      int forumId,
      String forumUrl,
      String forumName,
    })>((ref, arg) {
  return ref.watch(spadaSyncServiceProvider).fetchForumDiscussions(
        arg.site,
        forumId: arg.forumId,
        forumUrl: arg.forumUrl,
        forumName: arg.forumName,
      );
});

final forumThreadProvider = FutureProvider.autoDispose.family<
    CourseForumThreadFetchResult,
    ({
      SiteProfile site,
      int discussionId,
      String discussionUrl,
      String subject,
    })>((ref, arg) {
  return ref.watch(spadaSyncServiceProvider).fetchForumThread(
        arg.site,
        discussionId: arg.discussionId,
        discussionUrl: arg.discussionUrl,
        subject: arg.subject,
      );
});

final notificationInboxProvider = FutureProvider.autoDispose
    .family<List<NotificationInboxItem>, String>((ref, siteId) async {
  final repo = ref.watch(notificationInboxRepositoryProvider);
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  try {
    await repo.purgeExpired(siteId, nowMs);
    await repo.reconcileDueBackupAlarms(siteId, nowMs);
  } catch (_) {}
  return repo.getForSite(siteId);
});

final unreadInboxCountProvider =
    FutureProvider.autoDispose.family<int, String>((ref, siteId) async {
  try {
    final repo = ref.watch(notificationInboxRepositoryProvider);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    try {
      await repo.purgeExpired(siteId, nowMs);
      await repo.reconcileDueBackupAlarms(siteId, nowMs);
    } catch (_) {}
    return await repo.unreadCountForSite(siteId);
  } catch (_) {
    // Fallback aman bila DB belum diinisialisasi di environment pengujian widget.
    return 0;
  }
});

