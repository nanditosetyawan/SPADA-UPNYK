/// Pembuat dan validator User-Agent mobile Chrome (tanpa penanda WebView).
abstract final class UserAgentHelper {
  static const int defaultChromeMajor = 131;
  static const String defaultAndroidVersion = '14';
  static const String defaultDevice = 'Pixel 8';

  /// User-Agent statis bawaan.
  static const String defaultUserAgent =
      'Mozilla/5.0 (Linux; Android $defaultAndroidVersion; $defaultDevice) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/$defaultChromeMajor.0.0.0 Mobile Safari/537.36';

  static String generate({
    int chromeMajor = defaultChromeMajor,
    String androidVersion = defaultAndroidVersion,
    String device = defaultDevice,
  }) {
    return 'Mozilla/5.0 (Linux; Android $androidVersion; $device) '
        'AppleWebKit/537.36 (KHTML, like Gecko) '
        'Chrome/$chromeMajor.0.0.0 Mobile Safari/537.36';
  }

  /// Menghapus token `; wv` dan `Version/x.x` bawaan WebView Android.
  static String stripWebViewToken(String userAgent) {
    return userAgent
        .replaceAll(RegExp(r';\s*wv\b'), '')
        .replaceAll(RegExp(r'\s*Version/\d+(?:\.\d+)*'), '')
        .trim();
  }

  /// True jika string tampak seperti Chrome mobile asli, bukan WebView.
  static bool isValid(String userAgent) {
    final ua = userAgent.trim();
    if (ua.isEmpty) return false;
    if (!ua.startsWith('Mozilla/5.0')) return false;
    if (RegExp(r';\s*wv\b').hasMatch(ua)) return false;
    if (!RegExp(r'Chrome/\d+\.').hasMatch(ua)) return false;
    if (!ua.contains('Mobile')) return false;
    if (!ua.contains('Android')) return false;
    return true;
  }

  /// Mengembalikan [userAgent] bersih jika valid, jika tidak nilai bawaan.
  static String ensureValid(String? userAgent) {
    if (userAgent == null) return defaultUserAgent;
    final cleaned = stripWebViewToken(userAgent);
    return isValid(cleaned) ? cleaned : defaultUserAgent;
  }
}

