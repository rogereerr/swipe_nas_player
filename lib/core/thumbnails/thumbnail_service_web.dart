import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../models/media_item.dart';
import '../player/video_engine.dart';

typedef ThumbnailUriResolver = Future<Uri?> Function(MediaItem item);
typedef ThumbnailSidecarResolver = Future<Uint8List?> Function(MediaItem item);

/// Web no-op [ThumbnailService] avoiding `dart:io` filesystem dependencies.
class ThumbnailService {
  ThumbnailService({
    required VideoEngine engine,
    this.maxCacheBytes = 500 * 1024 * 1024,
    this.interJobDelay = const Duration(milliseconds: 300),
    ThumbnailSidecarResolver? sidecarResolver,
  });

  final int maxCacheBytes;
  final Duration interJobDelay;

  final ValueNotifier<Widget?> workerSurface = ValueNotifier<Widget?>(null);

  Future<String?> getCachedPath(String itemId) async => null;

  Future<String?> requestThumbnail(
    MediaItem item,
    ThumbnailUriResolver uriResolver,
  ) async =>
      null;

  void cancelPending(String itemId) {}

  String? localPreviewPath(MediaItem item) => null;

  Future<int> backfillLocalPreviews(
    List<MediaItem> items,
    ThumbnailUriResolver uriResolver,
  ) async =>
      0;

  Future<int> getCacheSizeBytes() async => 0;

  Future<void> clearCache() async {}

  Future<void> dispose() async {
    workerSurface.dispose();
  }
}
