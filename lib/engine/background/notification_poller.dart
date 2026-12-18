import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/security/log_sanitizer.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/synced_cookie.dart';
import '../../data/models/web_notification_payload.dart';
import '../../data/repositories/site_repository.dart';
import '../moodle/moodle_mobile_ws_client.dart';
import '../moodle/spada_parser.dart';
import '../notifications/notification_router.dart';
import '../notifications/spada_notification_combiner.dart';

/// Hasil satu siklus polling REST.
class PollOutcome {
  const PollOutcome({
    this.dispatchedCount = 0,
    this.authExpired = false,
    this.didHttpRequest = false,
    this.rxBytes = 0,
    this.txBytes = 0,
  });

  final int dispatchedCount;
  final bool authExpired;
  final bool didHttpRequest;
  final int rxBytes;
  final int txBytes;
}

/// Konfigurasi ekstraksi field JSON dinamis dari `notification_json_mapping`.
class JsonNotificationMapping {
  const JsonNotificationMapping({
    this.itemsPath,
    this.idField = 'id',
    this.titleField = 'title',
    this.bodyField = 'body',
    this.urlField = 'url',
    this.tagField = 'tag',
    this.timestampField = 'timestamp',
    this.skipRead = false,
    this.unreadCountPreflight = false,
    this.requestBody,
  });

  final String? itemsPath;
  final String idField;
  final String titleField;
  final String bodyField;
  final String urlField;
  final String tagField;
  final String timestampField;

  /// Bila true, lewati item yang memiliki `read: true` atau `deleted: true`.
  final bool skipRead;

  /// Bila true, cek endpoint jumlah belum dibaca Moodle lebih dulu (~25 B)
  /// sebelum mengunduh payload daftar notifikasi penuh (~40 KB).
  final bool unreadCountPreflight;

  /// Payload opsional untuk request POST (mendukung `{{sesskey}}` & `{{userid}}`).
  final Object? requestBody;

  factory JsonNotificationMapping.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const JsonNotificationMapping();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const JsonNotificationMapping();
      final m = decoded.cast<String, Object?>();
      return JsonNotificationMapping(
        itemsPath: (m['items'] ?? m['itemsPath'])?.toString(),
        idField: (m['id'] ?? m['idField'])?.toString() ?? 'id',
        titleField: (m['title'] ?? m['titleField'])?.toString() ?? 'title',
        bodyField: (m['body'] ?? m['bodyField'])?.toString() ?? 'body',
        urlField: (m['url'] ?? m['urlField'])?.toString() ?? 'url',
        tagField: (m['tag'] ?? m['tagField'])?.toString() ?? 'tag',
        timestampField:
            (m['timestamp'] ?? m['timestampField'])?.toString() ?? 'timestamp',
        skipRead: m['skipRead'] == true,
        unreadCountPreflight: m['unreadCountPreflight'] == true,
        requestBody: m['requestBody'],
      );
    } on FormatException {
      return const JsonNotificationMapping();
    }
  }
}

/// Mesin dual-mode untuk `rest_poll` (Dio + ekstraktor JSON dinamis) dan
/// `websocket` (reconnect exponential backoff 2 detik..300 detik).
///
/// TIDAK memakai CookieManager WebView (Isolate Boundary Rule).
class NotificationPoller {
  NotificationPoller({
    required SiteRepository sites,
    required NotificationRouter router,
    SpadaNotificationCombiner? spadaCombiner,
    Dio? dio,
    MoodleMobileWsClient? wsClient,
    WebSocketChannel Function(Uri uri, Map<String, dynamic> headers)? wsFactory,
    int Function()? clock,
    bool enableUnreadCountGate = false,
  })  : _sites = sites,
        _router = router,
        _spadaCombiner = spadaCombiner,
        _dio = dio ?? TlsTrustHelper.createConfiguredDio(),
        _wsClient = wsClient,
        _wsFactory = wsFactory ?? _defaultWsFactory,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _enableUnreadCountGate = enableUnreadCountGate;

  final SiteRepository _sites;
  final NotificationRouter _router;
  final SpadaNotificationCombiner? _spadaCombiner;
  final Dio _dio;
  final MoodleMobileWsClient? _wsClient;
  final WebSocketChannel Function(Uri uri, Map<String, dynamic> headers)
      _wsFactory;
  final int Function() _clock;
  final bool _enableUnreadCountGate;

  final Map<String, _WsSession> _wsSessions = <String, _WsSession>{};

