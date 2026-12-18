import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/site_credentials.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/notification_log_repository.dart';
import 'package:webvault/data/repositories/session_log_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/moodle/account_session_cleaner.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';

class _TrackingSiteRepo extends SiteRepository {
  _TrackingSiteRepo(this.creds) : super(AppDatabase(), SecureVaultService());

  final List<SiteCredentials> creds;
  String? defaultUser = '124240083';
  bool cookiesCleared = false;
  bool sessionMetaCleared = false;
  Map<String, dynamic>? sessionMeta = <String, dynamic>{
    'username': '124240083',
    'displayName': 'SULTANNANG NANDITO SETIYAWAN',
    'wsToken': 'secret_token_83',
    'courseHtmlHashes': <String, String>{'c1': 'abc'},
    'profileDetails': <String, dynamic>{'email': 'a@upnyk.ac.id'},
  };

  @override
  Future<SavedCredentialsBook> readCredentialsBook(String siteId) async =>
      SavedCredentialsBook(
        items: List<SiteCredentials>.unmodifiable(creds),
        defaultUsername: defaultUser,
      );

  @override
  Future<void> clearCookies(String siteId) async {
    cookiesCleared = true;
  }

  @override
  Future<void> clearSessionMeta(String siteId) async {
    sessionMetaCleared = true;
    sessionMeta = null;
  }

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async =>
      sessionMeta;

  @override
  Future<void> saveSessionMeta(
    String siteId,
    Map<String, dynamic> meta,
  ) async {
    sessionMeta = Map<String, dynamic>.from(meta);
  }
}

class _TrackingTxn implements Transaction {
  final List<String> deletedTables = <String>[];

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    deletedTables.add(table);
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TrackingDb implements Database {
  final _TrackingTxn txn = _TrackingTxn();

  @override
  bool get isOpen => true;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) =>
      action(txn);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TrackingNotifLogRepo extends NotificationLogRepository {
  _TrackingNotifLogRepo() : super(AppDatabase());
  String? clearedSiteId;

  @override
  Future<int> clearForSite(String siteId) async {
    clearedSiteId = siteId;
    return 3;
  }
}

class _TrackingSessionLogRepo extends SessionLogRepository {
  _TrackingSessionLogRepo() : super(AppDatabase());
  String? clearedSiteId;

  @override
  Future<int> clear(String siteId) async {
    clearedSiteId = siteId;
    return 5;
  }
}

class _TrackingVault implements SecureVaultService {
  String? deletedWebViewSyncSite;
  String? invalidatedCacheSite;

  @override
  Future<void> deleteWebViewSyncAt(String siteId) async {
    deletedWebViewSyncSite = siteId;
  }

  @override
  void invalidateSiteCache(String siteId) {
    invalidatedCacheSite = siteId;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TrackingLocalNotif extends LocalNotificationService {
  bool cancelledAll = false;

  @override
  Future<void> cancelAllNotifications() async {
    cancelledAll = true;
  }
}

void main() {
  test(
    'AccountSessionCleaner menghapus total data akademik, notifikasi, cookie, dan metadata akun lama tanpa menghapus daftar kredensial',
    () async {
      final site = SpadaPreset.createProfile(id: 'spada-clean-test');
      final db = _TrackingDb();
      final appDb = AppDatabase(
        pathOverride: ':memory:',
        databaseOpener: (_) async => db,
      );
      final academic = AcademicRepository(appDb);
      final sites = _TrackingSiteRepo(const <SiteCredentials>[
        SiteCredentials(
          username: '124240083',
          password: 'pw1',
          displayName: 'SULTANNANG NANDITO SETIYAWAN',
          updatedAt: 1,
        ),
        SiteCredentials(
          username: '124240018',
          password: 'pw2',
          updatedAt: 2,
        ),
      ]);
      final notifLogs = _TrackingNotifLogRepo();
      final sessionLogs = _TrackingSessionLogRepo();
      final vault = _TrackingVault();
      final localNotifs = _TrackingLocalNotif();

      await AccountSessionCleaner.clearAccountData(
        site: site,
        sites: sites,
        academic: academic,
        notificationLogs: notifLogs,
        sessionLogs: sessionLogs,
        vault: vault,
        localNotifications: localNotifs,
        clearCookies: true,
        clearWebViewCookies: false,
        nextUsername: '124240018',
        nowMs: 123456,
      );

      // Seluruh tabel per-akun (termasuk pending_backup_alarms) dibersihkan; custom_sounds aman.
      expect(
        db.txn.deletedTables,
        containsAll(<String>[
          AppDatabase.tableAttendanceSessions,
          AppDatabase.tableAttendanceSchedules,
          AppDatabase.tableCourseItems,
          AppDatabase.tableSiteCourses,
          AppDatabase.tableNotificationInbox,
          AppDatabase.tablePendingBackupAlarms,
        ]),
      );
      expect(db.txn.deletedTables, isNot(contains(AppDatabase.tableCustomSounds)));
      expect(notifLogs.clearedSiteId, site.id);
      expect(sessionLogs.clearedSiteId, site.id);
      expect(localNotifs.cancelledAll, isTrue);
      expect(sites.cookiesCleared, isTrue);
      expect(sites.sessionMetaCleared, isTrue);
      expect(vault.deletedWebViewSyncSite, site.id);
      expect(vault.invalidatedCacheSite, site.id);

      // Metadata lama terhapus penuh dan hanya menyisakan target akun baru.
      expect(sites.sessionMeta?['username'], '124240018');
      expect(sites.sessionMeta?['displayName'], isNull);
      expect(sites.sessionMeta?['wsToken'], isNull);
      expect(sites.sessionMeta?['courseHtmlHashes'], isNull);
      expect(sites.sessionMeta?['profileDetails'], isNull);

      // Daftar kredensial tersimpan tetap 100% aman.
      final book = await sites.readCredentialsBook(site.id);
      expect(book.items.length, 2);
      expect(book.items[0].username, '124240083');
      expect(book.items[1].username, '124240018');
    },
  );

  test(
    'res/raw/keep.xml mempertahankan seluruh aset audio notifikasi & sertifikat TLS dari R8 resource shrinker',
    () {
      final keepFile = File('android/app/src/main/res/raw/keep.xml');
      expect(keepFile.existsSync(), isTrue);
      final content = keepFile.readAsStringSync();
      expect(content, contains('@raw/notif_default'));
      expect(content, contains('@raw/notif_urgent'));
      expect(content, contains('@raw/notif_message'));
      expect(content, contains('@raw/sectigo_dv_r36'));
    },
  );
}

