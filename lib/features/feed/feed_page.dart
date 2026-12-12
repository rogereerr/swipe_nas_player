import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/models/media_item.dart';
import '../../core/player/player_pool_controller.dart';
import '../../core/player/video_engine.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/media_source.dart';
import '../../core/sources/system_cast_bridge.dart';
import '../../core/ui/quick_snackbar.dart';
import 'feed_controller.dart';
import 'playback_view_tracker.dart';
import 'widgets/playback_options_sheet.dart';
import 'widgets/swipe_gesture_overlay.dart';
import 'widgets/tag_editor_sheet.dart';

export '../../core/ui/quick_snackbar.dart' show kQuickUndoDuration;

/// Fullscreen TikTok-style vertical swipe feed backed by [PlayerPoolController]
/// (strictly <= 3 active player instances) and [SwipeGestureOverlay].
class FeedPage extends ConsumerStatefulWidget {
  const FeedPage({super.key});

  @override
  ConsumerState<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends ConsumerState<FeedPage> {
  late final PageController _pageController;
  late final PlayerPoolController _pool;
  // Stable tear-off so the pause hook can be unregistered by identity on dispose.
  Future<void> Function()? _pauseHook;
  // Riverpod forbids ref.read() inside dispose(); cache the notifier method.
  void Function(Future<void> Function()?)? _unregisterPauseHook;
  String? _lastPlaylistSignature;

  PlaybackViewTracker _viewTracker = PlaybackViewTracker();
  String? _trackedItemId;
  Timer? _viewTickTimer;
  StreamSubscription<bool>? _completedSub;

  double _playbackRate = 1.0;
  double _volume = 100;
  bool _clearScreenMode = false;
  bool _isLandscape = false;

  // Desktop mouse-wheel paging: a wheel notch is far shorter than one full
  // viewport, so PageView's default snap physics needs ~7 notches per video.
  // Accumulate wheel deltas and drive one page change per gesture instead.
  DateTime _lastDesktopWheelAt = DateTime.fromMillisecondsSinceEpoch(0);
  double _desktopWheelAccum = 0;

  bool get _isDesktopFeed =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  @override
  void initState() {
    super.initState();
    final initialIndex = ref.read(feedControllerProvider).currentIndex;
    _pageController = PageController(initialPage: initialIndex);
    _pool = PlayerPoolController(
      engine: ref.read(videoEngineProvider),
      uriResolver: _resolvePlayableUri,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(immersiveFeedProvider.notifier).setImmersive(false);
      final pauseHookNotifier = ref.read(activePauseHookProvider.notifier);
      _pauseHook = _pool.pauseActive;
      _unregisterPauseHook = pauseHookNotifier.unregister;
      pauseHookNotifier.register(_pauseHook);
      final state = ref.read(feedControllerProvider);
      if (state.items.isEmpty) {
        ref
            .read(feedControllerProvider.notifier)
            .reloadFromRepository(autoInitDefault: true);
      } else {
        _syncPoolIfNeeded(state);
      }
    });
  }

  @override
  void dispose() {
    _viewTickTimer?.cancel();
    unawaited(_completedSub?.cancel());
    if (_pauseHook != null && _unregisterPauseHook != null) {
      _unregisterPauseHook!(_pauseHook);
    }
    if (_isLandscape || _clearScreenMode) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    _pageController.dispose();
    unawaited(_pool.dispose());
    super.dispose();
  }

  void _syncImmersiveProvider() {
    ref
        .read(immersiveFeedProvider.notifier)
        .setImmersive(_clearScreenMode || _isLandscape);
  }

  void _setClearScreen(bool enabled) {
    setState(() => _clearScreenMode = enabled);
    _syncImmersiveProvider();
  }

