import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:smb_connect/smb_connect.dart';

import '../../models/media_item.dart';
import '../../models/source_config.dart';
import '../media_source.dart';
import 'random_access_byte_source.dart';
import 'smb_stream_proxy.dart';

/// SMB v2/v3 [MediaSource] powered by pure-Dart `smb_connect` and backed by
/// [SmbStreamProxy] so `media_kit` streams and seeks smoothly on Android & iOS.
class SmbMediaSource with SequentialBatchTrash implements MediaSource {
  SmbMediaSource({
    required this.config,
    required this.password,
    required this.proxy,
  });

  @override
  final SourceConfig config;

  final String password;
  final SmbStreamProxy proxy;

  SmbConnect? _connection;

  @override
  String get id => config.id;

  @override
  String get displayName => config.name;

  @override
  MediaSourceType get type => MediaSourceType.smb;

  String get _baseSmbPath {
    final share = config.shareName.replaceAll(RegExp(r'^/+|/+$'), '');
    final sub = config.rootPath.replaceAll('\\', '/').replaceAll(RegExp(r'^/+|/+$'), '');
    if (sub.isEmpty) return '/$share';
    return '/$share/$sub';
  }

  String _fullSmbPath(String relativePath) {
    final cleaned = relativePath.replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');
    return '$_baseSmbPath/$cleaned';
  }

  String get _trashSmbPath => '$_baseSmbPath/$kSwipeTrashFolderName';

  Future<SmbConnect> _ensureConnected() async {
    if (_connection != null) return _connection!;
    _connection = await SmbConnect.connectAuth(
      host: config.host,
      username: config.username,
      password: password,
      domain: config.domain,
      onDisconnect: (_) => _connection = null,
    );
    return _connection!;
  }

  @override
  Future<List<MediaItem>> scanMedia() async {
    final conn = await _ensureConnected();
    final rootFolder = await conn.file(_baseSmbPath);
    final results = <MediaItem>[];
    await _walkFolder(conn, rootFolder, '', results);
    return results;
  }

  Future<void> _walkFolder(
    SmbConnect conn,
    SmbFile folder,
    String prefix,
    List<MediaItem> out,
  ) async {
    final entries = await conn.listFiles(folder);
    for (final entry in entries) {
      if (entry.name.startsWith('.') || entry.isHidden()) continue;
      final rel = prefix.isEmpty ? entry.name : '$prefix/${entry.name}';
      if (entry.isDirectory()) {
        await _walkFolder(conn, entry, rel, out);
      } else if (entry.isFile()) {
        final ext = p.extension(entry.name).toLowerCase();
        if (!kSupportedVideoExtensions.contains(ext)) continue;
        out.add(
          MediaItem(
            id: computeMediaId(id, rel),
            sourceId: id,
            sourceType: MediaSourceType.smb,
            relativePath: rel,
            title: p.basenameWithoutExtension(entry.name),
            uri: entry.path,
            sizeBytes: entry.size,
            updatedAt: entry.lastModified > 0
                ? DateTime.fromMillisecondsSinceEpoch(entry.lastModified)
                : null,
          ),
        );
      }
    }
  }

  @override
  Future<Uri> resolvePlayableUri(MediaItem item) async {
    await proxy.start();
    return proxy.buildStreamUri(
      sourceId: id,
      relativePath: item.isTrashed ? item.uri : item.relativePath,
    );
  }

  @override
  Future<Uint8List?> fetchSidecarBytes(MediaItem item) async => null;

  @override
  Future<bool> previewsAvailable(List<MediaItem> items) async => false;

  @override
  Future<bool> requestPreviewGeneration() async => false;

  /// Opens a [RandomAccessByteSource] for [SmbStreamProxy] to serve HTTP Range
  /// requests directly from the SMB share.
  Future<RandomAccessByteSource?> openByteSource(String relativeOrFullPath) async {
    final conn = await _ensureConnected();
    final smbPath = relativeOrFullPath.startsWith('/')
        ? relativeOrFullPath
        : _fullSmbPath(relativeOrFullPath);
    final smbFile = await conn.file(smbPath);
    if (!smbFile.isExists || !smbFile.isFile()) return null;
    return _SmbRandomAccessByteSource(
      conn: conn,
      file: smbFile,
      contentType: SmbStreamProxy.mimeTypeForPath(smbFile.name),
    );
  }

  @override
  Future<String> moveToTrash(MediaItem item) async {
    final conn = await _ensureConnected();
    final trashFolder = await conn.file(_trashSmbPath);
    if (!trashFolder.isExists) {
      await conn.createFolder(_trashSmbPath);
    }
    final srcPath = item.uri.startsWith('/') ? item.uri : _fullSmbPath(item.relativePath);
    final srcFile = await conn.file(srcPath);
    if (!srcFile.isExists) return srcPath;

    final stamp = DateTime.now().millisecondsSinceEpoch;
    final stem = p.basenameWithoutExtension(srcFile.name);
    final ext = p.extension(srcFile.name);
    final dstPath = '$_trashSmbPath/${stem}_$stamp$ext';
    await conn.rename(srcFile, dstPath, replace: true);
    return dstPath;
  }

  @override
  Future<String> restoreFromTrash(MediaItem item) async {
    final conn = await _ensureConnected();
    final trashedFile = await conn.file(item.uri);
    final dstPath = _fullSmbPath(item.relativePath);
    if (!trashedFile.isExists) return dstPath;
    await conn.rename(trashedFile, dstPath, replace: true);
    return dstPath;
  }

  @override
  Future<int> emptyTrash() async {
    final conn = await _ensureConnected();
    final trashFolder = await conn.file(_trashSmbPath);
    if (!trashFolder.isExists) return 0;
    final entries = await conn.listFiles(trashFolder);
    var removed = 0;
    for (final entry in entries) {
      if (entry.isFile()) {
        await conn.delete(entry);
        removed++;
      }
    }
    return removed;
  }

  @override
  Future<bool> deletePermanently(MediaItem item) async {
    final conn = await _ensureConnected();
    final targetPath = item.uri.startsWith('/') ? item.uri : _fullSmbPath(item.relativePath);
    final file = await conn.file(targetPath);
    if (!file.isExists) return false;
    await conn.delete(file);
    return true;
  }

  @override
  Future<void> dispose() async {
    final conn = _connection;
    _connection = null;
    if (conn != null) {
      await conn.close();
    }
  }
}

class _SmbRandomAccessByteSource implements RandomAccessByteSource {
  _SmbRandomAccessByteSource({
    required this.conn,
    required this.file,
    required this.contentType,
  });

  final SmbConnect conn;
  final SmbFile file;

  @override
  final String contentType;

  @override
  Future<int> getLength() async => file.size;

  @override
  Stream<Uint8List> openRange(int start, int end) async* {
    final stream = await conn.openRead(file, start, end);
    yield* stream;
  }
}
