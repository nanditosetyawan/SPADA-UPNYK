import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/widget_bridge_channel.dart';
import '../../data/models/power_telemetry.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../../engine/moodle/spada_sync_service.dart';
import '../../engine/notifications/local_notification_service.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/service_status_provider.dart';
import '../providers/spada_session_provider.dart';
import '../screens/browser_screen.dart';
import 'app_icon.dart';
import 'soft_components.dart';
import 'spada_auth_dialogs.dart';

/// Menginvalidasi seluruh provider akademik & akun SPADA setelah sinkronisasi
/// selesai atau setiap kali satu mata kuliah selesai dipindai secara live.
void invalidateSpadaAcademicProviders(
  WidgetRef ref,
  String siteId, {
  bool includeCalendarRemote = true,
}) {
  ref.invalidate(
    courseSummariesProvider((siteId: siteId, currentOnly: true)),
  );
  ref.invalidate(
    courseSummariesProvider((siteId: siteId, currentOnly: false)),
  );
  ref.invalidate(siteTasksProvider((siteId: siteId, currentOnly: true)));
  ref.invalidate(siteTasksProvider((siteId: siteId, currentOnly: false)));
  ref.invalidate(siteSchedulesProvider(siteId));
  ref.invalidate(siteAttendanceSessionsProvider(siteId));
  if (includeCalendarRemote) {
    ref.invalidate(calendarMonthEventsProvider);
  }
  ref.invalidate(notificationInboxProvider(siteId));
  ref.invalidate(unreadInboxCountProvider(siteId));
  ref.invalidate(spadaSiteProvider);
  ref.invalidate(spadaAccountProvider);
  invalidateSpadaWidgets(ref.container, siteId);
}

/// Memperbarui snapshot Android Homescreen Widget secara aman tanpa melempar
/// galat di environment uji widget yang tidak menjalankan SQLite.
void invalidateSpadaWidgets(ProviderContainer container, String siteId) {
  try {
    final academic = container.read(academicRepositoryProvider);
    if (academic.hasOpenDatabase != true) return;
    final sites = container.read(siteRepositoryProvider);
    final inbox = container.read(notificationInboxRepositoryProvider);
    final vault = container.read(secureVaultProvider);
    unawaited(
      WidgetBridgeChannel.instance.syncFromRepositories(
        sites: sites,
        academic: academic,
        inbox: inbox,
        readSecurityConfig: vault.readSecurityConfig,
        siteIdOverride: siteId,
      ),
    );
  } catch (_) {}
}

/// Menginvalidasi provider akademik langsung via [ProviderContainer] sehingga
/// pembaruan 1-per-1 tetap mulus masuk ke semua tab/halaman aktif meskipun
/// layar pemanggil awal telah berpindah atau dialog ditutup ke latar.
void invalidateSpadaAcademicProvidersWithContainer(
  ProviderContainer container,
  String siteId, {
  bool includeAccount = true,
  bool includeCalendarRemote = true,
}) {
  try {
    container.invalidate(
      courseSummariesProvider((siteId: siteId, currentOnly: true)),
    );
    container.invalidate(
      courseSummariesProvider((siteId: siteId, currentOnly: false)),
    );
    container.invalidate(
      siteTasksProvider((siteId: siteId, currentOnly: true)),
    );
    container.invalidate(
      siteTasksProvider((siteId: siteId, currentOnly: false)),
    );
    container.invalidate(siteSchedulesProvider(siteId));
    container.invalidate(siteAttendanceSessionsProvider(siteId));
    if (includeCalendarRemote) {
      container.invalidate(calendarMonthEventsProvider);
    }
    container.invalidate(notificationInboxProvider(siteId));
    container.invalidate(unreadInboxCountProvider(siteId));
    if (includeAccount) {
      container.invalidate(spadaSiteProvider);
      container.invalidate(spadaAccountProvider);
    }
    invalidateSpadaWidgets(container, siteId);
  } catch (_) {
    // Abaikan bila ProviderContainer sudah ter-dispose saat pengujian selesai.
  }
}

