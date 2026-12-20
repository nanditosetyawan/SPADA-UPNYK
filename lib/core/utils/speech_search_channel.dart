import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';

/// Jenis event real-time dari Android `SpeechRecognizer`.
enum SpeechStreamEventType {
  ready,
  speechStart,
  rms,
  partial,
  endOfSpeech,
  result,
  error,
}

/// Satu event real-time pengenalan suara native (RMS dB, transkrip parsial, hasil final).
class SpeechStreamEvent {
  const SpeechStreamEvent({
    required this.type,
    this.rmsLevel = 0.0,
    this.text = '',
    this.errorCode,
    this.errorMessage,
  });

  final SpeechStreamEventType type;

  /// Intensitas suara ternormalisasi `0.0 .. 1.0` dari `onRmsChanged(rmsdB)`.
  final double rmsLevel;
  final String text;
  final String? errorCode;
  final String? errorMessage;

  /// Mengonversi nilai `rmsdB` Android (`~-2 dB` hening sampai `~10 dB` bicara)
  /// ke rentang linear bersih `0.0 .. 1.0`.
  static double normalizeRmsDb(double db) {
    if (db.isNaN || db.isInfinite) return 0.0;
    return ((db - 0.8) / 8.8).clamp(0.0, 1.0);
  }

  static SpeechStreamEvent? fromPlatformMap(dynamic raw) {
    if (raw is! Map) return null;
    final typeStr = raw['type']?.toString();
    switch (typeStr) {
      case 'ready':
        return const SpeechStreamEvent(type: SpeechStreamEventType.ready);
      case 'speechStart':
        return const SpeechStreamEvent(type: SpeechStreamEventType.speechStart);
      case 'rms':
        final db = (raw['db'] as num?)?.toDouble() ?? 0.0;
        return SpeechStreamEvent(
          type: SpeechStreamEventType.rms,
          rmsLevel: normalizeRmsDb(db),
        );
      case 'partial':
        return SpeechStreamEvent(
          type: SpeechStreamEventType.partial,
          text: raw['text']?.toString() ?? '',
        );
      case 'endOfSpeech':
        return const SpeechStreamEvent(type: SpeechStreamEventType.endOfSpeech);
      case 'result':
        return SpeechStreamEvent(
          type: SpeechStreamEventType.result,
          text: raw['text']?.toString() ?? '',
        );
      case 'error':
        return SpeechStreamEvent(
          type: SpeechStreamEventType.error,
          errorCode: raw['code']?.toString(),
          errorMessage: raw['message']?.toString() ??
              AppStrings.current.speechFailed,
        );
      default:
        return null;
    }
  }
}

/// Hasil satu sesi fallback `RecognizerIntent`.
class SpeechSearchOutcome {
  const SpeechSearchOutcome({
    this.text,
    this.unavailable = false,
    this.errorMessage,
  });

  final String? text;
  final bool unavailable;
  final String? errorMessage;

  bool get hasText => text != null && text!.trim().isNotEmpty;
}

/// Kanal native Android untuk Speech-to-Text kustom (`SpeechRecognizer` +
/// `EventChannel` RMS/partial) dengan fallback aman ke `RecognizerIntent`.
class SpeechSearchChannel {
  const SpeechSearchChannel();

  static const MethodChannel _channel = MethodChannel('webvault/speech');
  static const EventChannel _eventsChannel =
      EventChannel('webvault/speech_events');

  /// Stream real-time RMS dB, teks parsial, dan hasil akhir dari Android.
  Stream<SpeechStreamEvent> get events {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const Stream<SpeechStreamEvent>.empty();
    }
    return _eventsChannel
        .receiveBroadcastStream()
        .map(SpeechStreamEvent.fromPlatformMap)
        .where((e) => e != null)
        .cast<SpeechStreamEvent>();
  }

  Future<bool> isStreamAvailable() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final ok = await _channel.invokeMethod<bool>('isAvailable');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> startStream({String locale = ''}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    final resolvedLocale = locale.trim().isEmpty
        ? (AppStrings.current.isEn ? 'en-US' : 'id-ID')
        : locale;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'startStream',
        <String, Object>{'locale': resolvedLocale},
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopStream() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('stopStream');
    } catch (_) {}
  }

  Future<void> cancelStream() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('cancelStream');
    } catch (_) {}
  }

  Future<SpeechSearchOutcome> listen({
    String prompt = '',
    String locale = '',
  }) async {
    final l10n = AppStrings.current;
    final resolvedPrompt = prompt.trim().isEmpty ? l10n.voicePromptHint : prompt;
    final resolvedLocale =
        locale.trim().isEmpty ? (l10n.isEn ? 'en-US' : 'id-ID') : locale;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return SpeechSearchOutcome(
        unavailable: true,
        errorMessage: l10n.speechAndroidOnly,
      );
    }
    try {
      final result = await _channel.invokeMethod<String>(
        'listen',
        <String, Object>{
          'prompt': resolvedPrompt,
          'locale': resolvedLocale,
        },
      );
      final cleaned = result?.trim();
      return SpeechSearchOutcome(
        text: (cleaned == null || cleaned.isEmpty) ? null : cleaned,
      );
    } on PlatformException catch (e) {
      if (e.code == 'BUSY') {
        return const SpeechSearchOutcome();
      }
      return SpeechSearchOutcome(
        unavailable: e.code == 'UNAVAILABLE',
        errorMessage: e.message ?? l10n.speechInputUnavailable,
      );
    } on MissingPluginException {
      return SpeechSearchOutcome(
        unavailable: true,
        errorMessage: l10n.speechInputUnavailable,
      );
    }
  }
}
