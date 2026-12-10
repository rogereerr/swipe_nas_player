import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/media_item.dart';
import '../models/source_config.dart';

/// Common supported video extensions across local and NAS shares.
const Set<String> kSupportedVideoExtensions = {
  '.mp4',
  '.mkv',
  '.avi',
  '.mov',
  '.webm',
  '.flv',
  '.mpg',
  '.mpeg',
  '.m4v',
  '.ts',
};

/// Folder name used inside a source root for safe reversible deletion.
const String kSwipeTrashFolderName = '.swipe_trash';

/// Reserved source ID & root marker for default device-wide local media scan.
const String kDefaultDeviceMediaSourceId = 'local_device_media_default';
const String kDefaultDeviceMediaRoot = 'mediastore://all';

/// Deterministic SHA-256 media ID derived from [sourceId] and [relativePath].
String computeMediaId(String sourceId, String relativePath) {
  final normalized = relativePath.replaceAll('\\', '/');
  return sha256.convert(utf8.encode('$sourceId::$normalized')).toString();
}

/// Abstraction over any media backend (local directory, SMB share, WebDAV).
///
/// Implementations keep platform-specific file access and LAN proxy streaming
/// behind this contract so UI and playback layers remain cross-platform.
abstract interface class MediaSource {
  /// Configuration metadata for this source.
  SourceConfig get config;

  /// Unique identifier for this configured source.
  String get id => config.id;

  /// Human-readable label shown in the library UI.
  String get displayName => config.name;

  /// Backend type of this source.
  MediaSourceType get type => config.type;

  /// Scans the configured directory or share and returns discovered media items.
  Future<List<MediaItem>> scanMedia();

  /// Resolves a playable URI (local file URI or `127.0.0.1` HTTP Range proxy URL).
  Future<Uri> resolvePlayableUri(MediaItem item);

  /// Safely moves [item] into `<root>/.swipe_trash/` and returns the new URI.
  Future<String> moveToTrash(MediaItem item);

  /// Restores a trashed [item] from `<root>/.swipe_trash/` back to its original path.
  Future<String> restoreFromTrash(MediaItem item);

  /// Permanently deletes all files inside `<root>/.swipe_trash/` and returns count removed.
  Future<int> emptyTrash();

  /// Permanently deletes [item] from underlying storage.
  Future<bool> deletePermanently(MediaItem item);

  /// Releases any open sockets or handles held by this source.
  Future<void> dispose();
}
