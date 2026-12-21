import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/security/circuit_breaker.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/totp_helper.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../data/models/site_credentials.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/web_notification_payload.dart';
import '../../engine/background/watchdog_service.dart';
import '../../engine/moodle/account_session_cleaner.dart';
import '../../engine/moodle/spada_avatar_helper.dart';
import '../../engine/moodle/spada_parser.dart';
import '../../engine/notifications/local_notification_service.dart';
import '../../engine/notifications/notification_router.dart';
import '../../engine/webview/auto_reauth_controller.dart';
import '../../engine/webview/cookie_sync_manager.dart';
import '../../engine/webview/js_scripts.dart';
import '../../engine/webview/origin_validator.dart';
import '../providers/app_providers.dart';
import '../providers/browser_session_provider.dart';
import '../providers/service_status_provider.dart';
import '../providers/site_list_provider.dart';
import '../providers/spada_session_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/credential_suggestion_bar.dart';
import '../widgets/reauth_overlay.dart';
import '../widgets/soft_components.dart';
import '../widgets/spada_sync_dialog.dart';
import 'courses_screen.dart';

/// Penampil web layar penuh untuk satu situs dengan sinkronisasi cookie dan
/// pemulihan sesi otomatis (auto-reauth).
class BrowserScreen extends ConsumerStatefulWidget {
  const BrowserScreen({
    super.key,
    required this.site,
    this.initialUrl,
    this.manualLoginMode = false,
    this.breaker,
    @visibleForTesting this.webContentBuilder,
  });

  final SiteProfile site;

  /// URL tujuan awal (mis. dari deep-link notifikasi). Divalidasi OriginValidator.
  final String? initialUrl;

  /// Bila true, halaman login dibuka untuk input manual pengguna tanpa
  /// auto-reauth yang otomatis men-submit kredensial Default sebelumnya.
  final bool manualLoginMode;

  /// Opsional untuk pengujian; jika null memakai breaker bersama Main Isolate.
  final CircuitBreaker? breaker;

  /// Pengganti konten WebView khusus widget test di host non-Android.
  final WidgetBuilder? webContentBuilder;

  static final CircuitBreaker _sharedBreaker = CircuitBreaker();
  static final Map<String, List<String>> _lastVisitedUrlsBySite =
      <String, List<String>>{};

  /// Breaker bersama di Main Isolate untuk mencegah loop auto-login gagal.
  static CircuitBreaker get sharedBreaker => _sharedBreaker;

  /// Mengambil & mengosongkan daftar URL SPADA yang dikunjungi selama
  /// sesi [BrowserScreen] terakhir untuk [siteId].
  static List<String> takeLastVisitedUrls(String siteId) =>
      _lastVisitedUrlsBySite.remove(siteId) ?? const <String>[];

  /// Khusus pengujian untuk membersihkan riwayat URL kunjungan terakhir.
  @visibleForTesting
  static void clearVisitedUrlsForTest() => _lastVisitedUrlsBySite.clear();

  /// Mengatur ulang breaker Main Isolate dan memberi tahu Background Isolate.
  static void resetCircuitBreaker(String siteId) {
    _sharedBreaker.reset(siteId);
    unawaited(WatchdogService.resetCircuitBreaker(siteId));
  }

