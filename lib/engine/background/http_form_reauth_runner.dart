import 'dart:async';

import 'package:dio/dio.dart';

import '../../core/security/circuit_breaker.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/utils/totp_helper.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/synced_cookie.dart';
import '../../data/repositories/session_log_repository.dart';
import '../../data/repositories/site_repository.dart';
import 'keep_alive_worker.dart';

enum HttpFormReauthStatus {
  success,
  unsupportedForm,
  captchaRequired,
  circuitOpen,
  noCredentials,
  failed,
}

class HttpFormReauthResult {
  const HttpFormReauthResult({required this.status, this.message = ''});

  final HttpFormReauthStatus status;
  final String message;

  bool get isSuccess => status == HttpFormReauthStatus.success;
}

/// Pemulihan sesi murni via HTTP (`Dio`) di Background Isolate tanpa WebView.
///
/// Alur: GET halaman login -> ekstrak form, action, dan seluruh input hidden
/// CSRF (mis. `logintoken` Moodle) -> POST kredensial + cookie pra-login ->
/// ikuti redirect sambil menggabungkan `Set-Cookie` per hop -> verifikasi
/// halaman terautentikasi dan ekstrak `sesskey` jika ada.
class HttpFormReauthRunner {
  HttpFormReauthRunner({
    required SiteRepository sites,
    required CircuitBreaker circuitBreaker,
    Dio? dio,
    SessionLogRepository? logs,
    int Function()? clock,
    this.freshClientPerAttempt = false,
  })  : _sites = sites,
        _breaker = circuitBreaker,
        _dio = dio ?? TlsTrustHelper.createConfiguredDio(),
        _logs = logs,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SiteRepository _sites;
  final CircuitBreaker _breaker;
  final Dio _dio;
  final SessionLogRepository? _logs;
  final int Function() _clock;
  final bool freshClientPerAttempt;

  static Dio _createInteractiveDio() {
    final dio = TlsTrustHelper.createConfiguredDio();
    dio.options.connectTimeout = const Duration(seconds: 8);
    dio.options.receiveTimeout = const Duration(seconds: 12);
    dio.options.sendTimeout = const Duration(seconds: 8);
    return dio;
  }

  Future<HttpFormReauthResult> reauthenticate(
    SiteProfile site, {
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      return const HttpFormReauthResult(
        status: HttpFormReauthStatus.failed,
        message: 'Proses login dibatalkan.',
      );
    }
    if (_breaker.stateOf(site.id) == CircuitState.open) {
      await _sites.updateAuthStatus(site.id, AuthStatus.manualActionRequired);
      return const HttpFormReauthResult(
        status: HttpFormReauthStatus.circuitOpen,
        message: 'Circuit breaker OPEN.',
      );
    }

    final creds = await _sites.readCredentials(site.id);
    if (creds == null || creds.username.isEmpty || creds.password.isEmpty) {
      if (site.authStatus == AuthStatus.active) {
        await _sites.updateAuthStatus(site.id, AuthStatus.expired);
      }
      return const HttpFormReauthResult(
        status: HttpFormReauthStatus.noCredentials,
        message: 'Kredensial belum tersimpan.',
      );
    }

    final nowMs = _clock();
    final ua = UserAgentHelper.ensureValid(site.userAgent);
    final jar = <String, SyncedCookie>{};
    final existing = await _sites.readCookies(site.id);
    if (existing != null) {
      for (final c in existing.cookies) {
        if (!c.isExpired(nowMs: nowMs)) {
          jar[_cookieKey(c)] = c;
        }
      }
    }

    final client = freshClientPerAttempt ? _createInteractiveDio() : _dio;
    try {
      // 1. Muat halaman login lewat GET (ikuti redirect awal).
      final loginPage = await _getFollowingRedirects(
        _resolveLoginUri(site),
        ua: ua,
        jar: jar,
        nowMs: nowMs,
        cancelToken: cancelToken,
        client: client,
      );
      if (cancelToken?.isCancelled ?? false) {
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.failed,
          message: 'Proses login dibatalkan.',
        );
      }
      if (loginPage == null) {
        await _markFailed(site.id, 'Halaman login tidak merespons.');
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.failed,
          message: 'Gagal memuat halaman login.',
        );
      }

