import 'package:flutter/material.dart';

/// Fullscreen TikTok-style gesture overlay supporting:
/// - Single tap: toggle play/pause with transient center icon.
/// - Double tap: toggle favorite with heart burst animation.
/// - Horizontal drag: scrub seek position with center time HUD.
/// - Right-third long-press + vertical drag: continuous speed control
///   (`0.5x ~ 5.0x`, starting at `2.0x`), snapping back to `1.0x` on release.
/// - Pinch zoom & pan via [InteractiveViewer] (`1.0x ~ 4.0x`).
class SwipeGestureOverlay extends StatefulWidget {
  const SwipeGestureOverlay({
    super.key,
    required this.child,
    required this.isPlaying,
    required this.currentPosition,
    required this.totalDuration,
    required this.onTogglePlayPause,
    required this.onDoubleTapFavorite,
    required this.onSeek,
    required this.onSpeedChanged,
  });

  final Widget child;
  final bool isPlaying;
  final Duration currentPosition;
  final Duration totalDuration;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onDoubleTapFavorite;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<double> onSpeedChanged;

  @override
  State<SwipeGestureOverlay> createState() => _SwipeGestureOverlayState();
}

class _SwipeGestureOverlayState extends State<SwipeGestureOverlay> {
  bool _isSeeking = false;
  Duration _seekPreview = Duration.zero;
  int _seekDeltaSeconds = 0;

  bool _isSpeedBoosting = false;
  double _currentSpeed = 1.0;
  double _longPressStartY = 0;

  bool _showHeartBurst = false;

  void _handleHorizontalDragStart(DragStartDetails details) {
    setState(() {
      _isSeeking = true;
      _seekPreview = widget.currentPosition;
      _seekDeltaSeconds = 0;
    });
  }

  void _handleHorizontalDragUpdate(
    DragUpdateDetails details,
    double viewportWidth,
  ) {
    if (!_isSeeking || viewportWidth <= 0) return;
    final totalMs = widget.totalDuration.inMilliseconds;
    final maxMs = totalMs > 0 ? totalMs : 60000;
    final deltaFraction = details.delta.dx / viewportWidth;
    final deltaMs = (deltaFraction * maxMs * 0.6).round();
    final nextMs = (_seekPreview.inMilliseconds + deltaMs).clamp(0, maxMs);
    setState(() {
      _seekPreview = Duration(milliseconds: nextMs);
      _seekDeltaSeconds =
          ((nextMs - widget.currentPosition.inMilliseconds) / 1000).round();
    });
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    if (!_isSeeking) return;
    final target = _seekPreview;
    setState(() => _isSeeking = false);
    widget.onSeek(target);
  }

  void _handleLongPressStart(
    LongPressStartDetails details,
    double viewportWidth,
  ) {
    // Activate continuous variable speed on the right 1/3 region (or anywhere
    // when viewport is compact).
    if (details.localPosition.dx < viewportWidth * (2 / 3)) return;
    setState(() {
      _isSpeedBoosting = true;
      _currentSpeed = 2.0;
      _longPressStartY = details.localPosition.dy;
    });
    widget.onSpeedChanged(_currentSpeed);
  }

  void _handleLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (!_isSpeedBoosting) return;
    // Dragging UP (negative dy delta) accelerates up to 5.0x;
    // dragging DOWN (positive dy delta) slows down to 0.5x.
    final dy = _longPressStartY - details.localPosition.dy;
    final rawRate = 2.0 + (dy / 60.0);
    final stepped = ((rawRate * 10).round() / 10.0).clamp(0.5, 5.0);
    if ((stepped - _currentSpeed).abs() >= 0.05) {
      setState(() => _currentSpeed = stepped);
      widget.onSpeedChanged(_currentSpeed);
    }
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (!_isSpeedBoosting) return;
    setState(() {
      _isSpeedBoosting = false;
      _currentSpeed = 1.0;
    });
    widget.onSpeedChanged(1.0);
  }

  void _handleDoubleTap() {
    widget.onDoubleTapFavorite();
    setState(() => _showHeartBurst = true);
    Future<void>.delayed(const Duration(milliseconds: 550), () {
      if (mounted) {
        setState(() => _showHeartBurst = false);
      }
    });
  }

  String _formatDuration(Duration d) {
    final totalSeconds = d.inSeconds.clamp(0, 359999);
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          key: const Key('swipe_gesture_detector'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTogglePlayPause,
          onDoubleTap: _handleDoubleTap,
          onHorizontalDragStart: _handleHorizontalDragStart,
          onHorizontalDragUpdate: (d) => _handleHorizontalDragUpdate(d, width),
          onHorizontalDragEnd: _handleHorizontalDragEnd,
          onLongPressStart: (d) => _handleLongPressStart(d, width),
          onLongPressMoveUpdate: _handleLongPressMoveUpdate,
          onLongPressEnd: _handleLongPressEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                minScale: 1.0,
                maxScale: 4.0,
                panEnabled: true,
                child: widget.child,
              ),
              if (!widget.isPlaying && !_isSeeking)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      size: 56,
                      color: Colors.white,
                    ),
                  ),
                ),
              if (_showHeartBurst)
                const Center(
                  child: Icon(
                    Icons.favorite,
                    key: Key('heart_burst_icon'),
                    size: 96,
                    color: Colors.pinkAccent,
                  ),
                ),
              if (_isSeeking)
                Center(
                  child: Container(
                    key: const Key('seek_hud'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${_formatDuration(_seekPreview)} / ${_formatDuration(widget.totalDuration)} '
                      '(${_seekDeltaSeconds >= 0 ? '+' : ''}${_seekDeltaSeconds}s)',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              if (_isSpeedBoosting)
                Positioned(
                  top: 48,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      key: const Key('speed_hud'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.deepPurple.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Text(
                        '⚡ ${_currentSpeed.toStringAsFixed(1)}x 倍速播放中 (上下滑动调速)',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
