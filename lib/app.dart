import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/constants/app_constants.dart';
import 'core/security/secure_vault_service.dart';
import 'core/theme/app_tokens.dart';
import 'engine/notifications/local_notification_service.dart';
import 'presentation/providers/app_providers.dart';
import 'presentation/providers/service_status_provider.dart';
import 'presentation/providers/spada_session_provider.dart';
import 'presentation/providers/tutorial_provider.dart';
import 'presentation/screens/app_shell.dart';
import 'presentation/screens/auth_lock_screen.dart';
import 'presentation/screens/browser_screen.dart';
import 'presentation/screens/terms_screen.dart';
import 'presentation/widgets/interactive_tutorial_overlay.dart';
import 'presentation/widgets/spada_sync_dialog.dart';
import 'presentation/widgets/theme_reveal_overlay.dart';

class WebVaultApp extends ConsumerStatefulWidget {
  const WebVaultApp({super.key});

  @override
  ConsumerState<WebVaultApp> createState() => _WebVaultAppState();
}

class _WebVaultAppState extends ConsumerState<WebVaultApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final TutorialNavigatorObserver _tutorialObserver;
  DateTime? _pausedAt;
  ({String siteId, String? targetUrl, String? action})? _pendingDeepLink;
  bool _startupPermissionsChecked = false;
  late bool _isUiForeground;

  @override
  void initState() {
    super.initState();
    _tutorialObserver = TutorialNavigatorObserver(
      (isRoot) => ref.read(tutorialProvider.notifier).setRootRouteActive(isRoot),
    );
    final initialState = WidgetsBinding.instance.lifecycleState;
    _isUiForeground =
        initialState == null || initialState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initSecurityAndNotifications());
  }

  Future<void> _initSecurityAndNotifications() async {
    AppSecurityConfig? loadedConfig;
    try {
      loadedConfig = await ref.read(secureVaultProvider).readSecurityConfig();
      await ref
          .read(screenSecurityChannelProvider)
          .restore(globalFlagSecure: loadedConfig.globalFlagSecure);
    } catch (_) {
      // Lingkungan uji / non-Android tetap berjalan.
    }
    await _initNotifications();
    if (loadedConfig?.termsAccepted == true) {
      _scheduleStartupPermissionCheck();
    }
  }

  void _scheduleStartupPermissionCheck() {
    if (_startupPermissionsChecked ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _startupPermissionsChecked) return;
      if (ref.read(appLockProvider)) return;
      if (ref.read(appSecurityConfigProvider).value?.termsAccepted != true) {
        return;
      }
      _startupPermissionsChecked = true;
      unawaited(
        ref
            .read(serviceStatusProvider.notifier)
            .requestStartupPermissionsIfNeeded(),
      );
    });
  }

  Future<void> _initNotifications() async {
    final service = LocalNotificationService.instance;
    try {
      await service.initialize(onTap: _onNotificationTap);
      final launchPayload = await service.getLaunchPayload();
      if (launchPayload != null) {
        _onNotificationTap(launchPayload);
      }
    } catch (_) {
      // Lingkungan uji / non-Android tanpa plugin tetap berjalan.
    }
  }

  void _onNotificationTap(String? rawPayload) {
    final link = LocalNotificationService.decodeDeepLink(rawPayload);
    if (link == null || !mounted) return;
    final termsReady =
        ref.read(appSecurityConfigProvider).value?.termsAccepted ?? false;
    if (!termsReady || ref.read(appLockProvider)) {
      // Tunda sampai S&K disetujui dan kunci biometrik dibuka.
      _pendingDeepLink = link;
      return;
    }
    unawaited(_openDeepLink(link));
  }

  Future<void> _openDeepLink(
    ({String siteId, String? targetUrl, String? action}) link,
  ) async {
    if (link.action == LocalNotificationService.syncProgressAction) {
      final navContext = _navigatorKey.currentContext;
      if (navContext != null && navContext.mounted) {
        unawaited(reopenActiveSpadaSyncDialog(navContext));
      }
      return;
    }
    final site = await ref.read(siteRepositoryProvider).getById(link.siteId);
    if (site == null || !mounted) return;
    _navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => BrowserScreen(site: site, initialUrl: link.targetUrl),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final activeNow = state == AppLifecycleState.resumed;
    if (_isUiForeground != activeNow && mounted) {
      setState(() => _isUiForeground = activeNow);
    }
    final locked = ref.read(appLockProvider);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!locked && _pausedAt == null) {
        final nowMs = ref.read(secureVaultProvider).nowMs();
        _pausedAt = DateTime.fromMillisecondsSinceEpoch(nowMs);
        unawaited(_persistLastUnlockedAt(nowMs));
      }
    } else if (state == AppLifecycleState.detached) {
      PaintingBinding.instance.imageCache.clearLiveImages();
      if (!locked && _pausedAt == null) {
        final nowMs = ref.read(secureVaultProvider).nowMs();
        unawaited(_persistLastUnlockedAt(nowMs));
      }
    } else if (state == AppLifecycleState.resumed) {
      final pausedAt = _pausedAt;
      _pausedAt = null;
      if (pausedAt != null && mounted) {
        final activeSite = ref.read(spadaSiteProvider).asData?.value;
        if (activeSite != null) {
          invalidateSpadaAcademicProviders(ref, activeSite.id);
        }
      }
      if (!locked) {
        if (pausedAt != null) {
          unawaited(_relockIfNeeded(pausedAt));
        } else {
          unawaited(
            _persistLastUnlockedAt(ref.read(secureVaultProvider).nowMs()),
          );
        }
      }
    }
  }

  Future<void> _persistLastUnlockedAt(int timestampMs) async {
    try {
      await ref.read(secureVaultProvider).writeLastUnlockedAtMs(timestampMs);
    } catch (_) {
      // Lingkungan uji / Keystore sementara tidak tersedia.
    }
  }

  Future<void> _relockIfNeeded(DateTime pausedAt) async {
    final vault = ref.read(secureVaultProvider);
    final config = await vault.readSecurityConfig();
    if (!config.biometricEnabled) return;
    if (!mounted || ref.read(appLockProvider)) return;
    final nowMs = vault.nowMs();
    final awayMs = nowMs - pausedAt.millisecondsSinceEpoch;
    final timeoutMs = config.autoLockTimeoutSec * 1000;
    if (awayMs < 0 || awayMs >= timeoutMs) {
      try {
        await vault.clearLastUnlockedAtMs();
      } catch (_) {}
      vault.clearMemoryCache();
      ref.read(appLockProvider.notifier).lock();
    } else {
      unawaited(_persistLastUnlockedAt(nowMs));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(appLockProvider, (prev, locked) {
      if (!locked) {
        _pausedAt = null;
        if (prev == true) {
          final activeSite = ref.read(spadaSiteProvider).asData?.value;
          if (activeSite != null) {
            invalidateSpadaAcademicProviders(ref, activeSite.id);
          }
        }
      }
      final termsReady =
          ref.read(appSecurityConfigProvider).value?.termsAccepted ?? false;
      final pending = _pendingDeepLink;
      if (termsReady && !locked && pending != null) {
        _pendingDeepLink = null;
        unawaited(_openDeepLink(pending));
      }
      if (termsReady && !locked) {
        _scheduleStartupPermissionCheck();
      }
    });

    ref.listen<AsyncValue<AppSecurityConfig>>(appSecurityConfigProvider,
        (prev, next) {
      final nextCfg = next.value;
      if (nextCfg != null) {
        ref.read(themeModeProvider.notifier).syncFromConfig(nextCfg);
      }
      final nowAccepted = next.value?.termsAccepted ?? false;
      final wasAccepted = prev?.value?.termsAccepted ?? false;
      if (nowAccepted && !wasAccepted) {
        _scheduleStartupPermissionCheck();
        final pending = _pendingDeepLink;
        if (!ref.read(appLockProvider) && pending != null) {
          _pendingDeepLink = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_openDeepLink(pending));
          });
        }
      }
    });

    final themeMode = ref.watch(themeModeProvider);
    final isDark = themeMode == ThemeMode.dark;
    final secAsync = ref.watch(appSecurityConfigProvider);
    final secConfig = secAsync.value ?? ref.watch(initialSecurityConfigProvider);

    final Widget activeMaterialApp;
    if (secConfig == null && !secAsync.hasError) {
      // Fail-closed saat menunggu pembacaan vault awal: jangan pernah
      // memunculkan layar utama sebelum status persetujuan S&K terkonfirmasi.
      activeMaterialApp = MaterialApp(
        key: const ValueKey<String>('terms_gate_loading'),
        title: AppConstants.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: themeMode,
        themeAnimationDuration: Duration.zero,
        home: const _ThemeLoadingScaffold(),
      );
    } else if (secConfig == null || !secConfig.termsAccepted) {
      activeMaterialApp = MaterialApp(
        key: const ValueKey<String>('terms_gate'),
        title: AppConstants.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: themeMode,
        themeAnimationDuration: Duration.zero,
        home: const TermsScreen(isOnboardingGate: true),
      );
    } else {
      activeMaterialApp = MaterialApp(
        key: const ValueKey<String>('main_app'),
        navigatorKey: _navigatorKey,
        navigatorObservers: <NavigatorObserver>[_tutorialObserver],
        title: AppConstants.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: themeMode,
        themeAnimationDuration: Duration.zero,
        home: const AppShell(),
        builder: (context, child) {
          final locked = ref.watch(appLockProvider);
          return Stack(
            children: [
              if (child != null) child,
              if (!locked)
                const Positioned.fill(child: InteractiveTutorialOverlay()),
              if (locked) const Positioned.fill(child: AuthLockScreen()),
            ],
          );
        },
      );
    }

    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );

    // Pengaman baterai UI: saat aplikasi pindah ke Recents (inactive),
    // diminimalkan (hidden/paused), atau ditutup total (detached), seluruh
    // Ticker & AnimationController UI (termasuk shader GLSL, kilau, denyut)
    // langsung dibekukan penuh (0 FPS / 0 GPU) tanpa mengganggu backend.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: TickerMode(
        enabled: _isUiForeground,
        child: ThemeRevealHost(
          isDark: isDark,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 340),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: activeMaterialApp,
          ),
        ),
      ),
    );
  }
}

class _ThemeLoadingScaffold extends StatelessWidget {
  const _ThemeLoadingScaffold();

  @override
  Widget build(BuildContext context) {
    return Scaffold(backgroundColor: Theme.of(context).scaffoldBackgroundColor);
  }
}

