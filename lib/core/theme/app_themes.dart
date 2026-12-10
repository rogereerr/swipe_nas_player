import 'dart:ui';

import 'package:flutter/material.dart';

/// Curated visual themes selectable in Settings.
enum AppThemePreset {
  iosDark,
  iosLight,
  obsidianGold,
  auroraTeal,
  sakuraVelvet,
}

extension AppThemePresetMeta on AppThemePreset {
  bool get isLight => this == AppThemePreset.iosLight;

  Color get backgroundColor => switch (this) {
        AppThemePreset.iosDark => const Color(0xFF000000),
        AppThemePreset.iosLight => const Color(0xFFF2F2F7),
        AppThemePreset.obsidianGold => const Color(0xFF0A0A0D),
        AppThemePreset.auroraTeal => const Color(0xFF070B10),
        AppThemePreset.sakuraVelvet => const Color(0xFF100C13),
      };

  Color get cardColor => switch (this) {
        AppThemePreset.iosDark => const Color(0xFF1C1C1E),
        AppThemePreset.iosLight => const Color(0xFFFFFFFF),
        AppThemePreset.obsidianGold => const Color(0xFF16161C),
        AppThemePreset.auroraTeal => const Color(0xFF121923),
        AppThemePreset.sakuraVelvet => const Color(0xFF1C1622),
      };

  Color get secondarySurfaceColor => switch (this) {
        AppThemePreset.iosDark => const Color(0xFF2C2C2E),
        AppThemePreset.iosLight => const Color(0xFFE5E5EA),
        AppThemePreset.obsidianGold => const Color(0xFF23232C),
        AppThemePreset.auroraTeal => const Color(0xFF1B2534),
        AppThemePreset.sakuraVelvet => const Color(0xFF2A2133),
      };

  Color get accentColor => switch (this) {
        AppThemePreset.iosDark => const Color(0xFF0A84FF),
        AppThemePreset.iosLight => const Color(0xFF007AFF),
        AppThemePreset.obsidianGold => const Color(0xFFE6B655),
        AppThemePreset.auroraTeal => const Color(0xFF00D1C1),
        AppThemePreset.sakuraVelvet => const Color(0xFFFF6B9D),
      };

  Color get switchActiveColor => switch (this) {
        AppThemePreset.iosDark => const Color(0xFF30D158),
        AppThemePreset.iosLight => const Color(0xFF34C759),
        AppThemePreset.obsidianGold => const Color(0xFFE6B655),
        AppThemePreset.auroraTeal => const Color(0xFF00D1C1),
        AppThemePreset.sakuraVelvet => const Color(0xFFFF6B9D),
      };

  Color get separatorColor => switch (this) {
        AppThemePreset.iosDark => const Color(0xFF38383A),
        AppThemePreset.iosLight => const Color(0xFFC6C6C8),
        AppThemePreset.obsidianGold => const Color(0xFF2B2B35),
        AppThemePreset.auroraTeal => const Color(0xFF243041),
        AppThemePreset.sakuraVelvet => const Color(0xFF34293D),
      };

  Color get navBarTintColor => switch (this) {
        AppThemePreset.iosDark => const Color(0xFF161618).withValues(alpha: 0.84),
        AppThemePreset.iosLight => const Color(0xFFF9F9FB).withValues(alpha: 0.86),
        AppThemePreset.obsidianGold => const Color(0xFF121216).withValues(alpha: 0.86),
        AppThemePreset.auroraTeal => const Color(0xFF0E141D).withValues(alpha: 0.86),
        AppThemePreset.sakuraVelvet => const Color(0xFF16111B).withValues(alpha: 0.86),
      };
}

/// Custom semantic tokens attached to [ThemeData.extensions].
class AppThemeTokens extends ThemeExtension<AppThemeTokens> {
  const AppThemeTokens({
    required this.preset,
    required this.groupedBackground,
    required this.cardBackground,
    required this.secondaryFill,
    required this.hairlineSeparator,
    required this.navBarTint,
    required this.mutedText,
    required this.switchActive,
    required this.useFrostedChrome,
  });

  final AppThemePreset preset;
  final Color groupedBackground;
  final Color cardBackground;
  final Color secondaryFill;
  final Color hairlineSeparator;
  final Color navBarTint;
  final Color mutedText;
  final Color switchActive;
  final bool useFrostedChrome;

  static AppThemeTokens of(BuildContext context) {
    return Theme.of(context).extension<AppThemeTokens>() ??
        fromPreset(AppThemePreset.iosDark);
  }

  static AppThemeTokens fromPreset(AppThemePreset preset) {
    final isLight = preset.isLight;
    return AppThemeTokens(
      preset: preset,
      groupedBackground: preset.backgroundColor,
      cardBackground: preset.cardColor,
      secondaryFill: preset.secondarySurfaceColor,
      hairlineSeparator: preset.separatorColor,
      navBarTint: preset.navBarTintColor,
      mutedText: isLight ? const Color(0xFF6C6C70) : const Color(0xFF8E8E93),
      switchActive: preset.switchActiveColor,
      useFrostedChrome: true,
    );
  }

