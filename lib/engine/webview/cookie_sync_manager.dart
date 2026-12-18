import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/security/secure_vault_service.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/synced_cookie.dart';
import 'origin_validator.dart';

/// Hasil sinkronisasi cookie.
enum CookieSyncResult {
  /// Cookie WebView disalin ke brankas.
  savedToVault,

  /// Cookie brankas disuntikkan ke WebView.
  restoredToWebView,

  /// Tidak ada perubahan yang perlu dilakukan.
  upToDate,

  /// Tidak ada cookie untuk disinkronkan.
  nothingToSync,

  /// Terjadi kesalahan (tanpa detail yang mengandung nilai cookie).
  failed,
}

/// Sinkronisasi dua arah antara CookieManager WebView dan SecureVaultService.
///
/// HANYA boleh dipakai di Main UI Isolate: CookieManager bergantung pada
/// WebView engine di thread UI dan tidak boleh dipanggil dari Background
/// Isolate.
class CookieSyncManager {
  CookieSyncManager(
    this._vault, {
    CookieManager? cookieManager,
    int Function()? clock,
  })  : _cookies = cookieManager ?? CookieManager.instance(),
        _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SecureVaultService _vault;
  final CookieManager _cookies;
  final int Function() _now;

  /// Waktu sinkronisasi terakhir dari WebView -> brankas, per siteId.
  final Map<String, int> _lastWebViewSyncAt = <String, int>{};

  Future<int> _readLastSyncAt(String siteId) async {
    final persisted = await _vault.readWebViewSyncAt(siteId);
    if (persisted == null || persisted <= 0) {
      _lastWebViewSyncAt.remove(siteId);
      return 0;
    }
    _lastWebViewSyncAt[siteId] = persisted;
    return persisted;
  }

  Future<void> _saveLastSyncAt(String siteId, int timestampMs) async {
    _lastWebViewSyncAt[siteId] = timestampMs;
    await _vault.writeWebViewSyncAt(siteId, timestampMs);
  }

  /// Salin seluruh cookie situs dari WebView ke brankas.
  ///
  /// Jika WebView tidak punya cookie, brankas tidak ditimpa agar sesi
  /// tersimpan tidak hilang.
  Future<CookieSyncResult> syncFromWebView(
    SiteProfile site, {
    InAppWebViewController? controller,
  }) async {
    try {
      final validator = OriginValidator.fromProfile(site);
      final urls = <Uri>{Uri.parse(site.baseUrl)};
      final keepAlive = Uri.tryParse(site.keepAliveUrl);
      if (keepAlive != null && validator.isUriAllowed(keepAlive)) {
        urls.add(keepAlive);
      }

      final merged = <String, SyncedCookie>{};
      final nowMs = _now();
      for (final url in urls) {
        final list = await _cookies.getCookies(
          url: WebUri.uri(url),
          webViewController: controller,
        );
        for (final c in list) {
          final domain = (c.domain == null || c.domain!.isEmpty) ? url.host : c.domain!;
          final cookie = SyncedCookie(
            name: c.name,
            value: c.value?.toString() ?? '',
            domain: domain,
            path: c.path ?? '/',
            expiresDate: c.expiresDate,
            isSecure: c.isSecure ?? false,
            isHttpOnly: c.isHttpOnly ?? false,
          );
          if (cookie.isExpired(nowMs: nowMs)) continue;
          merged['${cookie.domain}|${cookie.path}|${cookie.name}'] = cookie;
        }
      }
      if (merged.isEmpty) return CookieSyncResult.nothingToSync;

      final set = SyncedCookieSet(
        syncedAt: nowMs,
        domain: Uri.parse(site.baseUrl).host,
        cookies: merged.values.toList(growable: false),
      );
      await _vault.writeCookies(site.id, set.toMap());
      await _saveLastSyncAt(site.id, nowMs);
      return CookieSyncResult.savedToVault;
    } catch (_) {
      return CookieSyncResult.failed;
    }
  }

  /// Suntikkan cookie brankas ke WebView jika lebih baru daripada sinkronisasi
  /// WebView terakhir. Panggil sebelum URL dimuat.
  Future<CookieSyncResult> restoreToWebView(SiteProfile site) async {
    try {
      final map = await _vault.readCookies(site.id);
      if (map == null) return CookieSyncResult.nothingToSync;
      final set = SyncedCookieSet.fromMap(map);
      if (set.cookies.isEmpty) return CookieSyncResult.nothingToSync;

      final lastWebView = await _readLastSyncAt(site.id);
      if (set.syncedAt <= lastWebView) {
        final vaultSession = set.cookies
            .where((c) => c.name.toLowerCase().contains('moodlesession'))
            .map((c) => c.value)
            .firstOrNull;
        try {
          final live = await _cookies.getCookies(url: WebUri(site.baseUrl));
          final liveSession = live
              .where((c) => c.name.toLowerCase().contains('moodlesession'))
              .map((c) => c.value?.toString() ?? '')
              .firstOrNull;
          final webViewInSync = live.isNotEmpty &&
              (vaultSession == null || liveSession == vaultSession);
          if (webViewInSync) return CookieSyncResult.upToDate;
        } catch (_) {
          return CookieSyncResult.upToDate;
        }
      }

      final base = Uri.parse(site.baseUrl);
      final validator = OriginValidator.fromProfile(site);
      final nowMs = _now();
      var injected = 0;
      for (final c in set.cookies) {
        if (c.isExpired(nowMs: nowMs)) continue;
        final bare = c.domain.startsWith('.') ? c.domain.substring(1) : c.domain;
        if (!validator.isUriAllowed(Uri(scheme: 'https', host: bare))) continue;
        final isHostOnly = !c.domain.startsWith('.');
        final url = Uri(scheme: base.scheme, host: bare, port: base.hasPort ? base.port : null);
        final ok = await _cookies.setCookie(
          url: WebUri.uri(url),
          name: c.name,
          value: c.value,
          path: c.path,
          domain: isHostOnly ? null : c.domain,
          expiresDate: c.expiresDate,
          isSecure: c.isSecure,
          isHttpOnly: c.isHttpOnly,
        );
        if (ok) injected++;
      }
      if (injected == 0) return CookieSyncResult.nothingToSync;
      await _saveLastSyncAt(site.id, set.syncedAt);
      return CookieSyncResult.restoredToWebView;
    } catch (_) {
      return CookieSyncResult.failed;
    }
  }

  /// Hapus cookie WebView untuk situs (mis. setelah logout manual).
  Future<void> clearWebViewCookies(SiteProfile site) async {
    final baseUri = Uri.parse(site.baseUrl);
    final webUri = WebUri(site.baseUrl);
    final list = await _cookies.getCookies(url: webUri);
    for (final c in list) {
      await _cookies.deleteCookie(
        url: webUri,
        name: c.name,
        path: c.path ?? '/',
        domain: c.domain,
      );
    }
    await _cookies.deleteCookies(url: webUri);
    if (baseUri.host.isNotEmpty) {
      await _cookies.deleteCookies(url: webUri, domain: baseUri.host);
      await _cookies.deleteCookies(url: webUri, domain: '.${baseUri.host}');
    }
    _lastWebViewSyncAt.remove(site.id);
    await _vault.deleteWebViewSyncAt(site.id);
  }
}

