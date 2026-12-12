import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/l10n/app_localizations.dart';
import 'core/layout/responsive_layout.dart';
import 'core/privacy/privacy_curtain.dart';
import 'core/providers/app_providers.dart';
import 'core/theme/app_themes.dart';
import 'features/feed/feed_page.dart';
import 'features/library/library_page.dart';
import 'features/settings/settings_page.dart';

/// Root application widget with adaptive phone/tablet navigation,
/// curated Apple-inspired / dark-cinema themes, 50-language support, and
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
      theme: buildAppTheme(prefs.themePreset),
      locale: resolvePreferredLocale(prefs.localeCode),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      localeResolutionCallback: resolveSystemFallbackLocale,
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedIndex = ref.watch(navigationTabProvider);
    final onSelect = ref.read(navigationTabProvider.notifier).selectTab;
    final useRail = ResponsiveLayout.isTabletOrLarger(context);
    final isImmersiveFeed =
        selectedIndex == 0 && ref.watch(immersiveFeedProvider);
    final l10n = AppLocalizations.of(context);
    // Keep the thumbnail worker's render surface attached to the tree. Without
    // this, media_kit.screenshot() never produces a frame for remote videos.
    final thumbSurface = ref.read(thumbnailServiceProvider).workerSurface;

    Widget shell;
    if (useRail) {
      shell = Scaffold(
        body: Row(
          children: [
            if (!isImmersiveFeed) ...[
              NavigationRail(
                selectedIndex: selectedIndex,
                onDestinationSelected: onSelect,
                labelType: NavigationRailLabelType.all,
                destinations: [
                  NavigationRailDestination(
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    selectedIcon: const Icon(Icons.play_circle_rounded),
                    label: Text(l10n.tabFeed),
                  ),
                  NavigationRailDestination(
                    icon: const Icon(Icons.folder_outlined),
                    selectedIcon: const Icon(Icons.folder_rounded),
                    label: Text(l10n.tabLibrary),
                  ),
                  NavigationRailDestination(
                    icon: const Icon(Icons.settings_outlined),
                    selectedIcon: const Icon(Icons.settings_rounded),
                    label: Text(l10n.tabSettings),
                  ),
                ],
              ),
              const VerticalDivider(width: 1),
            ],
            Expanded(child: _pages[selectedIndex]),
          ],
        ),
      );
    } else {
      shell = Scaffold(
        body: _pages[selectedIndex],
      bottomNavigationBar: isImmersiveFeed
          ? null
          : FrostedBottomBarShell(
              child: NavigationBar(
                height: 54,
                selectedIndex: selectedIndex,
                onDestinationSelected: onSelect,
                destinations: [
                  NavigationDestination(
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    selectedIcon: const Icon(Icons.play_circle_rounded),
                    label: l10n.tabFeed,
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.folder_outlined),
                    selectedIcon: const Icon(Icons.folder_rounded),
                    label: l10n.tabLibrary,
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.settings_outlined),
                    selectedIcon: const Icon(Icons.settings_rounded),
                    label: l10n.tabSettings,
                  ),
                ],
              ),
            ),
      );
    }

    // 1x1 offscreen surface: a real Video widget is mounted (so media_kit can
    // capture frames) but stays invisible and non-interactive to the user.
    return Stack(
      children: [
        shell,
        ValueListenableBuilder<Widget?>(
          valueListenable: thumbSurface,
          builder: (context, surface, _) {
            return surface == null
                ? const SizedBox.shrink()
                : Positioned(
                    left: 0,
                    top: 0,
                    width: 1,
                    height: 1,
                    child: IgnorePointer(child: surface),
                  );
          },
        ),
      ],
    );
  }
}
