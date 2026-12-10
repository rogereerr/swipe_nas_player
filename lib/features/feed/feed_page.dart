import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/media_item.dart';
import '../../core/player/player_pool_controller.dart';
import '../../core/player/video_engine.dart';
import '../../core/providers/app_providers.dart';
import 'feed_controller.dart';
import 'widgets/swipe_gesture_overlay.dart';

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
  String? _lastPlaylistSignature;
  Timer? _playCountTimer;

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
      ref.read(activePauseHookProvider.notifier).register(_pool.pauseActive);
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
    _playCountTimer?.cancel();
    _pageController.dispose();
    unawaited(_pool.dispose());
    super.dispose();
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
        if (mounted) setState(() {});
      }),
    );
    if (_pageController.hasClients && feedState.items.isNotEmpty) {
      _pageController.jumpToPage(
        feedState.currentIndex.clamp(0, feedState.items.length - 1),
      );
    }
    _schedulePlayCountRecord(feedState.currentItem);
  }

  void _schedulePlayCountRecord(MediaItem? item) {
    _playCountTimer?.cancel();
    if (item == null) return;
    _playCountTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      final active = ref.read(feedControllerProvider).currentItem;
      if (active == null || active.id != item.id) return;
      final handle = _pool.handleAt(ref.read(feedControllerProvider).currentIndex);
      final posMs = handle?.currentPosition.inMilliseconds ?? 3000;
      final durMs = handle?.currentDuration.inMilliseconds ?? item.durationMs;
      final rate = durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.1;
      unawaited(
        ref.read(feedControllerProvider.notifier).recordPlayback(
              itemId: item.id,
              positionMs: posMs,
              completionRate: rate,
            ),
      );
    });
  }

  Future<void> _onPageChanged(int index) async {
    final feedNotifier = ref.read(feedControllerProvider.notifier);
    feedNotifier.setCurrentIndex(index);
    await _pool.activateIndex(index);
    if (mounted) setState(() {});
    _schedulePlayCountRecord(ref.read(feedControllerProvider).currentItem);
  }

  Future<void> _handleDeleteItem(MediaItem item) async {
    final prefs = ref.read(appPreferencesProvider);
    final repo = ref.read(mediaStatsRepositoryProvider);
    final registry = ref.read(mediaSourceRegistryProvider);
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
      if (config != null) {
        final source = await registry.getOrCreate(config);
        await source.deletePermanently(item);
      }
      await repo.removeItem(item.id);
      ref.read(feedControllerProvider.notifier).removeFromFeed(item.id);
      return;
    }

    // Default safe mode: move into `.swipe_trash` with undo snackbar.
    var trashedUri = item.uri;
    if (config != null) {
      final source = await registry.getOrCreate(config);
      trashedUri = await source.moveToTrash(item);
    }
    await repo.setTrashed(
      itemId: item.id,
      isTrashed: true,
      trashedUri: trashedUri,
    );
    ref.read(feedControllerProvider.notifier).removeFromFeed(item.id);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已移入 .swipe_trash 待清理箱：${item.title}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () async {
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
            await ref
                .read(feedControllerProvider.notifier)
                .reloadFromRepository(focusItemId: item.id);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final feedState = ref.watch(feedControllerProvider);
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
                const Text(
                  '还没有可刷的视频',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                const Text(
                  '前往“媒体库”添加本地文件夹或局域网 NAS (SMB) 共享，即可上下滑动流畅刷片。',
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
                      label: const Text('一键加载本机视频'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () =>
                          ref.read(navigationTabProvider.notifier).selectTab(1),
                      icon: const Icon(Icons.folder_open),
                      label: const Text('前往媒体库添加数据源'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: PageView.builder(
        controller: _pageController,
        scrollDirection: Axis.vertical,
        itemCount: feedState.items.length,
        onPageChanged: _onPageChanged,
        itemBuilder: (context, index) {
          final item = feedState.items[index];
          final handle = _pool.handleAt(index);
          return _FeedItemSlide(
            item: item,
            handle: handle,
            playbackMode: feedState.playbackMode,
            onToggleFavorite: () =>
                ref.read(feedControllerProvider.notifier).toggleFavorite(item),
            onCyclePlaybackMode: () =>
                ref.read(feedControllerProvider.notifier).cyclePlaybackMode(),
            onDelete: () => _handleDeleteItem(item),
          );
        },
      ),
    );
  }
}

class _FeedItemSlide extends StatefulWidget {
  const _FeedItemSlide({
    required this.item,
    required this.handle,
    required this.playbackMode,
    required this.onToggleFavorite,
    required this.onCyclePlaybackMode,
    required this.onDelete,
  });

  final MediaItem item;
  final VideoPlayerHandle? handle;
  final FeedPlaybackMode playbackMode;
  final VoidCallback onToggleFavorite;
  final VoidCallback onCyclePlaybackMode;
  final VoidCallback onDelete;

  @override
  State<_FeedItemSlide> createState() => _FeedItemSlideState();
}

class _FeedItemSlideState extends State<_FeedItemSlide> {
  bool _playing = true;
  Duration _position = Duration.zero;

  String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final handle = widget.handle;
    final currentPos = handle?.currentPosition ?? _position;
    final totalDur = handle?.currentDuration ??
        (widget.item.durationMs > 0
            ? Duration(milliseconds: widget.item.durationMs)
            : Duration.zero);
    final isPlaying = handle?.isPlaying ?? _playing;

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
                handle.pause();
              } else {
                handle.play();
              }
            }
            setState(() => _playing = !isPlaying);
          },
          onDoubleTapFavorite: widget.onToggleFavorite,
          onSeek: (target) {
            handle?.seek(target);
            setState(() => _position = target);
          },
          onSpeedChanged: (rate) {
            handle?.setRate(rate);
          },
          child: handle != null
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
                        widget.item.title,
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
        ),
        // Right-hand floating action rail
        Positioned(
          right: 12,
          bottom: 100,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ActionIcon(
                icon: widget.item.isFavorite
                    ? Icons.favorite
                    : Icons.favorite_border,
                color: widget.item.isFavorite ? Colors.pinkAccent : Colors.white,
                label: widget.item.isFavorite ? '已收藏' : '收藏',
                onTap: widget.onToggleFavorite,
              ),
              const SizedBox(height: 16),
              _ActionIcon(
                icon: Icons.repeat,
                color: Colors.white,
                label: widget.playbackMode.label,
                onTap: widget.onCyclePlaybackMode,
              ),
              const SizedBox(height: 16),
              _ActionIcon(
                icon: Icons.delete_outline,
                color: Colors.orangeAccent,
                label: '清理',
                onTap: widget.onDelete,
              ),
            ],
          ),
        ),
        // Bottom metadata bar
        Positioned(
          left: 16,
          right: 84,
          bottom: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(blurRadius: 6, color: Colors.black)],
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  _MetaChip(widget.item.sourceType.name.toUpperCase()),
                  _MetaChip(_formatSize(widget.item.sizeBytes)),
                  _MetaChip('👁 ${widget.item.playCount} 次'),
                  for (final tag in widget.item.tags.take(3)) _MetaChip('#$tag'),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 28),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              shadows: [Shadow(blurRadius: 4, color: Colors.black)],
            ),
          ),
        ],
      ),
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
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white70, fontSize: 11),
      ),
    );
  }
}
