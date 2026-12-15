import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/constants/app_constants.dart';
import '../../core/security/circuit_breaker.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/utils/totp_helper.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/session_log_repository.dart';
import '../../data/repositories/site_repository.dart';
import 'cookie_sync_manager.dart';
import 'js_scripts.dart';
import 'origin_validator.dart';

enum HeadlessReauthStatus {
  success,
  circuitOpen,
  noCredentials,
  timeout,
  failed,
}

class HeadlessReauthResult {
  const HeadlessReauthResult({required this.status, this.message = ''});

  final HeadlessReauthStatus status;
  final String message;

  bool get isSuccess => status == HeadlessReauthStatus.success;
}

/// Pemulihan sesi otomatis di latar belakang memakai [HeadlessInAppWebView].
///
/// Batas hidup keras: maksimal 20 detik ([AppConstants.headlessReauthTimeout]).
/// Instance WebView selalu dibuang di blok `finally` lewat `dispose()`.
class HeadlessReauthRunner {
  HeadlessReauthRunner({
    required SiteRepository sites,
    required CookieSyncManager cookieSync,
    required CircuitBreaker circuitBreaker,
    SessionLogRepository? logs,
    this.timeout = AppConstants.headlessReauthTimeout,
    this.pollInterval = const Duration(milliseconds: 350),
    int Function()? clock,
  })  : _sites = sites,
        _cookieSync = cookieSync,
        _breaker = circuitBreaker,
        _logs = logs,
        _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SiteRepository _sites;
  final CookieSyncManager _cookieSync;
  final CircuitBreaker _breaker;
  final SessionLogRepository? _logs;
  final Duration timeout;
  final Duration pollInterval;
  final int Function() _now;

  Future<HeadlessReauthResult> reauthenticate(SiteProfile site) async {
    if (!_breaker.canAttempt(site.id)) {
      await _sites.updateAuthStatus(site.id, AuthStatus.manualActionRequired);
      await _log(site.id, SessionEventType.circuitOpen,
          'Circuit breaker OPEN pada headless reauth.');
      return const HeadlessReauthResult(
        status: HeadlessReauthStatus.circuitOpen,
        message: 'Circuit breaker OPEN.',
      );
    }

    _breaker.recordAttempt(site.id);
    await _sites.updateAuthStatus(site.id, AuthStatus.reauthInProgress);
    await _log(site.id, SessionEventType.reauthStart,
        'Memulai headless reauth (batas ${timeout.inSeconds} detik).');

    final creds = await _sites.readCredentials(site.id);
    if (creds == null || creds.username.isEmpty || creds.password.isEmpty) {
      await _markFailed(site.id, 'Kredensial belum tersimpan.');
      return const HeadlessReauthResult(
        status: HeadlessReauthStatus.noCredentials,
        message: 'Kredensial kosong.',
      );
    }

    HeadlessInAppWebView? headless;
    try {
      return await _runWithTimeout(site, creds.username, creds.password,
              creds.totpSecret, (h) => headless = h)
          .timeout(timeout);
    } on TimeoutException {
      await _markFailed(
          site.id, 'Headless reauth melewati batas ${timeout.inSeconds} detik.');
      return const HeadlessReauthResult(
        status: HeadlessReauthStatus.timeout,
        message: 'Timeout 20 detik tercapai.',
      );
    } catch (_) {
      await _markFailed(site.id, 'Headless reauth gagal dijalankan.');
      return const HeadlessReauthResult(
        status: HeadlessReauthStatus.failed,
        message: 'Gagal menjalankan WebView headless.',
      );
    } finally {
      // Wajib buang instance WebView agar RAM latar belakang tidak bocor.
      try {
        await headless?.dispose();
      } catch (_) {}
    }
  }

