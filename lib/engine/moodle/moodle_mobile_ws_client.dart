import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/security/log_sanitizer.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/site_credentials.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/session_log_repository.dart';
import '../../data/repositories/site_repository.dart';
import 'spada_avatar_helper.dart';

/// Hasil satu pemanggilan endpoint `/webservice/rest/server.php` Moodle.
class MoodleWsResult {
  const MoodleWsResult({
    this.ok = false,
    this.rawJson,
    this.errorCode,
    this.errorMessage,
    this.httpRequests = 0,
    this.rxBytes = 0,
    this.txBytes = 0,
  });

  final bool ok;
  final String? rawJson;
  final String? errorCode;
  final String? errorMessage;
  final int httpRequests;
  final int rxBytes;
  final int txBytes;

  bool get tokenInvalid =>
      errorCode == 'invalidtoken' || errorCode == 'expiredtoken';

  bool get accessDenied =>
      errorCode == 'accessexception' ||
      errorCode == 'webservicenotavailable' ||
      errorCode == 'nopermissions';

  bool get wsDisabled =>
      errorCode == 'enablewsdescription' || errorCode == 'servicenotavailable';

  bool get isCancelled => errorCode == 'cancelled';

  bool get isNetworkError => errorCode == 'network';
}

/// Klien Moodle Mobile Web Service (`wstoken` via `/login/token.php` +
/// `/webservice/rest/server.php`) dengan penyimpanan token terenkripsi
/// di `sessionMeta`, auto-refresh saat `invalidtoken`, dan fallback aman bila
/// layanan web tidak tersedia atau user memakai SSO tanpa password tersimpan.
class MoodleMobileWsClient {
  MoodleMobileWsClient({
    required SiteRepository sites,
    SessionLogRepository? sessionLogs,
    Dio? dio,
    int Function()? clock,
    String serviceName = defaultServiceName,
  })  : _sites = sites,
        _logs = sessionLogs,
        _dio = dio ?? TlsTrustHelper.createConfiguredDio(),
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _serviceName = serviceName;

  static const String defaultServiceName = 'moodle_mobile_app';
  static const int _tokenFailCooldownMs = 5 * 60 * 1000;
  static const int _wsDisabledCooldownMs = 24 * 3600 * 1000;

  final SiteRepository _sites;
  final SessionLogRepository? _logs;
  final Dio _dio;
  final int Function() _clock;
  final String _serviceName;

  /// Mengambil `wsToken` tersimpan atau menukarkan kredensial situs ke
  /// `/login/token.php?service=moodle_mobile_app`. Sekalian memastikan `userid`
  /// terisi di `sessionMeta` lewat `core_webservice_get_site_info`.
  Future<
      ({
        String? token,
        String? userid,
        bool wsUnavailable,
        int httpRequests,
        int rxBytes,
        int txBytes,
      })> ensureToken(
    SiteProfile site, {
    bool forceRefresh = false,
    int? nowMs,
  }) async {
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return (
        token: null,
        userid: null,
        wsUnavailable: false,
        httpRequests: 0,
        rxBytes: 0,
        txBytes: 0,
      );
    }
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final now = nowMs ?? _clock();

    var meta = await _safeReadMeta(site.id);
    final activeSessionUser = meta['username']?.toString().trim() ?? '';

    SiteCredentials? creds;
    try {
      if (site.authStatus == AuthStatus.active && activeSessionUser.isNotEmpty) {
        final book = await _sites.readCredentialsBook(site.id);
        for (final item in book.items) {
          if (item.username.trim() == activeSessionUser) {
            creds = item;
            break;
          }
        }
      }
    } catch (_) {}
    if (creds == null) {
      try {
        creds = await _sites.readCredentials(site.id);
      } catch (_) {
        creds = null;
      }
    }

    final cachedToken = meta['wsToken']?.toString();
    final cachedCredsAt = (meta['wsTokenCredsUpdatedAt'] as num?)?.toInt();
    final cachedTokenUser = meta['wsTokenUsername']?.toString().trim();
    var userid = meta['userid']?.toString();

    final credsChanged = creds != null &&
        ((cachedCredsAt != null && cachedCredsAt != creds.updatedAt) ||
            (cachedTokenUser != null &&
                cachedTokenUser.isNotEmpty &&
                cachedTokenUser != creds.username.trim()));

