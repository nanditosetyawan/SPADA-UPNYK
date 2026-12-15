import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../engine/moodle/spada_avatar_helper.dart';
import 'chipset_visual_resolver.dart';

/// Mengunduh 1 gambar chipset resmi online khusus perangkat saat pertama kali
/// dibuka, lalu menyimpannya permanen di cache lokal perangkat agar kunjungan
/// berikutnya instan 100% offline tanpa membebani ukuran APK.
class ChipsetImageCache {
  ChipsetImageCache({
    Dio? dio,
    Future<Directory?> Function()? cacheDirProvider,
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 7),
                receiveTimeout: const Duration(seconds: 10),
                sendTimeout: const Duration(seconds: 7),
              ),
            ),
        _cacheDirProvider = cacheDirProvider ?? _defaultCacheDir;

  final Dio _dio;
  final Future<Directory?> Function() _cacheDirProvider;
  final Map<String, Uint8List> _memory = <String, Uint8List>{};

  static const int _maxBytes = 2 * 1024 * 1024;
  static const String _userAgent =
      'WebVaultSpadaApp/1.0 (https://spada.upnyk.ac.id)';

  Future<Uint8List?> loadForProfile(ChipsetVisualProfile profile) async {
    final url = profile.onlineImageUrl?.trim();
    if (url == null || url.isEmpty) return null;

    final key = profile.onlineCacheKey;
    final memHit = _memory[key];
    if (memHit != null && memHit.isNotEmpty) return memHit;

    // 1. Cek cache disk lokal dulu (instan & hemat kuota).
    File? diskFile;
    try {
      final dir = await _cacheDirProvider();
      if (dir != null) {
        diskFile = File(p.join(dir.path, '$key.img'));
        if (await diskFile.exists()) {
          final existing = await diskFile.readAsBytes();
          if (existing.isNotEmpty &&
              existing.length <= _maxBytes &&
              SpadaAvatarHelper.looksLikeImageBytes(existing)) {
            _memory[key] = existing;
            return existing;
          }
        }
      }
    } catch (_) {}

    // 2. Unduh hanya 1 gambar resmi untuk SoC perangkat ini.
    try {
      final resp = await _dio.get<List<int>>(
        url,
        options: Options(
          followRedirects: true,
          maxRedirects: 3,
          responseType: ResponseType.bytes,
          validateStatus: (s) => s != null && s < 500,
          headers: const <String, Object>{
            'User-Agent': _userAgent,
            'Accept': 'image/webp,image/png,image/*;q=0.8',
          },
        ),
      );
      if ((resp.statusCode ?? 0) != 200 || resp.data == null) return null;
      final contentType =
          resp.headers.value('content-type')?.toLowerCase() ?? '';
      if (contentType.contains('text/html')) return null;

      final bytes = Uint8List.fromList(resp.data!);
      if (bytes.isEmpty ||
          bytes.length > _maxBytes ||
          !SpadaAvatarHelper.looksLikeImageBytes(bytes)) {
        return null;
      }

      _memory[key] = bytes;
      if (diskFile != null) {
        try {
          await diskFile.parent.create(recursive: true);
          await diskFile.writeAsBytes(bytes, flush: true);
        } catch (_) {}
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static Future<Directory?> _defaultCacheDir() async {
    try {
      final dbPath = await getDatabasesPath();
      final root = p.dirname(dbPath);
      return Directory(p.join(root, 'chipset_cache'));
    } catch (_) {
      return null;
    }
  }
}

