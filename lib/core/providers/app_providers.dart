import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/local_llm_client.dart';
import '../database/database_factory.dart';
import '../models/media_item.dart';
import '../player/media_kit_video_engine.dart';
import '../player/video_engine.dart';
import '../privacy/credential_vault.dart';
import '../privacy/privacy_guard.dart';
import '../sources/source_factory.dart';
import '../storage/media_stats_repository.dart';
import '../theme/app_themes.dart';
import '../thumbnails/thumbnail_service.dart';

/// User deletion behavior when pressing Delete inside the player or library.
enum DeleteBehavior {
  moveToSwipeTrash,
  permanentWithConfirm,
}

/// Labels for the WebDAV host shortcut buttons. The actual addresses are
/// entered by the user in Settings and persisted in [AppPreferences] — no
/// private LAN/Tailscale addresses are bundled in this public source tree.
class WebDavHostPreset {
  const WebDavHostPreset(this.label);

  final String label;

  static const lan = WebDavHostPreset('局域网');
  static const tailscale = WebDavHostPreset('Tailscale');
  static const custom = WebDavHostPreset('自定义');
}

/// Application preferences state managed by [AppPreferencesNotifier].
class AppPreferences {
  const AppPreferences({
    this.deleteBehavior = DeleteBehavior.moveToSwipeTrash,
    this.privacyCurtainEnabled = true,
    this.secureScreenEnabled = true,
    this.appLockEnabled = false,
    this.biometricEnabled = false,
    this.themePreset = AppThemePreset.iosDark,
    this.localeCode = 'system',
    this.autoPlayNext = false,
    this.webDavHost = '',
    this.webDavLanHost = '',
    this.webDavTailscaleHost = '',
    this.previewToken = '',
    this.previewPort = '',
    this.llmConfig = const LocalLlmConfig(),
  });

  final DeleteBehavior deleteBehavior;
  final bool privacyCurtainEnabled;
  final bool secureScreenEnabled;
  final bool appLockEnabled;
  final bool biometricEnabled;
  final AppThemePreset themePreset;
  final String localeCode;

  /// When `true`, the feed advances to the next video after one finishes.
  final bool autoPlayNext;

  /// Host override for all WebDAV sources. Empty means use each source's own
  /// stored address. See [WebDavHostPreset].
  final String webDavHost;

  /// User-configured shortcut addresses for the LAN / Tailscale buttons.
  /// Empty by default so no private address ships in the public source.
  final String webDavLanHost;
  final String webDavTailscaleHost;

  /// Shared secret sent to the NAS-side preview trigger service. Empty means
  /// no secret is bundled and preview auto-generation is disabled.
  final String previewToken;

  /// Port of the user's preview trigger service. Empty disables auto-trigger.
  final String previewPort;
  final LocalLlmConfig llmConfig;

  AppPreferences copyWith({
    DeleteBehavior? deleteBehavior,
    bool? privacyCurtainEnabled,
    bool? secureScreenEnabled,
    bool? appLockEnabled,
    bool? biometricEnabled,
    AppThemePreset? themePreset,
    String? localeCode,
    bool? autoPlayNext,
    String? webDavHost,
    String? webDavLanHost,
    String? webDavTailscaleHost,
    String? previewToken,
    String? previewPort,
    LocalLlmConfig? llmConfig,
  }) {
    return AppPreferences(
      deleteBehavior: deleteBehavior ?? this.deleteBehavior,
      privacyCurtainEnabled:
          privacyCurtainEnabled ?? this.privacyCurtainEnabled,
      secureScreenEnabled: secureScreenEnabled ?? this.secureScreenEnabled,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      themePreset: themePreset ?? this.themePreset,
      localeCode: localeCode ?? this.localeCode,
      autoPlayNext: autoPlayNext ?? this.autoPlayNext,
      webDavHost: webDavHost ?? this.webDavHost,
      webDavLanHost: webDavLanHost ?? this.webDavLanHost,
      webDavTailscaleHost: webDavTailscaleHost ?? this.webDavTailscaleHost,
      previewToken: previewToken ?? this.previewToken,
      previewPort: previewPort ?? this.previewPort,
      llmConfig: llmConfig ?? this.llmConfig,
    );
  }
}

class AppPreferencesNotifier extends Notifier<AppPreferences> {
  bool _hydrated = false;