    var reqs = 0;
    var rx = 0;
    var tx = 0;

    if (!forceRefresh &&
        !credsChanged &&
        cachedToken != null &&
        cachedToken.isNotEmpty) {
      if (userid == null || userid.isEmpty) {
        final info = await _fetchSiteInfo(
          site: site,
          baseOrigin: baseOrigin,
          token: cachedToken,
        );
        reqs += info.httpRequests;
        rx += info.rxBytes;
        tx += info.txBytes;
        if (info.tokenInvalid) {
          meta = <String, dynamic>{...meta}..remove('wsToken');
          await _safeSaveMeta(site.id, meta);
        } else {
          if (info.userid != null && info.userid!.isNotEmpty) {
            userid = info.userid;
          }
          if (info.userid != null ||
              info.username != null ||
              info.fullname != null ||
              info.avatarUrl != null) {
            meta = <String, dynamic>{
              ...meta,
              if (userid != null) 'userid': userid,
              if (info.username != null && info.username!.isNotEmpty)
                'username': info.username,
              if (info.fullname != null && info.fullname!.isNotEmpty)
                'displayName': info.fullname,
              if (info.avatarUrl != null && info.avatarUrl!.isNotEmpty)
                'avatarUrl': info.avatarUrl,
              'avatarChecked': true,
              'updatedAt': now,
            };
            await _safeSaveMeta(site.id, meta);
            if (info.username != null &&
                info.username!.isNotEmpty &&
                info.fullname != null &&
                info.fullname!.isNotEmpty) {
              await _sites.attachDisplayNameToCredential(
                site.id,
                info.username!,
                info.fullname!,
              );
            }
          }
          return (
            token: cachedToken,
            userid: userid,
            wsUnavailable: false,
            httpRequests: reqs,
            rxBytes: rx,
            txBytes: tx,
          );
        }
      } else {
        return (
          token: cachedToken,
          userid: userid,
          wsUnavailable: false,
          httpRequests: reqs,
          rxBytes: rx,
          txBytes: tx,
        );
      }
    }

    if (creds == null ||
        creds.username.trim().isEmpty ||
        creds.password.isEmpty) {
      return (
        token: null,
        userid: userid,
        wsUnavailable: false,
        httpRequests: reqs,
        rxBytes: rx,
        txBytes: tx,
      );
    }

    final wsDisabledUntil = (meta['wsDisabledUntil'] as num?)?.toInt() ?? 0;
    if (wsDisabledUntil > now) {
      return (
        token: null,
        userid: userid,
        wsUnavailable: true,
        httpRequests: reqs,
        rxBytes: rx,
        txBytes: tx,
      );
    }

    final lastFailAt = (meta['wsTokenLastFailAt'] as num?)?.toInt() ?? 0;
    final failCredsAt = (meta['wsTokenFailCredsUpdatedAt'] as num?)?.toInt();
    if (!forceRefresh &&
        failCredsAt == creds.updatedAt &&
        (now - lastFailAt) < _tokenFailCooldownMs) {
      return (
        token: null,
        userid: userid,
        wsUnavailable: false,
        httpRequests: reqs,
        rxBytes: rx,
        txBytes: tx,
      );
    }

    final tokenUri = Uri.parse('$baseOrigin/login/token.php');
    final formBody = <String>[
      'username=${Uri.encodeQueryComponent(creds.username.trim())}',
      'password=${Uri.encodeQueryComponent(creds.password)}',
      'service=${Uri.encodeQueryComponent(_serviceName)}',
    ].join('&');
    final formBytes = utf8.encode(formBody).length;
    tx += 340 + tokenUri.toString().length + formBytes;

    try {
      final response = await _dio.postUri<String>(
        tokenUri,
        data: formBody,
        options: Options(
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 500,
          headers: <String, Object>{
            'User-Agent': UserAgentHelper.ensureValid(site.userAgent),
            'Content-Type': 'application/x-www-form-urlencoded',
            'Accept': 'application/json,text/plain,*/*',
          },
        ),
      );
      reqs++;
      final raw = response.data ?? '';
      rx += 340 + utf8.encode(raw).length;

      final code = response.statusCode ?? 0;
      if (code == 404 || code == 405) {
        await _safeSaveMeta(site.id, <String, dynamic>{
          ...meta,
          'wsDisabledUntil': now + _wsDisabledCooldownMs,
          'updatedAt': now,
        }..remove('wsToken'));
        return (
          token: null,
          userid: userid,
          wsUnavailable: true,
          httpRequests: reqs,
          rxBytes: rx,
          txBytes: tx,
        );
      }

      if (code < 200 || code >= 300 || raw.trim().isEmpty) {
        await _recordTokenFailure(site.id, meta, creds.updatedAt, now);
        return (
          token: null,
          userid: userid,
          wsUnavailable: false,
          httpRequests: reqs,
          rxBytes: rx,
          txBytes: tx,
        );
      }

      Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        decoded = null;
      }

