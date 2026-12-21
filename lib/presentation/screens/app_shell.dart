import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/spada_session_provider.dart';
import '../providers/tutorial_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/floating_dynamic_island_navbar.dart';
import '../widgets/spada_sync_dialog.dart';
import '../widgets/splash/logo_draw_splash_screen.dart';
import 'attendance_hub_screen.dart';
import 'auth_lock_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';
import 'services_hub_screen.dart';

/// Kerangka navigasi utama dengan 4 tab SPADA UPNYK dan `FloatingDynamicIslandNavbar`.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SpadaSyncSessionManager.isRunning.addListener(_syncListener);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncTutorialState();
      final site = ref.read(spadaSiteProvider).asData?.value;
      if (site != null) {
        invalidateSpadaWidgets(ProviderScope.containerOf(context), site.id);
      }
    });
  }

  @override
  void dispose() {
    SpadaSyncSessionManager.isRunning.removeListener(_syncListener);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _syncListener() {
    if (!mounted) return;
    _syncTutorialState();
  }

  void _syncTutorialState() {
    if (!mounted) return;
    final configAsync = ref.read(appSecurityConfigProvider);
    final accountAsync = ref.read(spadaAccountProvider);
    if (!configAsync.hasValue || !accountAsync.hasValue) return;
    final config = configAsync.value;
    final loggedIn = accountAsync.value?.isLoggedIn ?? false;
    final appLocked = ref.read(appLockProvider);
    final splashActive = SplashSessionScope.read(context)?.active ?? false;
    if (splashActive) return;
    ref.read(tutorialProvider.notifier).evaluateAutoStart(
          config: config,
          isLoggedIn: loggedIn,
          appLocked: appLocked,
          syncRunning: SpadaSyncSessionManager.isRunning.value,
        );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    final siteId = ref.read(spadaAccountProvider).asData?.value.site.id;
    if (siteId != null && siteId.isNotEmpty) {
      ref.invalidate(unreadInboxCountProvider(siteId));
      ref.invalidate(notificationInboxProvider(siteId));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(powerSnapshotLifecycleProvider);
    ref.listen(appSecurityConfigProvider, (_, __) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncTutorialState());
    });
    ref.listen(spadaAccountProvider, (_, __) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncTutorialState());
    });
    ref.listen<bool>(appLockProvider, (_, __) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncTutorialState());
    });
    final splashActive = SplashSessionScope.isActive(context);
    if (!splashActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncTutorialState());
    }
    ref.listen(tutorialProvider, (prev, next) {
      if (prev?.isRootRouteActive != next.isRootRouteActive &&
          next.isRootRouteActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _syncTutorialState());
      }
    });

    final l10n = context.l10n;
    final currentTab = ref.watch(spadaTabProvider);
    final account = ref.watch(spadaAccountProvider).asData?.value;
    final loggedIn = account?.isLoggedIn ?? false;
    final profileTabLabel =
        loggedIn ? l10n.navProfile : l10n.navLogin;

    final navItems = <DynamicIslandNavItem>[
      DynamicIslandNavItem(
        label: l10n.navHome,
        outlineIcon: AppIcons.navHomeOutline,
        fillIcon: AppIcons.navHomeFill,
        semanticLabel: l10n.semNavHome,
        slotKey: TutorialTargets.keyOf(TutorialTargetId.navHome),
      ),
      DynamicIslandNavItem(
        label: l10n.navAttendance,
        outlineIcon: AppIcons.navAttendanceOutline,
        fillIcon: AppIcons.navAttendanceFill,
        semanticLabel: l10n.semNavAttendance,
        slotKey: TutorialTargets.keyOf(TutorialTargetId.navAttendance),
      ),
      DynamicIslandNavItem(
        label: l10n.navServices,
        outlineIcon: AppIcons.navServicesOutline,
        fillIcon: AppIcons.navServicesFill,
        semanticLabel: l10n.semNavServices,
        slotKey: TutorialTargets.keyOf(TutorialTargetId.navServices),
      ),
      DynamicIslandNavItem(
        label: profileTabLabel,
        outlineIcon:
            loggedIn ? AppIcons.navProfileOutline : AppIcons.navLoginOutline,
        fillIcon: loggedIn ? AppIcons.navProfileFill : AppIcons.navLoginFill,
        semanticLabel: loggedIn ? l10n.semNavProfile : l10n.semNavLogin,
        slotKey: TutorialTargets.keyOf(TutorialTargetId.navProfile),
      ),
    ];

    return PopScope(
      canPop: currentTab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && currentTab != 0) {
          ref.read(spadaTabProvider.notifier).select(0);
        }
      },
      child: Scaffold(
        extendBody: true,
        body: Stack(
          children: [
            IndexedStack(
              index: currentTab,
              children: [
                TickerMode(
                  enabled: currentTab == 0,
                  child: const HomeScreen(),
                ),
                TickerMode(
                  enabled: currentTab == 1,
                  child: const AttendanceHubScreen(),
                ),
                TickerMode(
                  enabled: currentTab == 2,
                  child: const ServicesHubScreen(),
                ),
                TickerMode(
                  enabled: currentTab == 3,
                  child: const ProfileScreen(),
                ),
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: FloatingDynamicIslandNavbar(
                items: navItems,
                currentIndex: currentTab,
                onTap: (idx) {
                  ref.read(spadaTabProvider.notifier).select(idx);
                  ref.read(tutorialProvider.notifier).onNavTabTapped(idx);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