  @override
  AppPreferences build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_hydratePersisted());
    }
    return const AppPreferences();
  }

  Future<void> _hydratePersisted() async {
    try {
      final vault = ref.read(credentialVaultProvider);
      final savedTheme = await vault.readAppPref('theme_preset');
      final savedLocale = await vault.readAppPref('locale_code');
      final savedAutoPlay = await vault.readAppPref('auto_play_next');
      final savedHost = await vault.readAppPref('webdav_host');
      final savedLanHost = await vault.readAppPref('webdav_lan_host');
      final savedTsHost = await vault.readAppPref('webdav_tailscale_host');
      final savedToken = await vault.readAppPref('preview_token');
      final savedPort = await vault.readAppPref('preview_port');
      if (savedHost != null && savedHost.isNotEmpty) {
        state = state.copyWith(webDavHost: savedHost);
      }
      if (savedLanHost != null && savedLanHost.isNotEmpty) {
        state = state.copyWith(webDavLanHost: savedLanHost);
      }
      if (savedTsHost != null && savedTsHost.isNotEmpty) {
        state = state.copyWith(webDavTailscaleHost: savedTsHost);
      }
      if (savedToken != null && savedToken.isNotEmpty) {
        state = state.copyWith(previewToken: savedToken);
      }
      if (savedPort != null && savedPort.isNotEmpty) {
        state = state.copyWith(previewPort: savedPort);
      }
      if (savedAutoPlay != null) {
        state = state.copyWith(autoPlayNext: savedAutoPlay == 'true');
      }
      AppThemePreset? parsedTheme;
      if (savedTheme != null) {
        parsedTheme = AppThemePreset.values
            .where((t) => t.name == savedTheme)
            .firstOrNull;
      }
      if (parsedTheme != null || (savedLocale != null && savedLocale.isNotEmpty)) {
        state = state.copyWith(
          themePreset: parsedTheme ?? state.themePreset,
          localeCode: (savedLocale != null && savedLocale.isNotEmpty)
              ? savedLocale
              : state.localeCode,
        );
      }
    } catch (_) {
      // Safe no-op in headless widget tests without keystore channels.
    }
  }

  Future<void> _savePref(String key, String value) async {
    try {
      await ref.read(credentialVaultProvider).saveAppPref(key, value);
    } catch (_) {}
  }

  void setDeleteBehavior(DeleteBehavior behavior) {
    state = state.copyWith(deleteBehavior: behavior);
  }

  /// Switch the host used by all WebDAV sources at runtime. Pass '' to use
  /// each source's own stored address. Persisted so it survives restarts.
  Future<void> setWebDavHost(String host) async {
    final normalized = host.trim();
    state = state.copyWith(webDavHost: normalized);
    await _savePref('webdav_host', normalized);
  }

  /// Persist the user's LAN shortcut address (authority only, may include port).
  Future<void> setWebDavLanHost(String host) async {
    final normalized = host.trim();
    state = state.copyWith(webDavLanHost: normalized);
    await _savePref('webdav_lan_host', normalized);
  }

  /// Persist the user's Tailscale shortcut address (authority only).
  Future<void> setWebDavTailscaleHost(String host) async {
    final normalized = host.trim();
    state = state.copyWith(webDavTailscaleHost: normalized);
    await _savePref('webdav_tailscale_host', normalized);
  }

  /// Persist the shared secret for the NAS preview trigger service.
  Future<void> setPreviewToken(String token) async {
    final normalized = token.trim();
    state = state.copyWith(previewToken: normalized);
    await _savePref('preview_token', normalized);
  }

  /// Persist the port of the user's preview trigger service.
  Future<void> setPreviewPort(String port) async {
    final normalized = port.trim();
    state = state.copyWith(previewPort: normalized);
    await _savePref('preview_port', normalized);
  }

  void setPrivacyCurtainEnabled(bool enabled) {
    state = state.copyWith(privacyCurtainEnabled: enabled);
  }

  void setSecureScreenEnabled(bool enabled) {
    state = state.copyWith(secureScreenEnabled: enabled);
    ref.read(privacyGuardProvider).setSecureScreen(enabled);
  }

  void setAppLockEnabled(bool enabled) {
    state = state.copyWith(appLockEnabled: enabled);
  }

  void setBiometricEnabled(bool enabled) {
    state = state.copyWith(biometricEnabled: enabled);
  }

  void setThemePreset(AppThemePreset preset) {
    state = state.copyWith(themePreset: preset);
    unawaited(_savePref('theme_preset', preset.name));
  }

  void setAutoPlayNext(bool enabled) {
    state = state.copyWith(autoPlayNext: enabled);
    unawaited(_savePref('auto_play_next', enabled.toString()));
  }

  void setLocaleCode(String localeCode) {
    state = state.copyWith(localeCode: localeCode);
    unawaited(_savePref('locale_code', localeCode));
  }

  void updateLlmConfig(LocalLlmConfig config) {
    state = state.copyWith(llmConfig: config);
  }
}

/// Active navigation tab index (0 = Feed, 1 = Library, 2 = Settings).
class NavigationTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void selectTab(int index) {
    state = index;
    if (index != 0) {
      ref.read(immersiveFeedProvider.notifier).setImmersive(false);
    }
  }
}

