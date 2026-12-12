import 'dart:typed_data';
import '../../models/media_item.dart';
import '../../models/source_config.dart';
import '../media_source.dart';

/// Reserved v1.1 WebDAV media source stub.
class WebDavSourceStub with SequentialBatchTrash implements MediaSource {
  WebDavSourceStub(this.config);

  @override
  final SourceConfig config;

  @override
  String get id => config.id;

  @override
  String get displayName => config.name;

  @override
  MediaSourceType get type => MediaSourceType.webdav;

  @override
  Future<List<MediaItem>> scanMedia() async {
    throw UnsupportedError('WebDAV 数据源将在 v1.1 版本开放，当前 Phase 1 优先支持本地目录与 SMB。');
  }

  @override
  Future<Uri> resolvePlayableUri(MediaItem item) async {
    throw UnsupportedError('WebDAV 数据源将在 v1.1 版本开放。');
  }

  @override
  Future<Uint8List?> fetchSidecarBytes(MediaItem item) async => null;

  @override
  Future<bool> previewsAvailable(List<MediaItem> items) async => false;

  @override
  Future<bool> requestPreviewGeneration() async => false;

  @override
  Future<String> moveToTrash(MediaItem item) async {
    throw UnsupportedError('WebDAV 数据源将在 v1.1 版本开放。');
  }

  @override
  Future<String> restoreFromTrash(MediaItem item) async {
    throw UnsupportedError('WebDAV 数据源将在 v1.1 版本开放。');
  }

  @override
  Future<int> emptyTrash() async => 0;

  @override
  Future<bool> deletePermanently(MediaItem item) async => false;

  @override
  Future<void> dispose() async {}
}
