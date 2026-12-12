import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/media_item.dart';
import '../player/video_engine.dart';
import '../sources/media_source.dart';
import '../sources/native/local_media_bridge.dart';

/// Callback resolving a playable URI for thumbnail extraction.
typedef ThumbnailUriResolver = Future<Uri?> Function(MediaItem item);

/// Callback that returns pre-generated sidecar JPEG bytes for [item], or
/// `null` when unavailable. When provided it is tried before spinning up the
/// media_kit worker, turning remote thumbnails into a single small HTTP GET.
typedef ThumbnailSidecarResolver = Future<Uint8List?> Function(MediaItem item);

/// Hybrid single-worker LIFO lazy thumbnail extraction service with `.nomedia`
/// gallery isolation and a 500 MB LRU disk cache cap.
///
/// - Local Android videos fast-path through native hardware `ThumbnailUtils` /
///   `MediaMetadataRetriever` (~10–30 ms per frame).
/// - SMB/NAS or unsupported formats fall back to a single `media_kit` keyframe
///   capture worker with inter-job throttling so Wi-Fi streaming stays smooth.
class ThumbnailService {
  ThumbnailService({
    required this.engine,
    this.maxCacheBytes = 500 * 1024 * 1024,
    this.interJobDelay = const Duration(milliseconds: 250),
    this.sidecarResolver,
  });

  final VideoEngine engine;
  final int maxCacheBytes;
  final Duration interJobDelay;
  final ThumbnailSidecarResolver? sidecarResolver;

  final ListQueue<_ThumbJob> _queue = ListQueue<_ThumbJob>();
  final Map<String, _ThumbJob> _pendingById = {};
  Directory? _cacheDir;
  VideoPlayerHandle? _workerPlayer;
  bool _processing = false;
  bool _disposed = false;

  /// The offscreen render surface for the shared worker player. media_kit's
  /// `Player.screenshot()` only yields frames once a [Video] widget built from
  /// the matching [VideoController] is attached to the widget tree. The app
  /// mounts this widget at 1x1 px so screenshots succeed without being visible.
  final ValueNotifier<Widget?> workerSurface = ValueNotifier<Widget?>(null);

  Future<Directory> _ensureCacheDir() async {
    if (_cacheDir != null) return _cacheDir!;
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'thumbnails'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final nomedia = File(p.join(dir.path, '.nomedia'));
    if (!await nomedia.exists()) {
      await nomedia.create();
    }
    _cacheDir = dir;
    return dir;
  }

  String _cacheKey(String itemId) {
    return sha256.convert(utf8.encode(itemId)).toString();
  }

  /// Returns cached thumbnail file path immediately if present on disk.
  Future<String?> getCachedPath(String itemId) async {
    final dir = await _ensureCacheDir();
    final file = File(p.join(dir.path, '${_cacheKey(itemId)}.jpg'));
    if (await file.exists() && (await file.length()) > 0) {
      return file.path;
    }
    return null;
  }

  /// Enqueues [item] at the front of the LIFO queue (visible viewport items
  /// take priority) and resolves with the cached JPEG file path, or `null`.
  Future<String?> requestThumbnail(
    MediaItem item,
    ThumbnailUriResolver uriResolver,
  ) async {
    if (_disposed) return null;
    final cached = await getCachedPath(item.id);
    if (cached != null) return cached;

    final existing = _pendingById[item.id];
    if (existing != null) {
      return existing.completer.future;
    }

    final job = _ThumbJob(
      item: item,
      uriResolver: uriResolver,
      completer: Completer<String?>(),
    );
    _pendingById[item.id] = job;
    _queue.addFirst(job);
    unawaited(_drainQueue());
    return job.completer.future;
  }

  /// Cancels a queued (not yet started) thumbnail request when a card scrolls
  /// off-screen.
  void cancelPending(String itemId) {
    final job = _pendingById.remove(itemId);
    if (job != null) {
      _queue.remove(job);
      if (!job.completer.isCompleted) {
        job.completer.complete(null);
      }
    }
  }