      if (decoded is! Map) {
        await _recordTokenFailure(site.id, meta, creds.updatedAt, now);
        return (
          token: null,
          userid: userid,
          wsUnavailable: false,
          httpRequests: reqs,
          rxBytes: rx,
          txBytes: tx,
        );
      }

      final map = decoded.cast<Object?, Object?>();
      final token = map['token']?.toString();
      if (token != null && token.isNotEmpty) {
        final prevUser = meta['username']?.toString().trim();
        final switchedAccount = credsChanged ||
            (prevUser != null &&
                prevUser.isNotEmpty &&
                prevUser != creds.username.trim());
        final nextMeta = <String, dynamic>{
          ...meta,
          'wsToken': token,
          'wsTokenUsername': creds.username.trim(),
          'wsTokenUpdatedAt': now,
          'wsTokenCredsUpdatedAt': creds.updatedAt,
          'updatedAt': now,
        }
          ..remove('wsTokenLastFailAt')
          ..remove('wsTokenFailCredsUpdatedAt')
          ..remove('wsDisabledUntil');
        if (switchedAccount) {
          userid = null;
          nextMeta
            ..remove('userid')
            ..remove('displayName')
            ..remove('avatarUrl')
            ..remove('avatarPath')
            ..remove('avatarChecked')
            ..remove('profileDetails');
        }

        String? freshFullname;
        String? freshUsername;
        if (userid == null || userid.isEmpty || switchedAccount) {
          final info = await _fetchSiteInfo(
            site: site,
            baseOrigin: baseOrigin,
            token: token,
          );
          reqs += info.httpRequests;
          rx += info.rxBytes;
          tx += info.txBytes;
          if (info.userid != null && info.userid!.isNotEmpty) {
            userid = info.userid;
            nextMeta['userid'] = userid;
          }
          if (info.username != null && info.username!.isNotEmpty) {
            freshUsername = info.username!.trim();
            nextMeta['username'] = freshUsername;
          } else {
            nextMeta['username'] = creds.username.trim();
          }
          if (info.fullname != null && info.fullname!.isNotEmpty) {
            freshFullname = info.fullname!.trim();
            nextMeta['displayName'] = freshFullname;
          }
          if (info.avatarUrl != null && info.avatarUrl!.isNotEmpty) {
            nextMeta['avatarUrl'] = info.avatarUrl;
          }
          nextMeta['avatarChecked'] = true;
        }
        await _safeSaveMeta(site.id, nextMeta);
        if (freshFullname != null && freshFullname.isNotEmpty) {
          try {
            await _sites.attachDisplayNameToCredential(
              site.id,
              freshUsername ?? creds.username.trim(),
              freshFullname,
            );
          } catch (_) {}
        }
        try {
          await _logs?.add(
            siteId: site.id,
            type: forceRefresh
                ? SessionEventType.reauthSuccess
                : SessionEventType.keepAliveOk,
            httpStatus: code,
            message: 'Moodle Mobile wstoken aktif untuk sinkronisasi latar.',
          );
        } catch (_) {}

        return (
          token: token,
          userid: userid,
          wsUnavailable: false,
          httpRequests: reqs,
          rxBytes: rx,
          txBytes: tx,
        );
      }

      final errorCode = map['errorcode']?.toString() ?? '';
      final errorText = map['error']?.toString() ?? errorCode;
      if (errorCode == 'enablewsdescription' ||
          errorCode == 'servicenotavailable') {
        await _safeSaveMeta(site.id, <String, dynamic>{
          ...meta,
          'wsDisabledUntil': now + _wsDisabledCooldownMs,
          'updatedAt': now,
        }..remove('wsToken'));
        return (
          token: null,
          userid: userid,
          wsUnavailable: true,
          httpRequests: reqs,
          rxBytes: rx,
          txBytes: tx,
        );
      }

