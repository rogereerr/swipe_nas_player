import '../models/source_config.dart';
import '../privacy/credential_vault.dart';
import 'media_source.dart';
import 'web/mock_web_source.dart';

/// Web preview source registry returning [MockWebSource] without importing `dart:io`.
class MediaSourceRegistry {
  MediaSourceRegistry({required CredentialVault vault});

  final Map<String, MediaSource> _instances = {};

  Future<MediaSource> getOrCreate(SourceConfig config) async {
    return _instances.putIfAbsent(config.id, () => MockWebSource(config));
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
  }
}
