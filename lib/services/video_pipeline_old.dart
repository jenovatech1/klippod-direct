import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_16kb/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_16kb/ffprobe_kit.dart';
import 'package:file_picker/file_picker.dart';
import 'package:gal/gal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/auto_focus_result.dart';
import '../models/clip_models.dart';
import 'auto_focus_analyzer.dart';
import '../utils/device_memory.dart';
import '../utils/text_utils.dart';

/// Frozen backup of pre-CapCut pipeline. Do not wire as app provider.
/// Restore by copying this file over video_pipeline.dart if needed.
class VideoPipelineOld {
  File? _source;
  VideoSourceInfo? _info;
  String? lastOutputPath;
  String? _fontPath;
  static bool _ffmpegFontConfigured = false;
  static const _fontSetupGeneration = 5;
  static int _fontSetupGenerationApplied = 0;
  int? _activeRenderSessionId;
  bool _cancelRequested = false;

  /// Semua platform pakai `subtitles=` (sk3llo/Vinesh+sk3llo patch); Vinesh saja tidak punya filter ini.
  Future<String> _resolveSubtitleBurnMode() async => 'subtitles';

  /// Pass 2 hanya kalau filter graph kompleks (AF, split, overlay). Layout sederhana + subtitle = satu pass.
  bool _needsSubtitleTwoPass({
    OverlayConfig? overlay,
    OverlayConfig? titleCardOverlay,
    GamerLayoutConfig? gamerLayout,
    bool hasAutoFocus = false,
  }) {
    if (hasAutoFocus) return true;
    final layout = gamerLayout;
    if (layout != null) {
      if (layout.mode != LayoutMode.standard) return true;
      if (layout.autoFocusEnabled) return true;
    }
    if (overlay?.enabled == true) return true;
    final tc = titleCardOverlay;
    if (tc?.enabled == true && (tc?.text?.trim().isNotEmpty ?? false)) {
      return true;
    }
    return false;
  }

  Future<void> cancelActiveRender() async {
    _cancelRequested = true;
    final id = _activeRenderSessionId;
    _activeRenderSessionId = null;
    if (id != null) {
      await FFmpegKit.cancel(id);
    } else {
      await FFmpegKit.cancel();
    }
  }

