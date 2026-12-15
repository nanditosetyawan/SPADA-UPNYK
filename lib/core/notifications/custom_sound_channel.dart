import 'dart:async';

import 'package:flutter/services.dart';

import '../constants/app_constants.dart';

/// Hasil pemilihan atau impor file audio notifikasi dari perangkat.
class CustomSoundPickResult {
  const CustomSoundPickResult({
    required this.uri,
    required this.title,
  });

  final String uri;
  final String title;
}

/// Jembatan MethodChannel ke `MainActivity.kt` (`webvault/sounds`) untuk memilih
/// file audio lokal atau nada sistem Android serta memutar pratinjau suara.
class CustomSoundChannel {
  CustomSoundChannel({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(AppConstants.soundChannelName);

  final MethodChannel _channel;
  final StreamController<String> _completedCtrl =
      StreamController<String>.broadcast();
  bool _handlerAttached = false;

  /// Memancarkan nilai `sound` setiap kali pemutaran pratinjau di native selesai.
  Stream<String> get onPreviewCompleted {
    if (!_handlerAttached) {
      _handlerAttached = true;
      try {
        _channel.setMethodCallHandler(_handleNativeCall);
      } catch (_) {}
    }
    return _completedCtrl.stream;
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onPreviewCompleted') {
      final sound = call.arguments?.toString();
      if (sound != null && sound.isNotEmpty && !_completedCtrl.isClosed) {
        _completedCtrl.add(sound);
      }
    }
    return null;
  }

  /// Membuka pemilih file audio Android (`ACTION_OPEN_DOCUMENT`), menyalin ke
  /// MediaStore Notifications/WebVault (API 29+) atau FileProvider, lalu
  /// mengembalikan URI siap pakai untuk NotificationChannel.
  Future<CustomSoundPickResult?> pickAudioFile() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('pickAudioFile');
      return _parseResult(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw CustomSoundException(e.message ?? 'Gagal mengimpor file audio.');
    }
  }

  /// Membuka pemilih nada notifikasi bawaan Android (`RingtoneManager`).
  Future<CustomSoundPickResult?> pickSystemRingtone({String? existingUri}) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'pickSystemRingtone',
        <String, Object?>{
          if (existingUri != null && existingUri.isNotEmpty)
            'existingUri': existingUri,
        },
      );
      return _parseResult(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw CustomSoundException(e.message ?? 'Gagal memilih nada sistem.');
    }
  }

  /// Memutar pratinjau suara (nama raw `notif_*` maupun URI `content://...`).
  Future<bool> previewSound(String sound) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'previewSound',
        <String, Object>{'sound': sound},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> stopPreview() async {
    try {
      await _channel.invokeMethod<void>('stopPreview');
    } catch (_) {}
  }

  static CustomSoundPickResult? _parseResult(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final uri = raw['uri']?.toString().trim() ?? '';
    final title = raw['title']?.toString().trim() ?? '';
    if (uri.isEmpty) return null;
    return CustomSoundPickResult(
      uri: uri,
      title: title.isEmpty ? 'Nada Kustom' : title,
    );
  }
}

class CustomSoundException implements Exception {
  const CustomSoundException(this.message);
  final String message;

  @override
  String toString() => message;
}

