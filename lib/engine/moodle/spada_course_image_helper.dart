import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../core/security/tls_trust_helper.dart';
import '../../core/utils/user_agent_helper.dart';
import '../../data/models/site_course.dart';
import '../../data/models/site_profile.dart';
import '../../data/models/synced_cookie.dart';
import '../../data/repositories/academic_repository.dart';
import '../../data/repositories/site_repository.dart';
import 'spada_avatar_helper.dart';

/// Mengekstrak, menormalkan, mengunduh, dan menyimpan cache lokal gambar banner
/// mata kuliah asli dari SPADA/Moodle (`courseimage`) agar tampil instan dan
/// hemat baterai pada kartu mata kuliah di Beranda.
abstract final class SpadaCourseImageHelper {
  static const int _maxImageBytes = 3 * 1024 * 1024; // 3 MB batas aman
  static const int _chunkConcurrency = 3;
  static final Set<String> _inFlightSites = <String>{};

  static final RegExp _dataRasterPattern = RegExp(
    r'^data:image/(png|jpe?g|webp|gif);base64,([A-Za-z0-9+/=\s]+)$',
    caseSensitive: false,
  );

  /// Menormalkan nilai `courseimage` dari Moodle.
  ///
  /// Mengembalikan `null` untuk placeholder SVG bawaan Moodle
  /// (`data:image/svg+xml...`, file `.svg`, atau ikon `/pix/f/`) sehingga UI
  /// memakai cover geometris Soft-UI yang bersih & konsisten.
  static String? normalizeCourseImageUrl(
    String? rawUrl, {
    String? baseUrl,
  }) {
    final cleaned = rawUrl?.trim().replaceAll('&amp;', '&');
    if (cleaned == null || cleaned.isEmpty) return null;

    final lower = cleaned.toLowerCase();
    if (lower.startsWith('data:image/svg+xml')) return null;
    if (_dataRasterPattern.hasMatch(cleaned)) return cleaned;

    var uri = Uri.tryParse(cleaned);
    if (uri == null) return null;
    if (!uri.hasScheme && baseUrl != null) {
      final base = Uri.tryParse(baseUrl);
      if (base != null && base.hasAuthority) {
        uri = base.resolveUri(uri);
      }
    }
    if ((uri.scheme != 'http' && uri.scheme != 'https') || !uri.hasAuthority) {
      return null;
    }

    final lowerPath = uri.path.toLowerCase();
    if (lowerPath.endsWith('.svg') ||
        lowerPath.contains('/pix/f/') ||
        lowerPath.contains('/course/defaultimage') ||
        lowerPath.contains('course_defaultimage')) {
      return null;
    }
    if (uri.queryParameters['image']?.toLowerCase().contains('default') ??
        false) {
      return null;
    }
    return uri.toString();
  }