  static WebSocketChannel _defaultWsFactory(
    Uri uri,
    Map<String, dynamic> headers,
  ) =>
      IOWebSocketChannel.connect(
        uri,
        headers: headers,
        customClient: TlsTrustHelper.createHttpClient(),
      );

  // --- REST Polling ---

  Future<PollOutcome> pollRest(SiteProfile site) async {
    var endpoint = site.notificationEndpoint?.trim();
    if (endpoint == null || endpoint.isEmpty) {
      return const PollOutcome();
    }

    final mapping =
        JsonNotificationMapping.fromJsonString(site.notificationJsonMapping);
    final rawBodyTemplate = mapping.requestBody == null
        ? null
        : (mapping.requestBody is String
            ? mapping.requestBody! as String
            : jsonEncode(mapping.requestBody));

    final nowMs = _clock();
    final isMoodlePopup = endpoint.contains('lib/ajax/service.php') &&
        (endpoint.contains('message_popup_get_popup_notifications') ||
            (rawBodyTemplate
                    ?.contains('message_popup_get_popup_notifications') ??
                false));
    if (_wsClient != null && isMoodlePopup) {
      final wsOutcome = await _pollRestViaMoodleWs(
        site: site,
        mapping: mapping,
        nowMs: nowMs,
      );
      if (wsOutcome != null) return wsOutcome;
    }

    final needsSesskey = endpoint.contains('{{sesskey}}') ||
        (rawBodyTemplate?.contains('{{sesskey}}') ?? false);
    final needsUserId = endpoint.contains('{{userid}}') ||
        (rawBodyTemplate?.contains('{{userid}}') ?? false);
    String? sesskey;
    String? userid;
    if (needsSesskey || needsUserId) {
      final meta = await _sites.readSessionMeta(site.id);
      sesskey = meta?['sesskey']?.toString();
      userid = meta?['userid']?.toString();
      if ((needsSesskey && (sesskey == null || sesskey.isEmpty)) ||
          (needsUserId && (userid == null || userid.isEmpty))) {
        // Token sesi dinamis belum tersedia; tunggu hasil keep-alive/login.
        return const PollOutcome();
      }
      if (sesskey != null) {
        endpoint = endpoint.replaceAll(
          '{{sesskey}}',
          Uri.encodeQueryComponent(sesskey),
        );
      }
      if (userid != null) {
        endpoint = endpoint.replaceAll(
          '{{userid}}',
          Uri.encodeQueryComponent(userid),
        );
      }
    }

    final uri = Uri.tryParse(endpoint);
    if (uri == null || !uri.hasAuthority) return const PollOutcome();

    final cookieSet = await _sites.readCookies(site.id);
    final cookieHeader = cookieSet == null
        ? ''
        : SyncedCookie.buildCookieHeader(
            cookieSet.cookies,
            uri: uri,
            nowMs: nowMs,
          );
    final ua = UserAgentHelper.ensureValid(site.userAgent);
    final method = (site.notificationHttpMethod ?? 'GET').toUpperCase();

    var extraRx = 0;
    var extraTx = 0;
    final needsCombinerBaseline =
        _spadaCombiner != null &&
        isMoodlePopup &&
        !(await _spadaCombiner.hasBaseline(site.id));
    if (!needsCombinerBaseline &&
        (_enableUnreadCountGate || mapping.unreadCountPreflight) &&
        mapping.skipRead &&
        method == 'POST' &&
        uri.queryParameters['info'] == 'message_popup_get_popup_notifications' &&
        userid != null &&
        userid.isNotEmpty) {
      final gate = await _preflightUnreadCount(
        site: site,
        baseUri: uri,
        userid: userid,
        ua: ua,
        cookieHeader: cookieHeader,
      );
      extraRx += gate.rxBytes;
      extraTx += gate.txBytes;
      if (gate.authExpired) {
        return PollOutcome(
          authExpired: true,
          didHttpRequest: true,
          rxBytes: extraRx,
          txBytes: extraTx,
        );
      }
      if (gate.unreadCount == 0) {
        return PollOutcome(
          dispatchedCount: 0,
          didHttpRequest: true,
          rxBytes: extraRx,
          txBytes: extraTx,
        );
      }
    }

    String? postPayload;
    if (method == 'POST' && rawBodyTemplate != null) {
      var body = rawBodyTemplate;
      if (sesskey != null) {
        final safe = jsonEncode(sesskey);
        body = body.replaceAll('{{sesskey}}', safe.substring(1, safe.length - 1));
      }
      if (userid != null) {
        final safe = jsonEncode(userid);
        body = body.replaceAll('{{userid}}', safe.substring(1, safe.length - 1));
      }
      postPayload = body;
    }

    try {
      final response = await _dio.requestUri<String>(
        uri,
        data: postPayload,
        options: Options(
          method: method == 'POST' ? 'POST' : 'GET',
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 500,
          headers: <String, Object>{
            'User-Agent': ua,
            'Accept': 'application/json,text/plain,*/*',
            if (postPayload != null) 'Content-Type': 'application/json',
            if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
          },
        ),
      );

      final code = response.statusCode ?? 0;
      final location = response.headers.value('location') ?? '';
      final rawBody = response.data ?? '';
      final txBytes = 340 +
          uri.toString().length +
          cookieHeader.length +
          (postPayload == null ? 0 : utf8.encode(postPayload).length);
      final rxBytes = extraRx + 340 + utf8.encode(rawBody).length;
      final fullTxBytes = extraTx + txBytes;

      if (code == 401 ||
          (code >= 300 && code < 400 && _matchesLoginUrl(site, location))) {
        return PollOutcome(
          authExpired: true,
          didHttpRequest: true,
          rxBytes: rxBytes,
          txBytes: fullTxBytes,
        );
      }
      if (code < 200 || code >= 300) {
        return PollOutcome(
          didHttpRequest: true,
          rxBytes: rxBytes,
          txBytes: fullTxBytes,
        );
      }

      if (rawBody.trim().isEmpty) {
        return PollOutcome(
          didHttpRequest: true,
          rxBytes: rxBytes,
          txBytes: fullTxBytes,
        );
      }

      if (isMoodlePopup) {
        final origin = '${uri.scheme}://${uri.authority}';
        final parsed = SpadaParser.parsePopupNotificationsJson(
          rawBody,
          baseOrigin: origin,
        );
        if (parsed.authExpired) {
          return PollOutcome(
            authExpired: true,
            didHttpRequest: true,
            rxBytes: rxBytes,
            txBytes: fullTxBytes,
          );
        }
        if (_spadaCombiner != null && parsed.ok) {
          final res = await _spadaCombiner.ingestOfficialNotifications(
            site,
            parsed.notifications,
            triggerPush: true,
            baseOrigin: origin,
          );
          return PollOutcome(
            dispatchedCount: res.pushedCount,
            didHttpRequest: true,
            rxBytes: rxBytes,
            txBytes: fullTxBytes,
          );
        }
      }

      final payloads = extractPayloads(
        rawJson: rawBody,
        site: site,
        source: NotificationSource.rest,
        nowMs: nowMs,
      );
      var sent = 0;
      for (final payload in payloads) {
        final res = await _router.route(payload, siteName: site.name);
        if (res.dispatched) sent++;
      }
      return PollOutcome(
        dispatchedCount: sent,
        didHttpRequest: true,
        rxBytes: rxBytes,
        txBytes: fullTxBytes,
      );
    } on DioException {
      return PollOutcome(
        didHttpRequest: true,
        rxBytes: extraRx,
        txBytes: extraTx +
            340 +
            uri.toString().length +
            cookieHeader.length +
            (postPayload == null ? 0 : utf8.encode(postPayload).length),
      );
    }
  }