  Future<void> _drainQueue() async {
    if (_processing || _disposed) return;
    _processing = true;
    try {
      final dir = await _ensureCacheDir();
      while (_queue.isNotEmpty && !_disposed) {
        final job = _queue.removeFirst();
        _pendingById.remove(job.item.id);
        try {
          final resultPath = await _extractSingle(job, dir);
          if (!job.completer.isCompleted) {
            job.completer.complete(resultPath);
          }
          if (resultPath != null) {
            await _enforceLruLimit(dir);
          }
        } catch (_) {
          if (!job.completer.isCompleted) {
            job.completer.complete(null);
          }
        }
        if (_queue.isNotEmpty && !_disposed) {
          final delay = job.item.sourceType == MediaSourceType.local
              ? const Duration(milliseconds: 30)
              : interJobDelay;
          await Future<void>.delayed(delay);
        }
      }
    } finally {
      _processing = false;
    }
  }

  Future<String?> _extractSingle(_ThumbJob job, Directory dir) async {
    final outPath = p.join(dir.path, '${_cacheKey(job.item.id)}.jpg');

    // Fast hardware path for local Android videos.
    if (Platform.isAndroid &&
        job.item.sourceType == MediaSourceType.local &&
        !job.item.uri.startsWith('mock://')) {
      final ok = await LocalMediaBridge.extractLocalThumbnail(
        videoPath: job.item.uri,
        outputPath: outPath,
      );
      if (ok) return outPath;
    }

    // Pre-generated sidecar (e.g. <video>.jpg next to a NAS file) is by far
    // the cheapest path: one small HTTP GET, no player open/seek/screenshot.
    // Any failure falls through to the media_kit worker below.
    final resolver = sidecarResolver;
    if (resolver != null && !_disposed) {
      try {
        final bytes = await resolver(job.item);
        if (bytes != null && bytes.isNotEmpty) {
          final outFile = File(outPath);
          await outFile.writeAsBytes(bytes, flush: true);
          return outFile.path;
        }
      } catch (_) {
        // Fall through to frame extraction.
      }
    }
    if (_disposed) return null;

    final uri = await job.uriResolver(job.item);
    if (uri == null || _disposed) return null;

    _workerPlayer ??= await engine.createPlayer();
    final player = _workerPlayer!;
    // Mount the worker's render surface once. Without an attached Video widget
    // media_kit.screenshot() returns null forever, which is why remote videos
    // never got previews while continuously downloading data in the background.
    if (workerSurface.value == null) {
      workerSurface.value = SizedBox(
        width: 1,
        height: 1,
        child: player.buildVideoWidget(),
      );
    }
    await player.setVolume(0);
    try {
      await player.open(uri, play: true);

      // Let libmpv initialize the video output and decode a first frame.
      // HTTP Range is random-access: seeking to 10% of the timeline only fetches
      // a small window near that byte offset (measured ~128 KB), NOT 10% of the
      // file. Cap at 3–15 s so we skip intro black frames without a huge body.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final duration = player.currentDuration;
      var target = const Duration(seconds: 8);
      if (duration > Duration.zero) {
        final tenPercent = duration.inMilliseconds ~/ 10;
        target = Duration(milliseconds: tenPercent.clamp(3000, 15000));
      }
      await player.seek(target);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await player.pause();

      final bytes = await player.screenshot();
      if (bytes == null || bytes.isEmpty) return null;

      final outFile = File(outPath);
      await outFile.writeAsBytes(bytes, flush: true);

      // Persist the full-resolution frame as a local preview sidecar so later
      // sessions (and other devices sharing the folder) skip frame extraction.
      final previewPath = job.previewPath;
      if (previewPath != null) {
        try {
          final pf = File(previewPath);
          await pf.parent.create(recursive: true);
          if (!await pf.exists() || (await pf.length()) == 0) {
            await pf.writeAsBytes(bytes, flush: true);
          }
        } catch (_) {
          // Sidecar write is best-effort; cache thumbnail already saved.
        }
      }
      return outFile.path;
    } finally {
      // Always stop the shared worker. If open/seek/screenshot throws, leaving
      // it playing (muted) keeps downloading the remote video in the background
      // long after the user left the page.
      await player.stop();
    }
  }