/// Pengelola sesi sinkronisasi SPADA yang sedang berjalan secara global agar:
/// - tombol reload berputar di kanan atas (Home, Presensi, Matkul) selalu sinkron,
/// - mengetuk tombol reload berputar atau notifikasi progres Android langsung
///   membuka kembali pop-up progres yang sama tanpa memulai proses ganda,
/// - setiap data matkul/tugas/presensi yang baru selesai dipindai langsung
///   mengalir masuk 1-per-1 ke seluruh layar tanpa perlu refresh manual.
abstract final class SpadaSyncSessionManager {
  static final ValueNotifier<bool> isRunning = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> isQuietSyncing = ValueNotifier<bool>(false);
  static final ValueNotifier<int> dataRevision = ValueNotifier<int>(0);
  static int _quietSyncCount = 0;
  static _ActiveSpadaSyncHandle? _active;

  static bool get hasActiveSync =>
      _active != null &&
      !_active!.completed &&
      !_active!.disposed &&
      !_active!.userCancelled;

  static void cancelActiveSync() {
    _active?.cancelSync();
  }

  static void notifyDataChanged() {
    dataRevision.value = dataRevision.value + 1;
  }

  static void beginQuietSync() {
    _quietSyncCount++;
    if (!isQuietSyncing.value) isQuietSyncing.value = true;
  }

  static void endQuietSync() {
    if (_quietSyncCount > 0) _quietSyncCount--;
    if (_quietSyncCount == 0 && isQuietSyncing.value) {
      isQuietSyncing.value = false;
    }
  }

  /// Khusus unit/widget test untuk membersihkan state global antar skenario.
  static void resetForTest() {
    final cur = _active;
    _active = null;
    isRunning.value = false;
    _quietSyncCount = 0;
    isQuietSyncing.value = false;
    dataRevision.value = 0;
    if (cur != null && !cur.disposed) {
      cur.completed = true;
      cur.modalOpen = false;
      cur.disposeIfReady();
    }
  }
}

class _ActiveSpadaSyncHandle {
  _ActiveSpadaSyncHandle({
    required this.siteId,
    required this.progressNotifier,
    required this.outcomeNotifier,
    required this.cancelToken,
    required this.notifService,
    required this.silentOnAuthError,
    this.triggerReason,
    this.onLoginAction,
    this.onExitToApp,
  });

  final String siteId;
  final ValueNotifier<SpadaSyncProgress> progressNotifier;
  final ValueNotifier<SpadaSyncOutcome?> outcomeNotifier;
  final CancelToken cancelToken;
  final LocalNotificationService notifService;
  final bool silentOnAuthError;
  final String? triggerReason;
  final VoidCallback? onLoginAction;
  final Future<void> Function()? onExitToApp;

  Future<SpadaSyncOutcome>? future;
  bool modalOpen = false;
  bool modalDismissedToBackground = false;
  bool userCancelled = false;
  bool abortedSilently = false;
  bool completed = false;
  bool disposed = false;

  int? _lastNotifPct;
  SpadaSyncStage? _lastNotifStage;
  int _lastNotifCompleted = -1;

  void pushProgressNotification(
    SpadaSyncProgress p, {
    bool force = false,
  }) {
    if (completed || userCancelled || abortedSilently || disposed) return;
    final pct = (p.fraction * 100).round().clamp(0, 100);
    if (!force &&
        p.stage == _lastNotifStage &&
        p.completedCourses == _lastNotifCompleted &&
        _lastNotifPct != null &&
        (pct - _lastNotifPct!).abs() < 3) {
      return;
    }
    _lastNotifPct = pct;
    _lastNotifStage = p.stage;
    _lastNotifCompleted = p.completedCourses;
    unawaited(
      notifService.showSyncProgressNotification(
        siteId: siteId,
        title: p.message,
        body:
            p.detail ?? triggerReason ?? AppStrings.current.processingSpadaData,
        progressPercent: pct,
      ),
    );
  }

  Future<void> clearNotification() async {
    await notifService.dismissSyncProgressNotification();
  }

  void cancelSync() {
    userCancelled = true;
    abortedSilently = true;
    modalDismissedToBackground = true;
    if (identical(SpadaSyncSessionManager._active, this)) {
      SpadaSyncSessionManager._active = null;
      SpadaSyncSessionManager.isRunning.value = false;
    }
    if (!cancelToken.isCancelled) {
      cancelToken.cancel('user_cancelled');
    }
    unawaited(clearNotification());
  }

