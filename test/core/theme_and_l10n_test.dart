import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:swipe_nas_player/core/l10n/app_localizations.dart';
import 'package:swipe_nas_player/core/theme/app_themes.dart';

void main() {
  group('AppThemePreset & buildAppTheme', () {
    test('provides at least 4 themes including iOS presets and compact bottom bar', () {
      expect(AppThemePreset.values.length, greaterThanOrEqualTo(4));
      expect(AppThemePreset.values, contains(AppThemePreset.iosDark));
      expect(AppThemePreset.values, contains(AppThemePreset.iosLight));

      for (final preset in AppThemePreset.values) {
        final theme = buildAppTheme(preset);
        expect(theme.navigationBarTheme.height, lessThanOrEqualTo(56));
        expect(theme.extension<AppThemeTokens>(), isNotNull);
      }
      expect(buildAppTheme(AppThemePreset.iosLight).brightness, Brightness.light);
      expect(buildAppTheme(AppThemePreset.iosDark).brightness, Brightness.dark);
    });
  });

  group('Top 50 languages & system fallback', () {
    test('contains 50 distinct languages supported by Material & Cupertino delegates', () {
      expect(kTop50Languages.length, 50);
      final codes = kTop50Languages.map((e) => e.code).toSet();
      expect(codes.length, 50);

      for (final option in kTop50Languages) {
        expect(
          GlobalMaterialLocalizations.delegate.isSupported(option.locale),
          isTrue,
          reason: '${option.code} must be supported by GlobalMaterialLocalizations',
        );
        expect(
          GlobalCupertinoLocalizations.delegate.isSupported(option.locale),
          isTrue,
          reason: '${option.code} must be supported by GlobalCupertinoLocalizations',
        );
      }
    });

    test('prioritizes system locale when preference is system', () {
      expect(resolvePreferredLocale('system'), isNull);
      expect(resolvePreferredLocale('ja_JP'), const Locale('ja', 'JP'));

      final resolvedJa = resolveSystemFallbackLocale(
        const Locale('ja', 'JP'),
        AppLocalizations.supportedLocales,
      );
      expect(resolvedJa, const Locale('ja', 'JP'));

      final resolvedHant = resolveSystemFallbackLocale(
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        AppLocalizations.supportedLocales,
      );
      expect(resolvedHant, const Locale('zh', 'TW'));
    });
  });
}
