import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../../core/l10n/app_strings.dart';
import '../../core/security/tls_trust_helper.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/spada_user_profile.dart';
import '../../data/models/synced_cookie.dart';
import '../../data/repositories/site_repository.dart';
import '../background/http_form_reauth_runner.dart';
import '../background/keep_alive_worker.dart';
import 'moodle_mobile_ws_client.dart';
import 'spada_avatar_helper.dart';

/// Hasil penyegaran sesi (anti-logout) & data diri saat tarik-untuk-muat-ulang.
class ProfileRefreshOutcome {
  const ProfileRefreshOutcome({
    required this.sessionActive,
    this.reauthenticated = false,
    this.isNetworkError = false,
    this.profile,
    this.message = '',
  });

  final bool sessionActive;
  final bool reauthenticated;
  final bool isNetworkError;
  final SpadaUserProfile? profile;
  final String message;
}

/// Pengambil dan penyegar data diri lengkap akun SPADA/Moodle dari:
/// 1. Moodle Mobile WS (`core_user_get_users_by_field`) bila `wstoken` aktif,
/// 2. Halaman tampilan profil (`/user/profile.php`),
/// 3. Halaman form profil (`/user/edit.php`, read-only GET) untuk field
///    pribadi seperti alamat, telepon, departemen, dan tanggal lahir kustom.
class SpadaProfileService {
  SpadaProfileService({
    required SiteRepository sites,
    required KeepAliveWorker keepAlive,
    required HttpFormReauthRunner reauthRunner,
    MoodleMobileWsClient? wsClient,
    Dio? dio,
    int Function()? clock,
  })  : _sites = sites,
        _keepAlive = keepAlive,
        _reauthRunner = reauthRunner,
        _wsClient = wsClient,
        _dio = dio ?? TlsTrustHelper.createConfiguredDio(),
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SiteRepository _sites;
  final KeepAliveWorker _keepAlive;
  final HttpFormReauthRunner _reauthRunner;
  final MoodleMobileWsClient? _wsClient;
  final Dio _dio;
  final int Function() _clock;
  CancelToken? _boundCancelToken;

  /// Menjalankan [refreshSessionAndProfile] sambil meneruskan [cancelToken] ke
  /// ping keep-alive maupun HTTP reauth tanpa mengubah kontrak virtual test.
  Future<ProfileRefreshOutcome> runCancellableRefresh(
    SiteProfile site, {
    bool waitForProfile = false,
    CancelToken? cancelToken,
  }) async {
    _boundCancelToken = cancelToken;
    try {
      return await refreshSessionAndProfile(
        site,
        waitForProfile: waitForProfile,
      );
    } finally {
      if (identical(_boundCancelToken, cancelToken)) {
        _boundCancelToken = null;
      }
    }
  }

  /// Menjalankan ping keep-alive (anti-logout) dan pemulihan sesi otomatis
  /// jika sesi sempat berakhir. Secara default pembaruan Data Diri dijalankan
  /// di latar belakang agar indikator pull-to-refresh selesai cepat (<1 detik).
  Future<ProfileRefreshOutcome> refreshSessionAndProfile(
    SiteProfile site, {
    bool waitForProfile = false,
  }) async {
    final l10n = AppStrings.current;
    final cancelToken = _boundCancelToken;
    final initMeta = await _sites.readSessionMeta(site.id);
    if (initMeta?['manualLogout'] == true) {
      return ProfileRefreshOutcome(
        sessionActive: false,
        message: l10n.spadaNotLoggedInYet,
      );
    }

    final ping = await _keepAlive.ping(site, cancelToken: cancelToken);
    if (cancelToken?.isCancelled ?? false) {
      return ProfileRefreshOutcome(
        sessionActive: false,
        isNetworkError: true,
        message: l10n.syncCancelledMsg,
      );
    }
    var active = ping.status == KeepAliveStatus.ok;
    var reauthenticated = false;
    var reauthNetworkFailed = false;

    if (ping.status == KeepAliveStatus.expired) {
      final creds = await _sites.readCredentials(site.id);
      if (creds != null &&
          creds.username.trim().isNotEmpty &&
          creds.password.isNotEmpty) {
        final reauth = await _reauthRunner.reauthenticate(
          site,
          cancelToken: cancelToken,
        );
        if (reauth.isSuccess) {
          active = true;
          reauthenticated = true;
          final prev =
              await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
          final nowMs = _clock();
          await _sites.saveSessionMeta(site.id, <String, dynamic>{
            ...prev,
            'lastKeepAliveAt': nowMs,
            'updatedAt': nowMs,
            'manualLogout': false,
            'reauthAttempts': <int>[],
          });
        } else if (reauth.isNetworkError ||
            reauth.message.contains('Koneksi') ||
            reauth.message.contains('Connection')) {
          reauthNetworkFailed = true;
        }
      }
    }

    if (!active) {
      final networkIssue =
          ping.status == KeepAliveStatus.networkError || reauthNetworkFailed;
      return ProfileRefreshOutcome(
        sessionActive: false,
        isNetworkError: networkIssue,
        message: networkIssue
            ? l10n.spadaContactFailed
            : l10n.spadaSessionEndedRelogin,
      );
    }

    SpadaUserProfile? profile;
    if (waitForProfile) {
      try {
        profile = await fetchProfile(site, allowReauth: false) ??
            await readCachedProfile(site.id);
      } catch (_) {
        profile = await readCachedProfile(site.id);
      }
    } else {
      profile = await readCachedProfile(site.id);
      unawaited(
        fetchProfile(site, allowReauth: false).catchError((_) => null),
      );
    }

    return ProfileRefreshOutcome(
      sessionActive: true,
      reauthenticated: reauthenticated,
      profile: profile,
      message: reauthenticated
          ? l10n.sessionAutoRestored
          : l10n.activeSessionExtended,
    );
  }