  void disposeIfReady() {
    if (disposed || !completed || modalOpen) return;
    disposed = true;
    progressNotifier.dispose();
    outcomeNotifier.dispose();
    if (identical(SpadaSyncSessionManager._active, this)) {
      SpadaSyncSessionManager._active = null;
    }
  }
}

/// Membuka kembali pop-up progres sinkronisasi yang sedang berjalan di latar
/// (dipanggil saat mengetuk notifikasi progres Android atau ikon reload yang
/// sedang berputar di kanan atas halaman).
Future<bool> reopenActiveSpadaSyncDialog(BuildContext context) async {
  final handle = SpadaSyncSessionManager._active;
  if (handle == null || handle.disposed || !context.mounted) return false;
  if (handle.modalOpen) return true;
  await _presentSyncModal(context, handle);
  return true;
}

Future<void> _presentSyncModal(
  BuildContext context,
  _ActiveSpadaSyncHandle handle,
) async {
  if (handle.modalOpen || handle.disposed || !context.mounted) return;
  handle.modalOpen = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: AppPalette.of(context).barrierScrim,
      builder: (dialogContext) => _SpadaSyncModal(
        progressListenable: handle.progressNotifier,
        outcomeListenable: handle.outcomeNotifier,
        silentOnAuthError: handle.silentOnAuthError,
        suppressAborted: () => handle.abortedSilently,
        triggerReason: handle.triggerReason,
        onRunInBackground: () {
          handle.modalDismissedToBackground = true;
          Navigator.of(dialogContext).pop();
        },
        onCancelSync: () {
          handle.cancelSync();
          Navigator.of(dialogContext).pop();
        },
        onLoginAction: handle.onLoginAction == null
            ? null
            : () {
                Navigator.of(dialogContext).pop();
                handle.onLoginAction!();
              },
        onExitToApp: handle.onExitToApp == null
            ? null
            : () async {
                Navigator.of(dialogContext).pop();
                await handle.onExitToApp!();
              },
      ),
    );
  } finally {
    handle.modalOpen = false;
    if (!handle.completed && !handle.userCancelled) {
      handle.modalDismissedToBackground = true;
    }
    handle.disposeIfReady();
  }
}

bool _isActivitySubmissionUrl(String rawUrl) {
  final path = (Uri.tryParse(rawUrl)?.path ?? rawUrl).toLowerCase();
  return path.contains('/mod/attendance/') ||
      path.contains('/mod/assign/') ||
      path.contains('/mod/quiz/') ||
      path.contains('/mod/workshop/') ||
      path.contains('/mod/forum/');
}

Future<List<String>> _resolveTouchedCourseIds({
  required String siteId,
  required String? targetCourseId,
  required List<String> visitedUrls,
  required List<SiteCourse> existingCourses,
  required AcademicRepository academicRepo,
}) async {
  final matched = <String>{};
  if (targetCourseId != null && targetCourseId.isNotEmpty) {
    matched.add(targetCourseId);
  }
  if (visitedUrls.isEmpty) return matched.toList(growable: false);

  final byRemoteCourseId = <int, String>{
    for (final c in existingCourses) c.remoteCourseId: c.id,
  };
  final byAttendanceCmid = <int, String>{
    for (final c in existingCourses)
      if (c.attendanceCmid != null) c.attendanceCmid!: c.id,
  };

  final candidateTaskCmids = <String>{};
  final candidateSessIds = <String>{};
  var visitedAttendanceWithoutId = false;

  for (final raw in visitedUrls) {
    final uri = Uri.tryParse(raw);
    if (uri == null) continue;
    final path = uri.path.toLowerCase();
    final idParam = uri.queryParameters['id']?.trim();
    final idInt = idParam != null ? int.tryParse(idParam) : null;

    if (path.contains('/course/view.php') && idInt != null) {
      final cid = byRemoteCourseId[idInt];
      if (cid != null) matched.add(cid);
    } else if (path.contains('/mod/attendance/')) {
      final cid = idInt != null ? byAttendanceCmid[idInt] : null;
      if (cid != null) {
        matched.add(cid);
      } else {
        final sessId = uri.queryParameters['sessid']?.trim();
        if (sessId != null && sessId.isNotEmpty) {
          candidateSessIds.add(sessId);
        } else {
          visitedAttendanceWithoutId = true;
        }
      }
    } else if ((path.contains('/mod/assign/') || path.contains('/mod/quiz/')) &&
        idParam != null &&
        idParam.isNotEmpty) {
      candidateTaskCmids.add(idParam);
    }
  }

  if (candidateTaskCmids.isNotEmpty) {
    try {
      final tasks = await academicRepo.getAllTasksForSite(
        siteId,
        currentSemesterOnly: false,
      );
      for (final entry in tasks) {
        if (candidateTaskCmids.contains(entry.item.remoteCmid)) {
          matched.add(entry.course.id);
        }
      }
    } catch (_) {}
  }

  if (candidateSessIds.isNotEmpty || visitedAttendanceWithoutId) {
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final sessions = await academicRepo.getAttendanceSessionsForSite(
        siteId,
        currentSemesterOnly: false,
      );
      for (final entry in sessions) {
        final submitUrl = entry.session.submitUrl ?? '';
        final hitSess = candidateSessIds.any(
          (sid) => submitUrl.contains('sessid=$sid'),
        );
        final openFallback = visitedAttendanceWithoutId &&
            (entry.session.canSubmitNow || entry.session.isOpenAt(nowMs)) &&
            !entry.session.isRecordedPresent;
        if (hitSess || openFallback) {
          matched.add(entry.course.id);
        }
      }
    } catch (_) {}
  }

  return matched.toList(growable: false);
}

