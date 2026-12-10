import 'dart:async';

import '../models/media_item.dart';
import 'video_engine.dart';

/// Resolves a playable [Uri] for a [MediaItem] when loading into the pool.
typedef PlayableUriResolver = Future<Uri> Function(MediaItem item);

/// Sliding-window video player pool strictly capping active decoder instances
/// to at most 3 (`[currentIndex - 1, currentIndex, currentIndex + 1]`).
///
/// Prevents OOM crashes and black frames during rapid vertical swiping by:
/// 1. Immediately disposing any handle outside `[index - 1, index + 1]`.
/// 2. Pausing `index - 1` and `index + 1`.
/// 3. Playing `index` at full volume.
/// 4. Silently preloading `index + 1` muted and paused at frame 0.
class PlayerPoolController {
  PlayerPoolController({
    required this.engine,
    required this.uriResolver,
  });

  final VideoEngine engine;
  final PlayableUriResolver uriResolver;

  final Map<int, VideoPlayerHandle> _slots = {};
  final Set<int> _loadingIndices = {};
  List<MediaItem> _items = const [];
  int _activeIndex = -1;
  bool _disposed = false;

  /// Number of currently active (non-disposed) player instances in the pool.
  int get activeCount => _slots.length;

  /// Currently focused feed index.
  int get activeIndex => _activeIndex;

  /// Returns the handle for [index] if loaded in the sliding window.
  VideoPlayerHandle? handleAt(int index) => _slots[index];

  /// Replaces the backing playlist and resets all active handles.
  Future<void> setPlaylist(List<MediaItem> items, {int initialIndex = 0}) async {
    await disposeAllHandles();
    _items = List<MediaItem>.unmodifiable(items);
    if (_items.isEmpty) {
      _activeIndex = -1;
      return;
    }
    final clamped = initialIndex.clamp(0, _items.length - 1);
    await activateIndex(clamped);
  }

  /// Activates [index], evicts handles outside `[index - 1, index + 1]`,
  /// pauses neighbors, starts playing [index], and silently preloads `index + 1`.
  Future<void> activateIndex(int index) async {
    if (_disposed || _items.isEmpty) return;
    if (index < 0 || index >= _items.length) return;
    _activeIndex = index;

    final keepRangeStart = index - 1;
    final keepRangeEnd = index + 1;

    // 1. Evict and dispose handles outside the 3-slot window.
    final evictKeys = _slots.keys
        .where((k) => k < keepRangeStart || k > keepRangeEnd)
        .toList(growable: false);
    for (final key in evictKeys) {
      final handle = _slots.remove(key);
      if (handle != null) {
        await handle.dispose();
      }
    }

    // 2. Pause neighbors inside the window.
    for (final entry in _slots.entries) {
      if (entry.key != index) {
        await entry.value.pause();
        await entry.value.setVolume(0);
      }
    }

    // 3. Ensure active index is loaded and playing.
    final currentHandle = await _ensureLoaded(index, autoPlay: true);
    if (currentHandle != null && _activeIndex == index && !_disposed) {
      await currentHandle.setVolume(100);
      await currentHandle.play();
    }

    // 4. Silently preload next item (index + 1) paused & muted.
    final nextIndex = index + 1;
    if (nextIndex < _items.length && !_slots.containsKey(nextIndex)) {
      await _ensureLoaded(nextIndex, autoPlay: false);
    }
  }

  /// Pauses the currently active player (e.g. when app goes to background).
  Future<void> pauseActive() async {
    final handle = _slots[_activeIndex];
    if (handle != null) {
      await handle.pause();
    }
  }

  Future<VideoPlayerHandle?> _ensureLoaded(
    int index, {
    required bool autoPlay,
  }) async {
    if (_disposed || index < 0 || index >= _items.length) return null;
    if (_slots.containsKey(index)) return _slots[index];
    if (_loadingIndices.contains(index)) return null;

    _loadingIndices.add(index);
    try {
      final item = _items[index];
      final uri = await uriResolver(item);
      final handle = await engine.createPlayer();

      // Re-check window after async creation in case user swiped rapidly.
      if (_disposed || (index - _activeIndex).abs() > 1) {
        await handle.dispose();
        return null;
      }

      _slots[index] = handle;
      await handle.setVolume(autoPlay ? 100 : 0);
      await handle.open(uri, play: autoPlay);
      if (!autoPlay) {
        await handle.pause();
      }
      return handle;
    } finally {
      _loadingIndices.remove(index);
    }
  }

  /// Disposes every player handle in the pool while keeping controller reusable.
  Future<void> disposeAllHandles() async {
    final handles = _slots.values.toList(growable: false);
    _slots.clear();
    _loadingIndices.clear();
    for (final handle in handles) {
      await handle.dispose();
    }
  }

  /// Permanently disposes this pool controller and all handles.
  Future<void> dispose() async {
    _disposed = true;
    await disposeAllHandles();
  }
}
