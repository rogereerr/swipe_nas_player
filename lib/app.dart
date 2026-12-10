import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/layout/responsive_layout.dart';
import 'core/privacy/privacy_curtain.dart';
import 'core/providers/app_providers.dart';
import 'features/feed/feed_page.dart';
import 'features/library/library_page.dart';
import 'features/settings/settings_page.dart';

/// Root application widget with adaptive phone/tablet navigation and
/// privacy curtain / app lock protection.
class SwipeNasPlayerApp extends ConsumerWidget {
  const SwipeNasPlayerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appPreferencesProvider);
    final vault = ref.read(credentialVaultProvider);
    final guard = ref.read(privacyGuardProvider);

    return MaterialApp(
      title: 'Swipe NAS Player',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: PrivacyCurtainWrapper(
        curtainEnabled: prefs.privacyCurtainEnabled,
        appLockEnabled: prefs.appLockEnabled,
        onBackgrounded: () {
          if (ref.read(audioOnlyModeProvider)) {
            // Keep audio playing while "听视频" mode is active.
            return;
          }
          final pauseHook = ref.read(activePauseHookProvider);
          pauseHook?.call();
        },
        onVerifyPin: vault.verifyPin,
        onRequestBiometric: prefs.biometricEnabled
            ? () => guard.authenticateBiometric()
            : null,
        child: const _AdaptiveShell(),
      ),
    );
  }
}

class _AdaptiveShell extends ConsumerWidget {
  const _AdaptiveShell();

  static const _pages = <Widget>[
    FeedPage(),
    LibraryPage(),
    SettingsPage(),
  ];

  static const _destinations = <NavigationDestination>[
    NavigationDestination(
      icon: Icon(Icons.play_circle_outline),
      selectedIcon: Icon(Icons.play_circle),
      label: 'Feed',
    ),
    NavigationDestination(
      icon: Icon(Icons.folder_outlined),
      selectedIcon: Icon(Icons.folder),
      label: 'Library',
    ),
    NavigationDestination(
      icon: Icon(Icons.settings_outlined),
      selectedIcon: Icon(Icons.settings),
      label: 'Settings',
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedIndex = ref.watch(navigationTabProvider);
    final onSelect = ref.read(navigationTabProvider.notifier).selectTab;
    final useRail = ResponsiveLayout.isTabletOrLarger(context);
    final isImmersiveFeed =
        selectedIndex == 0 && ref.watch(immersiveFeedProvider);

    if (useRail) {
      return Scaffold(
        body: Row(
          children: [
            if (!isImmersiveFeed) ...[
              NavigationRail(
                selectedIndex: selectedIndex,
                onDestinationSelected: onSelect,
                labelType: NavigationRailLabelType.all,
                destinations: const [
                  NavigationRailDestination(
                    icon: Icon(Icons.play_circle_outline),
                    selectedIcon: Icon(Icons.play_circle),
                    label: Text('Feed'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.folder_outlined),
                    selectedIcon: Icon(Icons.folder),
                    label: Text('Library'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: Text('Settings'),
                  ),
                ],
              ),
              const VerticalDivider(width: 1),
            ],
            Expanded(child: _pages[selectedIndex]),
          ],
        ),
      );
    }

    return Scaffold(
      body: _pages[selectedIndex],
      bottomNavigationBar: isImmersiveFeed
          ? null
          : NavigationBar(
              selectedIndex: selectedIndex,
              onDestinationSelected: onSelect,
              destinations: _destinations,
            ),
    );
  }
}
