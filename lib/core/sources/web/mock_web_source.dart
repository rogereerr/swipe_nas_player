import 'dart:typed_data';
import '../../models/media_item.dart';
import '../../models/source_config.dart';
import '../media_source.dart';

/// Built-in demo [MediaSource] for Chrome Web UI preview and hot-reload testing.
class MockWebSource with SequentialBatchTrash implements MediaSource {
  MockWebSource(this.config);

  @override
  final SourceConfig config;

  @override
  String get id => config.id;

  @override
  String get displayName => config.name;

  @override
  MediaSourceType get type => config.type;

  @override
  Future<List<MediaItem>> scanMedia() async {
    return [
      MediaItem(
        id: computeMediaId(id, 'demo/vertical_city_night.mp4'),
        sourceId: id,
        sourceType: MediaSourceType.local,
        relativePath: 'demo/vertical_city_night.mp4',
        title: '演示视频 01 - 夜景竖屏流 (4K H.265)',
        uri: 'mock://demo/vertical_city_night.mp4',
        sizeBytes: 420 * 1024 * 1024,
        durationMs: 185000,
        codec: 'hevc',
        playCount: 6,
        lastPlayedAt: DateTime.now().subtract(const Duration(hours: 3)),
        completionRate: 0.92,
        isFavorite: true,
        tags: const ['夜景', '竖屏', '高码率'],
      ),
      MediaItem(
        id: computeMediaId(id, 'demo/nas_archive_old_h264.mkv'),
        sourceId: id,
        sourceType: MediaSourceType.smb,
        relativePath: 'demo/nas_archive_old_h264.mkv',
        title: '演示视频 02 - 吃灰大体积旧藏 (H.264 待瘦身)',
        uri: 'mock://demo/nas_archive_old_h264.mkv',
        sizeBytes: 2450 * 1024 * 1024,
        durationMs: 3600000,
        codec: 'h264',
        playCount: 0,
        tags: const ['旧藏', '大文件'],
      ),
      MediaItem(
        id: computeMediaId(id, 'demo/nas_clip_action.mp4'),
        sourceId: id,
        sourceType: MediaSourceType.smb,
        relativePath: 'demo/nas_clip_action.mp4',
        title: '演示视频 03 - NAS 局域网流畅拖动测试',
        uri: 'mock://demo/nas_clip_action.mp4',
        sizeBytes: 1180 * 1024 * 1024,
        durationMs: 920000,
        codec: 'h264',
        playCount: 1,
        lastPlayedAt: DateTime.now().subtract(const Duration(days: 200)),
        completionRate: 0.35,
        tags: const ['NAS', 'SMB'],
      ),
    ];
  }

  @override
  Future<Uri> resolvePlayableUri(MediaItem item) async => Uri.parse(item.uri);

  @override
  Future<Uint8List?> fetchSidecarBytes(MediaItem item) async => null;

  @override
  Future<bool> previewsAvailable(List<MediaItem> items) async => false;

  @override
  Future<bool> requestPreviewGeneration() async => false;

  @override
  Future<String> moveToTrash(MediaItem item) async =>
      'mock://$kSwipeTrashFolderName/${item.title}';

  @override
  Future<String> restoreFromTrash(MediaItem item) async =>
      'mock://${item.relativePath}';

  @override
  Future<int> emptyTrash() async => 0;

  @override
  Future<bool> deletePermanently(MediaItem item) async => true;

  @override
  Future<void> dispose() async {}
}