  /// Membaca cache lokal data diri terakhir dari `sessionMeta` (instan offline).
  Future<SpadaUserProfile?> readCachedProfile(String siteId) async {
    try {
      final meta = await _sites.readSessionMeta(siteId);
      final raw = meta?['profileDetails'];
      if (raw is Map) {
        return SpadaUserProfile.fromMap(raw.cast<String, dynamic>());
      }
    } catch (_) {}
    return null;
  }

  /// Mengambil data diri lengkap dari SPADA (WS + `/user/profile.php` +
  /// `/user/edit.php`), menggabungkannya, dan menyimpannya ke cache lokal.
  Future<SpadaUserProfile?> fetchProfile(
    SiteProfile site, {
    bool allowReauth = true,
  }) async {
    final baseUri = Uri.tryParse(site.baseUrl);
    if (baseUri == null || !baseUri.hasAuthority) return null;
    final baseOrigin = '${baseUri.scheme}://${baseUri.authority}';
    final nowMs = _clock();
    final meta = await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
    if (meta['manualLogout'] == true) return null;
    final cached = await readCachedProfile(site.id);
    var userid = meta['userid']?.toString().trim();
    var username = meta['username']?.toString().trim();
    var fullName = meta['displayName']?.toString().trim();
    var avatarUrl = meta['avatarUrl']?.toString().trim();

    if (username == null || username.isEmpty) {
      try {
        username = (await _sites.readCredentials(site.id))?.username.trim();
      } catch (_) {}
    }

    final collected = <SpadaProfileField>[];
    String? email;

    // Helper GET HTML same-origin dengan dukungan redirect non-login (maks 3 hop).
    Future<({String? html, bool expired})> fetchHtml(String initialPath) async {
      var uri = Uri.parse('$baseOrigin$initialPath');
      for (var hop = 0; hop < 3; hop++) {
        final cookieSet = await _sites.readCookies(site.id);
        final cookieHeader = cookieSet == null
            ? ''
            : SyncedCookie.buildCookieHeader(
                cookieSet.cookies,
                uri: uri,
                nowMs: _clock(),
              );
        try {
          final resp = await _dio.getUri<String>(
            uri,
            options: Options(
              followRedirects: false,
              responseType: ResponseType.plain,
              receiveTimeout: const Duration(seconds: 10),
              sendTimeout: const Duration(seconds: 10),
              validateStatus: (s) => s != null && s < 500,
              headers: <String, Object>{
                'User-Agent': UserAgentHelper.ensureValid(site.userAgent),
                'Accept': 'text/html,*/*',
                if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
              },
            ),
          );
          final setCookies = resp.headers['set-cookie'];
          if (setCookies != null && setCookies.isNotEmpty) {
            await KeepAliveWorker.mergeAndSaveCookies(
              _sites,
              site,
              cookieSet,
              setCookies,
              uri,
              _clock(),
            );
          }
          final code = resp.statusCode ?? 0;
          final rawLoc = resp.headers.value('location') ?? '';
          final locLower = rawLoc.toLowerCase();
          final body = resp.data ?? '';
          final redirectedLogin = (code >= 300 && code < 400) &&
              (locLower.contains('login') ||
                  locLower.contains(site.loginUrlPattern.toLowerCase()));
          final bodyIsLogin = code == 200 &&
              body.contains('name="logintoken"') &&
              body.contains('name="password"');
          if (code == 401 || redirectedLogin || bodyIsLogin) {
            return (html: null, expired: true);
          }
          if (code >= 300 && code < 400 && rawLoc.isNotEmpty) {
            final nextUri = uri.resolve(rawLoc);
            if (nextUri.host.toLowerCase() == baseUri.host.toLowerCase()) {
              uri = nextUri;
              continue;
            }
            return (html: null, expired: false);
          }
          if (code == 200 && body.isNotEmpty) {
            return (html: body, expired: false);
          }
          return (html: null, expired: false);
        } catch (_) {
          return (html: null, expired: false);
        }
      }
      return (html: null, expired: false);
    }

    Future<SpadaUserProfile?> fetchWsProfile() async {
      if (_wsClient == null) return null;
      try {
        final tok = await _wsClient.ensureToken(site, nowMs: nowMs);
        final uid = (tok.userid != null && tok.userid!.isNotEmpty)
            ? tok.userid
            : userid;
        if (tok.token != null &&
            tok.token!.isNotEmpty &&
            uid != null &&
            uid.isNotEmpty) {
          final res = await _wsClient.callRest(
            site,
            wsfunction: 'core_user_get_users_by_field',
            params: <String, Object?>{
              'field': 'id',
              'values[0]': uid,
            },
            nowMs: nowMs,
          );
          if (res.ok && res.rawJson != null) {
            return parseWsUserJson(res.rawJson!, baseOrigin: baseOrigin);
          }
        }
      } catch (_) {}
      return null;
    }

    final profilePath = (userid != null && userid.isNotEmpty)
        ? '/user/profile.php?id=$userid'
        : '/user/profile.php';
    final editPath = (userid != null && userid.isNotEmpty)
        ? '/user/edit.php?id=$userid&course=1'
        : '/user/edit.php';

    // Jalankan WS, /user/profile.php, & /user/edit.php secara paralel (1x jeda jaringan).
    final initialResults = await Future.wait<Object?>([
      fetchWsProfile(),
      fetchHtml(profilePath),
      fetchHtml(editPath),
    ]);
    final wsParsed = initialResults[0] as SpadaUserProfile?;
    var profilePage = initialResults[1] as ({String? html, bool expired});
    var editPage = initialResults[2] as ({String? html, bool expired});

    if ((profilePage.expired || editPage.expired) && allowReauth) {
      final creds = await _sites.readCredentials(site.id);
      if (creds != null &&
          creds.username.trim().isNotEmpty &&
          creds.password.isNotEmpty) {
        final reauth = await _reauthRunner.reauthenticate(site);
        if (reauth.isSuccess) {
          final retry = await Future.wait<({String? html, bool expired})>([
            fetchHtml(profilePath),
            fetchHtml(editPath),
          ]);
          profilePage = retry[0];
          editPage = retry[1];
        }
      }
    }

    final anyRemoteSucceeded =
        wsParsed != null || profilePage.html != null || editPage.html != null;

    // Jangan pernah menimpa cache Data Diri dengan nama+NIM saja saat seluruh
    // permintaan ke server SPADA gagal/timeout atau offline.
    if (!anyRemoteSucceeded) {
      return null;
    }

    if (wsParsed != null) {
      fullName ??= wsParsed.fullName;
      username ??= wsParsed.username;
      userid ??= wsParsed.userid;
      email ??= wsParsed.email;
      avatarUrl ??= wsParsed.avatarUrl;
      collected.addAll(wsParsed.fields);
    }

    if (profilePage.html != null) {
      final parsedView = parseProfileViewHtml(
        profilePage.html!,
        baseOrigin: baseOrigin,
      );
      if (parsedView.fullName != null && parsedView.fullName!.isNotEmpty) {
        fullName = parsedView.fullName;
      }
      if (parsedView.userid != null && parsedView.userid!.isNotEmpty) {
        userid ??= parsedView.userid;
      }
      if (parsedView.avatarUrl != null && parsedView.avatarUrl!.isNotEmpty) {
        avatarUrl = parsedView.avatarUrl;
      }
      if (parsedView.email != null && parsedView.email!.isNotEmpty) {
        email ??= parsedView.email;
      }
      collected.addAll(parsedView.fields);
    }

    if (editPage.html != null) {
      final parsedEdit = parseProfileEditHtml(editPage.html!);
      if (parsedEdit.fullName != null && parsedEdit.fullName!.isNotEmpty) {
        fullName ??= parsedEdit.fullName;
      }
      if (parsedEdit.email != null && parsedEdit.email!.isNotEmpty) {
        email ??= parsedEdit.email;
      }
      collected.addAll(parsedEdit.fields);
    }

    // Pastikan nama & NIM selalu tersedia di bagian Identitas jika diketahui.
    if (fullName != null && fullName.isNotEmpty) {
      collected.insert(
        0,
        SpadaProfileField(
          key: 'fullname',
          label: 'Nama Lengkap',
          value: fullName,
          section: SpadaProfileSection.identity,
        ),
      );
    }
    if (username != null && username.isNotEmpty) {
      collected.add(
        SpadaProfileField(
          key: 'username',
          label: 'NIM / Username',
          value: username,
          section: SpadaProfileSection.identity,
        ),
      );
    }

    final freshMerged = mergeFields(collected);
    final merged = cached != null && cached.fields.isNotEmpty
        ? _overlayFreshOverCached(cached.fields, freshMerged)
        : freshMerged;
    if (merged.isEmpty && (fullName == null || fullName.isEmpty)) {
      return cached;
    }

    final result = SpadaUserProfile(
      fullName: fullName ?? cached?.fullName,
      username: username ?? cached?.username,
      userid: userid ?? cached?.userid,
      email: email ?? _findEmail(merged) ?? cached?.email,
      avatarUrl: avatarUrl ?? cached?.avatarUrl,
      fields: merged,
      fetchedAtMs: _clock(),
    );

    final latestMeta =
        await _sites.readSessionMeta(site.id) ?? <String, dynamic>{};
    await _sites.saveSessionMeta(site.id, <String, dynamic>{
      ...latestMeta,
      if (fullName != null && fullName.isNotEmpty) 'displayName': fullName,
      if (userid != null && userid.isNotEmpty) 'userid': userid,
      if (avatarUrl != null && avatarUrl.isNotEmpty) 'avatarUrl': avatarUrl,
      'profileDetails': result.toMap(),
      'lastKeepAliveAt': _clock(),
      'updatedAt': _clock(),
    });

    if (avatarUrl != null && avatarUrl.isNotEmpty) {
      await SpadaAvatarHelper.syncAvatarToLocalCache(
        site: site,
        sites: _sites,
        avatarUrl: avatarUrl,
        dio: _dio,
      );
    }

    return result;
  }

