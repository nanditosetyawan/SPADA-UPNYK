import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otp/otp.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/circuit_breaker.dart';
import '../../data/models/session_log_entry.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/session_log_repository.dart';
import '../../data/repositories/site_repository.dart';
import 'cookie_sync_manager.dart';
import 'js_scripts.dart';

/// Hasil satu siklus auto-reauth.
enum ReauthOutcome {
  success,
  circuitOpen,
  noCredentials,
  failed,
  alreadyRunning,
}

/// Tahap yang sedang berjalan (untuk ReauthOverlay).
enum ReauthProgress { idle, preparing, filling, submitting, verifying }

/// Orkestrator deteksi logout dan login ulang otomatis di WebView utama.
class AutoReauthController {
  AutoReauthController({
    required this.site,
    required SiteRepository sites,
    required CookieSyncManager cookieSync,
    required CircuitBreaker circuitBreaker,
    SessionLogRepository? logs,
    this.onManualActionRequired,
    this.verifyTimeout = const Duration(seconds: 10),
    this.pollInterval = const Duration(milliseconds: 400),
    int Function()? clock,
  })  : _sites = sites,
        _cookieSync = cookieSync,
        _breaker = circuitBreaker,
        _logs = logs,
        _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SiteProfile site;
  final SiteRepository _sites;
  final CookieSyncManager _cookieSync;
  final CircuitBreaker _breaker;
  final SessionLogRepository? _logs;
  final int Function() _now;

  /// Batas tunggu navigasi keluar dari halaman login.
  final Duration verifyTimeout;
  final Duration pollInterval;

  /// Dipanggil saat otomasi berhenti dan pengguna harus login manual
  /// (mis. untuk memicu notifikasi lokal).
  final void Function(String siteId, String reason)? onManualActionRequired;

  final ValueNotifier<ReauthProgress> progress =
      ValueNotifier<ReauthProgress>(ReauthProgress.idle);

  bool _running = false;
  bool get isRunning => _running;

  void dispose() => progress.dispose();

  // --- Deteksi ---

  /// Apakah [url] cocok dengan `loginUrlPattern` (regex, atau substring bila
  /// pola bukan regex valid).
  bool matchesLoginUrl(String url) {
    final pattern = site.loginUrlPattern.trim();
    if (pattern.isEmpty) return false;
    try {
      return RegExp(pattern, caseSensitive: false).hasMatch(url);
    } on FormatException {
      return url.toLowerCase().contains(pattern.toLowerCase());
    }
  }

  /// True bila URL aktif adalah halaman login atau input password ada di DOM.
  Future<bool> isLoginPage(InAppWebViewController controller) async {
    final url = (await controller.getUrl())?.toString() ?? '';
    if (matchesLoginUrl(url)) return true;
    return _hasPasswordField(controller);
  }

  /// Mendeteksi halaman Moodle guest / logged-out (mis. beranda SPADA dengan
  /// tautan `Masuk` saat sesi habis) dan mengembalikan URL form login tujuan.
  Future<String?> detectGuestLoginUrl(InAppWebViewController controller) async {
    try {
      final raw = await controller.evaluateJavascript(
        source: JsScripts.detectMoodleGuestState,
      );
      final map = _decode(raw);
      if (map['guest'] == true) {
        final link = map['loginUrl']?.toString().trim();
        if (link != null && link.isNotEmpty) return link;
        return loginUri.toString();
      }
    } catch (_) {
      // Abaikan bila konteks halaman sedang berpindah.
    }
    return null;
  }

  /// Dipanggil dari handler `onAuthExpired` (HTTP 401).
  Future<ReauthOutcome> onAuthExpired(InAppWebViewController controller) =>
      reauthenticate(controller);

  // --- Alur utama ---