  /// Crop hasil rekam partial (koordinat layar piksel).
  Future<File> cropRecordedRegion({
    required String inputPath,
    required int left,
    required int top,
    required int right,
    required int bottom,
  }) async {
    final w = right - left;
    final h = bottom - top;
    if (w <= 0 || h <= 0) return File(inputPath);
    final dir = await getTemporaryDirectory();
    final out = File(
      p.join(
        dir.path,
        'record_crop_${DateTime.now().millisecondsSinceEpoch}.mp4',
      ),
    );
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-i',
      inputPath,
      '-vf',
      'crop=$w:$h:$left:$top',
      '-c:a',
      'copy',
      out.path,
    ]);
    final rc = await session.getReturnCode();
    if (rc?.isValueSuccess() == true && await out.exists()) {
      return out;
    }
    return File(inputPath);
  }

  String _escapeAssDialogue(String text) {
    return text
        .replaceAll('\\', r'\\')
        .replaceAll('{', r'\{')
        .replaceAll('}', r'\}');
  }

  String _formatSeconds(Duration value) =>
      (value.inMilliseconds / 1000.0).toStringAsFixed(3);

  bool _ratioUsesFitCanvas(RatioOption ratio) =>
      ratio == RatioOption.portrait916 ||
      ratio == RatioOption.square11 ||
      ratio == RatioOption.portrait45;

  _TargetDims _targetDims(
    VideoSourceInfo info,
    RatioOption ratio, [
    RenderQuality quality = RenderQuality.standard,
  ]) {
    int clampInt(int value, int min, int max) {
      if (value < min) return min;
      if (value > max) return max;
      return value;
    }

    int ensureEven(int value) => value.isEven ? value : value - 1;

    if (ratio == RatioOption.original) {
      return _sourcePreserveDims(info, quality);
    }

    final maxLong = Platform.isAndroid
        ? switch (quality) {
            RenderQuality.lite => 960,
            RenderQuality.standard => 1920,
            RenderQuality.high => 1920,
          }
        : 1920;

    final longestSide = math.max(
      info.width == 0 ? maxLong : info.width,
      info.height == 0 ? maxLong : info.height,
    );
    final longClamped = clampInt(longestSide, 480, maxLong);

    if (ratio == RatioOption.portrait916) {
      final targetHeight = longClamped;
      final targetWidth = ((targetHeight * 9) / 16).round();
      return _TargetDims(
        width: ensureEven(targetWidth),
        height: ensureEven(targetHeight),
        sharpen: targetHeight >= 1280,
      );
    }

    if (ratio == RatioOption.square11) {
      final side = ensureEven(longClamped);
      return _TargetDims(width: side, height: side, sharpen: side >= 1280);
    }

    if (ratio == RatioOption.portrait45) {
      final targetHeight = longClamped;
      final targetWidth = ((targetHeight * 4) / 5).round();
      return _TargetDims(
        width: ensureEven(targetWidth),
        height: ensureEven(targetHeight),
        sharpen: targetHeight >= 1280,
      );
    }

    // 16:9 landscape
    final targetWidth = longClamped;
    final targetHeight = ((targetWidth * 9) / 16).round();
    return _TargetDims(
      width: ensureEven(targetWidth),
      height: ensureEven(targetHeight),
      sharpen: targetWidth >= 1280,
    );
  }

  /// Resolusi asli (dibatasi tier) — untuk burn watermark tanpa scale layout.
  _TargetDims _sourcePreserveDims(VideoSourceInfo info, RenderQuality quality) {
    int ensureEven(int value) => value.isEven ? value : value - 1;
    final maxLong = switch (quality) {
      RenderQuality.lite => 1280,
      RenderQuality.standard => 1920,
      RenderQuality.high => 3840,
    };
    var w = info.width;
    var h = info.height;
    if (w <= 0 || h <= 0) {
      return const _TargetDims(width: 1280, height: 720, sharpen: false);
    }
    final longSide = math.max(w, h);
    if (longSide > maxLong) {
      final scale = maxLong / longSide;
      w = (w * scale).round();
      h = (h * scale).round();
    }
    return _TargetDims(
      width: ensureEven(w),
      height: ensureEven(h),
      sharpen: math.max(w, h) >= 1280,
    );
  }

  String _videoBitrate(RenderQuality quality) {
    return switch (quality) {
      RenderQuality.lite => '4M',
      RenderQuality.standard => '8M',
      RenderQuality.high => '12M',
    };
  }

  /// libx264 tanpa -preset = medium (lambat di HP).
  String _x264Preset(RenderQuality quality) {
    return switch (quality) {
      RenderQuality.lite => 'ultrafast',
      RenderQuality.standard => 'veryfast',
      RenderQuality.high => 'fast',
    };
  }

  RenderQuality _activeFilterQuality = RenderQuality.standard;

  /// Dipakai di filter scale: Lite/Standard lebih cepat, Highest tetap lanczos.
  String get _scaleFlags {
    return switch (_activeFilterQuality) {
      RenderQuality.lite => 'flags=fast_bilinear',
      RenderQuality.standard => 'flags=bilinear',
      RenderQuality.high => 'flags=lanczos',
    };
  }

  double get _blurSigmaAndroid {
    return switch (_activeFilterQuality) {
      RenderQuality.lite => 3,
      RenderQuality.standard => 5,
      RenderQuality.high => 8,
    };
  }

  (_FilterSpec, String) _buildFilter({
    required RatioOption ratio,
    required _TargetDims dims,
    String? overlayImageInputLabel,
    String? overlayTextInputLabel,
    String? titleCardTextInputLabel,
    String? subtitleBurnMode,
    List<SubtitleCue>? subtitleCues,
    File? tempSubtitleFile,
    SubtitleStyle? style,
    OverlayConfig? overlay,
    OverlayConfig? titleCardOverlay,
    GamerLayoutConfig? gamerLayout,
    required Duration segmentDuration,
    required Duration segmentStart,
    required VideoSourceInfo info,
    VideoSourceInfo? secondaryInfo,
    bool addWatermark = false,
    bool skipLayout = false,
    AutoFocusResult? autoFocus,
    bool deferSubtitleBurn = false,
  }) {
    final debug = StringBuffer();
    final rawLayoutMode = gamerLayout?.mode ?? LayoutMode.standard;
    final layoutMode =
        rawLayoutMode == LayoutMode.dualSplit && secondaryInfo == null
        ? LayoutMode.standard
        : rawLayoutMode;
    if (rawLayoutMode == LayoutMode.dualSplit && secondaryInfo == null) {
      debug.writeln(
        'Dual split dinonaktifkan: video kedua tidak ada → pakai layout standard.',
      );
    }
    debug.writeln('Layout mode: ${layoutMode.name}');
    debug.writeln('Segment duration: ${segmentDuration.inMilliseconds} ms');

    String? vfChain;
    final complexParts = <String>[];
    String currentLabel = '[0:v]';

    if (!skipLayout && layoutMode == LayoutMode.standard) {
      final multiLayout = autoFocus?.dominantMultiFaceLayout;
      if (_ratioUsesFitCanvas(ratio) &&
          ratio == RatioOption.portrait916 &&
          multiLayout != null &&
          gamerLayout?.autoFocusMultiGridEnabled == true &&
          autoFocus?.hasReliableMultiFace == true &&
          multiLayout.faces.length >= 2 &&
          multiLayout.faces.length <= 4) {
        final spec = _buildAutoFocusGridFilter(
          layout: multiLayout,
          dims: dims,
          info: info,
          debug: debug,
        );
        complexParts.addAll(spec.parts);
        currentLabel = spec.outLabel;
      } else if (ratio == RatioOption.portrait916 &&
          autoFocus?.hasSingleTrack == true) {
        final clipSec = segmentDuration.inMilliseconds / 1000.0;
        final smoothTrack = _smoothTrackForPan(autoFocus!.track, clipSec);
        final burnSubsInGraph =
            tempSubtitleFile != null && (subtitleCues?.isNotEmpty ?? false);
        final renderTrack = _trackForAndroidExpr(smoothTrack);
        final useChunked =
            Platform.isAndroid && !_trackExpressionFitsAndroid(renderTrack);
        if (useChunked) {
          final spec = _buildAutoFocusChunkedFilterSpec(
            inputLabel: currentLabel,
            track: smoothTrack,
            clipDurationSec: clipSec,
            focusScale: autoFocus.singleFocusScale,
            dims: dims,
            info: info,
            debug: debug,
            maxSegments: burnSubsInGraph ? 22 : _afMaxConcatSegments,
          );
          complexParts.addAll(spec.parts);
          currentLabel = spec.outLabel;
        } else {
          vfChain = _buildAutoFocusTrackFilter(
            track: renderTrack,
            focusScale: autoFocus.singleFocusScale,
            dims: dims,
            info: info,
            debug: debug,
          );
        }
      } else if (ratio == RatioOption.portrait916 &&
          gamerLayout?.autoFocusEnabled == true &&
          (autoFocus == null || !autoFocus.hasSingleTrack)) {
        final layout = gamerLayout!;
        vfChain = _buildStandardFilter(
          layout.copyWith(
            gameScale: layout.faceScale.clamp(1.0, 2.35),
            gameOffsetX: ((layout.faceX - 0.5) * 1.4).clamp(-1.0, 1.0),
            gameOffsetY: ((layout.faceY - 0.5) * 1.4).clamp(-1.0, 1.0),
          ),
          dims,
          info,
          debug,
        );
        debug.writeln('Auto Focus fallback: face pan (no track)');
      } else if (ratio == RatioOption.portrait916 &&
          autoFocus != null &&
          autoFocus.faceCount > 4) {
        final spec = _buildAutoFocusFallbackBlurFilter(dims, info, debug);
        complexParts.addAll(spec.parts);
        currentLabel = spec.outLabel;
      } else if (_ratioUsesFitCanvas(ratio) &&
          (gamerLayout?.backgroundFill ?? BackgroundFill.black) ==
              BackgroundFill.blur) {
        final spec = _buildStandardBlurFilter(gamerLayout, dims, info, debug);
        complexParts.addAll(spec.parts);
        currentLabel = spec.outLabel;
      } else if (_ratioUsesFitCanvas(ratio)) {
        vfChain = _buildStandardFilter(gamerLayout, dims, info, debug);
      } else if (ratio == RatioOption.letterboxLandscape) {
        vfChain = _buildLetterboxLandscapeFilter(dims, info, debug);
      } else if (ratio == RatioOption.original) {
        vfChain = [
          'scale=${dims.width}:${dims.height}:force_original_aspect_ratio=decrease',
          'pad=${dims.width}:${dims.height}:(ow-iw)/2:(oh-ih)/2:black',
          'setsar=1',
        ].join(',');
      }
      debug.writeln('Base filter: $vfChain');
    } else if (!skipLayout &&
        (layoutMode == LayoutMode.gamerSplit ||
            layoutMode == LayoutMode.dualSplit)) {
      final spec = _buildGamerSplitFilter(
        gamerLayout,
        dims,
        info,
        secondaryInfo,
        debug,
      );
      complexParts.addAll(spec.parts);
      currentLabel = spec.outLabel;
    }

    void ensureComplexChain() {
      if (complexParts.isEmpty && vfChain != null) {
        complexParts.add('$currentLabel$vfChain[base]');
        currentLabel = '[base]';
        vfChain = null;
      }
    }

    final overlayEnabled = overlay?.enabled == true;
    final titleCard = titleCardOverlay;
    if (titleCard != null &&
        titleCard.enabled &&
        (titleCard.text?.trim().isNotEmpty ?? false)) {
      if (titleCardTextInputLabel == null) {
        debug.writeln('Title card skipped: raw input tidak tersedia.');
      } else {
        ensureComplexChain();
        final spec = _buildOverlayTextImageFilter(
          currentLabel: currentLabel,
          textInputLabel: titleCardTextInputLabel,
          overlay: titleCard,
          segmentDuration: segmentDuration,
          segmentStart: segmentStart,
          debug: debug,
        );
        complexParts.add(spec.filterPart ?? '');
        currentLabel = spec.outLabel;
      }
    }
    if (overlayEnabled) {
      if (overlay!.text?.trim().isNotEmpty ?? false) {
        if (overlayTextInputLabel == null) {
          debug.writeln('Overlay text skipped: raw input tidak tersedia.');
        } else {
          ensureComplexChain();
          final spec = _buildOverlayTextImageFilter(
            currentLabel: currentLabel,
            textInputLabel: overlayTextInputLabel,
            overlay: overlay,
            segmentDuration: segmentDuration,
            segmentStart: segmentStart,
            debug: debug,
          );
          complexParts.add(spec.filterPart ?? '');
          currentLabel = spec.outLabel;
        }
      }
      if (overlay.imagePath?.isNotEmpty ?? false) {
        if (overlayImageInputLabel == null) {
          debug.writeln('Overlay image skipped: raw input tidak tersedia.');
        } else {
          ensureComplexChain();
          final spec = _buildOverlayImageFilter(
            currentLabel: currentLabel,
            imageInputLabel: overlayImageInputLabel,
            overlay: overlay,
            dims: dims,
            debug: debug,
          );
          complexParts.addAll(spec.parts);
          currentLabel = spec.outLabel;
        }
      }
    }

    // Subtitle di atas overlay (bukan di bawah) supaya teks tidak ketutup logo/title.
    if (!deferSubtitleBurn &&
        tempSubtitleFile != null &&
        style != null &&
        subtitleCues != null &&
        subtitleCues.isNotEmpty &&
        subtitleBurnMode != null) {
      ensureComplexChain();
      final spec = _buildSubtitleFilter(
        currentLabel: currentLabel,
        tempSubtitleFile: tempSubtitleFile,
        dims: dims,
        debug: debug,
      );
      complexParts.add(spec.filterPart ?? '');
      currentLabel = spec.outLabel;
    }

    String? audioOutLabel;
    if (layoutMode == LayoutMode.dualSplit && secondaryInfo != null) {
      final v1 = (gamerLayout?.v1Volume ?? 1.0).clamp(0.0, 1.5);
      final v2 = (gamerLayout?.v2Volume ?? 1.0).clamp(0.0, 1.5);
      final hasA1 = info.hasAudio;
      final hasA2 = secondaryInfo.hasAudio;
      final audioParts = <String>[
        if (hasA1) '[0:a]volume=${v1.toStringAsFixed(3)}[a1]',
        if (hasA2) '[1:a]volume=${v2.toStringAsFixed(3)}[a2]',
        if (hasA1 && hasA2) '[a1][a2]amix=inputs=2:dropout_transition=3[a_out]',
        if (hasA1 && !hasA2) '[a1]anull[a_out]',
        if (!hasA1 && hasA2) '[a2]anull[a_out]',
      ];
      if (complexParts.isEmpty && vfChain != null) {
        complexParts.add('$currentLabel$vfChain[base]');
        currentLabel = '[base]';
        vfChain = null;
      }
      if (audioParts.isNotEmpty) {
        complexParts.addAll(audioParts);
        audioOutLabel = 'a_out';
      }
    }

    final filterSpec = _FilterSpec(
      vf: vfChain,
      complex: complexParts.isEmpty
          ? null
          : _normalizeFilterGraph(complexParts.join(';')),
      videoOutLabel: _stripBrackets(currentLabel),
      audioOutLabel: audioOutLabel,
    );

    return (filterSpec, debug.toString());
  }

  String _stripBrackets(String label) =>
      label.replaceAll('[', '').replaceAll(']', '');

  String _buildBaseFilter({
    required double scale,
    required double offX,
    required double offY,
    required int targetW,
    required int targetH,
    required int srcW,
    required int srcH,
    required bool sharpen,
  }) {
    double coverScale(int srcW, int srcH, int targetW, int targetH) {
      final scaleX = targetW / srcW;
      final scaleY = targetH / srcH;
      return math.max(scaleX, scaleY);
    }

    int evenUp(int v) => v.isEven ? v : v + 1;

    const sharpenFilter = '';
    final baseScale = coverScale(srcW, srcH, targetW, targetH) * scale;
    final scaledW = evenUp(
      (srcW * baseScale).round(),
    ).clamp(targetW, targetW * 8);
    final scaledH = evenUp(
      (srcH * baseScale).round(),
    ).clamp(targetH, targetH * 8);

    // Jangan pakai crop expr dengan koma (min(iw,w)) — memecah filter_complex di Android.
    if (scaledW >= targetW && scaledH >= targetH) {
      final maxCropX = scaledW - targetW;
      final maxCropY = scaledH - targetH;
      final cropX = (((scaledW - targetW) / 2) - (targetW * offX).round())
          .clamp(0, maxCropX);
      final cropY = (((scaledH - targetH) / 2) - (targetH * offY).round())
          .clamp(0, maxCropY);
      return [
        'scale=$scaledW:$scaledH:$_scaleFlags$sharpenFilter',
        'setsar=1',
        'crop=$targetW:$targetH:$cropX:$cropY',
      ].join(',');
    }

    return [
      'scale=$targetW:$targetH:force_original_aspect_ratio=decrease:$_scaleFlags$sharpenFilter',
      'setsar=1',
      'pad=$targetW:$targetH:(ow-iw)/2:(oh-ih)/2:black',
    ].join(',');
  }

  String _buildLetterboxLandscapeFilter(
    _TargetDims dims,
    VideoSourceInfo info,
    StringBuffer debug,
  ) {
    debug.writeln(
      'Letterbox 16:9 target=${dims.width}x${dims.height} src=${info.width}x${info.height}',
    );
    return [
      'scale=${dims.width}:${dims.height}:force_original_aspect_ratio=decrease',
      'pad=${dims.width}:${dims.height}:(ow-iw)/2:(oh-ih)/2:black',
      'setsar=1',
    ].join(',');
  }

  String _buildStandardFilter(
    GamerLayoutConfig? gamerLayout,
    _TargetDims dims,
    VideoSourceInfo info,
    StringBuffer debug,
  ) {
    final gameScale = (gamerLayout?.gameScale ?? 1.0).clamp(0.3, 6.0);
    final gameOffX = (gamerLayout?.gameOffsetX ?? 0.0).clamp(-1.0, 1.0);
    final gameOffY = (gamerLayout?.gameOffsetY ?? 0.0).clamp(-1.0, 1.0);

    debug.writeln(
      'Standard layout scale=${gameScale.toStringAsFixed(3)}, offset=(${gameOffX.toStringAsFixed(3)}, ${gameOffY.toStringAsFixed(3)})',
    );

    return _buildBaseFilter(
      scale: gameScale,
      offX: gameOffX,
      offY: gameOffY,
      targetW: dims.width,
      targetH: dims.height,
      srcW: info.width,
      srcH: info.height,
      sharpen: dims.sharpen,
    );
  }

  /// Sama branch main: scale + crop dinamis ikut track wajah.
  String _buildAutoFocusTrackFilter({
    required List<AutoFocusTrackPoint> track,
    required double focusScale,
    required _TargetDims dims,
    required VideoSourceInfo info,
    required StringBuffer debug,
  }) {
    int evenUp(int value) => value.isEven ? value : value + 1;
    double coverScale(int srcW, int srcH, int targetW, int targetH) {
      final scaleX = targetW / srcW;
      final scaleY = targetH / srcH;
      return math.max(scaleX, scaleY);
    }

    final baseScale =
        coverScale(info.width, info.height, dims.width, dims.height) *
        focusScale.clamp(1.0, 2.35);
    final curW = evenUp(
      (info.width * baseScale).round(),
    ).clamp(2, dims.width * 8).toInt();
    final curH = evenUp(
      (info.height * baseScale).round(),
    ).clamp(2, dims.height * 8).toInt();
    final maxX = math.max(0, curW - dims.width).toInt();
    final maxY = math.max(0, curH - dims.height).toInt();
    final xExpr = maxX == 0
        ? '0'
        : _trackExpression(track, maxX, horizontal: true);
    final yExpr = maxY == 0
        ? '0'
        : _trackExpression(track, maxY, horizontal: false);

    debug.writeln(
      'Auto Focus track: points=${track.length} focusScale=${focusScale.toStringAsFixed(3)} '
      'scaled=${curW}x$curH crop=${dims.width}x${dims.height}',
    );

    return [
      'scale=$curW:$curH:$_scaleFlags',
      'setsar=1',
      "crop=${dims.width}:${dims.height}:x='$xExpr':y='$yExpr'",
    ].join(',');
  }

  bool _trackExpressionFitsAndroid(List<AutoFocusTrackPoint> track) {
    if (track.isEmpty) return true;
    const probeMax = 500;
    final xLen = _trackExpression(track, probeMax, horizontal: true).length;
    final yLen = _trackExpression(track, probeMax, horizontal: false).length;
    return xLen + yLen < 680;
  }

  static const _afMaxConcatSegments = 40;

  /// Geser halus antar sampel wajah — batasi kecepatan pan (bukan lompat instan).
  List<AutoFocusTrackPoint> _smoothTrackForPan(
    List<AutoFocusTrackPoint> track,
    double clipDurationSec, {
    double sampleIntervalSec = 0.2,
    double emaAlpha = 0.18,
    double maxOffsetDeltaPerSec = 0.38,
  }) {
    if (track.isEmpty || clipDurationSec <= 0) return track;

    final samples = <AutoFocusTrackPoint>[];
    for (var t = 0.0; t <= clipDurationSec; t += sampleIntervalSec) {
      samples.add(
        AutoFocusTrackPoint(
          t: t,
          offsetX: _interpTrackOffset(track, t, horizontal: true),
          offsetY: _interpTrackOffset(track, t, horizontal: false),
        ),
      );
    }
    final lastT = track.last.t.clamp(0.0, clipDurationSec);
    if (samples.isEmpty || (samples.last.t - lastT).abs() > 0.05) {
      samples.add(
        AutoFocusTrackPoint(
          t: clipDurationSec,
          offsetX: _interpTrackOffset(track, clipDurationSec, horizontal: true),
          offsetY: _interpTrackOffset(
            track,
            clipDurationSec,
            horizontal: false,
          ),
        ),
      );
    }

    var sx = samples.first.offsetX;
    var sy = samples.first.offsetY;
    final out = <AutoFocusTrackPoint>[
      AutoFocusTrackPoint(t: samples.first.t, offsetX: sx, offsetY: sy),
    ];
    for (var i = 1; i < samples.length; i++) {
      final target = samples[i];
      final dt = math.max(0.001, target.t - out.last.t);
      final maxDelta = maxOffsetDeltaPerSec * dt;
      var tx = emaAlpha * target.offsetX + (1 - emaAlpha) * sx;
      var ty = emaAlpha * target.offsetY + (1 - emaAlpha) * sy;
      tx = sx + (tx - sx).clamp(-maxDelta, maxDelta);
      ty = sy + (ty - sy).clamp(-maxDelta, maxDelta);
      sx = tx;
      sy = ty;
      out.add(AutoFocusTrackPoint(t: target.t, offsetX: sx, offsetY: sy));
    }
    return out;
  }

  double _interpTrackOffset(
    List<AutoFocusTrackPoint> track,
    double timeSec, {
    required bool horizontal,
  }) {
    if (track.isEmpty) return 0;
    if (timeSec <= track.first.t) {
      return horizontal ? track.first.offsetX : track.first.offsetY;
    }
    if (timeSec >= track.last.t) {
      return horizontal ? track.last.offsetX : track.last.offsetY;
    }
    for (var i = 0; i < track.length - 1; i++) {
      final a = track[i];
      final b = track[i + 1];
      if (timeSec < a.t || timeSec > b.t) continue;
      final va = horizontal ? a.offsetX : a.offsetY;
      final vb = horizontal ? b.offsetX : b.offsetY;
      final span = math.max(0.001, b.t - a.t);
      final t = (timeSec - a.t) / span;
      return va + (vb - va) * t;
    }
    return horizontal ? track.last.offsetX : track.last.offsetY;
  }

  List<AutoFocusTrackPoint> _trackForAndroidExpr(
    List<AutoFocusTrackPoint> smoothTrack,
  ) {
    if (smoothTrack.isEmpty) return smoothTrack;
    var n = math.min(100, smoothTrack.length);
    while (n >= 28) {
      final sampled = _subsampleTrackForCrop(smoothTrack, n);
      if (_trackExpressionFitsAndroid(sampled)) return sampled;
      n -= 6;
    }
    return _subsampleTrackForCrop(smoothTrack, 28);
  }

  int _offsetToCropPx(double offset, int maxCrop) {
    if (maxCrop == 0) return 0;
    return ((maxCrop / 2) + (maxCrop / 2) * offset).round().clamp(0, maxCrop);
  }

  List<AutoFocusTrackPoint> _subsampleTrackForCrop(
    List<AutoFocusTrackPoint> track,
    int maxPoints,
  ) {
    if (track.length <= maxPoints) return track;
    if (maxPoints < 2) return [track.first];
    return List<AutoFocusTrackPoint>.generate(maxPoints, (i) {
      final index = (i * (track.length - 1) / (maxPoints - 1)).round();
      return track[index];
    });
  }

  /// Segmen waktu seragam; crop linear mengikuti track yang sudah di-smooth.
  List<_AfCropSegment> _afUniformSmoothSegments({
    required List<AutoFocusTrackPoint> track,
    required double clipDurationSec,
    required int maxX,
    required int maxY,
    required int maxSegments,
    required StringBuffer debug,
  }) {
    if (clipDurationSec <= 0) return const [];
    if (track.isEmpty) {
      return [
        _AfCropSegment(
          t0: 0,
          t1: clipDurationSec,
          cx0: maxX ~/ 2,
          cy0: maxY ~/ 2,
          cx1: maxX ~/ 2,
          cy1: maxY ~/ 2,
        ),
      ];
    }

    final segDur = clipDurationSec / maxSegments;
    final segSec = segDur.clamp(1.8, 4.5);
    final n = math.min(
      maxSegments,
      math.max(1, (clipDurationSec / segSec).ceil()),
    );
    final out = <_AfCropSegment>[];
    for (var i = 0; i < n; i++) {
      final t0 = i * clipDurationSec / n;
      final t1 = i == n - 1 ? clipDurationSec : (i + 1) * clipDurationSec / n;
      out.add(
        _AfCropSegment(
          t0: t0,
          t1: t1,
          cx0: _offsetToCropPx(
            _interpTrackOffset(track, t0, horizontal: true),
            maxX,
          ),
          cy0: _offsetToCropPx(
            _interpTrackOffset(track, t0, horizontal: false),
            maxY,
          ),
          cx1: _offsetToCropPx(
            _interpTrackOffset(track, t1, horizontal: true),
            maxX,
          ),
          cy1: _offsetToCropPx(
            _interpTrackOffset(track, t1, horizontal: false),
            maxY,
          ),
        ),
      );
    }
    debug.writeln(
      'Auto Focus plan: ${out.length} uniform segments (~${segSec.toStringAsFixed(1)}s) '
      'clip ${clipDurationSec.toStringAsFixed(1)}s track=${track.length} pts',
    );
    return out;
  }

  String _afCropAxisExpr(int v0, int v1, double segDur) {
    if (v0 == v1 || segDur < 0.001) return '$v0';
    final delta = v1 - v0;
    return '$v0+($delta)*t/${segDur.toStringAsFixed(3)}';
  }

  /// Android: trim+concat — crop linear per segmen (bukan lompat statis).
  _FilterChainSpec _buildAutoFocusChunkedFilterSpec({
    required String inputLabel,
    required List<AutoFocusTrackPoint> track,
    required double clipDurationSec,
    required double focusScale,
    required _TargetDims dims,
    required VideoSourceInfo info,
    required StringBuffer debug,
    int maxSegments = _afMaxConcatSegments,
  }) {
    int evenUp(int value) => value.isEven ? value : value + 1;
    double coverScale(int srcW, int srcH, int targetW, int targetH) {
      final scaleX = targetW / srcW;
      final scaleY = targetH / srcH;
      return math.max(scaleX, scaleY);
    }

    final baseScale =
        coverScale(info.width, info.height, dims.width, dims.height) *
        focusScale.clamp(1.0, 2.35);
    final curW = evenUp(
      (info.width * baseScale).round(),
    ).clamp(2, dims.width * 8).toInt();
    final curH = evenUp(
      (info.height * baseScale).round(),
    ).clamp(2, dims.height * 8).toInt();
    final maxX = math.max(0, curW - dims.width).toInt();
    final maxY = math.max(0, curH - dims.height).toInt();

    final segments = _afUniformSmoothSegments(
      track: track,
      clipDurationSec: clipDurationSec,
      maxX: maxX,
      maxY: maxY,
      maxSegments: maxSegments,
      debug: debug,
    );
    final n = segments.length.clamp(1, maxSegments);
    final parts = <String>[];
    final labels = <String>[];
    for (var i = 0; i < n; i++) {
      final seg = segments[i];
      final label = '[af_c$i]';
      labels.add(label);
      final segDur = (seg.t1 - seg.t0).clamp(0.001, clipDurationSec);
      final xExpr = _afCropAxisExpr(seg.cx0, seg.cx1, segDur);
      final yExpr = _afCropAxisExpr(seg.cy0, seg.cy1, segDur);
      parts.add(
        '$inputLabel trim=start=${seg.t0.toStringAsFixed(3)}:end=${seg.t1.toStringAsFixed(3)},'
        'setpts=PTS-STARTPTS,scale=$curW:$curH:$_scaleFlags,setsar=1,'
        "crop=${dims.width}:${dims.height}:x='$xExpr':y='$yExpr'$label",
      );
    }
    const outLabel = '[af_out]';
    parts.add('${labels.join('')}concat=n=$n:v=1:a=0$outLabel');
    debug.writeln('Auto Focus chunked: $n segments scaled=${curW}x$curH');
    return _FilterChainSpec(parts: parts, outLabel: outLabel, isComplex: true);
  }

  String _trackExpression(
    List<AutoFocusTrackPoint> track,
    int maxCrop, {
    required bool horizontal,
  }) {
    double valueFor(AutoFocusTrackPoint point) {
      final offset = horizontal ? point.offsetX : point.offsetY;
      return ((maxCrop / 2) + (maxCrop / 2) * offset).clamp(
        0.0,
        maxCrop.toDouble(),
      );
    }

    final points = track.isEmpty
        ? const <AutoFocusTrackPoint>[]
        : track.length <= 140
        ? track
        : List<AutoFocusTrackPoint>.generate(140, (i) {
            final index = (i * (track.length - 1) / 139).round();
            return track[index];
          });
    if (points.isEmpty) return (maxCrop / 2).round().toString();
    if (points.length == 1) return valueFor(points.first).round().toString();

    var expr = valueFor(points.last).toStringAsFixed(2);
    for (var i = points.length - 2; i >= 0; i--) {
      final a = points[i];
      final b = points[i + 1];
      final va = valueFor(a);
      final vb = valueFor(b);
      final span = math.max(0.001, b.t - a.t);
      final interp =
          '(${va.toStringAsFixed(2)}+(${(vb - va).toStringAsFixed(2)})*(t-${a.t.toStringAsFixed(3)})/${span.toStringAsFixed(3)})';
      expr = 'if(lt(t,${b.t.toStringAsFixed(3)}),$interp,$expr)';
    }
    return expr;
  }

  _FilterChainSpec _buildAutoFocusGridFilter({
    required AutoFocusMultiFaceLayout layout,
    required _TargetDims dims,
    required VideoSourceInfo info,
    required StringBuffer debug,
  }) {
    final faces = layout.faces.take(4).toList();
    final count = faces.length;
    final zoom = switch (count) {
      2 => 1.28,
      3 => 1.18,
      _ => 1.14,
    };
    final parts = <String>[
      '[0:v]split=$count${List.generate(count, (i) => '[af$i]').join()}',
    ];

    if (count == 2) {
      final rowHeights = _splitAxis(dims.height, 2);
      for (var i = 0; i < count; i++) {
        parts.add(
          '[af$i]${_facePanelFilter(faces[i], panelW: dims.width, panelH: rowHeights[i], srcW: info.width, srcH: info.height, extraZoom: zoom)}[afp$i]',
        );
      }
      parts.add('[afp0][afp1]vstack=inputs=2[v_out]');
    } else if (count == 3) {
      final rowHeights = _splitAxis(dims.height, 2);
      final topWidths = _splitAxis(dims.width, 2);
      final orderedTop = faces.take(2).toList()
        ..sort((a, b) => a.cx.compareTo(b.cx));
      final bottom = faces.skip(2).first;
      for (var i = 0; i < 2; i++) {
        parts.add(
          '[af$i]${_facePanelFilter(orderedTop[i], panelW: topWidths[i], panelH: rowHeights[0], srcW: info.width, srcH: info.height, extraZoom: zoom)}[aft$i]',
        );
      }
      parts.add(
        '[af2]${_facePanelFilter(bottom, panelW: dims.width, panelH: rowHeights[1], srcW: info.width, srcH: info.height, extraZoom: zoom)}[afb]',
      );
      parts.add('[aft0][aft1]hstack=inputs=2[aftop]');
      parts.add('[aftop][afb]vstack=inputs=2[v_out]');
    } else {
      final rowHeights = _splitAxis(dims.height, 2);
      final colWidths = _splitAxis(dims.width, 2);
      final ordered = [...faces]
        ..sort((a, b) {
          final row = a.cy.compareTo(b.cy);
          return row.abs() > 0.05 ? row : a.cx.compareTo(b.cx);
        });
      for (var i = 0; i < 4; i++) {
        final row = i ~/ 2;
        final col = i % 2;
        parts.add(
          '[af$i]${_facePanelFilter(ordered[i], panelW: colWidths[col], panelH: rowHeights[row], srcW: info.width, srcH: info.height, extraZoom: zoom)}[afp$i]',
        );
      }
      parts.add('[afp0][afp1]hstack=inputs=2[afrow0]');
      parts.add('[afp2][afp3]hstack=inputs=2[afrow1]');
      parts.add('[afrow0][afrow1]vstack=inputs=2[v_out]');
    }

    debug.writeln(
      'Auto Focus grid: faces=$count interval=${layout.start.toStringAsFixed(2)}-${layout.end.toStringAsFixed(2)} zoom=$zoom',
    );
    return _FilterChainSpec(parts: parts, outLabel: '[v_out]', isComplex: true);
  }

  _FilterChainSpec _buildAutoFocusFallbackBlurFilter(
    _TargetDims dims,
    VideoSourceInfo info,
    StringBuffer debug,
  ) {
    int evenUp(int v) => v.isEven ? v : v + 1;
    final square = _evenDown(math.min(dims.width, dims.height));
    final fgScale = math.max(square / info.width, square / info.height);
    final fgW = evenUp(
      (info.width * fgScale).round(),
    ).clamp(square, square * 8).toInt();
    final fgH = evenUp(
      (info.height * fgScale).round(),
    ).clamp(square, square * 8).toInt();
    final fgX = ((fgW - square) / 2).round().clamp(0, fgW - square);
    final fgY = ((fgH - square) / 2).round().clamp(0, fgH - square);
    final overlayX = ((dims.width - square) / 2).round();
    final overlayY = ((dims.height - square) / 2).round();
    final blurSigma = Platform.isAndroid ? _blurSigmaAndroid : 20;

    debug.writeln('Auto Focus fallback: 1:1 blur/center square=$square');
    return _FilterChainSpec(
      parts: [
        '[0:v]split=2[af_fb_fg][af_fb_bg]',
        '[af_fb_bg]scale=${dims.width}:${dims.height}:force_original_aspect_ratio=increase:$_scaleFlags,setsar=1,crop=${dims.width}:${dims.height}:(iw-ow)/2:(ih-oh)/2,gblur=sigma=$blurSigma[af_fb_bgf]',
        '[af_fb_fg]scale=$fgW:$fgH:$_scaleFlags,setsar=1,crop=$square:$square:$fgX:$fgY[af_fb_fgf]',
        '[af_fb_bgf][af_fb_fgf]overlay=x=$overlayX:y=$overlayY[v_out]',
      ],
      outLabel: '[v_out]',
      isComplex: true,
    );
  }

  String _facePanelFilter(
    AutoFocusFaceBox face, {
    required int panelW,
    required int panelH,
    required int srcW,
    required int srcH,
    required double extraZoom,
  }) {
    int evenUp(int v) => v.isEven ? v : v + 1;
    final baseCover = math.max(panelW / srcW, panelH / srcH);
    final faceWidthPxAtCover = math.max(1.0, face.w * srcW * baseCover);
    final faceHeightPxAtCover = math.max(1.0, face.h * srcH * baseCover);
    final desiredFaceFrac = panelH > panelW ? 0.58 : 0.50;
    final faceDrivenZoom = math.max(
      desiredFaceFrac * panelW / faceWidthPxAtCover,
      desiredFaceFrac * 0.82 * panelH / faceHeightPxAtCover,
    );
    final cover =
        baseCover * math.max(extraZoom, faceDrivenZoom.clamp(1.0, 3.2));
    final scaledW = evenUp(
      (srcW * cover).round(),
    ).clamp(panelW, panelW * 8).toInt();
    final scaledH = evenUp(
      (srcH * cover).round(),
    ).clamp(panelH, panelH * 8).toInt();
    if (scaledW >= panelW && scaledH >= panelH) {
      final faceX = face.cx * scaledW;
      final faceY = face.cy * scaledH;
      final x = (faceX - panelW / 2)
          .clamp(0.0, (scaledW - panelW).toDouble())
          .round();
      final targetY = panelH * (panelH > panelW ? 0.42 : 0.46);
      final y = (faceY - targetY)
          .clamp(0.0, (scaledH - panelH).toDouble())
          .round();
      return 'scale=$scaledW:$scaledH:$_scaleFlags,setsar=1,crop=$panelW:$panelH:$x:$y';
    }
    return 'scale=$panelW:$panelH:force_original_aspect_ratio=decrease:$_scaleFlags,setsar=1,pad=$panelW:$panelH:(ow-iw)/2:(oh-ih)/2:black';
  }

  int _evenDown(int value) => value.isEven ? value : value - 1;

  /// Bagi sumbu jadi [parts] segmen; total semua segmen = [total] persis.
  List<int> _splitAxis(int total, int parts) {
    final sizes = List<int>.filled(parts, total ~/ parts);
    var remainder = total - sizes.fold<int>(0, (sum, v) => sum + v);
    for (var i = 0; i < parts && remainder > 0; i++) {
      sizes[i]++;
      remainder--;
    }
    return sizes;
  }

  _FilterChainSpec _buildStandardBlurFilter(
    GamerLayoutConfig? gamerLayout,
    _TargetDims dims,
    VideoSourceInfo info,
    StringBuffer debug,
  ) {
    final gameScale = (gamerLayout?.gameScale ?? 1.0).clamp(0.3, 6.0);
    final gameOffX = (gamerLayout?.gameOffsetX ?? 0.0).clamp(-1.0, 1.0);
    final gameOffY = (gamerLayout?.gameOffsetY ?? 0.0).clamp(-1.0, 1.0);

    // Standard blur mode: fg pakai contain (bukan cover) supaya blur bg terlihat
    // di sisi letterbox. _buildBlurPanelFilter kalikan scale dengan coverScale
    // untuk fg, jadi kita hitung rasio contain/cover untuk membatalkan cover.
    final srcW = info.width.toDouble();
    final srcH = info.height.toDouble();
    final dstW = dims.width.toDouble();
    final dstH = dims.height.toDouble();
    final coverS = math.max(dstW / srcW, dstH / srcH);
    final containS = math.min(dstW / srcW, dstH / srcH);
    final fgEffectiveScale = gameScale * containS / coverS;

    debug.writeln(
      'Standard layout blur fill scale=${gameScale.toStringAsFixed(3)} fgEff=${fgEffectiveScale.toStringAsFixed(3)}, offset=(${gameOffX.toStringAsFixed(3)}, ${gameOffY.toStringAsFixed(3)})',
    );
    return _buildBlurPanelFilter(
      inputLabel: '[0:v]',
      outLabel: '[v_out]',
      blurLabelPrefix: 'std',
      scale: fgEffectiveScale,
      offX: gameOffX,
      offY: gameOffY,
      targetW: dims.width,
      targetH: dims.height,
      srcW: info.width,
      srcH: info.height,
      sharpen: dims.sharpen,
    );
  }

  _FilterChainSpec _buildGamerSplitFilter(
    GamerLayoutConfig? gamerLayout,
    _TargetDims dims,
    VideoSourceInfo info,
    VideoSourceInfo? secondaryInfo,
    StringBuffer debug,
  ) {
    int even(int v) => v.isEven ? v : v - 1;
    final gameScale = (gamerLayout?.gameScale ?? 1.0).clamp(0.3, 6.0);
    final gameOffX = (gamerLayout?.gameOffsetX ?? 0.0).clamp(-5.0, 5.0);
    final gameOffY = (gamerLayout?.gameOffsetY ?? 0.0).clamp(-5.0, 5.0);
    final faceScale = (gamerLayout?.faceScale ?? 1.0).clamp(0.3, 6.0);
    final faceOffX = (gamerLayout?.faceX ?? 0.0).clamp(-5.0, 5.0);
    final faceOffY = (gamerLayout?.faceY ?? 0.0).clamp(-5.0, 5.0);
    final splitFrac = (gamerLayout?.splitFraction ?? 0.5).clamp(0.2, 0.8);
    final backgroundFill = gamerLayout?.backgroundFill ?? BackgroundFill.black;
    final topHeight = even((dims.height * splitFrac).round());
    final bottomHeight = even(dims.height - topHeight);
    final bottomInfo =
        gamerLayout?.mode == LayoutMode.dualSplit && secondaryInfo != null
        ? secondaryInfo
        : info;
    // Always use [v_bot] — both split paths produce this label:
    //  - gamer split: '[0:v]split=2[v_top][v_bot]'
    //  - dual split:  '[1:v]setpts=PTS-STARTPTS[v_bot]'
    // Using '[1:v]' directly here would re-consume an already-used stream and crash FFmpeg.
    const bottomInput = '[v_bot]';

    debug.writeln(
      '${gamerLayout?.mode == LayoutMode.dualSplit ? 'Dual split' : 'Gamer split'}: '
      'split=${splitFrac.toStringAsFixed(3)} bg=${backgroundFill.name}',
    );

    final parts = <String>[
      if (gamerLayout?.mode == LayoutMode.dualSplit &&
          secondaryInfo != null) ...[
        '[0:v]setpts=PTS-STARTPTS[v_top]',
        '[1:v]setpts=PTS-STARTPTS[v_bot]',
      ] else
        '[0:v]split=2[v_top][v_bot]',
    ];
    if (backgroundFill == BackgroundFill.blur) {
      parts.addAll(
        _buildBlurPanelFilter(
          inputLabel: '[v_top]',
          outLabel: '[face]',
          blurLabelPrefix: 'face',
          scale: faceScale,
          offX: faceOffX,
          offY: faceOffY,
          targetW: dims.width,
          targetH: topHeight,
          srcW: info.width,
          srcH: info.height,
          sharpen: dims.sharpen,
        ).parts,
      );
      parts.addAll(
        _buildBlurPanelFilter(
          inputLabel: bottomInput,
          outLabel: '[game]',
          blurLabelPrefix: 'game',
          scale: gameScale,
          offX: gameOffX,
          offY: gameOffY,
          targetW: dims.width,
          targetH: bottomHeight,
          srcW: bottomInfo.width,
          srcH: bottomInfo.height,
          sharpen: dims.sharpen,
        ).parts,
      );
    } else {
      final faceFilter = _buildBaseFilter(
        scale: faceScale,
        offX: faceOffX,
        offY: faceOffY,
        targetW: dims.width,
        targetH: topHeight,
        srcW: info.width,
        srcH: info.height,
        sharpen: dims.sharpen,
      );
      final gameFilter = _buildBaseFilter(
        scale: gameScale,
        offX: gameOffX,
        offY: gameOffY,
        targetW: dims.width,
        targetH: bottomHeight,
        srcW: bottomInfo.width,
        srcH: bottomInfo.height,
        sharpen: dims.sharpen,
      );
      parts.addAll([
        '[v_top]$faceFilter[face]',
        '$bottomInput$gameFilter[game]',
      ]);
    }
    parts.add('[face][game]vstack=inputs=2[v_out]');

    return _FilterChainSpec(parts: parts, outLabel: '[v_out]', isComplex: true);
  }

  _FilterChainSpec _buildBlurPanelFilter({
    required String inputLabel,
    required String outLabel,
    required String blurLabelPrefix,
    required double scale,
    required double offX,
    required double offY,
    required int targetW,
    required int targetH,
    required int srcW,
    required int srcH,
    required bool sharpen,
  }) {
    int evenUp(int v) => v.isEven ? v : v + 1;

    double coverScale(int sourceW, int sourceH, int destW, int destH) {
      final scaleX = destW / sourceW;
      final scaleY = destH / sourceH;
      return math.max(scaleX, scaleY);
    }

    // fg juga pakai coverScale sebagai base (sama dengan _buildBaseFilter dan preview FittedBox.cover)
    final fgScale = coverScale(srcW, srcH, targetW, targetH) * scale;
    final fgW = evenUp((srcW * fgScale).round()).clamp(2, targetW * 8);
    final fgH = evenUp((srcH * fgScale).round()).clamp(2, targetH * 8);
    // Arah offset sama dengan _buildBaseFilter: offX positif = konten geser kanan
    // overlay x: posisi kiri fg dalam composite. Semakin besar x → fg geser kanan → lihat sisi kiri
    final xBase = (((targetW - fgW) / 2) + (targetW * offX)).toDouble();
    final yBase = (((targetH - fgH) / 2) + (targetH * offY)).toDouble();
    final x =
        (fgW <= targetW
                ? xBase.clamp(0.0, (targetW - fgW).toDouble())
                : xBase.clamp((targetW - fgW).toDouble(), 0.0))
            .round();
    final y =
        (fgH <= targetH
                ? yBase.clamp(0.0, (targetH - fgH).toDouble())
                : yBase.clamp((targetH - fgH).toDouble(), 0.0))
            .round();
    const sharpenFilter = '';
    final blurSigma = Platform.isAndroid ? _blurSigmaAndroid : 20;

    return _FilterChainSpec(
      parts: [
        '${inputLabel}split=2[${blurLabelPrefix}_fg][${blurLabelPrefix}_bg]',
        '[${blurLabelPrefix}_bg]scale=$targetW:$targetH:force_original_aspect_ratio=increase:$_scaleFlags$sharpenFilter,setsar=1,crop=$targetW:$targetH:(iw-ow)/2:(ih-oh)/2,gblur=sigma=$blurSigma[${blurLabelPrefix}_bgf]',
        '[${blurLabelPrefix}_fg]scale=$fgW:$fgH:$_scaleFlags$sharpenFilter,setsar=1[${blurLabelPrefix}_fgf]',
        '[${blurLabelPrefix}_bgf][${blurLabelPrefix}_fgf]overlay=x=$x:y=$y$outLabel',
      ],
      outLabel: outLabel,
      isComplex: true,
    );
  }

  _FilterChainSpec _buildSubtitleFilter({
    required String currentLabel,
    required File tempSubtitleFile,
    required _TargetDims dims,
    required StringBuffer debug,
  }) {
    final escapedPath = _escapeFilterPath(tempSubtitleFile.path);
    debug.writeln('Subtitle render size ref: ${dims.width}x${dims.height}');
    debug.writeln(
      'Subtitle filter: subtitles=filename=$escapedPath (fontconfig)',
    );
    final filter = 'subtitles=filename=$escapedPath';

    debug.writeln('Subtitle filter: $filter');

    const outLabel = '[subbed]';
    return _FilterChainSpec(
      filterPart: '$currentLabel$filter$outLabel',
      outLabel: outLabel,
      isComplex: true,
    );
  }

  _FilterChainSpec _buildOverlayTextImageFilter({
    required String currentLabel,
    required String textInputLabel,
    required OverlayConfig overlay,
    required Duration segmentDuration,
    required Duration segmentStart,
    required StringBuffer debug,
  }) {
    final timing = _overlayTimingSpec(
      overlay: overlay,
      segmentStart: segmentStart,
      segmentDuration: segmentDuration,
    );
    debug.writeln(
      'Overlay text (raw): timing=${timing.enableExpr} op=${overlay.textOpacity.toStringAsFixed(3)}',
    );
    const outLabel = '[texted]';
    return _FilterChainSpec(
      filterPart:
          '$currentLabel$textInputLabel overlay=0:0:enable=${timing.enableExpr}:format=auto$_overlayRepeat$outLabel',
      outLabel: outLabel,
      isComplex: true,
    );
  }

  _FilterChainSpec _buildOverlayImageFilter({
    required String currentLabel,
    required String imageInputLabel,
    required OverlayConfig overlay,
    required _TargetDims dims,
    required StringBuffer debug,
  }) {
    final widthPx = (overlay.width.clamp(0.05, 1.0) * dims.width).round();
    final posX = (overlay.posX.clamp(0.0, 1.0) * dims.width).toStringAsFixed(3);
    final posY = (overlay.posY.clamp(0.0, 1.0) * dims.height).toStringAsFixed(
      3,
    );
    final opacity = overlay.imageOpacity.clamp(0.0, 1.0).toStringAsFixed(3);

    // Jangan pakai movie= PNG — build FFmpeg Android tidak punya decoder png.
    final parts = [
      '$imageInputLabel format=rgba,scale=$widthPx:-1[logo]',
      '[logo]colorchannelmixer=aa=$opacity[logo_a]',
      '$currentLabel[logo_a]overlay=x=$posX:y=$posY:format=auto$_overlayRepeat[out_logo]',
    ];

    debug.writeln('Overlay image: w=$widthPx pos=($posX,$posY) op=$opacity');

    return _FilterChainSpec(
      parts: parts,
      outLabel: '[out_logo]',
      isComplex: true,
    );
  }

  /// Path untuk filtergraph (bukan shell): kutip tunggal, escape ' di dalam path.
  String _escapeFilterPath(String path) {
    final normalized = path.replaceAll(r'\', '/');
    final escaped = normalized.replaceAll("'", r"'\''");
    return "'$escaped'";
  }

  /// Buang chain kosong / semicolon ekor — memicu SIGSEGV di init_complex_filtergraph.
  String _normalizeFilterGraph(String graph) {
    final parts = graph
        .split(';')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty);
    return parts.join(';');
  }

  /// Satu argumen graph via executeWithArguments — aman dari argv splitting;
  /// -filter_complex_script memicu crash libavfilter di ffmpeg-kit Android.
  void _appendFilterComplex(List<String> cmd, String graph) {
    final normalized = _normalizeFilterGraph(graph);
    if (normalized.isEmpty) return;
    cmd.addAll(['-filter_complex', normalized]);
  }

  bool _isHardwareVideoEncoder(String encoder) => encoder == 'h264_mediacodec';

  static const _overlayRepeat = ':eof_action=repeat';

  String _appendWatermarkOverlay({
    required String graph,
    required String videoOutLabel,
    required String watermarkInputLabel,
  }) {
    const out = 'kl_wm';
    return '$graph;[$videoOutLabel]$watermarkInputLabel'
        'overlay=(W-w)/2:(H-h)/2$_overlayRepeat[$out]';
  }

  List<String> _rawRgbaInputArgs(_OverlayRawInput raw) => [
    '-f',
    'rawvideo',
    '-pix_fmt',
    'rgba',
    '-s',
    '${raw.width}x${raw.height}',
    '-i',
    raw.file.path,
  ];

  bool _usesAvc1Tag(String encoder) =>
      encoder == 'libx264' || encoder == 'h264' || encoder == 'h264_mediacodec';

  List<String> _transcodeEncoders({required bool preferHardware}) {
    if (Platform.isAndroid) {
      // full-gpl patch (tool/patch_ffmpeg_gpl_libs.ps1); h264_mediacodec tidak ada di AAR itu.
      return const ['libx264'];
    }
    return [preferHardware ? 'libx264' : 'mpeg4'];
  }

  /// Watermark via raw RGBA — FFmpeg Android tidak punya decoder PNG / filter drawtext.
  Future<_OverlayRawInput> _createWatermarkRaw(int maxWidthPx) async {
    final fontSize = (maxWidthPx * 0.12).clamp(24.0, 80.0);
    const label = 'Klippod';
    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w900,
          letterSpacing: 4,
          color: Colors.white.withValues(alpha: 0.18),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    const pad = 8.0;
    final w = math.max(32, textPainter.width.ceil() + pad * 2).round();
    final h = math.max(16, textPainter.height.ceil() + pad * 2).round();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    textPainter.paint(canvas, Offset(pad, pad));
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (data == null) throw Exception('Gagal render watermark.');
    final out = File(
      '${(await getTemporaryDirectory()).path}/klippod_wm_${DateTime.now().microsecondsSinceEpoch}.rgba',
    );
    await out.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return _OverlayRawInput(file: out, width: w, height: h);
  }

  Future<_OverlayRawInput> _encodeOverlayTextRaw({
    required OverlayConfig overlay,
    required _TargetDims dims,
  }) async {
    final template = overlayTextTemplateSpec(overlay.textTemplate);
    final baseText = overlay.text?.trim().isNotEmpty == true
        ? overlay.text!.trim()
        : template.sample;
    final normalizedText = template.uppercase
        ? baseText.toUpperCase()
        : baseText;
    final wrapped = SubtitleSegmenter.segment(normalizedText, maxLines: 2);
    final displayText = wrapped.isEmpty ? normalizedText : wrapped.join('\n');
    final opacity = overlay.textOpacity.clamp(0.0, 1.0);
    final fontSize = (dims.width * overlay.textWidth.clamp(0.2, 1.0) * 0.08)
        .clamp(18.0, 64.0);
    final padH = template.useSolidBox ? 10.0 : 0.0;
    final padV = template.useSolidBox ? 8.0 : 0.0;

    final maxTextWidth = dims.width * overlay.textWidth.clamp(0.2, 1.0) * 0.95;
    final fillStyle = TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w700,
      color: template.textColor.withValues(alpha: opacity),
    );
    final strokeWidth = template.useGlow ? 3.0 : 1.4;
    final strokeStyle = fillStyle.copyWith(
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..color = template.strokeColor.withValues(alpha: opacity),
      color: null,
      shadows: null,
    );

    final lines = displayText.split('\n');
    double longestLineWidth = 0;
    for (final line in lines) {
      final linePainter = TextPainter(
        text: TextSpan(text: line, style: fillStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: maxTextWidth);
      longestLineWidth = math.max(longestLineWidth, linePainter.width);
    }

    final textPainter = TextPainter(
      text: TextSpan(text: displayText, style: fillStyle),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 3,
    )..layout(maxWidth: maxTextWidth);

    final contentW = longestLineWidth;
    final contentH = textPainter.height;
    final boxW = contentW + padH * 2;
    final boxH = contentH + padV * 2;
    final anchorX = (overlay.textPosX.clamp(0.0, 1.0) * dims.width) - padH;
    final anchorY = (overlay.textPosY.clamp(0.0, 1.0) * dims.height) - padV;

    final strokePainter = TextPainter(
      text: TextSpan(text: displayText, style: strokeStyle),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 3,
    )..layout(maxWidth: maxTextWidth);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, dims.width.toDouble(), dims.height.toDouble()),
    );
    if (template.useSolidBox) {
      final rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(anchorX, anchorY, boxW, boxH),
        const Radius.circular(6),
      );
      canvas.drawRRect(
        rrect,
        Paint()..color = template.backgroundColor.withValues(alpha: opacity),
      );
    }
    final textOffset = Offset(
      anchorX + padH + (contentW - textPainter.width) / 2,
      anchorY + padV,
    );
    strokePainter.paint(canvas, textOffset);
    textPainter.paint(canvas, textOffset);

    final picture = recorder.endRecording();
    final image = await picture.toImage(dims.width, dims.height);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (data == null) throw Exception('Gagal render overlay teks.');
    final out = File(
      '${(await getTemporaryDirectory()).path}/klippod_ot_${DateTime.now().microsecondsSinceEpoch}.rgba',
    );
    await out.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return _OverlayRawInput(file: out, width: dims.width, height: dims.height);
  }

  _OverlayTimingSpec _overlayTimingSpec({
    required OverlayConfig overlay,
    required Duration segmentStart,
    required Duration segmentDuration,
  }) {
    if (overlay.textShowFullDuration) {
      return const _OverlayTimingSpec(
        // Koma dalam between() harus di-escape di dalam filtergraph.
        enableExpr: r'between(t\,0\,1e9)',
        alphaExpr: '1',
      );
    }
    final totalMs = segmentDuration.inMilliseconds.toDouble();
    final relativeStart = ((overlay.textStart ?? Duration.zero) - segmentStart)
        .inMilliseconds
        .clamp(0, totalMs.toInt())
        .toDouble();
    final relativeEnd = ((overlay.textEnd ?? segmentDuration) - segmentStart)
        .inMilliseconds
        .clamp(0, totalMs.toInt())
        .toDouble();
    final startSec = relativeStart / 1000.0;
    final endSec = relativeEnd / 1000.0;
    if (endSec <= startSec) {
      return const _OverlayTimingSpec(
        enableExpr: r'between(t\,99999\,100000)',
        alphaExpr: '0',
      );
    }
    final entryEnd = (startSec + 0.35).toStringAsFixed(3);
    final start = startSec.toStringAsFixed(3);
    final end = endSec.toStringAsFixed(3);
    final template = overlayTextTemplateSpec(overlay.textTemplate);
    final alphaExpr =
        'if(lt(t\\,$start)\\,0\\,if(lt(t\\,$entryEnd)\\,(t-$start)/0.35\\,1))';
    final yExpr = template.animation == OverlayTextAnimation.slideUp
        ? '${(overlay.textPosY.clamp(0.0, 1.0) * 1).toStringAsFixed(3)}*h + if(lt(t\\,$entryEnd)\\,(1-(t-$start)/0.35)*18\\,0)'
        : null;
    return _OverlayTimingSpec(
      enableExpr: 'between(t\\,$start\\,$end)',
      alphaExpr: alphaExpr,
      yExpr: yExpr,
    );
  }

  Future<VideoSourceInfo> probeLocalFile(File file) => _probeFile(file);

  Future<VideoSourceInfo> useLocalSource(File file) async {
    if (!file.existsSync()) {
      throw Exception('File video tidak ditemukan.');
    }
    if (_source?.path == file.path && _info != null) {
      return _info!;
    }
    final probed = await _probeFile(file);
    _source = file;
    _info = probed;
    final safe = await _ensureDecodableSource(file, probed);
    _source = safe.$1;
    _info = safe.$2;
    return _info!;
  }

  Future<File> cachePickedFile(PlatformFile picked) async {
    final dir = await getApplicationSupportDirectory();
    final cacheDir = Directory(p.join(dir.path, 'sources'));
    await cacheDir.create(recursive: true);
    final ext = p.extension(picked.name);
    final safeExt = ext.isEmpty ? '.mp4' : ext;
    final target = File(
      '${cacheDir.path}/klippod_src_${DateTime.now().millisecondsSinceEpoch}$safeExt',
    );
    if (picked.path != null) {
      final src = File(picked.path!);
      if (!await src.exists()) {
        throw Exception('File sumber tidak ditemukan.');
      }
      return src.copy(target.path);
    }
    if (picked.readStream != null) {
      final sink = target.openWrite();
      await picked.readStream!.pipe(sink);
      return target;
    }
    if (picked.bytes != null) {
      await target.writeAsBytes(picked.bytes!, flush: true);
      return target;
    }
    throw Exception('File tidak bisa diakses dari picker.');
  }

  Future<File> cacheOverlayImage(PlatformFile picked) async {
    final dir = await getApplicationSupportDirectory();
    final cacheDir = Directory(p.join(dir.path, 'overlays'));
    await cacheDir.create(recursive: true);
    final ext = p.extension(picked.name);
    final safeExt = ext.isEmpty ? '.png' : ext;
    final target = File(
      '${cacheDir.path}/klippod_overlay_${DateTime.now().millisecondsSinceEpoch}$safeExt',
    );
    if (picked.path != null) {
      final src = File(picked.path!);
      if (!await src.exists()) {
        throw Exception('File gambar tidak ditemukan.');
      }
      return src.copy(target.path);
    }
    if (picked.readStream != null) {
      final sink = target.openWrite();
      await picked.readStream!.pipe(sink);
      return target;
    }
    if (picked.bytes != null) {
      await target.writeAsBytes(picked.bytes!, flush: true);
      return target;
    }
    throw Exception('File tidak bisa diakses dari picker.');
  }

  Future<File> extractAudioSegment(
    File source, {
    Duration? start,
    Duration? duration,
    bool mono16k = false,

    /// PCM WAV 16k mono — untuk Whisper lokal (hindari m4a→wav bolak-balik).
    bool asWavPcm = false,
  }) async {
    if (!await source.exists()) {
      throw Exception('Sumber video tidak ditemukan untuk ekstrak audio.');
    }
    final dir = await getTemporaryDirectory();
    final ext = asWavPcm ? 'wav' : 'm4a';
    final output = File(
      '${dir.path}/klippod_audio_${DateTime.now().millisecondsSinceEpoch}.$ext',
    );
    try {
      // `-ss` setelah `-i` = seek akurat (penting sync subtitle ASR).
      String sec(Duration d) => (d.inMilliseconds / 1000.0).toStringAsFixed(3);
      final args = <String>[
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-i',
        source.path,
        if (start != null) ...['-ss', sec(start)],
        if (duration != null) ...['-t', sec(duration)],
        '-vn',
        '-ac',
        (mono16k || asWavPcm) ? '1' : '2',
        '-ar',
        (mono16k || asWavPcm) ? '16000' : '44100',
        if (asWavPcm) ...[
          '-c:a',
          'pcm_s16le',
        ] else ...[
          '-b:a',
          mono16k ? '64k' : '160k',
        ],
        output.path,
      ];
      final session = await FFmpegKit.executeWithArguments(args);
      final rc = await session.getReturnCode();
      if (rc == null || !rc.isValueSuccess()) {
        final logs = (await session.getLogs())
            .map((l) => l.getMessage())
            .join('\n');
        throw Exception('Gagal ekstrak audio: ${rc?.getValue() ?? 0} | $logs');
      }
      return output;
    } catch (e) {
      if (await output.exists()) {
        await output.delete();
      }
      rethrow;
    }
  }

  /// WAV PCM 16k mono untuk Whisper lokal (hindari FFmpeg bawaan whisper_ggml).
  Future<File> convertAudioToWav16kMono(File source) async {
    if (!await source.exists()) {
      throw Exception('File audio tidak ditemukan.');
    }
    final lower = source.path.toLowerCase();
    if (lower.endsWith('.wav')) return source;
    final dir = await getTemporaryDirectory();
    final output = File(
      '${dir.path}/klippod_wav_${DateTime.now().millisecondsSinceEpoch}.wav',
    );
    try {
      final args = <String>[
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-i',
        source.path,
        '-vn',
        '-ac',
        '1',
        '-ar',
        '16000',
        '-c:a',
        'pcm_s16le',
        output.path,
      ];
      final session = await FFmpegKit.executeWithArguments(args);
      final rc = await session.getReturnCode();
      if (rc == null || !rc.isValueSuccess()) {
        final logs = (await session.getLogs())
            .map((l) => l.getMessage())
            .join('\n');
        throw Exception('Gagal konversi WAV: ${rc?.getValue() ?? 0} | $logs');
      }
      return output;
    } catch (e) {
      if (await output.exists()) {
        await output.delete();
      }
      rethrow;
    }
  }

  /// WAV/PCM → M4A (AAC) + padding singkat di ujung.
  /// WhatsApp sering memotong akhir file WAV mentah; M4A lebih aman untuk share.
  Future<File> convertAudioToShareableM4a(
    File source, {
    double padSeconds = 0.45,
  }) async {
    if (!await source.exists()) {
      throw Exception('File audio tidak ditemukan.');
    }
    final dir = await getTemporaryDirectory();
    final output = File(
      '${dir.path}/klippod_share_${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    try {
      final args = <String>[
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-i',
        source.path,
        '-af',
        'apad=pad_dur=${padSeconds.toStringAsFixed(2)}',
        '-c:a',
        'aac',
        '-b:a',
        '128k',
        '-movflags',
        '+faststart',
        output.path,
      ];
      final session = await FFmpegKit.executeWithArguments(args);
      final rc = await session.getReturnCode();
      if (rc == null || !rc.isValueSuccess()) {
        final logs = (await session.getLogs())
            .map((l) => l.getMessage())
            .join('\n');
        throw Exception(
          'Gagal convert audio share: ${rc?.getValue() ?? 0} | $logs',
        );
      }
      return output;
    } catch (e) {
      if (await output.exists()) {
        await output.delete();
      }
      rethrow;
    }
  }

  Future<(File, String)> renderClip({
    required File source,
    File? secondarySource,
    VideoSourceInfo? sourceInfo,
    VideoSourceInfo? secondarySourceInfo,
    required ClipSegment segment,
    required RatioOption ratio,
    RenderQuality quality = RenderQuality.standard,
    required bool subtitles,
    SubtitleStyle? subtitleStyle,
    List<SubtitleCue>? subtitleCues,
    OverlayConfig? overlay,
    OverlayConfig? titleCardOverlay,
    GamerLayoutConfig? gamerLayout,
    void Function(double progress, String phase)? onProgress,
    bool addWatermark = false,
  }) async {
    _cancelRequested = false;
    final info = sourceInfo ?? _info ?? await useLocalSource(source);
    final safe = await _ensureDecodableSource(source, info);
    final safeInfo = safe.$2;
    if (safeInfo.width <= 0 || safeInfo.height <= 0) {
      throw Exception(
        'Metadata video tidak valid (lebar/tinggi 0). '
        'Coba pilih ulang atau re-encode videonya.',
      );
    }

    final isAv1 = (safeInfo.codecName ?? '').toLowerCase().contains('av1');
    final isSub1080 =
        safeInfo.width <= 1080 && safeInfo.height <= 1080 && !isAv1;
    final needsLayoutFilter =
        ratio != RatioOption.original ||
        (subtitles && (subtitleCues?.isNotEmpty ?? false)) ||
        overlay?.enabled == true ||
        (titleCardOverlay?.enabled == true &&
            (titleCardOverlay?.text?.trim().isNotEmpty ?? false)) ||
        gamerLayout?.autoFocusEnabled == true ||
        gamerLayout?.mode == LayoutMode.gamerSplit ||
        gamerLayout?.mode == LayoutMode.dualSplit;
    final needsFilter = needsLayoutFilter || addWatermark;
    final watermarkOnly = addWatermark && !needsLayoutFilter;

    // Tanpa filter (trim-only): stream copy — jauh lebih cepat.
    if (!needsFilter) {
      final file = await _renderByCopying(safe.$1, segment, onProgress);
      return (file, '');
    }

    final preferHardware = !isSub1080;
    File? tempSubtitleFile;
    String? subtitleBurnMode;
    final prevFilterQuality = _activeFilterQuality;
    _activeFilterQuality = quality;

    try {
      final renderDims = watermarkOnly
          ? _sourcePreserveDims(safeInfo, quality)
          : _targetDims(info, ratio, quality);
      final segmentDuration =
          (segment.end ?? Duration.zero) - (segment.start ?? Duration.zero);
      var assDialogueCount = 0;
      List<SubtitleCue>? cuesForAss = subtitleCues;
      if (subtitles &&
          (subtitleCues?.isNotEmpty ?? false) &&
          subtitleStyle != null) {
        subtitleBurnMode = await _resolveSubtitleBurnMode();
        await getFontPath();
        final burnFonts = await _prepareSubtitleBurnFonts(
          subtitleStyle.fontKey,
        );
        if (segmentDuration > Duration.zero && subtitleCues != null) {
          cuesForAss = _normalizeSubtitleCuesForRender(
            subtitleCues,
            segStart: segment.start ?? Duration.zero,
            clipLen: segmentDuration,
          );
        }
        var assBundle = _generateAssWithPos(
          cues: cuesForAss,
          style: subtitleStyle,
          assFontName: burnFonts.assFontName,
          totalDuration: segmentDuration > Duration.zero
              ? segmentDuration
              : const Duration(seconds: 10),
          posX: (renderDims.width / 2).round(),
          posY:
              (normalizeSubtitleOffset(subtitleStyle.verticalOffset) *
                      renderDims.height)
                  .round(),
          playResX: renderDims.width,
          playResY: renderDims.height,
        );
        assDialogueCount = assBundle.dialogueCount;
        if (assDialogueCount == 0 &&
            cuesForAss != null &&
            cuesForAss.isNotEmpty &&
            subtitleStyle.captionStyle != SubtitleCaptionStyle.basic) {
          final retry = _generateAssWithPos(
            cues: cuesForAss,
            style: subtitleStyle.copyWith(
              captionStyle: SubtitleCaptionStyle.basic,
            ),
            assFontName: _subtitleFontName(SubtitleFontKey.arial),
            totalDuration: segmentDuration > Duration.zero
                ? segmentDuration
                : const Duration(seconds: 10),
            posX: (renderDims.width / 2).round(),
            posY:
                (normalizeSubtitleOffset(subtitleStyle.verticalOffset) *
                        renderDims.height)
                    .round(),
            playResX: renderDims.width,
            playResY: renderDims.height,
          );
          assBundle = retry;
          assDialogueCount = retry.dialogueCount;
        }
        if (assDialogueCount == 0) {
          throw Exception(
            'Subtitle ASS kosong (${cuesForAss?.length ?? 0} cue). '
            'Coba ganti style ke Basic.',
          );
        }
        final assDir = Directory(burnFonts.fontsDir);
        tempSubtitleFile = File('${assDir.path}/klippod_sub.ass');
        if (await tempSubtitleFile.exists()) {
          await tempSubtitleFile.delete();
        }
        await tempSubtitleFile.writeAsBytes(
          utf8.encode('\uFEFF${assBundle.content}'),
          flush: true,
        );
      }

      if (_cancelRequested) {
        throw Exception('Render dibatalkan.');
      }

      AutoFocusResult? autoFocus;
      if (ratio == RatioOption.portrait916 &&
          gamerLayout?.autoFocusEnabled == true &&
          (gamerLayout?.mode ?? LayoutMode.standard) == LayoutMode.standard) {
        final mem = await DeviceMemory.query();
        if (mem != null && mem.autoFocusNotRecommended) {
          debugPrint(
            'Auto Focus dilewati: RAM perangkat rendah (${mem.summary}).',
          );
        } else {
          final analyzer = AutoFocusAnalyzer(lowRamMode: mem?.isTight == true);
          try {
            final start =
                (segment.start ?? Duration.zero).inMilliseconds / 1000.0;
            final end =
                (segment.end ??
                        (segment.start ?? Duration.zero) +
                            const Duration(seconds: 1))
                    .inMilliseconds /
                1000.0;
            autoFocus = await analyzer.analyze(
              source: safe.$1,
              startSec: start,
              endSec: end,
              sourceWidth: safeInfo.width,
              sourceHeight: safeInfo.height,
            );
          } catch (e) {
            debugPrint('Auto Focus gagal (lanjut tanpa AF): $e');
            autoFocus = null;
          } finally {
            try {
              await analyzer.close();
            } catch (_) {}
          }
        }
      }

      if (_cancelRequested) {
        throw Exception('Render dibatalkan.');
      }

      // Android: pass2 hanya jika graph kompleks; template portrait sederhana = satu pass.
      final subtitleTwoPass =
          Platform.isAndroid &&
          tempSubtitleFile != null &&
          _needsSubtitleTwoPass(
            overlay: overlay,
            titleCardOverlay: titleCardOverlay,
            gamerLayout: gamerLayout,
            hasAutoFocus: autoFocus != null,
          );
      Future<(File, String)> runTranscode({
        bool deferSubtitleBurn = false,
        void Function(double encodeFraction, String phase)? onProgress,
      }) => _renderByTranscoding(
        source: safe.$1,
        secondarySource: secondarySource,
        segment: segment,
        ratio: ratio,
        quality: quality,
        renderDims: renderDims,
        subtitles: subtitles,
        subtitleCues: cuesForAss ?? subtitleCues,
        tempSubtitleFile: tempSubtitleFile,
        subtitleStyle: subtitleStyle,
        overlay: overlay,
        titleCardOverlay: titleCardOverlay,
        gamerLayout: gamerLayout,
        info: safeInfo,
        secondarySourceInfo: secondarySourceInfo,
        autoFocus: autoFocus,
        onProgress: onProgress,
        preferHardware: preferHardware,
        addWatermark: addWatermark,
        watermarkOnly: watermarkOnly,
        subtitleBurnMode: subtitleBurnMode,
        deferSubtitleBurn: deferSubtitleBurn,
      );

      void reportProgress(double encodeFraction, String phase) {
        // Satu pass: 6%–94%. Dua pass: encode 6%–82%, burn 82%–94%.
        final mapped = subtitleTwoPass
            ? 0.06 + encodeFraction * 0.76
            : 0.06 + encodeFraction * 0.88;
        onProgress?.call(
          mapped.clamp(0.06, subtitleTwoPass ? 0.82 : 0.94),
          phase,
        );
      }

      try {
        var (out, _) = await runTranscode(
          deferSubtitleBurn: subtitleTwoPass,
          onProgress: reportProgress,
        );
        if (subtitleTwoPass) {
          onProgress?.call(0.83, 'Membakar subtitle…');
          out = await _burnSubtitlesOnVideo(
            input: out,
            assFile: tempSubtitleFile,
            quality: quality,
            onProgress: (f) =>
                onProgress?.call(0.83 + f * 0.1, 'Membakar subtitle…'),
          );
          onProgress?.call(0.94, 'Subtitle selesai…');
        }
        return (out, '');
      } catch (e) {
        if (subtitles &&
            subtitleStyle != null &&
            tempSubtitleFile != null &&
            (subtitleCues?.isNotEmpty ?? false) &&
            _isSubtitleFontRenderError(e)) {
          debugPrint('Subtitle font fallback Roboto');
          final fallbackFonts = await _prepareSubtitleBurnFonts(
            SubtitleFontKey.arial,
          );
          final fallbackStyle = subtitleStyle.copyWith(
            fontKey: SubtitleFontKey.arial,
          );
          final fallbackAss = _generateAssWithPos(
            cues: cuesForAss ?? subtitleCues,
            style: fallbackStyle,
            assFontName: fallbackFonts.assFontName,
            totalDuration: segmentDuration > Duration.zero
                ? segmentDuration
                : const Duration(seconds: 10),
            posX: (renderDims.width / 2).round(),
            posY:
                (normalizeSubtitleOffset(fallbackStyle.verticalOffset) *
                        renderDims.height)
                    .round(),
            playResX: renderDims.width,
            playResY: renderDims.height,
          );
          await tempSubtitleFile.writeAsBytes(
            utf8.encode('\uFEFF${fallbackAss.content}'),
            flush: true,
          );
          var (out, _) = await runTranscode(
            deferSubtitleBurn: subtitleTwoPass,
            onProgress: reportProgress,
          );
          if (subtitleTwoPass) {
            onProgress?.call(0.83, 'Membakar subtitle…');
            out = await _burnSubtitlesOnVideo(
              input: out,
              assFile: tempSubtitleFile,
              quality: quality,
              onProgress: (f) =>
                  onProgress?.call(0.83 + f * 0.1, 'Membakar subtitle…'),
            );
          }
          return (out, '');
        }
        rethrow;
      }
    } catch (e) {
      final msg = e.toString();
      final pngHint =
          msg.contains('codec png') || msg.contains('Decoder (codec png)')
          ? 'Build FFmpeg di perangkat ini tidak mendukung decode PNG sebagai input terpisah.'
          : null;
      final splitHint = msg.toLowerCase().contains('splitting the argument')
          ? ' Jika masih muncul setelah update APK, kirim screenshot log Flutter yang memuat baris "FFmpeg cmd:" dan beberapa baris setelahnya.'
          : null;
      throw Exception(
        'Render gagal: $e'
        '${pngHint != null ? '\n$pngHint' : ''}'
        '${splitHint != null ? '\n$splitHint' : ''}'
        '\nTips: untuk subtitle/portrait, gunakan sumber <=1080p atau non-AV1. '
        'Jika perlu >1080p, coba mode landscape atau tanpa subtitle.',
      );
    } finally {
      _activeFilterQuality = prevFilterQuality;
      if (tempSubtitleFile != null && await tempSubtitleFile.exists()) {
        await tempSubtitleFile.delete();
        debugPrint('Temporary subtitle file deleted: ${tempSubtitleFile.path}');
      }
    }
  }

  Future<(File, String)> renderPreviewFrame({
    required File source,
    VideoSourceInfo? sourceInfo,
    required Duration position,
    required RatioOption ratio,
    OverlayConfig? overlay,
    GamerLayoutConfig? gamerLayout,
  }) async {
    final info = sourceInfo ?? _info ?? await useLocalSource(source);
    final safe = await _ensureDecodableSource(source, info);
    final safeInfo = safe.$2;
    final dims = _targetDims(safeInfo, ratio, RenderQuality.lite);
    final tempDir = await getTemporaryDirectory();
    final output = File(
      '${tempDir.path}/klippod_preview_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    final clippedPosition = position < Duration.zero
        ? Duration.zero
        : (position > safeInfo.duration ? safeInfo.duration : position);

    _OverlayRawInput? overlayRaw;
    if (overlay?.enabled == true && overlay!.imagePath?.isNotEmpty == true) {
      final widthPx = (overlay.width.clamp(0.05, 1.0) * dims.width).round();
      overlayRaw = await _encodeOverlayRawRgba(overlay.imagePath!, widthPx);
    }
    _OverlayRawInput? overlayTextRaw;
    if (overlay?.enabled == true && overlay!.text?.trim().isNotEmpty == true) {
      overlayTextRaw = await _encodeOverlayTextRaw(
        overlay: overlay,
        dims: dims,
      );
    }

    var previewInput = 1;
    String? logoInputLabel;
    if (overlayRaw != null) {
      logoInputLabel = '[$previewInput:v]';
      previewInput++;
    }
    String? overlayTextInputLabel;
    if (overlayTextRaw != null) {
      overlayTextInputLabel = '[$previewInput:v]';
      previewInput++;
    }

    final (filterSpec, debugInfo) = _buildFilter(
      ratio: ratio,
      dims: dims,
      subtitleCues: null,
      tempSubtitleFile: null,
      style: null,
      overlayImageInputLabel: logoInputLabel,
      overlayTextInputLabel: overlayTextInputLabel,
      overlay: overlay,
      gamerLayout: gamerLayout,
      segmentDuration: safeInfo.duration,
      segmentStart: Duration.zero,
      info: safeInfo,
    );

    final cmd = <String>[
      '-y',
      '-ss',
      (clippedPosition.inMilliseconds / 1000.0).toStringAsFixed(3),
      '-i',
      safe.$1.path,
      if (overlayRaw != null) ..._rawRgbaInputArgs(overlayRaw),
      if (overlayTextRaw != null) ..._rawRgbaInputArgs(overlayTextRaw),
    ];

    if (filterSpec.complex != null) {
      _appendFilterComplex(cmd, filterSpec.complex!);
      cmd.addAll(['-map', '[${filterSpec.videoOutLabel ?? 'vout'}]']);
    } else if (filterSpec.vf != null) {
      cmd.addAll(['-vf', filterSpec.vf!]);
    }

    cmd.addAll(['-frames:v', '1', '-an', output.path]);

    final session = await FFmpegKit.executeWithArguments(cmd);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess() || !await output.exists()) {
      final fail = await session.getFailStackTrace();
      final logs = (await session.getLogs())
          .map((l) => l.getMessage())
          .join('\n');
      throw Exception(
        'Render preview gagal: ${fail ?? 'kode ${rc?.getValue() ?? 0}'} | $logs',
      );
    }

    return (output, debugInfo);
  }

  Future<File> _renderByCopying(
    File source,
    ClipSegment segment,
    void Function(double encodeFraction, String phase)? onProgress,
  ) async {
    final dir = await _resolveOutputDir();
    final output = File(
      '${dir.path}/klippod_clip_${segment.index + 1}_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );
    final startDuration = segment.start ?? Duration.zero;
    final endDuration =
        segment.end ?? (startDuration + const Duration(seconds: 1));
    final duration = endDuration > startDuration
        ? endDuration - startDuration
        : const Duration(seconds: 1);
    final durationSeconds = duration.inMilliseconds / 1000.0;

    debugPrint(
      'Render clip (copy) idx=${segment.index} start=${startDuration.inMilliseconds} end=${endDuration.inMilliseconds}',
    );

    final cmdArgs = [
      '-y',
      '-ss',
      _formatSeconds(startDuration),
      '-t',
      durationSeconds.toStringAsFixed(3),
      '-i',
      source.path,
      '-c:v',
      'copy',
      '-c:a',
      'copy',
      '-movflags',
      '+faststart',
      output.path,
    ];

    final completer = Completer<File>();
    onProgress?.call(0, 'Merender video…');

    await FFmpegKit.executeWithArgumentsAsync(
      cmdArgs,
      (session) async {
        _activeRenderSessionId = null;
        final rc = await session.getReturnCode();
        if (rc == null || !rc.isValueSuccess()) {
          final fail = await session.getFailStackTrace();
          final logs = (await session.getLogs())
              .map((l) => l.getMessage())
              .join('\n');
          completer.completeError(
            Exception(
              'Render (copy) gagal: ${fail ?? 'kode ${rc?.getValue() ?? 0}'} | $logs',
            ),
          );
        } else if (_cancelRequested) {
          completer.completeError(Exception('Render dibatalkan.'));
        } else {
          onProgress?.call(1, 'Merender video… selesai');
          lastOutputPath = output.path;
          completer.complete(output);
        }
      },
      null, // log callback
      (stats) {
        if (onProgress != null) {
          final progress = stats.getTime() / (durationSeconds * 1000);
          final p = progress.clamp(0.0, 1.0);
          onProgress(p, 'Merender video… ${(p * 100).round()}%');
        }
      },
    ).then((session) {
      final sid = session.getSessionId();
      _activeRenderSessionId = sid;
      // Jika cancel dipanggil sebelum session id terpasang (race),
      // cancel lagi secara spesifik supaya tidak hang.
      if (_cancelRequested && sid != null) {
        unawaited(FFmpegKit.cancel(sid));
      }
    });
    return completer.future;
  }

  Future<(File, String)> _renderByTranscoding({
    required File source,
    File? secondarySource,
    required ClipSegment segment,
    required RatioOption ratio,
    RenderQuality quality = RenderQuality.standard,
    required _TargetDims renderDims,
    required bool subtitles,
    List<SubtitleCue>? subtitleCues,
    File? tempSubtitleFile,
    SubtitleStyle? subtitleStyle,
    OverlayConfig? overlay,
    OverlayConfig? titleCardOverlay,
    GamerLayoutConfig? gamerLayout,
    required VideoSourceInfo info,
    VideoSourceInfo? secondarySourceInfo,
    AutoFocusResult? autoFocus,
    void Function(double encodeFraction, String phase)? onProgress,
    required bool preferHardware,
    bool addWatermark = false,
    bool watermarkOnly = false,
    String? subtitleBurnMode,
    bool deferSubtitleBurn = false,
  }) async {
    final encoders = _transcodeEncoders(preferHardware: preferHardware);
    if (subtitles && tempSubtitleFile != null) {
      await getFontPath();
    }

    final dims = renderDims;
    final dir = await _resolveOutputDir();
    final output = File(
      '${dir.path}/klippod_clip_${segment.index + 1}_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );
    final startDuration = segment.start ?? Duration.zero;
    final endDuration =
        segment.end ?? (startDuration + const Duration(seconds: 1));
    final duration = endDuration > startDuration
        ? endDuration - startDuration
        : const Duration(seconds: 1);
    final durationSeconds = duration.inMilliseconds / 1000.0;
    final secondaryStartDuration = segment.secondaryStart ?? startDuration;
    final hasSecondary =
        secondarySource != null && gamerLayout?.mode == LayoutMode.dualSplit;
    _OverlayRawInput? overlayRaw;
    if (overlay?.enabled == true && overlay!.imagePath?.isNotEmpty == true) {
      final widthPx = (overlay.width.clamp(0.05, 1.0) * dims.width).round();
      overlayRaw = await _encodeOverlayRawRgba(overlay.imagePath!, widthPx);
    }
    _OverlayRawInput? overlayTextRaw;
    if (overlay?.enabled == true && overlay!.text?.trim().isNotEmpty == true) {
      overlayTextRaw = await _encodeOverlayTextRaw(
        overlay: overlay,
        dims: dims,
      );
    }
    _OverlayRawInput? titleCardTextRaw;
    if (titleCardOverlay?.enabled == true &&
        titleCardOverlay!.text?.trim().isNotEmpty == true) {
      titleCardTextRaw = await _encodeOverlayTextRaw(
        overlay: titleCardOverlay,
        dims: dims,
      );
    }
    _OverlayRawInput? watermarkRaw;
    if (addWatermark) {
      watermarkRaw = await _createWatermarkRaw(dims.width);
    }

    var nextInput = hasSecondary ? 2 : 1;
    String? logoInputLabel;
    if (overlayRaw != null) {
      logoInputLabel = '[$nextInput:v]';
      nextInput++;
    }
    String? overlayTextInputLabel;
    if (overlayTextRaw != null) {
      overlayTextInputLabel = '[$nextInput:v]';
      nextInput++;
    }
    String? titleCardTextInputLabel;
    if (titleCardTextRaw != null) {
      titleCardTextInputLabel = '[$nextInput:v]';
      nextInput++;
    }
    final wmInputLabel = watermarkRaw == null ? null : '[$nextInput:v]';

    final (filterSpec, debugInfo) = _buildFilter(
      ratio: ratio,
      dims: dims,
      subtitleCues: subtitles ? subtitleCues : null,
      tempSubtitleFile: tempSubtitleFile,
      subtitleBurnMode: subtitleBurnMode,
      style: subtitleStyle,
      overlayImageInputLabel: logoInputLabel,
      overlayTextInputLabel: overlayTextInputLabel,
      titleCardTextInputLabel: titleCardTextInputLabel,
      overlay: overlay,
      titleCardOverlay: titleCardOverlay,
      gamerLayout: gamerLayout,
      segmentDuration: duration,
      segmentStart: segment.start ?? Duration.zero,
      info: info,
      secondaryInfo: secondarySourceInfo,
      addWatermark: addWatermark,
      skipLayout: watermarkOnly,
      autoFocus: autoFocus,
      deferSubtitleBurn: deferSubtitleBurn,
    );

    Future<(File, String)> runEncode(String videoEncoder) async {
      debugPrint(
        'Render clip (transcode) idx=${segment.index} '
        'start=${startDuration.inMilliseconds} '
        'end=${endDuration.inMilliseconds} '
        'secondary=${secondaryStartDuration.inMilliseconds} '
        'encoder=$videoEncoder',
      );

      final vf = filterSpec.vf;
      final isHardware = _isHardwareVideoEncoder(videoEncoder);

      final cmd = <String>[
        '-y',
        '-ss',
        _formatSeconds(startDuration),
        '-t',
        durationSeconds.toStringAsFixed(3),
        '-i',
        source.path,
        if (hasSecondary) ...[
          '-ss',
          _formatSeconds(secondaryStartDuration),
          '-t',
          durationSeconds.toStringAsFixed(3),
          '-i',
          secondarySource.path,
        ],
        if (overlayRaw != null) ..._rawRgbaInputArgs(overlayRaw),
        if (overlayTextRaw != null) ..._rawRgbaInputArgs(overlayTextRaw),
        if (titleCardTextRaw != null) ..._rawRgbaInputArgs(titleCardTextRaw),
        if (watermarkRaw != null) ..._rawRgbaInputArgs(watermarkRaw),
      ];

      final hasMappedAudio =
          filterSpec.complex != null &&
          (filterSpec.audioOutLabel != null || info.hasAudio);

      if (filterSpec.complex != null) {
        // h264_mediacodec butuh pixel format nv12 — tambahkan konversi di akhir filtergraph.
        var complex = filterSpec.complex!;
        var videoOut = filterSpec.videoOutLabel ?? 'vout';
        if (wmInputLabel != null) {
          complex = _appendWatermarkOverlay(
            graph: complex,
            videoOutLabel: videoOut,
            watermarkInputLabel: wmInputLabel,
          );
          videoOut = 'kl_wm';
        }
        if (isHardware) {
          const nv12Label = 'hw_nv12';
          complex = '$complex;[$videoOut]format=nv12[$nv12Label]';
          videoOut = nv12Label;
        }
        _appendFilterComplex(cmd, complex);
        cmd.addAll([
          '-map',
          '[$videoOut]',
          if (hasMappedAudio)
            ...(filterSpec.audioOutLabel != null
                ? <String>['-map', '[${filterSpec.audioOutLabel}]']
                : <String>['-map', '0:a']),
        ]);
      } else if (vf != null) {
        if (wmInputLabel != null) {
          final graph =
              '[0:v]$vf[base];[base]$wmInputLabel'
              'overlay=(W-w)/2:(H-h)/2$_overlayRepeat[kl_wm]';
          _appendFilterComplex(cmd, graph);
          cmd.addAll([
            '-map',
            '[kl_wm]',
            if (info.hasAudio) ...['-map', '0:a'],
          ]);
        } else {
          cmd.addAll(['-vf', isHardware ? '$vf,format=nv12' : vf]);
        }
      } else if (wmInputLabel != null) {
        _appendFilterComplex(
          cmd,
          '[0:v]$wmInputLabel'
          'overlay=(W-w)/2:(H-h)/2$_overlayRepeat[kl_wm]',
        );
        cmd.addAll([
          '-map',
          '[kl_wm]',
          if (info.hasAudio) ...['-map', '0:a'],
        ]);
      }

      // Paksa 30fps hanya untuk dual split — dua video berbeda bisa punya frame rate beda,
      // vstack tidak sinkronisasi rate → mpeg4 encoder gagal "incorrect parameters: rate".
      // Jangan pakai untuk mode lain karena menyebabkan lag di playback.
      cmd.addAll([
        '-c:v',
        videoEncoder,
        if (!isHardware && videoEncoder == 'libx264') ...[
          '-preset',
          _x264Preset(quality),
        ],
        '-g',
        // mpeg4: GOP 30 (~1 detik @30fps) — GOP 120 terlalu besar, ExoPlayer Android jadi flicker
        // h264_mediacodec: biarkan encoder hardware yang tentukan GOP
        isHardware ? '60' : '30',
        '-b:v',
        _videoBitrate(quality),
        if (filterSpec.complex == null || hasMappedAudio) ...[
          '-c:a',
          'aac',
          '-b:a',
          quality == RenderQuality.lite ? '128k' : '192k',
        ],
        if (filterSpec.complex != null && !hasMappedAudio) '-an',
        '-pix_fmt',
        isHardware ? 'nv12' : 'yuv420p',
        if (_usesAvc1Tag(videoEncoder)) ...['-tag:v', 'avc1'],
        '-movflags',
        '+faststart',
        output.path,
      ]);

      debugPrint('FFmpeg cmd: ${cmd.join(' ')}');

      final completer = Completer<(File, String)>();

      double currentProgress = 0.0;
      Timer? fakeTimer;

      void updateProgress(double p) {
        if (p > currentProgress) {
          currentProgress = p;
          final pct = (p * 100).round();
          onProgress?.call(
            currentProgress,
            p >= 0.99
                ? 'Merender video… hampir selesai'
                : 'Merender video… $pct%',
          );
        }
      }

      fakeTimer = Timer.periodic(const Duration(milliseconds: 500), (timer) {
        if (currentProgress < 0.20) {
          updateProgress(currentProgress + 0.005);
        } else {
          timer.cancel();
        }
      });

      await FFmpegKit.executeWithArgumentsAsync(
        cmd,
        (session) async {
          _activeRenderSessionId = null;
          fakeTimer?.cancel();
          final rc = await session.getReturnCode();
          if (rc == null || !rc.isValueSuccess()) {
            // Ambil hanya baris log yang mengandung kata kunci error untuk ringkasan singkat
            final allLogs = (await session.getLogs())
                .map((l) => l.getMessage())
                .toList();
            final errorLines = allLogs
                .where((l) {
                  final low = l.toLowerCase();
                  return low.contains('error') ||
                      low.contains('invalid') ||
                      low.contains('no such') ||
                      low.contains('failed') ||
                      low.contains('unable') ||
                      low.contains('cannot');
                })
                .take(10)
                .join('\n');
            final fullLogs = allLogs.join('\n');
            debugPrint('=== FFMPEG FULL LOG ===\n$fullLogs');
            completer.completeError(
              Exception(
                'Render (transcode) gagal: kode ${rc?.getValue() ?? 0}\n'
                'FILTER DEBUG: $debugInfo\n'
                'ERROR LINES:\n${errorLines.isEmpty ? allLogs.reversed.take(25).toList().reversed.join('\n') : errorLines}',
              ),
            );
          } else if (_cancelRequested) {
            completer.completeError(Exception('Render dibatalkan.'));
          } else {
            updateProgress(1.0);
            lastOutputPath = output.path;
            completer.complete((output, debugInfo));
          }
        },
        (log) {
          final msg = log.getMessage();
          final lower = msg.toLowerCase();
          if (lower.contains('subtit') ||
              lower.contains('ass') ||
              lower.contains('font') ||
              lower.contains('libass')) {
            debugPrint('FFmpeg log: $msg');
          }
        },
        (stats) {
          final real = stats.getTime() / (durationSeconds * 1000);
          if (real > currentProgress) {
            fakeTimer?.cancel();
            updateProgress(real.clamp(0.0, 1.0));
          }
        },
      ).then((session) {
        final sid = session.getSessionId();
        _activeRenderSessionId = sid;
        if (_cancelRequested && sid != null) {
          unawaited(FFmpegKit.cancel(sid));
        }
      });
      return await completer.future;
    }

    try {
      Object? lastError;
      for (final encoder in encoders) {
        try {
          return await runEncode(encoder);
        } catch (e) {
          if (_cancelRequested) rethrow;
          final low = e.toString().toLowerCase();
          if (low.contains('splitting the argument')) rethrow;
          if (low.contains('watermark gagal')) rethrow;
          lastError = e;
          debugPrint('Encoder $encoder failed: $e');
        }
      }
      throw lastError ??
          Exception('Semua encoder gagal: ${encoders.join(', ')}');
    } finally {
      for (final raw in [overlayRaw, overlayTextRaw, watermarkRaw]) {
        if (raw == null) continue;
        try {
          if (await raw.file.exists()) await raw.file.delete();
        } catch (_) {}
      }
    }
  }

  static const _subtitleFontAsset = <SubtitleFontKey, String>{
    SubtitleFontKey.montserrat: 'assets/fonts/Montserrat-Bold.ttf',
    SubtitleFontKey.leagueSpartan: 'assets/fonts/LeagueSpartan-Bold.ttf',
    SubtitleFontKey.anton: 'assets/fonts/Anton-Regular.ttf',
    SubtitleFontKey.archivoBlack: 'assets/fonts/ArchivoBlack-Regular.ttf',
    SubtitleFontKey.arial: 'assets/fonts/Roboto-Regular.ttf',
  };

  bool _isSubtitleFontRenderError(Object error) {
    final m = error.toString().toLowerCase();
    return m.contains('memory font') ||
        m.contains('fontconfig') ||
        m.contains('fonts.conf') ||
        (m.contains('subtitle') && m.contains('font')) ||
        m.contains('libass');
  }

  Future<String> getFontPath() async {
    if (_fontPath != null &&
        _fontSetupGenerationApplied == _fontSetupGeneration &&
        await File(_fontPath!).exists()) {
      return _fontPath!;
    }
    final tempDir = await getTemporaryDirectory();
    final fontDir = Directory('${tempDir.path}/klippod_ass_fonts');
    await fontDir.create(recursive: true);

    const fontAssets = [
      'assets/fonts/Roboto-Regular.ttf',
      'assets/fonts/Anton-Regular.ttf',
      'assets/fonts/ArchivoBlack-Regular.ttf',
      'assets/fonts/LeagueSpartan-Bold.ttf',
      'assets/fonts/Montserrat-Bold.ttf',
    ];
    for (final assetPath in fontAssets) {
      final fileName = assetPath.split('/').last;
      final destFile = File('${fontDir.path}/$fileName');
      final byteData = await rootBundle.load(assetPath);
      await destFile.writeAsBytes(
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
        flush: true,
      );
    }

    final needsFontconfig =
        !_ffmpegFontConfigured ||
        _fontSetupGenerationApplied != _fontSetupGeneration;
    if (needsFontconfig) {
      final fontDirPath = fontDir.absolute.path.replaceAll('\\', '/');
      final cacheDir = Directory('${tempDir.path}/klippod_fc_cache');
      await cacheDir.create(recursive: true);
      // Sama main: fonts.conf di dalam fontDir; path ke folder (bukan file).
      final fontConf = File('${fontDir.path}/fonts.conf');
      final systemFontsDir = Platform.isAndroid
          ? '\n    <dir>/system/fonts</dir>'
          : '';
      await fontConf.writeAsString('''
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig>
    <dir>.</dir>$systemFontsDir
    <cachedir>${cacheDir.path.replaceAll('\\', '/')}</cachedir>
</fontconfig>
''');

      await FFmpegKitConfig.setFontconfigConfigurationPath(fontDir.path);
      _ffmpegFontConfigured = true;
      _fontSetupGenerationApplied = _fontSetupGeneration;
      debugPrint('Fontconfig dir: $fontDirPath');
    }

    _fontPath = '${fontDir.path}/Roboto-Regular.ttf';
    return _fontPath!;
  }

  /// Decode gambar logo di Flutter → raw RGBA agar FFmpeg tidak perlu decoder PNG.
  Future<_OverlayRawInput> _encodeOverlayRawRgba(
    String imagePath,
    int maxWidthPx,
  ) async {
    final src = File(imagePath);
    if (!await src.exists()) {
      throw Exception('File logo tidak ditemukan.');
    }
    final bytes = await src.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    ui.Image image = frame.image;

    if (image.width > maxWidthPx) {
      final scale = maxWidthPx / image.width;
      final newW = maxWidthPx;
      final newH = math.max(1, (image.height * scale).round());
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Rect.fromLTWH(0, 0, newW.toDouble(), newH.toDouble()),
        Paint(),
      );
      image.dispose();
      image = await recorder.endRecording().toImage(newW, newH);
    }

    final w = image.width;
    final h = image.height;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (data == null) {
      throw Exception('Gagal decode gambar logo untuk render.');
    }

    final tempDir = await getTemporaryDirectory();
    final out = File(
      '${tempDir.path}/klippod_overlay_${DateTime.now().millisecondsSinceEpoch}.rgba',
    );
    await out.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return _OverlayRawInput(file: out, width: w, height: h);
  }

  Future<(File, VideoSourceInfo)> _ensureDecodableSource(
    File source,
    VideoSourceInfo info,
  ) async {
    return (source, info);
  }

  Future<Directory> _resolveOutputDir() async {
    // Gunakan external cache agar dihitung sebagai "app cache" oleh Android
    // dan bisa dibersihkan lewat tombol "Bersihkan cache" di Settings.
    // share_plus FileProvider expose <external-cache-path> sehingga
    // content URI dari dir ini bisa langsung di-share ke TikTok/IG/YT.
    final extCaches = await getExternalCacheDirectories();
    if (extCaches != null && extCaches.isNotEmpty) {
      final dir = extCaches.first;
      dir.createSync(recursive: true);
      return dir;
    }
    final tmp = await getTemporaryDirectory();
    return tmp;
  }

  Future<String> exportToDownloads(String sourcePath) async {
    if (!await File(sourcePath).exists()) {
      throw Exception('File tidak ditemukan');
    }
    try {
      await Gal.putVideo(sourcePath, album: 'Klippod');
      return 'Album Klippod (Cek Galeri/Recent)';
    } catch (e) {
      throw Exception('Gagal menyimpan ke galeri: $e');
    }
  }

  /// Hapus file sumber milik satu proyek saja saat proyek dihapus dari daftar.
  Future<void> deleteProjectSource(String? localPath) async {
    if (localPath == null || localPath.isEmpty) return;
    final file = File(localPath);
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  Future<int> cleanOutputCache() async {
    int deleted = 0;

    // Temp dir: audio extraction, preview screenshots, FilePicker temp copies
    final tempDir = await getTemporaryDirectory();
    await for (final entity in tempDir.list()) {
      if (entity is File) {
        final name = entity.uri.pathSegments.last;
        if (name.startsWith('klippod_audio_') ||
            name.startsWith('klippod_preview_')) {
          try {
            await entity.delete();
            deleted++;
          } catch (_) {}
        }
      } else if (entity is Directory) {
        // file_picker dir: FilePicker temp copies (bikin duplikat source tiap kali pick video)
        if (entity.uri.pathSegments.any((s) => s == 'file_picker')) {
          try {
            await entity.delete(recursive: true);
            deleted++;
          } catch (_) {}
        }
      }
    }

    // Private app support dir: preview proxy/cache yang dipakai player internal.
    final supportPreviewDir = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'preview_proxy'),
    );
    if (await supportPreviewDir.exists()) {
      try {
        await supportPreviewDir.delete(recursive: true);
        deleted++;
      } catch (_) {}
    }

    // Output dir: rendered clips + split clips
    final outputDir = await _resolveOutputDir();
    await for (final entity in outputDir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.startsWith('klippod_clip_') ||
          name.startsWith('klippod_split_')) {
        try {
          await entity.delete();
          deleted++;
        } catch (_) {}
      }
    }

    // App support dir: source copies + overlay images (filesDir, tampil sebagai Data)
    final supportDir = await getApplicationSupportDirectory();
    for (final subName in ['sources', 'overlays']) {
      final dir = Directory(p.join(supportDir.path, subName));
      if (!await dir.exists()) continue;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        try {
          await entity.delete();
          deleted++;
        } catch (_) {}
      }
    }

    return deleted;
  }

  /// Potong satu segmen dari [source] menggunakan stream copy (cepat, tanpa re-encode).
  /// [index] dipakai untuk penamaan file saja.
  Future<File> splitClip({
    required File source,
    required Duration start,
    required Duration clipDuration,
    required int index,
  }) async {
    if (_cancelRequested) throw Exception('Dibatalkan');
    final dir = await _resolveOutputDir();
    final output = File(
      '${dir.path}/klippod_split_${index + 1}_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );
    final durSec = clipDuration.inMilliseconds / 1000.0;
    final completer = Completer<File>();

    await FFmpegKit.executeWithArgumentsAsync(
      [
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-ss',
        _formatSeconds(start),
        '-i',
        source.path,
        '-t',
        durSec.toStringAsFixed(3),
        '-c:v',
        'copy',
        '-c:a',
        'copy',
        '-movflags',
        '+faststart',
        output.path,
      ],
      (session) async {
        _activeRenderSessionId = null;
        if (_cancelRequested) {
          completer.completeError(Exception('Dibatalkan'));
          return;
        }
        final rc = await session.getReturnCode();
        if (rc == null || !rc.isValueSuccess()) {
          final logs = (await session.getLogs())
              .map((l) => l.getMessage())
              .join('\n');
          completer.completeError(Exception('Split gagal: $logs'));
        } else {
          completer.complete(output);
        }
      },
    ).then((session) {
      final sid = session.getSessionId();
      _activeRenderSessionId = sid;
      if (_cancelRequested && sid != null) {
        unawaited(FFmpegKit.cancel(sid));
      }
    });

    return completer.future;
  }

  String _toAssColor(Color color) {
    final a = (255 - (color.a * 255).round())
        .clamp(0, 255)
        .toRadixString(16)
        .padLeft(2, '0');
    final r = (color.r * 255).round().toRadixString(16).padLeft(2, '0');
    final g = (color.g * 255).round().toRadixString(16).padLeft(2, '0');
    final b = (color.b * 255).round().toRadixString(16).padLeft(2, '0');
    return '&H$a$b$g$r'.toUpperCase();
  }

  ({String content, int dialogueCount}) _generateAssWithPos({
    List<SubtitleCue>? cues,
    List<String>? fallbackLines,
    required SubtitleStyle style,
    String? assFontName,
    required Duration totalDuration,
    required int posX,
    required int posY,
    required int playResX,
    required int playResY,
  }) {
    if ((cues == null || cues.isEmpty) &&
        (fallbackLines == null || fallbackLines.isEmpty)) {
      return (content: '', dialogueCount: 0);
    }

    String ts(double ms) {
      final d = Duration(milliseconds: ms.round());
      final h = d.inHours.toString().padLeft(1, '0');
      final m = (d.inMinutes % 60).toString().padLeft(2, '0');
      final s = (d.inSeconds % 60).toString().padLeft(2, '0');
      final cs = ((d.inMilliseconds % 1000) / 10).round().toString().padLeft(
        2,
        '0',
      );
      return '$h:$m:$s.$cs';
    }

    final captionStyle = style.captionStyle;
    final isBasic = captionStyle == SubtitleCaptionStyle.basic;

    // Font ASS ~% tinggi frame; UI slider 58 ≈ Opus first-start di 1080×1920
    final basicFs = SubtitleCaptionLayout.assFontSize(
      uiFontSize: style.fontSize,
      playResY: playResY,
      isBasic: true,
    );
    final neonFs = SubtitleCaptionLayout.assFontSize(
      uiFontSize: style.fontSize,
      playResY: playResY,
      isBasic: false,
    );
    final mainFs = isBasic ? basicFs : neonFs;

    // Outline & box per spec
    final outlineBase = (basicFs * 0.06).round().clamp(1, 4);
    final outlineNeon = (neonFs * 0.06).round().clamp(1, 4);
    // boxBord: thick outline (30% of neonFs) used to simulate a filled box for
    // borderPop/borderReveal. Adjacent glyph outlines overlap → solid color rect.
    final boxBord = (neonFs * 0.30).round().clamp(5, 18);

    // MarginV: posY is center of text → convert to bottom anchor distance
    // With \an2 (bottom-center), bottom of text = playResY - marginV
    // We want bottom at posY + mainFs (center + half lineheight)
    final marginV = math
        .max(20, playResY - posY - mainFs)
        .clamp(20, playResY ~/ 2);

    // Colors
    final baseC = _toAssColor(style.textColor);
    final bgC = _toAssColor(style.backgroundColor);
    final activeC = _toAssColor(style.activeTextColor);
    final activeBgC = _toAssColor(style.activeBackgroundColor);
    final darkC = _toAssColor(Colors.black.withAlpha(230));
    final font = assFontName ?? _subtitleFontName(style.fontKey);

    // Style builder: alignment=2 (bottom-center), marginV from calc above
    // Shadow > 0 enables \4c/\4a back-channel glow effects
    String sty(
      String name,
      String fs,
      String primary,
      String secondary,
      String back,
      String borderStyle,
      String outlineW, {
      String shadowW = '0',
    }) =>
        'Style: $name,$font,$fs,$primary,$secondary,$darkC,$back,'
        '1,0,0,0,100,100,0,0,$borderStyle,$outlineW,$shadowW,2,120,120,$marginV,0';

    final buffer = StringBuffer();

    // ── Script Info ──────────────────────────────────────────────────────────
    buffer.writeln('[Script Info]');
    buffer.writeln('ScriptType: v4.00+');
    buffer.writeln('WrapStyle: 0');
    buffer.writeln('ScaledBorderAndShadow: yes');
    buffer.writeln('Collisions: Normal');
    buffer.writeln('PlayResX: $playResX');
    buffer.writeln('PlayResY: $playResY');
    buffer.writeln();

    // ── Styles ───────────────────────────────────────────────────────────────
    buffer.writeln('[V4+ Styles]');
    buffer.writeln(
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, '
      'Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, '
      'Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    );

    // Basic: opaque box bg (BorderStyle=3), no animation
    buffer.writeln(
      sty('Basic', '$basicFs', baseC, baseC, bgC, '3', '$outlineBase'),
    );
    // WordTilt: single word, shadow=4 for back-glow via \4c\4a
    buffer.writeln(
      sty(
        'WordTilt',
        '$neonFs',
        activeC,
        activeC,
        activeBgC,
        '1',
        '$outlineNeon',
        shadowW: '4',
      ),
    );
    // NeonBase: full-text base layer (no box, no shadow)
    buffer.writeln(
      sty('NeonBase', '$neonFs', baseC, baseC, bgC, '1', '$outlineNeon'),
    );
    // NeonBox: active word box overlay (BorderStyle=3); Outline=1 keeps box tight
    buffer.writeln(
      sty('NeonBox', '$neonFs', activeC, activeC, activeBgC, '3', '1'),
    );
    // FillBase: fill-flash & dual-tone base; shadow=4 for dual-tone glow
    buffer.writeln(
      sty(
        'FillBase',
        '$neonFs',
        baseC,
        baseC,
        bgC,
        '1',
        '$outlineNeon',
        shadowW: '4',
      ),
    );
    // Karaoke: Primary=activeText(spoken), Secondary=baseText(unspoken)
    buffer.writeln(
      sty('Karaoke', '$neonFs', activeC, baseC, bgC, '1', '$outlineNeon'),
    );
    // PunchBase: punch-word base; shadow=2
    buffer.writeln(
      sty(
        'PunchBase',
        '$neonFs',
        baseC,
        baseC,
        bgC,
        '1',
        '$outlineNeon',
        shadowW: '2',
      ),
    );
    // RevealBase: punch-reveal & border-reveal; shadow=2
    buffer.writeln(
      sty(
        'RevealBase',
        '$neonFs',
        baseC,
        baseC,
        bgC,
        '1',
        '$outlineNeon',
        shadowW: '2',
      ),
    );
    // OpusBeat: back=activeBg, shadow=0 in style (glow added inline via \shad6 only on active word)
    buffer.writeln(
      sty(
        'OpusBeat',
        '$neonFs',
        baseC,
        baseC,
        activeBgC,
        '1',
        '$outlineNeon',
        shadowW: '0',
      ),
    );

    buffer.writeln();
    buffer.writeln('[Events]');
    buffer.writeln(
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
    );

    final totalMs = totalDuration.inMilliseconds.toDouble();
    const subtitleWordLeadMs = 70.0;

    // Fallback: bagi merata jika tidak ada word timestamps dari Whisper.
    List<(double, double)> wordSlotsEven(
      double startMs,
      double endMs,
      int count,
    ) {
      final slot = (endMs - startMs) / count;
      return List.generate(count, (i) {
        final ws = startMs + slot * i;
        final we = i == count - 1 ? endMs : startMs + slot * (i + 1);
        return (ws, we);
      });
    }

    String normalizeWordToken(String s) {
      final stripped = s.toLowerCase().replaceAll(RegExp(r"[^\w']"), '');
      if (stripped.isNotEmpty) return stripped;
      if (s.runes.length == 1) return s;
      return s.toLowerCase();
    }

    List<(double, double)> slotsFromTimingsList(
      List<SubtitleWordTiming> timings, {
      double? clampEndMs,
    }) {
      final out = <(double, double)>[];
      for (final w in timings) {
        var ws = (w.start.inMilliseconds - subtitleWordLeadMs).clamp(
          0.0,
          totalMs,
        );
        var we = w.end.inMilliseconds.toDouble().clamp(0.0, totalMs);
        if (clampEndMs != null) {
          we = we.clamp(0.0, clampEndMs);
        }
        if (we - ws < 40) we = (ws + 40).clamp(0.0, totalMs);
        out.add((ws, we));
      }
      for (var i = 1; i < out.length; i++) {
        if (out[i].$1 < out[i - 1].$2 - 15) {
          final fixedStart = out[i - 1].$2 - 15;
          final fixedEnd = math.max(fixedStart + 40, out[i].$2);
          out[i] = (math.max(0, fixedStart), fixedEnd.clamp(0.0, totalMs));
        }
      }
      return out;
    }

    int? alignTimingsStart(
      List<String> displayWords,
      List<SubtitleWordTiming> timings,
    ) {
      if (displayWords.isEmpty || timings.isEmpty) return null;
      if (timings.length < displayWords.length) return null;
      final limit = timings.length - displayWords.length;
      for (var s = 0; s <= limit; s++) {
        var ok = true;
        for (var i = 0; i < displayWords.length; i++) {
          if (normalizeWordToken(displayWords[i]) !=
              normalizeWordToken(timings[s + i].word)) {
            ok = false;
            break;
          }
        }
        if (ok) return s;
      }
      return null;
    }

    /// Cocokkan kata di caption dengan urutan timestamp Whisper dalam cue.
    List<(double, double)>? wordSlotsFromWhisper(
      List<String> displayWords,
      List<SubtitleWordTiming> timings,
      double cueStartMs,
      double cueEndMs,
    ) {
      if (displayWords.isEmpty || timings.isEmpty) return null;

      if (timings.length == displayWords.length) {
        return slotsFromTimingsList(timings, clampEndMs: cueEndMs);
      }

      final alignAt = alignTimingsStart(displayWords, timings);
      if (alignAt != null) {
        return slotsFromTimingsList(
          timings.sublist(alignAt, alignAt + displayWords.length),
          clampEndMs: cueEndMs,
        );
      }

      var ti = 0;
      final out = <(double, double)>[];
      for (final dw in displayWords) {
        final dn = normalizeWordToken(dw);
        if (dn.isEmpty) continue;
        while (ti < timings.length &&
            normalizeWordToken(timings[ti].word) != dn) {
          ti++;
        }
        if (ti >= timings.length) {
          final left = displayWords.length - out.length;
          if (timings.length - ti >= left) {
            out.addAll(
              slotsFromTimingsList(
                timings.sublist(ti, ti + left),
                clampEndMs: cueEndMs,
              ),
            );
            break;
          }
          return null;
        }
        final w = timings[ti++];
        var ws = (w.start.inMilliseconds - subtitleWordLeadMs).clamp(
          0.0,
          totalMs,
        );
        var we = w.end.inMilliseconds.toDouble().clamp(0.0, cueEndMs);
        if (we - ws < 40) we = (ws + 40).clamp(0.0, cueEndMs);
        out.add((ws, we));
      }
      if (out.length != displayWords.length) return null;
      for (var i = 1; i < out.length; i++) {
        if (out[i].$1 < out[i - 1].$2 - 15) {
          final fixedStart = out[i - 1].$2 - 15;
          final fixedEnd = math.max(fixedStart + 40, out[i].$2);
          out[i] = (math.max(0, fixedStart), fixedEnd.clamp(0.0, cueEndMs));
        }
      }
      return out;
    }

    List<SubtitleWordTiming>? timingsForDisplayWords(
      List<String> displayWords,
      List<SubtitleWordTiming>? pool,
      int searchFrom,
    ) {
      if (pool == null || pool.isEmpty || displayWords.isEmpty) return null;
      final alignAt = alignTimingsStart(
        displayWords,
        pool.length > searchFrom ? pool.sublist(searchFrom) : pool,
      );
      if (alignAt == null) return null;
      final base = searchFrom + alignAt;
      if (base + displayWords.length > pool.length) return null;
      return pool.sublist(base, base + displayWords.length);
    }

    List<(double, double)> resolveWordSlots(
      double startMs,
      double endMs,
      List<String> displayWords,
      List<SubtitleWordTiming>? wordTimings,
    ) {
      if (displayWords.isEmpty) return const [];
      final wt = wordTimings;
      if (wt != null && wt.isNotEmpty) {
        if (wt.length == displayWords.length) {
          return slotsFromTimingsList(wt, clampEndMs: endMs);
        }
        final fromWhisper = wordSlotsFromWhisper(
          displayWords,
          wt,
          startMs,
          endMs,
        );
        if (fromWhisper != null && fromWhisper.length == displayWords.length) {
          return fromWhisper;
        }
      }
      return wordSlotsEven(startMs, endMs, displayWords.length);
    }

    if (cues != null && cues.isNotEmpty) {
      const endPadMs = 80.0;
      const minDurMs = 50.0;
      // Track end of last emitted dialogue to prevent cross-cue overlap
      double prevCueEnd = 0;

      for (final c in cues) {
        var startMs = c.start.inMilliseconds.toDouble().clamp(0.0, totalMs);
        var endMs = (c.end.inMilliseconds.toDouble() + endPadMs).clamp(
          0.0,
          totalMs,
        );
        // Prevent overlap with previous cue — jangan perpendek durasi cue.
        if (startMs < prevCueEnd) {
          if (endMs <= prevCueEnd) continue;
          final origDur = endMs - startMs;
          startMs = prevCueEnd;
          endMs = (startMs + origDur).clamp(0.0, totalMs);
        }
        if (endMs - startMs < minDurMs) {
          endMs = (startMs + minDurMs).clamp(0.0, totalMs);
        }
        if (endMs <= startMs) continue;

        final maxLines = captionStyle == SubtitleCaptionStyle.wordTilt ? 1 : 2;
        final cjkCue = SubtitleCaptionLayout.isMostlyCjk(c.text);
        final maxWordsFrame = cjkCue
            ? SubtitleCaptionLayout.maxCjkCharsPerFrame(style.fontSize)
            : SubtitleCaptionLayout.maxWordsPerFrame(style.fontSize);
        final maxWordsLine = cjkCue
            ? SubtitleCaptionLayout.maxCjkCharsPerLine(style.fontSize)
            : SubtitleCaptionLayout.maxWordsPerLine(style.fontSize);
        final frames = SubtitleSegmenter.segmentFrames(
          c.text,
          maxLinesPerFrame: maxLines,
          uiFontSize: style.fontSize,
        );
        if (frames.isEmpty) continue;

        final cueDur = endMs - startMs;
        var wordTimeCursor = 0;
        final fullTimings = c.wordTimings;
        var frameAnchor = startMs;

        framesLoop:
        for (var fi = 0; fi < frames.length; fi++) {
          var lines = SubtitleSegmenter.clampVisualLines(
            frames[fi],
            maxLines: maxLines,
            maxWordsPerLine: maxWordsLine,
            maxWordsTotal: maxWordsFrame,
          );
          if (lines.isEmpty) continue;

          final ws = cjkCue
              ? lines
                    .join()
                    .runes
                    .map((r) => String.fromCharCode(r))
                    .where((w) => w.trim().isNotEmpty)
                    .toList()
              : lines
                    .join(' ')
                    .split(RegExp(r'\s+'))
                    .where((w) => w.trim().isNotEmpty)
                    .toList();

          List<SubtitleWordTiming>? frameWordTimings = timingsForDisplayWords(
            ws,
            fullTimings,
            wordTimeCursor,
          );
          if (frameWordTimings != null) {
            wordTimeCursor += frameWordTimings.length;
          } else if (fullTimings != null &&
              wordTimeCursor + ws.length <= fullTimings.length) {
            frameWordTimings = fullTimings.sublist(
              wordTimeCursor,
              wordTimeCursor + ws.length,
            );
            wordTimeCursor += ws.length;
          }

          var segStart = frameAnchor;
          var segEnd = startMs + cueDur * (fi + 1) / frames.length;
          if (frameWordTimings != null && frameWordTimings.isNotEmpty) {
            final slots = resolveWordSlots(0, totalMs, ws, frameWordTimings);
            if (slots.length == ws.length) {
              segStart = slots.first.$1.clamp(startMs, totalMs);
              segEnd = (slots.last.$2 + endPadMs).clamp(
                segStart + minDurMs,
                endMs,
              );
            } else {
              segStart = frameWordTimings.first.start.inMilliseconds
                  .toDouble()
                  .clamp(startMs, totalMs);
              segEnd = (frameWordTimings.last.end.inMilliseconds + endPadMs)
                  .clamp(segStart + minDurMs, endMs);
            }
            frameAnchor = segEnd;
          } else {
            if (segEnd - segStart < minDurMs) {
              segEnd = (segStart + minDurMs).clamp(0.0, totalMs);
            }
            frameAnchor = segEnd;
          }

          final text = _escapeAssDialogue(
            applySubtitleCase(lines.join('\n'), style.caseTransform),
          );
          final displayWs = text
              .split(RegExp(r'\s+'))
              .where((w) => w.trim().isNotEmpty)
              .toList();

          // Hard line-break index: word index where line 2 starts (0 = single line).
          final lineBreakIdx = lines.length > 1
              ? (cjkCue
                    ? lines[0].runes.length
                    : lines[0]
                          .split(RegExp(r'\s+'))
                          .where((w) => w.isNotEmpty)
                          .length)
              : 0;

          String sep(int j) =>
              lineBreakIdx > 0 && j == lineBreakIdx ? r'\N' : ' ';

          final slotWindowEnd = frameWordTimings != null ? totalMs : segEnd;
          final slotWindowStart = frameWordTimings != null ? 0.0 : segStart;

          switch (captionStyle) {
            // ── basic ─────────────────────────────────────────────────────
            case SubtitleCaptionStyle.basic:
            case SubtitleCaptionStyle.appleMix:
            case SubtitleCaptionStyle.roundedStory:
              final rendered = text.replaceAll('\n', r'\N');
              buffer.writeln(
                'Dialogue: 0,${ts(segStart)},${ts(segEnd)},Basic,,0,0,0,,$rendered',
              );

            // ── word-tilt ───────────────────────────────────────────────────
            case SubtitleCaptionStyle.wordTilt:
              if (displayWs.isEmpty) continue framesLoop;
              final slots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              for (
                var wi = 0;
                wi < displayWs.length && wi < slots.length;
                wi++
              ) {
                final (wStart, wEnd) = slots[wi];
                final dur = ((wEnd - wStart) * 0.8).round().clamp(60, 400);
                final rot = wi.isEven ? -6 : 6;
                buffer.writeln(
                  'Dialogue: 0,${ts(wStart)},${ts(wEnd)},WordTilt,,0,0,0,,'
                  '{\\4a&H40&\\fscx92\\fscy92\\frz$rot'
                  '\\t(0,$dur,\\fscx100\\fscy100\\frz0)}${_escapeAssDialogue(displayWs[wi])}',
                );
              }

            // ── border-pop ──────────────────────────────────────────────────
            case SubtitleCaptionStyle.borderPop:
              if (displayWs.isEmpty) continue framesLoop;
              final slots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              final inactiveReset =
                  '{\\1c$baseC\\3c$darkC\\bord$outlineNeon\\fscx100\\fscy100}';
              for (
                var wi = 0;
                wi < displayWs.length && wi < slots.length;
                wi++
              ) {
                final (wStart, wEnd) = slots[wi];
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  if (j == wi) {
                    sb.write(
                      '{\\1c$activeC\\3c$activeBgC\\bord$boxBord\\fscx96\\fscy96'
                      '\\t(0,120,\\fscx100\\fscy100)}${displayWs[j]}$inactiveReset',
                    );
                  } else {
                    sb.write('$inactiveReset${displayWs[j]}');
                  }
                }
                buffer.writeln(
                  'Dialogue: 0,${ts(wStart)},${ts(wEnd)},NeonBase,,0,0,0,,${sb.toString()}',
                );
              }

            // ── fill-flash ──────────────────────────────────────────────────
            case SubtitleCaptionStyle.fillFlash:
              if (displayWs.isEmpty) continue framesLoop;
              final slots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              for (
                var wi = 0;
                wi < displayWs.length && wi < slots.length;
                wi++
              ) {
                final (wStart, wEnd) = slots[wi];
                if (wEnd <= wStart) continue;
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  sb.write(
                    j == wi
                        ? '{\\1c$activeC}${displayWs[j]}{\\rFillBase}'
                        : '{\\1c$baseC}${displayWs[j]}',
                  );
                }
                buffer.writeln(
                  'Dialogue: 0,${ts(wStart)},${ts(wEnd)},FillBase,,0,0,0,,${sb.toString()}',
                );
              }

            // ── karaoke-sweep ───────────────────────────────────────────────
            case SubtitleCaptionStyle.karaokeSweep:
              if (displayWs.isEmpty) continue framesLoop;
              final slots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              final kStart = slots.isNotEmpty ? slots.first.$1 : segStart;
              final kEnd = slots.isNotEmpty ? slots.last.$2 : segEnd;
              final sb = StringBuffer();
              for (var j = 0; j < displayWs.length && j < slots.length; j++) {
                if (j > 0) sb.write(sep(j));
                final durCs = ((slots[j].$2 - slots[j].$1) / 10).round().clamp(
                  1,
                  10000,
                );
                sb.write('{\\k$durCs}${displayWs[j]}');
              }
              buffer.writeln(
                'Dialogue: 0,${ts(kStart)},${ts(kEnd)},Karaoke,,0,0,0,,${sb.toString()}',
              );

            // ── punch-word ──────────────────────────────────────────────────
            case SubtitleCaptionStyle.punchWord:
              if (displayWs.isEmpty) continue framesLoop;
              final slots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              for (
                var wi = 0;
                wi < displayWs.length && wi < slots.length;
                wi++
              ) {
                final (wStart, wEnd) = slots[wi];
                if (wEnd <= wStart) continue;
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  if (j == wi) {
                    sb.write(
                      '{\\1c$activeC\\fscx100\\fscy100'
                      '\\t(0,120,\\fscx118\\fscy118)'
                      '\\t(120,240,\\fscx100\\fscy100)}${displayWs[j]}{\\rPunchBase}',
                    );
                  } else {
                    sb.write('{\\1c$baseC\\fscx100\\fscy100}${displayWs[j]}');
                  }
                }
                buffer.writeln(
                  'Dialogue: 0,${ts(wStart)},${ts(wEnd)},PunchBase,,0,0,0,,${sb.toString()}',
                );
              }

            // ── punch-reveal ────────────────────────────────────────────────
            case SubtitleCaptionStyle.punchReveal:
              if (displayWs.isEmpty) continue framesLoop;
              final slots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              for (
                var wi = 0;
                wi < displayWs.length && wi < slots.length;
                wi++
              ) {
                final (wStart, wEnd) = slots[wi];
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  if (j < wi) {
                    sb.write('{\\1c$baseC}${displayWs[j]}');
                  } else if (j == wi) {
                    sb.write(
                      '{\\1c$activeC\\fscx100\\fscy100'
                      '\\t(0,120,\\fscx118\\fscy118)'
                      '\\t(120,240,\\fscx100\\fscy100)}${displayWs[j]}{\\rRevealBase}',
                    );
                  } else {
                    sb.write('{\\alpha&HFF&}${displayWs[j]}');
                  }
                }
                buffer.writeln(
                  'Dialogue: 0,${ts(wStart)},${ts(wEnd)},RevealBase,,0,0,0,,${sb.toString()}',
                );
              }

            // ── border-reveal ───────────────────────────────────────────────
            case SubtitleCaptionStyle.borderReveal:
              if (displayWs.isEmpty) continue framesLoop;
              final slots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              final inactiveResetRev =
                  '{\\1c$baseC\\3c$darkC\\bord$outlineNeon\\fscx100\\fscy100}';
              for (
                var wi = 0;
                wi < displayWs.length && wi < slots.length;
                wi++
              ) {
                final (wStart, wEnd) = slots[wi];
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  if (j < wi) {
                    sb.write('$inactiveResetRev${displayWs[j]}');
                  } else if (j == wi) {
                    sb.write(
                      '{\\1c$activeC\\3c$activeBgC\\bord$boxBord\\fscx96\\fscy96'
                      '\\t(0,120,\\fscx100\\fscy100)}${displayWs[j]}$inactiveResetRev',
                    );
                  } else {
                    sb.write('{\\alpha&HFF&}${displayWs[j]}');
                  }
                }
                buffer.writeln(
                  'Dialogue: 0,${ts(wStart)},${ts(wEnd)},NeonBase,,0,0,0,,${sb.toString()}',
                );
              }

            // ── dual-tone ───────────────────────────────────────────────────
            case SubtitleCaptionStyle.dualTone:
              if (displayWs.isEmpty) continue framesLoop;
              final slots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              for (
                var wi = 0;
                wi < displayWs.length && wi < slots.length;
                wi++
              ) {
                final (wStart, wEnd) = slots[wi];
                if (wEnd <= wStart) continue;
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  sb.write(
                    j == wi
                        ? '{\\1c$activeC\\4c$activeBgC\\4a&H90&}${displayWs[j]}{\\rFillBase}'
                        : '{\\1c$baseC\\4a&HFF&}${displayWs[j]}',
                  );
                }
                buffer.writeln(
                  'Dialogue: 0,${ts(wStart)},${ts(wEnd)},FillBase,,0,0,0,,${sb.toString()}',
                );
              }

            // ── opus-beat ───────────────────────────────────────────────────
            case SubtitleCaptionStyle.typewriterWipe:
            case SubtitleCaptionStyle.inkUnderline:
            case SubtitleCaptionStyle.markerPaint:
            case SubtitleCaptionStyle.hopBounce:
              continue framesLoop;

            case SubtitleCaptionStyle.opusBeat:
            case SubtitleCaptionStyle.serifHaloStack:
              if (displayWs.isEmpty) continue framesLoop;
              final slots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              final beatReset =
                  '{\\1c$baseC\\4a&HFF&\\3c$darkC\\bord$outlineNeon'
                  '\\shad0\\blur0\\fscx100\\fscy100}';
              for (
                var wi = 0;
                wi < displayWs.length && wi < slots.length;
                wi++
              ) {
                final (wStart, wEnd) = slots[wi];
                if (wEnd <= wStart) continue;
                final dur = ((wEnd - wStart) * 0.6).round().clamp(60, 300);
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  if (j == wi) {
                    sb.write(
                      '{\\1c$activeC\\4c$activeBgC\\4a&H70&'
                      '\\3c$darkC\\bord$outlineNeon'
                      '\\shad6\\blur1.2\\fscx96\\fscy96'
                      '\\t(0,$dur,\\blur0.3\\fscx124\\fscy124)'
                      '\\t($dur,${dur * 2},\\fscx100\\fscy100)}${displayWs[j]}$beatReset',
                    );
                  } else {
                    sb.write('$beatReset${displayWs[j]}');
                  }
                }
                buffer.writeln(
                  'Dialogue: 0,${ts(wStart)},${ts(wEnd)},NeonBase,,0,0,0,,${sb.toString()}',
                );
              }
          }
        }
        prevCueEnd = endMs;
      }
    } else if (fallbackLines != null && fallbackLines.isNotEmpty) {
      const fbMinMs = 50.0;
      final joined = SubtitleSegmenter.normalizeCaptionText(
        fallbackLines
            .map((l) => applySubtitleCase(l, style.caseTransform))
            .join(' '),
      );
      final fbFrames = SubtitleSegmenter.segmentFrames(
        joined,
        maxLinesPerFrame: 2,
        uiFontSize: style.fontSize,
      );
      final fbMaxWords = SubtitleCaptionLayout.maxWordsPerFrame(style.fontSize);
      final fbMaxLine = SubtitleCaptionLayout.maxWordsPerLine(style.fontSize);
      if (fbFrames.isNotEmpty) {
        final n = fbFrames.length;
        for (var fi = 0; fi < n; fi++) {
          final clamped = SubtitleSegmenter.clampVisualLines(
            fbFrames[fi],
            maxLines: 2,
            maxWordsPerLine: fbMaxLine,
            maxWordsTotal: fbMaxWords,
          );
          if (clamped.isEmpty) continue;
          final seg = clamped.join(r'\N');
          final t0 = totalMs * fi / n;
          final t1 = totalMs * (fi + 1) / n;
          var a = t0;
          var b = math.max(t1, a + fbMinMs).clamp(0.0, totalMs);
          buffer.writeln('Dialogue: 0,${ts(a)},${ts(b)},Basic,,0,0,0,,$seg');
        }
      }
    }

    final content = buffer.toString();
    final dialogueCount = content
        .split('\n')
        .where((line) => line.startsWith('Dialogue:'))
        .length;
    return (content: content, dialogueCount: dialogueCount);
  }

  /// Pastikan cue 0..durasi klip; geser jika masih timestamp absolut sumber.
  List<SubtitleCue> _normalizeSubtitleCuesForRender(
    List<SubtitleCue> cues, {
    required Duration segStart,
    required Duration clipLen,
  }) {
    final clipMs = clipLen.inMilliseconds;
    if (clipMs <= 0 || cues.isEmpty) return cues;
    final segMs = segStart.inMilliseconds;
    final minStart = cues.map((c) => c.start.inMilliseconds).reduce(math.min);
    final maxEnd = cues.map((c) => c.end.inMilliseconds).reduce(math.max);
    final looksAbsolute = segMs > 0 && minStart >= segMs - 400;
    final spansBeyondClip = maxEnd > clipMs + 800;

    return cues
        .map((c) {
          var st = c.start.inMilliseconds;
          var en = c.end.inMilliseconds;
          if (looksAbsolute || spansBeyondClip) {
            st -= segMs;
            en -= segMs;
          }
          st = st.clamp(0, clipMs);
          final minEndMs = math.min(st + 40, clipMs);
          en = en.clamp(minEndMs, clipMs);
          final start = Duration(milliseconds: st);
          final end = Duration(milliseconds: en);
          return SubtitleCue(
            start: start,
            end: end,
            text: c.text,
            wordTimings: SubtitleCue.wordTimingsInWindow(
              c.wordTimings,
              start,
              end,
            ),
          );
        })
        .where((c) => c.end > c.start)
        .toList();
  }

  /// fontsdir FFmpeg: hanya satu .ttf — hindari fonts.conf / file lain di folder yang sama.
  Future<({String fontsDir, String assFontName})> _prepareSubtitleBurnFonts(
    SubtitleFontKey key,
  ) async {
    final asset =
        _subtitleFontAsset[key] ?? _subtitleFontAsset[SubtitleFontKey.arial]!;
    final fileName = asset.split('/').last;
    final assFontName = fileName.replaceAll(
      RegExp(r'\.(ttf|otf)$', caseSensitive: false),
      '',
    );

    final tempDir = await getTemporaryDirectory();
    final fontsDir = Directory(
      '${tempDir.path}/klippod_burn_${key.name}_${DateTime.now().microsecondsSinceEpoch}',
    );
    if (await fontsDir.exists()) {
      await fontsDir.delete(recursive: true);
    }
    await fontsDir.create(recursive: true);

    final byteData = await rootBundle.load(asset);
    await File('${fontsDir.path}/$fileName').writeAsBytes(
      byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      ),
      flush: true,
    );

    debugPrint('Subtitle burn fontsdir=${fontsDir.path} font=$assFontName');
    return (fontsDir: fontsDir.path, assFontName: assFontName);
  }

  /// Pass 2: burn ASS ke video yang sudah di-render (AF + overlay).
  Future<File> _burnSubtitlesOnVideo({
    required File input,
    required File assFile,
    required RenderQuality quality,
    void Function(double fraction)? onProgress,
  }) async {
    if (!await input.exists()) {
      throw Exception('Video sumber subtitle pass tidak ditemukan.');
    }
    if (!await assFile.exists()) {
      throw Exception('File ASS subtitle tidak ditemukan.');
    }
    final assBytes = await assFile.length();
    if (assBytes < 32) {
      throw Exception('File ASS terlalu kecil ($assBytes byte).');
    }
    await getFontPath();

    final escapedPath = _escapeFilterPath(assFile.path);
    const subFilter = 'subtitles=filename=';
    final primaryFilter = '$subFilter$escapedPath';
    final dir = await _resolveOutputDir();
    final output = File(
      '${dir.path}/klippod_subburn_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );

    Future<void> runCmd(List<String> cmd, String label) async {
      debugPrint('FFmpeg $label: ${cmd.join(' ')}');
      final session = await FFmpegKit.executeWithArguments(cmd);
      final rc = await session.getReturnCode();
      if (rc == null || !rc.isValueSuccess()) {
        final logs = (await session.getAllLogsAsString()) ?? '';
        throw Exception('$label gagal: $logs');
      }
    }

    List<String> videoCmd(String vf) => [
      '-y',
      '-i',
      input.path,
      '-vf',
      vf,
      '-c:v',
      'libx264',
      '-preset',
      _x264Preset(quality),
      '-pix_fmt',
      'yuv420p',
      '-b:v',
      _videoBitrate(quality),
      '-c:a',
      'copy',
      '-tag:v',
      'avc1',
      '-movflags',
      '+faststart',
      output.path,
    ];

    try {
      onProgress?.call(0.05);
      await runCmd(videoCmd(primaryFilter), 'subtitle pass');
      onProgress?.call(1.0);
    } catch (e) {
      final logs = e.toString();
      if (logs.contains('No such filter') ||
          logs.contains('Filter not found')) {
        throw Exception(
          'Filter subtitle tidak tersedia di FFmpeg perangkat ini. '
          'Pastikan app versi terbaru sudah terinstall.',
        );
      }
      rethrow;
    }

    if (input.path != output.path && await input.exists()) {
      await input.delete();
    }
    return output;
  }

  String _subtitleFontName(SubtitleFontKey key) {
    final asset =
        _subtitleFontAsset[key] ?? _subtitleFontAsset[SubtitleFontKey.arial]!;
    final fileName = asset.split('/').last;
    return fileName.replaceAll(
      RegExp(r'\.(ttf|otf)$', caseSensitive: false),
      '',
    );
  }

  Future<VideoSourceInfo> _probeFile(File file) async {
    final size = await file.length();
    final session = await FFprobeKit.getMediaInformation(file.path);
    final info = session.getMediaInformation();
    final durationSeconds = double.tryParse(info?.getDuration() ?? '0') ?? 0;
    final duration = Duration(milliseconds: (durationSeconds * 1000).round());
    var width = 0;
    var height = 0;
    String? codecName;
    var hasAudio = false;
    final streams = info?.getStreams();
    if (streams != null) {
      for (final s in streams) {
        final props = s.getAllProperties();
        final type = props?['codec_type']?.toString().toLowerCase() ?? '';
        if (type == 'audio') {
          hasAudio = true;
          continue;
        }
        if (type != 'video') continue;
        codecName = s.getCodec() ?? codecName;
        if (width == 0 && s.getWidth() != null && s.getHeight() != null) {
          width = s.getWidth()!;
          height = s.getHeight()!;
        }
      }
    }
    return VideoSourceInfo(
      duration: duration,
      width: width,
      height: height,
      sizeBytes: size,
      codecName: codecName,
      hasAudio: hasAudio,
    );
  }
}

