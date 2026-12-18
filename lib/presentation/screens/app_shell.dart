import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/spada_session_provider.dart';
import '../providers/tutorial_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/floating_dynamic_island_navbar.dart';
import '../widgets/spada_sync_dialog.dart';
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncTutorialState());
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
    ref.listen(tutorialProvider, (prev, next) {
      if (prev?.isRootRouteActive != next.isRootRouteActive &&
          next.isRootRouteActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _syncTutorialState());
      }
    });

    final currentTab = ref.watch(spadaTabProvider);
    final account = ref.watch(spadaAccountProvider).asData?.value;
    final loggedIn = account?.isLoggedIn ?? false;
    final profileTabLabel = account?.navLabel ?? 'Login';

    final navItems = <DynamicIslandNavItem>[
      DynamicIslandNavItem(
        label: 'Home',
        outlineIcon: AppIcons.navHomeOutline,
        fillIcon: AppIcons.navHomeFill,
        semanticLabel: 'Menu Home',
        slotKey: TutorialTargets.keyOf(TutorialTargetId.navHome),
      ),
      DynamicIslandNavItem(
        label: 'Presensi',
        outlineIcon: AppIcons.navAttendanceOutline,
        fillIcon: AppIcons.navAttendanceFill,
        semanticLabel: 'Menu Presensi Kuliah',
        slotKey: TutorialTargets.keyOf(TutorialTargetId.navAttendance),
      ),
      DynamicIslandNavItem(
        label: 'Layanan',
        outlineIcon: AppIcons.navServicesOutline,
        fillIcon: AppIcons.navServicesFill,
        semanticLabel: 'Menu Layanan dan Kontrol',
        slotKey: TutorialTargets.keyOf(TutorialTargetId.navServices),
      ),
      DynamicIslandNavItem(
        label: profileTabLabel,
        outlineIcon:
            loggedIn ? AppIcons.navProfileOutline : AppIcons.navLoginOutline,
        fillIcon: loggedIn ? AppIcons.navProfileFill : AppIcons.navLoginFill,
        semanticLabel:
            loggedIn ? 'Menu Profile' : 'Masuk akun SPADA',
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

