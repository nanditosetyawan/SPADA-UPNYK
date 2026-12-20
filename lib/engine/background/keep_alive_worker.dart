import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/synced_cookie.dart';
import '../../data/repositories/session_log_repository.dart';
import '../../data/repositories/site_repository.dart';
import '../moodle/spada_avatar_helper.dart';

enum KeepAliveStatus { ok, expired, networkError }

class KeepAliveOutcome {
  const KeepAliveOutcome({
    required this.status,
    this.httpStatus,
    this.message = '',
    this.rxBytes = 0,
    this.txBytes = 0,
  });

  final KeepAliveStatus status;
  final int? httpStatus;
  final String message;
  final int rxBytes;
  final int txBytes;
}

/// Pengirim ping keep-alive di Background Isolate memakai Dio.
///
/// TIDAK memakai CookieManager WebView (Isolate Boundary Rule): membaca dan
/// memperbarui cookie eksklusif lewat [SiteRepository] -> SecureVaultService.
class KeepAliveWorker {
  KeepAliveWorker(
    this._sites, {
    Dio? dio,
    SessionLogRepository? logs,
    int Function()? clock,
    this.freshClientPerPing = false,
  })  : _dio = dio ?? TlsTrustHelper.createConfiguredDio(),
        _logs = logs,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SiteRepository _sites;
  final Dio _dio;
  final SessionLogRepository? _logs;
  final int Function() _clock;
  final bool freshClientPerPing;

