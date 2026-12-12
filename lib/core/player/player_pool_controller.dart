import 'dart:async';

import '../models/media_item.dart';
import 'video_engine.dart';

/// Resolves a playable [Uri] for a [MediaItem] when loading into the pool.
typedef PlayableUriResolver = Future<Uri> Function(MediaItem item);

/// Sliding-window video player pool strictly capping active decoder instances
/// to at most 3 (`[currentIndex - 1, currentIndex, currentIndex + 1]`).
///
/// Recycles the 3 [VideoPlayerHandle] instances via `stop()` + `open()` instead
/// of disposing `libmpv` handles on every swipe, preventing `NativeCallable`
/// teardown races and avoiding texture re-allocation overhead.
class PlayerPoolController {
  PlayerPoolController({
    required this.engine,
    required this.uriResolver,
  });

  final VideoEngine engine;
  final PlayableUriResolver uriResolver;

  final Map<int, VideoPlayerHandle> _slots = {};
  final List<VideoPlayerHandle> _recycled = [];
  final Set<int> _loadingIndices = {};
  List<MediaItem> _items = const [];
  int _activeIndex = -1;
  double _volume = 100;
  bool _disposed = false;

  /// Number of currently bound feed slots in the sliding window (always <= 3).
  int get activeCount => _slots.length;

  /// Currently focused feed index.
  int get activeIndex => _activeIndex;

  /// Current playback volume (0-100), kept across video switches.
  double get volume => _volume;

  /// Returns the handle for [index] if loaded in the sliding window.
  VideoPlayerHandle? handleAt(int index) => _slots[index];

  /// Updates the volume for the active player and remembers it for the next
  /// video. Neighboring preloaded players stay muted.
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 100.0).toDouble();
    final handle = _slots[_activeIndex];
    if (handle != null && !handle.isDisposed) {
      await handle.setVolume(_volume);
    }
  }

  /// Replaces the backing playlist and resets playback slots.
  Future<void> setPlaylist(List<MediaItem> items, {int initialIndex = 0}) async {
    await _recycleAllSlots();
    _items = List<MediaItem>.unmodifiable(items);
    if (_items.isEmpty) {
      _activeIndex = -1;
      return;
    }
    final clamped = initialIndex.clamp(0, _items.length - 1);
    await activateIndex(clamped);
  }

  /// Activates [index], recycles handles outside `[index - 1, index + 1]`,
  /// pauses neighbors, starts playing [index], and silently preloads `index + 1`.
  Future<void> activateIndex(int index) async {
    if (_disposed || _items.isEmpty) return;
    if (index < 0 || index >= _items.length) return;
    _activeIndex = index;

    final keepRangeStart = index - 1;
    final keepRangeEnd = index + 1;

    // 1. Recycle handles outside the 3-slot window without tearing down libmpv.
    final evictKeys = _slots.keys
        .where((k) => k < keepRangeStart || k > keepRangeEnd)
        .toList(growable: false);
    for (final key in evictKeys) {
      final handle = _slots.remove(key);
      if (handle != null && !handle.isDisposed) {
        await handle.pause();
        await handle.stop();
        _recycled.add(handle);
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
      await currentHandle.setVolume(_volume);
      await currentHandle.play();
    }

    // 4. Silently preload next item only for local files. Opening a remote
    //    WebDAV/SMB video (even paused) makes libmpv probe it and compete with
    //    the currently playing stream for bandwidth, which feels like slow
    //    loading / stutter on the phone.
    final nextIndex = index + 1;
    if (nextIndex < _items.length && !_slots.containsKey(nextIndex)) {
      if (_items[nextIndex].sourceType == MediaSourceType.local) {
        await _ensureLoaded(nextIndex, autoPlay: false);
      }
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
      final handle = _recycled.isNotEmpty
          ? _recycled.removeLast()
          : await engine.createPlayer();

      // Re-check window after async resolution in case user swiped rapidly.
      if (_disposed || (index - _activeIndex).abs() > 1) {
        if (!_disposed) {
          await handle.stop();
          _recycled.add(handle);
        } else {
          await handle.dispose();
        }
        return null;
      }

      // The active index may have moved on while the URI was resolving. A
      // neighbor still inside the +/-1 window must NOT auto-play, otherwise a
      // rapid swipe leaves two videos playing at once and competing for the
      // remote stream. Only the genuinely focused slot gets sound + playback.
      final shouldPlay = autoPlay && _activeIndex == index && !_disposed;
      _slots[index] = handle;
      await handle.setVolume(shouldPlay ? _volume : 0);
      await handle.open(uri, play: shouldPlay);
      if (!shouldPlay) {
        await handle.pause();
      }
      return handle;
    } finally {
      _loadingIndices.remove(index);
    }
  }

  Future<void> _recycleAllSlots() async {
    final handles = _slots.values.toList(growable: false);
    _slots.clear();
    _loadingIndices.clear();
    for (final handle in handles) {
      if (!handle.isDisposed) {
        await handle.pause();
        await handle.stop();
        _recycled.add(handle);
      }
    }
  }

  /// Disposes every player handle in the pool while keeping controller reusable.
  Future<void> disposeAllHandles() async {
    final all = <VideoPlayerHandle>[
      ..._slots.values,
      ..._recycled,
    ];
    _slots.clear();
    _recycled.clear();
    _loadingIndices.clear();
    for (final handle in all) {
      if (!handle.isDisposed) {
        await handle.dispose();
      }
    }
  }

  /// Permanently disposes this pool controller and all handles.
  Future<void> dispose() async {
    _disposed = true;
    await disposeAllHandles();
  }
}
