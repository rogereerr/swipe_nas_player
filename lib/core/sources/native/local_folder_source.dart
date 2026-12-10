import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/media_item.dart';
import '../../models/source_config.dart';
import '../media_source.dart';

/// Local filesystem [MediaSource] scanning a user-selected directory.
///
/// Automatically skips hidden folders and `.swipe_trash`, and creates a
/// `.nomedia` marker inside `.swipe_trash` so trashed files never pollute
/// system media galleries.
class LocalFolderSource implements MediaSource {
  LocalFolderSource(this.config);

  @override
  final SourceConfig config;

  @override
  String get id => config.id;

  @override
  String get displayName => config.name;

  @override
  MediaSourceType get type => MediaSourceType.local;

  Directory get _rootDir => Directory(config.rootPath);
  Directory get _trashDir => Directory(p.join(config.rootPath, kSwipeTrashFolderName));

  @override
  Future<List<MediaItem>> scanMedia() async {
    if (!await _rootDir.exists()) return const [];
    final results = <MediaItem>[];
    await _walkDirectory(_rootDir, results);
    return results;
  }

  Future<void> _walkDirectory(Directory dir, List<MediaItem> out) async {
    await for (final entity in dir.list(followLinks: false)) {
      final base = p.basename(entity.path);
      if (base.startsWith('.')) continue;

      if (entity is Directory) {
        await _walkDirectory(entity, out);
      } else if (entity is File) {
        final ext = p.extension(base).toLowerCase();
        if (!kSupportedVideoExtensions.contains(ext)) continue;
        final stat = await entity.stat();
        final relativePath = p.relative(entity.path, from: config.rootPath);
        out.add(
          MediaItem(
            id: computeMediaId(id, relativePath),
            sourceId: id,
            sourceType: MediaSourceType.local,
            relativePath: relativePath.replaceAll('\\', '/'),
            title: p.basenameWithoutExtension(base),
            uri: entity.path,
            sizeBytes: stat.size,
            updatedAt: stat.modified,
          ),
        );
      }
    }
  }

  @override
  Future<Uri> resolvePlayableUri(MediaItem item) async {
    return Uri.file(item.uri);
  }

  @override
  Future<String> moveToTrash(MediaItem item) async {
    final sourceFile = File(item.uri);
    if (!await sourceFile.exists()) {
      return item.uri;
    }
    if (!await _trashDir.exists()) {
      await _trashDir.create(recursive: true);
    }
    final nomedia = File(p.join(_trashDir.path, '.nomedia'));
    if (!await nomedia.exists()) {
      await nomedia.create();
    }

    var targetPath = p.join(_trashDir.path, p.basename(sourceFile.path));
    if (await File(targetPath).exists()) {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final stem = p.basenameWithoutExtension(sourceFile.path);
      final ext = p.extension(sourceFile.path);
      targetPath = p.join(_trashDir.path, '${stem}_$stamp$ext');
    }

    final moved = await sourceFile.rename(targetPath);
    return moved.path;
  }

  @override
  Future<String> restoreFromTrash(MediaItem item) async {
    final trashedFile = File(item.uri);
    final originalPath = p.join(config.rootPath, item.relativePath);
    if (!await trashedFile.exists()) {
      return originalPath;
    }
    final parent = Directory(p.dirname(originalPath));
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final restored = await trashedFile.rename(originalPath);
    return restored.path;
  }

  @override
  Future<int> emptyTrash() async {
    if (!await _trashDir.exists()) return 0;
    var removed = 0;
    await for (final entity in _trashDir.list(followLinks: false)) {
      if (p.basename(entity.path) == '.nomedia') continue;
      if (entity is File) {
        await entity.delete();
        removed++;
      }
    }
    return removed;
  }

  @override
  Future<bool> deletePermanently(MediaItem item) async {
    final file = File(item.uri);
    if (!await file.exists()) return false;
    await file.delete();
    return true;
  }

  @override
  Future<void> dispose() async {}
}