  Future<KeepAliveOutcome> ping(
    SiteProfile site, {
    CancelToken? cancelToken,
  }) async {
    final l10n = AppStrings.current;
    final target = Uri.tryParse(site.keepAliveUrl);
    if (target == null || !target.hasAuthority) {
      return KeepAliveOutcome(
        status: KeepAliveStatus.networkError,
        message: l10n.kaInvalidUrl,
      );
    }

    final cookieSet = await _sites.readCookies(site.id);
    final nowMs = _clock();
    final cookieHeader = cookieSet == null
        ? ''
        : SyncedCookie.buildCookieHeader(
            cookieSet.cookies,
            uri: target,
            nowMs: nowMs,
          );
    final userAgent = UserAgentHelper.ensureValid(site.userAgent);

    final client = freshClientPerPing
        ? (TlsTrustHelper.createConfiguredDio()
          ..options.connectTimeout = const Duration(seconds: 8)
          ..options.receiveTimeout = const Duration(seconds: 12)
          ..options.sendTimeout = const Duration(seconds: 8))
        : _dio;

    try {
      final response = await client.getUri<String>(
        target,
        cancelToken: cancelToken,
        options: Options(
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null && status < 500,
          headers: <String, Object>{
            'User-Agent': userAgent,
            'Accept': 'text/html,application/json,*/*',
            if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
          },
        ),
      );

      final setCookies = response.headers['set-cookie'];
      if (setCookies != null && setCookies.isNotEmpty) {
        await mergeAndSaveCookies(_sites, site, cookieSet, setCookies, target, nowMs);
      }

      final code = response.statusCode ?? 0;
      final location = response.headers.value('location') ?? '';
      final body = response.data ?? '';
      final txBytes = 320 + target.toString().length + cookieHeader.length;
      final rxBytes = 320 + utf8.encode(body).length;

      if (_isSessionExpired(site, code, location, body)) {
        // Jangan timpa MANUAL_ACTION_REQUIRED agar pengguna tetap melihat status butuh aksi.
        final latest = await _sites.getById(site.id);
        if (latest?.authStatus != AuthStatus.manualActionRequired) {
          await _sites.updateAuthStatus(site.id, AuthStatus.expired);
        }
        final msg = l10n.kaSessionLost(code);
        await _log(site.id, SessionEventType.keepAliveFail, code, msg);
        return KeepAliveOutcome(
          status: KeepAliveStatus.expired,
          httpStatus: code,
          message: msg,
          rxBytes: rxBytes,
          txBytes: txBytes,
        );
      }

      if (code >= 200 && code < 400) {
        final sesskey = extractSesskey(body);
        final userid = extractUserId(body);
        final displayName = extractUserFullname(body);
        final avatarUrl = SpadaAvatarHelper.extractAvatarUrlFromHtml(
          body,
          baseUrl: site.baseUrl,
        );
        final prev = await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
        await _sites.saveSessionMeta(site.id, <String, dynamic>{
          ...prev,
          if (sesskey != null) 'sesskey': sesskey,
          if (userid != null) 'userid': userid,
          if (displayName != null) 'displayName': displayName,
          if (avatarUrl != null) 'avatarUrl': avatarUrl,
          'lastKeepAliveAt': nowMs,
          'updatedAt': nowMs,
        });
        if (displayName != null && displayName.isNotEmpty) {
          try {
            // Hanya tempelkan nama ke NIM pemilik sesi aktif (`prev['username']`),
            // JANGAN pernah menempelkan ke akun default lain yang belum login.
            var ownerUsername = prev['username']?.toString().trim();
            if (ownerUsername == null || ownerUsername.isEmpty) {
              final book = await _sites.readCredentialsBook(site.id);
              if (book.items.length == 1) {
                ownerUsername = book.items.first.username.trim();
              }
            }
            if (ownerUsername != null && ownerUsername.isNotEmpty) {
              await _sites.attachDisplayNameToCredential(
                site.id,
                ownerUsername,
                displayName,
              );
            }
          } catch (_) {}
        }
        if (site.authStatus != AuthStatus.active) {
          await _sites.updateAuthStatus(site.id, AuthStatus.active);
        }
        final msg = l10n.kaSuccess(code);
        await _log(site.id, SessionEventType.keepAliveOk, code, msg);
        return KeepAliveOutcome(
          status: KeepAliveStatus.ok,
          httpStatus: code,
          message: msg,
          rxBytes: rxBytes,
          txBytes: txBytes,
        );
      }

      final msg = l10n.kaServerResp(code);
      await _log(site.id, SessionEventType.keepAliveFail, code, msg);
      return KeepAliveOutcome(
        status: KeepAliveStatus.networkError,
        httpStatus: code,
        message: msg,
        rxBytes: rxBytes,
        txBytes: txBytes,
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        return KeepAliveOutcome(
          status: KeepAliveStatus.networkError,
          message: l10n.kaReqCancelled,
        );
      }
      final msg = LogSanitizer.sanitizeError(e.message ?? e.type.name);
      await _log(
        site.id,
        SessionEventType.keepAliveFail,
        e.response?.statusCode,
        l10n.kaNetworkFail(msg),
      );
      return KeepAliveOutcome(
        status: KeepAliveStatus.networkError,
        httpStatus: e.response?.statusCode,
        message: msg,
        txBytes: 320 + target.toString().length + cookieHeader.length,
      );
    } finally {
      if (freshClientPerPing) {
        client.close(force: true);
      }
    }
  }

  bool _isSessionExpired(
    SiteProfile site,
    int statusCode,
    String location,
    String body,
  ) {
    if (statusCode == 401) return true;
    if (statusCode >= 300 && statusCode < 400 && location.isNotEmpty) {
      if (_matchesLoginUrl(site, location)) return true;
    }
    if (statusCode == 200 && body.isNotEmpty) {
      final hasPasswordInput = RegExp(
        r'''<input[^>]*type\s*=\s*["']?password\b''',
        caseSensitive: false,
      ).hasMatch(body);
      if (hasPasswordInput) return true;
    }
    return false;
  }

  bool _matchesLoginUrl(SiteProfile site, String url) {
    final pattern = site.loginUrlPattern.trim();
    if (pattern.isEmpty) return false;
    try {
      return RegExp(pattern, caseSensitive: false).hasMatch(url);
    } on FormatException {
      return url.toLowerCase().contains(pattern.toLowerCase());
    }
  }

  /// Ekstrak token sesi dinamis seperti `sesskey` Moodle dari M.cfg atau input/URL.
  static String? extractSesskey(String html) {
    if (html.isEmpty) return null;
    final mCfg = RegExp(r'''"sesskey"\s*:\s*"([A-Za-z0-9_\-]{6,64})"''')
        .firstMatch(html);
    if (mCfg != null) return mCfg.group(1);
    final hidden = RegExp(
      r'''<input[^>]*name=["']sesskey["'][^>]*value=["']([A-Za-z0-9_\-]{6,64})["']''',
      caseSensitive: false,
    ).firstMatch(html);
    if (hidden != null) return hidden.group(1);
    return null;
  }

