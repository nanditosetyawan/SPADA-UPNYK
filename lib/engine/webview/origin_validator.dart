import '../../data/models/site_profile.dart';

/// Memvalidasi asal (origin/URL) pemanggil JS Bridge terhadap profil situs.
///
/// Host diizinkan jika sama dengan, atau subdomain sah dari, host `baseUrl`
/// atau host absolut yang tertulis di `loginUrlPattern`. Skema `https` pada
/// baseUrl tidak boleh diturunkan ke `http`.
class OriginValidator {
  OriginValidator._(this._hosts, this._requireHttps);

  factory OriginValidator({
    required String baseUrl,
    required String loginUrlPattern,
  }) {
    final hosts = <String>{};
    final base = Uri.tryParse(baseUrl.trim());
    final requireHttps = base?.scheme == 'https';
    final baseHost = base?.host.toLowerCase() ?? '';
    if (baseHost.isNotEmpty) hosts.add(baseHost);

    // Ambil host absolut dari pola login (URL penuh atau regex berisi URL).
    final absolute = RegExp(
      r'https?:(?:\\?/){2}([A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?(?:\\?\.[A-Za-z0-9\-]+)+)',
    );
    for (final m in absolute.allMatches(loginUrlPattern)) {
      final host = m.group(1)!.replaceAll(r'\', '').toLowerCase();
      if (host.isNotEmpty) hosts.add(host);
    }
    return OriginValidator._(hosts, requireHttps);
  }

  factory OriginValidator.fromProfile(SiteProfile site) => OriginValidator(
        baseUrl: site.baseUrl,
        loginUrlPattern: site.loginUrlPattern,
      );

  final Set<String> _hosts;
  final bool _requireHttps;

  /// Host dasar yang dikenali (untuk diagnostik).
  Set<String> get allowedHosts => Set.unmodifiable(_hosts);

  /// [origin] boleh berupa origin (`https://host`) atau URL lengkap.
  bool isAllowed(String? origin) {
    if (origin == null) return false;
    final raw = origin.trim();
    if (raw.isEmpty || raw == 'null') return false;
    final uri = Uri.tryParse(raw);
    if (uri == null) return false;
    return isUriAllowed(uri);
  }

  bool isUriAllowed(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') return false;
    if (_requireHttps && scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    for (final allowed in _hosts) {
      if (host == allowed || host.endsWith('.$allowed')) return true;
    }
    return false;
  }
}

