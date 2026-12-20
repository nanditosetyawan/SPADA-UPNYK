import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/l10n/app_strings.dart';
import 'core/notifications/custom_sound_channel.dart';
import 'core/security/log_sanitizer.dart';
import 'core/security/secure_vault_service.dart';
import 'core/theme/theme_channel.dart';
import 'engine/background/background_sync_runner.dart';
import 'engine/background/watchdog_service.dart';
import 'engine/notifications/local_notification_service.dart';
import 'presentation/providers/app_providers.dart';

/// Entrypoint terpisah untuk eksekusi singkat Android `WebVaultJobService`.
@pragma('vm:entry-point')
Future<void> runScheduledPowerSync() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();

  const workerChannel = MethodChannel('webvault/job_worker');
  var forceNetwork = false;
  try {
    final cfg = await workerChannel.invokeMapMethod<String, dynamic>(
      'getJobConfig',
    );
    forceNetwork = cfg?['forceNetwork'] == true;
  } catch (_) {}
  try {
    final sec = await SecureVaultService().readSecurityConfig();
    AppStrings.setCurrent(sec.language);
  } catch (_) {}

  final result = await BackgroundSyncRunner.runWithMeta(
    forceNetwork: forceNetwork,
  );
  try {
    await workerChannel.invokeMethod<void>(
      'jobComplete',
      <String, Object?>{
        'summary': result.summary,
        'nextWakeAtMs': result.nextWakeAtMs,
        'didNetworkSync': result.didNetworkSync,
      },
    );
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSize = 60
    ..maximumSizeBytes = 32 * 1024 * 1024;

  // Error boundary: pesan disensor agar token/cookie/password tidak bocor ke log.
  FlutterError.onError = (details) {
    if (kDebugMode) {
      debugPrint(
        'FlutterError: ${LogSanitizer.sanitize(details.exceptionAsString())}',
      );
    }
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    if (kDebugMode) {
      debugPrint('Error tak tertangani: ${LogSanitizer.sanitizeError(error)}');
    }
    return true;
  };

  AppSecurityConfig? initialConfig;
  try {
    final vault = SecureVaultService();
    LocalNotificationService.instance.configureUrgentSettingsReader(() async {
      final s = await vault.readSecurityConfig();
      return (
        forceMaxVolume: s.urgentForceMaxVolume,
        cachedDndGranted: s.urgentDndPolicyGrantedCached,
      );
    });
    await LocalNotificationService.instance.ensureBaseChannels();
    var cfg = await vault.readSecurityConfig();
    final dndProbed = await CustomSoundChannel().probeUrgentVolumePolicyAccess();
    if (dndProbed != null && dndProbed != cfg.urgentDndPolicyGrantedCached) {
      cfg = cfg.copyWith(urgentDndPolicyGrantedCached: dndProbed);
      await vault.writeSecurityConfig(cfg);
    }
    initialConfig = cfg;
    AppStrings.setCurrent(cfg.language);
    unawaited(const ThemeChannel().setDarkMode(cfg.isDarkMode));
    if (cfg.engineMode == WatchdogEngineMode.foreground) {
      await WatchdogService.configure(
        autoStartOnBoot: cfg.isAutoSyncEnabled,
      );
    }
  } catch (_) {}

  runApp(
    ProviderScope(
      overrides: [
        initialSecurityConfigProvider.overrideWithValue(initialConfig),
      ],
      child: const WebVaultApp(),
    ),
  );
}
