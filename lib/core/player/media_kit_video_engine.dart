import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'video_engine.dart';

/// Production [VideoEngine] powered by `media_kit` (`libmpv`).
class MediaKitVideoEngine implements VideoEngine {
  const MediaKitVideoEngine();

  @override
  Future<VideoPlayerHandle> createPlayer() async {
    final player = Player();
    final controller = VideoController(player);
    return _MediaKitPlayerHandle(player, controller);
  }
}

class _MediaKitPlayerHandle implements VideoPlayerHandle {
  _MediaKitPlayerHandle(this._player, this._controller);

  final Player _player;
  final VideoController _controller;
  bool _disposed = false;

  @override
  bool get isDisposed => _disposed;

  @override
  Duration get currentPosition => _player.state.position;

  @override
  Duration get currentDuration => _player.state.duration;

  @override
  int get videoWidth => _player.state.width ?? 0;

  @override
  int get videoHeight => _player.state.height ?? 0;

  @override
  bool get isPlaying => _player.state.playing;

  @override
  Stream<Duration> get positionStream => _player.stream.position;

  @override
  Stream<Duration> get durationStream => _player.stream.duration;

  @override
  Stream<({int width, int height})> get videoSizeStream =>
      _player.stream.videoParams.map((p) {
        final w = p.dw ?? p.w ?? _player.state.width ?? 0;
        final h = p.dh ?? p.h ?? _player.state.height ?? 0;
        return (width: w, height: h);
      });

  @override
  Stream<bool> get playingStream => _player.stream.playing;

  @override
  Stream<bool> get bufferingStream => _player.stream.buffering;

  @override
  Stream<bool> get completedStream => _player.stream.completed;

  @override
  Future<void> open(Uri uri, {bool play = false}) async {
    if (_disposed) return;
    await _player.open(Media(uri.toString()), play: play);
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    await _player.play();
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    await _player.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_disposed) return;
    await _player.seek(position);
  }

  @override
  Future<void> setRate(double rate) async {
    if (_disposed) return;
    await _player.setRate(rate.clamp(0.5, 5.0));
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_disposed) return;
    await _player.setVolume(volume.clamp(0.0, 100.0));
  }

  @override
  Future<Uint8List?> screenshot() async {
    if (_disposed) return null;
    return _player.screenshot(format: 'image/jpeg');
  }

  @override
  Widget buildVideoWidget({BoxFit fit = BoxFit.contain}) {
    return Video(
      key: ValueKey(_controller),
      controller: _controller,
      controls: NoVideoControls,
      fit: fit,
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _player.stop();
      // Give libmpv's wakeup thread a brief grace window before NativeCallable closes.
      await Future<void>.delayed(const Duration(milliseconds: 50));
    } catch (_) {}
    await _player.dispose();
  }
}