  Future<PollOutcome?> _pollRestViaMoodleWs({
    required SiteProfile site,
    required JsonNotificationMapping mapping,
    required int nowMs,
  }) async {
    final ws = _wsClient;
    if (ws == null) return null;

    final tok = await ws.ensureToken(site, nowMs: nowMs);
    var totalRx = tok.rxBytes;
    var totalTx = tok.txBytes;
    var didHttp = tok.httpRequests > 0;

    final userid = tok.userid;
    if (tok.token == null ||
        tok.token!.isEmpty ||
        userid == null ||
        userid.isEmpty) {
      return null;
    }

    final needsWsBaseline = _spadaCombiner != null &&
        !(await _spadaCombiner.hasBaseline(site.id));
    if (!needsWsBaseline &&
        (_enableUnreadCountGate || mapping.unreadCountPreflight) &&
        mapping.skipRead) {
      final countRes = await ws.callRest(
        site,
        wsfunction: 'message_popup_get_unread_popup_notification_count',
        params: <String, Object?>{'useridto': userid},
        nowMs: nowMs,
      );
      totalRx += countRes.rxBytes;
      totalTx += countRes.txBytes;
      didHttp = didHttp || countRes.httpRequests > 0;

      if (countRes.accessDenied ||
          countRes.wsDisabled ||
          countRes.tokenInvalid) {
        return null;
      }
      if (countRes.ok && countRes.rawJson != null) {
        final count = int.tryParse(countRes.rawJson!.trim());
        if (count == 0) {
          return PollOutcome(
            dispatchedCount: 0,
            didHttpRequest: didHttp,
            rxBytes: totalRx,
            txBytes: totalTx,
          );
        }
      }
    }

    final listRes = await ws.callRest(
      site,
      wsfunction: 'message_popup_get_popup_notifications',
      params: <String, Object?>{
        'useridto': userid,
        'newestfirst': 1,
        'limit': 20,
        'offset': 0,
      },
      nowMs: nowMs,
    );
    totalRx += listRes.rxBytes;
    totalTx += listRes.txBytes;
    didHttp = didHttp || listRes.httpRequests > 0;

    if (listRes.accessDenied || listRes.wsDisabled || listRes.tokenInvalid) {
      return null;
    }
    if (!listRes.ok || listRes.rawJson == null) {
      return PollOutcome(
        didHttpRequest: didHttp,
        rxBytes: totalRx,
        txBytes: totalTx,
      );
    }

    if (_spadaCombiner != null) {
      final parsed = SpadaParser.parsePopupNotificationsJson(
        listRes.rawJson!,
        baseOrigin: site.baseUrl,
      );
      if (parsed.ok) {
        final res = await _spadaCombiner.ingestOfficialNotifications(
          site,
          parsed.notifications,
          triggerPush: true,
          baseOrigin: site.baseUrl,
        );
        return PollOutcome(
          dispatchedCount: res.pushedCount,
          didHttpRequest: didHttp,
          rxBytes: totalRx,
          txBytes: totalTx,
        );
      }
    }

    final payloads = extractPayloads(
      rawJson: listRes.rawJson!,
      site: site,
      source: NotificationSource.rest,
      nowMs: nowMs,
    );
    var sent = 0;
    for (final payload in payloads) {
      final res = await _router.route(payload, siteName: site.name);
      if (res.dispatched) sent++;
    }
    return PollOutcome(
      dispatchedCount: sent,
      didHttpRequest: didHttp,
      rxBytes: totalRx,
      txBytes: totalTx,
    );
  }