/// Memeriksa tindak lanjut sinkronisasi segera setelah pengguna kembali dari
/// [BrowserScreen]:
/// 1. Bila akun baru masuk dan DB masih kosong -> tampilkan pop-up sinkronisasi awal.
/// 2. Bila pengguna baru saja mengunjungi halaman presensi, tugas, kuis, atau
///    mata kuliah -> jalankan pembaruan senyap khusus matkul terkait agar status
///    presensi/tugas langsung berubah tanpa perlu refresh manual.
Future<void> syncIfMissingAfterBrowserReturn({
  required BuildContext context,
  required WidgetRef ref,
  required SiteProfile site,
  required bool authenticated,
  String? targetCourseId,
  List<String> visitedUrls = const <String>[],
}) async {
  invalidateSpadaAcademicProviders(ref, site.id);
  if (!context.mounted) return;
  if (SpadaSyncSessionManager.hasActiveSync) {
    if (authenticated) {
      await reopenActiveSpadaSyncDialog(context);
    }
    return;
  }

  final effectiveVisited = visitedUrls.isNotEmpty
      ? visitedUrls
      : BrowserScreen.takeLastVisitedUrls(site.id);

  final academicRepo = ref.read(academicRepositoryProvider);
  final existingCourses = await academicRepo.getCoursesBySite(
    site.id,
    currentSemesterOnly: false,
  );
  if (!context.mounted) return;

  if (existingCourses.isEmpty) {
    if (!authenticated) return;
    await runSpadaSyncWithDialog(
      context: context,
      ref: ref,
      site: site,
      forceFullScan: true,
      triggerReason: AppStrings.current.preparingYourSpadaData,
    );
    return;
  }

  final hasActiveSession = authenticated || site.authStatus == AuthStatus.active;
  if (!hasActiveSession) return;

  final touchedCourseIds = await _resolveTouchedCourseIds(
    siteId: site.id,
    targetCourseId: targetCourseId,
    visitedUrls: effectiveVisited,
    existingCourses: existingCourses,
    academicRepo: academicRepo,
  );
  final touchedActivityPath = effectiveVisited.any(_isActivitySubmissionUrl);
  if (touchedCourseIds.isEmpty && !touchedActivityPath) return;

  ref.read(secureVaultProvider).invalidateSiteCache(site.id);
  final syncService = ref.read(spadaSyncServiceProvider);

  SpadaSyncSessionManager.beginQuietSync();
  try {
    if (touchedCourseIds.isNotEmpty && touchedCourseIds.length <= 4) {
      for (final cid in touchedCourseIds) {
        final res = await syncService.syncCourseOnDemand(site, cid);
        if (context.mounted) {
          ref.invalidate(courseDetailProvider(cid));
          invalidateSpadaAcademicProviders(ref, site.id);
        }
        if (res.authExpired) break;
      }
    } else {
      await syncService.syncSite(
        site,
        forceFullScan: true,
        includePastSemesters: false,
      );
      if (context.mounted) {
        invalidateSpadaAcademicProviders(ref, site.id);
      }
    }
  } catch (_) {
    // Gagal jaringan senyap: tidak memunculkan dialog galat yang mengganggu.
  } finally {
    SpadaSyncSessionManager.endQuietSync();
  }
}

