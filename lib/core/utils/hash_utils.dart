import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Utilitas hash SHA-256 untuk deduplikasi notifikasi.
abstract final class HashUtils {
  static String sha256Hex(String input) =>
      sha256.convert(utf8.encode(input)).toString();

  /// Hash deduplikasi notifikasi. Bila [externalId] ada, identitas ditentukan
  /// oleh situs dan ID eksternal; jika tidak, oleh judul, isi, dan URL.
  static String notificationHash({
    required String siteId,
    String? externalId,
    required String title,
    required String body,
    String? targetUrl,
  }) {
    const sep = '\u0000';
    final id = externalId?.trim();
    final material = (id != null && id.isNotEmpty)
        ? 'id$sep$siteId$sep$id'
        : 'content$sep$siteId$sep${title.trim()}$sep${body.trim()}$sep${targetUrl?.trim() ?? ''}';
    return sha256Hex(material);
  }
}