  Future<HeadlessReauthResult> _runWithTimeout(
    SiteProfile site,
    String username,
    String password,
    String? totpSecret,
    void Function(HeadlessInAppWebView) register,
  ) async {
    final deadline = DateTime.now().add(timeout);
    final loginUri = _resolveLoginUri(site);
    final controllerReady = Completer<InAppWebViewController>();
    var loadCount = 0;

    final headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri.uri(loginUri)),
      initialSettings: InAppWebViewSettings(
        userAgent: UserAgentHelper.ensureValid(site.userAgent),
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        thirdPartyCookiesEnabled: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
      ),
      onWebViewCreated: (c) {
        if (!controllerReady.isCompleted) controllerReady.complete(c);
      },
      onLoadStop: (c, url) {
        loadCount++;
      },
      onReceivedServerTrustAuthRequest: (c, challenge) =>
          TlsTrustHelper.handleServerTrustAuthRequest(
        validator: OriginValidator.fromProfile(site),
        challenge: challenge,
      ),
    );
    register(headless);
    await headless.run();

    final controller = await controllerReady.future;
    final hasForm = await _waitForForm(controller, site, deadline);
    if (!hasForm) {
      await _markFailed(site.id, 'Form login tidak muncul di headless WebView.');
      return const HeadlessReauthResult(
        status: HeadlessReauthStatus.failed,
        message: 'Form login tidak ditemukan.',
      );
    }

    final totpCode = (site.totpSelector != null && site.totpSelector!.isNotEmpty)
        ? TotpHelper.generateCode(totpSecret, timeMs: _now())
        : null;

    final fillRaw = await controller.evaluateJavascript(
      source: JsScripts.autoFill(
        usernameSelector: site.usernameSelector,
        passwordSelector: site.passwordSelector,
        username: username,
        password: password,
        totpSelector: site.totpSelector,
        totpCode: totpCode,
      ),
    );
    final fill = _decode(fillRaw);
    if (fill['ok'] != true) {
      final msg = 'Pengisian headless gagal (${fill['reason'] ?? 'unknown'}).';
      await _markFailed(site.id, msg);
      return HeadlessReauthResult(status: HeadlessReauthStatus.failed, message: msg);
    }

    final beforeSubmitLoads = loadCount;
    final submitRaw = await controller.evaluateJavascript(
      source: JsScripts.submitLogin(
        submitSelector: site.submitSelector,
        passwordSelector: site.passwordSelector,
      ),
    );
    if (_decode(submitRaw)['ok'] != true) {
      await _markFailed(site.id, 'Submit form headless gagal.');
      return const HeadlessReauthResult(
        status: HeadlessReauthStatus.failed,
        message: 'Submit gagal.',
      );
    }

    final loggedIn = await _waitLoggedIn(
      controller,
      site,
      deadline,
      initialLoadCount: beforeSubmitLoads,
      currentLoadCount: () => loadCount,
    );
    if (!loggedIn) {
      await _markFailed(site.id, 'Verifikasi keluar halaman login gagal.');
      return const HeadlessReauthResult(
        status: HeadlessReauthStatus.failed,
        message: 'Masih di halaman login.',
      );
    }

    final syncResult =
        await _cookieSync.syncFromWebView(site, controller: controller);
    if (syncResult == CookieSyncResult.failed ||
        syncResult == CookieSyncResult.nothingToSync) {
      await _markFailed(site.id, 'Cookie sesi baru tidak ditemukan pasca-login.');
      return const HeadlessReauthResult(
        status: HeadlessReauthStatus.failed,
        message: 'Sinkronisasi cookie gagal.',
      );
    }

    _breaker.reset(site.id);
    await _sites.updateAuthStatus(site.id, AuthStatus.active);
    await _log(site.id, SessionEventType.reauthSuccess,
        'Headless reauth berhasil dan cookie disinkronkan.');
    return const HeadlessReauthResult(
      status: HeadlessReauthStatus.success,
      message: 'Sesi dipulihkan.',
    );
  }

  Future<bool> _waitForForm(
    InAppWebViewController c,
    SiteProfile site,
    DateTime deadline,
  ) async {
    while (DateTime.now().isBefore(deadline)) {
      if (await _hasElement(c, site.passwordSelector)) return true;
      await Future<void>.delayed(pollInterval);
    }
    return false;
  }

  Future<bool> _waitLoggedIn(
    InAppWebViewController c,
    SiteProfile site,
    DateTime deadline, {
    required int initialLoadCount,
    required int Function() currentLoadCount,
  }) async {
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(pollInterval);
      try {
        final url = (await c.getUrl())?.toString() ?? '';
        final moved = currentLoadCount() > initialLoadCount || !_matchesLoginUrl(site, url);
        if (moved &&
            !_matchesLoginUrl(site, url) &&
            !await _hasElement(c, site.passwordSelector)) {
          return true;
        }
      } catch (_) {
        // Konteks JS sedang berpindah halaman; coba lagi.
      }
    }
    return false;
  }

  Future<bool> _hasElement(InAppWebViewController c, String selector) async {
    try {
      final r = await c.evaluateJavascript(source: JsScripts.hasElement(selector));
      return r == true || r == 'true';
    } catch (_) {
      return false;
    }
  }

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

  Future<void> _markFailed(String siteId, String message) async {
    await _sites.updateAuthStatus(siteId, AuthStatus.manualActionRequired);
    await _log(siteId, SessionEventType.reauthFail, message);
  }

  Future<void> _log(String siteId, SessionEventType type, String msg) async {
    try {
      await _logs?.add(siteId: siteId, type: type, message: msg);
    } catch (_) {}
  }

  Map<String, Object?> _decode(Object? raw) {
    try {
      if (raw is Map) return raw.cast<String, Object?>();
      if (raw is String) {
        final d = jsonDecode(raw);
        if (d is Map) return d.cast<String, Object?>();
      }
    } on FormatException {}
    return const <String, Object?>{};
  }
}

