import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/constants/app_constants.dart';
import 'core/l10n/app_strings.dart';
import 'core/security/secure_vault_service.dart';
import 'core/theme/app_tokens.dart';
import 'core/utils/app_icon_channel.dart';
import 'core/utils/widget_bridge_channel.dart';
import 'engine/notifications/local_notification_service.dart';
import 'presentation/providers/app_providers.dart';
import 'presentation/providers/service_status_provider.dart';
import 'presentation/providers/spada_session_provider.dart';
import 'presentation/providers/tutorial_provider.dart';
import 'presentation/screens/app_shell.dart';
import 'presentation/screens/auth_lock_screen.dart';
import 'presentation/screens/browser_screen.dart';
import 'presentation/screens/course_detail_screen.dart';
import 'presentation/screens/courses_screen.dart';
import 'presentation/screens/terms_screen.dart';
import 'presentation/widgets/interactive_tutorial_overlay.dart';
import 'presentation/widgets/spada_sync_dialog.dart';
import 'presentation/widgets/splash/logo_draw_splash_screen.dart';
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
  final ValueNotifier<double> _splashExitProgress = ValueNotifier<double>(1.0);
  DateTime? _pausedAt;
  ({String siteId, String? targetUrl, String? action})? _pendingDeepLink;
  WidgetLaunchAction? _pendingWidgetAction;
  bool _openingWidgetAction = false;
  WidgetBridgeChannel? _widgetBridge;
  bool _startupPermissionsChecked = false;
  bool _relockCheckPending = false;
  late bool _isUiForeground;
  late bool _splashActive;
  bool _splashExiting = false;
  int _splashEpoch = 1;
  int _lastPreparedSplashEpoch = -1;

  @override
  void initState() {
    super.initState();
    _widgetBridge = ref.read(widgetBridgeProvider);
    _splashActive = ref.read(startupSplashEnabledProvider);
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
    _widgetBridge?.setActionHandler(_onWidgetAction);
    try {
      final initialWidgetAction = await _widgetBridge?.getInitialAction();
      if (initialWidgetAction != null && mounted) {
        _onWidgetAction(initialWidgetAction);
      }
    } catch (_) {}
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
      if (_splashActive) return;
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
    if (!termsReady ||
        ref.read(appLockProvider) ||
        _splashActive ||
        _relockCheckPending) {
      // Tunda sampai Splash, S&K, dan kunci biometrik selesai.
      _pendingDeepLink = link;
      return;
    }
    unawaited(_openDeepLink(link));
  }

  void _flushPendingDeepLinkIfReady() {
    if (!mounted ||
        !_isUiForeground ||
        _pausedAt != null ||
        _splashActive ||
        _relockCheckPending) {
      return;
    }
    final termsReady =
        ref.read(appSecurityConfigProvider).value?.termsAccepted ?? false;
    final pending = _pendingDeepLink;
    if (!termsReady || ref.read(appLockProvider) || pending == null) {
      return;
    }
    _pendingDeepLink = null;
    unawaited(_openDeepLink(pending));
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

  void _onWidgetAction(WidgetLaunchAction action) {
    if (!mounted) return;
    _pendingWidgetAction = action;
    _flushPendingWidgetActionIfReady();
  }

  void _flushPendingWidgetActionIfReady() {
    if (!mounted ||
        _openingWidgetAction ||
        !_isUiForeground ||
        _pausedAt != null ||
        _splashActive ||
        _relockCheckPending) {
      return;
    }
    final termsReady =
        ref.read(appSecurityConfigProvider).value?.termsAccepted ?? false;
    if (!termsReady || ref.read(appLockProvider)) {
      return;
    }
    final pending = _pendingWidgetAction;
    if (pending == null) return;
    _pendingWidgetAction = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openWidgetAction(pending));
    });
  }

  Future<void> _openWidgetAction(WidgetLaunchAction action) async {
    if (_openingWidgetAction || !mounted) return;
    _openingWidgetAction = true;
    try {
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
      final site = await ref.read(spadaSiteProvider.future);
      if (!mounted) return;
      final account = await ref.read(spadaAccountProvider.future).catchError(
            (_) => SpadaAccountSnapshot(site: site, isLoggedIn: false),
          );
      if (!mounted) return;

      switch (action.action) {
        case 'open_attendance':
          ref.read(spadaTabProvider.notifier).select(1);
          break;
        case 'open_deadlines':
          ref.read(spadaTabProvider.notifier).select(0);
          if (!account.isLoggedIn) break;
          _navigatorKey.currentState?.push(
            MaterialPageRoute<void>(
              builder: (_) => CoursesScreen(site: site, initialTab: 1),
            ),
          );
          break;
        case 'open_course':
          ref.read(spadaTabProvider.notifier).select(0);
          final cid = action.courseId;
          if (!account.isLoggedIn || cid == null || cid.isEmpty) break;
          final course = await ref
              .read(academicRepositoryProvider)
              .getCourseById(cid)
              .catchError((_) => null);
          if (!mounted || course == null) break;
          _navigatorKey.currentState?.push(
            MaterialPageRoute<void>(
              builder: (_) => CourseDetailScreen(
                site: site,
                courseId: course.id,
              ),
            ),
          );
          break;
        case 'open_home':
        default:
          ref.read(spadaTabProvider.notifier).select(0);
          break;
      }
    } catch (_) {
    } finally {
      _openingWidgetAction = false;
    }
  }

  @override
  void dispose() {
    _widgetBridge?.setActionHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _splashExitProgress.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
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
          _relockCheckPending = true;
          unawaited(_relockIfNeeded(pausedAt));
        } else {
          unawaited(
            _persistLastUnlockedAt(ref.read(secureVaultProvider).nowMs()),
          );
          _flushPendingDeepLinkIfReady();
          _flushPendingWidgetActionIfReady();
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
    try {
      final vault = ref.read(secureVaultProvider);
      final config = await vault.readSecurityConfig();
      if (!mounted || !_isUiForeground || _pausedAt != null) return;
      if (!config.biometricEnabled) {
        _relockCheckPending = false;
        _flushPendingDeepLinkIfReady();
        _flushPendingWidgetActionIfReady();
        return;
      }
      if (ref.read(appLockProvider)) return;
      final nowMs = vault.nowMs();
      final awayMs = nowMs - pausedAt.millisecondsSinceEpoch;
      final timeoutMs = config.autoLockTimeoutSec * 1000;
      if (awayMs < 0 || awayMs >= timeoutMs) {
        try {
          await vault.clearLastUnlockedAtMs();
        } catch (_) {}
        vault.clearMemoryCache();
        if (!mounted || !_isUiForeground || _pausedAt != null) return;
        if (ref.read(startupSplashEnabledProvider) && !_splashActive) {
          setState(() {
            _splashActive = true;
            _splashExiting = false;
            _splashEpoch++;
          });
        }
        ref.read(appLockProvider.notifier).lock();
      } else {
        unawaited(_persistLastUnlockedAt(nowMs));
        _relockCheckPending = false;
        _flushPendingDeepLinkIfReady();
        _flushPendingWidgetActionIfReady();
      }
    } finally {
      _relockCheckPending = false;
    }
  }

  /// Dijalankan selama fase *Brand Hold* splash agar pemeriksaan vault dan grace
  /// window kunci biometrik beres sebelum splash keluar ke layar tujuan.
  Future<void> _prepareAppForSplashExit(int epoch) async {
    if (_lastPreparedSplashEpoch == epoch) return;
    _lastPreparedSplashEpoch = epoch;
    final vault = ref.read(secureVaultProvider);
    AppSecurityConfig config;
    try {
      config = await ref.read(appSecurityConfigProvider.future);
    } catch (_) {
      try {
        config = await vault.readSecurityConfig();
      } catch (_) {
        config = ref.read(initialSecurityConfigProvider) ??
            const AppSecurityConfig();
      }
    }
    if (!mounted) return;
    if (!config.termsAccepted) return;

    if (!config.biometricEnabled) {
      ref.read(appLockProvider.notifier).unlock();
      return;
    }

    if (ref.read(appLockProvider)) {
      int? lastUnlockedAtMs;
      try {
        lastUnlockedAtMs = await vault.readLastUnlockedAtMs();
      } catch (_) {
        lastUnlockedAtMs = null;
      }
      if (!mounted) return;
      final nowMs = vault.nowMs();
      final elapsedMs =
          lastUnlockedAtMs == null ? -1 : (nowMs - lastUnlockedAtMs);
      final timeoutMs = config.autoLockTimeoutSec * 1000;
      if (lastUnlockedAtMs != null &&
          elapsedMs >= 0 &&
          elapsedMs < timeoutMs) {
        unawaited(_persistLastUnlockedAt(nowMs));
        ref.read(appLockProvider.notifier).unlock();
      }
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
      if (termsReady && !locked && !_splashActive && pending != null) {
        _pendingDeepLink = null;
        unawaited(_openDeepLink(pending));
      }
      if (termsReady && !locked) {
        _scheduleStartupPermissionCheck();
        _flushPendingWidgetActionIfReady();
      }
    });

    ref.listen<AsyncValue<AppSecurityConfig>>(appSecurityConfigProvider,
        (prev, next) {
      final nextCfg = next.value;
      if (nextCfg != null) {
        ref.read(themeModeProvider.notifier).syncFromConfig(nextCfg);
        ref.read(appLanguageProvider.notifier).syncFromConfig(nextCfg);
      }
      final nowAccepted = next.value?.termsAccepted ?? false;
      final wasAccepted = prev?.value?.termsAccepted ?? false;
      if (nowAccepted && !wasAccepted) {
        _scheduleStartupPermissionCheck();
        _flushPendingWidgetActionIfReady();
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
    final language = ref.watch(appLanguageProvider);
    AppStrings.setCurrent(language);
    final l10n = AppStrings.forLanguage(language);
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
        locale: Locale(language.code),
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
        locale: Locale(language.code),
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
        title: l10n.appName,
        locale: Locale(language.code),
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

    final splashEnabled = ref.watch(startupSplashEnabledProvider);
    final bool effectiveSplashActive = splashEnabled && _splashActive;
    final bool effectiveSplashExiting = splashEnabled && _splashExiting;
    final activeIconId = ref.watch(activeAppIconProvider).value ??
        secConfig?.appIconId ??
        AppIconCatalog.defaultId;

    // Pengaman baterai UI: saat aplikasi pindah ke Recents (inactive),
    // diminimalkan (hidden/paused), atau ditutup total (detached), seluruh
    // Ticker & AnimationController UI (termasuk shader GLSL, kilau, denyut)
    // langsung dibekukan penuh (0 FPS / 0 GPU) tanpa mengganggu backend.
    return AppStringsScope(
      strings: l10n,
      child: SplashSessionScope(
        active: effectiveSplashActive,
        exiting: effectiveSplashExiting,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: TickerMode(
            enabled: _isUiForeground,
            child: ThemeRevealHost(
              isDark: isDark,
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Stack(
                  children: <Widget>[
                    ValueListenableBuilder<double>(
                      valueListenable: _splashExitProgress,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 340),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        child: activeMaterialApp,
                      ),
                      builder: (context, exitT, child) {
                        if (!effectiveSplashExiting) {
                          return child ?? const SizedBox.shrink();
                        }
                        final double enterOpacity = exitT.clamp(0.0, 1.0);
                        final double enterDy = 10.0 * (1.0 - enterOpacity);
                        return Opacity(
                          opacity: enterOpacity,
                          child: Transform.translate(
                            offset: Offset(0.0, enterDy),
                            child: child,
                          ),
                        );
                      },
                    ),
                    if (effectiveSplashActive)
                      Positioned.fill(
                        child: Builder(
                          builder: (splashCtx) {
                            final int activeEpoch = _splashEpoch;
                            final splashWidget = LogoDrawSplashOverlay(
                              key: ValueKey<int>(activeEpoch),
                              iconId: activeIconId,
                              isDark: isDark,
                              prepareAppBeforeExit: () =>
                                  _prepareAppForSplashExit(activeEpoch),
                              onExitProgressChanged: (double progress) {
                                if (!mounted || activeEpoch != _splashEpoch) {
                                  return;
                                }
                                if (!_splashExiting) {
                                  _splashExitProgress.value = 0.0;
                                  setState(() => _splashExiting = true);
                                }
                                _splashExitProgress.value = progress;
                              },
                              onCompleted: () {
                                if (!mounted || activeEpoch != _splashEpoch) {
                                  return;
                                }
                                _splashExitProgress.value = 1.0;
                                setState(() {
                                  _splashActive = false;
                                  _splashExiting = false;
                                });
                                final termsReady = ref
                                        .read(appSecurityConfigProvider)
                                        .value
                                        ?.termsAccepted ??
                                    false;
                                final lockedNow = ref.read(appLockProvider);
                                final pendingNow = _pendingDeepLink;
                                if (termsReady &&
                                    !lockedNow &&
                                    pendingNow != null) {
                                  _pendingDeepLink = null;
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    if (mounted) {
                                      unawaited(_openDeepLink(pendingNow));
                                    }
                                  });
                                }
                                if (termsReady && !lockedNow) {
                                  _scheduleStartupPermissionCheck();
                                  _flushPendingWidgetActionIfReady();
                                }
                              },
                            );
                            if (MediaQuery.maybeOf(splashCtx) != null) {
                              return splashWidget;
                            }
                            return MediaQuery.fromView(
                              view: View.of(splashCtx),
                              child: splashWidget,
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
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

