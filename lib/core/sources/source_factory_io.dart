import '../models/media_item.dart';
import '../models/source_config.dart';
import '../privacy/credential_vault.dart';
import 'media_source.dart';
import 'native/local_folder_source.dart';
import 'native/random_access_byte_source.dart';
import 'native/smb_media_source.dart';
import 'native/smb_stream_proxy.dart';
import 'native/webdav_source.dart';
import 'native/webdav_scan_cache.dart';

/// Native (Android / iOS / Desktop) source registry managing [MediaSource]
/// instances and the shared singleton [SmbStreamProxy].
class MediaSourceRegistry {
  MediaSourceRegistry({
    required this.vault,
    this.webDavHostOverride = '',
    this.previewToken = '',
    this.previewPort = '',
  }) {
    _proxy = SmbStreamProxy(resolver: _resolveSmbByteSource);
  }

  final CredentialVault vault;

  /// Current WebDAV host authority override (LAN / Tailscale / empty).
  final String webDavHostOverride;

  /// Shared secret forwarded to the NAS preview trigger service. Empty means
  /// the feature is unconfigured; no secret is stored in source code.
  final String previewToken;

  /// Port of the user-configured preview trigger service (empty = disabled).
  final String previewPort;
  late final SmbStreamProxy _proxy;
  final WebDavScanCache _webDavScanCache = WebDavScanCache();
  final Map<String, MediaSource> _instances = {};

  Future<MediaSource> getOrCreate(SourceConfig config) async {
    final existing = _instances[config.id];
    if (existing != null) return existing;

    late final MediaSource created;
    switch (config.type) {
      case MediaSourceType.local:
        created = LocalFolderSource(config);
      case MediaSourceType.smb:
        final password = await vault.readSourcePassword(config.id) ?? '';
        created = SmbMediaSource(
          config: config,
          password: password,
          proxy: _proxy,
        );
      case MediaSourceType.webdav:
        final password = await vault.readSourcePassword(config.id) ?? '';
        created = WebDavSource(
          config: config,
          password: password,
          proxy: _proxy,
          hostOverride: webDavHostOverride,
          previewToken: previewToken,
          previewPort: previewPort,
          scanCache: _webDavScanCache,
        );
    }
    _instances[config.id] = created;
    return created;
  }

  Future<RandomAccessByteSource?> _resolveSmbByteSource(
    String sourceId,
    String relativePath,
  ) async {
    final source = _instances[sourceId];
    if (source is SmbMediaSource) {
      return source.openByteSource(relativePath);
    }
    if (source is WebDavSource) {
      return source.openByteSource(relativePath);
    }
    return null;
  }

  Future<void> remove(String sourceId) async {
    final instance = _instances.remove(sourceId);
    await instance?.dispose();
    if (instance is WebDavSource) {
      await _webDavScanCache.clear(sourceId);
    }
  }

  Future<void> dispose() async {
    for (final instance in _instances.values) {
      await instance.dispose();
    }
    _instances.clear();
    await _proxy.stop();
  }
}
