import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../providers/spada_session_provider.dart';
import '../widgets/app_icon.dart';
import '../widgets/floating_dynamic_island_navbar.dart';
import 'attendance_hub_screen.dart';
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
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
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
    final currentTab = ref.watch(spadaTabProvider);
    final account = ref.watch(spadaAccountProvider).asData?.value;
    final loggedIn = account?.isLoggedIn ?? false;
    final profileTabLabel = account?.navLabel ?? 'Login';

    final navItems = <DynamicIslandNavItem>[
      const DynamicIslandNavItem(
        label: 'Home',
        outlineIcon: AppIcons.navHomeOutline,
        fillIcon: AppIcons.navHomeFill,
        semanticLabel: 'Menu Home',
      ),
      const DynamicIslandNavItem(
        label: 'Presensi',
        outlineIcon: AppIcons.navAttendanceOutline,
        fillIcon: AppIcons.navAttendanceFill,
        semanticLabel: 'Menu Presensi Kuliah',
      ),
      const DynamicIslandNavItem(
        label: 'Layanan',
        outlineIcon: AppIcons.navServicesOutline,
        fillIcon: AppIcons.navServicesFill,
        semanticLabel: 'Menu Layanan dan Kontrol',
      ),
      DynamicIslandNavItem(
        label: profileTabLabel,
        outlineIcon:
            loggedIn ? AppIcons.navProfileOutline : AppIcons.navLoginOutline,
        fillIcon: loggedIn ? AppIcons.navProfileFill : AppIcons.navLoginFill,
        semanticLabel:
            loggedIn ? 'Menu Profile' : 'Masuk akun SPADA',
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
                onTap: (idx) => ref.read(spadaTabProvider.notifier).select(idx),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