/// Menjalankan sinkronisasi SPADA disertai pop-up progres bersih bergaya
/// Clean Soft-UI dan notifikasi progres Android non-dismissible selama proses
/// berlangsung. Dapat didahului langkah [onBeforeSync] (mis. login otomatis).
Future<SpadaSyncOutcome?> runSpadaSyncWithDialog({
  required BuildContext context,
  required WidgetRef ref,
  required SiteProfile site,
  bool forceFullScan = true,
  bool? includePastSemesters,
  bool silentOnAuthError = false,
  bool triggerEcoSync = false,
  String? triggerReason,
  Future<bool> Function(void Function(SpadaSyncProgress) updateProgress)?
      onBeforeSync,
  Future<bool> Function(
    void Function(SpadaSyncProgress) updateProgress,
    CancelToken cancelToken,
  )? onBeforeSyncCancellable,
  String? Function()? preSyncErrorMessage,
  bool Function()? suppressModalOnBeforeSyncAbort,
  VoidCallback? onLoginPressed,
  VoidCallback? onOpenBrowser,
  Future<void> Function()? onExitToApp,
}) async {
  final existing = SpadaSyncSessionManager._active;
  if (existing != null &&
      !existing.completed &&
      !existing.disposed &&
      !existing.userCancelled) {
    await reopenActiveSpadaSyncDialog(context);
    final res = await existing.future;
    if (res == null ||
        existing.abortedSilently ||
        existing.userCancelled ||
        res.cancelled ||
        (existing.silentOnAuthError && res.authExpired)) {
      return null;
    }
    return res;
  }

  final container = ProviderScope.containerOf(context, listen: false);
  final syncService = ref.read(spadaSyncServiceProvider);
  final vault = ref.read(secureVaultProvider);
  final telemetryRepo = ref.read(powerTelemetryRepositoryProvider);
  final notifService = ref.read(localNotificationServiceProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final statusNotifier = ref.read(serviceStatusProvider.notifier);

  final initialIncludePast = includePastSemesters ??
      ref.read(appSecurityConfigProvider).value?.showAllSemesters ??
      false;
  final initialProgress = SpadaSyncProgress(
    stage: SpadaSyncStage.connecting,
    message: AppStrings.current.verifyingSpadaSession,
    detail: initialIncludePast
        ? AppStrings.current.contactingAllSemesters
        : AppStrings.current.contactingActiveSemester,
  );
  final progressNotifier = ValueNotifier<SpadaSyncProgress>(initialProgress);
  final outcomeNotifier = ValueNotifier<SpadaSyncOutcome?>(null);

  if (triggerEcoSync) {
    unawaited(statusNotifier.triggerEcoSyncNow());
  }

  final sw = Stopwatch()..start();
  final cancelToken = CancelToken();
  final handle = _ActiveSpadaSyncHandle(
    siteId: site.id,
    progressNotifier: progressNotifier,
    outcomeNotifier: outcomeNotifier,
    cancelToken: cancelToken,
    notifService: notifService,
    silentOnAuthError: silentOnAuthError,
    triggerReason: triggerReason,
    onLoginAction: onLoginPressed ?? onOpenBrowser,
    onExitToApp: onExitToApp,
  );
  SpadaSyncSessionManager._active = handle;
  SpadaSyncSessionManager.isRunning.value = true;
  handle.pushProgressNotification(initialProgress, force: true);

  Future<SpadaSyncOutcome> executeAll() async {
    try {
      if (onBeforeSyncCancellable != null || onBeforeSync != null) {
        void pushBeforeProgress(SpadaSyncProgress p) {
          if (handle.disposed) return;
          progressNotifier.value = p;
          handle.pushProgressNotification(p);
        }

        final canContinue = onBeforeSyncCancellable != null
            ? await onBeforeSyncCancellable(pushBeforeProgress, cancelToken)
            : await onBeforeSync!(pushBeforeProgress);
        if (cancelToken.isCancelled || handle.userCancelled) {
          sw.stop();
          const cancelledOutcome = SpadaSyncOutcome(cancelled: true);
          if (!handle.disposed) outcomeNotifier.value = cancelledOutcome;
          return cancelledOutcome;
        }
        if (!canContinue) {
          sw.stop();
          if (suppressModalOnBeforeSyncAbort?.call() ?? false) {
            handle.abortedSilently = true;
            const aborted = SpadaSyncOutcome(authExpired: true);
            if (!handle.disposed) outcomeNotifier.value = aborted;
            return aborted;
          }
          final err = preSyncErrorMessage?.call();
          final failedOutcome = SpadaSyncOutcome(
            authExpired: err == null,
            errorMessage: err,
          );
          if (!handle.disposed) outcomeNotifier.value = failedOutcome;
          return failedOutcome;
        }
      }

      if (cancelToken.isCancelled || handle.userCancelled) {
        sw.stop();
        const cancelledOutcome = SpadaSyncOutcome(cancelled: true);
        if (!handle.disposed) outcomeNotifier.value = cancelledOutcome;
        return cancelledOutcome;
      }

      final shouldIncludePast = includePastSemesters ??
          (await vault.readSecurityConfig()).showAllSemesters;
      final res = await syncService.syncSite(
        site,
        forceFullScan: forceFullScan,
        includePastSemesters: shouldIncludePast,
        cancelToken: cancelToken,
        onProgress: (p) {
          if (handle.disposed) return;
          progressNotifier.value = p;
          handle.pushProgressNotification(p);
          if (p.dataChanged) {
            invalidateSpadaAcademicProvidersWithContainer(
              container,
              site.id,
              includeAccount: false,
              includeCalendarRemote: false,
            );
            SpadaSyncSessionManager.notifyDataChanged();
          }
        },
      );
      sw.stop();
      if (res.httpRequests > 0) {
        try {
          final cfg = await vault.readSecurityConfig();
          await telemetryRepo.recordWorkEvent(
            type: PowerWorkType.academicSync,
            httpReqs: res.httpRequests,
            rxBytes: res.rxBytes,
            txBytes: res.txBytes,
            workMs: sw.elapsedMilliseconds,
            batteryMode: cfg.batteryMode.value,
          );
        } catch (_) {}
      }
      if (!handle.disposed) outcomeNotifier.value = res;
      invalidateSpadaAcademicProvidersWithContainer(
        container,
        site.id,
        includeAccount: true,
      );
      SpadaSyncSessionManager.notifyDataChanged();
      if (!handle.modalOpen &&
          handle.modalDismissedToBackground &&
          messenger != null &&
          res.ok &&
          !handle.userCancelled) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              AppStrings.current.syncSummaryMessage(
                res.courseCount,
                res.newMaterialCount,
                res.newTaskCount,
              ),
            ),
          ),
        );
      }
      return res;
    } finally {
      handle.completed = true;
      if (identical(SpadaSyncSessionManager._active, handle)) {
        SpadaSyncSessionManager.isRunning.value = false;
      }
      await handle.clearNotification();
      handle.disposeIfReady();
    }
  }

  final syncFuture = executeAll();
  handle.future = syncFuture;

  if (!context.mounted) {
    final res = await syncFuture;
    handle.disposeIfReady();
    return res;
  }

  final preOutcome = handle.disposed ? null : outcomeNotifier.value;
  if (handle.abortedSilently ||
      (preOutcome != null && silentOnAuthError && preOutcome.authExpired)) {
    final res = await syncFuture;
    handle.disposeIfReady();
    return (silentOnAuthError && res.authExpired) || handle.abortedSilently
        ? null
        : res;
  }

  await _presentSyncModal(context, handle);

  final result = await syncFuture;
  handle.disposeIfReady();

  if (handle.abortedSilently ||
      handle.userCancelled ||
      result.cancelled ||
      (silentOnAuthError && result.authExpired)) {
    return null;
  }
  return result;
}

