/// Tracks valid view counting for a single video playback session.
///
/// Rules:
/// - Counts 1 view once **active playing time >= 5 seconds** OR **playback
///   progress >= 30%** (whichever is reached first).
/// - Paused time never accumulates.
/// - Never double-counts within the same round; resets automatically when the
///   video loops/completes so the next round counts again.
class PlaybackViewTracker {
  PlaybackViewTracker({
    this.minActiveDuration = const Duration(seconds: 5),
    this.minProgressRatio = 0.30,
  });

  final Duration minActiveDuration;
  final double minProgressRatio;

  int _accumulatedActiveMs = 0;
  bool _countedInRound = false;

  int get accumulatedActiveMs => _accumulatedActiveMs;
  bool get hasCountedInCurrentRound => _countedInRound;

  /// Advances active playback time by [elapsedDelta] (only when [isPlaying] is
  /// true) and returns `true` on the exact transition where this round reaches
  /// the valid-view threshold.
  bool onTick({
    required bool isPlaying,
    required Duration elapsedDelta,
    required Duration position,
    required Duration totalDuration,
  }) {
    if (!isPlaying || _countedInRound) return false;
    if (elapsedDelta > Duration.zero) {
      _accumulatedActiveMs += elapsedDelta.inMilliseconds;
    }

    final reachedActiveTime =
        _accumulatedActiveMs >= minActiveDuration.inMilliseconds;
    final totalMs = totalDuration.inMilliseconds;
    final reachedRatio =
        totalMs > 0 && (position.inMilliseconds / totalMs) >= minProgressRatio;

    if (reachedActiveTime || reachedRatio) {
      _countedInRound = true;
      return true;
    }
    return false;
  }

  /// Resets the current round when a video completes and loops to play again.
  void onLoopRestarted() {
    _accumulatedActiveMs = 0;
    _countedInRound = false;
  }
}