  @override
  ConsumerState<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends ConsumerState<BrowserScreen>
    with WidgetsBindingObserver {
  InAppWebViewController? _controller;
  late final CookieSyncManager _cookieSync;
  late final OriginValidator _validator;
  late final CircuitBreaker _breaker;
  late final AutoReauthController _reauth;
  late final NotificationRouter _notifRouter;
  late final String _userAgent;
  late final String _startUrl;
  late final UnmodifiableListView<UserScript> _userScripts;
  bool _ready = false;

  SiteCredentials? _savedCredentials;
  List<({String siteName, SiteCredentials creds})> _otherVaultAccounts =
      const <({String siteName, SiteCredentials creds})>[];
  ({String username, String password})? _pendingCapture;
  bool _awaitingLoginResult = false;
  bool _showSavePrompt = false;
  bool _onLoginPage = false;
  bool _showSuggestionBar = false;
  bool _manualInputMode = false;
  bool _hadSessionOnEnter = false;
  String? _initialUserId;
  bool _authenticatedInVisit = false;
  bool _initialSyncTriggeredInVisit = false;
  bool _syncAfterLoginInProgress = false;
  String? _lastSubmittedUsername;
  int _guestRedirectAttempts = 0;
  String? _pendingPostLoginUrl;
  bool _exiting = false;
  bool _hasFirstPaint = false;
  bool _slowServerWarning = false;
  Timer? _slowLoadTimer;
  final Set<String> _visitedUrls = <String>{};

  SiteProfile get _site => widget.site;

  void _recordVisitedUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed == 'about:blank') return;
    if (!_validator.isAllowed(trimmed)) return;
    _visitedUrls.add(trimmed);
  }

  void _persistVisitedUrlsForReturn() {
    if (_visitedUrls.isEmpty) return;
    BrowserScreen._lastVisitedUrlsBySite[_site.id] =
        _visitedUrls.toList(growable: false);
  }

  String _loginHookScript() => JsScripts.loginInteractionHook(
        usernameSelector: _site.usernameSelector,
        passwordSelector: _site.passwordSelector,
        submitSelector: _site.submitSelector,
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cookieSync = ref.read(cookieSyncManagerProvider);
    _validator = OriginValidator.fromProfile(_site);
    _breaker = widget.breaker ?? BrowserScreen._sharedBreaker;
    _userAgent = UserAgentHelper.ensureValid(_site.userAgent);
    final candidate = widget.initialUrl?.trim();
    _startUrl = (candidate != null &&
            candidate.isNotEmpty &&
            _validator.isAllowed(candidate))
        ? candidate
        : _site.baseUrl;
    _recordVisitedUrl(_startUrl);
    _notifRouter = NotificationRouter(
      notificationLogs: ref.read(notificationLogRepositoryProvider),
      rules: ref.read(notificationRuleRepositoryProvider),
      dispatcher: LocalNotificationService.instance,
      sessionLogs: ref.read(sessionLogRepositoryProvider),
    );
    _reauth = AutoReauthController(
      site: _site,
      sites: ref.read(siteRepositoryProvider),
      cookieSync: _cookieSync,
      circuitBreaker: _breaker,
      logs: ref.read(sessionLogRepositoryProvider),
      onManualActionRequired: _onManualActionRequired,
    );
    _userScripts = UnmodifiableListView<UserScript>(
      <String>[
        ...JsScripts.documentStartScripts(),
        _loginHookScript(),
      ].map(
        (source) => UserScript(
          source: source,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      ),
    );
    unawaited(_prepare());
  }

  /// Suntik cookie brankas yang lebih baru dan muat info akun tersimpan.
  Future<void> _prepare() async {
    var manualLogout = false;
    try {
      final meta = await ref.read(siteRepositoryProvider).readSessionMeta(_site.id);
      _hadSessionOnEnter =
          (meta?['sesskey']?.toString().isNotEmpty ?? false);
      _initialUserId = meta?['userid']?.toString().trim();
      manualLogout = meta?['manualLogout'] == true;
    } catch (_) {}
    if (widget.manualLoginMode) {
      _manualInputMode = true;
    }
    if (widget.webContentBuilder == null) {
      if (widget.manualLoginMode || manualLogout) {
        try {
          final cm = CookieManager.instance();
          final baseUri = Uri.parse(_site.baseUrl);
          final webUri = WebUri(_site.baseUrl);
          final existingList = await cm.getCookies(url: webUri);
          for (final c in existingList) {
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
      } else {
        await _cookieSync.restoreToWebView(_site);
      }
    }
    await _refreshSavedCredentials();
    if (mounted) setState(() => _ready = true);
  }

  static const Set<String> _blockedTrackerHosts = <String>{
    'google-analytics.com',
    'www.google-analytics.com',
    'ssl.google-analytics.com',
    'googletagmanager.com',
    'www.googletagmanager.com',
    'doubleclick.net',
    'stats.g.doubleclick.net',
    'googlesyndication.com',
    'connect.facebook.net',
  };

  Future<void> _refreshSavedCredentials() async {
    final repo = ref.read(siteRepositoryProvider);
    try {
      final book = await repo.readCredentialsBook(_site.id);
      final current = book.selectedDefault ?? await repo.readCredentials(_site.id);
      final others = <({String siteName, SiteCredentials creds})>[];
      for (final item in book.items) {
        if (current != null && item.username == current.username) continue;
        others.add((siteName: _site.name, creds: item));
      }
      if (!mounted) return;
      setState(() {
        _savedCredentials = (current != null &&
                current.username.isNotEmpty &&
                current.password.isNotEmpty)
            ? current
            : null;
        _otherVaultAccounts = others;
      });
    } catch (_) {
      // Kredensial tidak terbaca; tetap izinkan login manual.
    }
  }

  bool _webViewTimersPaused = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      _slowLoadTimer?.cancel();
      _slowLoadTimer = null;
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _slowLoadTimer?.cancel();
      _slowLoadTimer = null;
      unawaited(_controller?.pause() ?? Future<void>.value());
      if (_controller != null && !_webViewTimersPaused) {
        _webViewTimersPaused = true;
        unawaited(_controller!.pauseTimers());
      }
      if (!_onLoginPage) {
        unawaited(_cookieSync.syncFromWebView(_site));
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_controller != null && _webViewTimersPaused) {
        _webViewTimersPaused = false;
        unawaited(_controller!.resumeTimers());
      }
      unawaited(_controller?.resume() ?? Future<void>.value());
      unawaited(_restoreFreshVaultCookiesOnResume());
    }
  }

  Future<void> _restoreFreshVaultCookiesOnResume() async {
    ref.read(secureVaultProvider).invalidateSiteCache(_site.id);
    final res = await _cookieSync.restoreToWebView(_site);
    if (!mounted) return;
    if (res == CookieSyncResult.restoredToWebView && _onLoginPage) {
      final target = _site.keepAliveUrl.isNotEmpty
          ? _site.keepAliveUrl
          : _site.baseUrl;
      await _controller?.loadUrl(urlRequest: URLRequest(url: WebUri(target)));
    }
  }

  void _startSlowLoadWatch() {
    _slowLoadTimer?.cancel();
    if (_hasFirstPaint) return;
    if (_slowServerWarning && mounted) {
      setState(() => _slowServerWarning = false);
    }
    _slowLoadTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && !_hasFirstPaint) {
        setState(() => _slowServerWarning = true);
      }
    });
  }

  void _markFirstPaint() {
    _slowLoadTimer?.cancel();
    if (!_hasFirstPaint || _slowServerWarning) {
      if (mounted) {
        setState(() {
          _hasFirstPaint = true;
          _slowServerWarning = false;
        });
      }
    }
  }

  String _friendlyLoadError(String raw) {
    final l10n = AppStrings.current;
    final upper = raw.toUpperCase();
    if (upper.contains('TIMED_OUT') || upper.contains('TIMEOUT')) {
      return l10n.spadaTimeoutError;
    }
    if (upper.contains('INTERNET_DISCONNECTED') ||
        upper.contains('NAME_NOT_RESOLVED') ||
        upper.contains('ADDRESS_UNREACHABLE')) {
      return l10n.spadaUnreachableError;
    }
    if (upper.contains('CONNECTION_REFUSED') ||
        upper.contains('CONNECTION_RESET') ||
        upper.contains('CONNECTION_CLOSED')) {
      return l10n.spadaResetError;
    }
    return l10n.failedLoadPage(raw);
  }

  void _retryLoad() {
    _slowLoadTimer?.cancel();
    ref.read(browserSessionProvider(_site.id).notifier).clearError();
    if (mounted) {
      setState(() {
        _slowServerWarning = false;
      });
    }
    _startSlowLoadWatch();
    final c = _controller;
    if (c == null) return;
    if (!_hasFirstPaint) {
      unawaited(c.loadUrl(urlRequest: URLRequest(url: WebUri(_startUrl))));
    } else {
      unawaited(c.reload());
    }
  }

  @override
  void dispose() {
    _persistVisitedUrlsForReturn();
    _slowLoadTimer?.cancel();
    if (_controller != null && _webViewTimersPaused) {
      _webViewTimersPaused = false;
      unawaited(_controller!.resumeTimers());
    }
    WidgetsBinding.instance.removeObserver(this);
    _reauth.dispose();
    // Simpan cookie terakhir hanya jika bukan di halaman login agar cookie valid
    // dari background isolate tidak tertimpa cookie tamu.
    if (!_onLoginPage && !_exiting && widget.webContentBuilder == null) {
      unawaited(_cookieSync.syncFromWebView(_site));
    }
    super.dispose();
  }

  void _onManualActionRequired(String siteId, String reason) {
    // Jangan memicu notifikasi push mendesak ketika pengguna sudah berada
    // aktif di dalam WebView; cukup tampilkan banner status dan izinkan input manual.
    unawaited(LocalNotificationService.instance.cancelManualActionRequired(_site.id));
    if (!mounted) return;
    setState(() => _manualInputMode = true);
    ref
        .read(browserSessionProvider(_site.id).notifier)
        .failed(AppStrings.current.manualLoginNeeded(reason));
    unawaited(ref.read(siteListProvider.notifier).refresh());
  }

  Future<void> _handleWebNotification(List<dynamic> args) async {
    if (_site.notificationMode == NotificationMode.disabled) return;
    if (args.isEmpty || args.first is! Map) return;
    final map = (args.first as Map).cast<String, Object?>();
    if (!_validator.isAllowed(map['origin'] as String?)) return;

    final tag = map['tag']?.toString();
    final source = tag == 'dom_observer'
        ? NotificationSource.dom
        : NotificationSource.jsApi;
    final rawTarget = map['targetUrl']?.toString();
    final targetUrl = (rawTarget != null && _validator.isAllowed(rawTarget))
        ? rawTarget
        : _site.baseUrl;

    final payload = WebNotificationPayload(
      siteId: _site.id,
      source: source,
      externalId: map['externalId']?.toString(),
      title: (map['title']?.toString() ?? '').trim(),
      body: (map['body']?.toString() ?? '').trim(),
      targetUrl: targetUrl,
      tag: tag,
      receivedAt: (map['timestamp'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
    await _notifRouter.route(payload, siteName: _site.name);
  }

  Future<void> _handleAuthExpired(List<dynamic> args) async {
    if (args.isEmpty || args.first is! Map) return;
    final map = (args.first as Map).cast<String, Object?>();
    if (!_validator.isAllowed(map['origin'] as String?)) return;
    final c = _controller;
    if (!mounted || c == null || _reauth.isRunning) return;
    if (_breaker.stateOf(_site.id) == CircuitState.open) {
      _onManualActionRequired(_site.id, 'circuit_open');
      return;
    }
    final outcome = await _reauth.onAuthExpired(c);
    if (!mounted) return;
    if (outcome == ReauthOutcome.success) {
      ref.read(browserSessionProvider(_site.id).notifier).clearError();
    }
    unawaited(ref.read(siteListProvider.notifier).refresh());
  }

  void _handleLoginSubmitted(List<dynamic> args) {
    if (_reauth.isRunning) return;
    if (args.isEmpty || args.first is! Map) return;
    final map = (args.first as Map).cast<String, Object?>();
    if (!_validator.isAllowed(map['origin'] as String?)) return;
    final username = (map['username']?.toString() ?? '').trim();
    final password = map['password']?.toString() ?? '';
    if (username.isEmpty || password.isEmpty) return;

    _lastSubmittedUsername = username;
    _pendingCapture = (username: username, password: password);
    _awaitingLoginResult = true;
  }

  void _handleLoginFieldFocused(List<dynamic> args) {
    if (_reauth.isRunning) return;
    if (args.isEmpty || args.first is! Map) return;
    final map = (args.first as Map).cast<String, Object?>();
    if (!_validator.isAllowed(map['origin'] as String?)) return;
    if (!mounted) return;
    setState(() {
      _onLoginPage = true;
      _showSuggestionBar = true;
    });
  }

  Future<void> _fillFromVault(
    SiteCredentials creds, {
    required bool submit,
    bool captureIfDifferent = false,
  }) async {
    final c = _controller;
    if (c == null) return;
    final totp = (_site.totpSelector != null && _site.totpSelector!.isNotEmpty)
        ? TotpHelper.generateCode(creds.totpSecret)
        : null;
    await c.evaluateJavascript(
      source: JsScripts.autoFill(
        usernameSelector: _site.usernameSelector,
        passwordSelector: _site.passwordSelector,
        username: creds.username,
        password: creds.password,
        totpSelector: _site.totpSelector,
        totpCode: totp,
      ),
    );
    if (!submit) return;

    _lastSubmittedUsername = creds.username.trim();
    _pendingCapture = (username: creds.username, password: creds.password);
    _awaitingLoginResult = true;
    // Biarkan mode input manual tetap aktif setelah satu klik "Isi & Masuk"
    // agar WebView tidak terjebak loop ReauthOverlay jika server menolak sandi.
    _manualInputMode = true;
    _breaker.reset(_site.id);
    unawaited(WatchdogService.resetCircuitBreaker(_site.id));
    await c.evaluateJavascript(
      source: JsScripts.submitLogin(
        submitSelector: _site.submitSelector,
        passwordSelector: _site.passwordSelector,
      ),
    );
  }

  Future<void> _pickAccountFromVault() async {
    if (_otherVaultAccounts.isEmpty || !mounted) return;
    final chosen = await showModalBottomSheet<SiteCredentials>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(ctx.l10n.pickVaultAccountTitle),
              subtitle: Text(ctx.l10n.passwordHiddenNote),
            ),
            const Divider(height: 1),
            for (final entry in _otherVaultAccounts)
              ListTile(
                leading: const AppSvgIcon(AppIcons.key, size: 20),
                title: Text(entry.creds.username),
                subtitle: Text(ctx.l10n.fromSiteLabel(entry.siteName)),
                onTap: () => Navigator.pop(ctx, entry.creds),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await _fillFromVault(chosen, submit: false, captureIfDifferent: true);
    setState(() {
      _pendingCapture = (username: chosen.username, password: chosen.password);
      _awaitingLoginResult = true;
    });
  }

  Future<void> _savePendingCredentials({
    String? displayName,
    bool silent = false,
  }) async {
    final pending = _pendingCapture;
    if (pending == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(siteRepositoryProvider);
    final pendingUser = pending.username.trim();
    final sameAsCurrent = _savedCredentials?.username.trim() == pendingUser;
    final creds = SiteCredentials(
      username: pendingUser,
      password: pending.password,
      displayName: (displayName != null && displayName.trim().isNotEmpty)
          ? displayName.trim()
          : (sameAsCurrent ? _savedCredentials?.displayName : null),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await repo.upsertCredentialAccount(_site.id, creds, makeDefault: true);
    _breaker.reset(_site.id);
    unawaited(WatchdogService.resetCircuitBreaker(_site.id));
    final meta = await repo.readSessionMeta(_site.id) ?? <String, dynamic>{};
    final prevUser = meta['username']?.toString().trim();
    final switchedAccount =
        (prevUser != null && prevUser.isNotEmpty && prevUser != pendingUser) ||
            meta['manualLogout'] == true;
    if (switchedAccount) {
      // Bersihkan seluruh data akademik, notifikasi, avatar, dan metadata akun
      // lama tanpa menghapus cookie WebView sesi baru yang baru saja login.
      await AccountSessionCleaner.clearAccountData(
        site: _site,
        sites: repo,
        academic: ref.read(academicRepositoryProvider),
        notificationLogs: ref.read(notificationLogRepositoryProvider),
        notificationInbox: ref.read(notificationInboxRepositoryProvider),
        sessionLogs: ref.read(sessionLogRepositoryProvider),
        vault: ref.read(secureVaultProvider),
        clearCookies: false,
        clearWebViewCookies: false,
        nextUsername: creds.username,
      );
      invalidateSpadaAcademicProviders(ref, _site.id);
    }
    final refreshedMeta =
        await repo.readSessionMeta(_site.id) ?? <String, dynamic>{};
    final nextMeta = <String, dynamic>{...refreshedMeta};
    nextMeta['username'] = creds.username;
    if (creds.displayName != null && creds.displayName!.isNotEmpty) {
      nextMeta['displayName'] = creds.displayName;
    }
    nextMeta['manualLogout'] = false;
    nextMeta['reauthAttempts'] = <int>[];
    await repo.saveSessionMeta(_site.id, nextMeta);
    await repo.updateAuthStatus(_site.id, AuthStatus.active);
    unawaited(
      LocalNotificationService.instance.cancelManualActionRequired(_site.id),
    );
    await ref.read(siteListProvider.notifier).refresh();
    ref.invalidate(spadaSiteProvider);
    ref.invalidate(spadaAccountProvider);
    if (!mounted) return;
    setState(() {
      _savedCredentials = creds;
      _pendingCapture = null;
      _showSavePrompt = false;
    });
    if (!silent && messenger != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            AppStrings.current.credSavedAutoSnack(_site.name),
          ),
        ),
      );
    }
  }

  Future<void> _onPageLoaded(InAppWebViewController c, WebUri? url) async {
    final urlStr = url?.toString();
    ref.read(browserSessionProvider(_site.id).notifier).loadFinished(urlStr);
    if (ref.read(browserSessionProvider(_site.id)).errorMessage != null) {
      _slowLoadTimer?.cancel();
      return;
    }
    if (urlStr != null && urlStr != 'about:blank') {
      _markFirstPaint();
    }
    if (urlStr == null || !_validator.isAllowed(urlStr)) return;
    _recordVisitedUrl(urlStr);

    // Pastikan skrip anti-idle, hook 401, override Notification, dan hook login
    // terpasang meski fitur DOCUMENT_START_SCRIPT tidak didukung perangkat.
    for (final s in JsScripts.documentStartScripts()) {
      await c.evaluateJavascript(source: s);
    }
    await c.evaluateJavascript(source: _loginHookScript());
    if (_site.notificationMode == NotificationMode.domObserver) {
      final sel = _site.notificationDomSelector?.trim();
      if (sel != null && sel.isNotEmpty) {
        await c.evaluateJavascript(source: JsScripts.domObserver(selector: sel));
      }
    }

    if (_reauth.isRunning) return;

    if (await _reauth.isLoginPage(c)) {
      if (_awaitingLoginResult) {
        _pendingCapture = null;
        _awaitingLoginResult = false;
      }
      if (mounted) {
        setState(() {
          _onLoginPage = true;
          _showSuggestionBar = true;
          _showSavePrompt = false;
        });
      }

      if (_savedCredentials == null || _manualInputMode) {
        return;
      }
      if (_breaker.stateOf(_site.id) == CircuitState.open) {
        _onManualActionRequired(_site.id, 'circuit_open');
        return;
      }
      final outcome = await _reauth.reauthenticate(c);
      if (mounted) {
        if (outcome == ReauthOutcome.success) {
          ref.read(browserSessionProvider(_site.id).notifier).clearError();
        } else {
          // Hentikan auto-submit berulang saat login gagal agar pengguna bebas
          // mengetik ulang kredensial atau berpindah akun di WebView.
          setState(() => _manualInputMode = true);
        }
        unawaited(ref.read(siteListProvider.notifier).refresh());
      }
      return;
    }

    // Jika SPADA terbuka dalam keadaan tamu/belum masuk (mis. mendarat di beranda
    // SPADA yang hanya menampilkan tautan `Masuk` tanpa form password), langsung
    // arahkan ke halaman form login agar auto-login berjalan tanpa klik manual.
    if (SpadaParser.isMoodleSite(_site)) {
      final guestLoginUrl = await _reauth.detectGuestLoginUrl(c);
      if (guestLoginUrl != null && guestLoginUrl.isNotEmpty) {
        if (mounted) {
          setState(() {
            _onLoginPage = false;
            _showSuggestionBar = false;
            _showSavePrompt = false;
          });
        }
        if (!_exiting && _guestRedirectAttempts < 2) {
          if (_savedCredentials != null &&
              !_manualInputMode &&
              !widget.manualLoginMode &&
              _breaker.stateOf(_site.id) == CircuitState.open) {
            _onManualActionRequired(_site.id, 'circuit_open');
            return;
          }
          if (!_reauth.matchesLoginUrl(urlStr)) {
            _pendingPostLoginUrl ??= urlStr;
          }
          _guestRedirectAttempts++;
          final targetLogin = _validator.isAllowed(guestLoginUrl)
              ? guestLoginUrl
              : _reauth.loginUri.toString();
          await c.loadUrl(urlRequest: URLRequest(url: WebUri(targetLogin)));
        }
        return;
      }
    }

    _guestRedirectAttempts = 0;

    // Halaman terautentikasi terbuka: simpan otomatis kredensial login manual
    // serta pastikan Default & isolasi data akun selalu mutakhir.
    if (mounted) {
      final capturedReady = _awaitingLoginResult && _pendingCapture != null;
      _awaitingLoginResult = false;
      setState(() {
        _onLoginPage = false;
        _showSuggestionBar = false;
        _manualInputMode = false;
        _showSavePrompt = false;
      });
      if (capturedReady) {
        await _savePendingCredentials(silent: true);
      }
    }

    await _sync();
    unawaited(
      LocalNotificationService.instance.cancelManualActionRequired(_site.id),
    );
    if (SpadaParser.isMoodleSite(_site)) {
      await _captureMoodleSessionMeta(c);
    }
    final pendingTarget = _pendingPostLoginUrl;
    if (pendingTarget != null && !_exiting) {
      _pendingPostLoginUrl = null;
      final destUri = Uri.tryParse(pendingTarget);
      final curUri = Uri.tryParse(urlStr);
      if (destUri != null &&
          curUri != null &&
          destUri.path.isNotEmpty &&
          destUri.path != '/' &&
          destUri.path != '/my/' &&
          destUri.toString() != curUri.toString() &&
          _validator.isAllowed(pendingTarget)) {
        await c.loadUrl(urlRequest: URLRequest(url: WebUri(pendingTarget)));
        return;
      }
    }
    if (_breaker.stateOf(_site.id) == CircuitState.open ||
        _breaker.attemptsInWindow(_site.id) > 0 ||
        _site.authStatus != AuthStatus.active) {
      _breaker.reset(_site.id);
      unawaited(WatchdogService.resetCircuitBreaker(_site.id));
      await ref
          .read(siteRepositoryProvider)
          .updateAuthStatus(_site.id, AuthStatus.active);
      if (mounted) {
        ref.read(browserSessionProvider(_site.id).notifier).clearError();
        await ref.read(siteListProvider.notifier).refresh();
        ref.invalidate(spadaSiteProvider);
        ref.invalidate(spadaAccountProvider);
      }
    }
    try {
      final repo = ref.read(siteRepositoryProvider);
      final meta = await repo.readSessionMeta(_site.id) ?? <String, dynamic>{};
      final activeUsername = (_lastSubmittedUsername != null &&
              _lastSubmittedUsername!.isNotEmpty)
          ? _lastSubmittedUsername
          : (meta['username']?.toString().trim().isNotEmpty == true
              ? meta['username']?.toString().trim()
              : _savedCredentials?.username.trim());
      await repo.saveSessionMeta(_site.id, <String, dynamic>{
        ...meta,
        if (activeUsername != null && activeUsername.isNotEmpty)
          'username': activeUsername,
        'manualLogout': false,
        'reauthAttempts': <int>[],
        'lastKeepAliveAt': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {}
    if (_authenticatedInVisit) {
      final triggeredPopup = await _maybeSyncAfterLogin();
      if (!triggeredPopup && !_exiting) {
        unawaited(
          ref.read(serviceStatusProvider.notifier).reloadSitesIfRunning(),
        );
      }
    }
  }

  Future<void> _captureMoodleSessionMeta(InAppWebViewController c) async {
    try {
      final raw = await c.evaluateJavascript(
        source:
            "(function(){ var s = (window.M && window.M.cfg && window.M.cfg.sesskey) || null; if (!s) { var inp = document.querySelector('input[name=\"sesskey\"]'); if (inp) s = inp.value || null; } if (!s) { var link = document.querySelector('a[href*=\"sesskey=\"]'); if (link && link.href) { var m = link.href.match(/[?&]sesskey=([^&]+)/); if (m) s = decodeURIComponent(m[1]); } } var el = document.getElementById('nav-notification-popover-container'); var u = el ? el.getAttribute('data-userid') : null; if (!u && window.M && window.M.cfg && window.M.cfg.userId) u = String(window.M.cfg.userId); var nEl = document.querySelector('.usertext, .usermenu .userbutton, [data-userid] .usertext'); var n = nEl ? nEl.textContent.trim() : null; var pic = document.querySelector('img.userpicture, .usermenu img, [data-userid] img'); var pSrc = (pic && !pic.classList.contains('defaultuserpic')) ? (pic.currentSrc || pic.src || null) : null; var logged = Boolean(s || document.querySelector('.usermenu .userbutton, a[href*=\"logout.php\"], #nav-notification-popover-container')); return {sesskey: s, userid: u, displayName: n, avatarUrl: pSrc, loggedIn: logged}; })()",
      );
      if (raw is Map) {
        final sesskey = raw['sesskey']?.toString();
        final userid = raw['userid']?.toString();
        final displayName = raw['displayName']?.toString().trim();
        final avatarUrl = SpadaAvatarHelper.normalizeHighResAvatarUrl(
          raw['avatarUrl']?.toString(),
          baseUrl: _site.baseUrl,
        );
        final isDomLoggedIn = raw['loggedIn'] == true;
        if ((sesskey != null && sesskey.isNotEmpty) || isDomLoggedIn) {
          _authenticatedInVisit = true;
          if (userid != null &&
              userid.isNotEmpty &&
              _initialUserId != null &&
              _initialUserId!.isNotEmpty &&
              userid != _initialUserId) {
            _hadSessionOnEnter = false;
          }
          final repo = ref.read(siteRepositoryProvider);
          final existing = await repo.readSessionMeta(_site.id);
          await repo.saveSessionMeta(_site.id, <String, dynamic>{
            if (existing != null) ...existing,
            if (sesskey != null && sesskey.isNotEmpty) 'sesskey': sesskey,
            if (userid != null && userid.isNotEmpty) 'userid': userid,
            if (displayName != null && displayName.isNotEmpty)
              'displayName': displayName,
            if (avatarUrl != null && avatarUrl.isNotEmpty)
              'avatarUrl': avatarUrl,
            if (_lastSubmittedUsername != null &&
                _lastSubmittedUsername!.isNotEmpty)
              'username': _lastSubmittedUsername,
            'avatarChecked': true,
            'manualLogout': false,
            'reauthAttempts': <int>[],
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          });
          final sessionOwner = (_lastSubmittedUsername != null &&
                  _lastSubmittedUsername!.isNotEmpty)
              ? _lastSubmittedUsername
              : existing?['username']?.toString().trim();
          final targetAttachUser =
              (sessionOwner != null && sessionOwner.isNotEmpty)
                  ? sessionOwner
                  : _savedCredentials?.username.trim();
          if (displayName != null &&
              displayName.isNotEmpty &&
              targetAttachUser != null &&
              targetAttachUser.isNotEmpty) {
            await repo.attachDisplayNameToCredential(
              _site.id,
              targetAttachUser,
              displayName,
            );
          }
          if (avatarUrl != null && avatarUrl.isNotEmpty) {
            unawaited(
              SpadaAvatarHelper.syncAvatarToLocalCache(
                site: _site,
                sites: repo,
                avatarUrl: avatarUrl,
              ).then((cachedPath) {
                if (cachedPath != null && mounted) {
                  ref.invalidate(spadaAccountProvider);
                }
              }),
            );
          }
          if (!mounted) return;
          ref.invalidate(spadaSiteProvider);
          ref.invalidate(spadaAccountProvider);
        }
      }
    } catch (_) {}
  }

  Future<CookieSyncResult> _sync() async {
    final notifier = ref.read(browserSessionProvider(_site.id).notifier);
    notifier.syncStarted();
    final result = await _cookieSync.syncFromWebView(
      _site,
      controller: _controller,
    );
    if (mounted) notifier.syncFinished(result);
    return result;
  }

  Future<void> _forceSync() async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await _sync();
    if (!mounted) return;
    final l10n = AppStrings.current;
    final text = switch (result) {
      CookieSyncResult.savedToVault => l10n.cookieSyncedSnack,
      CookieSyncResult.nothingToSync => l10n.cookieNoneSnack,
      CookieSyncResult.failed => l10n.cookieFailedSnack,
      _ => l10n.cookieUpToDateSnack,
    };
    messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<bool> _maybeSyncAfterLogin() async {
    if (!mounted ||
        !SpadaParser.isMoodleSite(_site) ||
        !_authenticatedInVisit ||
        _initialSyncTriggeredInVisit ||
        _syncAfterLoginInProgress ||
        _showSavePrompt ||
        _exiting) {
      return false;
    }
    _syncAfterLoginInProgress = true;
    try {
      var hasCourses = false;
      try {
        final courses = await ref
            .read(academicRepositoryProvider)
            .getCoursesBySite(_site.id, currentSemesterOnly: false);
        hasCourses = courses.isNotEmpty;
      } catch (_) {}

      if (_hadSessionOnEnter && !widget.manualLoginMode && hasCourses) {
        return false;
      }
      if (!mounted || _exiting) return false;

      _initialSyncTriggeredInVisit = true;
      await runSpadaSyncWithDialog(
        context: context,
        ref: ref,
        site: _site,
        forceFullScan: true,
        triggerReason: AppStrings.current.spadaConnectedSnack,
        onExitToApp: _exitToApp,
      );
      if (mounted) {
        await ref.read(siteListProvider.notifier).refresh();
        ref.invalidate(spadaSiteProvider);
        ref.invalidate(spadaAccountProvider);
      }
      return true;
    } finally {
      _syncAfterLoginInProgress = false;
    }
  }

  Future<void> _exitToApp() async {
    if (_exiting) return;
    _exiting = true;
    if (widget.webContentBuilder == null && _controller != null) {
      try {
        final activeUrl = await _controller!
            .getUrl()
            .timeout(const Duration(milliseconds: 300));
        _recordVisitedUrl(activeUrl?.toString());
      } catch (_) {}
    }
    _persistVisitedUrlsForReturn();
    if (!_onLoginPage &&
        _controller != null &&
        widget.webContentBuilder == null) {
      try {
        await _cookieSync
            .syncFromWebView(_site, controller: _controller)
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (_authenticatedInVisit && mounted) {
      unawaited(ref.read(siteListProvider.notifier).refresh());
      ref.invalidate(spadaSiteProvider);
      ref.invalidate(spadaAccountProvider);
      invalidateSpadaWidgets(ref.container, _site.id);
    }
    if (mounted) {
      Navigator.of(context).pop(_authenticatedInVisit);
    }
  }

  Future<void> _handleSystemBack() async {
    final ctrl = _controller;
    if (ctrl != null) {
      try {
        if (await ctrl.canGoBack()) {
          await ctrl.goBack();
          return;
        }
      } catch (_) {
        // Fallback keluar ke aplikasi jika controller belum siap/disposed.
      }
    }
    await _exitToApp();
  }

  InAppWebViewSettings _buildWebViewSettings(bool isDark) =>
      InAppWebViewSettings(
        userAgent: _userAgent,
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        cacheEnabled: true,
        cacheMode: widget.manualLoginMode
            ? CacheMode.LOAD_NO_CACHE
            : CacheMode.LOAD_DEFAULT,
        thirdPartyCookiesEnabled: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
        supportZoom: false,
        algorithmicDarkeningAllowed: isDark,
        forceDark: isDark ? ForceDark.ON : ForceDark.OFF,
        forceDarkStrategy:
            ForceDarkStrategy.PREFER_WEB_THEME_OVER_USER_AGENT_DARKENING,
      );

  Future<void> _syncLiveWebViewTheme(bool isDark) async {
    final ctrl = _controller;
    if (ctrl == null || widget.webContentBuilder != null) return;
    try {
      await ctrl.setSettings(settings: _buildWebViewSettings(isDark));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ThemeMode>(themeModeProvider, (prev, next) {
      if (prev != next) {
        unawaited(_syncLiveWebViewTheme(next == ThemeMode.dark));
      }
    });
    final p = context.palette;
    final session = ref.watch(browserSessionProvider(_site.id));
    final host = Uri.tryParse(session.currentUrl ?? _site.baseUrl)?.host ?? '';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleSystemBack());
      },
      child: Scaffold(
        backgroundColor: p.bgCanvas,
        appBar: AppBar(
          backgroundColor: p.surfaceCard,
          foregroundColor: p.textPrimary,
          leading: IconButton(
            tooltip: context.l10n.backToAppTooltip,
            icon: AppSvgIcon(AppIcons.back, size: 22, color: p.textPrimary),
            onPressed: _exitToApp,
          ),
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _site.name,
                style: AppTextStyles.cardTitle.copyWith(
                  fontSize: 15.5,
                  color: p.textPrimary,
                ),
              ),
              Text(
                host,
                style: AppTextStyles.caption.copyWith(color: p.textSecondary),
              ),
            ],
          ),
          actions: [
            if (SpadaParser.isMoodleSite(_site))
              IconButton(
                tooltip: context.l10n.priorityDeadlines,
                icon: AppSvgIcon(
                  AppIcons.assignment,
                  size: 20,
                  color: p.textPrimary,
                ),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CoursesScreen(site: _site),
                  ),
                ),
              ),
            IconButton(
              tooltip: context.l10n.reloadTitle,
              icon: AppSvgIcon(AppIcons.sync, size: 20, color: p.textPrimary),
              onPressed: _retryLoad,
            ),
            session.isSyncingCookies
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: context.l10n.syncCookieNowTooltip,
                    icon: AppSvgIcon(
                      AppIcons.shield,
                      size: 20,
                      color: p.accentBlueFg,
                    ),
                    onPressed: _forceSync,
                  ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(3),
            child: session.isLoading
                ? LinearProgressIndicator(
                    value: session.progress > 0 ? session.progress : null,
                    minHeight: 3,
                    color: p.accentBlueFg,
                    backgroundColor: p.trackEmpty,
                  )
                : const SizedBox(height: 3),
          ),
        ),
        body: !_ready
            ? const Center(child: CircularProgressIndicator())
            : Stack(
                children: [
                  Column(
                    children: [
                      if (session.errorMessage != null &&
                          (_hasFirstPaint || widget.webContentBuilder != null))
                        MaterialBanner(
                          content: Text(session.errorMessage!),
                          actions: [
                            if (_breaker.stateOf(_site.id) == CircuitState.open)
                              TextButton(
                                onPressed: () {
                                  _breaker.reset(_site.id);
                                  unawaited(
                                    WatchdogService.resetCircuitBreaker(_site.id),
                                  );
                                  _retryLoad();
                                },
                                child: Text(context.l10n.resetAutoLoginTooltip),
                              ),
                            TextButton(
                              onPressed: _retryLoad,
                              child: Text(context.l10n.retry),
                            ),
                          ],
                        ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            widget.webContentBuilder != null
                                ? widget.webContentBuilder!(context)
                                : InAppWebView(
                              initialUrlRequest:
                                  URLRequest(url: WebUri(_startUrl)),
                              initialUserScripts: _userScripts,
                              initialSettings:
                                  _buildWebViewSettings(p.isDark),
                              shouldInterceptRequest: (c, request) async {
                                final host = request.url.host.toLowerCase();
                                if (_blockedTrackerHosts.contains(host)) {
                                  return WebResourceResponse(
                                    contentType: 'text/plain',
                                    contentEncoding: 'utf-8',
                                    statusCode: 200,
                                    reasonPhrase: 'Blocked',
                                    data: Uint8List(0),
                                  );
                                }
                                return null;
                              },
                              onWebViewCreated: (c) {
                                _controller = c;
                                _startSlowLoadWatch();
                                c.addJavaScriptHandler(
                                  handlerName: JsScripts.authExpiredHandler,
                                  callback: _handleAuthExpired,
                                );
                                c.addJavaScriptHandler(
                                  handlerName: JsScripts.webNotificationHandler,
                                  callback: _handleWebNotification,
                                );
                                c.addJavaScriptHandler(
                                  handlerName: JsScripts.loginCaptureHandler,
                                  callback: _handleLoginSubmitted,
                                );
                                c.addJavaScriptHandler(
                                  handlerName: JsScripts.loginFocusHandler,
                                  callback: _handleLoginFieldFocused,
                                );
                              },
                              onLoadStart: (c, url) {
                                _startSlowLoadWatch();
                                final u = url?.toString();
                                _recordVisitedUrl(u);
                                ref
                                    .read(browserSessionProvider(_site.id)
                                        .notifier)
                                    .loadStarted(u);
                              },
                              onUpdateVisitedHistory: (c, url, isReload) {
                                _recordVisitedUrl(url?.toString());
                              },
                              onPageCommitVisible: (c, url) {
                                final u = url?.toString();
                                if (u != null &&
                                    u != 'about:blank' &&
                                    ref
                                            .read(
                                                browserSessionProvider(_site.id))
                                            .errorMessage ==
                                        null) {
                                  _markFirstPaint();
                                }
                              },
                              onProgressChanged: (c, p) {
                                ref
                                    .read(browserSessionProvider(_site.id)
                                        .notifier)
                                    .progressChanged(p);
                              },
                              onLoadStop: _onPageLoaded,
                              onReceivedError: (c, request, error) {
                                if (request.isForMainFrame ?? false) {
                                  _slowLoadTimer?.cancel();
                                  ref
                                      .read(browserSessionProvider(_site.id)
                                          .notifier)
                                      .failed(
                                        _friendlyLoadError(error.description),
                                      );
                                }
                              },
                              onReceivedHttpError: (c, request, response) {
                                final code = response.statusCode ?? 0;
                                if ((request.isForMainFrame ?? false) &&
                                    code >= 400) {
                                  _slowLoadTimer?.cancel();
                                  ref
                                      .read(browserSessionProvider(_site.id)
                                          .notifier)
                                      .failed(
                                        code >= 500
                                            ? AppStrings.current
                                                .spadaServerHttpError(code)
                                            : AppStrings.current
                                                .serverHttpError(code),
                                      );
                                }
                              },
                              onReceivedServerTrustAuthRequest: (c, challenge) =>
                                  TlsTrustHelper.handleServerTrustAuthRequest(
                                validator: _validator,
                                challenge: challenge,
                                onRejected: (host, code) {
                                  if (!mounted) return;
                                  _slowLoadTimer?.cancel();
                                  ref
                                      .read(browserSessionProvider(_site.id)
                                          .notifier)
                                      .failed(
                                        AppStrings.current.invalidTlsCert(
                                          host,
                                          '${code?.toValue() ?? 'untrusted'}',
                                        ),
                                      );
                                },
                              ),
                            ),
                            if (widget.webContentBuilder == null &&
                                !_hasFirstPaint)
                              _BrowserInitialCover(
                                errorMessage: session.errorMessage,
                                slowServerWarning: _slowServerWarning,
                                onRetry: _retryLoad,
                                onExit: _exitToApp,
                              ),
                          ],
                        ),
                      ),
                      CredentialSuggestionBar(
                        siteName: _site.name,
                        showSavePrompt: _showSavePrompt,
                        pendingUsername: _pendingCapture?.username,
                        isUpdatingExisting: _savedCredentials != null,
                        showSuggestion: _onLoginPage && _showSuggestionBar,
                        savedUsername: _savedCredentials?.username,
                        hasOtherAccounts: _otherVaultAccounts.isNotEmpty,
                        onSave: _savePendingCredentials,
                          onDismissSave: () {
                          setState(() {
                            _showSavePrompt = false;
                            _pendingCapture = null;
                          });
                          unawaited(_maybeSyncAfterLogin());
                        },
                        onFillOnly: _savedCredentials == null
                            ? null
                            : () {
                                _manualInputMode = true;
                                unawaited(
                                  _fillFromVault(_savedCredentials!, submit: false),
                                );
                              },
                        onFillAndSubmit: _savedCredentials == null
                            ? null
                            : () => unawaited(
                                  _fillFromVault(_savedCredentials!, submit: true),
                                ),
                        onPickFromVault: _pickAccountFromVault,
                        onDismissSuggestion: () => setState(() {
                          _showSuggestionBar = false;
                          _manualInputMode = true;
                        }),
                      ),
                    ],
                  ),
                  ReauthOverlay(progress: _reauth.progress),
                ],
              ),
      ),
    );
  }
}