class _SpadaSyncModal extends StatefulWidget {
  const _SpadaSyncModal({
    required this.progressListenable,
    required this.outcomeListenable,
    required this.silentOnAuthError,
    required this.suppressAborted,
    this.triggerReason,
    required this.onRunInBackground,
    required this.onCancelSync,
    this.onLoginAction,
    this.onExitToApp,
  });

  final ValueNotifier<SpadaSyncProgress> progressListenable;
  final ValueNotifier<SpadaSyncOutcome?> outcomeListenable;
  final bool silentOnAuthError;
  final bool Function() suppressAborted;
  final String? triggerReason;
  final VoidCallback onRunInBackground;
  final VoidCallback onCancelSync;
  final VoidCallback? onLoginAction;
  final Future<void> Function()? onExitToApp;

  @override
  State<_SpadaSyncModal> createState() => _SpadaSyncModalState();
}

class _SpadaSyncModalState extends State<_SpadaSyncModal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinController;
  bool _autoClosed = false;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    if (widget.outcomeListenable.value == null) {
      _spinController.repeat();
    } else {
      _onOutcomeChanged();
    }
    widget.outcomeListenable.addListener(_onOutcomeChanged);
  }

  void _onOutcomeChanged() {
    final res = widget.outcomeListenable.value;
    if (res != null) {
      _spinController.stop();
      final shouldSilentClose = widget.suppressAborted() ||
          res.cancelled ||
          (res.authExpired && widget.silentOnAuthError);
      if (shouldSilentClose && !_autoClosed && mounted) {
        _autoClosed = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        });
      }
    }
  }

  @override
  void dispose() {
    widget.outcomeListenable.removeListener(_onOutcomeChanged);
    _spinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: ValueListenableBuilder<SpadaSyncOutcome?>(
          valueListenable: widget.outcomeListenable,
          builder: (context, outcome, _) {
            return ValueListenableBuilder<SpadaSyncProgress>(
              valueListenable: widget.progressListenable,
              builder: (context, progress, _) {
                final l10n = context.l10n;
                final isLoading = outcome == null;
                final isSuccess = outcome != null && outcome.ok;
                final isAuthExpired = outcome != null && outcome.authExpired;
                final pct = (progress.fraction * 100).round().clamp(0, 100);

                final semanticHeadline = isLoading
                    ? progress.message
                    : isSuccess
                        ? l10n.courseCountSubtitle(outcome.courseCount)
                        : isAuthExpired
                            ? l10n.spadaInactiveTitle
                            : l10n.syncFailedTitle;

                return Semantics(
                  liveRegion: true,
                  label: semanticHeadline,
                  child: SoftCard(
                    elevated: true,
                    backgroundColor: p.surfaceElevated,
                    radius: AppRadii.cardRound,
                    padding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Align(
                            alignment: Alignment.topRight,
                            child: MinimalDialogCloseButton(
                              onPressed: isLoading
                                  ? widget.onCancelSync
                                  : () => Navigator.of(context).pop(),
                            ),
                          ),
                          if (isLoading) ...[
                            _buildCenteredSyncIcon(p, !disableAnim),
                            const SizedBox(height: 14),
                            Text(
                              progress.message,
                              textAlign: TextAlign.center,
                              style: AppTextStyles.sectionHeading.copyWith(
                                fontSize: 17,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              progress.detail ??
                                  widget.triggerReason ??
                                  l10n.processingSpadaData,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.bodyMedium.copyWith(
                                color: p.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius:
                                        BorderRadius.circular(AppRadii.pill),
                                    child: LinearProgressIndicator(
                                      value: progress.fraction,
                                      minHeight: 8,
                                      backgroundColor: p.trackEmpty,
                                      color: p.accentBlueFg,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  '$pct%',
                                  style: AppTextStyles.cardTitle.copyWith(
                                    fontSize: 13.5,
                                    color: p.accentBlueFg,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            TextButton(
                              onPressed: widget.onRunInBackground,
                              child: Text(l10n.continueInBackground),
                            ),
                          ] else if (isSuccess) ...[
                            Container(
                              width: 80,
                              height: 80,
                              decoration: BoxDecoration(
                                color: p.successBg,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: AppSvgIcon(
                                AppIcons.checkCircle,
                                size: 50,
                                color: p.successFg,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              l10n.syncSuccessTitle,
                              textAlign: TextAlign.center,
                              style: AppTextStyles.sectionHeading.copyWith(
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: p.surfaceCard,
                                borderRadius:
                                    BorderRadius.circular(AppRadii.thumb),
                                border: p.cardBorder != Colors.transparent
                                    ? Border.all(color: p.cardBorder)
                                    : null,
                              ),
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  if (constraints.maxWidth < 230) {
                                    return Column(
                                      children: [
                                        _OutcomeStatBlock(
                                          label: l10n.statCoursesLabel,
                                          value: '${outcome.courseCount}',
                                        ),
                                        const SizedBox(height: 8),
                                        _OutcomeStatBlock(
                                          label: l10n.statNewMaterialsLabel,
                                          value: '${outcome.newMaterialCount}',
                                        ),
                                        const SizedBox(height: 8),
                                        _OutcomeStatBlock(
                                          label: l10n.statNewTasksLabel,
                                          value: '${outcome.newTaskCount}',
                                        ),
                                      ],
                                    );
                                  }
                                  return Row(
                                    children: [
                                      Expanded(
                                        child: _OutcomeStatBlock(
                                          label: l10n.statCoursesLabel,
                                          value: '${outcome.courseCount}',
                                        ),
                                      ),
                                      _OutcomeDivider(),
                                      Expanded(
                                        child: _OutcomeStatBlock(
                                          label: l10n.statNewMaterialsLabel,
                                          value: '${outcome.newMaterialCount}',
                                        ),
                                      ),
                                      _OutcomeDivider(),
                                      Expanded(
                                        child: _OutcomeStatBlock(
                                          label: l10n.statNewTasksLabel,
                                          value: '${outcome.newTaskCount}',
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 18),
                            SizedBox(
                              width: double.infinity,
                              child: PrimaryGradientButton(
                                label: l10n.proceed,
                                onPressed: () {
                                  if (widget.onExitToApp != null) {
                                    unawaited(widget.onExitToApp!());
                                  } else {
                                    Navigator.of(context).pop();
                                  }
                                },
                              ),
                            ),
                          ] else if (isAuthExpired) ...[
                            AppSvgIcon(
                              AppIcons.lock,
                              size: 40,
                              color: p.accentBlueFg,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              l10n.spadaInactiveTitle,
                              textAlign: TextAlign.center,
                              style: AppTextStyles.sectionHeading.copyWith(
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              l10n.pleaseLoginFirst,
                              textAlign: TextAlign.center,
                              style: AppTextStyles.bodyMedium.copyWith(
                                color: p.textSecondary,
                              ),
                            ),
                            if (widget.onLoginAction != null) ...[
                              const SizedBox(height: 20),
                              SizedBox(
                                width: double.infinity,
                                child: PrimaryGradientButton(
                                  label: l10n.loginAction,
                                  icon: AppIcons.navLoginFill,
                                  onPressed: widget.onLoginAction,
                                ),
                              ),
                            ],
                          ] else ...[
                            AppSvgIcon(
                              AppIcons.warning,
                              size: 40,
                              color: p.dangerFg,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              l10n.syncFailedTitle,
                              textAlign: TextAlign.center,
                              style: AppTextStyles.sectionHeading.copyWith(
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              outcome.errorMessage ?? l10n.failedConnectSpada,
                              textAlign: TextAlign.center,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.bodyMedium.copyWith(
                                color: p.textSecondary,
                              ),
                            ),
                            if (widget.onLoginAction != null) ...[
                              const SizedBox(height: 18),
                              SizedBox(
                                width: double.infinity,
                                child: PrimaryGradientButton(
                                  label: l10n.signInViaWebPortal,
                                  icon: AppIcons.navLoginFill,
                                  onPressed: widget.onLoginAction,
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildCenteredSyncIcon(AppPalette p, bool animateSpin) {
    final icon = AppSvgIcon(
      AppIcons.sync,
      size: 36,
      color: p.accentBlueFg,
    );
    if (!animateSpin) return icon;
    return AnimatedBuilder(
      animation: _spinController,
      builder: (context, child) => Transform.rotate(
        angle: _spinController.value * 2 * math.pi,
        child: child,
      ),
      child: icon,
    );
  }
}

class _OutcomeStatBlock extends StatelessWidget {
  const _OutcomeStatBlock({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: AppTextStyles.sectionHeading.copyWith(
            fontSize: 19,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.caption.copyWith(color: p.textSecondary),
        ),
      ],
    );
  }
}

class _OutcomeDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 30,
      color: context.palette.dividerSoft,
    );
  }
}
