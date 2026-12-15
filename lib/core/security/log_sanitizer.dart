/// Penyensor token, cookie, dan password sebelum teks ditulis ke log.
abstract final class LogSanitizer {
  static const String redacted = '[REDACTED]';

  static const String _keys =
      r'password|passwd|pwd|pass|token|wstoken|privatetoken|logintoken|sesskey|'
      r'session|sessionid|moodlesession|cookiesession1|authorization|auth|'
      r'secret|totp|otp|access_token|refresh_token|api[_-]?key|csrf|xsrf|'
      r'username|user';

  // Header Cookie / Set-Cookie: seluruh baris disensor.
  static final RegExp _cookieHeader = RegExp(
    r'((?:set-)?cookie\s*[:=]\s*)[^\r\n]*',
    caseSensitive: false,
  );

  // Bearer xxx / Basic xxx
  static final RegExp _authScheme = RegExp(
    r'\b(bearer|basic)(\s+)[A-Za-z0-9._~+/=\-]+',
    caseSensitive: false,
  );

  // JSON: "password":"nilai"
  static final RegExp _jsonPair = RegExp(
    r'("(?:' + _keys + r')"\s*:\s*)("(?:[^"\\]|\\.)*"|[^,}\s]+)',
    caseSensitive: false,
  );

  // key=value atau key: value (query string, form, teks biasa)
  static final RegExp _kvPair = RegExp(
    r'\b((?:' + _keys + r')\s*[=:]\s*)[^&\s,;"' "'" r']+',
    caseSensitive: false,
  );

  // String panjang mirip token (hex/base64url >= 32 karakter).
  static final RegExp _longToken = RegExp(r'\b[A-Za-z0-9_\-]{32,}\b');

  /// Menyensor [input] dan mengembalikan teks aman untuk log.
  static String sanitize(String? input) {
    if (input == null || input.isEmpty) return '';
    var out = input;
    out = out.replaceAllMapped(_cookieHeader, (m) => '${m[1]}$redacted');
    out = out.replaceAllMapped(_authScheme, (m) => '${m[1]}${m[2]}$redacted');
    out = out.replaceAllMapped(_jsonPair, (m) => '${m[1]}"$redacted"');
    out = out.replaceAllMapped(_kvPair, (m) => '${m[1]}$redacted');
    out = out.replaceAll(_longToken, redacted);
    return out;
  }

  /// Menyensor nilai query-string sensitif pada URL; path tetap utuh.
  static String sanitizeUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasQuery) return sanitize(url);
    final sensitive = RegExp('^(?:$_keys)\$', caseSensitive: false);
    final params = <String, List<String>>{};
    uri.queryParametersAll.forEach((k, v) {
      params[k] = sensitive.hasMatch(k) ? <String>[redacted] : v;
    });
    return uri.replace(queryParameters: params).toString();
  }

  /// Menyensor pesan error/exception sebelum dicatat.
  static String sanitizeError(Object error) => sanitize(error.toString());
}