  /// Mengurai JSON respons `core_user_get_users_by_field` Moodle.
  static SpadaUserProfile? parseWsUserJson(
    String rawJson, {
    String? baseOrigin,
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      Map<String, dynamic>? user;
      if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
        user = (decoded.first as Map).cast<String, dynamic>();
      } else if (decoded is Map<String, dynamic>) {
        if (decoded['exception'] != null) return null;
        user = decoded;
      }
      if (user == null) return null;

      final fields = <SpadaProfileField>[];
      void addText(
        String key,
        String label,
        Object? raw,
        SpadaProfileSection section,
      ) {
        final v = _cleanText(raw?.toString());
        if (v != null) {
          fields.add(
            SpadaProfileField(
              key: key,
              label: label,
              value: v,
              section: section,
            ),
          );
        }
      }

      final fullName = _cleanText(user['fullname']?.toString()) ??
          _joinName(user['firstname']?.toString(), user['lastname']?.toString());
      final username = _cleanText(user['username']?.toString());
      final userid = _cleanText(user['id']?.toString());
      final email = _cleanText(user['email']?.toString());
      final avatarUrl = SpadaAvatarHelper.normalizeHighResAvatarUrl(
        user['profileimageurl']?.toString() ??
            user['profileimageurlsmall']?.toString(),
        baseUrl: baseOrigin,
      );

      addText('fullname', 'Nama Lengkap', fullName, SpadaProfileSection.identity);
      addText('username', 'NIM / Username', username, SpadaProfileSection.identity);
      addText('idnumber', 'Nomor Induk', user['idnumber'], SpadaProfileSection.identity);
      addText('institution', 'Institusi', user['institution'], SpadaProfileSection.identity);
      addText('department', 'Departemen / Prodi', user['department'], SpadaProfileSection.identity);
      addText('email', 'Email', email, SpadaProfileSection.contact);
      addText('address', 'Alamat', user['address'], SpadaProfileSection.contact);
      addText('city', 'Kota', user['city'], SpadaProfileSection.contact);
      addText('country', 'Negara', _countryName(user['country']?.toString()), SpadaProfileSection.contact);
      addText('phone1', 'Nomor Telepon', user['phone1'], SpadaProfileSection.contact);
      addText('phone2', 'Nomor HP', user['phone2'], SpadaProfileSection.contact);
      addText('timezone', 'Zona Waktu', _cleanTimezone(user['timezone']?.toString()), SpadaProfileSection.personal);
      addText('description', 'Deskripsi', _stripHtml(user['description']?.toString()), SpadaProfileSection.personal);
      addText('firstaccess', 'Pertama Kali Masuk', _formatEpochSec(user['firstaccess']), SpadaProfileSection.activity);
      addText('lastaccess', 'Terakhir Aktif', _formatEpochSec(user['lastaccess']), SpadaProfileSection.activity);

      final customFields = user['customfields'];
      if (customFields is List) {
        for (final item in customFields) {
          if (item is! Map) continue;
          final rawName = item['name']?.toString() ?? item['shortname']?.toString();
          final rawVal = item['displayvalue']?.toString() ?? item['value']?.toString();
          final label = _cleanText(_stripHtml(rawName));
          final val = _cleanText(_stripHtml(rawVal));
          if (label != null && val != null) {
            final key = _canonicalKey(item['shortname']?.toString() ?? label);
            fields.add(
              SpadaProfileField(
                key: key,
                label: _normalizeLabel(label),
                value: val,
                section: _classifySection(key, label),
              ),
            );
          }
        }
      }

      return SpadaUserProfile(
        fullName: fullName,
        username: username,
        userid: userid,
        email: email,
        avatarUrl: avatarUrl,
        fields: fields,
      );
    } catch (_) {
      return null;
    }
  }

  /// Mengurai halaman `/user/profile.php` Moodle untuk seluruh kategori profil.
  static SpadaUserProfile parseProfileViewHtml(
    String html, {
    String? baseOrigin,
  }) {
    final doc = html_parser.parse(html);
    final fields = <SpadaProfileField>[];

    final fullName = _cleanText(
          doc.querySelector('.page-header-headings h1')?.text ??
              doc.querySelector('.page-header-headings h2')?.text ??
              doc.querySelector('h1.h2')?.text,
        ) ??
        KeepAliveWorker.extractUserFullname(html);
    final userid = KeepAliveWorker.extractUserId(html);
    final avatarUrl = SpadaAvatarHelper.extractAvatarUrlFromHtml(
      html,
      baseUrl: baseOrigin,
    );
    String? email;

    final categories = doc.querySelectorAll('section.node_category');
    for (final cat in categories) {
      final heading = (cat.querySelector('h3')?.text ?? '').trim().toLowerCase();
      if (_isIgnoredProfileSection(heading)) continue;

      final dls = cat.querySelectorAll('dl');
      for (final dl in dls) {
        final dts = dl.querySelectorAll('dt');
        final dds = dl.querySelectorAll('dd');
        final count = dts.length < dds.length ? dts.length : dds.length;
        for (var i = 0; i < count; i++) {
          final rawLabel = _cleanText(dts[i].text);
          final rawValue = _extractDdValue(dds[i]);
          if (rawLabel == null || rawValue == null) continue;
          if (_isIgnoredFieldLabel(rawLabel)) continue;
          final key = _canonicalKey(rawLabel);
          final label = _normalizeLabel(rawLabel);
          if (key == 'email') email ??= rawValue;
          fields.add(
            SpadaProfileField(
              key: key,
              label: label,
              value: rawValue,
              section: heading.contains('login') || heading.contains('aktivitas')
                  ? SpadaProfileSection.activity
                  : _classifySection(key, label),
            ),
          );
        }
      }
    }

    // Deskripsi pengguna di bagian atas halaman profil (jika tersedia).
    final descEl = doc.querySelector('.userprofile .description');
    final descText = _cleanText(descEl?.text);
    if (descText != null) {
      fields.add(
        SpadaProfileField(
          key: 'description',
          label: 'Deskripsi',
          value: descText,
          section: SpadaProfileSection.personal,
        ),
      );
    }

    return SpadaUserProfile(
      fullName: fullName,
      userid: userid,
      email: email,
      avatarUrl: avatarUrl,
      fields: fields,
    );
  }

  /// Mengurai form `/user/edit.php` (read-only) agar field pribadi seperti
  /// alamat, nomor HP, departemen, dan tanggal lahir custom Moodle ikut terbaca.
  static SpadaUserProfile parseProfileEditHtml(String html) {
    final doc = html_parser.parse(html);
    final fields = <SpadaProfileField>[];

    final labelsByFor = <String, String>{};
    for (final labelEl in doc.querySelectorAll('label[for]')) {
      final forId = labelEl.attributes['for']?.trim();
      final text = _cleanText(labelEl.text);
      if (forId != null && forId.isNotEmpty && text != null) {
        labelsByFor[forId] = text;
      }
    }

    String? readInput(String name) {
      final input = doc.querySelector('input[name="$name"]');
      final val = _cleanText(input?.attributes['value']);
      if (val != null) return val;
      final ta = doc.querySelector('textarea[name="$name"]');
      final taVal = _cleanText(_stripHtml(ta?.text));
      if (taVal != null) return taVal;
      // Field terkunci SSO/SIAKAD pada Moodle sering dirender sebagai elemen statis.
      final staticEl = doc.querySelector('#fitem_id_$name .form-control-static') ??
          doc.querySelector('#fitem_id_$name [data-fieldtype="static"]');
      return _cleanText(staticEl?.text);
    }

    String? readSelectedOption(String name) {
      final select = doc.querySelector('select[name="$name"]');
      if (select == null) return null;
      final selected = select.querySelector('option[selected]');
      if (selected == null) return null;
      final val = selected.attributes['value']?.trim() ?? '';
      if (val.isEmpty || val == '0' || val == '99') return null;
      return _cleanText(selected.text);
    }

    void addIfPresent(
      String key,
      String label,
      String? val,
      SpadaProfileSection section,
    ) {
      final cleaned = _cleanText(val);
      if (cleaned != null) {
        fields.add(
          SpadaProfileField(
            key: key,
            label: label,
            value: cleaned,
            section: section,
          ),
        );
      }
    }

    final firstName = readInput('firstname');
    final lastName = readInput('lastname');
    final fullName = _joinName(firstName, lastName);
    final email = readInput('email');

    addIfPresent('fullname', 'Nama Lengkap', fullName, SpadaProfileSection.identity);
    addIfPresent('idnumber', 'Nomor Induk', readInput('idnumber'), SpadaProfileSection.identity);
    addIfPresent('institution', 'Institusi', readInput('institution'), SpadaProfileSection.identity);
    addIfPresent('department', 'Departemen / Prodi', readInput('department'), SpadaProfileSection.identity);
    addIfPresent('email', 'Email', email, SpadaProfileSection.contact);
    addIfPresent('address', 'Alamat', readInput('address'), SpadaProfileSection.contact);
    addIfPresent('city', 'Kota', readInput('city'), SpadaProfileSection.contact);
    addIfPresent('country', 'Negara', readSelectedOption('country'), SpadaProfileSection.contact);
    addIfPresent('phone1', 'Nomor Telepon', readInput('phone1'), SpadaProfileSection.contact);
    addIfPresent('phone2', 'Nomor HP', readInput('phone2'), SpadaProfileSection.contact);
    addIfPresent('timezone', 'Zona Waktu', _cleanTimezone(readSelectedOption('timezone')), SpadaProfileSection.personal);

    final descTa = doc.querySelector('textarea[name="description_editor[text]"]');
    addIfPresent(
      'description',
      'Deskripsi',
      _stripHtml(descTa?.text),
      SpadaProfileSection.personal,
    );

    // Kumpulkan custom profile fields (`profile_field_*`), termasuk selector tanggal!
    final dateParts = <String, Map<String, String>>{};
    final dateEnabled = <String, bool>{};

    for (final el in doc.querySelectorAll('input, select, textarea')) {
      final name = el.attributes['name']?.trim() ?? '';
      if (!name.startsWith('profile_field_')) continue;

      final dateMatch = RegExp(
        r'^(profile_field_[A-Za-z0-9_]+)\[(day|month|year|enabled)\]$',
      ).firstMatch(name);
      if (dateMatch != null) {
        final base = dateMatch.group(1)!;
        final part = dateMatch.group(2)!;
        if (part == 'enabled') {
          if (el.attributes['type'] == 'checkbox') {
            dateEnabled[base] = el.attributes.containsKey('checked');
          }
        } else if (el.localName == 'select') {
          final opt = el.querySelector('option[selected]');
          final text = _cleanText(opt?.text);
          if (text != null) {
            dateParts.putIfAbsent(base, () => <String, String>{})[part] = text;
          }
        }
        continue;
      }

      if (name.contains('[')) continue;
      final id = el.attributes['id']?.trim();
      final rawLabel = (id != null ? labelsByFor[id] : null) ??
          _humanizeCustomFieldName(name);
      String? value;
      if (el.localName == 'input') {
        final type = (el.attributes['type'] ?? 'text').toLowerCase();
        if (type == 'hidden' || type == 'submit' || type == 'password') continue;
        if (type == 'checkbox') {
          value = el.attributes.containsKey('checked') ? 'Ya' : null;
        } else {
          value = _cleanText(el.attributes['value']);
        }
      } else if (el.localName == 'textarea') {
        value = _cleanText(_stripHtml(el.text));
      } else if (el.localName == 'select') {
        final opt = el.querySelector('option[selected]');
        final optVal = opt?.attributes['value']?.trim() ?? '';
        if (opt != null && optVal.isNotEmpty) {
          value = _cleanText(opt.text);
        }
      }
      if (value != null) {
        final key = _canonicalKey(rawLabel);
        final label = _normalizeLabel(rawLabel);
        fields.add(
          SpadaProfileField(
            key: key,
            label: label,
            value: value,
            section: _classifySection(key, label),
          ),
        );
      }
    }

    for (final entry in dateParts.entries) {
      final base = entry.key;
      if (dateEnabled.containsKey(base) && dateEnabled[base] == false) {
        continue;
      }
      final parts = entry.value;
      final day = parts['day'];
      final month = parts['month'];
      final year = parts['year'];
      if (day == null && month == null && year == null) continue;
      final formatted = [day, month, year]
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .join(' ');
      if (formatted.isEmpty) continue;
      final rawLabel = labelsByFor['id_${base}_day'] ??
          labelsByFor['id_$base'] ??
          _findLabelContaining(doc, base) ??
          _humanizeCustomFieldName(base);
      final key = _canonicalKey(rawLabel);
      final label = _normalizeLabel(rawLabel);
      fields.add(
        SpadaProfileField(
          key: key,
          label: label,
          value: formatted,
          section: _classifySection(key, label),
        ),
      );
    }

    return SpadaUserProfile(
      fullName: fullName,
      email: email,
      fields: fields,
    );
  }

  /// Menggabungkan & mendeduplikasi field dari semua sumber tanpa kehilangan data.
  static List<SpadaProfileField> mergeFields(List<SpadaProfileField> raw) {
    final byKey = <String, SpadaProfileField>{};
    for (final f in raw) {
      final cleanVal = _cleanText(f.value);
      final cleanLabel = _cleanText(f.label);
      if (cleanVal == null || cleanLabel == null) continue;
      final key = f.key.isEmpty ? _canonicalKey(cleanLabel) : f.key;
      final existing = byKey[key];
      if (existing == null || cleanVal.length > existing.value.length) {
        byKey[key] = SpadaProfileField(
          key: key,
          label: cleanLabel,
          value: cleanVal,
          section: f.section,
        );
      }
    }
    return List<SpadaProfileField>.unmodifiable(byKey.values);
  }

  /// Menimpa key yang berhasil diambil segar sambil tetap mempertahankan
  /// kolom cache lama yang tidak terkirim saat pengambilan hanya parsial.
  static List<SpadaProfileField> _overlayFreshOverCached(
    List<SpadaProfileField> cached,
    List<SpadaProfileField> fresh,
  ) {
    final byKey = <String, SpadaProfileField>{};
    for (final f in cached) {
      final key = f.key.isEmpty ? _canonicalKey(f.label) : f.key;
      byKey[key] = f;
    }
    for (final f in fresh) {
      final key = f.key.isEmpty ? _canonicalKey(f.label) : f.key;
      byKey[key] = f;
    }
    return List<SpadaProfileField>.unmodifiable(byKey.values);
  }

  static String? _findEmail(List<SpadaProfileField> fields) {
    for (final f in fields) {
      if (f.key == 'email') return f.value;
    }
    return null;
  }

  static String? _findLabelContaining(dom.Document doc, String baseName) {
    final container = doc.querySelector('#fitem_id_$baseName') ??
        doc.querySelector('[id*="$baseName"]');
    if (container == null) return null;
    final p = container.querySelector('p, legend, label');
    return _cleanText(p?.text);
  }

  static String _humanizeCustomFieldName(String name) {
    final stripped = name.replaceFirst('profile_field_', '');
    final words = stripped
        .split(RegExp(r'[_\-]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
    return words.isEmpty ? 'Informasi Tambahan' : words;
  }

  static String? _extractDdValue(dom.Element dd) {
    final mailLink = dd.querySelector('a[href^="mailto:"]');
    if (mailLink != null) {
      return _cleanText(mailLink.text);
    }
    return _cleanText(dd.text);
  }

  static bool _isIgnoredProfileSection(String heading) {
    return heading.contains('course') ||
        heading.contains('kursus') ||
        heading.contains('mata kuliah') ||
        heading.contains('miscellaneous') ||
        heading.contains('lain-lain') ||
        heading.contains('reports') ||
        heading.contains('laporan') ||
        heading.contains('privacy') ||
        heading.contains('privasi') ||
        heading.contains('badges') ||
        heading.contains('lencana') ||
        heading.contains('mobile');
  }

  static bool _isIgnoredFieldLabel(String rawLabel) {
    final low = rawLabel.trim().toLowerCase();
    return low.isEmpty ||
        low.contains('course profile') ||
        low.contains('profil kursus') ||
        low.contains('edit profile') ||
        low.contains('ubah profil') ||
        low.contains('browser session') ||
        low.contains('grades overview') ||
        low.contains('forum posts') ||
        low.contains('blog entries');
  }

  static String _canonicalKey(String raw) {
    final low = raw.trim().toLowerCase();
    if (low.contains('nama lengkap') || low == 'fullname' || low == 'full name') {
      return 'fullname';
    }
    if (low == 'username' || low == 'nim' || low.contains('nim / username')) {
      return 'username';
    }
    if (low.contains('id number') || low.contains('nomor induk') || low == 'idnumber') {
      return 'idnumber';
    }
    if (low.contains('email') || low.contains('surel')) return 'email';
    if (low.contains('alamat') || low == 'address') return 'address';
    if (low.contains('city') || low.contains('kota')) return 'city';
    if (low.contains('country') || low.contains('negara')) return 'country';
    if (low.contains('mobile') || low.contains('hp') || low.contains('ponsel') || low == 'phone2') {
      return 'phone2';
    }
    if (low.contains('phone') || low.contains('telepon') || low.contains('telp') || low == 'phone1') {
      return 'phone1';
    }
    if (low.contains('institu')) return 'institution';
    if (low.contains('depart') || low.contains('jurusan') || low.contains('prodi')) {
      return 'department';
    }
    if (low.contains('fakultas') || low.contains('faculty')) return 'faculty';
    if (low.contains('tanggal lahir') || low.contains('tgl lahir') || low.contains('birth') || low == 'dob') {
      return 'birthdate';
    }
    if (low.contains('tempat lahir')) return 'birthplace';
    if (low.contains('timezone') || low.contains('zona waktu')) return 'timezone';
    if (low.contains('first access') || low.contains('pertama')) return 'firstaccess';
    if (low.contains('last access') || low.contains('terakhir')) return 'lastaccess';
    if (low.contains('description') || low.contains('deskripsi')) return 'description';
    return low.replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
  }

  static String _normalizeLabel(String raw) {
    final low = raw.trim().toLowerCase();
    if (low == 'email address' || low == 'alamat email' || low == 'alamat surel') {
      return 'Email';
    }
    if (low == 'city/town' || low == 'kota/kabupaten') return 'Kota';
    if (low == 'country') return 'Negara';
    if (low == 'address') return 'Alamat';
    if (low == 'phone' || low == 'phone 1') return 'Nomor Telepon';
    if (low == 'mobile phone' || low == 'phone 2') return 'Nomor HP';
    if (low == 'institution') return 'Institusi';
    if (low == 'department') return 'Departemen / Prodi';
    if (low == 'id number') return 'Nomor Induk';
    if (low == 'timezone') return 'Zona Waktu';
    if (low == 'first access to site') return 'Pertama Kali Masuk';
    if (low == 'last access to site') return 'Terakhir Aktif';
    if (low == 'description') return 'Deskripsi';
    return raw.trim().replaceAll(RegExp(r':+$'), '').trim();
  }

  static SpadaProfileSection _classifySection(String key, String label) {
    final low = '$key ${label.toLowerCase()}';
    if (key == 'fullname' ||
        key == 'username' ||
        key == 'idnumber' ||
        key == 'institution' ||
        key == 'department' ||
        key == 'faculty' ||
        low.contains('nim') ||
        low.contains('fakultas') ||
        low.contains('prodi') ||
        low.contains('jurusan') ||
        low.contains('angkatan') ||
        low.contains('kelas')) {
      return SpadaProfileSection.identity;
    }
    if (key == 'email' ||
        key == 'address' ||
        key == 'city' ||
        key == 'country' ||
        key == 'phone1' ||
        key == 'phone2' ||
        low.contains('alamat') ||
        low.contains('kota') ||
        low.contains('negara') ||
        low.contains('telepon') ||
        low.contains('whatsapp') ||
        low.contains('kontak')) {
      return SpadaProfileSection.contact;
    }
    if (key == 'firstaccess' || key == 'lastaccess') {
      return SpadaProfileSection.activity;
    }
    return SpadaProfileSection.personal;
  }

  static String? _cleanText(String? raw) {
    if (raw == null) return null;
    final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.isEmpty || collapsed == '-' || collapsed == '\u2014') {
      return null;
    }
    return collapsed;
  }

  static String? _stripHtml(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    if (!raw.contains('<')) return _cleanText(raw);
    return _cleanText(html_parser.parseFragment(raw).text);
  }

  static String? _joinName(String? first, String? last) {
    final parts = [_cleanText(first), _cleanText(last)].whereType<String>().toList();
    if (parts.isEmpty) return null;
    return parts.join(' ');
  }

  static String? _cleanTimezone(String? raw) {
    final v = _cleanText(raw);
    if (v == null || v == '99' || v.toLowerCase().startsWith('server timezone')) {
      return null;
    }
    return v;
  }

  static String? _countryName(String? raw) {
    final v = _cleanText(raw);
    if (v == null) return null;
    if (v.toUpperCase() == 'ID') return 'Indonesia';
    return v;
  }

  static String? _formatEpochSec(Object? raw) {
    final sec = (raw as num?)?.toInt();
    if (sec == null || sec <= 0) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(sec * 1000);
    const months = <String>[
      'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
      'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
    ];
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}, $hh:$mm';
  }
}
