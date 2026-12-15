import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/synced_cookie.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/moodle/spada_avatar_helper.dart';

class _MemSiteRepo extends SiteRepository {
  _MemSiteRepo() : super(AppDatabase(), SecureVaultService());

  Map<String, dynamic>? meta;
  SyncedCookieSet? cookies = const SyncedCookieSet(
    syncedAt: 1000,
    domain: 'spada.upnyk.ac.id',
    cookies: [
      SyncedCookie(
        name: 'MoodleSession',
        value: 'sess-avatar-test',
        domain: 'spada.upnyk.ac.id',
      ),
    ],
  );

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async => meta;

  @override
  Future<void> saveSessionMeta(String siteId, Map<String, dynamic> m) async {
    meta = m;
  }

  @override
  Future<SyncedCookieSet?> readCookies(String siteId) async => cookies;
}

class _StubHttpAdapter implements HttpClientAdapter {
  _StubHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

// 1x1 PNG valid (minimal header + IHDR + IDAT + IEND).
final List<int> _valid1x1Png = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
  0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
  0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00,
  0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ...List<int>.filled(48, 0), // pastikan > 100 byte untuk check cache valid.
];

void main() {
  test('isCustomAvatarUrl & normalizeHighResAvatarUrl memfilter siluet default & upgrade f2->f1', () {
    expect(
      SpadaAvatarHelper.isCustomAvatarUrl(
        'https://spada.upnyk.ac.id/theme/image.php/boost/core/1700/u/f1',
      ),
      isFalse,
    );
    expect(
      SpadaAvatarHelper.isCustomAvatarUrl(
        'https://spada.upnyk.ac.id/pix/u/f2.png',
      ),
      isFalse,
    );
    expect(
      SpadaAvatarHelper.normalizeHighResAvatarUrl(
        'https://spada.upnyk.ac.id/pluginfile.php/1234/user/icon/boost/f2?rev=9',
        fallbackClassAttr: 'userpicture defaultuserpic',
      ),
      isNull,
    );
    expect(
      SpadaAvatarHelper.normalizeHighResAvatarUrl(
        'https://spada.upnyk.ac.id/pluginfile.php/1234/user/icon/boost/f2?rev=9',
      ),
      'https://spada.upnyk.ac.id/pluginfile.php/1234/user/icon/boost/f1?rev=9',
    );
  });

  test('extractAvatarUrlFromHtml menangkap .userpicture asli dan mengabaikan defaultuserpic', () {
    const customHtml = '''
      <div class="usermenu">
        <img src="https://spada.upnyk.ac.id/pluginfile.php/45/user/icon/boost/f2?rev=3" class="userpicture" width="35" height="35" />
      </div>
    ''';
    expect(
      SpadaAvatarHelper.extractAvatarUrlFromHtml(
        customHtml,
        baseUrl: 'https://spada.upnyk.ac.id',
      ),
      'https://spada.upnyk.ac.id/pluginfile.php/45/user/icon/boost/f1?rev=3',
    );

    const defaultHtml = '''
      <div class="usermenu">
        <img src="https://spada.upnyk.ac.id/theme/image.php/boost/core/1700/u/f2" class="userpicture defaultuserpic" width="35" />
      </div>
    ''';
    expect(
      SpadaAvatarHelper.extractAvatarUrlFromHtml(
        defaultHtml,
        baseUrl: 'https://spada.upnyk.ac.id',
      ),
      isNull,
    );
  });

  test('syncAvatarToLocalCache menyimpan foto sekali, memanfaatkan cache, dan menghapus saat logout', () async {
    final tempDir = await Directory.systemTemp.createTemp('spada_avatar_test_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final site = SpadaPreset.createProfile(id: 'spada-av-1');
    final repo = _MemSiteRepo();
    repo.meta = <String, dynamic>{'wsToken': 'wstok_123'};

    var requests = 0;
    final sentUrls = <String>[];
    final dio = Dio()
      ..httpClientAdapter = _StubHttpAdapter((req) async {
        requests++;
        sentUrls.add(req.uri.toString());
        return ResponseBody.fromBytes(
          _valid1x1Png,
          200,
          headers: <String, List<String>>{
            'content-type': <String>['image/png'],
          },
        );
      });

    final cached1 = await SpadaAvatarHelper.syncAvatarToLocalCache(
      site: site,
      sites: repo,
      avatarUrl:
          'https://spada.upnyk.ac.id/pluginfile.php/88/user/icon/boost/f2?rev=12',
      dio: dio,
      cacheDirOverride: tempDir.path,
    );

    expect(cached1, isNotNull);
    expect(File(cached1!).existsSync(), isTrue);
    expect(requests, 1);
    expect(
      sentUrls.first,
      contains('/webservice/pluginfile.php/88/user/icon/boost/f1'),
    );
    expect(repo.meta?['avatarPath'], cached1);

    // Panggilan kedua untuk URL yang sama tidak melakukan request jaringan.
    final cached2 = await SpadaAvatarHelper.syncAvatarToLocalCache(
      site: site,
      sites: repo,
      avatarUrl:
          'https://spada.upnyk.ac.id/pluginfile.php/88/user/icon/boost/f2?rev=12',
      dio: dio,
      cacheDirOverride: tempDir.path,
    );
    expect(cached2, cached1);
    expect(requests, 1);

    // Logout membersihkan file cache avatar.
    await SpadaAvatarHelper.clearCachedAvatar(
      repo,
      site,
      existingPathHint: cached1,
    );
    expect(File(cached1).existsSync(), isFalse);
  });

  test('syncAvatarToLocalCache menolak respons HTML redirect login', () async {
    final tempDir = await Directory.systemTemp.createTemp('spada_avatar_html_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final site = SpadaPreset.createProfile(id: 'spada-av-2');
    final repo = _MemSiteRepo();
    final dio = Dio()
      ..httpClientAdapter = _StubHttpAdapter((req) async {
        return ResponseBody.fromBytes(
          utf8.encode('<html><body>Login</body></html>'),
          200,
          headers: <String, List<String>>{
            'content-type': <String>['text/html; charset=utf-8'],
          },
        );
      });

    final res = await SpadaAvatarHelper.syncAvatarToLocalCache(
      site: site,
      sites: repo,
      avatarUrl:
          'https://spada.upnyk.ac.id/pluginfile.php/88/user/icon/boost/f1',
      dio: dio,
      cacheDirOverride: tempDir.path,
    );
    expect(res, isNull);
  });
}