  /// Preview sidecar path for a local video: a dedicated folder next to the
  /// video, named after the full file name (e.g. `a.mp4.jpg`).
  String? localPreviewPath(MediaItem item) {
    if (item.sourceType != MediaSourceType.local) return null;
    if (item.uri.startsWith('content://')) return null;
    try {
      return p.join(
        p.dirname(item.uri),
        kLocalPreviewFolderName,
        '${p.basename(item.uri)}.jpg',
      );
    } catch (_) {
      return null;
    }
  }

  /// Enqueue full-resolution preview generation for local videos whose
  /// `swipe_nas_player预览` sidecar is still missing. Runs on the same single
  /// worker in the background; calling repeatedly only fills gaps. Returns
  /// the number of newly queued items. No-op on Android (hardware path) and
  /// for non-local sources (WebDAV manages its own NAS sidecars).
  Future<int> backfillLocalPreviews(
    List<MediaItem> items,
    ThumbnailUriResolver uriResolver,
  ) async {
    if (Platform.isAndroid) return 0;
    if (_disposed) return 0;
    var queued = 0;
    for (final item in items) {
      final previewPath = localPreviewPath(item);
      if (previewPath == null) continue;
      try {
        final existing = File(previewPath);
        if (await existing.exists() && (await existing.length()) > 0) continue;
      } catch (_) {
        continue;
      }
      if (_pendingById.containsKey(item.id)) continue;
      final job = _ThumbJob(
        item: item,
        uriResolver: uriResolver,
        completer: Completer<String?>(),
        previewPath: previewPath,
      );
      _pendingById[item.id] = job;
      _queue.addLast(job);
      queued++;
    }
    if (queued > 0) unawaited(_drainQueue());
    return queued;
  }

  Future<void> _enforceLruLimit(Directory dir) async {
    final files = <({File file, int size, DateTime modified})>[];
    var totalBytes = 0;

    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      if (p.basename(entity.path) == '.nomedia') continue;
      final stat = await entity.stat();
      totalBytes += stat.size;
      files.add((file: entity, size: stat.size, modified: stat.modified));
    }

    if (totalBytes <= maxCacheBytes) return;

    files.sort((a, b) => a.modified.compareTo(b.modified));
    for (final entry in files) {
      if (totalBytes <= maxCacheBytes) break;
      try {
        await entry.file.delete();
        totalBytes -= entry.size;
      } catch (_) {}
    }
  }

  /// Returns total bytes currently used by cached thumbnails.
  Future<int> getCacheSizeBytes() async {
    final dir = await _ensureCacheDir();
    var total = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && p.basename(entity.path) != '.nomedia') {
        total += (await entity.stat()).size;
      }
    }
    return total;
  }

  /// Clears all cached thumbnails while keeping `.nomedia` intact.
  Future<void> clearCache() async {
    final dir = await _ensureCacheDir();
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && p.basename(entity.path) != '.nomedia') {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    while (_queue.isNotEmpty) {
      final job = _queue.removeFirst();
      if (!job.completer.isCompleted) {
        job.completer.complete(null);
      }
    }
    _pendingById.clear();
    await _workerPlayer?.dispose();
    _workerPlayer = null;
    workerSurface.value = null;
    workerSurface.dispose();
  }
}

class _ThumbJob {
  _ThumbJob({
    required this.item,
    required this.uriResolver,
    required this.completer,
    this.previewPath,
  });

  final MediaItem item;
  final ThumbnailUriResolver uriResolver;
  final Completer<String?> completer;

  /// When set, the extracted frame is also written here (local preview
  /// sidecar) in addition to the hashed cache file.
  final String? previewPath;
}