class _AfCropSegment {
  final double t0;
  final double t1;
  final int cx0;
  final int cy0;
  final int cx1;
  final int cy1;

  const _AfCropSegment({
    required this.t0,
    required this.t1,
    required this.cx0,
    required this.cy0,
    required this.cx1,
    required this.cy1,
  });
}

class _OverlayRawInput {
  final File file;
  final int width;
  final int height;

  const _OverlayRawInput({
    required this.file,
    required this.width,
    required this.height,
  });
}

class _TargetDims {
  final int width;
  final int height;
  final bool sharpen;

  const _TargetDims({
    required this.width,
    required this.height,
    this.sharpen = false,
  });
}

class _FilterSpec {
  final String? vf;
  final String? complex;
  final String? videoOutLabel;
  final String? audioOutLabel;

  const _FilterSpec({
    this.vf,
    this.complex,
    this.videoOutLabel,
    this.audioOutLabel,
  });
}

class _FilterChainSpec {
  final List<String> parts;
  final String outLabel;
  final String? filterPart;
  final bool isComplex;

  const _FilterChainSpec({
    this.parts = const [],
    this.outLabel = '',
    this.filterPart,
    this.isComplex = false,
  });
}

class _OverlayTimingSpec {
  final String enableExpr;
  final String alphaExpr;
  final String? yExpr;

  const _OverlayTimingSpec({
    required this.enableExpr,
    required this.alphaExpr,
    this.yExpr,
  });
}
