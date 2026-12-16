import 'dart:async';

/// Registry for active video players so render can release MediaCodec/RAM first.
class VideoPlaybackGate {
  VideoPlaybackGate._();
  static final VideoPlaybackGate instance = VideoPlaybackGate._();

  final Map<Object, Future<void> Function()> _releases = {};

  /// Register a release callback. Call [unregister] from State.dispose.
  void register(Object token, Future<void> Function() release) {
    _releases[token] = release;
  }

  void unregister(Object token) {
    _releases.remove(token);
  }

  /// Pause/dispose all registered players. Safe to call before FFmpeg render.
  Future<void> releaseAll() async {
    final callbacks = List<Future<void> Function()>.from(_releases.values);
    for (final release in callbacks) {
      try {
        await release();
      } catch (_) {}
    }
    // Give MediaCodec a beat to free buffers before FFmpeg starts.
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }
}