  /// Ekstrak ID pengguna Moodle dari `#nav-notification-popover-container[data-userid]`
  /// atau atribut `data-userid` / `M.cfg.userid`.
  static String? extractUserId(String html) {
    if (html.isEmpty) return null;
    final popover = RegExp(
      r'''id=["']nav-notification-popover-container["'][^>]*data-userid=["'](\d+)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    if (popover != null) return popover.group(1);
    final anyAttr = RegExp(
      r'''data-userid=["'](\d+)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    if (anyAttr != null) return anyAttr.group(1);
    final mCfg = RegExp(r'''"userid"\s*:\s*"?(\d+)"?''').firstMatch(html);
    if (mCfg != null && mCfg.group(1) != '0') return mCfg.group(1);
    return null;
  }

  /// Ekstrak nama pengguna dari blok header Moodle (`.usertext` atau `.logininfo`).
  static String? extractUserFullname(String html) {
    if (html.isEmpty) return null;
    final usertext = RegExp(
      r'''class=["'][^"']*usertext[^"']*["'][^>]*>([^<]{2,80})<''',
      caseSensitive: false,
    ).firstMatch(html);
    if (usertext != null) {
      final clean = usertext.group(1)?.trim();
      if (clean != null && clean.isNotEmpty) return clean;
    }
    return null;
  }

  /// Gabungkan header `Set-Cookie` ke salinan cookie di brankas.
  static Future<SyncedCookieSet> mergeAndSaveCookies(
    SiteRepository sites,
    SiteProfile site,
    SyncedCookieSet? existing,
    List<String> setCookieHeaders,
    Uri requestUri,
    int nowMs,
  ) async {
    final map = <String, SyncedCookie>{};
    if (existing != null) {
      for (final c in existing.cookies) {
        if (!c.isExpired(nowMs: nowMs)) {
          map[_cookieKey(c)] = c;
        }
      }
    }

    for (final raw in setCookieHeaders) {
      final parsed = parseSetCookie(raw, requestUri, nowMs);
      if (parsed == null) continue;
      final key = _cookieKey(parsed);
      if (parsed.isExpired(nowMs: nowMs)) {
        map.remove(key);
      } else {
        map[key] = parsed;
      }
    }

    final updated = SyncedCookieSet(
      syncedAt: nowMs,
      domain: Uri.tryParse(site.baseUrl)?.host ?? requestUri.host,
      cookies: map.values.toList(growable: false),
    );
    await sites.saveCookies(site.id, updated);
    return updated;
  }

  static String _cookieKey(SyncedCookie c) =>
      '${c.domain.toLowerCase()}|${c.path}|${c.name}';

  static SyncedCookie? parseSetCookie(
    String header,
    Uri requestUri,
    int nowMs,
  ) {
    try {
      final io = Cookie.fromSetCookieValue(header);
      final domain = (io.domain == null || io.domain!.isEmpty)
          ? requestUri.host
          : io.domain!;
      int? expiresMs;
      if (io.maxAge != null) {
        expiresMs = nowMs + (io.maxAge! * 1000);
      } else if (io.expires != null) {
        expiresMs = io.expires!.millisecondsSinceEpoch;
      }
      return SyncedCookie(
        name: io.name,
        value: io.value,
        domain: domain,
        path: (io.path == null || io.path!.isEmpty) ? '/' : io.path!,
        expiresDate: expiresMs,
        isSecure: io.secure,
        isHttpOnly: io.httpOnly,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _log(
    String siteId,
    SessionEventType type,
    int? httpStatus,
    String message,
  ) async {
    try {
      await _logs?.add(
        siteId: siteId,
        type: type,
        httpStatus: httpStatus,
        message: message,
      );
    } catch (_) {
      // Abaikan kesalahan penulisan log.
    }
  }
}