/// Penutup halus di atas SurfaceView WebView sebelum halaman pertama berhasil
/// dirender, mencegah tampilan blank hitam saat server SPADA lambat atau timeout.
class _BrowserInitialCover extends StatelessWidget {
  const _BrowserInitialCover({
    required this.errorMessage,
    required this.slowServerWarning,
    required this.onRetry,
    required this.onExit,
  });

  final String? errorMessage;
  final bool slowServerWarning;
  final VoidCallback onRetry;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasError = errorMessage != null && errorMessage!.isNotEmpty;

    return ColoredBox(
      color: p.bgCanvas,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: SoftCard(
              elevated: true,
              radius: AppRadii.cardRound,
              padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasError) ...[
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: p.warningBg,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: AppSvgIcon(
                        AppIcons.warning,
                        size: 28,
                        color: p.warningFg,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      context.l10n.failedConnectSpadaTitle,
                      textAlign: TextAlign.center,
                      style: AppTextStyles.sectionHeading.copyWith(
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      errorMessage!,
                      textAlign: TextAlign.center,
                      style: AppTextStyles.bodyMedium.copyWith(
                        color: p.textSecondary,
                      ),
                    ),
                  ] else ...[
                    SizedBox(
                      width: 34,
                      height: 34,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: p.accentBlueFg,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      slowServerWarning
                          ? context.l10n.spadaSlowNotResponding
                          : context.l10n.connectingSpada,
                      textAlign: TextAlign.center,
                      style: AppTextStyles.cardTitle.copyWith(
                        fontSize: 16,
                        color: p.textPrimary,
                      ),
                    ),
                    if (slowServerWarning) ...[
                      const SizedBox(height: 8),
                      Text(
                        context.l10n.spadaSlowDesc,
                        textAlign: TextAlign.center,
                        style: AppTextStyles.caption.copyWith(
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ],
                  if (hasError || slowServerWarning) ...[
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: PrimaryGradientButton(
                        label: context.l10n.retryTitle,
                        icon: AppIcons.sync,
                        onPressed: onRetry,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: onExit,
                        child: Text(context.l10n.backToAppBtn),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