final mediaStatsRepositoryProvider = Provider<MediaStatsRepository>((ref) {
  return createDefaultMediaStatsRepository();
});

final credentialVaultProvider = Provider<CredentialVault>((ref) {
  return CredentialVault();
});

final privacyGuardProvider = Provider<PrivacyGuard>((ref) {
  return PrivacyGuard();
});

final videoEngineProvider = Provider<VideoEngine>((ref) {
  return const MediaKitVideoEngine();
});

final localLlmClientProvider = Provider<LocalLlmClient>((ref) {
  return LocalLlmClient();
});

final thumbnailServiceProvider = Provider<ThumbnailService>((ref) {
  final engine = ref.watch(videoEngineProvider);
  // WebDAV videos carry a small `<video>.jpg` sidecar on the NAS; local
  // desktop videos carry a full-size preview in a `swipe_nas_player预览/`
  // sub-folder next to the video. Resolving an existing sidecar is a single
  // small read, far cheaper than opening/seeking/screenshotting the video.
  // Other source types (SMB, mock) keep the frame-extraction path.
  Future<Uint8List?> sidecarResolver(MediaItem item) async {
    if (item.sourceType != MediaSourceType.webdav &&
        item.sourceType != MediaSourceType.local) {
      return null;
    }
    try {
      final sources = await ref.read(mediaStatsRepositoryProvider).getSources();
      final config = sources.where((s) => s.id == item.sourceId).firstOrNull;
      if (config == null) return null;
      final source =
          await ref.read(mediaSourceRegistryProvider).getOrCreate(config);
      return await source.fetchSidecarBytes(item);
    } catch (_) {
      return null;
    }
  }
  final service = ThumbnailService(
    engine: engine,
    sidecarResolver: sidecarResolver,
  );
  ref.onDispose(service.dispose);
  return service;
});

final mediaSourceRegistryProvider = Provider<MediaSourceRegistry>((ref) {
  final vault = ref.watch(credentialVaultProvider);
  // Rebuild the whole registry when the WebDAV host preset changes, so every
  // cached WebDAV source is recreated against the new LAN/Tailscale address.
  // Watch only the host field so unrelated preference changes don't tear down
  // live playback sources.
  final webDavHost = ref.watch(
    appPreferencesProvider.select((p) => p.webDavHost),
  );
  final previewToken = ref.watch(
    appPreferencesProvider.select((p) => p.previewToken),
  );
  final previewPort = ref.watch(
    appPreferencesProvider.select((p) => p.previewPort),
  );
  final registry = MediaSourceRegistry(
    vault: vault,
    webDavHostOverride: webDavHost,
    previewToken: previewToken,
    previewPort: previewPort,
  );
  ref.onDispose(registry.dispose);
  return registry;
});

/// Optional callback invoked by [PrivacyCurtainWrapper] when the app enters
/// background so active playback pauses immediately.
class ActivePauseHookNotifier extends Notifier<Future<void> Function()?> {
  @override
  Future<void> Function()? build() => null;

  void register(Future<void> Function()? hook) => state = hook;
}

final activePauseHookProvider =
    NotifierProvider<ActivePauseHookNotifier, Future<void> Function()?>(
  ActivePauseHookNotifier.new,
);

/// Controls whether the feed is currently in immersive fullscreen (clear-screen
/// or landscape playback), hiding the app's bottom NavigationBar / rail.
class ImmersiveFeedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setImmersive(bool value) => state = value;
}

final immersiveFeedProvider = NotifierProvider<ImmersiveFeedNotifier, bool>(
  ImmersiveFeedNotifier.new,
);

/// Controls whether "听视频" (audio-only power-saving & background listening)
/// is active. When enabled, backgrounding the app keeps audio playing.
class AudioOnlyModeNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setAudioOnly(bool value) => state = value;
}

final audioOnlyModeProvider = NotifierProvider<AudioOnlyModeNotifier, bool>(
  AudioOnlyModeNotifier.new,
);

final appPreferencesProvider =
    NotifierProvider<AppPreferencesNotifier, AppPreferences>(
  AppPreferencesNotifier.new,
);

final navigationTabProvider = NotifierProvider<NavigationTabNotifier, int>(
  NavigationTabNotifier.new,
);

/// One-shot request from the player to the library: open folder mode and jump
/// to this relative folder path. Consumed once by [LibraryPage].
class LibraryFolderJumpNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void request(String folderPath) => state = folderPath;

  void consume() => state = null;
}

final libraryFolderJumpProvider =
    NotifierProvider<LibraryFolderJumpNotifier, String?>(
  LibraryFolderJumpNotifier.new,
);
