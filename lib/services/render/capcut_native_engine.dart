import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/clip_models.dart';

/// Dart bridge to CapCut-style native MediaCodec + GLES engine.
class CapCutNativeEngine {
  static const _method = MethodChannel('com.jenovatech.klippod/capcut_render');
  static const _events = EventChannel('com.jenovatech.klippod/capcut_render_progress');

  static bool? _available;

  static Future<bool> isAvailable() async {
    if (!Platform.isAndroid) return false;
    if (_available != null) return _available!;
    try {
      final v = await _method.invokeMethod<bool>('isAvailable');
      _available = v == true;
    } catch (_) {
      _available = false;
    }
    return _available!;
  }

  /// Native GLES path disabled: stuck/hang on some devices (scenario C).
  /// Keep code for later; production uses FFmpeg path only.
  static bool enableNativeSimplePath = false;

  /// Native path is only used when FFmpeg filter parity is not required.
  /// Anything with ASS / AF / complex layout stays on FFmpeg+h264_mediacodec
  /// so subtitle animations and crops remain identical to VideoPipelineOld.
  static bool canHandle({
    required RatioOption ratio,
    required bool subtitles,
    List<SubtitleCue>? subtitleCues,
    OverlayConfig? overlay,
    OverlayConfig? titleCardOverlay,
    GamerLayoutConfig? gamerLayout,
    bool addWatermark = false,
  }) {
    if (!enableNativeSimplePath) return false;
    if (!Platform.isAndroid) return false;
    if (subtitles && (subtitleCues?.isNotEmpty ?? false)) return false;
    if (overlay?.enabled == true) return false;
    if (titleCardOverlay?.enabled == true &&
        (titleCardOverlay?.text?.trim().isNotEmpty ?? false)) {
      return false;
    }
    if (addWatermark) return false;
    final layout = gamerLayout;
    if (layout != null) {
      if (layout.mode != LayoutMode.standard) return false;
      if (layout.autoFocusEnabled) return false;
    }
    // Portrait / original scale-only — GLES letterbox matches pad contain.
    return ratio == RatioOption.portrait916 || ratio == RatioOption.original;
  }

  Future<File> render({
    required File source,
    required ClipSegment segment,
    required RatioOption ratio,
    required int outWidth,
    required int outHeight,
    required RenderQuality quality,
    void Function(double progress)? onProgress,
  }) async {
    final start = segment.start ?? Duration.zero;
    final end = segment.end ?? (start + const Duration(seconds: 1));
    final dir = await getTemporaryDirectory();
    final output = File(
      '${dir.path}/klippod_capcut_${segment.index + 1}_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );

    StreamSubscription? sub;
    try {
      sub = _events.receiveBroadcastStream().listen((event) {
        if (event is Map && event['progress'] is num) {
          onProgress?.call((event['progress'] as num).toDouble().clamp(0.0, 1.0));
        }
      });

      final bitRate = switch (quality) {
        RenderQuality.lite => 4_000_000,
        RenderQuality.standard => 8_000_000,
        RenderQuality.high => 12_000_000,
      };

      final result = await _method.invokeMethod<Map>('render', {
        'inputPath': source.path,
        'outputPath': output.path,
        'startMs': start.inMilliseconds,
        'endMs': end.inMilliseconds,
        'outWidth': outWidth,
        'outHeight': ratio == RatioOption.original ? outHeight : outHeight,
        'bitRate': bitRate,
        'frameRate': 30,
        'fitMode': 'contain',
      });

      if (result == null || result['ok'] != true) {
        throw Exception('Native render failed: $result');
      }
      if (!await output.exists() || await output.length() < 1024) {
        throw Exception('Native render output missing/empty');
      }
      onProgress?.call(1.0);
      debugPrint('Native render OK: ${output.path} (${result['frames']} frames)');
      return output;
    } finally {
      await sub?.cancel();
    }
  }
}