  void _setLandscape(bool landscape) {
    setState(() => _isLandscape = landscape);
    _syncImmersiveProvider();
    if (landscape) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    } else {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]),
      );
    }
  }

  Future<Uri> _resolvePlayableUri(MediaItem item) async {
    final sources = await ref.read(mediaStatsRepositoryProvider).getSources();
    final config = sources.where((s) => s.id == item.sourceId).firstOrNull;
    if (config == null) {
      return Uri.tryParse(item.uri) ?? Uri.file(item.uri);
    }
    final source =
        await ref.read(mediaSourceRegistryProvider).getOrCreate(config);
    return source.resolvePlayableUri(item);
  }

  void _syncPoolIfNeeded(FeedState feedState) {
    final sig = feedState.items.map((e) => e.id).join(',');
    if (sig == _lastPlaylistSignature) return;
    _lastPlaylistSignature = sig;
    unawaited(
      _pool
          .setPlaylist(feedState.items, initialIndex: feedState.currentIndex)
          .then((_) {
        if (!mounted) return;
        final activeState = ref.read(feedControllerProvider);
        final activeHandle = _pool.handleAt(activeState.currentIndex);
        if ((_playbackRate - 1.0).abs() > 0.01) {
          unawaited(activeHandle?.setRate(_playbackRate));
        }
        _bindViewTracker(activeState.currentItem, activeHandle, reset: false);
        setState(() {});
      }),
    );
    if (_pageController.hasClients && feedState.items.isNotEmpty) {
      _pageController.jumpToPage(
        feedState.currentIndex.clamp(0, feedState.items.length - 1),
      );
    }
    _bindViewTracker(
      feedState.currentItem,
      _pool.handleAt(feedState.currentIndex),
      reset: true,
    );
  }

  void _bindViewTracker(
    MediaItem? item,
    VideoPlayerHandle? handle, {
    required bool reset,
  }) {
    const tickInterval = Duration(milliseconds: 250);
    if (reset || item?.id != _trackedItemId) {
      _viewTracker = PlaybackViewTracker();
      _trackedItemId = item?.id;
    }

    _viewTickTimer?.cancel();
    unawaited(_completedSub?.cancel());
    _completedSub = null;

    if (item == null) return;

    if (handle != null) {
      _completedSub = handle.completedStream.listen((completed) {
        if (!completed) return;
        _viewTracker.onLoopRestarted();
        // media_kit does not loop a single Media by default: playback simply
        // stops at the end. In single-loop mode, restart from 0 ourselves.
        if (ref.read(feedControllerProvider).playbackMode ==
            FeedPlaybackMode.singleLoop) {
          unawaited(() async {
            try {
              await handle.seek(Duration.zero);
              await handle.play();
            } catch (_) {}
          }());
          return;
        }
        _maybeAutoAdvance();
      });
    }

    _viewTickTimer = Timer.periodic(tickInterval, (_) {
      if (!mounted) return;
      final state = ref.read(feedControllerProvider);
      final active = state.currentItem;
      if (active == null || active.id != item.id) return;
      final activeHandle = _pool.handleAt(state.currentIndex);
      if (activeHandle == null) return;

      final pos = activeHandle.currentPosition;
      final dur = activeHandle.currentDuration > Duration.zero
          ? activeHandle.currentDuration
          : Duration(milliseconds: item.durationMs);

      final countedNow = _viewTracker.onTick(
        isPlaying: activeHandle.isPlaying,
        elapsedDelta: tickInterval,
        position: pos,
        totalDuration: dur,
      );
      if (countedNow) {
        final durMs = dur.inMilliseconds;
        final rate = durMs > 0
            ? (pos.inMilliseconds / durMs).clamp(0.0, 1.0)
            : 0.3;
        unawaited(
          ref.read(feedControllerProvider.notifier).recordPlayback(
                itemId: item.id,
                positionMs: pos.inMilliseconds,
                completionRate: rate,
              ),
        );
      }
    });
  }

  /// Auto-play: once the current video finishes, slide to the next one (wrapping
  /// to the first after the last). Skipped for single-loop mode, which is meant
  /// to repeat the same video.
  void _maybeAutoAdvance() {
    if (!mounted) return;
    if (!ref.read(appPreferencesProvider).autoPlayNext) return;
    final state = ref.read(feedControllerProvider);
    if (state.playbackMode == FeedPlaybackMode.singleLoop) return;
    if (state.items.length < 2 || !_pageController.hasClients) return;
    final next = state.currentIndex + 1;
    if (next >= state.items.length) {
      // jumpToPage fires onPageChanged(0) -> _onPageChanged(0) itself. Calling
      // it again here double-activates index 0 (two open/play/setVolume rounds).
      _pageController.jumpToPage(0);
    } else {
      unawaited(
        _pageController.nextPage(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _onVolumeChanged(double volume) {
    setState(() => _volume = volume);
    unawaited(_pool.setVolume(volume));
  }

  Future<void> _onPageChanged(int index) async {
    final feedNotifier = ref.read(feedControllerProvider.notifier);
    feedNotifier.setCurrentIndex(index);
    await _pool.activateIndex(index);
    if (!mounted) return;
    final activeHandle = _pool.handleAt(index);
    if ((_playbackRate - 1.0).abs() > 0.01) {
      unawaited(activeHandle?.setRate(_playbackRate));
    }
    _bindViewTracker(
      ref.read(feedControllerProvider).currentItem,
      activeHandle,
      reset: true,
    );
    setState(() {});
  }

  Future<void> _openPlaybackOptionsSheet(
    MediaItem item,
    VideoPlayerHandle? handle,
    FeedPlaybackMode currentMode,
  ) async {
    final audioOnly = ref.read(audioOnlyModeProvider);
    await showPlaybackOptionsSheet(
      context: context,
      currentRate: _playbackRate,
      onSelectRate: (rate) {
        setState(() => _playbackRate = rate);
        unawaited(handle?.setRate(rate));
      },
      currentMode: currentMode,
      onSelectMode: (mode) {
        ref.read(feedControllerProvider.notifier).setPlaybackMode(mode);
      },
      isAudioOnly: audioOnly,
      onToggleAudioOnly: (enabled) {
        ref.read(audioOnlyModeProvider.notifier).setAudioOnly(enabled);
      },
      isClearScreen: _clearScreenMode,
      onToggleClearScreen: _setClearScreen,
      isAutoPlayNext: ref.read(appPreferencesProvider).autoPlayNext,
      onToggleAutoPlayNext: (enabled) => ref
          .read(appPreferencesProvider.notifier)
          .setAutoPlayNext(enabled),
      onCastTap: () async {
        final opened = await openSystemCastSettings();
        if (!mounted || opened) return;
        _showFeedback(
          '请在系统设置中打开“无线投屏 / 屏幕镜像”进行投屏',
          duration: kDefaultFeedbackDuration,
        );
      },
      onDeleteTap: () => _handleDeleteItem(item),
      isDisliked: item.isDisliked,
      onToggleDislikeTap: () => _handleToggleDisliked(item),
      currentTags: item.tags,
      onEditTagsTap: () => _handleEditTags(item),
    );
  }

  Future<void> _handleToggleDisliked(MediaItem item) async {
    final nextDisliked = !item.isDisliked;
    await ref
        .read(feedControllerProvider.notifier)
        .setDisliked(item, isDisliked: nextDisliked);
    if (!mounted || !nextDisliked) return;
    final l10n = AppLocalizations.of(context);
    _showFeedback(
      l10n.markedNotInterestedSnack,
      action: SnackBarAction(
        label: l10n.undoAction,
        onPressed: () {
          unawaited(
            ref
                .read(feedControllerProvider.notifier)
                .setDisliked(item, isDisliked: false),
          );
        },
      ),
    );
  }

  Future<void> _handleEditTags(MediaItem item) async {
    final allTags =
        await ref.read(mediaStatsRepositoryProvider).getAllTags();
    if (!mounted) return;
    final updated = await showTagEditorSheet(
      context: context,
      initialTags: item.tags,
      allKnownTags: allTags,
      videoTitle: item.title,
    );
    if (updated == null || !mounted) return;
    await ref
        .read(feedControllerProvider.notifier)
        .updateItemTags(item.id, updated);
  }

  void _showFeedback(
    String message, {
    SnackBarAction? action,
    Duration duration = kQuickUndoDuration,
  }) {
    if (!mounted) return;
    showQuickFeedbackSnackBar(
      ScaffoldMessenger.of(context),
      message: message,
      action: action,
      duration: duration,
    );
  }

  Future<void> _handleDeleteItem(MediaItem item) async {
    final prefs = ref.read(appPreferencesProvider);
    final repo = ref.read(mediaStatsRepositoryProvider);
    final registry = ref.read(mediaSourceRegistryProvider);
    final feed = ref.read(feedControllerProvider.notifier);
    final sources = await repo.getSources();
    final config = sources.where((s) => s.id == item.sourceId).firstOrNull;

    if (prefs.deleteBehavior == DeleteBehavior.permanentWithConfirm) {
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认彻底物理删除？'),
          content: Text('将永久删除“${item.title}”，SMB 远程删除不会进入回收站，操作不可恢复。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('彻底删除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      try {
        if (config != null) {
          final source = await registry.getOrCreate(config);
          final removed = await source.deletePermanently(item);
          if (!removed) {
            _showFeedback('删除失败：文件不存在或没有权限');
            return;
          }
        }
        await repo.removeItem(item.id);
        feed.removeFromFeed(item.id);
        _showFeedback('已彻底删除：${item.title}');
      } catch (e) {
        _showFeedback('删除失败：$e');
      }
      return;
    }

    // Default safe mode: move into the recycle bin, never silently.
    var trashedUri = item.uri;
    try {
      if (config != null) {
        final source = await registry.getOrCreate(config);
        trashedUri = await source.moveToTrash(item);
      }
    } on MediaTrashCancelledException {
      _showFeedback('已取消清理，视频未被移动');
      return;
    } catch (e) {
      _showFeedback('清理失败：$e');
      return;
    }
    await repo.setTrashed(
      itemId: item.id,
      isTrashed: true,
      trashedUri: trashedUri,
    );
    feed.removeFromFeed(item.id);

    _showFeedback(
      '已移入待清理箱：${item.title}',
      action: SnackBarAction(
        label: '撤销',
        onPressed: () async {
          try {
            var restoredUri = item.uri;
            if (config != null) {
              final source = await registry.getOrCreate(config);
              restoredUri = await source.restoreFromTrash(
                item.copyWith(uri: trashedUri, isTrashed: true),
              );
            }
            await repo.setTrashed(
              itemId: item.id,
              isTrashed: false,
              trashedUri: restoredUri,
            );
            await feed.reloadFromRepository(focusItemId: item.id);
          } on MediaTrashCancelledException {
            // User dismissed the system dialog; keep it in the trash bin.
          } catch (e) {
            _showFeedback('撤销失败：$e');
          }
        },
      ),
    );
  }

  void _handleDesktopWheel(PointerScrollEvent signal) {
    final dy = signal.scrollDelta.dy;
    if (dy == 0) return;
    final now = DateTime.now();
    if (now.difference(_lastDesktopWheelAt) >
        const Duration(milliseconds: 350)) {
      _desktopWheelAccum = 0;
    }
    _desktopWheelAccum += dy;
    if (_desktopWheelAccum.abs() < 24) return;
    final state = ref.read(feedControllerProvider);
    if (state.items.isEmpty || !_pageController.hasClients) return;
    final forward = _desktopWheelAccum > 0;
    final target = state.currentIndex + (forward ? 1 : -1);
    if (target < 0 || target >= state.items.length) return;
    _lastDesktopWheelAt = now;
    _desktopWheelAccum = 0;
    unawaited(
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final feedState = ref.watch(feedControllerProvider);
    final isAudioOnly = ref.watch(audioOnlyModeProvider);
    final l10n = AppLocalizations.of(context);
    _syncPoolIfNeeded(feedState);

    if (feedState.isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (feedState.items.isEmpty) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.swipe_vertical, size: 64),
                const SizedBox(height: 16),
                Text(
                  l10n.emptyFeedTitle,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.emptyFeedSubtitle,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: () async {
                        final notifier =
                            ref.read(feedControllerProvider.notifier);
                        await notifier.scanDefaultLocalMedia(force: true);
                        await notifier.reloadFromRepository();
                      },
                      icon: const Icon(Icons.perm_media_outlined),
                      label: Text(l10n.scanLocalNow),
                    ),
                    OutlinedButton.icon(
                      onPressed: () =>
                          ref.read(navigationTabProvider.notifier).selectTab(1),
                      icon: const Icon(Icons.folder_open),
                      label: Text(l10n.goToLibrary),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !_isLandscape && !_clearScreenMode,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isLandscape) {
          _setLandscape(false);
        } else if (_clearScreenMode) {
          _setClearScreen(false);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Listener(
          onPointerSignal: _isDesktopFeed
              ? (event) {
                  if (event is PointerScrollEvent) {
                    _handleDesktopWheel(event);
                  }
                }
              : null,
          child: PageView.builder(
            controller: _pageController,
            scrollDirection: Axis.vertical,
            physics: _isDesktopFeed
                ? const NeverScrollableScrollPhysics()
                : null,
            itemCount: feedState.items.length,
            onPageChanged: _onPageChanged,
            itemBuilder: (context, index) {
              final item = feedState.items[index];
              final handle = _pool.handleAt(index);
              return _FeedItemSlide(
                item: item,
                handle: handle,
                playbackRate: _playbackRate,
                volume: _volume,
                onVolumeChanged: _onVolumeChanged,
                isAudioOnly: isAudioOnly,
                isClearScreen: _clearScreenMode,
                isLandscape: _isLandscape,
                onToggleFavorite: () => ref
                    .read(feedControllerProvider.notifier)
                    .toggleFavorite(item),
                onOpenLongPressMenu: () => _openPlaybackOptionsSheet(
                  item,
                  handle,
                  feedState.playbackMode,
                ),
                onExitClearScreen: () => _setClearScreen(false),
                onExitAudioOnly: () =>
                    ref.read(audioOnlyModeProvider.notifier).setAudioOnly(false),
                onToggleLandscape: () => _setLandscape(!_isLandscape),
                onBackToFolder: () {
                  final relativePath = item.relativePath;
                  final parts = relativePath.split('/')
                      .where((s) => s.isNotEmpty)
                      .toList(growable: false);
                  // Folder containing the video = all segments but the file name.
                  final folder = parts.length > 1
                      ? parts.sublist(0, parts.length - 1).join('/')
                      : '';
                  unawaited(ref.read(activePauseHookProvider)?.call());
                  ref.read(immersiveFeedProvider.notifier).setImmersive(false);
                  ref
                      .read(libraryFolderJumpProvider.notifier)
                      .request(folder);
                  ref.read(navigationTabProvider.notifier).selectTab(1);
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FeedItemSlide extends StatefulWidget {
  const _FeedItemSlide({
    required this.item,
    required this.handle,
    required this.playbackRate,
    required this.volume,
    required this.onVolumeChanged,
    required this.isAudioOnly,
    required this.isClearScreen,
    required this.isLandscape,
    required this.onToggleFavorite,
    required this.onOpenLongPressMenu,
    required this.onExitClearScreen,
    required this.onExitAudioOnly,
    required this.onToggleLandscape,
    required this.onBackToFolder,
  });

  final MediaItem item;
  final VideoPlayerHandle? handle;
  final double playbackRate;
  final double volume;
  final ValueChanged<double> onVolumeChanged;
  final bool isAudioOnly;
  final bool isClearScreen;
  final bool isLandscape;
  final VoidCallback onToggleFavorite;
  final VoidCallback onOpenLongPressMenu;
  final VoidCallback onExitClearScreen;
  final VoidCallback onExitAudioOnly;
  final VoidCallback onToggleLandscape;
  final VoidCallback onBackToFolder;

  @override
  State<_FeedItemSlide> createState() => _FeedItemSlideState();
}

class _FeedItemSlideState extends State<_FeedItemSlide> {
  bool _playing = true;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  int _videoWidth = 0;
  int _videoHeight = 0;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playSub;
  StreamSubscription<({int width, int height})>? _sizeSub;

  @override
  void initState() {
    super.initState();
    _attachHandleStreams();
  }

  @override
  void didUpdateWidget(covariant _FeedItemSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.handle != widget.handle) {
      _detachHandleStreams();
      _attachHandleStreams();
    }
  }

  @override
  void dispose() {
    _detachHandleStreams();
    super.dispose();
  }

  void _attachHandleStreams() {
    final handle = widget.handle;
    if (handle == null) {
      _videoWidth = 0;
      _videoHeight = 0;
      return;
    }
    _playing = handle.isPlaying;
    _position = handle.currentPosition;
    _duration = handle.currentDuration;
    _videoWidth = handle.videoWidth;
    _videoHeight = handle.videoHeight;

    _posSub = handle.positionStream.listen((pos) {
      if (mounted) setState(() => _position = pos);
    });
    _durSub = handle.durationStream.listen((dur) {
      if (mounted) setState(() => _duration = dur);
    });
    _playSub = handle.playingStream.listen((playing) {
      if (mounted) setState(() => _playing = playing);
    });
    _sizeSub = handle.videoSizeStream.listen((size) {
      if (!mounted) return;
      if (size.width != _videoWidth || size.height != _videoHeight) {
        setState(() {
          _videoWidth = size.width;
          _videoHeight = size.height;
        });
      }
    });
  }

  void _detachHandleStreams() {
    unawaited(_posSub?.cancel());
    unawaited(_durSub?.cancel());
    unawaited(_playSub?.cancel());
    unawaited(_sizeSub?.cancel());
    _posSub = null;
    _durSub = null;
    _playSub = null;
    _sizeSub = null;
  }

  String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _formatClock(Duration d) {
    final total = d.inSeconds.clamp(0, 359999);
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _decodeForDisplay(String value) {
    if (!value.contains('%')) return value;
    try {
      return Uri.decodeFull(value);
    } on FormatException {
      return value;
    }
  }

  String _folderLabel(String relativePath) {
    final parts = relativePath
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (parts.length < 2) return '';
    return _decodeForDisplay(parts[parts.length - 2]);
  }

  @override
  Widget build(BuildContext context) {
    final handle = widget.handle;
    final currentPos = handle?.currentPosition ?? _position;
    final totalDur = _duration > Duration.zero
        ? _duration
        : (handle?.currentDuration ??
            (widget.item.durationMs > 0
                ? Duration(milliseconds: widget.item.durationMs)
                : Duration.zero));
    final isPlaying = handle?.isPlaying ?? _playing;
    final isLandscapeVideo =
        _videoWidth > 0 && _videoHeight > 0 && _videoWidth > _videoHeight;

    final mediaContent = widget.isAudioOnly
        ? _AudioOnlyStage(
            title: _decodeForDisplay(widget.item.title),
            isPlaying: isPlaying,
            position: currentPos,
            duration: totalDur,
            formatClock: _formatClock,
            onExitAudioOnly: widget.onExitAudioOnly,
          )
        : (handle != null
            ? handle.buildVideoWidget(fit: BoxFit.contain)
            : Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.movie_outlined,
                      size: 56,
                      color: Colors.white54,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _decodeForDisplay(widget.item.title),
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ));

    return Stack(
      fit: StackFit.expand,
      children: [
        SwipeGestureOverlay(
          isPlaying: isPlaying,
          currentPosition: currentPos,
          totalDuration: totalDur,
          onTogglePlayPause: () {
            if (handle != null) {
              if (handle.isPlaying) {
                unawaited(handle.pause());
              } else {
                unawaited(handle.play());
              }
            }
            setState(() => _playing = !isPlaying);
          },
          onDoubleTapFavorite: widget.onToggleFavorite,
          onSeek: (target) {
            unawaited(handle?.seek(target));
            setState(() => _position = target);
          },
          onLongPressMenu: widget.onOpenLongPressMenu,
          child: mediaContent,
        ),
        // Back to the current folder in the library (top-left, out of the way).
        if (!widget.isClearScreen)
          Positioned(
            left: 12,
            top: 12,
            child: Opacity(
              opacity: 0.82,
              child: IconButton(
                key: const Key('feed_back_to_folder'),
                tooltip: '回到文件夹',
                icon: const Icon(
                  Icons.folder_open_rounded,
                  color: Colors.white,
                  size: 24,
                  shadows: [Shadow(blurRadius: 8, color: Colors.black87)],
                ),
                onPressed: widget.onBackToFolder,
              ),
            ),
          ),
        if (!widget.isClearScreen) ...[
          // Clean heart icon only (no circular background wrapper)
          Positioned(
            right: 16,
            bottom: 112,
            child: GestureDetector(
              key: const Key('feed_favorite_button'),
              onTap: widget.onToggleFavorite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.item.isFavorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: widget.item.isFavorite
                        ? Colors.pinkAccent
                        : Colors.white,
                    size: 36,
                    shadows: const [
                      Shadow(blurRadius: 10, color: Colors.black87),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    widget.item.isFavorite
                        ? AppLocalizations.of(context).favorited
                        : AppLocalizations.of(context).favorite,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      shadows: [Shadow(blurRadius: 6, color: Colors.black)],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Volume control (collapsed icon; tap to expand the slider)
          Positioned(
            right: 16,
            bottom: widget.isLandscape ? 148 : 164,
            child: _VolumeControl(
              volume: widget.volume,
              onChanged: widget.onVolumeChanged,
            ),
          ),
          // Bottom-left metadata overlay
          Positioned(
            left: 16,
            right: 80,
            bottom: 34,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Builder(
                  builder: (context) {
                    final folder = _folderLabel(widget.item.relativePath);
                    final title = _decodeForDisplay(widget.item.title);
                    final label =
                        folder.isEmpty ? title : '[$folder] $title';
                    return Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        shadows: [Shadow(blurRadius: 6, color: Colors.black)],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    _MetaChip(widget.item.sourceType.name.toUpperCase()),
                    _MetaChip(_formatSize(widget.item.sizeBytes)),
                    _MetaChip(
                      '👁 ${widget.item.playCount} ${AppLocalizations.of(context).viewsUnit}',
                    ),
                    if ((widget.playbackRate - 1.0).abs() > 0.01)
                      _MetaChip('${widget.playbackRate}x'),
                    for (final tag in widget.item.tags.take(5)) _MetaChip('#$tag'),
                  ],
                ),
              ],
            ),
          ),
          // Center below-video on-demand fullscreen button (left/right hand friendly)
          if ((!widget.isAudioOnly && isLandscapeVideo) || widget.isLandscape)
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final viewportW = constraints.maxWidth;
                  final viewportH = constraints.maxHeight;
                  double? buttonTop;
                  if (!widget.isLandscape &&
                      _videoWidth > 0 &&
                      _videoHeight > 0 &&
                      viewportW > 0 &&
                      viewportH > 0) {
                    final videoAspect = _videoWidth / _videoHeight;
                    final viewportAspect = viewportW / viewportH;
                    final renderedH = videoAspect > viewportAspect
                        ? viewportW / videoAspect
                        : viewportH;
                    final videoBottomY = (viewportH + renderedH) / 2;
                    final maxTop =
                        (viewportH - 148.0).clamp(64.0, viewportH);
                    buttonTop = (videoBottomY + 14.0).clamp(64.0, maxTop);
                  }

                  final l10n = AppLocalizations.of(context);
                  return Stack(
                    children: [
                      Positioned(
                        left: 0,
                        right: 0,
                        top: widget.isLandscape ? null : buttonTop,
                        bottom: widget.isLandscape ? 36 : null,
                        child: Center(
                          child: OutlinedButton.icon(
                            key: const Key('feed_landscape_button'),
                            style: OutlinedButton.styleFrom(
                              backgroundColor:
                                  const Color(0xFF1A1A1E).withValues(alpha: 0.78),
                              foregroundColor: Colors.white,
                              side: const BorderSide(
                                color: Colors.white24,
                                width: 0.8,
                              ),
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: widget.onToggleLandscape,
                            icon: Icon(
                              widget.isLandscape
                                  ? Icons.fullscreen_exit_rounded
                                  : Icons.screen_rotation_rounded,
                              size: 16,
                            ),
                            label: Text(
                              widget.isLandscape
                                  ? l10n.exitFullscreen
                                  : l10n.enterFullscreen,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          // Sleek interactive video playback progress scrubber
          if (!widget.isAudioOnly)
            Positioned(
              left: 14,
              right: 14,
              bottom: widget.isLandscape ? 8 : 4,
              child: _FeedProgressScrubber(
                key: const Key('feed_progress_scrubber'),
                position: currentPos,
                duration: totalDur,
                formatClock: _formatClock,
                onSeek: (target) {
                  unawaited(handle?.seek(target));
                  setState(() => _position = target);
                },
              ),
            ),
        ] else
          // Minimal corner control so the user can always exit clear-screen mode
          Positioned(
            right: 16,
            bottom: 28,
            child: Opacity(
              opacity: 0.72,
              child: FilledButton.tonalIcon(
                key: const Key('feed_exit_clear_screen'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: 0.6),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: widget.onExitClearScreen,
                icon: const Icon(Icons.visibility_outlined, size: 16),
                label: Text(
                  AppLocalizations.of(context).exitClearScreen,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _AudioOnlyStage extends StatelessWidget {
  const _AudioOnlyStage({
    required this.title,
    required this.isPlaying,
    required this.position,
    required this.duration,
    required this.formatClock,
    required this.onExitAudioOnly,
  });

  final String title;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final String Function(Duration) formatClock;
  final VoidCallback onExitAudioOnly;

  @override
  Widget build(BuildContext context) {
    final totalMs = duration.inMilliseconds;
    final progress = totalMs > 0
        ? (position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      color: const Color(0xFF0A0A0C),
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 112,
            height: 112,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF00D1C1).withValues(alpha: 0.14),
              border: Border.all(
                color: const Color(0xFF00D1C1).withValues(alpha: 0.55),
                width: 1.5,
              ),
            ),
            child: Icon(
              isPlaying ? Icons.headphones_rounded : Icons.pause_rounded,
              size: 52,
              color: const Color(0xFF00E5D4),
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            '听视频模式 · 后台持续播放',
            style: TextStyle(
              color: Color(0xFF00E5D4),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 18),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: Colors.white12,
              color: const Color(0xFF00E5D4),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatClock(position),
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
              Text(
                formatClock(duration),
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white24),
            ),
            onPressed: onExitAudioOnly,
            icon: const Icon(Icons.ondemand_video_rounded, size: 18),
            label: const Text('切回画面'),
          ),
        ],
      ),
    );
  }
}

class _FeedProgressScrubber extends StatefulWidget {
  const _FeedProgressScrubber({
    super.key,
    required this.position,
    required this.duration,
    required this.formatClock,
    required this.onSeek,
  });

  final Duration position;
  final Duration duration;
  final String Function(Duration) formatClock;
  final ValueChanged<Duration> onSeek;

  @override
  State<_FeedProgressScrubber> createState() => _FeedProgressScrubberState();
}

class _FeedProgressScrubberState extends State<_FeedProgressScrubber> {
  bool _dragging = false;
  double _dragRatio = 0.0;

  double _ratioFromDx(double dx, double width) {
    if (width <= 0) return 0.0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = widget.duration.inMilliseconds;
    final liveRatio = totalMs > 0
        ? (widget.position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;
    final effectiveRatio = _dragging ? _dragRatio : liveRatio;
    final previewPos = totalMs > 0
        ? Duration(milliseconds: (effectiveRatio * totalMs).round())
        : Duration.zero;
    final accent = Theme.of(context).colorScheme.primary;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: totalMs > 0
              ? (details) {
                  final next = _ratioFromDx(details.localPosition.dx, width);
                  widget.onSeek(
                    Duration(milliseconds: (next * totalMs).round()),
                  );
                }
              : null,
          onHorizontalDragStart: totalMs > 0
              ? (details) {
                  setState(() {
                    _dragging = true;
                    _dragRatio = _ratioFromDx(details.localPosition.dx, width);
                  });
                }
              : null,
          onHorizontalDragUpdate: totalMs > 0
              ? (details) {
                  setState(() {
                    _dragRatio = _ratioFromDx(details.localPosition.dx, width);
                  });
                }
              : null,
          onHorizontalDragEnd: totalMs > 0
              ? (_) {
                  final target =
                      Duration(milliseconds: (_dragRatio * totalMs).round());
                  setState(() => _dragging = false);
                  widget.onSeek(target);
                }
              : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_dragging)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${widget.formatClock(previewPos)} / ${widget.formatClock(widget.duration)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              SizedBox(
                height: 24,
                child: Row(
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, trackConstraints) {
                          final trackWidth = trackConstraints.maxWidth;
                          final dotSize = _dragging ? 12.0 : 6.0;
                          final dotLeft =
                              (effectiveRatio * trackWidth - dotSize / 2)
                                  .clamp(
                            0.0,
                            (trackWidth - dotSize).clamp(0.0, trackWidth),
                          );
                          return Stack(
                            alignment: Alignment.centerLeft,
                            clipBehavior: Clip.none,
                            children: [
                              Container(
                                height: _dragging ? 4.5 : 2.5,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.24),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                              FractionallySizedBox(
                                widthFactor: effectiveRatio,
                                child: Container(
                                  height: _dragging ? 4.5 : 2.5,
                                  decoration: BoxDecoration(
                                    color: _dragging
                                        ? accent
                                        : Colors.white.withValues(alpha: 0.88),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ),
                              if (totalMs > 0)
                                Positioned(
                                  left: dotLeft,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 100),
                                    width: dotSize,
                                    height: dotSize,
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black
                                              .withValues(alpha: 0.5),
                                          blurRadius: 4,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${widget.formatClock(previewPos)}/${widget.formatClock(widget.duration)}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.78),
                        fontSize: 10,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        shadows: const [
                          Shadow(blurRadius: 4, color: Colors.black),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VolumeControl extends StatefulWidget {
  const _VolumeControl({
    required this.volume,
    required this.onChanged,
  });

  final double volume;
  final ValueChanged<double> onChanged;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  bool _expanded = false;

  IconData get _icon {
    if (widget.volume <= 0) return Icons.volume_off_rounded;
    if (widget.volume < 50) return Icons.volume_down_rounded;
    return Icons.volume_up_rounded;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_expanded)
          Container(
            width: 200,
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.68),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_icon, size: 18, color: Colors.white),
                const SizedBox(width: 6),
                Expanded(
                  child: Slider(
                    value: widget.volume.clamp(0.0, 100.0).toDouble(),
                    min: 0,
                    max: 100,
                    divisions: 20,
                    onChanged: widget.onChanged,
                    activeColor: Theme.of(context).colorScheme.primary,
                    inactiveColor: Colors.white30,
                  ),
                ),
                SizedBox(
                  width: 30,
                  child: Text(
                    '${widget.volume.round()}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
        GestureDetector(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              shape: BoxShape.circle,
              boxShadow: const [
                BoxShadow(blurRadius: 6, color: Colors.black54),
              ],
            ),
            child: Icon(_icon, size: 22, color: Colors.white),
          ),
        ),
      ],
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white70, fontSize: 11),
      ),
    );
  }
}
