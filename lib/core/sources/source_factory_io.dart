import '../models/media_item.dart';
import '../models/source_config.dart';
import '../privacy/credential_vault.dart';
import 'media_source.dart';
import 'native/local_folder_source.dart';
import 'native/random_access_byte_source.dart';
import 'native/smb_media_source.dart';
import 'native/smb_stream_proxy.dart';
import 'native/webdav_source_stub.dart';

/// Native (Android / iOS / Desktop) source registry managing [MediaSource]
/// instances and the shared singleton [SmbStreamProxy].
class MediaSourceRegistry {
  MediaSourceRegistry({required this.vault}) {
    _proxy = SmbStreamProxy(resolver: _resolveSmbByteSource);
  }

  final CredentialVault vault;
  late final SmbStreamProxy _proxy;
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
        created = WebDavSourceStub(config);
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
    return null;
  }

  Future<void> remove(String sourceId) async {
    final instance = _instances.remove(sourceId);
    await instance?.dispose();
  }

  Future<void> dispose() async {
    for (final instance in _instances.values) {
      await instance.dispose();
    }
    _instances.clear();
    await _proxy.stop();
  }
}