  @override
  AppThemeTokens copyWith({
    AppThemePreset? preset,
    Color? groupedBackground,
    Color? cardBackground,
    Color? secondaryFill,
    Color? hairlineSeparator,
    Color? navBarTint,
    Color? mutedText,
    Color? switchActive,
    bool? useFrostedChrome,
  }) {
    return AppThemeTokens(
      preset: preset ?? this.preset,
      groupedBackground: groupedBackground ?? this.groupedBackground,
      cardBackground: cardBackground ?? this.cardBackground,
      secondaryFill: secondaryFill ?? this.secondaryFill,
      hairlineSeparator: hairlineSeparator ?? this.hairlineSeparator,
      navBarTint: navBarTint ?? this.navBarTint,
      mutedText: mutedText ?? this.mutedText,
      switchActive: switchActive ?? this.switchActive,
      useFrostedChrome: useFrostedChrome ?? this.useFrostedChrome,
    );
  }

  @override
  AppThemeTokens lerp(ThemeExtension<AppThemeTokens>? other, double t) {
    if (other is! AppThemeTokens) return this;
    return AppThemeTokens(
      preset: t < 0.5 ? preset : other.preset,
      groupedBackground:
          Color.lerp(groupedBackground, other.groupedBackground, t) ??
              groupedBackground,
      cardBackground:
          Color.lerp(cardBackground, other.cardBackground, t) ?? cardBackground,
      secondaryFill:
          Color.lerp(secondaryFill, other.secondaryFill, t) ?? secondaryFill,
      hairlineSeparator:
          Color.lerp(hairlineSeparator, other.hairlineSeparator, t) ??
              hairlineSeparator,
      navBarTint: Color.lerp(navBarTint, other.navBarTint, t) ?? navBarTint,
      mutedText: Color.lerp(mutedText, other.mutedText, t) ?? mutedText,
      switchActive:
          Color.lerp(switchActive, other.switchActive, t) ?? switchActive,
      useFrostedChrome: t < 0.5 ? useFrostedChrome : other.useFrostedChrome,
    );
  }
}

/// Builds a cohesive, soft-lined [ThemeData] for [preset].
ThemeData buildAppTheme(AppThemePreset preset) {
  final tokens = AppThemeTokens.fromPreset(preset);
  final brightness = preset.isLight ? Brightness.light : Brightness.dark;
  final accent = preset.accentColor;

  final baseScheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: brightness,
  );

  final onPrimary =
      accent.computeLuminance() > 0.5 ? Colors.black : Colors.white;
  final onSurface = preset.isLight ? const Color(0xFF1C1C1E) : Colors.white;

  final scheme = baseScheme.copyWith(
    primary: accent,
    onPrimary: onPrimary,
    secondary: accent,
    surface: tokens.groupedBackground,
    surfaceContainerLowest: tokens.groupedBackground,
    surfaceContainerLow: tokens.cardBackground,
    surfaceContainer: tokens.cardBackground,
    surfaceContainerHigh: tokens.secondaryFill,
    surfaceContainerHighest: tokens.secondaryFill,
    onSurface: onSurface,
    onSurfaceVariant: tokens.mutedText,
    outline: tokens.hairlineSeparator,
    outlineVariant: tokens.hairlineSeparator.withValues(alpha: 0.65),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: tokens.groupedBackground,
    extensions: [tokens],
    appBarTheme: AppBarTheme(
      backgroundColor: tokens.groupedBackground,
      foregroundColor: onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: onSurface,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
    ),
    cardTheme: CardThemeData(
      color: tokens.cardBackground,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: tokens.hairlineSeparator.withValues(alpha: 0.55),
      thickness: 0.5,
      space: 0.5,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return tokens.switchActive;
        }
        return preset.isLight
            ? const Color(0xFFD1D1D6)
            : const Color(0xFF39393D);
      }),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.secondaryFill.withValues(alpha: 0.72),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: accent, width: 1.2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      isDense: true,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 54,
      elevation: 0,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      indicatorColor: accent.withValues(alpha: preset.isLight ? 0.14 : 0.18),
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 22,
          color: selected ? accent : tokens.mutedText,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? accent : tokens.mutedText,
          height: 1.1,
        );
      }),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.cardBackground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tokens.cardBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
    ),
  );
}

/// Frosted translucent wrapper for the compact bottom [NavigationBar].
class FrostedBottomBarShell extends StatelessWidget {
  const FrostedBottomBarShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.navBarTint,
            border: Border(
              top: BorderSide(
                color: tokens.hairlineSeparator.withValues(alpha: 0.45),
                width: 0.5,
              ),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
