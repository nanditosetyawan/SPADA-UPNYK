import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/security/secure_vault_service.dart';
import '../../core/telemetry/scheduler_channel.dart';
import '../../core/utils/widget_bridge_channel.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/academic_repository.dart';
import '../../data/repositories/notification_inbox_repository.dart';
import '../../data/repositories/notification_log_repository.dart';
import '../../data/repositories/session_log_repository.dart';
import '../../data/repositories/site_repository.dart';
import '../notifications/local_notification_service.dart';
import 'spada_avatar_helper.dart';
import 'spada_course_image_helper.dart';

/// Pembersih terpusat untuk seluruh data sesi & akademik milik satu akun SPADA
/// saat pengguna logout atau berganti akun.
///
/// Menjamin nol kebocoran data lintas NIM (matkul, tugas, presensi, jadwal alarm,
/// notifikasi terlihat, log sesi, avatar, cookie, dan `wsToken`), sambil tetap
/// menjaga daftar kredensial tersimpan (`SavedCredentialsBook`), audio kustom,
/// dan preferensi aplikasi.
class AccountSessionCleaner {
  AccountSessionCleaner._();

  static Future<void> clearAccountData({
    required SiteProfile site,
    required SiteRepository sites,
    AcademicRepository? academic,
    NotificationLogRepository? notificationLogs,
    NotificationInboxRepository? notificationInbox,
    SessionLogRepository? sessionLogs,
    SecureVaultService? vault,
    LocalNotificationService? localNotifications,
    bool clearCookies = true,
    bool clearWebViewCookies = true,
    bool markManualLogout = false,
    String? nextUsername,
    String? existingAvatarPathHint,
    int? nowMs,
  }) async {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;

    // 1. Hapus cache avatar & gambar banner matkul lokal akun lama.
    try {
      await SpadaAvatarHelper.clearCachedAvatar(
        sites,
        site,
        existingPathHint: existingAvatarPathHint,
      );
    } catch (_) {}
    try {
      await SpadaCourseImageHelper.clearCachedCourseImages(site.id);
    } catch (_) {}

    // 2. Hapus seluruh data akademik SQLite (matkul, tugas, materi, presensi).
    if (academic != null) {
      try {
        await academic.clearAllAcademicDataForSite(site.id);
      } catch (_) {}
    }

    // 3. Hapus riwayat deduplikasi notifikasi & log sesi akun lama.
    if (notificationLogs != null) {
      try {
        await notificationLogs.clearForSite(site.id);
      } catch (_) {}
    }
    if (notificationInbox != null) {
      try {
        await notificationInbox.clearForSite(site.id);
      } catch (_) {}
    }
    if (sessionLogs != null) {
      try {
        await sessionLogs.clear(site.id);
      } catch (_) {}
    }

    // 4. Batalkan seluruh alarm/notifikasi terjadwal akun lama di OS.
    try {
      final notif = localNotifications ?? LocalNotificationService.instance;
      await notif.cancelManualActionRequired(site.id);
      await notif.cancelAllNotifications();
    } catch (_) {}

    // 5. Hapus cookie brankas & WebView bila diminta.
    if (clearCookies) {
      try {
        await sites.clearCookies(site.id);
      } catch (_) {}
      try {
        await vault?.deleteWebViewSyncAt(site.id);
      } catch (_) {}
    }
    if (clearWebViewCookies) {
      try {
        final cm = CookieManager.instance();
        final baseUri = Uri.parse(site.baseUrl);
        final webUri = WebUri(site.baseUrl);
        final list = await cm.getCookies(url: webUri);
        for (final c in list) {
          await cm.deleteCookie(
            url: webUri,
            name: c.name,
            path: c.path ?? '/',
            domain: c.domain,
          );
        }
        await cm.deleteCookies(url: webUri);
        if (baseUri.host.isNotEmpty) {
          await cm.deleteCookies(url: webUri, domain: baseUri.host);
          await cm.deleteCookies(url: webUri, domain: '.${baseUri.host}');
        }
      } catch (_) {}
    }

    // 6. Reset penuh sessionMeta (hapus displayName, userid, sesskey, wsToken,
    // profileDetails, courseHtmlHashes, courseWsHashes, lastFullScanAt).
    try {
      await sites.clearSessionMeta(site.id);
    } catch (_) {}

    final cleanNextUser = nextUsername?.trim();
    if (markManualLogout) {
      try {
        await sites.saveSessionMeta(site.id, <String, dynamic>{
          'manualLogout': true,
          'updatedAt': ts,
        });
      } catch (_) {}
    } else if (cleanNextUser != null && cleanNextUser.isNotEmpty) {
      try {
        await sites.saveSessionMeta(site.id, <String, dynamic>{
          'username': cleanNextUser,
          'manualLogout': false,
          'updatedAt': ts,
        });
      } catch (_) {}
    }

    // 7. Reset stempel cooldown scheduler native agar jadwal akun baru mulai bersih.
    if (clearCookies) {
      unawaited(SchedulerChannel().recordNetworkSync(timeMs: 0));
    }

    // 8. Bersihkan cache memori brankas agar pembacaan berikutnya 100% segar.
    try {
      vault?.invalidateSiteCache(site.id);
    } catch (_) {}

    // 9. Bersihkan snapshot Android Homescreen Widget secara sinkron agar
    // tidak ada data mahasiswa lama tersisa bila aplikasi segera ditutup paksa.
    if (academic != null) {
      try {
        if (academic.hasOpenDatabase == true) {
          await WidgetBridgeChannel.instance
              .clearSnapshot(
                readSecurityConfig: vault?.readSecurityConfig,
                databaseDirectory: academic.openDatabaseDirectory,
                nowMs: ts,
              )
              .timeout(const Duration(seconds: 2));
        }
      } catch (_) {}
    }
  }
}