      await _recordTokenFailure(site.id, meta, creds.updatedAt, now);
      try {
        await _logs?.add(
          siteId: site.id,
          type: SessionEventType.reauthFail,
          httpStatus: code,
          message: LogSanitizer.sanitize(
            'Gagal memperoleh Moodle wstoken ($errorCode): $errorText',
          ),
        );
      } catch (_) {}

      return (
        token: null,
        userid: userid,
        wsUnavailable: false,
        httpRequests: reqs,
        rxBytes: rx,
        txBytes: tx,
      );
    } on DioException catch (e) {
      await _recordTokenFailure(site.id, meta, creds.updatedAt, now);
      try {
        await _logs?.add(
          siteId: site.id,
          type: SessionEventType.reauthFail,
          message: LogSanitizer.sanitizeError(e.message ?? e.type.name),
        );
      } catch (_) {}
      return (
        token: null,
        userid: userid,
        wsUnavailable: false,
        httpRequests: reqs,
        rxBytes: rx,
        txBytes: tx,
      );
    }
  }

  /// Memanggil satu fungsi `/webservice/rest/server.php` memakai `wstoken`.
  Future<MoodleWsResult> callRest(
    SiteProfile site, {
    required String wsfunction,
    Map<String, Object?> params = const <String, Object?>{},
    int? nowMs,
    bool allowTokenRefresh = true,
    CancelToken? cancelToken,
  }) async {
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) {
      return const MoodleWsResult(errorMessage: 'URL situs tidak valid.');
    }
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final now = nowMs ?? _clock();

    final tok = await ensureToken(site, nowMs: now);
    var totalReqs = tok.httpRequests;
    var totalRx = tok.rxBytes;
    var totalTx = tok.txBytes;

    final token = tok.token;
    if (token == null || token.isEmpty) {
      return MoodleWsResult(
        errorCode: tok.wsUnavailable ? 'servicenotavailable' : 'missingtoken',
        errorMessage: tok.wsUnavailable
            ? 'Web service mobile dinonaktifkan server.'
            : 'Token Moodle Mobile belum tersedia.',
        httpRequests: totalReqs,
        rxBytes: totalRx,
        txBytes: totalTx,
      );
    }

    final postRes = await _postRestCall(
      site: site,
      baseOrigin: baseOrigin,
      token: token,
      wsfunction: wsfunction,
      params: params,
      cancelToken: cancelToken,
    );
    totalReqs += postRes.httpRequests;
    totalRx += postRes.rxBytes;
    totalTx += postRes.txBytes;

    if (postRes.tokenInvalid && allowTokenRefresh) {
      final meta = await _safeReadMeta(site.id);
      if (meta.containsKey('wsToken')) {
        await _safeSaveMeta(site.id, <String, dynamic>{...meta}..remove('wsToken'));
      }
      final refreshed = await ensureToken(
        site,
        forceRefresh: true,
        nowMs: now,
      );
      totalReqs += refreshed.httpRequests;
      totalRx += refreshed.rxBytes;
      totalTx += refreshed.txBytes;

      if (refreshed.token != null && refreshed.token!.isNotEmpty) {
        final retry = await _postRestCall(
          site: site,
          baseOrigin: baseOrigin,
          token: refreshed.token!,
          wsfunction: wsfunction,
          params: params,
          cancelToken: cancelToken,
        );
        return MoodleWsResult(
          ok: retry.ok,
          rawJson: retry.rawJson,
          errorCode: retry.errorCode,
          errorMessage: retry.errorMessage,
          httpRequests: totalReqs + retry.httpRequests,
          rxBytes: totalRx + retry.rxBytes,
          txBytes: totalTx + retry.txBytes,
        );
      }
    }

    return MoodleWsResult(
      ok: postRes.ok,
      rawJson: postRes.rawJson,
      errorCode: postRes.errorCode,
      errorMessage: postRes.errorMessage,
      httpRequests: totalReqs,
      rxBytes: totalRx,
      txBytes: totalTx,
    );
  }

  Future<MoodleWsResult> _postRestCall({
    required SiteProfile site,
    required String baseOrigin,
    required String token,
    required String wsfunction,
    required Map<String, Object?> params,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(
      '$baseOrigin/webservice/rest/server.php?wsfunction=${Uri.encodeQueryComponent(wsfunction)}',
    );
    final pairs = <String>[
      'wstoken=${Uri.encodeQueryComponent(token)}',
      'wsfunction=${Uri.encodeQueryComponent(wsfunction)}',
      'moodlewsrestformat=json',
    ];
    _appendFlattenedParams(params, null, pairs);
    final body = pairs.join('&');
    final txBytes = 340 + uri.toString().length + utf8.encode(body).length;

    try {
      final response = await _dio.postUri<String>(
        uri,
        data: body,
        cancelToken: cancelToken,
        options: Options(
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 500,
          headers: <String, Object>{
            'User-Agent': UserAgentHelper.ensureValid(site.userAgent),
            'Content-Type': 'application/x-www-form-urlencoded',
            'Accept': 'application/json,text/plain,*/*',
          },
        ),
      );
      final raw = response.data ?? '';
      final rxBytes = 340 + utf8.encode(raw).length;
      final code = response.statusCode ?? 0;
      if (code < 200 || code >= 300) {
        return MoodleWsResult(
          errorCode: 'http_$code',
          errorMessage: 'HTTP $code',
          httpRequests: 1,
          rxBytes: rxBytes,
          txBytes: txBytes,
        );
      }
      final trimmed = raw.trim();
      if (trimmed.isEmpty || trimmed.startsWith('<')) {
        return MoodleWsResult(
          errorCode: 'invalidresponse',
          errorMessage: 'Respons REST bukan JSON valid.',
          httpRequests: 1,
          rxBytes: rxBytes,
          txBytes: txBytes,
        );
      }

      Object? decoded;
      try {
        decoded = jsonDecode(trimmed);
      } on FormatException {
        return MoodleWsResult(
          errorCode: 'invalidjson',
          errorMessage: 'Gagal mengurai JSON REST.',
          httpRequests: 1,
          rxBytes: rxBytes,
          txBytes: txBytes,
        );
      }

      if (decoded is Map &&
          (decoded['exception'] != null || decoded['errorcode'] != null)) {
        final errCode = decoded['errorcode']?.toString() ?? 'exception';
        final errMsg = decoded['message']?.toString() ??
            decoded['exception']?.toString() ??
            errCode;
        return MoodleWsResult(
          rawJson: trimmed,
          errorCode: errCode,
          errorMessage: LogSanitizer.sanitize(errMsg),
          httpRequests: 1,
          rxBytes: rxBytes,
          txBytes: txBytes,
        );
      }

      return MoodleWsResult(
        ok: true,
        rawJson: trimmed,
        httpRequests: 1,
        rxBytes: rxBytes,
        txBytes: txBytes,
      );
    } on DioException catch (e) {
      return MoodleWsResult(
        errorCode: e.type == DioExceptionType.cancel ? 'cancelled' : 'network',
        errorMessage: LogSanitizer.sanitizeError(e.message ?? e.type.name),
        httpRequests: 1,
        rxBytes: 0,
        txBytes: txBytes,
      );
    }
  }

  /// Memperbarui metadata profil (`displayName`, `avatarUrl`) satu kali untuk
  /// token tersimpan jika `avatarChecked` belum ditandai.
  Future<void> refreshProfileMetaIfNeeded(
    SiteProfile site, {
    int? nowMs,
  }) async {
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) return;
    final meta = await _safeReadMeta(site.id);
    if (meta['avatarChecked'] == true &&
        (meta['displayName']?.toString().trim().isNotEmpty ?? false)) {
      return;
    }
    final token = meta['wsToken']?.toString();
    if (token == null || token.isEmpty) return;

    final info = await _fetchSiteInfo(
      site: site,
      baseOrigin: '${baseUri.scheme}://${baseUri.authority}',
      token: token,
    );
    if (info.tokenInvalid) return;
    await _safeSaveMeta(site.id, <String, dynamic>{
      ...meta,
      if (info.userid != null && info.userid!.isNotEmpty) 'userid': info.userid,
      if (info.username != null && info.username!.isNotEmpty)
        'username': info.username,
      if (info.fullname != null && info.fullname!.isNotEmpty)
        'displayName': info.fullname,
      if (info.avatarUrl != null && info.avatarUrl!.isNotEmpty)
        'avatarUrl': info.avatarUrl,
      'avatarChecked': true,
      'updatedAt': nowMs ?? _clock(),
    });
    final metaUser = info.username ?? meta['username']?.toString();
    if (metaUser != null &&
        metaUser.isNotEmpty &&
        info.fullname != null &&
        info.fullname!.isNotEmpty) {
      await _sites.attachDisplayNameToCredential(
        site.id,
        metaUser,
        info.fullname!,
      );
    }
  }

  Future<
      ({
        String? userid,
        String? username,
        String? fullname,
        String? avatarUrl,
        bool tokenInvalid,
        int httpRequests,
        int rxBytes,
        int txBytes,
      })> _fetchSiteInfo({
    required SiteProfile site,
    required String baseOrigin,
    required String token,
  }) async {
    final res = await _postRestCall(
      site: site,
      baseOrigin: baseOrigin,
      token: token,
      wsfunction: 'core_webservice_get_site_info',
      params: const <String, Object?>{},
    );
    if (!res.ok || res.rawJson == null) {
      return (
        userid: null,
        username: null,
        fullname: null,
        avatarUrl: null,
        tokenInvalid: res.tokenInvalid,
        httpRequests: res.httpRequests,
        rxBytes: res.rxBytes,
        txBytes: res.txBytes,
      );
    }
    try {
      final decoded = jsonDecode(res.rawJson!);
      if (decoded is Map && decoded['userid'] != null) {
        return (
          userid: decoded['userid'].toString(),
          username: decoded['username']?.toString(),
          fullname: decoded['fullname']?.toString(),
          avatarUrl: SpadaAvatarHelper.normalizeHighResAvatarUrl(
            decoded['userpictureurl']?.toString(),
            baseUrl: site.baseUrl,
          ),
          tokenInvalid: false,
          httpRequests: res.httpRequests,
          rxBytes: res.rxBytes,
          txBytes: res.txBytes,
        );
      }
    } on FormatException {}
    return (
      userid: null,
      username: null,
      fullname: null,
      avatarUrl: null,
      tokenInvalid: false,
      httpRequests: res.httpRequests,
      rxBytes: res.rxBytes,
      txBytes: res.txBytes,
    );
  }

  static void _appendFlattenedParams(
    Object? value,
    String? prefix,
    List<String> out,
  ) {
    if (value == null) return;
    if (value is Map) {
      for (final entry in value.entries) {
        final key = entry.key.toString();
        final nextPrefix = prefix == null ? key : '$prefix[$key]';
        _appendFlattenedParams(entry.value, nextPrefix, out);
      }
      return;
    }
    if (value is List) {
      for (var i = 0; i < value.length; i++) {
        final nextPrefix = prefix == null ? '$i' : '$prefix[$i]';
        _appendFlattenedParams(value[i], nextPrefix, out);
      }
      return;
    }
    if (prefix == null) return;
    final serialized = value is bool ? (value ? '1' : '0') : value.toString();
    out.add(
      '${Uri.encodeQueryComponent(prefix)}=${Uri.encodeQueryComponent(serialized)}',
    );
  }

  Future<Map<String, dynamic>> _safeReadMeta(String siteId) async {
    try {
      return await _sites.readSessionMeta(siteId) ?? <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _safeSaveMeta(String siteId, Map<String, dynamic> meta) async {
    try {
      await _sites.saveSessionMeta(siteId, meta);
    } catch (_) {}
  }

  /// Menandai Mobile Web Service tidak tersedia untuk sementara (mis. saat
  /// server mengembalikan `accessexception`) agar sinkronisasi berikutnya
  /// langsung memakai jalur AJAX tanpa membuang permintaan `/login/token.php`.
  Future<void> markWsUnavailable(String siteId, {int? nowMs}) async {
    final now = nowMs ?? _clock();
    final meta = await _safeReadMeta(siteId);
    await _safeSaveMeta(siteId, <String, dynamic>{
      ...meta,
      'wsDisabledUntil': now + _wsDisabledCooldownMs,
      'updatedAt': now,
    }..remove('wsToken'));
  }

  Future<void> _recordTokenFailure(
    String siteId,
    Map<String, dynamic> meta,
    int credsUpdatedAt,
    int now,
  ) async {
    await _safeSaveMeta(siteId, <String, dynamic>{
      ...meta,
      'wsTokenLastFailAt': now,
      'wsTokenFailCredsUpdatedAt': credsUpdatedAt,
      'updatedAt': now,
    }..remove('wsToken'));
  }
}