  Future<({bool authExpired, int? unreadCount, int rxBytes, int txBytes})>
      _preflightUnreadCount({
    required SiteProfile site,
    required Uri baseUri,
    required String userid,
    required String ua,
    required String cookieHeader,
  }) async {
    final params = Map<String, String>.from(baseUri.queryParameters);
    params['info'] = 'message_popup_get_unread_popup_notification_count';
    final countUri = baseUri.replace(queryParameters: params);
    final payload = jsonEncode(<Map<String, Object?>>[
      <String, Object?>{
        'index': 0,
        'methodname': 'message_popup_get_unread_popup_notification_count',
        'args': <String, Object?>{'useridto': userid},
      },
    ]);
    final tx =
        340 + countUri.toString().length + cookieHeader.length + payload.length;
    try {
      final res = await _dio.postUri<String>(
        countUri,
        data: payload,
        options: Options(
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 500,
          headers: <String, Object>{
            'User-Agent': ua,
            'Accept': 'application/json,text/plain,*/*',
            'Content-Type': 'application/json',
            if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
          },
        ),
      );
      final body = res.data ?? '';
      final rx = 340 + utf8.encode(body).length;
      final code = res.statusCode ?? 0;
      final loc = res.headers.value('location') ?? '';
      if (code == 401 ||
          (code >= 300 && code < 400 && _matchesLoginUrl(site, loc))) {
        return (authExpired: true, unreadCount: null, rxBytes: rx, txBytes: tx);
      }
      if (code >= 200 && code < 300 && body.trimLeft().startsWith('[')) {
        final decoded = jsonDecode(body);
        if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
          final first = (decoded.first as Map).cast<Object?, Object?>();
          if (first['error'] == false && first['data'] is num) {
            return (
              authExpired: false,
              unreadCount: (first['data'] as num).toInt(),
              rxBytes: rx,
              txBytes: tx,
            );
          }
          if (first['error'] == true) {
            final exc = first['exception'];
            final errCode =
                (exc is Map ? exc['errorcode']?.toString() : null) ?? '';
            if (errCode == 'servicerequireslogin' ||
                errCode == 'requireloginerror' ||
                errCode == 'invalidsesskey') {
              return (
                authExpired: true,
                unreadCount: null,
                rxBytes: rx,
                txBytes: tx,
              );
            }
          }
        }
      }
      return (authExpired: false, unreadCount: null, rxBytes: rx, txBytes: tx);
    } catch (_) {
      return (authExpired: false, unreadCount: null, rxBytes: 0, txBytes: tx);
    }
  }

  // --- WebSocket Client ---

  bool isWebSocketActive(String siteId) => _wsSessions.containsKey(siteId);

  /// Memulai koneksi WebSocket persisten dengan reconnect backoff 2s..300s.
  void startWebSocket(
    SiteProfile site, {
    void Function(String siteId, String error)? onError,
  }) {
    stopWebSocket(site.id);
    final endpoint = site.notificationEndpoint?.trim();
    if (endpoint == null || endpoint.isEmpty) return;

    final session = _WsSession(site: site, endpointTemplate: endpoint, onError: onError);
    _wsSessions[site.id] = session;
    unawaited(_connectWs(session));
  }

  Future<void> _connectWs(_WsSession session) async {
    while (!session.stopped) {
      final site = session.site;
      final nowMs = _clock();
      var resolved = session.endpointTemplate;
      if (resolved.contains('{{sesskey}}')) {
        final meta = await _sites.readSessionMeta(site.id);
        final sesskey = meta?['sesskey']?.toString();
        if (sesskey == null || sesskey.isEmpty) {
          await Future<void>.delayed(const Duration(seconds: 5));
          continue;
        }
        resolved = resolved.replaceAll(
          '{{sesskey}}',
          Uri.encodeQueryComponent(sesskey),
        );
      }
      final uri = Uri.tryParse(resolved);
      if (uri == null || !uri.hasAuthority) return;

      final cookieSet = await _sites.readCookies(site.id);
      if (session.stopped) return;

      final cookieHeader = cookieSet == null
          ? ''
          : SyncedCookie.buildCookieHeader(
              cookieSet.cookies,
              uri: uri,
              nowMs: nowMs,
            );
      final originUri = Uri.tryParse(site.baseUrl);
      final origin = originUri != null && originUri.hasAuthority
          ? '${originUri.scheme}://${originUri.authority}'
          : '';
      final headers = <String, dynamic>{
        'User-Agent': UserAgentHelper.ensureValid(site.userAgent),
        if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
        if (origin.isNotEmpty) 'Origin': origin,
      };

      final completer = Completer<void>();
      try {
        final channel = _wsFactory(uri, headers);
        session.channel = channel;
        session.subscription = channel.stream.listen(
          (message) {
            session.backoffSec = 2; // koneksi sehat, reset backoff
            unawaited(_handleWsMessage(site, message));
          },
          onError: (Object err) {
            session.onError?.call(site.id, LogSanitizer.sanitizeError(err));
            if (!completer.isCompleted) completer.complete();
          },
          onDone: () {
            if (!completer.isCompleted) completer.complete();
          },
          cancelOnError: true,
        );
        await completer.future;
      } catch (e) {
        session.onError?.call(site.id, LogSanitizer.sanitizeError(e));
      } finally {
        await session.closeChannel();
      }

      if (session.stopped) return;
      final waitSec = session.backoffSec;
      session.backoffSec = (waitSec * 2).clamp(2, 300);
      await Future<void>.delayed(Duration(seconds: waitSec));
    }
  }

  Future<void> _handleWsMessage(SiteProfile site, Object? raw) async {
    if (raw == null) return;
    final text = raw.toString().trim();
    if (text.isEmpty) return;
    final nowMs = _clock();
    final payloads = extractPayloads(
      rawJson: text,
      site: site,
      source: NotificationSource.websocket,
      nowMs: nowMs,
    );
    if (payloads.isEmpty && !text.startsWith('{') && !text.startsWith('[')) {
      await _router.route(
        WebNotificationPayload(
          siteId: site.id,
          source: NotificationSource.websocket,
          title: site.name,
          body: text,
          targetUrl: site.baseUrl,
          receivedAt: nowMs,
        ),
        siteName: site.name,
      );
      return;
    }
    for (final p in payloads) {
      await _router.route(p, siteName: site.name);
    }
  }

  Future<void> stopWebSocket(String siteId) async {
    final s = _wsSessions.remove(siteId);
    if (s != null) await s.dispose();
  }

  Future<void> dispose() async {
    final sessions = _wsSessions.values.toList(growable: false);
    _wsSessions.clear();
    for (final s in sessions) {
      await s.dispose();
    }
  }

  // --- Ekstraktor JSON Dinamis ---

  static List<WebNotificationPayload> extractPayloads({
    required String rawJson,
    required SiteProfile site,
    required NotificationSource source,
    required int nowMs,
  }) {
    Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException {
      return const <WebNotificationPayload>[];
    }

    final mapping =
        JsonNotificationMapping.fromJsonString(site.notificationJsonMapping);
    final itemsNode = _resolveItems(decoded, mapping.itemsPath);
    if (itemsNode == null) return const <WebNotificationPayload>[];

    final list = itemsNode is List ? itemsNode : <Object?>[itemsNode];
    final result = <WebNotificationPayload>[];
    for (final item in list) {
      if (item is! Map) continue;
      final map = item.cast<Object?, Object?>();
      if (mapping.skipRead && (map['read'] == true || map['deleted'] == true)) {
        continue;
      }
      final rawTitle = _readPath(map, mapping.titleField)?.toString().trim() ??
          _firstOf(map, const ['title', 'subject', 'heading', 'name']) ??
          '';
      final rawBody = _readPath(map, mapping.bodyField)?.toString().trim() ??
          _firstOf(map, const ['body', 'message', 'text', 'smallmessage', 'context']) ??
          '';
      final title = SpadaParser.cleanHtmlToText(rawTitle);
      final body = SpadaParser.cleanHtmlToText(rawBody);
      if (title.isEmpty && body.isEmpty) continue;

      final extId = _readPath(map, mapping.idField)?.toString();
      final url = _readPath(map, mapping.urlField)?.toString() ?? site.baseUrl;
      final tag = _readPath(map, mapping.tagField)?.toString();
      final tsRaw = _readPath(map, mapping.timestampField);
      var ts = tsRaw is num ? tsRaw.toInt() : nowMs;
      // Konversi timestamp detik Unix (seperti timecreated Moodle) ke milidetik.
      if (ts > 0 && ts < 1000000000000) ts *= 1000;

      result.add(WebNotificationPayload(
        siteId: site.id,
        source: source,
        externalId: extId,
        title: title,
        body: body,
        targetUrl: url,
        tag: tag,
        receivedAt: ts,
      ));
    }
    return result;
  }

  static Object? _resolveItems(Object? root, String? path) {
    if (path != null && path.trim().isNotEmpty && path.trim() != r'$') {
      final trimmed = path.trim();
      final direct = _readPath(root, trimmed);
      if (direct != null) return direct;
      if (trimmed.startsWith('0.data.')) {
        return _readPath(root, trimmed.substring('0.data.'.length));
      }
      return null;
    }
    if (root is List) return root;
    if (root is Map) {
      for (final key in const ['items', 'notifications', 'data', 'messages']) {
        final v = root[key];
        if (v is List) return v;
      }
      return root;
    }
    return null;
  }

  static Object? _readPath(Object? node, String path) {
    var cur = node;
    for (final segment in path.split('.')) {
      if (segment.isEmpty) continue;
      if (cur is Map) {
        cur = cur[segment];
      } else if (cur is List) {
        final idx = int.tryParse(segment);
        if (idx == null || idx < 0 || idx >= cur.length) return null;
        cur = cur[idx];
      } else {
        return null;
      }
    }
    return cur;
  }

  static String? _firstOf(Map<Object?, Object?> map, List<String> keys) {
    for (final k in keys) {
      final v = map[k]?.toString().trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  bool _matchesLoginUrl(SiteProfile site, String url) {
    final p = site.loginUrlPattern.trim();
    if (p.isEmpty) return false;
    try {
      return RegExp(p, caseSensitive: false).hasMatch(url);
    } on FormatException {
      return url.toLowerCase().contains(p.toLowerCase());
    }
  }
}

class _WsSession {
  _WsSession({
    required this.site,
    required this.endpointTemplate,
    this.onError,
  });

  final SiteProfile site;
  final String endpointTemplate;
  final void Function(String siteId, String error)? onError;
  int backoffSec = 2;
  bool stopped = false;
  WebSocketChannel? channel;
  StreamSubscription<dynamic>? subscription;

  Future<void> closeChannel() async {
    await subscription?.cancel();
    subscription = null;
    await channel?.sink.close();
    channel = null;
  }

  Future<void> dispose() async {
    stopped = true;
    await closeChannel();
  }
}

