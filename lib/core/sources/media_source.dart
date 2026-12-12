import 'dart:convert';
import 'dart:typed_data';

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

/// Sub-folder (inside each local video's own directory) holding pre-generated
/// preview JPEGs for desktop local sources, e.g.
/// `L:/Videos/series/swipe_nas_player预览/<video file name>.jpg`.
/// A dedicated folder keeps previews out of the video listing.
const String kLocalPreviewFolderName = 'swipe_nas_player预览';

/// Reserved source ID & root marker for default device-wide local media scan.
const String kDefaultDeviceMediaSourceId = 'local_device_media_default';
const String kDefaultDeviceMediaRoot = 'mediastore://all';

/// Deterministic SHA-256 media ID derived from [sourceId] and [relativePath].
String computeMediaId(String sourceId, String relativePath) {
  final normalized = relativePath.replaceAll('\\', '/');
  return sha256.convert(utf8.encode('$sourceId::$normalized')).toString();
}

/// Thrown when a trash / restore request was declined (e.g. the user dismissed
/// the Android system confirmation dialog), so callers can show feedback
/// instead of failing silently.
class MediaTrashCancelledException implements Exception {
  const MediaTrashCancelledException();

  @override
  String toString() => 'MediaTrashCancelledException';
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

  /// Returns bytes of a pre-generated sidecar thumbnail stored next to the
  /// video (e.g. `<video>.jpg` on a NAS), or `null` if the backend has no such
  /// concept. WebDAV implements it with a single authenticated HTTP GET;
  /// all other sources return `null` and keep the frame-extraction path.
  Future<Uint8List?> fetchSidecarBytes(MediaItem item);

  /// Returns true when at least one pre-generated preview exists for [items].
  /// Backends without pre-generated previews keep the default `false`.
  Future<bool> previewsAvailable(List<MediaItem> items) async => false;

  /// Asks the backend to start generating missing previews (e.g. notify the
  /// NAS trigger service). Returns true when the request was accepted.
  Future<bool> requestPreviewGeneration() async => false;

  /// Safely moves [item] into `<root>/.swipe_trash/` and returns the new URI.
  Future<String> moveToTrash(MediaItem item);

  /// Restores a trashed [item] from `<root>/.swipe_trash/` back to its original path.
  Future<String> restoreFromTrash(MediaItem item);

  /// Permanently deletes all files inside `<root>/.swipe_trash/` and returns count removed.
  Future<int> emptyTrash();

  /// Permanently deletes [item] from underlying storage.
  Future<bool> deletePermanently(MediaItem item);

  /// Moves many [items] into the trash with as few user prompts as possible.
  ///
  /// Returns the new URIs keyed by item id for items that were trashed. Throws
  /// [MediaTrashCancelledException] if the user declined a system prompt.
  Future<Map<String, String>> moveManyToTrash(List<MediaItem> items);

  /// Restores many trashed [items]; mirrors [moveManyToTrash] semantics.
  Future<Map<String, String>> restoreManyFromTrash(List<MediaItem> items);

  /// Permanently deletes many [items] in one go; returns the ids removed.
  Future<Set<String>> deleteManyPermanently(List<MediaItem> items);

  /// Releases any open sockets or handles held by this source.
  Future<void> dispose();
}

/// Default per-item loops for the batch trash API. Mix into sources that have
/// no cheaper bulk path (SMB, WebDAV, web mock); a source with a real bulk
/// primitive (e.g. Android's system recycle bin) overrides these instead.
mixin SequentialBatchTrash {
  Future<String> moveToTrash(MediaItem item);
  Future<String> restoreFromTrash(MediaItem item);
  Future<bool> deletePermanently(MediaItem item);

  Future<Map<String, String>> moveManyToTrash(List<MediaItem> items) async {
    final moved = <String, String>{};
    for (final item in items) {
      moved[item.id] = await moveToTrash(item);
    }
    return moved;
  }

  Future<Map<String, String>> restoreManyFromTrash(
    List<MediaItem> items,
  ) async {
    final restored = <String, String>{};
    for (final item in items) {
      restored[item.id] = await restoreFromTrash(item);
    }
    return restored;
  }

  Future<Set<String>> deleteManyPermanently(List<MediaItem> items) async {
    final removed = <String>{};
    for (final item in items) {
      if (await deletePermanently(item)) removed.add(item.id);
    }
    return removed;
  }
}
