import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../core/security/tls_trust_helper.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/synced_cookie.dart';
import '../../data/repositories/site_repository.dart';

/// Mengekstrak, menormalkan, mengunduh, dan menyimpan cache lokal foto profil
/// asli pengguna SPADA/Moodle agar tampil instan tanpa menaruh sesi di jaringan.
abstract final class SpadaAvatarHelper {
  static final Set<String> _inFlight = <String>{};

  /// Mengembalikan `true` jika [rawUrl] mengarah ke foto profil unggahan
  /// pengguna/kustom, bukan gambar siluet bawaan Moodle (`defaultuserpic` / `/u/f`).
  static bool isCustomAvatarUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        !uri.hasAuthority) {
      return false;
    }
    final lowerPath = uri.path.toLowerCase();
    final lowerFull = uri.toString().toLowerCase();
    if (lowerFull.contains('defaultuserpic')) return false;
    if ((lowerPath.contains('/theme/image.php') || lowerPath.contains('/pix/')) &&
        RegExp(r'/u/f\d*(?:\.[a-z0-9]+)?$').hasMatch(lowerPath)) {
      return false;
    }
    if (uri.queryParameters['image']?.toLowerCase().startsWith('u/f') ?? false) {
      return false;
    }
    return true;
  }

  /// Menormalkan URL foto profil Moodle dan meningkatkan thumbnail kecil `/f2`
  /// ke resolusi lebih tajam `/f1` bila berasal dari `pluginfile.php/.../user/icon/`.
  static String? normalizeHighResAvatarUrl(
    String? rawUrl, {
    String? fallbackClassAttr,
    String? baseUrl,
  }) {
    if (fallbackClassAttr != null &&
        fallbackClassAttr.toLowerCase().contains('defaultuserpic')) {
      return null;
    }
    final cleaned = rawUrl?.trim().replaceAll('&amp;', '&');
    if (cleaned == null || cleaned.isEmpty) return null;

    var uri = Uri.tryParse(cleaned);
    if (uri == null) return null;
    if (!uri.hasScheme && baseUrl != null) {
      final base = Uri.tryParse(baseUrl);
      if (base != null && base.hasAuthority) {
        uri = base.resolveUri(uri);
      }
    }
    final resolved = uri.toString();
    if (!isCustomAvatarUrl(resolved)) return null;

    final pathLower = uri.path.toLowerCase();
    if (pathLower.contains('/user/icon/') && pathLower.endsWith('/f2')) {
      final upgradedPath =
          '${uri.path.substring(0, uri.path.length - 1)}1';
      return uri.replace(path: upgradedPath).toString();
    }
    return resolved;
  }

  /// Mengekstrak URL foto profil asli dari HTML halaman Moodle (`.userpicture`).
  static String? extractAvatarUrlFromHtml(
    String html, {
    String? baseUrl,
  }) {
    if (html.isEmpty) return null;
    final imgMatches = RegExp(
      r'<img\b[^>]*>',
      caseSensitive: false,
    ).allMatches(html);

    for (final m in imgMatches) {
      final tag = m.group(0) ?? '';
      final classAttr = _readAttr(tag, 'class');
      if (classAttr == null ||
          !classAttr.toLowerCase().contains('userpicture')) {
        continue;
      }
      if (classAttr.toLowerCase().contains('defaultuserpic')) {
        return null;
      }
      final src = _readAttr(tag, 'src');
      return normalizeHighResAvatarUrl(
        src,
        fallbackClassAttr: classAttr,
        baseUrl: baseUrl,
      );
    }
    return null;
  }

  static String? _readAttr(String tag, String attrName) {
    final re = RegExp(
      '\\b$attrName\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')',
      caseSensitive: false,
    );
    final match = re.firstMatch(tag);
    return match?.group(1) ?? match?.group(2);
  }

  /// Mengecek apakah byte diawali magic header gambar yang sah (JPEG/PNG/GIF/WebP).
  static bool looksLikeImageBytes(List<int> bytes) {
    if (bytes.length < 12) return false;
    // PNG: 89 50 4E 47
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return true;
    }
    // GIF: GIF87a / GIF89a
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return true;
    }
    // WebP: RIFF....WEBP
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    return false;
  }

  /// Mengunduh dan menyimpan foto profil ke cache lokal aplikasi apabila URL
  /// berubah atau file cache belum tersedia. Mengembalikan path file yang valid.
  static Future<String?> syncAvatarToLocalCache({
    required SiteProfile site,
    required SiteRepository sites,
    String? avatarUrl,
    Dio? dio,
    String? cacheDirOverride,
  }) async {
    final normalized = normalizeHighResAvatarUrl(
      avatarUrl,
      baseUrl: site.baseUrl,
    );
    if (normalized == null) return null;
    if (!_inFlight.add(site.id)) return null;

    try {
      final meta = await sites.readSessionMeta(site.id) ?? <String, dynamic>{};
      final existingUrl = meta['avatarUrl']?.toString();
      final existingPath = meta['avatarPath']?.toString();
      if (existingUrl == normalized &&
          existingPath != null &&
          existingPath.isNotEmpty) {
        final file = File(existingPath);
        if (await file.exists() && await file.length() > 100) {
          return existingPath;
        }
      }

      final baseDirPath =
          cacheDirOverride ?? p.join(await getDatabasesPath(), 'avatars');
      final dir = Directory(baseDirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final safeId = site.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final targetPath = p.join(dir.path, 'avatar_$safeId.img');

      final client = dio ?? TlsTrustHelper.createConfiguredDio();
      final ownsClient = dio == null;
      try {
        final bytes = await _downloadWithSessionFallback(
          client: client,
          site: site,
          sites: sites,
          avatarUrl: normalized,
          wsToken: meta['wsToken']?.toString(),
        );
        if (bytes == null || !looksLikeImageBytes(bytes)) {
          return null;
        }

        final tmpFile = File('$targetPath.tmp');
        await tmpFile.writeAsBytes(bytes, flush: true);
        final targetFile = File(targetPath);
        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        await tmpFile.rename(targetPath);

        final latestMeta =
            await sites.readSessionMeta(site.id) ?? <String, dynamic>{};
        await sites.saveSessionMeta(site.id, <String, dynamic>{
          ...latestMeta,
          'avatarUrl': normalized,
          'avatarPath': targetPath,
          'avatarChecked': true,
        });
        return targetPath;
      } finally {
        if (ownsClient) {
          client.close(force: true);
        }
      }
    } catch (_) {
      return null;
    } finally {
      _inFlight.remove(site.id);
    }
  }

  static Future<Uint8List?> _downloadWithSessionFallback({
    required Dio client,
    required SiteProfile site,
    required SiteRepository sites,
    required String avatarUrl,
    String? wsToken,
  }) async {
    final uri = Uri.tryParse(avatarUrl);
    if (uri == null) return null;

    final candidates = <Uri>[];
    final token = wsToken?.trim();
    if (token != null &&
        token.isNotEmpty &&
        uri.path.contains('/pluginfile.php/') &&
        !uri.path.contains('/webservice/pluginfile.php/')) {
      final wsPath = uri.path.replaceFirst(
        '/pluginfile.php/',
        '/webservice/pluginfile.php/',
      );
      final q = Map<String, String>.from(uri.queryParameters);
      q['token'] = token;
      candidates.add(uri.replace(path: wsPath, queryParameters: q));
    }
    candidates.add(uri);

    SyncedCookieSet? cookies;
    try {
      cookies = await sites.readCookies(site.id);
    } catch (_) {}
    final ua = UserAgentHelper.ensureValid(site.userAgent);

    for (final candidate in candidates) {
      try {
        final cookieHeader = cookies?.toCookieHeader(uri: candidate) ?? '';
        final resp = await client.getUri<List<int>>(
          candidate,
          options: Options(
            followRedirects: true,
            maxRedirects: 3,
            responseType: ResponseType.bytes,
            validateStatus: (s) => s != null && s < 500,
            headers: <String, Object>{
              'User-Agent': ua,
              'Accept': 'image/webp,image/png,image/jpeg,image/*,*/*;q=0.8',
              if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
            },
          ),
        );
        if ((resp.statusCode ?? 0) != 200 || resp.data == null) continue;
        final contentType =
            resp.headers.value('content-type')?.toLowerCase() ?? '';
        if (contentType.contains('text/html')) continue;
        final raw = Uint8List.fromList(resp.data!);
        if (looksLikeImageBytes(raw)) {
          return raw;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Menghapus cache file foto profil saat pengguna keluar sesi.
  static Future<void> clearCachedAvatar(
    SiteRepository sites,
    SiteProfile site, {
    String? existingPathHint,
  }) async {
    try {
      final pathToRemove =
          existingPathHint ?? (await sites.readSessionMeta(site.id))?['avatarPath']?.toString();
      if (pathToRemove != null && pathToRemove.isNotEmpty) {
        final file = File(pathToRemove);
        if (await file.exists()) {
          await file.delete();
        }
      }
    } catch (_) {}
  }
}