      if (_hasCaptcha(loginPage.body)) {
        await _markFailed(site.id, 'CAPTCHA terdeteksi pada halaman login.');
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.captchaRequired,
          message: 'CAPTCHA terdeteksi; login manual dibutuhkan.',
        );
      }

      final form = _parseLoginForm(loginPage.body, loginPage.uri, site);
      if (form == null) {
        // Bukan form HTML statis (mis. SPA JS-only): beri sinyal ke fallback
        // tanpa menghabiskan jatah CircuitBreaker.
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.unsupportedForm,
          message: 'Form login HTML tidak ditemukan.',
        );
      }

      // 2. Periksa CircuitBreaker sebelum mengirim POST kredensial.
      if (!_breaker.canAttempt(site.id)) {
        await _sites.updateAuthStatus(site.id, AuthStatus.manualActionRequired);
        await _log(site.id, SessionEventType.circuitOpen,
            'Circuit breaker OPEN pada HTTP form reauth.');
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.circuitOpen,
          message: 'Circuit breaker OPEN.',
        );
      }
      _breaker.recordAttempt(site.id);
      await _sites.updateAuthStatus(site.id, AuthStatus.reauthInProgress);
      await _log(
          site.id, SessionEventType.reauthStart, 'Memulai HTTP form reauth.');

      // 3. Susun payload form: seluruh hidden input CSRF + kredensial.
      final payload = <String, String>{...form.hiddenFields};
      payload[form.usernameField] = creds.username;
      payload[form.passwordField] = creds.password;
      if (form.totpField != null) {
        final code = TotpHelper.generateCode(creds.totpSecret, timeMs: nowMs);
        if (code == null) {
          await _markFailed(site.id, 'Kode TOTP diperlukan tetapi secret belum siap.');
          return const HttpFormReauthResult(
            status: HttpFormReauthStatus.failed,
            message: 'Secret TOTP tidak valid.',
          );
        }
        payload[form.totpField!] = code;
      }

      // 4. POST login & ikuti redirect (mis. 303 + ?testsession= Moodle).
      final landed = await _submitForm(
        actionUri: form.actionUri,
        method: form.method,
        refererUri: loginPage.uri,
        ua: ua,
        jar: jar,
        fields: payload,
        nowMs: nowMs,
        cancelToken: cancelToken,
        client: client,
      );
      if (cancelToken?.isCancelled ?? false) {
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.failed,
          message: 'Proses login dibatalkan.',
        );
      }
      if (landed == null) {
        await _markFailed(site.id, 'Pengiriman form login gagal.');
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.failed,
          message: 'Gagal mengirim form.',
        );
      }

      if (landed.statusCode >= 400 ||
          _hasPasswordInput(landed.body) ||
          _matchesLoginUrl(site, landed.uri.toString())) {
        await _markFailed(
          site.id,
          'Login ditolak server (HTTP ${landed.statusCode}).',
          httpStatus: landed.statusCode,
        );
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.failed,
          message: 'Kredensial ditolak atau butuh verifikasi tambahan.',
        );
      }

      if (jar.isEmpty) {
        await _markFailed(site.id, 'Cookie sesi baru tidak diterima.');
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.failed,
          message: 'Cookie kosong pasca-login.',
        );
      }

      final cookieSet = SyncedCookieSet(
        syncedAt: _clock(),
        domain: Uri.tryParse(site.baseUrl)?.host ?? landed.uri.host,
        cookies: jar.values.toList(growable: false),
      );
      await _sites.saveCookies(site.id, cookieSet);

      final sesskey = KeepAliveWorker.extractSesskey(landed.body);
      final userid = KeepAliveWorker.extractUserId(landed.body);
      final displayName = KeepAliveWorker.extractUserFullname(landed.body);
      final prev = await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
      final prevUser = prev['username']?.toString().trim();
      final switchedUser = prevUser != null &&
          prevUser.isNotEmpty &&
          prevUser != creds.username.trim();
      final nextMeta = <String, dynamic>{...prev};
      if (switchedUser) {
        nextMeta
          ..remove('displayName')
          ..remove('userid')
          ..remove('wsToken')
          ..remove('wsTokenUsername')
          ..remove('wsTokenCredsUpdatedAt')
          ..remove('avatarUrl')
          ..remove('avatarPath')
          ..remove('avatarChecked')
          ..remove('profileDetails')
          ..remove('courseHtmlHashes')
          ..remove('courseWsHashes')
          ..remove('lastFullScanAt');
      }
      nextMeta['username'] = creds.username.trim();
      nextMeta['manualLogout'] = false;
      nextMeta['reauthAttempts'] = <int>[];
      nextMeta['lastKeepAliveAt'] = _clock();
      if (sesskey != null) nextMeta['sesskey'] = sesskey;
      if (userid != null) nextMeta['userid'] = userid;
      if (displayName != null && displayName.isNotEmpty) {
        nextMeta['displayName'] = displayName;
      }
      nextMeta['updatedAt'] = _clock();
      await _sites.saveSessionMeta(site.id, nextMeta);

      try {
        await _sites.setDefaultCredential(site.id, creds.username.trim());
      } catch (_) {}
      if (displayName != null && displayName.isNotEmpty) {
        try {
          await _sites.attachDisplayNameToCredential(
            site.id,
            creds.username,
            displayName,
          );
        } catch (_) {}
      }

      _breaker.reset(site.id);
      await _sites.updateAuthStatus(site.id, AuthStatus.active);
      await _log(
        site.id,
        SessionEventType.reauthSuccess,
        'HTTP form reauth berhasil.',
        httpStatus: landed.statusCode,
      );
      return const HttpFormReauthResult(
        status: HttpFormReauthStatus.success,
        message: 'Sesi dipulihkan via HTTP.',
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || (cancelToken?.isCancelled ?? false)) {
        final revertStatus = site.authStatus == AuthStatus.active
            ? AuthStatus.active
            : AuthStatus.unknown;
        if (site.authStatus == AuthStatus.reauthInProgress) {
          await _sites.updateAuthStatus(site.id, revertStatus);
        }
        return const HttpFormReauthResult(
          status: HttpFormReauthStatus.failed,
          message: 'Proses login dibatalkan.',
        );
      }
      final revertStatus = site.authStatus == AuthStatus.active
          ? AuthStatus.expired
          : site.authStatus;
      if (revertStatus != AuthStatus.manualActionRequired) {
        await _sites.updateAuthStatus(site.id, revertStatus);
      }
      await _log(
        site.id,
        SessionEventType.reauthFail,
        'Gagal jaringan saat HTTP reauth: ${LogSanitizer.sanitizeError(e.message ?? e.type.name)}',
        httpStatus: e.response?.statusCode,
      );
      return HttpFormReauthResult(
        status: HttpFormReauthStatus.failed,
        message: 'Koneksi ke SPADA terganggu (${e.type.name}). Coba lagi.',
      );
    } catch (_) {
      await _markFailed(site.id, 'Kesalahan tak terduga saat HTTP reauth.');
      return const HttpFormReauthResult(
        status: HttpFormReauthStatus.failed,
        message: 'Gagal memulihkan sesi.',
      );
    } finally {
      if (freshClientPerAttempt) {
        client.close(force: true);
      }
    }
  }

  Future<_HttpPage?> _getFollowingRedirects(
    Uri startUri, {
    required String ua,
    required Map<String, SyncedCookie> jar,
    required int nowMs,
    int maxHops = 5,
    CancelToken? cancelToken,
    Dio? client,
  }) async {
    final dio = client ?? _dio;
    var uri = startUri;
    var retried5xx = false;
    for (var hop = 0; hop <= maxHops; hop++) {
      final cookieHeader =
          SyncedCookie.buildCookieHeader(jar.values, uri: uri, nowMs: nowMs);
      final resp = await dio.getUri<String>(
        uri,
        cancelToken: cancelToken,
        options: Options(
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 600,
          headers: <String, Object>{
            'User-Agent': ua,
            'Accept': 'text/html,application/xhtml+xml,*/*',
            if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
          },
        ),
      );
      _absorbSetCookies(jar, resp.headers['set-cookie'], uri, nowMs);
      final code = resp.statusCode ?? 0;
      if (code >= 500 && !retried5xx && hop == 0) {
        retried5xx = true;
        jar.clear();
        hop = -1;
        continue;
      }
      if (code >= 500) return null;
      if (code >= 300 && code < 400) {
        final loc = resp.headers.value('location');
        if (loc == null || loc.isEmpty) return null;
        uri = uri.resolve(loc);
        continue;
      }
      return _HttpPage(uri: uri, statusCode: code, body: resp.data ?? '');
    }
    return null;
  }

  Future<_HttpPage?> _submitForm({
    required Uri actionUri,
    required String method,
    required Uri refererUri,
    required String ua,
    required Map<String, SyncedCookie> jar,
    required Map<String, String> fields,
    required int nowMs,
    int maxHops = 6,
    CancelToken? cancelToken,
    Dio? client,
  }) async {
    final dio = client ?? _dio;
    var uri = actionUri;
    var currentMethod = method.toUpperCase() == 'GET' ? 'GET' : 'POST';
    Object? body = currentMethod == 'POST' ? fields : null;
    if (currentMethod == 'GET') {
      uri = uri.replace(
        queryParameters: <String, String>{...uri.queryParameters, ...fields},
      );
    }

    for (var hop = 0; hop <= maxHops; hop++) {
      final cookieHeader =
          SyncedCookie.buildCookieHeader(jar.values, uri: uri, nowMs: nowMs);
      final origin = '${refererUri.scheme}://${refererUri.authority}';
      final resp = await dio.requestUri<String>(
        uri,
        data: body,
        cancelToken: cancelToken,
        options: Options(
          method: currentMethod,
          contentType: currentMethod == 'POST'
              ? Headers.formUrlEncodedContentType
              : null,
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 600,
          headers: <String, Object>{
            'User-Agent': ua,
            'Accept': 'text/html,application/xhtml+xml,*/*',
            'Referer': refererUri.toString(),
            if (currentMethod == 'POST') 'Origin': origin,
            if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
          },
        ),
      );
      _absorbSetCookies(jar, resp.headers['set-cookie'], uri, nowMs);
      final code = resp.statusCode ?? 0;
      if (code >= 300 && code < 400) {
        final loc = resp.headers.value('location');
        if (loc == null || loc.isEmpty) {
          return _HttpPage(uri: uri, statusCode: code, body: resp.data ?? '');
        }
        uri = uri.resolve(loc);
        // 301/302/303 mengubah POST menjadi GET pada hop berikutnya.
        if (code == 301 || code == 302 || code == 303) {
          currentMethod = 'GET';
          body = null;
        }
        continue;
      }
      return _HttpPage(uri: uri, statusCode: code, body: resp.data ?? '');
    }
    return null;
  }

  void _absorbSetCookies(
    Map<String, SyncedCookie> jar,
    List<String>? headers,
    Uri requestUri,
    int nowMs,
  ) {
    if (headers == null || headers.isEmpty) return;
    for (final raw in headers) {
      final c = KeepAliveWorker.parseSetCookie(raw, requestUri, nowMs);
      if (c == null) continue;
      final k = _cookieKey(c);
      if (c.isExpired(nowMs: nowMs)) {
        jar.remove(k);
      } else {
        jar[k] = c;
      }
    }
  }

  static String _cookieKey(SyncedCookie c) =>
      '${c.domain.toLowerCase()}|${c.path}|${c.name}';

  Uri _resolveLoginUri(SiteProfile site) {
    final base = Uri.parse(site.baseUrl);
    final pattern = site.loginUrlPattern.trim();
    final abs = Uri.tryParse(pattern);
    if (abs != null && abs.hasScheme && abs.hasAuthority) return abs;
    if (pattern.startsWith('/')) return base.resolve(pattern);
    return base;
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

  static bool _hasCaptcha(String html) => RegExp(
        r'''g-recaptcha|h-captcha|cf-turnstile|recaptcha/api\.js|hcaptcha\.com/1/api\.js''',
        caseSensitive: false,
      ).hasMatch(html);

  static bool _hasPasswordInput(String html) => RegExp(
        r'''<input\b[^>]*type\s*=\s*["']?password\b''',
        caseSensitive: false,
      ).hasMatch(html);

  static _ParsedForm? _parseLoginForm(
    String html,
    Uri pageUri,
    SiteProfile site,
  ) {
    final formMatches = RegExp(
      r'''<form\b([^>]*)>(.*?)</form>''',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(html);

    RegExpMatch? chosen;
    for (final m in formMatches) {
      final inner = m.group(2) ?? '';
      if (_hasPasswordInput(inner)) {
        chosen = m;
        break;
      }
    }
    if (chosen == null) return null;

    final formAttrs = _parseAttributes(chosen.group(1) ?? '');
    final rawAction = formAttrs['action'] ?? '';
    final actionUri =
        rawAction.isEmpty ? pageUri : pageUri.resolve(rawAction);
    final method = (formAttrs['method'] ?? 'post').toUpperCase();

    final inputs = RegExp(
      r'''<input\b([^>]*)/?>''',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(chosen.group(2) ?? '');

    final hidden = <String, String>{};
    final allInputs = <Map<String, String>>[];
    for (final m in inputs) {
      final attrs = _parseAttributes(m.group(1) ?? '');
      allInputs.add(attrs);
      final type = (attrs['type'] ?? 'text').toLowerCase();
      final name = attrs['name'];
      if (type == 'hidden' && name != null && name.isNotEmpty) {
        hidden[name] = attrs['value'] ?? '';
      }
    }

    final userName = _resolveInputName(
          allInputs,
          site.usernameSelector,
          fallbackTypes: const {'text', 'email', 'tel'},
        ) ??
        'username';
    final passName = _resolveInputName(
          allInputs,
          site.passwordSelector,
          fallbackTypes: const {'password'},
        ) ??
        'password';

    String? totpName;
    final totpSel = site.totpSelector?.trim();
    if (totpSel != null && totpSel.isNotEmpty) {
      totpName = _resolveInputName(
        allInputs,
        totpSel,
        fallbackTypes: const {'text', 'number', 'tel'},
      );
    }

    return _ParsedForm(
      actionUri: actionUri,
      method: method,
      hiddenFields: hidden,
      usernameField: userName,
      passwordField: passName,
      totpField: totpName,
    );
  }

  static String? _resolveInputName(
    List<Map<String, String>> inputs,
    String selector, {
    required Set<String> fallbackTypes,
  }) {
    final s = selector.trim();
    final idMatch = RegExp(r'^#([A-Za-z0-9_\-]+)$').firstMatch(s);
    if (idMatch != null) {
      final id = idMatch.group(1);
      for (final a in inputs) {
        if (a['id'] == id && (a['name']?.isNotEmpty ?? false)) return a['name'];
      }
    }
    final nameAttr =
        RegExp(r'''\[name\s*=\s*["']?([^"'\]]+)["']?\]''').firstMatch(s);
    if (nameAttr != null) {
      final targetName = nameAttr.group(1);
      for (final a in inputs) {
        if (a['name'] == targetName) return targetName;
      }
    }
    for (final a in inputs) {
      final t = (a['type'] ?? 'text').toLowerCase();
      if (fallbackTypes.contains(t) && (a['name']?.isNotEmpty ?? false)) {
        return a['name'];
      }
    }
    return null;
  }

  static Map<String, String> _parseAttributes(String raw) {
    final result = <String, String>{};
    final re = RegExp(
      r'''([A-Za-z_:][A-Za-z0-9_.:-]*)\s*(?:=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?''',
    );
    for (final m in re.allMatches(raw)) {
      final key = m.group(1)!.toLowerCase();
      final val = m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
      result[key] = _decodeHtmlEntities(val);
    }
    return result;
  }

  static String _decodeHtmlEntities(String input) => input
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  Future<void> _markFailed(
    String siteId,
    String message, {
    int? httpStatus,
  }) async {
    await _sites.updateAuthStatus(siteId, AuthStatus.manualActionRequired);
    await _log(siteId, SessionEventType.reauthFail, message,
        httpStatus: httpStatus);
  }

  Future<void> _log(
    String siteId,
    SessionEventType type,
    String message, {
    int? httpStatus,
  }) async {
    try {
      await _logs?.add(
        siteId: siteId,
        type: type,
        httpStatus: httpStatus,
        message: message,
      );
    } catch (_) {}
  }
}

class _HttpPage {
  const _HttpPage({
    required this.uri,
    required this.statusCode,
    required this.body,
  });

  final Uri uri;
  final int statusCode;
  final String body;
}

class _ParsedForm {
  const _ParsedForm({
    required this.actionUri,
    required this.method,
    required this.hiddenFields,
    required this.usernameField,
    required this.passwordField,
    this.totpField,
  });

  final Uri actionUri;
  final String method;
  final Map<String, String> hiddenFields;
  final String usernameField;
  final String passwordField;
  final String? totpField;
}