  Future<ReauthOutcome> reauthenticate(InAppWebViewController controller) async {
    if (_running) return ReauthOutcome.alreadyRunning;
    _running = true;
    final l10n = AppStrings.current;
    try {
      final creds = await _sites.readCredentials(site.id);
      if (creds == null || creds.username.isEmpty || creds.password.isEmpty) {
        return ReauthOutcome.noCredentials;
      }

      if (!_breaker.canAttempt(site.id)) {
        await _log(SessionEventType.circuitOpen, l10n.arCircuitOpen);
        await _requireManual('circuit_open');
        return ReauthOutcome.circuitOpen;
      }
      _breaker.recordAttempt(site.id);

      progress.value = ReauthProgress.preparing;
      await _sites.updateAuthStatus(site.id, AuthStatus.reauthInProgress);
      await _log(SessionEventType.reauthStart, l10n.arStartingLog);

      if (!await _ensureLoginForm(controller)) {
        await _fail(l10n.hrNoFormMsg);
        return ReauthOutcome.failed;
      }

      progress.value = ReauthProgress.filling;
      final totpCode = _totpFor(creds.totpSecret);
      final fillRaw = await controller.evaluateJavascript(
        source: JsScripts.autoFill(
          usernameSelector: site.usernameSelector,
          passwordSelector: site.passwordSelector,
          username: creds.username,
          password: creds.password,
          totpSelector: site.totpSelector,
          totpCode: totpCode,
        ),
      );
      final fill = _decode(fillRaw);
      if (fill['ok'] != true) {
        await _fail(l10n.arFillFailed('${fill['reason'] ?? l10n.unknownLabel}'));
        return ReauthOutcome.failed;
      }

      progress.value = ReauthProgress.submitting;
      final submitRaw = await controller.evaluateJavascript(
        source: JsScripts.submitLogin(
          submitSelector: site.submitSelector,
          passwordSelector: site.passwordSelector,
        ),
      );
      if (_decode(submitRaw)['ok'] != true) {
        await _fail(l10n.hrSubmitFailMsg);
        return ReauthOutcome.failed;
      }

      progress.value = ReauthProgress.verifying;
      if (!await _waitUntilLoggedIn(controller)) {
        await _fail(l10n.arStillOnLogin(verifyTimeout.inSeconds));
        return ReauthOutcome.failed;
      }

      await _cookieSync.syncFromWebView(site, controller: controller);
      _breaker.reset(site.id);
      await _sites.updateAuthStatus(site.id, AuthStatus.active);
      await _log(SessionEventType.reauthSuccess, l10n.arSuccessLog);
      return ReauthOutcome.success;
    } catch (e) {
      await _fail(l10n.arUnexpectedErr);
      return ReauthOutcome.failed;
    } finally {
      progress.value = ReauthProgress.idle;
      _running = false;
    }
  }

  // --- Internal ---

  Future<void> _fail(String message) async {
    await _log(SessionEventType.reauthFail, message);
    await _requireManual(message);
  }

  Future<void> _requireManual(String reason) async {
    await _sites.updateAuthStatus(site.id, AuthStatus.manualActionRequired);
    onManualActionRequired?.call(site.id, reason);
  }

  Future<void> _log(SessionEventType type, String message) async {
    try {
      await _logs?.add(siteId: site.id, type: type, message: message);
    } catch (_) {
      // Kegagalan pencatatan tidak boleh menghentikan pemulihan sesi.
    }
  }

  Uri get loginUri {
    final base = Uri.parse(site.baseUrl);
    final pattern = site.loginUrlPattern.trim();
    final abs = Uri.tryParse(pattern);
    if (abs != null && abs.hasScheme && abs.hasAuthority) return abs;
    if (pattern.startsWith('/')) return base.resolve(pattern);
    return base;
  }

  /// Pastikan form login tampil. Jika belum, muat ulang halaman login agar
  /// token CSRF segar dari server dipakai apa adanya.
  Future<bool> _ensureLoginForm(InAppWebViewController controller) async {
    final url = (await controller.getUrl())?.toString() ?? '';
    if (!matchesLoginUrl(url) || !await _hasPasswordField(controller)) {
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri.uri(loginUri)));
    }
    final deadline = DateTime.now().add(verifyTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await _hasPasswordField(controller)) return true;
      await Future<void>.delayed(pollInterval);
    }
    return false;
  }

  Future<bool> _hasPasswordField(InAppWebViewController controller) async {
    try {
      final r = await controller.evaluateJavascript(
        source: JsScripts.hasElement(site.passwordSelector),
      );
      return r == true || r == 'true';
    } catch (_) {
      return false;
    }
  }

  /// Berhasil bila URL tidak lagi cocok pola login dan input password hilang.
  Future<bool> _waitUntilLoggedIn(InAppWebViewController controller) async {
    final deadline = DateTime.now().add(verifyTimeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(pollInterval);
      try {
        final url = (await controller.getUrl())?.toString() ?? '';
        if (!matchesLoginUrl(url) && !await _hasPasswordField(controller)) {
          return true;
        }
      } catch (_) {
        // Konteks JS sedang berganti saat navigasi; coba lagi.
      }
    }
    return false;
  }

  String? _totpFor(String? secret) {
    if (secret == null || secret.trim().isEmpty) return null;
    if (site.totpSelector == null || site.totpSelector!.isEmpty) return null;
    try {
      return OTP.generateTOTPCodeString(
        secret.replaceAll(RegExp(r'\s'), '').toUpperCase(),
        _now(),
        length: 6,
        interval: 30,
        algorithm: Algorithm.SHA1,
        isGoogle: true,
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?> _decode(Object? raw) {
    try {
      if (raw is Map) return raw.cast<String, Object?>();
      if (raw is String) {
        final d = jsonDecode(raw);
        if (d is Map) return d.cast<String, Object?>();
      }
    } on FormatException {
      // jatuh ke hasil kosong
    }
    return const <String, Object?>{};
  }
}