  /// Mendekode data URI raster (`data:image/png;base64,...`) bila server
  /// menyematkan gambar raster langsung di JSON.
  static Uint8List? tryDecodeDataUriRaster(String rawUrl) {
    final match = _dataRasterPattern.firstMatch(rawUrl.trim());
    if (match == null) return null;
    try {
      final b64 = match.group(2)!.replaceAll(RegExp(r'\s+'), '');
      final bytes = base64Decode(b64);
      if (bytes.length > _maxImageBytes) return null;
      return SpadaAvatarHelper.looksLikeImageBytes(bytes) ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  /// Mengunduh gambar banner mata kuliah yang belum ada di cache lokal (atau URL
  /// gambarnya baru berubah). Hanya berjalan untuk matkul yang memiliki
  /// `courseImageUrl` valid; aman bila gagal atau offline (tidak melempar error).
  static Future<int> syncCourseImagesToLocalCache({
    required SiteProfile site,
    required SiteRepository sites,
    required AcademicRepository academic,
    required List<SiteCourse> courses,
    Dio? dio,
    String? cacheDirOverride,
  }) async {
    final candidates = <SiteCourse>[];
    for (final c in courses) {
      final url = c.courseImageUrl?.trim();
      if (url == null || url.isEmpty) continue;
      final existingPath = c.courseImagePath?.trim();
      if (existingPath != null && existingPath.isNotEmpty) {
        try {
          final file = File(existingPath);
          if (await file.exists() && await file.length() >= 12) {
            continue;
          }
        } catch (_) {}
      }
      candidates.add(c);
    }
    if (candidates.isEmpty) return 0;
    if (!_inFlightSites.add(site.id)) return 0;

    final client = dio ?? TlsTrustHelper.createConfiguredDio();
    final ownsClient = dio == null;
    var savedCount = 0;

    try {
      final baseDirPath = cacheDirOverride ??
          p.join(await getDatabasesPath(), 'course_images');
      final dir = Directory(baseDirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      Map<String, dynamic>? meta;
      SyncedCookieSet? cookies;
      try {
        meta = await sites.readSessionMeta(site.id);
        cookies = await sites.readCookies(site.id);
      } catch (_) {}
      final wsToken = meta?['wsToken']?.toString();
      final ua = UserAgentHelper.ensureValid(site.userAgent);

      for (var i = 0; i < candidates.length; i += _chunkConcurrency) {
        final chunk = candidates.skip(i).take(_chunkConcurrency);
        final results = await Future.wait<bool>(
          chunk.map((course) async {
            final url = course.courseImageUrl!;
            final bytes = tryDecodeDataUriRaster(url) ??
                await _downloadRasterImage(
                  client: client,
                  imageUrl: url,
                  wsToken: wsToken,
                  cookies: cookies,
                  userAgent: ua,
                );
            if (bytes == null || !SpadaAvatarHelper.looksLikeImageBytes(bytes)) {
              return false;
            }
            final safeCourseId =
                course.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
            final targetPath = p.join(dir.path, 'course_$safeCourseId.img');
            final tmpFile = File('$targetPath.tmp');
            await tmpFile.writeAsBytes(bytes, flush: true);
            final targetFile = File(targetPath);
            if (await targetFile.exists()) {
              await targetFile.delete();
            }
            await tmpFile.rename(targetPath);
            await academic.updateCourseImagePath(course.id, targetPath);
            return true;
          }),
        );
        savedCount += results.where((ok) => ok).length;
      }
    } catch (_) {
      // Cache gambar bersifat best-effort agar tidak mengganggu sinkronisasi inti.
    } finally {
      if (ownsClient) {
        client.close(force: true);
      }
      _inFlightSites.remove(site.id);
    }

    return savedCount;
  }

  static Future<Uint8List?> _downloadRasterImage({
    required Dio client,
    required String imageUrl,
    required String? wsToken,
    required SyncedCookieSet? cookies,
    required String userAgent,
  }) async {
    final uri = Uri.tryParse(imageUrl);
    if (uri == null) return null;

    final uris = <Uri>[];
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
      uris.add(uri.replace(path: wsPath, queryParameters: q));
    }
    uris.add(uri);

    for (final candidate in uris) {
      try {
        final cookieHeader = cookies?.toCookieHeader(uri: candidate) ?? '';
        final resp = await client.getUri<List<int>>(
          candidate,
          options: Options(
            followRedirects: true,
            maxRedirects: 3,
            receiveTimeout: const Duration(seconds: 8),
            responseType: ResponseType.bytes,
            validateStatus: (s) => s != null && s < 500,
            headers: <String, Object>{
              'User-Agent': userAgent,
              'Accept': 'image/webp,image/png,image/jpeg,image/*,*/*;q=0.8',
              if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
            },
          ),
        );
        if ((resp.statusCode ?? 0) != 200 || resp.data == null) continue;
        final contentType =
            resp.headers.value('content-type')?.toLowerCase() ?? '';
        if (contentType.contains('text/html') ||
            contentType.contains('image/svg')) {
          continue;
        }
        if (resp.data!.length > _maxImageBytes) continue;
        final raw = Uint8List.fromList(resp.data!);
        if (SpadaAvatarHelper.looksLikeImageBytes(raw)) {
          return raw;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Menghapus seluruh file gambar banner matkul milik [siteId] saat logout
  /// atau pergantian akun agar tidak ada kebocoran visual lintas akun.
  static Future<void> clearCachedCourseImages(
    String siteId, {
    String? cacheDirOverride,
  }) async {
    try {
      final baseDirPath = cacheDirOverride ??
          p.join(await getDatabasesPath(), 'course_images');
      final dir = Directory(baseDirPath);
      if (!await dir.exists()) return;
      final safePrefix =
          'course_${siteId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}_';
      await for (final entity in dir.list()) {
        if (entity is File && p.basename(entity.path).startsWith(safePrefix)) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }
}

