import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/constants/app_constants.dart';
import 'core/theme/app_tokens.dart';
import 'engine/notifications/local_notification_service.dart';
import 'presentation/providers/app_providers.dart';
import 'presentation/providers/service_status_provider.dart';
import 'presentation/screens/app_shell.dart';
import 'presentation/screens/auth_lock_screen.dart';
import 'presentation/screens/browser_screen.dart';
import 'presentation/widgets/spada_sync_dialog.dart';

class WebVaultApp extends ConsumerStatefulWidget {
  const WebVaultApp({super.key});

  @override
  ConsumerState<WebVaultApp> createState() => _WebVaultAppState();
}

class _WebVaultAppState extends ConsumerState<WebVaultApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  DateTime? _pausedAt;
  ({String siteId, String? targetUrl, String? action})? _pendingDeepLink;
  bool _startupPermissionsChecked = false;
  late bool _isUiForeground;

  @override
  void initState() {
    super.initState();
    final initialState = WidgetsBinding.instance.lifecycleState;
    _isUiForeground =
        initialState == null || initialState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initSecurityAndNotifications());
  }

  Future<void> _initSecurityAndNotifications() async {
    try {
      final config = await ref.read(secureVaultProvider).readSecurityConfig();
      await ref
          .read(screenSecurityChannelProvider)
          .restore(globalFlagSecure: config.globalFlagSecure);
    } catch (_) {
      // Lingkungan uji / non-Android tetap berjalan.
    }
    await _initNotifications();
    _scheduleStartupPermissionCheck();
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
    if (ref.read(appLockProvider)) {
      // Tunda sampai pengguna selesai membuka kunci biometrik.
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
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _pausedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.detached) {
      PaintingBinding.instance.imageCache.clearLiveImages();
    } else if (state == AppLifecycleState.resumed) {
      final pausedAt = _pausedAt;
      _pausedAt = null;
      if (pausedAt != null) _relockIfNeeded(pausedAt);
    }
  }

  Future<void> _relockIfNeeded(DateTime pausedAt) async {
    final vault = ref.read(secureVaultProvider);
    final config = await vault.readSecurityConfig();
    if (!config.biometricEnabled) return;
    final away = DateTime.now().difference(pausedAt);
    if (away.inSeconds >= config.autoLockTimeoutSec) {
      vault.clearMemoryCache();
      ref.read(appLockProvider.notifier).lock();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(appLockProvider, (prev, locked) {
      final pending = _pendingDeepLink;
      if (!locked && pending != null) {
        _pendingDeepLink = null;
        unawaited(_openDeepLink(pending));
      }
      if (!locked) {
        _scheduleStartupPermissionCheck();
      }
    });

    // Pengaman baterai UI: saat aplikasi pindah ke Recents (inactive),
    // diminimalkan (hidden/paused), atau ditutup total (detached), seluruh
    // Ticker & AnimationController UI (termasuk shader GLSL, kilau, denyut)
    // langsung dibekukan penuh (0 FPS / 0 GPU) tanpa mengganggu backend.
    return TickerMode(
      enabled: _isUiForeground,
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        title: AppConstants.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: const AppShell(),
        builder: (context, child) {
          final locked = ref.watch(appLockProvider);
          return Stack(
            children: [
              if (child != null) child,
              if (locked) const Positioned.fill(child: AuthLockScreen()),
            ],
          );
        },
      ),
    );
  }
}

