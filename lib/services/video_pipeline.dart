import 'video_preset.dart';
import 'depth_template.dart';
import 'depth_moments.dart';
import 'portrait.dart' show studioTemp;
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
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_edge_tts/flutter_edge_tts.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/auto_focus_result.dart';
import '../models/clip_scene.dart';
import '../models/clip_models.dart';
import 'auto_focus_analyzer.dart';
import 'bgm_segments.dart';
import 'process_recovery.dart';
import 'emphasis_zoom.dart';
import 'render/capcut_native_engine.dart';
import 'render/duet_column_layout.dart';
import 'subtitle_typewriter_wipe.dart';
import '../utils/auto_subtitle_size.dart';
import '../utils/device_memory.dart';
import '../utils/text_utils.dart';
import '../utils/title_card_layout.dart';
import '../utils/overlay_text_layout.dart';
import 'subtitle_ink_underline.dart';
import 'subtitle_marker_paint.dart';
import 'subtitle_hop_bounce.dart';
import 'apple_mix_ass.dart';
import 'apple_mix_design.dart';
import 'clip_sfx.dart';
import 'rounded_story.dart';
import 'rounded_video.dart';
import 'stamp_slam.dart';
import 'stamp_slam_paint.dart';
import 'project_defaults.dart';
import 'title_hook_motion.dart';
import 'title_motion_paint.dart';
import 'title_face_avoid.dart';

final videoPipelineProvider = Provider<VideoPipeline>((ref) {
  return VideoPipeline();
});

/// CapCut-style orchestrator (Phase 3):
/// 1) Native MediaCodec+GLES when no ASS/complex filters (fast path)
/// 2) FFmpeg identical filter graph + h264_mediacodec (ASS/layout parity)
/// 3) libx264 fallback if HW encode fails
///
/// Frozen pre-rewrite backup: [video_pipeline_old.dart] (`VideoPipelineOld`).
class VideoPipeline {
  File? _source;
  VideoSourceInfo? _info;
  String? lastOutputPath;
  String? _fontPath;
  static bool _ffmpegFontConfigured = false;
  static const _fontSetupGeneration = 5;
  static int _fontSetupGenerationApplied = 0;
  int? _activeRenderSessionId;
  bool _cancelRequested = false;

  /// Semua platform pakai `subtitles=` (JamaisMagic full-gpl-16kb: libass + mediacodec).
  Future<String> _resolveSubtitleBurnMode() async => 'subtitles';

  /// Pass 2 hanya untuk layout gamer/dual (graph kompleks).
  /// Standard + Auto Focus + subtitle = satu pass (lebih cepat, seperti desktop).
  bool _needsSubtitleTwoPass({GamerLayoutConfig? gamerLayout}) {
    final layout = gamerLayout;
    if (layout != null && layout.mode != LayoutMode.standard) return true;
    return false;
  }

  /// Reset flag batal sebelum memulai sesi render baru (mis. split loop),
  /// supaya sisa flag dari cancel sebelumnya tidak langsung menggagalkan render.
  void resetCancelFlag() {
    _cancelRequested = false;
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

    if (ratio == RatioOption.portrait916 || ratio == RatioOption.rounded) {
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
    // Dipakai pada blur @ ~1/4 resolusi (lihat _blurBgChain).
    return switch (_activeFilterQuality) {
      RenderQuality.lite => 1.5,
      RenderQuality.standard => 2.0,
      RenderQuality.high => 2.5,
    };
  }

  /// CapCut-like: blur di resolusi kecil lalu upscale — jauh lebih murah di CPU,
  /// look fill background tetap soft (bukan frame utama).
  String _blurBgChain({
    required String inLabel,
    required String outLabel,
    required int targetW,
    required int targetH,
  }) {
    int even(int v) => v < 2 ? 2 : (v.isEven ? v : v + 1);
    final bw = even((targetW / 4).round());
    final bh = even((targetH / 4).round());
    final sigma = Platform.isAndroid ? _blurSigmaAndroid : 5.0;
    return '[$inLabel]scale=$bw:$bh:force_original_aspect_ratio=increase:flags=fast_bilinear,'
        'setsar=1,crop=$bw:$bh:(iw-ow)/2:(ih-oh)/2,gblur=sigma=$sigma,'
        'scale=$targetW:$targetH:flags=fast_bilinear,setsar=1[$outLabel]';
  }

  (_FilterSpec, String) _buildFilter({
    required RatioOption ratio,
    required _TargetDims dims,
    String? overlayImageInputLabel,
    String? overlayTextInputLabel,
    String? titleCardTextInputLabel,
    String? ctaCardTextInputLabel,
    StampSlamPlacement? stampSlam,
    String? subtitleBurnMode,
    List<SubtitleCue>? subtitleCues,
    File? tempSubtitleFile,
    SubtitleStyle? style,
    OverlayConfig? overlay,
    OverlayConfig? titleCardOverlay,
    OverlayConfig? ctaCardOverlay,
    GamerLayoutConfig? gamerLayout,
    required Duration segmentDuration,
    required Duration segmentStart,
    required VideoSourceInfo info,
    VideoSourceInfo? secondaryInfo,
    bool addWatermark = false,
    bool skipLayout = false,
    AutoFocusResult? autoFocus,
    bool deferSubtitleBurn = false,
    bool emphasisZoom = false,
    List<String>? emphasisKeywords,
    List<RoundedStoryBeat>? roundedStoryBeats,
    DepthPass? depth,
    VideoPresetPlan? presetPlan,
    String? columnLeftDimEnable,
    String? columnRightDimEnable,
  }) {
    final debug = StringBuffer();
    final rawLayoutMode = gamerLayout?.mode ?? LayoutMode.standard;
    final missingSecondary =
        layoutModeUsesSecondaryVideo(rawLayoutMode) && secondaryInfo == null;
    final layoutMode = missingSecondary ? LayoutMode.standard : rawLayoutMode;
    if (missingSecondary) {
      debug.writeln(
        rawLayoutMode == LayoutMode.columnSplit
            ? 'Kolom Duet dinonaktifkan: Video 2 tidak ada → layout standard.'
            : 'Dual split dinonaktifkan: video kedua tidak ada → pakai layout standard.',
      );
    }
    debug.writeln('Layout mode: ${layoutMode.name}');
    debug.writeln('Segment duration: ${segmentDuration.inMilliseconds} ms');

    String? vfChain;
    final complexParts = <String>[];
    String currentLabel = '[0:v]';

    if (!skipLayout && layoutMode == LayoutMode.standard) {
      if (ratio == RatioOption.rounded) {
        // Desktop: square cover → (story camera zoom) → rounded card mask.
        // Rounded Story selalu bg hitam; format Rounded ikut pilihan fill.
        final frame = roundedStoryBeats != null;
        final bg = !frame && gamerLayout?.backgroundFill == BackgroundFill.blur
            ? 'blur'
            : 'black';
        final w = dims.width;
        final chain = [
          'scale=$w:$w:force_original_aspect_ratio=increase,crop=$w:$w',
          if (frame) roundedStoryCameraFilter(roundedStoryBeats, w),
          roundedVideoFilter(w, dims.height, background: bg),
        ].where((part) => part.isNotEmpty).join(',');
        if (bg == 'blur') {
          // Graph multi-chain (split/overlay) → wajib filter_complex.
          complexParts.add('$currentLabel$chain[rounded_base]');
          currentLabel = '[rounded_base]';
        } else {
          vfChain = chain;
        }
        debug.writeln(
          'Rounded ${frame ? 'story frame' : 'format'} card bg=$bg ${w}x${dims.height}',
        );
      } else if (ratio == RatioOption.portrait916 &&
          gamerLayout?.sideShade != null) {
        // Podcast Side: SELALU contain×zoom (desktop), jangan cover-AF.
        // Cover×faceScale=2.55 bikin crop ekstrem (cuma tangan yang keliatan).
        final clipSec = segmentDuration.inMilliseconds / 1000.0;
        List<AutoFocusTrackPoint>? podcastTrack;
        if (autoFocus?.hasSingleTrack == true) {
          var smoothTrack = autoFocus!.followsSpeaker
              ? autoFocus.track
              : _smoothTrackForPan(autoFocus.track, clipSec);
          if (!autoFocus.followsSpeaker &&
              gamerLayout?.autoFaceFocusMode ==
                  AutoFaceFocusMode.twoSpeakerLock) {
            smoothTrack = _snapTwoSpeakerTrack(smoothTrack);
          }
          final biasX = gamerLayout?.autoFocusBiasX ?? 0.0;
          if (biasX.abs() >= 0.01) {
            smoothTrack = [
              for (final p in smoothTrack)
                AutoFocusTrackPoint(
                  t: p.t,
                  offsetX: (p.offsetX + biasX).clamp(-1.0, 1.0),
                  offsetY: p.offsetY,
                ),
            ];
          }
          podcastTrack = _trackForAndroidExpr(smoothTrack);
        }
        vfChain = _buildPodcastSideViewportFilter(
          gamerLayout!,
          dims,
          info,
          debug,
          track: podcastTrack,
        );
        debug.writeln(
          podcastTrack == null
              ? 'Podcast Side viewport (contain×zoom, static)'
              : 'Podcast Side viewport (contain×zoom + AF track)',
        );
      } else if (ratio == RatioOption.portrait916 &&
          autoFocus?.hasSingleTrack == true) {
        final clipSec = segmentDuration.inMilliseconds / 1000.0;
        final burnSubsInGraph =
            tempSubtitleFile != null && (subtitleCues?.isNotEmpty ?? false);
        final followsSpeaker = autoFocus!.followsSpeaker;
        var smoothTrack = followsSpeaker
            ? autoFocus.track
            : _smoothTrackForPan(autoFocus.track, clipSec);
        if (!followsSpeaker &&
            gamerLayout?.autoFaceFocusMode ==
                AutoFaceFocusMode.twoSpeakerLock) {
          smoothTrack = _snapTwoSpeakerTrack(smoothTrack);
        }
        final renderTrack = followsSpeaker
            ? smoothTrack
            : _trackForAndroidExpr(smoothTrack);
        final focusScale = autoFocus.singleFocusScale.clamp(1.0, 1.35);
        final useChunked =
            Platform.isAndroid && !_trackExpressionFitsAndroid(renderTrack);
        if (useChunked) {
          final spec = _buildAutoFocusChunkedFilterSpec(
            inputLabel: currentLabel,
            track: smoothTrack,
            clipDurationSec: clipSec,
            focusScale: focusScale,
            dims: dims,
            info: info,
            debug: debug,
            maxSegments: burnSubsInGraph ? 22 : _afMaxConcatSegments,
            alignToTrack: followsSpeaker,
          );
          complexParts.addAll(spec.parts);
          currentLabel = spec.outLabel;
        } else {
          vfChain = _buildAutoFocusTrackFilter(
            track: renderTrack,
            focusScale: focusScale,
            dims: dims,
            info: info,
            debug: debug,
          );
        }
      } else if (ratio == RatioOption.portrait916 &&
          gamerLayout?.autoFocusEnabled == true &&
          (autoFocus == null || !autoFocus.hasSingleTrack)) {
        // AF tanpa track: framing face params dengan cover (bukan contain).
        final layout = gamerLayout!;
        final zoom = layout.faceScale.clamp(1.0, 5.0);
        final offsetX = (-layout.faceX).clamp(-1.0, 1.0);
        final offsetY = (-layout.faceY).clamp(-1.0, 1.0);
        vfChain = _buildCoverViewportFilter(
          zoom: zoom,
          offsetX: offsetX,
          offsetY: offsetY,
          targetW: dims.width,
          targetH: dims.height,
          srcW: info.width,
          srcH: info.height,
        );
        debug.writeln('Auto Focus fallback: cover face viewport');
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
        vfChain = depth==null && presetPlan==null ? _buildStandardFilter(gamerLayout, dims, info, debug) :
          _buildCoverViewportFilter(zoom:(gamerLayout?.gameScale??1.0).clamp(1.0,5.0),
          offsetX:-(gamerLayout?.gameOffsetX??0),offsetY:-(gamerLayout?.gameOffsetY??0),
          targetW:dims.width,targetH:dims.height,srcW:info.width,srcH:info.height);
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
    } else if (!skipLayout && layoutMode == LayoutMode.columnSplit) {
      final spec = _buildColumnSplitFilter(
        dims,
        info,
        secondaryInfo!,
        segmentDuration,
        debug,
        leftDimEnable: columnLeftDimEnable,
        rightDimEnable: columnRightDimEnable,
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

    if(depth!=null){
      ensureComplexChain();
      currentLabel=depth.append(complexParts,currentLabel);
    }
    if (presetPlan != null) {
      ensureComplexChain();
      currentLabel = presetPlan.append(complexParts, currentLabel, dims.width, dims.height);
    }
    final sideShade = gamerLayout?.sideShade;
    if (!skipLayout && sideShade != null) {
      ensureComplexChain();
      final shadeW = (dims.width * sideShade.widthFrac.clamp(0.12, 0.7))
          .round()
          .clamp(2, dims.width);
      final opacity = sideShade.opacity.clamp(0.05, 0.95).toStringAsFixed(3);
      final durationSec = math
          .max(0.1, segmentDuration.inMilliseconds / 1000.0)
          .toStringAsFixed(3);
      final isLeft = sideShade.side == SideShadeSide.left;
      final alphaExpr = isLeft ? '$opacity*255*(1-X/W)' : '$opacity*255*(X/W)';
      complexParts.add(
        "color=c=black:s=${shadeW}x${dims.height}:d=$durationSec,"
        "format=rgba,geq=r=0:g=0:b=0:a='$alphaExpr'[side_shade]",
      );
      complexParts.add(
        '$currentLabel[side_shade]overlay='
        '${isLeft ? 0 : dims.width - shadeW}:0:shortest=1[side_shaded]',
      );
      currentLabel = '[side_shaded]';
      debug.writeln(
        'Side shade: ${isLeft ? 'left' : 'right'} '
        'width=$shadeW opacity=$opacity',
      );
    }

    if (!skipLayout &&
        emphasisZoom &&
        layoutMode == LayoutMode.standard &&
        ratio != RatioOption.original &&
        ratio != RatioOption.rounded) {
      final durationSec = segmentDuration.inMilliseconds / 1000.0;
      final emphasisSegments = [
        for (final cue in subtitleCues ?? const <SubtitleCue>[])
          EmphasisWordSeg(
            start: cue.start.inMilliseconds / 1000.0,
            end: cue.end.inMilliseconds / 1000.0,
            text: cue.text,
            words: cue.wordTimings
                ?.map(
                  (word) => EmphasisWordTiming(
                    start: word.start.inMilliseconds / 1000.0,
                    end: word.end.inMilliseconds / 1000.0,
                    text: word.word,
                  ),
                )
                .toList(),
          ),
      ];
      final opts = EmphasisZoomOpts(
        keywords: emphasisKeywords,
        durationSec: durationSec,
      );
      var pulses = pickEmphasisPulses(emphasisSegments, opts: opts);
      final faceTrack = autoFocus?.track.isNotEmpty == true
          ? [
              for (final point in autoFocus!.track)
                FaceTrackPoint(
                  t: point.t,
                  offsetX: point.offsetX,
                  offsetY: point.offsetY,
                ),
            ]
          : null;
      if (faceTrack != null) {
        final before = pulses.length;
        pulses = filterPulsesOnStableFace(
          pulses,
          faceTrack,
          durationSec: durationSec,
        );
        debug.writeln('Emphasis zoom stable-face: $before → ${pulses.length}');
      }
      // Desktop fallback: kalau kosong setelah gate, coba beat ritmis.
      if (pulses.isEmpty && durationSec > 10) {
        final retry = pickEmphasisPulses(const [], opts: opts);
        var gated = faceTrack != null
            ? filterPulsesOnStableFace(
                retry,
                faceTrack,
                durationSec: durationSec,
                maxSpread: 0.16,
              )
            : retry;
        // Mobile AF sering jitter → kalau tetap kosong, pakai ritmis tanpa gate
        // supaya zoom tetap terlihat (peak 12% tetap halus).
        if (gated.isEmpty) gated = retry;
        pulses = gated;
        debug.writeln('Emphasis zoom fallback pulses: ${pulses.length}');
      }
      final suffix = buildEmphasisZoomFilterSuffix(
        pulses,
        dims.width,
        dims.height,
        opts: opts,
      );
      if (suffix != null) {
        ensureComplexChain();
        complexParts.add('$currentLabel$suffix[emphasis_zoom]');
        currentLabel = '[emphasis_zoom]';
        debug.writeln('Emphasis zoom: ${pulses.length} pulse(s)');
      } else if (emphasisZoom) {
        debug.writeln('Emphasis zoom enabled but no filter built');
      }
    }

    final overlayEnabled = overlay?.enabled == true;
    final titleCard = titleCardOverlay;
    final stamp = stampSlam;
    if (titleCard != null &&
        titleCard.enabled &&
        (titleCard.text?.trim().isNotEmpty ?? false)) {
      if (titleCardTextInputLabel == null) {
        debug.writeln('Title card skipped: raw input tidak tersedia.');
      } else if (stamp != null &&
          (titleCard.titleStyle == ClipTitleTemplateId.stampSlam ||
              titleCard.titleStyle == ClipTitleTemplateId.ketik ||
              titleCard.titleStyle == ClipTitleTemplateId.glitch)) {
        ensureComplexChain();
        complexParts.add(
          stampSlamOverlayChain(
            baseLabel: currentLabel,
            stampLabel: titleCardTextInputLabel,
            placement: stamp,
          ),
        );
        currentLabel = '[stamp_v]';
        debug.writeln(
          'Title motion (${titleCard.titleStyle.name}): ${stamp.width}x${stamp.height} '
          '@(${stamp.x},${stamp.y}) '
          't=${stamp.relStart.toStringAsFixed(2)}+'
          '${stamp.visibleSec.toStringAsFixed(2)}s '
          '${stamp.frames}f',
        );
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
    final ctaCard = ctaCardOverlay;
    if (ctaCard != null &&
        ctaCard.enabled &&
        (ctaCard.text?.trim().isNotEmpty ?? false)) {
      if (ctaCardTextInputLabel == null) {
        debug.writeln('CTA card skipped: raw input tidak tersedia.');
      } else {
        ensureComplexChain();
        final spec = _buildOverlayTextImageFilter(
          currentLabel: currentLabel,
          textInputLabel: ctaCardTextInputLabel,
          overlay: ctaCard,
          segmentDuration: segmentDuration,
          segmentStart: segmentStart,
          debug: debug,
        );
        complexParts.add(spec.filterPart ?? '');
        currentLabel = spec.outLabel;
        debug.writeln('CTA end card applied');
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
            segmentDuration: segmentDuration,
            segmentStart: segmentStart,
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

    if (stamp != null &&
        titleCard?.titleStyle == ClipTitleTemplateId.stampSlam &&
        titleCard?.enabled == true) {
      ensureComplexChain();
      complexParts.add(
        stampSlamShakeChain(
          inputLabel: currentLabel,
          width: dims.width,
          height: dims.height,
          relStart: stamp.relStart,
        ),
      );
      currentLabel = '[stamp_shake]';
    }

    String? audioOutLabel;
    if (layoutModeUsesSecondaryVideo(layoutMode) && secondaryInfo != null) {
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
      final safeW = srcW < 2 ? targetW : srcW;
      final safeH = srcH < 2 ? targetH : srcH;
      final scaleX = targetW / safeW;
      final scaleY = targetH / safeH;
      return math.max(scaleX, scaleY);
    }

    int evenUp(int v) => v.isEven ? v : v + 1;

    const sharpenFilter = '';
    final safeSrcW = srcW < 2 ? targetW : srcW;
    final safeSrcH = srcH < 2 ? targetH : srcH;
    final baseScale = coverScale(safeSrcW, safeSrcH, targetW, targetH) * scale;
    final scaledW = evenUp((safeSrcW * baseScale).round())
        .clamp(targetW, targetW * 8);
    final scaledH = evenUp((safeSrcH * baseScale).round())
        .clamp(targetH, targetH * 8);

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

  /// Podcast Side / desktop cover viewport.
  /// Desktop cut-video default = contain × zoom (bukan cover) → boleh letterbox.
  /// Offset convention = desktop: crop/pad = center + offset*(range/2).
  /// Mobile preview gameOffset positif = wajah kanan → render offset = -gameOffset.
  /// [track] = AF offsets (sudah di-bias) untuk crop dinamis mengikuti muka.
  String _buildPodcastSideViewportFilter(
    GamerLayoutConfig layout,
    _TargetDims dims,
    VideoSourceInfo info,
    StringBuffer debug, {
    List<AutoFocusTrackPoint>? track,
  }) {
    var zoom = (layout.gameScale > 1.01 ? layout.gameScale : layout.faceScale)
        .clamp(1.0, 5.0);
    // Tanpa AF track + sumber sudah portrait: zoom 2.55 crop ke dada/tangan.
    // Turunkan supaya muka di sekitar tengah masih masuk frame.
    final hasTrack = track != null && track.isNotEmpty;
    if (!hasTrack && info.height >= info.width) {
      zoom = math.min(zoom, 1.45);
      debug.writeln('Podcast zoom clamped to $zoom (portrait src, no AF)');
    }
    final panX = layout.gameScale > 1.01 || layout.gameOffsetX.abs() > 0.001
        ? layout.gameOffsetX
        : layout.faceX;
    final panY = layout.gameScale > 1.01 || layout.gameOffsetY.abs() > 0.001
        ? layout.gameOffsetY
        : layout.faceY;
    // Desktop templateFaceToViewport: offset = -face
    // Kalau ada AF track, offset template hanya fallback di ujung track.
    final offsetX = (-panX).clamp(-1.0, 1.0);
    final offsetY = (-panY).clamp(-1.0, 1.0);
    debug.writeln(
      'Podcast viewport zoom=${zoom.toStringAsFixed(3)} '
      'offset=($offsetX,$offsetY) from pan=($panX,$panY) '
      'track=${track?.length ?? 0}',
    );
    return _buildDesktopContainViewportFilter(
      zoom: zoom,
      offsetX: offsetX,
      offsetY: offsetY,
      targetW: dims.width,
      targetH: dims.height,
      srcW: info.width,
      srcH: info.height,
      debug: debug,
      track: track,
    );
  }

  /// Mirror desktop `buildViewportFilter` (contain × zoom, pad+crop / crop).
  String _buildDesktopContainViewportFilter({
    required double zoom,
    required double offsetX,
    required double offsetY,
    required int targetW,
    required int targetH,
    required int srcW,
    required int srcH,
    required StringBuffer debug,
    List<AutoFocusTrackPoint>? track,
  }) {
    int evenUp(int v) {
      final n = v < 2 ? 2 : v;
      return n.isEven ? n : n + 1;
    }

    final containScale = math.min(targetW / srcW, targetH / srcH);
    final effectiveScale = containScale * zoom.clamp(1.0, 5.0);
    var scaledW = evenUp((srcW * effectiveScale).round());
    var scaledH = evenUp((srcH * effectiveScale).round());

    String cropAxisExpr(
      int range,
      double fallback, {
      required bool horizontal,
    }) {
      if (range < 2) return '0';
      if (track == null || track.isEmpty) {
        return ((range / 2) + fallback * (range / 2))
            .round()
            .clamp(0, range)
            .toString();
      }
      return _trackExpression(track, range, horizontal: horizontal);
    }

    // Pad + crop when one side still smaller than target (letterbox / pillarbox).
    if (scaledW <= targetW || scaledH <= targetH) {
      final padW = math.max(targetW, scaledW);
      final padH = math.max(targetH, scaledH);
      final padXRange = padW - scaledW;
      final padYRange = padH - scaledH;
      final padX = ((padXRange / 2) + offsetX * (padXRange / 2)).floor().clamp(
        0,
        math.max(0, padXRange),
      );
      final padY = ((padYRange / 2) + offsetY * (padYRange / 2)).floor().clamp(
        0,
        math.max(0, padYRange),
      );
      final cropXRange = math.max(0, padW - targetW);
      final cropYRange = math.max(0, padH - targetH);
      final cropXExpr = cropAxisExpr(cropXRange, offsetX, horizontal: true);
      final cropYExpr = cropAxisExpr(cropYRange, offsetY, horizontal: false);
      debug.writeln(
        'Podcast contain pad+crop scaled=${scaledW}x$scaledH '
        'pad=${padW}x$padH@$padX,$padY cropRange=$cropXRange,$cropYRange',
      );
      return [
        'scale=$scaledW:$scaledH:$_scaleFlags',
        'setsar=1',
        'pad=$padW:$padH:$padX:$padY:black',
        "crop=$targetW:$targetH:x='$cropXExpr':y='$cropYExpr'",
      ].join(',');
    }

    // Both sides overflow → pure crop.
    final cropXRange = scaledW - targetW;
    final cropYRange = scaledH - targetH;
    final cropXExpr = cropAxisExpr(cropXRange, offsetX, horizontal: true);
    final cropYExpr = cropAxisExpr(cropYRange, offsetY, horizontal: false);
    debug.writeln(
      'Podcast contain crop scaled=${scaledW}x$scaledH '
      'cropRange=$cropXRange,$cropYRange',
    );
    return [
      'scale=$scaledW:$scaledH:$_scaleFlags',
      'setsar=1',
      "crop=$targetW:$targetH:x='$cropXExpr':y='$cropYExpr'",
    ].join(',');
  }

  String _buildCoverViewportFilter({
    required double zoom,
    required double offsetX,
    required double offsetY,
    required int targetW,
    required int targetH,
    required int srcW,
    required int srcH,
  }) {
    double coverScale(int srcW, int srcH, int targetW, int targetH) {
      final scaleX = targetW / srcW;
      final scaleY = targetH / srcH;
      return math.max(scaleX, scaleY);
    }

    int evenUp(int v) => v.isEven ? v : v + 1;

    final baseScale = coverScale(srcW, srcH, targetW, targetH) * zoom;
    final scaledW = evenUp((srcW * baseScale).round())
        .clamp(targetW, targetW * 8);
    final scaledH = evenUp((srcH * baseScale).round())
        .clamp(targetH, targetH * 8);

    if (scaledW >= targetW && scaledH >= targetH) {
      final maxCropX = scaledW - targetW;
      final maxCropY = scaledH - targetH;
      // Desktop: crop = range/2 + offset * (range/2)
      final cropX = ((maxCropX / 2) + (maxCropX / 2) * offsetX).round().clamp(
        0,
        maxCropX,
      );
      final cropY = ((maxCropY / 2) + (maxCropY / 2) * offsetY).round().clamp(
        0,
        maxCropY,
      );
      return [
        'scale=$scaledW:$scaledH:$_scaleFlags',
        'setsar=1',
        'crop=$targetW:$targetH:$cropX:$cropY',
      ].join(',');
    }

    return [
      'scale=$targetW:$targetH:force_original_aspect_ratio=decrease:$_scaleFlags',
      'setsar=1',
      'pad=$targetW:$targetH:(ow-iw)/2:(oh-ih)/2:black',
    ].join(',');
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
        focusScale.clamp(1.0, 6.0);
    final curW = evenUp((info.width * baseScale).round())
        .clamp(2, dims.width * 8)
        .toInt();
    final curH = evenUp((info.height * baseScale).round())
        .clamp(2, dims.height * 8)
        .toInt();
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
  List<AutoFocusTrackPoint> _snapTwoSpeakerTrack(
    List<AutoFocusTrackPoint> track,
  ) {
    return [
      for (final p in track)
        AutoFocusTrackPoint(
          t: p.t,
          offsetX: p.offsetX.abs() < 0.18
              ? (p.offsetX < 0 ? -0.32 : 0.32)
              : p.offsetX,
          offsetY: p.offsetY,
        ),
    ];
  }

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

  /// Segmen tepat di titik track (mode pembicara) supaya pindah orang tidak
  /// tersebar ke segmen seragam. Null kalau segmen melebihi [maxSegments].
  List<_AfCropSegment>? _afTrackAlignedSegments({
    required List<AutoFocusTrackPoint> track,
    required double clipDurationSec,
    required int maxX,
    required int maxY,
    required int maxSegments,
    required StringBuffer debug,
  }) {
    if (track.length < 2 || clipDurationSec <= 0) return null;
    _AfCropSegment seg(double t0, double t1, {double? holdAt}) {
      double off(double t, bool h) =>
          _interpTrackOffset(track, holdAt ?? t, horizontal: h);
      return _AfCropSegment(
        t0: t0,
        t1: t1,
        cx0: _offsetToCropPx(off(t0, true), maxX),
        cy0: _offsetToCropPx(off(t0, false), maxY),
        cx1: _offsetToCropPx(off(t1, true), maxX),
        cy1: _offsetToCropPx(off(t1, false), maxY),
      );
    }

    final times = <double>[0];
    for (final p in track) {
      final t = p.t.clamp(0.0, clipDurationSec).toDouble();
      if (t - times.last >= 0.05 && clipDurationSec - t >= 0.05) times.add(t);
    }
    times.add(clipDurationSec);
    if (times.length - 1 <= maxSegments) {
      debug.writeln('Auto Focus plan: ${times.length - 1} speaker-aligned segments');
      return [
        for (var i = 0; i < times.length - 1; i++) seg(times[i], times[i + 1]),
      ];
    }

    // Terlalu banyak titik: transisi jadi potongan langsung di tengahnya.
    final holds = <(double, double)>[];
    for (var i = 0; i < track.length - 1; i++) {
      final a = track[i], b = track[i + 1];
      if (a.offsetX == b.offsetX && a.offsetY == b.offsetY && b.t > a.t) {
        holds.add((a.t, b.t));
      }
    }
    if (holds.isEmpty || holds.length > maxSegments) return null;
    final out = <_AfCropSegment>[];
    var start = 0.0;
    for (var i = 0; i < holds.length; i++) {
      final end = i == holds.length - 1
          ? clipDurationSec
          : ((holds[i].$2 + holds[i + 1].$1) / 2)
                .clamp(start, clipDurationSec)
                .toDouble();
      final mid = (holds[i].$1 + holds[i].$2) / 2;
      if (end - start >= 0.02) out.add(seg(start, end, holdAt: mid));
      start = end;
    }
    if (out.isEmpty) return null;
    debug.writeln('Auto Focus plan: ${out.length} speaker cut segments');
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
    bool alignToTrack = false,
  }) {
    int evenUp(int value) => value.isEven ? value : value + 1;
    double coverScale(int srcW, int srcH, int targetW, int targetH) {
      final scaleX = targetW / srcW;
      final scaleY = targetH / srcH;
      return math.max(scaleX, scaleY);
    }

    final baseScale =
        coverScale(info.width, info.height, dims.width, dims.height) *
        focusScale.clamp(1.0, 6.0);
    final curW = evenUp((info.width * baseScale).round())
        .clamp(2, dims.width * 8)
        .toInt();
    final curH = evenUp((info.height * baseScale).round())
        .clamp(2, dims.height * 8)
        .toInt();
    final maxX = math.max(0, curW - dims.width).toInt();
    final maxY = math.max(0, curH - dims.height).toInt();

    final segments =
        (alignToTrack
            ? _afTrackAlignedSegments(
                track: track,
                clipDurationSec: clipDurationSec,
                maxX: maxX,
                maxY: maxY,
                maxSegments: maxSegments,
                debug: debug,
              )
            : null) ??
        _afUniformSmoothSegments(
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

  /// Full frame 9:16 tanpa zoom wajah (contain + letterbox hitam).
  String _buildAutoFocusFullNoZoomFilter(
    _TargetDims dims,
    VideoSourceInfo info,
  ) {
    return [
      'scale=${dims.width}:${dims.height}:force_original_aspect_ratio=decrease:$_scaleFlags',
      'pad=${dims.width}:${dims.height}:(ow-iw)/2:(oh-ih)/2:black',
      'setsar=1',
    ].join(',');
  }

  List<AutoFocusMultiFaceLayout> _autoFocusMoments(AutoFocusResult? autoFocus) {
    final minDur =
        // two-speaker lock: tampilkan duo lebih agresif
        3.0;
    final list =
        (autoFocus?.multiFaceLayouts ?? const [])
            .where(
              (layout) =>
                  layout.end - layout.start >= minDur &&
                  layout.faces.length >= 2,
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    if (list.length <= 8) return list;
    return list.take(8).toList();
  }

  Future<void> _runAfFfmpeg(List<String> args, String label) async {
    debugPrint('FFmpeg $label: ${args.join(' ')}');
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess()) {
      final logs = (await session.getAllLogsAsString()) ?? '';
      final tail = logs.length > 500 ? logs.substring(logs.length - 500) : logs;
      throw Exception('$label gagal: $tail');
    }
  }

  /// Tempel semua moment (≥5 dtk) ke hasil pan. Clip pendek dulu, baru 1 overlay.
  Future<File> _applyAutoFocusMomentOverlays({
    required File rendered,
    required File source,
    required double segmentStartSec,
    required double introPadSec,
    required List<AutoFocusMultiFaceLayout> moments,
    required _TargetDims dims,
    required VideoSourceInfo info,
    required RenderQuality quality,
    void Function(String phase)? onPhase,
  }) async {
    if (moments.isEmpty || !await rendered.exists()) return rendered;
    final dir = await getTemporaryDirectory();
    final clips = <File>[];
    try {
      for (var i = 0; i < moments.length; i++) {
        if (_cancelRequested) break;
        final m = moments[i];
        onPhase?.call('Auto Focus: siapkan moment ${i + 1}/${moments.length}…');
        clips.add(
          await _encodeAutoFocusMomentClip(
            source: source,
            seekSec: segmentStartSec + m.start,
            durationSec: m.end - m.start,
            layout: m,
            dims: dims,
            info: info,
            dir: dir,
          ),
        );
      }
      if (clips.isEmpty) return rendered;
      onPhase?.call('Auto Focus: tempel ${clips.length} moment…');
      try {
        return await _overlayMomentClips(
          rendered: rendered,
          clips: clips,
          moments: moments.take(clips.length).toList(),
          introPadSec: introPadSec,
          quality: quality,
          dir: dir,
        );
      } catch (e) {
        debugPrint('AF overlay batch gagal, coba satu-satu: $e');
        var current = rendered;
        for (var i = 0; i < clips.length; i++) {
          if (_cancelRequested) break;
          onPhase?.call('Auto Focus: tempel moment ${i + 1}/${clips.length}…');
          try {
            final m = moments[i];
            final next = await _overlayMomentClip(
              rendered: current,
              momentClip: clips[i],
              startSec: introPadSec + m.start,
              endSec: introPadSec + m.end,
              quality: quality,
              dir: dir,
            );
            if (current.path != rendered.path) {
              try {
                await current.delete();
              } catch (_) {}
            }
            current = next;
          } catch (e2) {
            debugPrint('AF moment ${i + 1} skip: $e2');
          }
        }
        return current;
      }
    } finally {
      for (final c in clips) {
        try {
          await c.delete();
        } catch (_) {}
      }
    }
  }

  Future<File> _encodeAutoFocusMomentClip({
    required File source,
    required double seekSec,
    required double durationSec,
    required AutoFocusMultiFaceLayout layout,
    required _TargetDims dims,
    required VideoSourceInfo info,
    required Directory dir,
  }) async {
    final out = File(
      '${dir.path}/klippod_afm_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    final dur = durationSec.clamp(5.0, 120.0);
    final debug = StringBuffer();
    late final String filter;
    late final String mapLabel;
    if (layout.faces.length == 2) {
      final spec = _buildAutoFocusGridFilter(
        layout: layout,
        dims: dims,
        info: info,
        debug: debug,
        inputLabel: '0:v',
        outLabel: 'v_out',
      );
      filter = spec.parts.join(';');
      mapLabel = spec.outLabel;
    } else {
      filter = _buildAutoFocusFullNoZoomFilter(dims, info);
      mapLabel = '';
    }
    final args = <String>[
      '-y',
      '-i',
      source.path,
      '-ss',
      seekSec.toStringAsFixed(3),
      '-t',
      dur.toStringAsFixed(3),
    ];
    if (mapLabel.isNotEmpty) {
      args.addAll(['-filter_complex', filter, '-map', mapLabel]);
    } else {
      args.addAll(['-vf', filter]);
    }
    args.addAll([
      '-an',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      out.path,
    ]);
    await _runAfFfmpeg(args, 'AF moment clip');
    return out;
  }

  Future<File> _overlayMomentClips({
    required File rendered,
    required List<File> clips,
    required List<AutoFocusMultiFaceLayout> moments,
    required double introPadSec,
    required RenderQuality quality,
    required Directory dir,
  }) async {
    final out = File(
      '${dir.path}/klippod_afov_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    final args = <String>['-y', '-i', rendered.path];
    for (final c in clips) {
      args.addAll(['-i', c.path]);
    }
    final chains = <String>[];
    var mapLabel = '0:v';
    for (var i = 0; i < clips.length; i++) {
      final startS = (introPadSec + moments[i].start).toStringAsFixed(3);
      final endS = (introPadSec + moments[i].end).toStringAsFixed(3);
      final ov = 'afov$i';
      final next = 'afovm$i';
      chains.add('[${i + 1}:v]setpts=PTS+$startS/TB[$ov]');
      chains.add(
        "[$mapLabel][$ov]overlay=0:0:format=auto:enable='between(t\\,$startS\\,$endS)'[$next]",
      );
      mapLabel = next;
    }
    args.addAll([
      '-filter_complex',
      chains.join(';'),
      '-map',
      '[$mapLabel]',
      '-map',
      '0:a?',
      '-c:v',
      'libx264',
      '-preset',
      _x264Preset(quality),
      '-crf',
      '20',
      '-c:a',
      'copy',
      '-movflags',
      '+faststart',
      out.path,
    ]);
    await _runAfFfmpeg(args, 'AF moments overlay');
    return out;
  }

  Future<File> _overlayMomentClip({
    required File rendered,
    required File momentClip,
    required double startSec,
    required double endSec,
    required RenderQuality quality,
    required Directory dir,
  }) async {
    final out = File(
      '${dir.path}/klippod_afov_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    final startS = startSec.toStringAsFixed(3);
    final endS = endSec.toStringAsFixed(3);
    await _runAfFfmpeg([
      '-y',
      '-i',
      rendered.path,
      '-i',
      momentClip.path,
      '-filter_complex',
      '[1:v]setpts=PTS+$startS/TB[ov];'
          "[0:v][ov]overlay=0:0:format=auto:enable='between(t\\,$startS\\,$endS)'",
      '-c:v',
      'libx264',
      '-preset',
      _x264Preset(quality),
      '-crf',
      '20',
      '-c:a',
      'copy',
      '-movflags',
      '+faststart',
      out.path,
    ], 'AF moment overlay');
    return out;
  }

  _FilterChainSpec _buildAutoFocusGridFilter({
    required AutoFocusMultiFaceLayout layout,
    required _TargetDims dims,
    required VideoSourceInfo info,
    required StringBuffer debug,
    String inputLabel = '0:v',
    String outLabel = 'v_out',
  }) {
    final faces = layout.faces.take(4).toList();
    final count = faces.length;
    final zoom = switch (count) {
      2 => 1.06,
      3 => 1.12,
      _ => 1.10,
    };
    final inLbl = inputLabel.startsWith('[') ? inputLabel : '[$inputLabel]';
    final outLbl = outLabel.startsWith('[') ? outLabel : '[$outLabel]';
    final outName = outLbl.replaceAll('[', '').replaceAll(']', '');
    final parts = <String>[
      '$inLbl'
          'split=$count${List.generate(count, (i) => '[af$i$outName]').join()}',
    ];

    if (count == 2) {
      final rowHeights = _splitAxis(dims.height, 2);
      final ordered = [...faces]..sort((a, b) => a.cy.compareTo(b.cy));
      for (var i = 0; i < count; i++) {
        parts.add(
          '[af$i$outName]${_facePanelFilter(ordered[i], panelW: dims.width, panelH: rowHeights[i], srcW: info.width, srcH: info.height, extraZoom: zoom)}[afp$i$outName]',
        );
      }
      parts.add('[afp0$outName][afp1$outName]vstack=inputs=2$outLbl');
    } else if (count == 3) {
      final rowHeights = _splitAxis(dims.height, 2);
      final topWidths = _splitAxis(dims.width, 2);
      final orderedTop = faces.take(2).toList()
        ..sort((a, b) => a.cx.compareTo(b.cx));
      final bottom = faces.skip(2).first;
      for (var i = 0; i < 2; i++) {
        parts.add(
          '[af$i$outName]${_facePanelFilter(orderedTop[i], panelW: topWidths[i], panelH: rowHeights[0], srcW: info.width, srcH: info.height, extraZoom: zoom)}[aft$i$outName]',
        );
      }
      parts.add(
        '[af2$outName]${_facePanelFilter(bottom, panelW: dims.width, panelH: rowHeights[1], srcW: info.width, srcH: info.height, extraZoom: zoom)}[afb$outName]',
      );
      parts.add('[aft0$outName][aft1$outName]hstack=inputs=2[aftop$outName]');
      parts.add('[aftop$outName][afb$outName]vstack=inputs=2$outLbl');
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
          '[af$i$outName]${_facePanelFilter(ordered[i], panelW: colWidths[col], panelH: rowHeights[row], srcW: info.width, srcH: info.height, extraZoom: zoom)}[afp$i$outName]',
        );
      }
      parts.add('[afp0$outName][afp1$outName]hstack=inputs=2[afrow0$outName]');
      parts.add('[afp2$outName][afp3$outName]hstack=inputs=2[afrow1$outName]');
      parts.add('[afrow0$outName][afrow1$outName]vstack=inputs=2$outLbl');
    }

    debug.writeln(
      'Auto Focus grid: faces=$count interval=${layout.start.toStringAsFixed(2)}-${layout.end.toStringAsFixed(2)} zoom=$zoom',
    );
    return _FilterChainSpec(parts: parts, outLabel: outLbl, isComplex: true);
  }

  _FilterChainSpec _buildAutoFocusFallbackBlurFilter(
    _TargetDims dims,
    VideoSourceInfo info,
    StringBuffer debug,
  ) {
    int evenUp(int v) => v.isEven ? v : v + 1;
    final square = _evenDown(math.min(dims.width, dims.height));
    final fgScale = math.max(square / info.width, square / info.height);
    final fgW = evenUp((info.width * fgScale).round())
        .clamp(square, square * 8)
        .toInt();
    final fgH = evenUp((info.height * fgScale).round())
        .clamp(square, square * 8)
        .toInt();
    final fgX = ((fgW - square) / 2).round().clamp(0, fgW - square);
    final fgY = ((fgH - square) / 2).round().clamp(0, fgH - square);
    final overlayX = ((dims.width - square) / 2).round();
    final overlayY = ((dims.height - square) / 2).round();
    debug.writeln('Auto Focus fallback: 1:1 blur/center square=$square');
    return _FilterChainSpec(
      parts: [
        '[0:v]split=2[af_fb_fg][af_fb_bg]',
        _blurBgChain(
          inLabel: 'af_fb_bg',
          outLabel: 'af_fb_bgf',
          targetW: dims.width,
          targetH: dims.height,
        ),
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
    final desiredFaceFrac = panelH > panelW ? 0.42 : 0.40;
    final faceDrivenZoom = math.max(
      desiredFaceFrac * panelW / faceWidthPxAtCover,
      desiredFaceFrac * 0.78 * panelH / faceHeightPxAtCover,
    );
    final cover =
        baseCover * math.max(extraZoom, faceDrivenZoom.clamp(1.0, 1.55));
    final scaledW = evenUp((srcW * cover).round())
        .clamp(panelW, panelW * 8)
        .toInt();
    final scaledH = evenUp((srcH * cover).round())
        .clamp(panelH, panelH * 8)
        .toInt();
    if (scaledW >= panelW && scaledH >= panelH) {
      final faceX = face.cx * scaledW;
      final faceY = face.cy * scaledH;
      final x = (faceX - panelW / 2)
          .clamp(0.0, (scaledW - panelW).toDouble())
          .round();
      // Wajah di ~38% tinggi panel (agak ke atas, masih kelihatan bahu).
      final targetY = panelH * 0.38;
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

  /// Kolom Duet: dua video setinggi frame, kiri = Video 1, kanan = Video 2.
  /// Subtitle tidak ada di graph ini (satu burn di atas komposit).
  _FilterChainSpec _buildColumnSplitFilter(
    _TargetDims dims,
    VideoSourceInfo info,
    VideoSourceInfo secondaryInfo,
    Duration segmentDuration,
    StringBuffer debug, {
    String? leftDimEnable,
    String? rightDimEnable,
  }) {
    final (leftW, rightW) = duetColumnWidths(dims.width);
    final height = dims.height.isEven ? dims.height : dims.height - 1;
    final leftChain = _buildBaseFilter(
      scale: 1,
      offX: 0,
      offY: 0,
      targetW: leftW,
      targetH: height,
      srcW: info.width,
      srcH: info.height,
      sharpen: dims.sharpen,
    );
    final rightChain = _buildBaseFilter(
      scale: 1,
      offX: 0,
      offY: 0,
      targetW: rightW,
      targetH: height,
      srcW: secondaryInfo.width,
      srcH: secondaryInfo.height,
      sharpen: dims.sharpen,
    );
    debug.writeln(
      'Kolom Duet: ${leftW}x$height | ${rightW}x$height '
      'dimL=${leftDimEnable != null} dimR=${rightDimEnable != null}',
    );
    final parts = buildDuetColumnFilterParts(
      frameW: dims.width,
      frameH: dims.height,
      leftChain: leftChain,
      rightChain: rightChain,
      durationSec: segmentDuration.inMilliseconds / 1000.0,
      leftDimEnable: leftDimEnable,
      rightDimEnable: rightDimEnable,
    );
    return _FilterChainSpec(parts: parts, outLabel: '[v_out]', isComplex: true);
  }

  /// Null = analisis gagal → pemanggil membiarkan kolom terang.
  /// Daftar kosong = tidak ada silence (audio selalu aktif).
  Future<List<DuetTimeSpan>?> _detectColumnSilence({
    required String path,
    required Duration start,
    required double durationSec,
  }) async {
    try {
      final session = await FFmpegKit.executeWithArguments([
        '-hide_banner',
        '-ss',
        _formatSeconds(start),
        '-t',
        durationSec.toStringAsFixed(3),
        '-i',
        path,
        '-vn',
        '-af',
        'silencedetect=noise=$duetSilenceDetectNoise:d=$duetSilenceDetectDuration',
        '-f',
        'null',
        '-',
      ]);
      final rc = await session.getReturnCode();
      if (rc?.isValueSuccess() != true) return null;
      final logs = (await session.getAllLogsAsString()) ?? '';
      return parseSilenceDetectLog(logs, durationSec);
    } catch (e) {
      debugPrint('Kolom Duet silencedetect gagal: $e');
      return null;
    }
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
    return _FilterChainSpec(
      parts: [
        '${inputLabel}split=2[${blurLabelPrefix}_fg][${blurLabelPrefix}_bg]',
        _blurBgChain(
          inLabel: '${blurLabelPrefix}_bg',
          outLabel: '${blurLabelPrefix}_bgf',
          targetW: targetW,
          targetH: targetH,
        ),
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
    final escapedFontsDir = _escapeFilterPath(tempSubtitleFile.parent.path);
    debug.writeln('Subtitle render size ref: ${dims.width}x${dims.height}');
    debug.writeln(
      'Subtitle filter: subtitles=filename=$escapedPath fontsdir=$escapedFontsDir',
    );
    final filter = 'subtitles=filename=$escapedPath:fontsdir=$escapedFontsDir';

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
    required Duration segmentDuration,
    required Duration segmentStart,
    required StringBuffer debug,
  }) {
    final widthPx = (overlay.width.clamp(0.05, 1.0) * dims.width).round();
    final posX = (overlay.posX.clamp(0.0, 1.0) * dims.width).toStringAsFixed(3);
    final posY = (overlay.posY.clamp(0.0, 1.0) * dims.height).toStringAsFixed(
      3,
    );
    final opacity = overlay.imageOpacity.clamp(0.0, 1.0).toStringAsFixed(3);
    final logoEnable = _logoEnableExpr(
      overlay: overlay,
      segmentStart: segmentStart,
      segmentDuration: segmentDuration,
    );

    // Jangan pakai movie= PNG — build FFmpeg Android tidak punya decoder png.
    final parts = [
      '$imageInputLabel format=rgba,scale=$widthPx:-1[logo]',
      '[logo]colorchannelmixer=aa=$opacity[logo_a]',
      '$currentLabel[logo_a]overlay=x=$posX:y=$posY:enable=$logoEnable:format=auto$_overlayRepeat[out_logo]',
    ];

    debug.writeln(
      'Overlay image: w=$widthPx pos=($posX,$posY) op=$opacity enable=$logoEnable',
    );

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
      // CapCut-style: Android MediaCodec first (JamaisMagic --enable-mediacodec),
      // then software libx264. Same filter graph → same ASS/layout look.
      return preferHardware
          ? const ['h264_mediacodec', 'libx264']
          : const ['h264_mediacodec', 'libx264'];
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
    final isTitleCard = overlay.textTemplate == OverlayTextTemplate.hookBold;
    final baseText = overlay.text?.trim().isNotEmpty == true
        ? overlay.text!.trim()
        : template.sample;
    final opacity = overlay.textOpacity.clamp(0.0, 1.0);

    late final String displayText;
    late final double fontSize;
    late final double padH;
    late final double padV;
    late final double boxRadius;
    late final double maxTextWidth;
    late final double contentW;
    late final double contentH;

    if (isTitleCard) {
      final metrics = TitleCardLayout.fit(
        rawText: baseText,
        frameWidth: dims.width.toDouble(),
        titleWidthFrac: overlay.textWidth,
        uppercase: template.uppercase,
      );
      displayText = metrics.displayText.isEmpty
          ? (template.uppercase ? baseText.toUpperCase() : baseText)
          : metrics.displayText;
      fontSize = metrics.fontSize;
      padH = metrics.padH;
      padV = metrics.padV;
      boxRadius = metrics.boxRadius;
      maxTextWidth = metrics.maxTextWidth;
      contentW = metrics.contentWidth;
      contentH = metrics.contentHeight;
    } else {
      final normalizedText = template.uppercase
          ? baseText.toUpperCase()
          : baseText;
      final metrics = OverlayTextLayout.fit(
        text: normalizedText,
        frameWidth: dims.width.toDouble(),
        widthFraction: overlay.textWidth,
      );
      displayText = metrics.text;
      fontSize = metrics.fontSize;
      padH = template.useSolidBox ? 10.0 : 0.0;
      padV = template.useSolidBox ? 8.0 : 0.0;
      boxRadius = 6.0;
      maxTextWidth = metrics.maxTextWidth;
      contentW = metrics.width;
      contentH = metrics.height;
    }

    final fillStyle = TextStyle(
      fontSize: fontSize,
      fontFamily: isTitleCard ? TitleCardLayout.fontFamily : 'RobotoRender',
      fontWeight: isTitleCard ? FontWeight.w900 : FontWeight.w700,
      letterSpacing: isTitleCard ? TitleCardLayout.letterSpacing : 0.0,
      height: isTitleCard ? TitleCardLayout.lineHeight : null,
      color: isTitleCard
          ? _titleCardTextColor(overlay.titleStyle).withValues(alpha: opacity)
          : template.textColor.withValues(alpha: opacity),
    );
    final titleStroke = isTitleCard
        ? _titleCardStrokeWidth(overlay.titleStyle)
        : (template.useGlow ? 3.0 : 1.4);
    final strokeWidth = isTitleCard
        ? titleStroke
        : (template.useGlow ? 3.0 : 1.4);
    final strokeStyle = fillStyle.copyWith(
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..color =
            (isTitleCard
                    ? _titleCardStrokeColor(overlay.titleStyle)
                    : template.strokeColor)
                .withValues(alpha: opacity),
      color: null,
      shadows: null,
    );

    final textPainter = TextPainter(
      text: TextSpan(text: displayText, style: fillStyle),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: isTitleCard ? TitleCardLayout.maxLines : null,
    )..layout(maxWidth: maxTextWidth);

    final boxW = contentW + padH * 2;
    final boxH = contentH + padV * 2;
    // Title card: textPos = pusat kotak (bukan pojok kiri-atas).
    final cx = overlay.textPosX.clamp(0.0, 1.0) * dims.width;
    final cy = overlay.textPosY.clamp(0.0, 1.0) * dims.height;
    final anchorX = isTitleCard ? (cx - boxW / 2) : (cx - padH);
    final anchorY = isTitleCard ? (cy - boxH / 2) : (cy - padV);

    final strokePainter = strokeWidth > 0
        ? (TextPainter(
            text: TextSpan(text: displayText, style: strokeStyle),
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            maxLines: isTitleCard ? TitleCardLayout.maxLines : null,
          )..layout(maxWidth: maxTextWidth))
        : null;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, dims.width.toDouble(), dims.height.toDouble()),
    );
    final cardRect = Rect.fromLTWH(anchorX, anchorY, boxW, boxH);
    if (isTitleCard && overlay.titleStyle == ClipTitleTemplateId.stampSlam) {
      paintStampSlamStill(
        canvas,
        cardRect,
        text: displayText,
        fontSize: fontSize,
        padH: padH,
        maxTextWidth: maxTextWidth,
        contentW: contentW,
        masterOpacity: opacity,
      );
    } else {
      if (isTitleCard) {
        _paintTitleCardBox(
          canvas,
          overlay.titleStyle,
          cardRect,
          boxRadius,
          opacity,
        );
      } else if (template.useSolidBox) {
        final rrect = RRect.fromRectAndRadius(
          cardRect,
          Radius.circular(boxRadius),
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
      strokePainter?.paint(canvas, textOffset);
      textPainter.paint(canvas, textOffset);
    }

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

  /// enable=between(...) untuk logo (sama semantik dengan teks overlay).
  String _logoEnableExpr({
    required OverlayConfig overlay,
    required Duration segmentStart,
    required Duration segmentDuration,
  }) {
    if (overlay.logoShowFullDuration) return r'between(t\,0\,1e9)';
    final totalMs = segmentDuration.inMilliseconds;
    final relativeStart = ((overlay.logoStart ?? Duration.zero) - segmentStart)
        .inMilliseconds
        .clamp(0, totalMs)
        .toDouble();
    final relativeEnd = ((overlay.logoEnd ?? segmentDuration) - segmentStart)
        .inMilliseconds
        .clamp(0, totalMs)
        .toDouble();
    final startSec = relativeStart / 1000.0;
    final endSec = relativeEnd / 1000.0;
    if (endSec <= startSec) return r'between(t\,99999\,100000)';
    return 'between(t\\,${startSec.toStringAsFixed(3)}\\,${endSec.toStringAsFixed(3)})';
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

  Color _titleCardTextColor(ClipTitleTemplateId style) {
    return switch (style) {
      ClipTitleTemplateId.whiteCard => const Color(0xFF111111),
      ClipTitleTemplateId.highlighter => const Color(0xFFFFFFFF),
      ClipTitleTemplateId.stroke => const Color(0xFFFFFFFF),
      ClipTitleTemplateId.blackCard => const Color(0xFFFFFFFF),
      ClipTitleTemplateId.keywordPop => const Color(0xFF111111),
      ClipTitleTemplateId.stampSlam => const Color(StampSlam.ink),
      ClipTitleTemplateId.ketik => const Color(0xFFFFFFFF),
      ClipTitleTemplateId.glitch => const Color(0xFFE8FFF8),
    };
  }

  Color _titleCardStrokeColor(ClipTitleTemplateId style) {
    return switch (style) {
      ClipTitleTemplateId.stroke => const Color(0xFF111111),
      ClipTitleTemplateId.highlighter => const Color(0xFFFFF176),
      _ => const Color(0x00000000),
    };
  }

  double _titleCardStrokeWidth(ClipTitleTemplateId style) {
    return switch (style) {
      ClipTitleTemplateId.stroke => 8,
      ClipTitleTemplateId.highlighter => 0,
      _ => 0,
    };
  }

  void _paintTitleCardBox(
    Canvas canvas,
    ClipTitleTemplateId style,
    Rect rect,
    double radius,
    double opacity,
  ) {
    switch (style) {
      case ClipTitleTemplateId.whiteCard:
      case ClipTitleTemplateId.keywordPop:
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(radius)),
          Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: opacity),
        );
      case ClipTitleTemplateId.blackCard:
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(radius)),
          Paint()..color = const Color(0xFF111111).withValues(alpha: opacity),
        );
      case ClipTitleTemplateId.highlighter:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(rect.left, rect.bottom - 14, rect.width, 14),
            const Radius.circular(4),
          ),
          Paint()..color = const Color(0xFFFFF176).withValues(alpha: opacity),
        );
      case ClipTitleTemplateId.stroke:
      case ClipTitleTemplateId.stampSlam:
      case ClipTitleTemplateId.ketik:
      case ClipTitleTemplateId.glitch:
        break;
    }
  }

  Future<VideoSourceInfo> probeLocalFile(File file) => _probeFile(file);

  /// File sumber aktif setelah [useLocalSource] (bisa hasil remux/re-encode).
  File? get activeSource => _source;

  Future<VideoSourceInfo> useLocalSource(File file) async {
    if (!file.existsSync()) {
      throw Exception('File video tidak ditemukan.');
    }
    if (_source?.path == file.path && _info != null && _info!.width > 0) {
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

  static bool _isAppSourcePath(String path, String sourcesDir) {
    final n = p.normalize(path);
    final root = p.normalize(sourcesDir);
    return n == root || p.isWithin(root, n);
  }

  static bool _isVolatilePickerPath(String path) {
    final n = path.replaceAll('\\', '/').toLowerCase();
    return n.contains('/file_picker/') ||
        n.contains('/cache/') ||
        n.contains('/code_cache/');
  }

  Future<File> _copyFileWithProgress(
    File src,
    File dest, {
    void Function(double progress, String label)? onProgress,
  }) async {
    final total = await src.length();
    final sink = dest.openWrite();
    try {
      final stream = src.openRead();
      var copied = 0;
      var lastEmit = 0;
      await for (final chunk in stream) {
        sink.add(chunk);
        copied += chunk.length;
        if (total > 0 && copied - lastEmit > 1024 * 1024) {
          lastEmit = copied;
          final frac = (copied / total).clamp(0.0, 1.0);
          onProgress?.call(frac, 'Menyalin video… ${(frac * 100).round()}%');
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    onProgress?.call(1, 'Menyalin video… selesai');
    return dest;
  }

  /// Simpan hasil picker ke folder app. Video besar: **pindah** dari cache
  /// picker (bukan copy 2x) supaya tidak nunggu 1 menit extra.
  Future<File> cacheLocalFile(
    File source, {
    void Function(double progress, String label)? onProgress,
  }) async {
    final dir = await getApplicationSupportDirectory();
    final cacheDir = Directory(p.join(dir.path, 'sources'));
    await cacheDir.create(recursive: true);
    if (_isAppSourcePath(source.path, cacheDir.path)) return source;
    final ext = p.extension(source.path);
    final safeExt = ext.isEmpty ? '.mp4' : ext;
    final target = File(
      '${cacheDir.path}/klippod_src_${DateTime.now().millisecondsSinceEpoch}$safeExt',
    );
    onProgress?.call(0.02, 'Menyiapkan file video…');
    try {
      return await source.rename(target.path);
    } catch (_) {
      return _copyFileWithProgress(source, target, onProgress: onProgress);
    }
  }

  Future<File> cachePickedFile(
    PlatformFile picked, {
    void Function(double progress, String label)? onProgress,
  }) async {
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
      if (_isAppSourcePath(src.path, cacheDir.path)) return src;
      onProgress?.call(0.02, 'Menyiapkan file video…');
      if (_isVolatilePickerPath(src.path)) {
        try {
          return await src.rename(target.path);
        } catch (_) {}
      }
      final copied = await _copyFileWithProgress(
        src,
        target,
        onProgress: onProgress,
      );
      if (_isVolatilePickerPath(src.path)) {
        try {
          await src.delete();
        } catch (_) {}
      }
      return copied;
    }
    if (picked.readStream != null) {
      onProgress?.call(0.05, 'Menyalin video…');
      final sink = target.openWrite();
      await picked.readStream!.pipe(sink);
      onProgress?.call(1, 'Menyalin video… selesai');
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
    void Function(double fraction)? onProgress,
    bool Function()? isCancelled,
    Duration? timeout,
  }) async {
    if (!await source.exists()) {
      throw Exception('Sumber video tidak ditemukan untuk ekstrak audio.');
    }
    final dir = await getTemporaryDirectory();
    final ext = asWavPcm ? 'wav' : 'm4a';
    final output = File(
      '${dir.path}/klippod_audio_${DateTime.now().millisecondsSinceEpoch}.$ext',
    );
    final spanSec = duration?.inMilliseconds ?? 0;
    final totalMs = spanSec > 0 ? spanSec.toDouble() : 0.0;
    final hardTimeout =
        timeout ??
        Duration(
          seconds: math
              .max(90, ((duration?.inSeconds ?? 60) * 3).round())
              .clamp(90, 600),
        );
    const stallLimit = Duration(seconds: 45);

    Timer? hardTimer;
    Timer? stallTimer;
    var lastProgressAt = DateTime.now();
    var lastFrac = -1.0;
    var finished = false;

    void clearWatchdogs() {
      hardTimer?.cancel();
      stallTimer?.cancel();
      hardTimer = null;
      stallTimer = null;
    }

    Future<void> abortSession(int? sid) async {
      if (sid != null) {
        await FFmpegKit.cancel(sid);
      } else {
        await FFmpegKit.cancel();
      }
    }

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

      onProgress?.call(0);
      final completer = Completer<File>();
      int? sessionId;

      void fail(Object error) {
        if (finished || completer.isCompleted) return;
        finished = true;
        clearWatchdogs();
        _activeRenderSessionId = null;
        unawaited(abortSession(sessionId));
        completer.completeError(error);
      }

      void armWatchdogs() {
        hardTimer?.cancel();
        hardTimer = Timer(hardTimeout, () {
          fail(
            Exception(
              'Ekstrak audio timeout (${hardTimeout.inSeconds}s). '
              'Coba video lebih pendek, codec lain, atau rentang proses lebih kecil.',
            ),
          );
        });
        stallTimer?.cancel();
        stallTimer = Timer.periodic(const Duration(seconds: 5), (_) {
          if (finished) return;
          if (isCancelled?.call() == true) {
            fail(Exception('Ekstrak audio dibatalkan.'));
            return;
          }
          final idle = DateTime.now().difference(lastProgressAt);
          if (idle >= stallLimit) {
            fail(
              Exception(
                'Ekstrak audio macet (tidak ada progress ${stallLimit.inSeconds}s). '
                'File/codec mungkin tidak didukung. Coba export ulang video atau perpendek rentang.',
              ),
            );
          }
        });
      }

      armWatchdogs();

      await FFmpegKit.executeWithArgumentsAsync(
        args,
        (session) async {
          if (finished) return;
          finished = true;
          clearWatchdogs();
          _activeRenderSessionId = null;
          final rc = await session.getReturnCode();
          if (isCancelled?.call() == true) {
            if (!completer.isCompleted) {
              completer.completeError(Exception('Ekstrak audio dibatalkan.'));
            }
            return;
          }
          if (rc == null || !rc.isValueSuccess()) {
            final logs = (await session.getLogs())
                .map((l) => l.getMessage())
                .join('\n');
            if (!completer.isCompleted) {
              completer.completeError(
                Exception(
                  'Gagal ekstrak audio: ${rc?.getValue() ?? 0} | $logs',
                ),
              );
            }
            return;
          }
          if (!await output.exists() || await output.length() < 256) {
            if (!completer.isCompleted) {
              completer.completeError(
                Exception(
                  'Ekstrak audio gagal: file hasil kosong/rusak. '
                  'Coba video lain atau rentang lebih pendek.',
                ),
              );
            }
            return;
          }
          onProgress?.call(1);
          if (!completer.isCompleted) completer.complete(output);
        },
        null,
        (stats) {
          if (finished) return;
          if (isCancelled?.call() == true) {
            fail(Exception('Ekstrak audio dibatalkan.'));
            return;
          }
          if (totalMs <= 0) {
            lastProgressAt = DateTime.now();
            return;
          }
          final f = (stats.getTime() / totalMs).clamp(0.0, 0.99);
          if (f > lastFrac + 0.002) {
            lastFrac = f;
            lastProgressAt = DateTime.now();
            onProgress?.call(f);
          }
        },
      ).then((session) {
        sessionId = session.getSessionId();
        _activeRenderSessionId = sessionId;
        if (isCancelled?.call() == true) {
          fail(Exception('Ekstrak audio dibatalkan.'));
        }
      });

      return await completer.future;
    } catch (e) {
      clearWatchdogs();
      _activeRenderSessionId = null;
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
    ClipLayoutTemplate? preset,
    ({String pexels,String pixabay})? presetStock,
    String? depthAsset,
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
    // Cues are clip-relative by default. Source-timed callers must explicitly
    // supply their time origin; silence is never used to guess coordinates.
    Duration subtitleTimeOrigin = Duration.zero,
    OverlayConfig? overlay,
    OverlayConfig? titleCardOverlay,
    OverlayConfig? titleIntroCardOverlay,
    OverlayConfig? ctaCardOverlay,
    bool hideSubtitlesDuringTitle = true,
    GamerLayoutConfig? gamerLayout,
    bool titleIntroTts = false,
    String? titleIntroText,
    Future<File?> Function(String text)? synthesizeTitleAudio,
    BgmClipSlice? bgm,
    bool emphasisZoom = false,
    List<String>? emphasisKeywords,
    double voiceVolume = 1.0,
    void Function(double progress, String phase)? onProgress,
    bool addWatermark = false,
    // Hook dijalankan pada video (subtitle DITUNDA) sebelum subtitle dibakar,
    // supaya B-Roll di-composite dulu lalu subtitle di atasnya (tidak ketimpa).
    Future<File> Function(File video)? beforeSubtitleBurn,
    // Clip SFX (desktop `planClipSfx`): aksen halus di caption + masuknya insert.
    bool sfxEnabled = false,
    // Jendela insert (B-Roll) pada timeline klip; dibaca SETELAH hook B-Roll jalan.
    List<({double start, double end})> Function()? insertWindows,
  }) async {
    _cancelRequested = false;
    // Rounded Story = kartu rounded + caption story (desktop `roundedFrame`).
    await ProcessRecovery.instance.setPhase('Menyiapkan video untuk render');
    VideoPresetPlan? presetPlan;
    if (preset != null && (!subtitles || subtitleCues == null || subtitleCues.isEmpty)) {
      throw const FormatException('Subtitle preset belum tersedia. Periksa transkripsi atau pilih rentang berisi ucapan.');
    }
    var roundedFrame = false;
    if (depthAsset==null && subtitleStyle?.captionStyle == SubtitleCaptionStyle.roundedStory) {
      final standard =
          (gamerLayout?.mode ?? LayoutMode.standard) == LayoutMode.standard;
      if (standard && subtitles && (subtitleCues?.isNotEmpty ?? false)) {
        roundedFrame = true;
        ratio = RatioOption.rounded;
      } else {
        subtitleStyle = subtitleStyle!.copyWith(
          captionStyle: SubtitleCaptionStyle.basic,
        );
      }
    }
    final info = sourceInfo ?? _info ?? await useLocalSource(source);
    final safe = await _ensureDecodableSource(source, info);
    final safeInfo = safe.$2;
    if (safeInfo.width <= 0 || safeInfo.height <= 0) {
      throw Exception(
        'Metadata video tidak valid (lebar/tinggi 0). '
        'Coba pilih ulang atau re-encode videonya.',
      );
    }

    if(depthAsset!=null){
      if(ratio!=RatioOption.portrait916||(gamerLayout?.mode??LayoutMode.standard)!=LayoutMode.standard)throw const FormatException('Template hapus latar membutuhkan format 9:16.');
      if((segment.end??info.duration)-(segment.start??Duration.zero)>const Duration(minutes:3))throw const FormatException('Template hapus latar mendukung klip hingga 3 menit.');
    }
    final needsLayoutFilter =
        ratio != RatioOption.original ||
        (subtitles && (subtitleCues?.isNotEmpty ?? false)) ||
        overlay?.enabled == true ||
        (titleCardOverlay?.enabled == true &&
            (titleCardOverlay?.text?.trim().isNotEmpty ?? false)) ||
        (ctaCardOverlay?.enabled == true &&
            (ctaCardOverlay?.text?.trim().isNotEmpty ?? false)) ||
        gamerLayout?.autoFocusEnabled == true ||
        gamerLayout?.mode == LayoutMode.gamerSplit ||
        gamerLayout?.mode == LayoutMode.dualSplit ||
        gamerLayout?.mode == LayoutMode.columnSplit ||
        gamerLayout?.sideShade != null ||
        emphasisZoom;
    final needsPostAudio = bgm != null || (voiceVolume - 1.0).abs() > 0.001;
    final needsFilter =
        needsLayoutFilter ||
        addWatermark ||
        needsPostAudio ||
        beforeSubtitleBurn != null;
    final watermarkOnly = addWatermark && !needsLayoutFilter;

    // Tanpa filter (trim-only): stream copy — jauh lebih cepat.
    if (!needsFilter) {
      await ProcessRecovery.instance.setPhase('Memotong video tanpa efek');
      final file = await _renderByCopying(safe.$1, segment, onProgress);
      return (file, '');
    }

    // Native MediaCodec+GLES path disabled (hang/progress stuck on device QA).
    // Layout/ASS always use FFmpeg filter graph for reliability + visual parity.
    final canNative = CapCutNativeEngine.canHandle(
      ratio: ratio,
      subtitles: subtitles,
      subtitleCues: subtitleCues,
      overlay: overlay,
      titleCardOverlay: titleCardOverlay,
      gamerLayout: gamerLayout,
      addWatermark: addWatermark,
    );
    if (preset == null && depthAsset==null && canNative &&
        !needsPostAudio &&
        beforeSubtitleBurn == null &&
        !emphasisZoom &&
        gamerLayout?.sideShade == null &&
        await CapCutNativeEngine.isAvailable()) {
      try {
        final dims = _targetDims(info, ratio, quality);
        onProgress?.call(0.05, 'Merender video…');
        final file = await CapCutNativeEngine().render(
          source: safe.$1,
          segment: segment,
          ratio: ratio,
          outWidth: dims.width,
          outHeight: dims.height,
          quality: quality,
          onProgress: (p) => onProgress?.call(
            0.05 + p * 0.9,
            'Merender video… ${(p * 100).round()}%',
          ),
        );
        lastOutputPath = file.path;
        return (file, 'engine=native_mediacodec');
      } catch (e) {
        debugPrint('Native render gagal, fallback FFmpeg: $e');
      }
    }

    // Always prefer MediaCodec on Android (CapCut-style); libx264 is fallback.
    final preferHardware = true;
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
      var specialAss = false;
      List<RoundedStoryBeat>? roundedBeats;
      List<AppleMixBeat>? appleMixBeats;
      List<AppleMixSegIn> appleMixAssSegs = const [];
      var appleMixDurSec = 0.0;
      var gridWindows = <({double start, double end})>[];
      List<SubtitleCue>? cuesForAss = subtitleCues;
      if (subtitles &&
          (subtitleCues?.isNotEmpty ?? false) &&
          subtitleStyle != null) {
        await ProcessRecovery.instance.setPhase('Menyiapkan subtitle');
        subtitleBurnMode = await _resolveSubtitleBurnMode();
        await getFontPath();
        specialAss =
            preset != null || roundedFrame ||
            subtitleStyle.captionStyle == SubtitleCaptionStyle.appleMix;
        if (specialAss) await AppleMixFonts.ensureLoaded();
        var burnFonts = specialAss
            ? await _prepareAppleMixFonts()
            : await _prepareSubtitleBurnFonts(subtitleStyle.fontKey);
        if (segmentDuration > Duration.zero && subtitleCues != null) {
          cuesForAss = normalizeSubtitleCuesForRender(
            subtitleCues,
            sourceTimeOrigin: subtitleTimeOrigin,
            clipLen: segmentDuration,
          );
        }
        if (hideSubtitlesDuringTitle &&
            titleCardOverlay != null &&
            titleCardOverlay.enabled &&
            (titleCardOverlay.text?.trim().isNotEmpty ?? false) &&
            !titleIntroTts) {
          final segStart = segment.start ?? Duration.zero;
          final rawHide = (titleCardOverlay.textEnd ??
                  ((titleCardOverlay.textStart ?? segStart) +
                      const Duration(milliseconds: 2200))) -
              segStart;
          final hideMs = rawHide.inMilliseconds
              .clamp(0, segmentDuration.inMilliseconds)
              .toInt();
          final hideUntil = Duration(milliseconds: hideMs);
          cuesForAss = [
            for (final c in cuesForAss ?? const <SubtitleCue>[])
              if (c.end > hideUntil)
                c.start >= hideUntil
                    ? c
                    : SubtitleCue(
                        start: hideUntil,
                        end: c.end,
                        text: c.text,
                        wordTimings: c.wordTimings,
                      ),
          ];
        }
        if (subtitleStyle.fontSizeAuto &&
            cuesForAss != null &&
            cuesForAss.isNotEmpty) {
          final sample = cuesForAss
              .map((c) => c.text)
              .where((s) => s.trim().isNotEmpty)
              .take(8)
              .join(' ');
          final autoFs = resolveSubtitleFontSize(
            style: subtitleStyle,
            ratio: ratio,
            sampleText: sample,
          );
          subtitleStyle = subtitleStyle.copyWith(fontSize: autoFs);
        }
        ({String content, int dialogueCount}) specialAssBundle() {
          final segs = _cuesToAppleMixSegs(cuesForAss ?? const []);
          final durSec = segmentDuration > Duration.zero
              ? segmentDuration.inMilliseconds / 1000.0
              : 10.0;
          final String content;
          if (preset != null) {
            presetPlan = VideoPresetPlan(preset, segs, durSec);
            content = presetPlan!.ass(segment.caption);
          } else if (roundedFrame) {
            roundedBeats = roundedStoryPlan(segs, durSec);
            content = generateTemplateSubtitleAss(
              cues: cuesForAss ?? const [],
              style: subtitleStyle!,
              duration: durSec,
              width: renderDims.width,
              height: renderDims.height,
              roundedFrame: true,
            );
          } else {
            final beats = buildAppleMixBeats(segs, durSec);
            appleMixBeats = beats;
            appleMixAssSegs = segs;
            appleMixDurSec = durSec;
            gridWindows = appleMixMotionWindows(beats)
                .where((w) => w.end - w.start >= 0.35)
                .toList();
            content = generateTemplateSubtitleAss(
              cues: cuesForAss ?? const [],
              style: subtitleStyle!,
              duration: durSec,
              width: renderDims.width,
              height: renderDims.height,
              beats: beats,
            );
          }
          return (
            content: content,
            dialogueCount: content
                .split('\n')
                .where((line) => line.startsWith('Dialogue:'))
                .length,
          );
        }

        var assBundle = specialAss
            ? specialAssBundle()
            : generateSubtitleAss(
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
          if (specialAss) {
            // Font apple-mix tidak punya Roboto → siapkan folder font basic.
            burnFonts = await _prepareSubtitleBurnFonts(SubtitleFontKey.arial);
            specialAss = false;
            appleMixBeats = null;
            gridWindows = [];
          }
          final retry = generateSubtitleAss(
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
      // Mulai TTS paralel dengan Auto Focus (hemat waktu wall-clock).
      final introText = titleIntroText?.trim() ?? '';
      final Future<File?>? introAudioFuture =
          (titleIntroTts && introText.isNotEmpty)
          ? () async {
              try {
                final primary = synthesizeTitleAudio == null
                    ? await _synthesizeEdgeTitleAudio(introText)
                    : await synthesizeTitleAudio(introText);
                if (primary != null && await primary.exists()) return primary;
              } catch (e) {
                debugPrint('TTS utama gagal, fallback Edge TTS: $e');
              }
              try {
                return await _synthesizeEdgeTitleAudio(introText);
              } catch (e) {
                debugPrint('Edge TTS intro gagal: $e');
                return null;
              }
            }()
          : null;
      if (ratio == RatioOption.portrait916 &&
          gamerLayout?.autoFocusEnabled == true &&
          (gamerLayout?.mode ?? LayoutMode.standard) == LayoutMode.standard) {
        final mem = await DeviceMemory.query();
        if (mem != null && mem.autoFocusNotRecommended) {
          debugPrint(
            'Auto Focus dilewati: RAM perangkat rendah (${mem.summary}).',
          );
          onProgress?.call(0.08, 'Auto Focus dimatikan (RAM rendah)');
        } else {
          await ProcessRecovery.instance.setPhase(
            'Menganalisis wajah untuk Auto Focus',
          );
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
            final followSpeaker =
                gamerLayout?.autoFaceFocusMode ==
                AutoFaceFocusMode.activeSpeaker;
            if (followSpeaker) {
              onProgress?.call(0.06, 'Mencari siapa yang sedang bicara…');
            }
            autoFocus = await analyzer.analyze(
              source: safe.$1,
              startSec: start,
              endSec: end,
              sourceWidth: safeInfo.width,
              sourceHeight: safeInfo.height,
              followSpeaker: followSpeaker,
            );
            final fallback = autoFocus.speakerFallbackReason;
            if (followSpeaker && fallback != null) {
              debugPrint('Ikuti pembicara → fokus wajah biasa: $fallback');
              onProgress?.call(
                0.08,
                'Ikuti pembicara: $fallback — pakai fokus wajah biasa',
              );
            }
          } catch (e) {
            debugPrint('Auto Focus gagal (lanjut tanpa AF): $e');
            autoFocus = null;
            onProgress?.call(0.08, 'Auto Focus dimatikan (analisis gagal)');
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

      // Still title card + TTS (sudah jalan paralel di atas) → bake ke encode 1 pass.
      _TitleIntroBake? introBake;
      if (introAudioFuture != null) {
        await ProcessRecovery.instance.setPhase(
          'Menyiapkan intro judul dan suara',
        );
        onProgress?.call(0.05, 'Menyiapkan intro…');
        final audio = await introAudioFuture;
        if (audio != null && await audio.exists()) {
          try {
            introBake = await _prepareTitleTtsIntroAssets(
              source: safe.$1,
              seek: segment.start ?? Duration.zero,
              audio: audio,
              text: introText,
              dims: renderDims,
              titleCardOverlay: titleIntroCardOverlay,
            );
          } catch (e) {
            debugPrint('Prep intro bake gagal, skip intro: $e');
            introBake = null;
          }
        }
      }

      // Insert hooks use clip-relative timestamps. Keep the body at t=0 until
      // overlays and subtitles finish, then prepend the title intro.
      final afMoments =
          gamerLayout?.autoFocusEnabled == true &&
              ratio == RatioOption.portrait916 &&
              (gamerLayout?.mode ?? LayoutMode.standard) ==
                  LayoutMode.standard &&
              gamerLayout?.sideShade == null
          ? _autoFocusMoments(autoFocus)
          : const <AutoFocusMultiFaceLayout>[];
      final deferIntro =
          introBake != null &&
          (_needsSubtitleTwoPass(gamerLayout: gamerLayout) ||
              beforeSubtitleBurn != null ||
              afMoments.isNotEmpty ||
              gridWindows.isNotEmpty);
      final subtitleTwoPass =
          tempSubtitleFile != null &&
          (_needsSubtitleTwoPass(gamerLayout: gamerLayout) ||
              beforeSubtitleBurn != null ||
              afMoments.isNotEmpty ||
              gridWindows.isNotEmpty);
      // Final grid windows (dibangun ulang setelah insert/B-Roll diketahui).
      var burnGridWindows = gridWindows;
      Future<void> refreshKineticMixAfterInserts() async {
        final beatsNow = appleMixBeats;
        final ass = tempSubtitleFile;
        if (beatsNow == null || ass == null || gridWindows.isEmpty) return;
        final occupied = [
          for (final w in insertWindows?.call() ?? const [])
            SceneWindow(w.start, w.end),
        ];
        final rebuilt = buildAppleMixBeats(
          appleMixAssSegs,
          appleMixDurSec,
          occupied,
        );
        burnGridWindows = appleMixMotionWindows(rebuilt);
        await ass.writeAsBytes(
          utf8.encode(
            '\uFEFF${generateTemplateSubtitleAss(cues: cuesForAss ?? const [], style: subtitleStyle!, duration: appleMixDurSec, width: renderDims.width, height: renderDims.height, beats: rebuilt)}',
          ),
          flush: true,
        );
      }

      Future<(File, String)> runTranscode({
        bool deferSubtitleBurn = false,
        void Function(double encodeFraction, String phase)? onProgress,
      }) => _renderByTranscoding(
        depthAsset:depthAsset,
        presetPlan: presetPlan,
        presetStock: presetStock,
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
        ctaCardOverlay: ctaCardOverlay,
        gamerLayout: gamerLayout,
        info: safeInfo,
        secondarySourceInfo: secondarySourceInfo,
        autoFocus: autoFocus,
        emphasisZoom: emphasisZoom,
        emphasisKeywords: emphasisKeywords,
        onProgress: onProgress,
        preferHardware: preferHardware,
        addWatermark: addWatermark,
        watermarkOnly: watermarkOnly,
        subtitleBurnMode: subtitleBurnMode,
        deferSubtitleBurn: deferSubtitleBurn,
        introBake: deferIntro ? null : introBake,
        roundedStoryBeats: roundedBeats,
      );

      final hasBrollStage = beforeSubtitleBurn != null;
      // Budget progress:
      // - Tanpa broll, 1 pass: encode 6%–94%.
      // - Tanpa broll, 2 pass: encode 6%–82%, burn 82%–94%.
      // - Dengan broll: encode 6%–55%, b-roll 55%–85%, burn 85%–98%.
      final transcodeCeiling = hasBrollStage
          ? 0.55
          : (subtitleTwoPass ? 0.82 : 0.94);
      final burnStart = hasBrollStage ? 0.85 : 0.83;
      final burnEnd = hasBrollStage ? 0.98 : 0.94;
      final segDurSec = segmentDuration.inMilliseconds / 1000.0;
      void reportProgress(double encodeFraction, String phase) {
        final mapped = 0.06 + encodeFraction * (transcodeCeiling - 0.06);
        onProgress?.call(mapped.clamp(0.06, transcodeCeiling), phase);
      }

      var postRenderNote = '';
      Future<File> finalizeOutput(File input) async {
        var out = input;
        final introPadSec = introBake?.durationSec ?? 0.0;
        if (deferIntro) {
          await ProcessRecovery.instance.setPhase(
            'Menggabungkan intro judul dan suara',
          );
          onProgress?.call(0.95, 'Menggabungkan intro…');
          out = await _prependTitleIntro(out, introBake!, quality);
        }
        final beforeAudioMix = out;
        final sfxEvents = <ClipSfxEvent>[];
        if (sfxEnabled && segDurSec > 0.1) {
          try {
            final cues = cuesForAss ?? subtitleCues ?? const <SubtitleCue>[];
            final styleName = subtitleStyle?.captionStyle;
            final events = planClipSfx(
              enabled: true,
              duration: segDurSec,
              burnSubtitles: subtitles && cues.isNotEmpty,
              style: roundedFrame
                  ? 'rounded-story'
                  : (styleName == SubtitleCaptionStyle.appleMix && specialAss)
                  ? 'apple-mix'
                  : clipSfxStyleId(
                      (styleName == SubtitleCaptionStyle.appleMix ||
                                  styleName == SubtitleCaptionStyle.roundedStory
                              ? SubtitleCaptionStyle.basic
                              : (styleName ?? SubtitleCaptionStyle.basic))
                          .name,
                    ),
              segments: _cuesToAppleMixSegs(cues),
              inserts: insertWindows?.call() ?? const [],
              gridWindows: burnGridWindows,
            );
            sfxEvents.addAll([
              for (final e in events)
                ClipSfxEvent(
                  at: e.at + introPadSec,
                  sound: e.sound,
                  gain: e.gain,
                ),
            ]);
          } catch (e) {
            debugPrint('Plan SFX gagal: $e');
          }
        }
        final titleSfx = _titleHookSfxAt(
          titleCard: titleCardOverlay,
          introCard: titleIntroCardOverlay,
          titleIntroTts: titleIntroTts,
          segmentStart: segment.start ?? Duration.zero,
          introPadSec: introPadSec,
          limitSec: segDurSec + introPadSec,
        );
        if (titleSfx != null) {
          sfxEvents.add(
            ClipSfxEvent(
              at: titleSfx.at,
              sound: titleSfx.sound,
              gain: titleSfx.gain,
            ),
          );
        }
        if (sfxEvents.isNotEmpty) {
          try {
            await ProcessRecovery.instance.setPhase('Menambahkan efek suara');
            onProgress?.call(0.96, 'Menambah SFX…');
            out = await _applyClipSfx(out, sfxEvents, segDurSec + introPadSec);
          } catch (e) {
            // SFX bersifat tambahan — jangan gagalkan render.
            debugPrint('SFX gagal, lanjut tanpa SFX: $e');
            out = beforeAudioMix;
          }
        }
        if (bgm != null) {
          final beforeBgmMix = out;
          await ProcessRecovery.instance.setPhase('Mencampur musik latar');
          onProgress?.call(0.97, 'Mencampur backsound…');
          try {
            await DeviceMemory.throwIfCriticalForRender('mencampur backsound');
            out = await _mixBgmPass(
              out,
              bgm.copyWith(timelineStartSec: introPadSec),
              voiceVolume,
            );
          } catch (e) {
            // Jangan buang video yang sudah jadi — user tetap dapat klip + alasan.
            debugPrint('BGM mix gagal, simpan video tanpa mix: $e');
            postRenderNote =
                'Video selesai, tapi backsound gagal dicampur. '
                'Pilih ulang file musik lalu export ulang. ($e)';
            out = beforeBgmMix;
          }
        } else if ((voiceVolume - 1.0).abs() > 0.001) {
          out = await _adjustVoiceVolume(out, voiceVolume);
        }
        lastOutputPath = out.path;
        return out;
      }

      Future<File> applyAfMoments(File input) async {
        if (afMoments.isEmpty) return input;
        await ProcessRecovery.instance.setPhase('Menyusun hasil Auto Focus');
        return _applyAutoFocusMomentOverlays(
          rendered: input,
          source: safe.$1,
          segmentStartSec:
              (segment.start ?? Duration.zero).inMilliseconds / 1000.0,
          introPadSec: deferIntro ? 0.0 : (introBake?.durationSec ?? 0.0),
          moments: afMoments,
          dims: renderDims,
          info: safeInfo,
          quality: quality,
          onPhase: (phase) =>
              onProgress?.call(transcodeCeiling.clamp(0.06, 0.9), phase),
        );
      }

      try {
        await ProcessRecovery.instance.setPhase(
          subtitles ? 'Merender video dan subtitle' : 'Merender video',
        );
        await DeviceMemory.throwIfCriticalForRender('encode video');
        var (out, _) = await runTranscode(
          deferSubtitleBurn: subtitleTwoPass,
          onProgress: reportProgress,
        );
        out = await applyAfMoments(out);
        if (beforeSubtitleBurn != null) {
          await ProcessRecovery.instance.setPhase(
            'Menambahkan B-Roll dan sisipan',
          );
          out = await beforeSubtitleBurn(out);
        }
        if (subtitleTwoPass) {
          await ProcessRecovery.instance.setPhase('Membakar subtitle ke video');
          onProgress?.call(burnStart, 'Membakar subtitle…');
          await DeviceMemory.throwIfCriticalForRender('membakar subtitle');
          await refreshKineticMixAfterInserts();
          out = await _burnSubtitlesOnVideo(
            input: out,
            assFile: tempSubtitleFile,
            quality: quality,
            totalDurationSec: segDurSec,
            gridWindows: burnGridWindows,
            gridRounded: ratio == RatioOption.rounded,
            gridBackground: gamerLayout?.backgroundFill == BackgroundFill.blur
                ? 'blur'
                : 'black',
            outWidth: renderDims.width,
            outHeight: renderDims.height,
            onProgress: (f) => onProgress?.call(
              burnStart + f * (burnEnd - burnStart),
              'Membakar subtitle… ${(f * 100).round()}%',
            ),
          );
          onProgress?.call(burnEnd, 'Subtitle selesai…');
        }
        out = await finalizeOutput(out);
        try {
          if (introBake != null && await introBake.still.exists()) {
            await introBake.still.delete();
          }
        } catch (_) {}
        return (out, postRenderNote);
      } catch (e) {
        if (subtitles &&
            subtitleStyle != null &&
            tempSubtitleFile != null &&
            (subtitleCues?.isNotEmpty ?? false) &&
            preset == null && _isSubtitleFontRenderError(e)) {
          debugPrint('Subtitle font fallback Roboto');
          final fallbackFonts = await _prepareSubtitleBurnFonts(
            SubtitleFontKey.arial,
          );
          final fallbackStyle = subtitleStyle.copyWith(
            fontKey: SubtitleFontKey.arial,
            captionStyle:
                subtitleStyle.captionStyle == SubtitleCaptionStyle.appleMix ||
                    subtitleStyle.captionStyle ==
                        SubtitleCaptionStyle.roundedStory
                ? SubtitleCaptionStyle.basic
                : subtitleStyle.captionStyle,
          );
          final fallbackAss = generateSubtitleAss(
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
          // Tulis ASS fallback ke folder font Roboto agar fontsdir cocok.
          final fallbackAssFile = File(
            '${fallbackFonts.fontsDir}/klippod_sub.ass',
          );
          await fallbackAssFile.writeAsBytes(
            utf8.encode('\uFEFF${fallbackAss.content}'),
            flush: true,
          );
          tempSubtitleFile = fallbackAssFile;
          await ProcessRecovery.instance.setPhase(
            'Merender ulang dengan subtitle sederhana',
          );
          var (out, _) = await runTranscode(
            deferSubtitleBurn: subtitleTwoPass,
            onProgress: reportProgress,
          );
          out = await applyAfMoments(out);
          if (beforeSubtitleBurn != null) {
            await ProcessRecovery.instance.setPhase(
              'Menambahkan B-Roll dan sisipan',
            );
            out = await beforeSubtitleBurn(out);
          }
          if (subtitleTwoPass) {
            await ProcessRecovery.instance.setPhase(
              'Membakar subtitle ke video',
            );
            onProgress?.call(burnStart, 'Membakar subtitle…');
            out = await _burnSubtitlesOnVideo(
              input: out,
              assFile: tempSubtitleFile,
              quality: quality,
              totalDurationSec: segDurSec,
              onProgress: (f) => onProgress?.call(
                burnStart + f * (burnEnd - burnStart),
                'Membakar subtitle… ${(f * 100).round()}%',
              ),
            );
          }
          out = await finalizeOutput(out);
          return (out, postRenderNote);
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
        '${splitHint != null ? '\n$splitHint' : ''}',
      );
    } finally {
      _activeFilterQuality = prevFilterQuality;
      if (tempSubtitleFile != null && await tempSubtitleFile.exists()) {
        await tempSubtitleFile.delete();
        debugPrint('Temporary subtitle file deleted: ${tempSubtitleFile.path}');
      }
    }
  }

  Future<_TitleIntroBake> _prepareTitleTtsIntroAssets({
    required File source,
    required Duration seek,
    required File audio,
    required String text,
    required _TargetDims dims,
    OverlayConfig? titleCardOverlay,
  }) async {
    var durationSec = 2.5;
    try {
      final probed =
          (await probeLocalFile(audio)).duration.inMilliseconds / 1000;
      if (probed.isFinite && probed > 0.2) {
        durationSec = (probed + 0.35).clamp(1.2, 8.0);
      }
    } catch (_) {}
    final w = math.max(2, (dims.width / 2).round() * 2);
    final h = math.max(2, (dims.height / 2).round() * 2);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final frame = File(p.join(source.parent.path, 'intro_src_$stamp.jpg'));
    final titled = File(p.join(source.parent.path, 'intro_title_$stamp.jpg'));

    var session = await FFmpegKit.executeWithArguments([
      '-y',
      '-ss',
      _formatSeconds(seek),
      '-i',
      source.path,
      '-frames:v',
      '1',
      '-q:v',
      '2',
      frame.path,
    ]);
    if ((await session.getReturnCode())?.isValueSuccess() != true) {
      throw Exception('Title intro: gagal ambil freeze frame.');
    }

    final overlay =
        (titleCardOverlay ??
                const OverlayConfig(
                  enabled: true,
                  textPosX: 0.50,
                  textPosY: 0.50,
                  textWidth: 0.86,
                  textOpacity: 1,
                  textTemplate: OverlayTextTemplate.hookBold,
                ))
            .copyWith(
              enabled: true,
              text: text,
              textOpacity: 1,
              textTemplate: OverlayTextTemplate.hookBold,
              textShowFullDuration: true,
            );
    final raw = await _encodeOverlayTextRaw(
      overlay: overlay,
      dims: _TargetDims(width: w, height: h),
    );
    session = await FFmpegKit.executeWithArguments([
      '-y',
      '-i',
      frame.path,
      '-f',
      'rawvideo',
      '-pixel_format',
      'rgba',
      '-video_size',
      '${raw.width}x${raw.height}',
      '-i',
      raw.file.path,
      '-filter_complex',
      '[0:v]scale=$w:$h:$_scaleFlags,setsar=1[base];'
          '[base][1:v]overlay=0:0:format=auto,format=yuvj420p[v]',
      '-map',
      '[v]',
      '-frames:v',
      '1',
      '-q:v',
      '2',
      titled.path,
    ]);
    try {
      if (await frame.exists()) await frame.delete();
    } catch (_) {}
    try {
      if (await raw.file.exists()) await raw.file.delete();
    } catch (_) {}
    if ((await session.getReturnCode())?.isValueSuccess() != true ||
        !await titled.exists()) {
      throw Exception('Title intro: gagal melukis title card.');
    }
    return _TitleIntroBake(
      still: titled,
      audio: audio,
      durationSec: durationSec,
    );
  }

  /// Prefixed intro (still+TTS) + body dalam satu filtergraph sebelum encode.
  String _appendTitleIntroConcat({
    required String graph,
    required String videoOutLabel,
    required String? audioOutLabel,
    required bool bodyHasAudio,
    required double bodyDurSec,
    required double introPadSec,
    required int introVideoInput,
    required int introAudioInput,
    required int outW,
    required int outH,
    required bool hardware,
  }) {
    final fmt = hardware ? 'nv12' : 'yuv420p';
    final pad = introPadSec.toStringAsFixed(3);
    final bodyDur = bodyDurSec.toStringAsFixed(3);
    final w = math.max(2, (outW / 2).round() * 2);
    final h = math.max(2, (outH / 2).round() * 2);
    final bodyAudio = audioOutLabel != null
        ? '[$audioOutLabel]aformat=sample_fmts=fltp:channel_layouts=stereo,'
              'aresample=48000:async=1:first_pts=0,asetpts=PTS-STARTPTS[ba]'
        : bodyHasAudio
        ? '[0:a]aformat=sample_fmts=fltp:channel_layouts=stereo,'
              'aresample=48000:async=1:first_pts=0,asetpts=PTS-STARTPTS[ba]'
        : 'anullsrc=channel_layout=stereo:sample_rate=48000,'
              'atrim=0:$bodyDur,asetpts=PTS-STARTPTS[ba]';
    return '$graph;'
        '[$introVideoInput:v]scale=$w:$h:$_scaleFlags,setsar=1,fps=30,'
        'format=$fmt,setpts=PTS-STARTPTS[iv];'
        '[$introAudioInput:a]aformat=sample_fmts=fltp:channel_layouts=stereo,'
        'aresample=48000:async=1:first_pts=0,'
        'apad=whole_dur=$pad,atrim=0:$pad,asetpts=PTS-STARTPTS[ia];'
        '[$videoOutLabel]fps=30,format=$fmt,setsar=1,setpts=PTS-STARTPTS[bv];'
        '$bodyAudio;'
        '[iv][ia][bv][ba]concat=n=2:v=1:a=1[intro_final_v][intro_final_a]';
  }

  Future<File> _prependTitleIntro(
    File body,
    _TitleIntroBake intro,
    RenderQuality quality,
  ) async {
    if (_cancelRequested) throw Exception('Render dibatalkan.');
    await DeviceMemory.throwIfCriticalForRender('menggabungkan intro');
    final info = await probeLocalFile(body);
    final duration = info.duration.inMilliseconds / 1000.0;
    if (duration <= 0 || info.width <= 0 || info.height <= 0) {
      throw Exception(
        'Intro tidak dapat digabung: metadata video tidak valid.',
      );
    }
    final output = File(
      p.join(
        (await _resolveOutputDir()).path,
        'klippod_intro_${DateTime.now().microsecondsSinceEpoch}.mp4',
      ),
    );
    final graph = _appendTitleIntroConcat(
      graph: '[0:v]setsar=1[body]',
      videoOutLabel: 'body',
      audioOutLabel: null,
      bodyHasAudio: info.hasAudio,
      bodyDurSec: duration,
      introPadSec: intro.durationSec,
      introVideoInput: 1,
      introAudioInput: 2,
      outW: info.width,
      outH: info.height,
      hardware: false,
    );
    final done = Completer<void>();
    try {
      if (_cancelRequested) throw Exception('Render dibatalkan.');
      await FFmpegKit.executeWithArgumentsAsync(
        [
          '-y',
          '-hide_banner',
          '-loglevel',
          'error',
          '-i',
          body.path,
          '-loop',
          '1',
          '-framerate',
          '30',
          '-t',
          intro.durationSec.toStringAsFixed(3),
          '-i',
          intro.still.path,
          '-i',
          intro.audio.path,
          '-filter_complex',
          graph,
          '-map',
          '[intro_final_v]',
          '-map',
          '[intro_final_a]',
          '-t',
          (duration + intro.durationSec).toStringAsFixed(3),
          '-c:v',
          'libx264',
          '-preset',
          _x264Preset(quality),
          '-b:v',
          _videoBitrate(quality),
          '-pix_fmt',
          'yuv420p',
          '-c:a',
          'aac',
          '-b:a',
          '160k',
          '-movflags',
          '+faststart',
          output.path,
        ],
        (session) async {
          _activeRenderSessionId = null;
          try {
            if (_cancelRequested) throw Exception('Render dibatalkan.');
            if ((await session.getReturnCode())?.isValueSuccess() != true) {
              throw Exception(
                'Gagal menggabungkan intro: '
                '${await session.getAllLogsAsString() ?? 'FFmpeg gagal.'}',
              );
            }
            done.complete();
          } catch (e, stack) {
            done.completeError(e, stack);
          }
        },
      ).then((session) async {
        _activeRenderSessionId = session.getSessionId();
        if (_cancelRequested) await FFmpegKit.cancel(session.getSessionId());
      });
      await done.future;
      if (!await output.exists() || await output.length() == 0) {
        throw Exception('Gagal menggabungkan intro: hasil video kosong.');
      }
      return output;
    } catch (_) {
      if (await output.exists()) await output.delete();
      rethrow;
    } finally {
      _activeRenderSessionId = null;
    }
  }

  Future<File> _mixBgmPass(
    File video,
    BgmClipSlice bgm,
    double voiceVolume,
  ) async {
    final videoInfo = await probeLocalFile(video);
    final mixDur = math.max(0.1, videoInfo.duration.inMilliseconds / 1000.0);
    final timelineStart = bgm.timelineStartSec.clamp(0.0, mixDur);
    final available = math.max(0.1, mixDur - timelineStart);
    final trim = bgm.durationSec.clamp(0.1, available);
    final defaults = defaultBgmFades(trim);
    final fadeIn = (bgm.fadeInSec > 0 ? bgm.fadeInSec : defaults.fadeInSec)
        .clamp(0.05, trim / 2);
    final fadeOut = (bgm.fadeOutSec > 0 ? bgm.fadeOutSec : defaults.fadeOutSec)
        .clamp(0.05, trim / 2);
    final fadeOutStart = math.max(0.0, trim - fadeOut);
    final delayMs = (timelineStart * 1000).round();
    final voiceVol = voiceVolume.clamp(0.0, 2.0);
    final bgmVol = bgm.volume.clamp(0.0, 1.2);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final output = File(p.join(video.parent.path, 'bgm_mix_$stamp.mp4'));
    final voiceInput = videoInfo.hasAudio
        ? '[0:a]aformat=sample_fmts=fltp:channel_layouts=stereo,'
              'aresample=48000,volume=${voiceVol.toStringAsFixed(3)}[a0]'
        : 'anullsrc=channel_layout=stereo:sample_rate=48000,'
              'atrim=0:${mixDur.toStringAsFixed(3)}[a0]';
    // Duck BGM saat ada speech (sidechain dari voice).
    final filter =
        '$voiceInput;'
        '[1:a]aformat=sample_fmts=fltp:channel_layouts=stereo,'
        'aresample=48000,atrim=0:${trim.toStringAsFixed(3)},'
        'asetpts=PTS-STARTPTS,volume=${bgmVol.toStringAsFixed(3)},'
        'afade=t=in:st=0:d=${fadeIn.toStringAsFixed(3)},'
        'afade=t=out:st=${fadeOutStart.toStringAsFixed(3)}:'
        'd=${fadeOut.toStringAsFixed(3)},'
        'adelay=$delayMs|$delayMs[a1raw];'
        '[a0]asplit=2[sc][voice];'
        '[a1raw][sc]sidechaincompress='
        'threshold=0.02:ratio=8:attack=20:release=280:makeup=1[a1];'
        '[voice][a1]amix=inputs=2:duration=first:dropout_transition=2[aout]';
    if (!await File(bgm.localPath).exists()) {
      throw Exception(
        'File backsound tidak ditemukan. Pilih ulang musik dari galeri '
        '(jangan file sementara yang sudah terhapus).',
      );
    }
    if (!await video.exists()) {
      throw Exception('Video sumber mix backsound tidak ditemukan.');
    }
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-i',
      video.path,
      '-ss',
      bgm.startSec.clamp(0.0, double.infinity).toStringAsFixed(3),
      '-i',
      bgm.localPath,
      '-filter_complex',
      filter,
      '-map',
      '0:v',
      '-map',
      '[aout]',
      '-c:v',
      'copy',
      '-c:a',
      'aac',
      '-b:a',
      '192k',
      '-t',
      mixDur.toStringAsFixed(3),
      '-movflags',
      '+faststart',
      output.path,
    ]);
    final rc = await session.getReturnCode();
    if (rc?.isValueSuccess() != true || !await output.exists()) {
      final logs = await session.getAllLogsAsString();
      final fail = await session.getFailStackTrace();
      throw Exception(
        'Backsound gagal dicampur: ${fail ?? ''} ${logs ?? ''}'.trim(),
      );
    }
    return output;
  }

  Future<File> _adjustVoiceVolume(File video, double voiceVolume) async {
    final info = await probeLocalFile(video);
    if (!info.hasAudio) return video;
    final output = File(
      p.join(
        video.parent.path,
        'voice_volume_${DateTime.now().millisecondsSinceEpoch}.mp4',
      ),
    );
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-i',
      video.path,
      '-af',
      'volume=${voiceVolume.clamp(0.0, 2.0).toStringAsFixed(3)}',
      '-map',
      '0:v',
      '-map',
      '0:a',
      '-c:v',
      'copy',
      '-c:a',
      'aac',
      '-b:a',
      '192k',
      '-movflags',
      '+faststart',
      output.path,
    ]);
    final rc = await session.getReturnCode();
    if (rc?.isValueSuccess() != true || !await output.exists()) {
      final logs = await session.getAllLogsAsString();
      throw Exception('Penyesuaian volume suara gagal: $logs');
    }
    return output;
  }

  Future<File> _synthesizeEdgeTitleAudio(String text) async {
    final english = _titleTextLooksEnglish(text);
    final voice = english ? 'en-US-GuyNeural' : 'id-ID-ArdiNeural';
    final cacheKey = 'edge_${voice}_${text.hashCode.toRadixString(16)}';
    final cacheDir = Directory(
      p.join((await getTemporaryDirectory()).path, 'klippod-tts'),
    );
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    final cached = File(p.join(cacheDir.path, '$cacheKey.mp3'));
    if (await cached.exists() && await cached.length() > 64) {
      return cached;
    }

    final output = File(p.join(cacheDir.path, '$cacheKey.mp3'));
    final edge = FlutterEdgeTts(
      voice: voice,
      voiceLocale: english ? 'en-US' : 'id-ID',
      outputFormat: EdgeTtsOutputFormat.audio24Khz96KbitrateMonoMp3,
    );
    try {
      await edge.synthesizeToFile(text, audioFilePath: output.path);
    } finally {
      await edge.close();
    }
    return output;
  }

  static bool _titleTextLooksEnglish(String text) {
    final t = text.toLowerCase();
    final idHits = RegExp(
      r'\b(yang|dan|dengan|untuk|dari|tidak|bisa|sudah|karena|kalau|jadi|ini|itu|ada|kenapa|gimana)\b',
    ).allMatches(t).length;
    final enHits = RegExp(
      r'\b(the|and|with|for|from|not|this|that|what|why|how|you|your|is|are|was)\b',
    ).allMatches(t).length;
    if (enHits >= 2 && enHits > idHits) return true;
    if (idHits >= 2 && idHits > enHits) return false;
    return enHits > idHits;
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
    ({String pexels,String pixabay})? presetStock,
    VideoPresetPlan? presetPlan,
    String? depthAsset,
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
    OverlayConfig? ctaCardOverlay,
    GamerLayoutConfig? gamerLayout,
    required VideoSourceInfo info,
    VideoSourceInfo? secondarySourceInfo,
    AutoFocusResult? autoFocus,
    bool emphasisZoom = false,
    List<String>? emphasisKeywords,
    void Function(double encodeFraction, String phase)? onProgress,
    required bool preferHardware,
    bool addWatermark = false,
    bool watermarkOnly = false,
    String? subtitleBurnMode,
    bool deferSubtitleBurn = false,
    _TitleIntroBake? introBake,
    List<RoundedStoryBeat>? roundedStoryBeats,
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
        secondarySource != null &&
        layoutModeUsesSecondaryVideo(gamerLayout?.mode ?? LayoutMode.standard);
    String? columnLeftDimEnable;
    String? columnRightDimEnable;
    final rightFile = secondarySource;
    if (rightFile != null &&
        hasSecondary &&
        gamerLayout?.mode == LayoutMode.columnSplit &&
        info.hasAudio &&
        secondarySourceInfo?.hasAudio == true) {
      onProgress?.call(0.02, 'Cek pembicara…');
      final leftSilence = await _detectColumnSilence(
        path: source.path,
        start: startDuration,
        durationSec: durationSeconds,
      );
      final rightSilence = await _detectColumnSilence(
        path: rightFile.path,
        start: secondaryStartDuration,
        durationSec: durationSeconds,
      );
      if (_cancelRequested) {
        throw Exception('Render dibatalkan.');
      }
      if (leftSilence != null && rightSilence != null) {
        columnLeftDimEnable = duetDimEnableExpr(
          duetDimWindows(
            selfSilence: leftSilence,
            otherSilence: rightSilence,
            durationSec: durationSeconds,
          ),
        );
        columnRightDimEnable = duetDimEnableExpr(
          duetDimWindows(
            selfSilence: rightSilence,
            otherSilence: leftSilence,
            durationSec: durationSeconds,
          ),
        );
      } else {
        debugPrint(
          'Kolom Duet: silencedetect gagal, kedua kolom tetap terang.',
        );
      }
    }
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
    StampSlamRaw? stampRaw;
    final titleStyle = titleCardOverlay?.titleStyle;
    final titleEnabled =
        titleCardOverlay?.enabled == true &&
        (titleCardOverlay?.text?.trim().isNotEmpty ?? false);
    final titleIsStamp =
        titleEnabled && titleStyle == ClipTitleTemplateId.stampSlam;
    final titleIsMotion =
        titleEnabled &&
        (titleStyle == ClipTitleTemplateId.ketik ||
            titleStyle == ClipTitleTemplateId.glitch);
    if (titleIsStamp || titleIsMotion) {
      final segStart = segment.start ?? Duration.zero;
      var overlay = titleCardOverlay!;
      if (overlay.titleFaceAvoid == true && autoFocus != null) {
        final offsetY = adaptiveTitleOffsetY(track: autoFocus.track);
        final posY = titleOffsetYToPosY(offsetY);
        overlay = overlay.copyWith(textPosY: posY);
      }
      final relStart =
          (((overlay.textStart ?? segStart) - segStart).inMilliseconds / 1000.0)
              .clamp(0.0, durationSeconds);
      final relEnd =
          (((overlay.textEnd ?? (segStart + duration)) - segStart)
                      .inMilliseconds /
                  1000.0)
              .clamp(relStart, durationSeconds);
      final visibleSec = math.max(0.12, relEnd - relStart);
      if (titleIsStamp) {
        stampRaw = await encodeStampSlamRaw(
          overlay: overlay,
          frameWidth: dims.width,
          frameHeight: dims.height,
          relStart: relStart,
          visibleSec: visibleSec,
        );
      } else {
        final motion = await encodeTitleMotionRaw(
          overlay: overlay,
          frameWidth: dims.width,
          frameHeight: dims.height,
          relStart: relStart,
          visibleSec: visibleSec,
        );
        if (motion != null) {
          stampRaw = StampSlamRaw(file: motion.file, placement: motion.placement);
        }
      }
    } else if (titleEnabled) {
      var overlay = titleCardOverlay!;
      if (overlay.titleFaceAvoid == true && autoFocus != null) {
        final offsetY = adaptiveTitleOffsetY(track: autoFocus.track);
        overlay = overlay.copyWith(textPosY: titleOffsetYToPosY(offsetY));
      }
      titleCardTextRaw = await _encodeOverlayTextRaw(
        overlay: overlay,
        dims: dims,
      );
    }
    _OverlayRawInput? ctaCardTextRaw;
    final ctaEnabled =
        ctaCardOverlay?.enabled == true &&
        (ctaCardOverlay?.text?.trim().isNotEmpty ?? false);
    if (ctaEnabled) {
      ctaCardTextRaw = await _encodeOverlayTextRaw(
        overlay: ctaCardOverlay!,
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
    if (stampRaw != null || titleCardTextRaw != null) {
      titleCardTextInputLabel = '[$nextInput:v]';
      nextInput++;
    }
    String? ctaCardTextInputLabel;
    if (ctaCardTextRaw != null) {
      ctaCardTextInputLabel = '[$nextInput:v]';
      nextInput++;
    }
    final wmInputLabel = watermarkRaw == null ? null : '[$nextInput:v]';
    final introVideoInputIndex = introBake == null
        ? null
        : (watermarkRaw != null ? nextInput + 1 : nextInput);
    final introAudioInputIndex = introVideoInputIndex == null
        ? null
        : introVideoInputIndex + 1;
    final introPadSec = introBake?.durationSec ?? 0.0;
    final totalOutputSec = durationSeconds + introPadSec;
    final depthMoments = depthAsset == null ? const <DepthMoment>[] : planDepthMoments(
      subtitleCues ?? const [], duration, keywords: emphasisKeywords ?? const [],
      avoidIntro: titleCardOverlay?.enabled == true && introBake == null
          ? (titleCardOverlay?.textEnd ?? startDuration + const Duration(milliseconds:2200)) - startDuration
          : Duration.zero,
    );
    final depth = presetPlan != null ? DepthPass(
      nextInput + (watermarkRaw != null ? 1 : 0) + (introBake != null ? 2 : 0),
      dims.width, dims.height, presetPlan.midnight ? 'midnight' : 'raymond', const [DepthMoment(0, 36, '')],
      backdropStart: presetPlan.backdropStart, backdropDuration: presetPlan.backdropDuration,
      stockQuery: presetPlan.midnight ? null : presetPlan.stockQuery, stockKeys: presetStock,
    ) : depthAsset == null || depthMoments.isEmpty ? null : DepthPass(
      nextInput + (watermarkRaw != null ? 1 : 0) + (introBake != null ? 2 : 0),
      dims.width, dims.height, depthAsset, depthMoments,
    );
    Directory? depthDir;
    List<String> depthInputs=const [];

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
      ctaCardTextInputLabel: ctaCardTextInputLabel,
      stampSlam: stampRaw?.placement,
      overlay: overlay,
      titleCardOverlay: titleCardOverlay,
      ctaCardOverlay: ctaCardOverlay,
      gamerLayout: gamerLayout,
      segmentDuration: duration,
      segmentStart: segment.start ?? Duration.zero,
      info: info,
      secondaryInfo: secondarySourceInfo,
      addWatermark: addWatermark,
      skipLayout: watermarkOnly,
      autoFocus: autoFocus,
      emphasisZoom: emphasisZoom,
      emphasisKeywords: emphasisKeywords,
      deferSubtitleBurn: deferSubtitleBurn,
      roundedStoryBeats: roundedStoryBeats,
      depth:depth,
      presetPlan: presetPlan,
      columnLeftDimEnable: columnLeftDimEnable,
      columnRightDimEnable: columnRightDimEnable,
    );

    Future<(File, String)> runEncode(String videoEncoder) async {
      debugPrint(
        'Render clip (transcode) idx=${segment.index} '
        'start=${startDuration.inMilliseconds} '
        'end=${endDuration.inMilliseconds} '
        'secondary=${secondaryStartDuration.inMilliseconds} '
        'encoder=$videoEncoder',
      );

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
        if (stampRaw != null) ...[
          '-framerate',
          '${StampSlam.fps}',
          ..._rawRgbaInputArgs(
            _OverlayRawInput(
              file: stampRaw.file,
              width: stampRaw.placement.width,
              height: stampRaw.placement.height,
            ),
          ),
        ],
        if (titleCardTextRaw != null) ..._rawRgbaInputArgs(titleCardTextRaw),
        if (ctaCardTextRaw != null) ..._rawRgbaInputArgs(ctaCardTextRaw),
        if (watermarkRaw != null) ..._rawRgbaInputArgs(watermarkRaw),
        if (introBake != null) ...[
          '-loop',
          '1',
          '-framerate',
          '30',
          '-t',
          introBake.durationSec.toStringAsFixed(3),
          '-i',
          introBake.still.path,
          '-i',
          introBake.audio.path,
        ],
        ...depthInputs,
      ];

      final bakeIntro =
          introBake != null &&
          introVideoInputIndex != null &&
          introAudioInputIndex != null;
      final hasMappedAudio =
          bakeIntro ||
          (filterSpec.complex != null &&
              (filterSpec.audioOutLabel != null || info.hasAudio));
      final vf = filterSpec.vf;

      if (bakeIntro || filterSpec.complex != null) {
        // h264_mediacodec butuh pixel format nv12 — tambahkan konversi di akhir filtergraph.
        var complex = filterSpec.complex;
        var videoOut = filterSpec.videoOutLabel ?? 'vout';
        complex ??= vf == null || vf.isEmpty
            ? '[0:v]setsar=1,format=yuv420p[$videoOut]'
            : '[0:v]$vf[$videoOut]';
        if (wmInputLabel != null) {
          complex = _appendWatermarkOverlay(
            graph: complex,
            videoOutLabel: videoOut,
            watermarkInputLabel: wmInputLabel,
          );
          videoOut = 'kl_wm';
        }
        if (bakeIntro) {
          complex = _appendTitleIntroConcat(
            graph: complex,
            videoOutLabel: videoOut,
            audioOutLabel: filterSpec.audioOutLabel,
            bodyHasAudio: info.hasAudio,
            bodyDurSec: durationSeconds,
            introPadSec: introPadSec,
            introVideoInput: introVideoInputIndex,
            introAudioInput: introAudioInputIndex,
            outW: dims.width,
            outH: dims.height,
            hardware: isHardware,
          );
          videoOut = 'intro_final_v';
        } else if (isHardware) {
          const nv12Label = 'hw_nv12';
          complex = '$complex;[$videoOut]format=nv12[$nv12Label]';
          videoOut = nv12Label;
        }
        _appendFilterComplex(cmd, complex);
        cmd.addAll([
          '-map',
          '[$videoOut]',
          if (hasMappedAudio)
            ...(bakeIntro
                ? <String>['-map', '[intro_final_a]']
                : (filterSpec.audioOutLabel != null
                      ? <String>['-map', '[${filterSpec.audioOutLabel}]']
                      : <String>['-map', '0:a'])),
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
        if (bakeIntro) ...['-t', totalOutputSec.toStringAsFixed(3)],
        '-c:v',
        videoEncoder,
        if (!isHardware && videoEncoder == 'libx264') ...[
          '-preset',
          _x264Preset(quality),
          '-threads',
          '0',
        ],
        if (isHardware) ...[
          // Bantu MediaCodec muxer saat filter graph lambat.
          '-max_muxing_queue_size',
          '9999',
        ],
        '-g',
        // mpeg4: GOP 30 (~1 detik @30fps) — GOP 120 terlalu besar, ExoPlayer Android jadi flicker
        // h264_mediacodec: biarkan encoder hardware yang tentukan GOP
        isHardware ? '60' : '30',
        '-b:v',
        _videoBitrate(quality),
        if (bakeIntro || filterSpec.complex == null || hasMappedAudio) ...[
          if (bakeIntro || filterSpec.audioOutLabel != null) ...[
            '-c:a',
            'aac',
            '-b:a',
            quality == RenderQuality.lite ? '128k' : '192k',
          ] else ...[
            '-c:a',
            'copy',
          ],
        ],
        if (!bakeIntro && filterSpec.complex != null && !hasMappedAudio) '-an',
        '-pix_fmt',
        isHardware ? 'nv12' : 'yuv420p',
        if (_usesAvc1Tag(videoEncoder)) ...['-tag:v', 'avc1'],
        '-movflags',
        '+faststart',
        output.path,
      ]);

      final encodeSw = Stopwatch()..start();
      debugPrint(
        'FFmpeg cmd (${isHardware ? 'HW' : 'SW'} $videoEncoder): ${cmd.join(' ')}',
      );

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

      var lastProgressAt = DateTime.now();
      Timer? stallWatchdog;
      stallWatchdog = Timer.periodic(const Duration(seconds: 8), (_) {
        if (completer.isCompleted) {
          stallWatchdog?.cancel();
          return;
        }
        if (DateTime.now().difference(lastProgressAt) <
            const Duration(seconds: 180)) {
          return;
        }
        stallWatchdog?.cancel();
        fakeTimer?.cancel();
        final sid = _activeRenderSessionId;
        if (sid != null) unawaited(FFmpegKit.cancel(sid));
        if (!completer.isCompleted) {
          completer.completeError(
            Exception(
              'Render macet: tidak ada progres 3 menit. '
              'HP mungkin kehabisan memori atau encoder hardware hang. '
              'Coba kualitas lebih rendah atau klip lebih pendek.',
            ),
          );
        }
      });

      await FFmpegKit.executeWithArgumentsAsync(
        cmd,
        (session) async {
          _activeRenderSessionId = null;
          fakeTimer?.cancel();
          stallWatchdog?.cancel();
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
            if (!completer.isCompleted) {
              completer.completeError(
                Exception(
                  'Render (transcode) gagal: kode ${rc?.getValue() ?? 0}\n'
                  'FILTER DEBUG: $debugInfo\n'
                  'ERROR LINES:\n${errorLines.isEmpty ? allLogs.reversed.take(25).toList().reversed.join('\n') : errorLines}',
                ),
              );
            }
          } else if (_cancelRequested) {
            if (!completer.isCompleted) {
              completer.completeError(Exception('Render dibatalkan.'));
            }
          } else {
            encodeSw.stop();
            debugPrint(
              'Encode OK $videoEncoder in ${encodeSw.elapsedMilliseconds}ms '
              '(~${durationSeconds.toStringAsFixed(1)}s clip)',
            );
            updateProgress(1.0);
            lastOutputPath = output.path;
            if (!completer.isCompleted) {
              completer.complete((output, debugInfo));
            }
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
          final real = stats.getTime() / (totalOutputSec * 1000);
          if (real > currentProgress) {
            lastProgressAt = DateTime.now();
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
      if(depth!=null){
        depthDir=await studioTemp();
        depthInputs=await depth.prepare(depthDir,['-ss',_formatSeconds(startDuration),'-t',durationSeconds.toStringAsFixed(3),'-i',source.path],(label)=>onProgress?.call(.01,label));
        if(_cancelRequested)throw Exception('Render dibatalkan.');
      }
      Object? lastError;
      for (final encoder in encoders) {
        try {
          return await runEncode(encoder);
        } catch (e) {
          if (_cancelRequested) rethrow;
          final low = e.toString().toLowerCase();
          if (low.contains('splitting the argument')) rethrow;
          if (low.contains('watermark gagal')) rethrow;
          if (low.contains('kehabisan memori')) rethrow;
          lastError = e;
          debugPrint('Encoder $encoder failed: $e');
        }
      }
      throw lastError ??
          Exception('Semua encoder gagal: ${encoders.join(', ')}');
    } finally {
      if(depthDir!=null){try{await depthDir.delete(recursive:true);}catch(_){}}
      for (final raw in [
        overlayRaw,
        overlayTextRaw,
        titleCardTextRaw,
        watermarkRaw,
        if (stampRaw != null)
          _OverlayRawInput(
            file: stampRaw.file,
            width: stampRaw.placement.width,
            height: stampRaw.placement.height,
          ),
      ]) {
        if (raw == null) continue;
        try {
          if (await raw.file.exists()) await raw.file.delete();
        } catch (_) {}
      }
    }
  }

  static const _subtitleFontAsset = <SubtitleFontKey, String>{
    SubtitleFontKey.montserrat: 'assets/fonts/Montserrat-Bold.ttf',
    SubtitleFontKey.montserratItalic: 'assets/fonts/Montserrat-Bold.ttf',
    SubtitleFontKey.leagueSpartan: 'assets/fonts/LeagueSpartan-Bold.ttf',
    SubtitleFontKey.anton: 'assets/fonts/Anton-Regular.ttf',
    SubtitleFontKey.archivoBlack: 'assets/fonts/ArchivoBlack-Regular.ttf',
    SubtitleFontKey.arial: 'assets/fonts/Roboto-Regular.ttf',
  };

  /// Nama family internal font (name table), BUKAN nama file. libass/fontconfig
  /// mencocokkan Fontname ASS lewat family name — kalau salah, jatuh ke font
  /// sistem HP yang beda-beda tiap perangkat.
  static const _subtitleFontFamily = <SubtitleFontKey, String>{
    SubtitleFontKey.montserrat: 'Montserrat',
    SubtitleFontKey.montserratItalic: 'Montserrat',
    SubtitleFontKey.leagueSpartan: 'League Spartan',
    SubtitleFontKey.anton: 'Anton',
    SubtitleFontKey.archivoBlack: 'Archivo Black',
    SubtitleFontKey.arial: 'Roboto',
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
    ui.Image image;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      image = frame.image;
    } catch (e) {
      throw Exception('Gagal decode gambar overlay (memori/file rusak): $e');
    }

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
    // Selalu verifikasi file yang benar-benar dipakai (info bisa dari remux lain).
    final live = (info.width > 0 && info.height > 0)
        ? await _probeFile(source)
        : info;
    if (live.width > 0 && live.height > 0) return (source, live);

    final support = await getApplicationSupportDirectory();
    final sourcesDir = Directory(p.join(support.path, 'sources'));
    await sourcesDir.create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;

    // 1) Remux cepat — sering cukup untuk klip yt-dlp section (moov rusak).
    final remuxOut = File(p.join(sourcesDir.path, 'fix_remux_$stamp.mp4'));
    try {
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-i',
        source.path,
        '-c',
        'copy',
        '-movflags',
        '+faststart',
        remuxOut.path,
      ]);
      final rc = await session.getReturnCode();
      if (rc != null &&
          rc.isValueSuccess() &&
          await remuxOut.exists() &&
          await remuxOut.length() > 0) {
        final probed = await _probeFile(remuxOut);
        if (probed.width > 0 && probed.height > 0) {
          return (remuxOut, probed);
        }
      }
    } catch (_) {}
    try {
      if (await remuxOut.exists()) await remuxOut.delete();
    } catch (_) {}

    // 2) Re-encode H.264/AAC — fallback kalau stream tak punya dimensi di container.
    final encOut = File(p.join(sourcesDir.path, 'fix_h264_$stamp.mp4'));
    Object? lastErr;
    for (final enc in _transcodeEncoders(preferHardware: true)) {
      try {
        final isHw = _isHardwareVideoEncoder(enc);
        final session = await FFmpegKit.executeWithArguments([
          '-y',
          '-hide_banner',
          '-loglevel',
          'error',
          '-i',
          source.path,
          '-c:v',
          enc,
          if (!isHw) ...['-preset', 'veryfast', '-crf', '23'],
          if (isHw) ...['-b:v', '4M'],
          '-pix_fmt',
          isHw ? 'nv12' : 'yuv420p',
          '-c:a',
          'aac',
          '-b:a',
          '128k',
          '-ac',
          '2',
          '-tag:v',
          'avc1',
          '-movflags',
          '+faststart',
          encOut.path,
        ]);
        final rc = await session.getReturnCode();
        if (rc != null &&
            rc.isValueSuccess() &&
            await encOut.exists() &&
            await encOut.length() > 0) {
          final probed = await _probeFile(encOut);
          if (probed.width > 0 && probed.height > 0) {
            return (encOut, probed);
          }
          lastErr = Exception('Re-encode $enc tetap width/height 0');
        } else {
          final logs = (await session.getAllLogsAsString()) ?? '';
          lastErr = Exception('Re-encode $enc gagal: $logs');
        }
      } catch (e) {
        lastErr = e;
      }
      try {
        if (await encOut.exists()) await encOut.delete();
      } catch (_) {}
    }
    debugPrint('ensureDecodableSource gagal: $lastErr');
    return (source, live.width > 0 ? live : info);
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
    if (_activeRenderSessionId != null) {
      throw Exception(
        'Tunggu proses video selesai sebelum membersihkan cache.',
      );
    }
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
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : '';
        // file_picker dir: FilePicker temp copies (bikin duplikat source tiap kali pick video)
        if (entity.uri.pathSegments.any((s) => s == 'file_picker') ||
            name.startsWith('klippod_burn_')) {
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

    // Sources, overlays and rendered outputs are referenced by saved projects
    // and queues. Only disposable previews/extracted audio are cache.

    return deleted;
  }

  /// Overlay PIP (gambar/video kecil) di atas hasil render.
  Future<File> applyPipOverlay({
    required File source,
    required OverlayConfig overlay,
  }) async {
    final path = overlay.pipPath;
    if (path == null || path.isEmpty) return source;
    final pip = File(path);
    if (!await pip.exists()) return source;
    final info = await probeLocalFile(source);
    final w = info.width;
    final h = info.height;
    final pw = (overlay.pipWidth.clamp(0.12, 0.5) * w).round();
    final ph = (overlay.pipHeight.clamp(0.10, 0.45) * h).round();
    final x = (overlay.pipPosX.clamp(0.0, 1.0) * (w - pw)).round();
    final y = (overlay.pipPosY.clamp(0.0, 1.0) * (h - ph)).round();
    final dir = await getTemporaryDirectory();
    final out = File(
      '${dir.path}/klippod_pip_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    final args = <String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-i',
      source.path,
      '-i',
      pip.path,
      '-filter_complex',
      '[1:v]scale=$pw:$ph:force_original_aspect_ratio=decrease,'
          'pad=$pw:$ph:(ow-iw)/2:(oh-ih)/2:black[pip];'
          '[0:v][pip]overlay=$x:$y:eof_action=endall[vout]',
      '-map',
      '[vout]',
      '-map',
      '0:a?',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'copy',
      '-shortest',
      '-movflags',
      '+faststart',
      out.path,
    ];
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess() || !await out.exists()) {
      return source;
    }
    return out;
  }

  /// Susun beberapa rentang dari source yang sama menjadi satu timeline.
  ///
  /// Dipakai editor multi-scene sebelum pipeline layout/subtitle/B-roll. Audio
  /// ikut dipotong dan disambung agar tetap sinkron dengan video.
  Future<File> composeSceneSequence({
    required File source,
    required List<ClipScene> scenes,
    bool seekWindow=false,
  }) async {
    if (_cancelRequested) throw Exception('Dibatalkan');
    final valid = scenes
        .where((scene) => scene.sourceEnd > scene.sourceStart)
        .toList();
    if (valid.isEmpty) throw Exception('Scene kosong.');
    if (valid.length > 24) {
      throw Exception(
        'Maksimal 24 bagian video per render. Kurangi jumlah scene.',
      );
    }

    final info = await probeLocalFile(source);
    if (valid.any(
      (scene) =>
          scene.sourceStart < Duration.zero ||
          scene.sourceEnd > info.duration + const Duration(milliseconds: 50),
    )) {
      throw Exception('Rentang scene berada di luar durasi video sumber.');
    }
    final minStart = valid
        .map((s) => s.sourceStart)
        .reduce((a, b) => a < b ? a : b);
    final maxEnd = valid
        .map((s) => s.sourceEnd)
        .reduce((a, b) => a > b ? a : b);
    final useFastSeek = seekWindow || minStart > const Duration(seconds: 2);
    final origin = useFastSeek ? minStart : Duration.zero;
    final windowDuration = (maxEnd - origin) + const Duration(milliseconds: 250);
    final filters = <String>[];
    final concatInputs = StringBuffer();
    for (var i = 0; i < valid.length; i++) {
      final scene = valid[i];
      final start = _formatSeconds(scene.sourceStart - origin);
      final end = _formatSeconds(scene.sourceEnd - origin);
      filters.add('[0:v]trim=start=$start:end=$end,setpts=PTS-STARTPTS[v$i]');
      concatInputs.write('[v$i]');
      if (info.hasAudio) {
        filters.add(
          '[0:a]atrim=start=$start:end=$end,asetpts=PTS-STARTPTS[a$i]',
        );
        concatInputs.write('[a$i]');
      }
    }
    filters.add(
      '$concatInputs'
      'concat=n=${valid.length}:v=1:a=${info.hasAudio ? 1 : 0}'
      '${info.hasAudio ? '[vout][aout]' : '[vout]'}',
    );

    final dir = await getTemporaryDirectory();
    final output = File(
      p.join(
        dir.path,
        'klippod_scenes_${DateTime.now().microsecondsSinceEpoch}.mp4',
      ),
    );
    final args = <String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      if (useFastSeek) ...[
        '-ss',
        _formatSeconds(origin),
        '-t',
        _formatSeconds(windowDuration),
      ],
      '-i',
      source.path,
      '-filter_complex',
      filters.join(';'),
      '-map',
      '[vout]',
      if (info.hasAudio) ...['-map', '[aout]'],
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      if (info.hasAudio) ...['-c:a', 'aac', '-b:a', '160k'],
      '-movflags',
      '+faststart',
      output.path,
    ];
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess() || !await output.exists()) {
      final logs = (await session.getLogs())
          .map((log) => log.getMessage())
          .join('\n');
      throw Exception('Gagal menyusun scene: $logs');
    }
    return output;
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

  /// Pure ASS generation, shared by export and regression tests.
  ({String content, int dialogueCount}) generateSubtitleAss({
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
      final d = Duration(milliseconds: (ms / 10).round() * 10);
      final h = d.inHours.toString().padLeft(1, '0');
      final m = (d.inMinutes % 60).toString().padLeft(2, '0');
      final s = (d.inSeconds % 60).toString().padLeft(2, '0');
      final cs = ((d.inMilliseconds % 1000) ~/ 10).toString().padLeft(2, '0');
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

    // MarginV: posY is center of text → distance from bottom for \an2 styles.
    // Clamp longgar supaya geser vertikal di editor ikut ke hasil burn.
    final marginV = math
        .max(20, playResY - posY - mainFs)
        .clamp(20, (playResY * 0.85).round());
    // CapCut-like: pin baris pertama. 1 baris dinaikkan ≈ 1 line-height supaya
    // sejajar dengan baris atas pada cue 2 baris (hindari loncat vertikal).
    // lineStep sedikit lebih longgar dari mainFs agar outline/shadow karaoke
    // tidak membuat blok 2-baris terlihat “melorot”.
    final lineStep = math.max((mainFs * 1.15).round(), mainFs + 4);
    int marginVFor({required bool multiLine}) {
      if (multiLine) return marginV;
      // Clamp sama dengan multi-line supaya 1 baris tidak “jatuh”
      // kalau user geser subtitle ke atas.
      return (marginV + lineStep).clamp(20, (playResY * 0.85).round());
    }

    String dlg(
      double t0,
      double t1,
      String styleName,
      String body, {
      required bool multiLine,
    }) {
      final mv = marginVFor(multiLine: multiLine);
      return 'Dialogue: 0,${ts(t0)},${ts(t1)},$styleName,,0,0,$mv,,$body';
    }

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
        '-1,0,0,0,100,100,0,0,$borderStyle,$outlineW,$shadowW,2,120,120,$marginV,0';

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
    // Hop Bounce: white text. Motion is per-word \move + \fscx/\fscy.
    buffer.writeln(
      sty(
        kHopBounceStyleName,
        '$neonFs',
        baseC,
        baseC,
        bgC,
        '1',
        '$outlineNeon',
      ),
    );
    final haloFs = math.max(22, (playResY * 0.038).round());
    final haloSideMargin = math.max(40, (playResX * 0.07).round());
    buffer.writeln(
      'Style: HaloClean,Montserrat Black,$haloFs,&H00FFFFFF&,&H00FFFFFF&,'
      '&H80000000&,&H00000000&,-1,0,0,0,100,100,0,0,1,0.65,0,2,'
      '$haloSideMargin,$haloSideMargin,$marginV,0',
    );
    // Side Glow: Montserrat italic, top-left (\an7), soft white glow
    final sideGlowFs = math.max(34, (playResY * 0.046).round());
    final sideGlowMargin = math.max(36, (playResX * 0.075).round());
    buffer.writeln(
      'Style: SerifHalo,Montserrat,$sideGlowFs,&H00FFFFFF&,&H00FFFFFF&,'
      '&H00000000&,&H00000000&,-1,1,0,0,100,100,0,0,1,0,0,7,'
      '$sideGlowMargin,$sideGlowMargin,$marginV,0',
    );
    // Typewriter: outline text; caret is an inline drawing, not a style.
    buffer.writeln(
      sty('Typewriter', '$neonFs', baseC, baseC, bgC, '1', '$outlineNeon'),
    );
    // Ink Underline: white text. The teal bar is a separate \p1 drawing.
    buffer.writeln(
      sty(
        kInkUnderlineStyleName,
        '$neonFs',
        baseC,
        baseC,
        bgC,
        '1',
        '$outlineNeon',
      ),
    );
    // Marker Paint: white glyphs. The butter band is a separate \p1 drawing.
    buffer.writeln(
      sty(
        kMarkerPaintStyleName,
        '$neonFs',
        baseC,
        baseC,
        bgC,
        '1',
        '$outlineNeon',
      ),
    );

    buffer.writeln();
    buffer.writeln('[Events]');
    buffer.writeln(
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
    );

    final totalMs = totalDuration.inMilliseconds.toDouble();
    const subtitleWordLeadMs = 15.0;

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
      final limitMs = clampEndMs ?? totalMs;
      for (final w in timings) {
        var ws = (w.start.inMilliseconds - subtitleWordLeadMs).clamp(
          0.0,
          limitMs,
        );
        var we = w.end.inMilliseconds.toDouble().clamp(ws, limitMs);
        if (we <= ws) we = math.min(ws + 40, limitMs);
        out.add((ws, we));
      }
      for (var i = 1; i < out.length; i++) {
        // Remove lead-time overlap without delaying the next spoken word.
        if (out[i].$1 < out[i - 1].$2) {
          out[i - 1] = (out[i - 1].$1, math.max(out[i - 1].$1, out[i].$1));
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
        ws = ws.clamp(0.0, cueEndMs);
        we = we.clamp(ws, cueEndMs);
        if (we <= ws) we = math.min(ws + 40, cueEndMs);
        out.add((ws, we));
      }
      if (out.length != displayWords.length) return null;
      for (var i = 1; i < out.length; i++) {
        if (out[i].$1 < out[i - 1].$2) {
          out[i - 1] = (out[i - 1].$1, math.max(out[i - 1].$1, out[i].$1));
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
      List<(double, double)> bounded(List<(double, double)> slots) => [
        for (final slot in slots)
          (
            slot.$1.clamp(startMs, endMs),
            slot.$2.clamp(slot.$1.clamp(startMs, endMs), endMs),
          ),
      ];
      final wt = wordTimings;
      if (wt != null && wt.isNotEmpty) {
        if (wt.length == displayWords.length) {
          return bounded(slotsFromTimingsList(wt, clampEndMs: endMs));
        }
        final fromWhisper = wordSlotsFromWhisper(
          displayWords,
          wt,
          startMs,
          endMs,
        );
        if (fromWhisper != null && fromWhisper.length == displayWords.length) {
          return bounded(fromWhisper);
        }
      }
      return wordSlotsEven(startMs, endMs, displayWords.length);
    }

    if (cues != null && cues.isNotEmpty) {
      const endPadMs = 700.0;
      const minDurMs = 50.0;
      // Track end of last emitted dialogue to prevent cross-cue overlap
      double prevCueEnd = 0;

      final orderedCues =
          cues
              .where((c) => c.end > c.start && c.text.trim().isNotEmpty)
              .toList()
            ..sort((a, b) => a.start.compareTo(b.start));
      for (var ci = 0; ci < orderedCues.length; ci++) {
        final c = orderedCues[ci];
        final nextStart = ci + 1 < orderedCues.length
            ? orderedCues[ci + 1].start.inMilliseconds.toDouble().clamp(
                0.0,
                totalMs,
              )
            : totalMs;
        var startMs = c.start.inMilliseconds.toDouble().clamp(0.0, totalMs);
        var endMs = (c.end.inMilliseconds.toDouble() + endPadMs).clamp(
          0.0,
          nextStart,
        );
        // Trim overlaps without moving the source speech timeline. Padding may
        // occupy a gap, but must never push all subsequent cues later.
        if (startMs < prevCueEnd) {
          if (endMs <= prevCueEnd) continue;
          startMs = prevCueEnd;
        }
        if (endMs - startMs < minDurMs) {
          endMs = math.min(startMs + minDurMs, nextStart);
        }
        if (endMs <= startMs) continue;

        if (captionStyle == SubtitleCaptionStyle.dualTone) {
          final singleLine = c.text
              .replaceAll(RegExp(r'\\N', caseSensitive: false), ' ')
              .replaceAll(RegExp(r'[\r\n\u2028\u2029]+'), ' ')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
          final cjk = SubtitleCaptionLayout.isMostlyCjk(singleLine);
          final words = cjk
              ? singleLine.runes.map(String.fromCharCode).toList()
              : singleLine
                    .split(RegExp(r'\s+'))
                    .where((w) => w.isNotEmpty)
                    .toList();
          if (words.isEmpty) continue;
          final slots = resolveWordSlots(startMs, endMs, words, c.wordTimings);
          final maxChars = math.max(
            10,
            (math.max(100, playResX - haloSideMargin * 2 - 240) /
                        math.max(6, haloFs * 0.62))
                    .floor() -
                1,
          );
          final baseX = (playResX / 2).round();
          final baseY = playResY - marginV;
          final glowBlur = math.max(1.6, (haloFs * 0.04 * 10).round() / 10);
          final outerBlur = math.max(2.4, (haloFs * 0.055 * 10).round() / 10);
          final shadowBlur = math.max(1.8, (haloFs * 0.045 * 10).round() / 10);
          final punct = RegExp(r'[.!?,;:…]$');
          var i = 0;
          var lastChunkEnd = startMs;
          while (i < words.length) {
            var end = i + 1;
            var chunkText = words[i];
            while (end < words.length) {
              final candidate = cjk
                  ? '$chunkText${words[end]}'
                  : '$chunkText ${words[end]}';
              final gap = slots[end].$1 - slots[end - 1].$2;
              if (candidate.length > maxChars ||
                  punct.hasMatch(chunkText) ||
                  gap >= 380 ||
                  (end - i >= 2 &&
                      candidate.length >= (maxChars * 0.72).floor())) {
                break;
              }
              chunkText = candidate;
              end++;
            }
            var chunkStart = slots[i].$1.clamp(startMs, endMs);
            var chunkEnd = slots[end - 1].$2.clamp(chunkStart, endMs);
            if (end < slots.length) {
              chunkEnd = math.min(chunkEnd, slots[end].$1);
            }
            // Satu baris waktu — cegah chunk overlap (ketimpa).
            if (chunkStart < lastChunkEnd) {
              chunkStart = lastChunkEnd;
            }
            if (chunkEnd <= chunkStart) {
              i = end;
              continue;
            }
            if (chunkEnd > chunkStart) {
              final pageText = _escapeAssDialogue(
                applySubtitleCase(chunkText, style.caseTransform),
              ).replaceAll(r'\N', ' ');
              final common = '\\an2\\q2\\fnMontserrat Black\\fs$haloFs\\fsp0';
              String line(int layer, String tags) =>
                  'Dialogue: $layer,${ts(chunkStart)},${ts(chunkEnd)},HaloClean,,'
                  '$haloSideMargin,$haloSideMargin,$marginV,,{$common$tags}$pageText';
              buffer.writeln(
                line(
                  0,
                  '\\fscx100\\fscy100\\pos(${baseX + 3},${baseY + 3})'
                  '\\bord0\\shad0\\blur$shadowBlur\\1c&H000000&\\1a&H50&'
                  '\\3a&HFF&\\4a&HFF&',
                ),
              );
              buffer.writeln(
                line(
                  1,
                  '\\fscx103\\fscy103\\pos($baseX,$baseY)\\bord0\\shad0'
                  '\\blur$outerBlur\\1c&HFFFFFF&\\1a&H98&\\3a&HFF&\\4a&HFF&',
                ),
              );
              buffer.writeln(
                line(
                  2,
                  '\\fscx101\\fscy101\\pos($baseX,$baseY)\\bord0\\shad0'
                  '\\blur$glowBlur\\1c&HFFFFFF&\\1a&H78&\\3a&HFF&\\4a&HFF&',
                ),
              );
              buffer.writeln(
                line(
                  3,
                  '\\fscx100\\fscy100\\pos($baseX,$baseY)\\bord0.65\\shad0'
                  '\\blur0\\1c&HFFFFFF&\\3c&H000000&\\3a&H55&\\4a&HFF&',
                ),
              );
              lastChunkEnd = chunkEnd;
            }
            i = end;
          }
          prevCueEnd = math.max(prevCueEnd, lastChunkEnd);
          continue;
        }

        if (captionStyle == SubtitleCaptionStyle.serifHaloStack) {
          // Side Glow (desktop serif-halo-stack): left stack, progressive stay,
          // max 3 lines / ~14 chars, 3-layer white glow, \an7.
          final singleLine = c.text
              .replaceAll(RegExp(r'\\N', caseSensitive: false), ' ')
              .replaceAll(RegExp(r'[\r\n\u2028\u2029]+'), ' ')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
          final rawWords = singleLine
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty)
              .toList();
          if (rawWords.isEmpty) continue;
          final displayWords = [
            for (final w in rawWords) applySubtitleCase(w, style.caseTransform),
          ];
          final slots = resolveWordSlots(
            startMs,
            endMs,
            displayWords,
            c.wordTimings,
          );
          const softMaxChars = 14;
          final pages =
              <
                ({
                  List<String> lines,
                  List<int> wordIndices,
                  double start,
                  double end,
                })
              >[];
          var pageLines = <String>[];
          var pageIndices = <int>[];
          var lineWords = <String>[];
          var lineIndices = <int>[];
          var lineLen = 0;

          void flushLine() {
            if (lineWords.isEmpty) return;
            pageLines.add(lineWords.join(' '));
            pageIndices.addAll(lineIndices);
            lineWords = [];
            lineIndices = [];
            lineLen = 0;
          }

          void flushPage() {
            flushLine();
            if (pageIndices.isEmpty) return;
            final startT = pageIndices.map((i) => slots[i].$1).reduce(math.min);
            final endT = pageIndices.map((i) => slots[i].$2).reduce(math.max);
            pages.add((
              lines: List<String>.from(pageLines),
              wordIndices: List<int>.from(pageIndices),
              start: startT,
              end: endT,
            ));
            pageLines = [];
            pageIndices = [];
          }

          for (var i = 0; i < displayWords.length; i++) {
            final w = displayWords[i];
            final nextLen = lineLen == 0 ? w.length : lineLen + 1 + w.length;
            if (lineWords.isNotEmpty && nextLen > softMaxChars) {
              flushLine();
              if (pageLines.length >= 3) flushPage();
            }
            lineWords.add(w);
            lineIndices.add(i);
            lineLen = lineWords.length == 1 ? w.length : lineLen + 1 + w.length;
          }
          flushPage();
          if (pages.isEmpty) continue;

          final baseFs = sideGlowFs;
          final leftX = sideGlowMargin;
          final lineStep = (baseFs * 1.22).round();
          // Samakan preview: verticalOffset ≈ pusat blok teks.
          // \an7 = top-left → angkat setengah baris supaya pusat dekat posY.
          final fixedTopY = (posY - (lineStep * 0.5).round()).clamp(
            24,
            playResY - lineStep * 3,
          );
          final glowBlur = math.max(1.8, (baseFs * 0.045 * 10).round() / 10);
          final outerBlur = math.max(2.8, (baseFs * 0.065 * 10).round() / 10);
          final sideFont = font.contains('Montserrat') ? 'Montserrat' : font;

          void pushGlowBlock(String body, double t0, double t1) {
            if (body.isEmpty) return;
            final common = '\\an7\\q2\\fn$sideFont\\fs$baseFs\\fsp0\\i1';
            String line(int layer, String tags) =>
                'Dialogue: $layer,${ts(t0)},${ts(t1)},SerifHalo,,'
                '$leftX,$leftX,$marginV,,{$common$tags}$body';
            buffer.writeln(
              line(
                0,
                '\\fscx104\\fscy104\\pos($leftX,$fixedTopY)\\bord0\\shad0'
                '\\blur$outerBlur\\1c&HFFFFFF&\\1a&H88&\\3a&HFF&\\4a&HFF&',
              ),
            );
            buffer.writeln(
              line(
                1,
                '\\fscx101\\fscy101\\pos($leftX,$fixedTopY)\\bord0\\shad0'
                '\\blur$glowBlur\\1c&HFFFFFF&\\1a&H70&\\3a&HFF&\\4a&HFF&',
              ),
            );
            buffer.writeln(
              line(
                2,
                '\\fscx100\\fscy100\\pos($leftX,$fixedTopY)\\bord0\\shad0'
                '\\blur0\\1c&HFFFFFF&\\1a&H00&\\3a&HFF&\\4a&HFF&',
              ),
            );
          }

          for (var pageIdx = 0; pageIdx < pages.length; pageIdx++) {
            final page = pages[pageIdx];
            final nextPageStart = pageIdx + 1 < pages.length
                ? pages[pageIdx + 1].start
                : null;
            var prevEmitEnd = math.max(page.start, startMs);

            for (var wi = 0; wi < page.wordIndices.length; wi++) {
              final globalIdx = page.wordIndices[wi];
              final slot = slots[globalIdx];
              final ws = math.max(page.start, math.max(slot.$1, prevEmitEnd));
              final nextGlobalIdx = wi + 1 < page.wordIndices.length
                  ? page.wordIndices[wi + 1]
                  : null;
              final nextStart = nextGlobalIdx != null
                  ? slots[nextGlobalIdx].$1
                  : null;
              var we = nextStart != null && nextStart > ws
                  ? math.min(page.end, math.min(endMs, nextStart))
                  : math.min(
                      page.end,
                      math.min(endMs, math.max(slot.$2, ws + 350)),
                    );
              if (nextPageStart != null && nextPageStart > ws) {
                we = math.min(we, nextPageStart);
              }
              if (we <= ws) continue;
              prevEmitEnd = we;

              final rebuilt = <String>[];
              var wc = 0;
              for (final ln in page.lines) {
                // Dart split() tidak keep capturing group — jangan andalkan \s di split.
                final wordsInLine = ln
                    .split(RegExp(r'\s+'))
                    .where((t) => t.isNotEmpty)
                    .toList();
                var lineHasSpoken = false;
                final parts = <String>[];
                for (final tok in wordsInLine) {
                  if (wc <= wi) {
                    lineHasSpoken = true;
                    if (parts.isNotEmpty) parts.add(' ');
                    final wtxt = _escapeAssDialogue(tok);
                    parts.add(
                      wc == wi
                          ? '{\\fscx118\\fscy118}$wtxt{\\fscx100\\fscy100}'
                          : wtxt,
                    );
                  }
                  wc += 1;
                }
                if (lineHasSpoken) {
                  rebuilt.add(parts.join());
                }
              }
              if (rebuilt.isEmpty) continue;
              pushGlowBlock(rebuilt.join(r'\N'), ws, we);
            }
          }
          prevCueEnd = endMs;
          continue;
        }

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
          }

          var segStart = frameAnchor;
          var segEnd = startMs + cueDur * (fi + 1) / frames.length;
          if (frameWordTimings != null && frameWordTimings.isNotEmpty) {
            final slots = resolveWordSlots(0, totalMs, ws, frameWordTimings);
            if (slots.length == ws.length) {
              segStart = slots.first.$1.clamp(startMs, endMs);
              segEnd = (slots.last.$2 + endPadMs).clamp(
                math.min(segStart + minDurMs, endMs),
                endMs,
              );
            } else {
              segStart = frameWordTimings.first.start.inMilliseconds
                  .toDouble()
                  .clamp(startMs, endMs);
              segEnd = (frameWordTimings.last.end.inMilliseconds + endPadMs)
                  .clamp(math.min(segStart + minDurMs, endMs), endMs);
            }
            frameAnchor = segEnd;
          } else {
            if (segEnd - segStart < minDurMs) {
              segEnd = math.min(segStart + minDurMs, endMs);
            }
            frameAnchor = segEnd;
          }
          // Padding belongs only to available silence. Do not display the old
          // caption frame over the next frame's first spoken word.
          if (frameWordTimings != null &&
              fullTimings != null &&
              wordTimeCursor < fullTimings.length &&
              fi + 1 < frames.length) {
            final nextFrameStart =
                (fullTimings[wordTimeCursor].start.inMilliseconds -
                        subtitleWordLeadMs)
                    .clamp(startMs, endMs);
            if (nextFrameStart > segStart) {
              segEnd = math.min(segEnd, nextFrameStart);
            }
            frameAnchor = segEnd;
          }
          if (segEnd <= segStart) continue;

          final text = _escapeAssDialogue(
            applySubtitleCase(lines.join('\n'), style.caseTransform),
          );
          // Harus sama token dengan [ws] (termasuk CJK per-rune) — jangan split ulang.
          final displayWs = ws
              .map(
                (w) => _escapeAssDialogue(
                  applySubtitleCase(w, style.caseTransform),
                ),
              )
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
          final multiLine = lineBreakIdx > 0 || lines.length > 1;

          String sep(int j) =>
              lineBreakIdx > 0 && j == lineBreakIdx ? r'\N' : ' ';

          final slotWindowEnd = segEnd;
          final slotWindowStart = segStart;

          switch (captionStyle) {
            // ── basic ─────────────────────────────────────────────────────
            case SubtitleCaptionStyle.basic:
            case SubtitleCaptionStyle.appleMix:
            case SubtitleCaptionStyle.roundedStory:
              final rendered = text.replaceAll('\n', r'\N');
              buffer.writeln(
                dlg(segStart, segEnd, 'Basic', rendered, multiLine: multiLine),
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
                // Outline diwarnai activeBg (box tebal) + shadow disembunyikan
                // supaya teks gelap tetap terbaca di atas highlight.
                buffer.writeln(
                  dlg(
                    wStart,
                    wEnd,
                    'WordTilt',
                    '{\\3c$activeBgC\\bord$boxBord\\4a&HFF&\\fscx92\\fscy92\\frz$rot'
                        '\\t(0,$dur,\\fscx100\\fscy100\\frz0)}${displayWs[wi]}',
                    multiLine: false,
                  ),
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
                if (wEnd <= wStart) continue;
                final popDur = ((wEnd - wStart) * 0.6).round().clamp(40, 160);
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  if (j == wi) {
                    sb.write(
                      '{\\1c$activeC\\3c$activeBgC\\bord$boxBord\\fscx96\\fscy96'
                      '\\t(0,$popDur,\\fscx100\\fscy100)}${displayWs[j]}$inactiveReset',
                    );
                  } else {
                    sb.write('$inactiveReset${displayWs[j]}');
                  }
                }
                buffer.writeln(
                  dlg(
                    wStart,
                    wEnd,
                    'NeonBase',
                    sb.toString(),
                    multiLine: multiLine,
                  ),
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
                  dlg(
                    wStart,
                    wEnd,
                    'FillBase',
                    sb.toString(),
                    multiLine: multiLine,
                  ),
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
                final nextStart = j + 1 < slots.length
                    ? slots[j + 1].$1
                    : slots[j].$2;
                final durCs = ((nextStart - slots[j].$1) / 10).round().clamp(
                  1,
                  10000,
                );
                sb.write('{\\k$durCs}${displayWs[j]}');
              }
              buffer.writeln(
                dlg(
                  kStart,
                  kEnd,
                  'Karaoke',
                  sb.toString(),
                  multiLine: multiLine,
                ),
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
                final pulse = (wEnd - wStart).round().clamp(40, 240);
                final peak = math.max(20, pulse ~/ 2);
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  if (j == wi) {
                    sb.write(
                      '{\\1c$activeC\\fscx100\\fscy100'
                      '\\t(0,$peak,\\fscx118\\fscy118)'
                      '\\t($peak,$pulse,\\fscx100\\fscy100)}${displayWs[j]}{\\rPunchBase}',
                    );
                  } else {
                    sb.write('{\\1c$baseC\\fscx100\\fscy100}${displayWs[j]}');
                  }
                }
                buffer.writeln(
                  dlg(
                    wStart,
                    wEnd,
                    'PunchBase',
                    sb.toString(),
                    multiLine: multiLine,
                  ),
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
                if (wEnd <= wStart) continue;
                final pulse = (wEnd - wStart).round().clamp(40, 240);
                final peak = math.max(20, pulse ~/ 2);
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  if (j < wi) {
                    sb.write('{\\1c$baseC}${displayWs[j]}');
                  } else if (j == wi) {
                    sb.write(
                      '{\\1c$activeC\\fscx100\\fscy100'
                      '\\t(0,$peak,\\fscx118\\fscy118)'
                      '\\t($peak,$pulse,\\fscx100\\fscy100)}${displayWs[j]}{\\rRevealBase}',
                    );
                  } else {
                    sb.write('{\\alpha&HFF&}${displayWs[j]}');
                  }
                }
                buffer.writeln(
                  dlg(
                    wStart,
                    wEnd,
                    'RevealBase',
                    sb.toString(),
                    multiLine: multiLine,
                  ),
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
                if (wEnd <= wStart) continue;
                final popDur = ((wEnd - wStart) * 0.6).round().clamp(40, 160);
                final sb = StringBuffer();
                for (var j = 0; j < displayWs.length; j++) {
                  if (j > 0) sb.write(sep(j));
                  if (j < wi) {
                    sb.write('$inactiveResetRev${displayWs[j]}');
                  } else if (j == wi) {
                    sb.write(
                      '{\\1c$activeC\\3c$activeBgC\\bord$boxBord\\fscx96\\fscy96'
                      '\\t(0,$popDur,\\fscx100\\fscy100)}${displayWs[j]}$inactiveResetRev',
                    );
                  } else {
                    sb.write('{\\alpha&HFF&}${displayWs[j]}');
                  }
                }
                buffer.writeln(
                  dlg(
                    wStart,
                    wEnd,
                    'NeonBase',
                    sb.toString(),
                    multiLine: multiLine,
                  ),
                );
              }

            case SubtitleCaptionStyle.inkUnderline:
              if (displayWs.isEmpty) continue framesLoop;
              final inkSlots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              final inkMeasureWs = [
                for (final w in ws) applySubtitleCase(w, style.caseTransform),
              ];
              final inkMv = marginVFor(multiLine: multiLine);
              final inkText = StringBuffer();
              for (var j = 0; j < displayWs.length; j++) {
                if (j > 0) inkText.write(sep(j));
                inkText.write(displayWs[j]);
              }
              buffer.writeln(
                dlg(
                  slotWindowStart,
                  slotWindowEnd,
                  kInkUnderlineStyleName,
                  inkText.toString(),
                  multiLine: multiLine,
                ),
              );
              final ink = planInkUnderline(
                assWords: displayWs,
                measureWords: inkMeasureWs,
                lineBreakIdx: lineBreakIdx,
                slots: inkSlots,
                frameStartMs: slotWindowStart,
                frameEndMs: slotWindowEnd,
                playResX: playResX,
                playResY: playResY,
                marginV: inkMv,
                lineStep: lineStep,
                fontSize: neonFs,
                multiLine: multiLine,
                barColorAss: activeBgC,
              );
              for (final bar in ink.bars) {
                if (bar.dialogue.isEmpty) continue;
                buffer.writeln(bar.dialogue);
              }

            case SubtitleCaptionStyle.markerPaint:
              if (displayWs.isEmpty) continue framesLoop;
              final markerSlots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              final markerMeasureWs = [
                for (final w in ws) applySubtitleCase(w, style.caseTransform),
              ];
              final markerMv = marginVFor(multiLine: multiLine);
              final markerText = StringBuffer();
              for (var j = 0; j < displayWs.length; j++) {
                if (j > 0) markerText.write(sep(j));
                markerText.write(displayWs[j]);
              }
              buffer.writeln(
                dlg(
                  slotWindowStart,
                  slotWindowEnd,
                  kMarkerPaintStyleName,
                  markerText.toString(),
                  multiLine: multiLine,
                ),
              );
              final marker = planMarkerPaint(
                assWords: displayWs,
                measureWords: markerMeasureWs,
                lineBreakIdx: lineBreakIdx,
                slots: markerSlots,
                frameStartMs: slotWindowStart,
                frameEndMs: slotWindowEnd,
                playResX: playResX,
                playResY: playResY,
                marginV: markerMv,
                lineStep: lineStep,
                fontSize: neonFs,
                multiLine: multiLine,
                bandColorAss: activeBgC,
              );
              for (final band in marker.bands) {
                if (band.dialogue.isEmpty) continue;
                buffer.writeln(band.dialogue);
              }

            case SubtitleCaptionStyle.hopBounce:
              if (displayWs.isEmpty) continue framesLoop;
              final hopSlots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              final hopMeasureWs = [
                for (final w in ws) applySubtitleCase(w, style.caseTransform),
              ];
              final hop = planHopBounce(
                assWords: displayWs,
                measureWords: hopMeasureWs,
                lineBreakIdx: lineBreakIdx,
                slots: hopSlots,
                frameStartMs: slotWindowStart,
                frameEndMs: slotWindowEnd,
                playResX: playResX,
                playResY: playResY,
                marginV: marginV,
                lineStep: lineStep,
                fontSize: neonFs,
                multiLine: multiLine,
                textColorAss: baseC,
                outlineColorAss: darkC,
                outlineWidth: outlineNeon.round(),
              );
              for (final line in hop.dialogues) {
                if (line.isEmpty) continue;
                buffer.writeln(line);
              }

            // Halo Glow ditangani per cue sebelum segmentFrames.
            case SubtitleCaptionStyle.dualTone:
            case SubtitleCaptionStyle.serifHaloStack:
              continue framesLoop;

            // ── typewriter-wipe ─────────────────────────────────────────────
            // Same displayWs + dlg as karaoke; caret is an inline \p1 wipe.
            case SubtitleCaptionStyle.typewriterWipe:
              if (displayWs.isEmpty) continue framesLoop;
              final twSlots = resolveWordSlots(
                slotWindowStart,
                slotWindowEnd,
                ws,
                frameWordTimings,
              );
              final plan = planTypewriterWipe(
                words: displayWs,
                wordSlots: twSlots,
                windowStartMs: slotWindowStart,
                windowEndMs: slotWindowEnd,
                lineBreakIdx: lineBreakIdx,
                wordsAlreadyEscaped: true,
              );
              if (plan.glyphs.isEmpty || plan.steps.isEmpty) {
                continue framesLoop;
              }
              for (final step in plan.steps) {
                final slices = typewriterCaretSlices(
                  startMs: step.startMs,
                  endMs: step.endMs,
                  originMs: slotWindowStart,
                );
                for (final slice in slices) {
                  if (slice.endMs <= slice.startMs) continue;
                  buffer.writeln(
                    dlg(
                      slice.startMs,
                      slice.endMs,
                      'Typewriter',
                      typewriterWipeDialogueBody(
                        glyphs: plan.glyphs,
                        revealedCount: step.revealedCount,
                        caretVisible: slice.caretVisible,
                        caretColor: baseC,
                      ),
                      multiLine: multiLine,
                    ),
                  );
                }
              }

            // ── opus-beat ───────────────────────────────────────────────────
            case SubtitleCaptionStyle.opusBeat:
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
                  dlg(
                    wStart,
                    wEnd,
                    'NeonBase',
                    sb.toString(),
                    multiLine: multiLine,
                  ),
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
          buffer.writeln(
            dlg(a, b, 'Basic', seg, multiLine: clamped.length > 1),
          );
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

  /// Clamp to the clip timeline. Rebasing requires an explicit source origin.
  List<SubtitleCue> normalizeSubtitleCuesForRender(
    List<SubtitleCue> cues, {
    Duration sourceTimeOrigin = Duration.zero,
    required Duration clipLen,
  }) {
    final clipMs = clipLen.inMilliseconds;
    if (clipMs <= 0 || cues.isEmpty) return cues;
    final shiftMs = sourceTimeOrigin.inMilliseconds;

    return cues
        .map((c) {
          var st = c.start.inMilliseconds;
          var en = c.end.inMilliseconds;
          List<SubtitleWordTiming>? words = c.wordTimings;
          if (shiftMs != 0) {
            // Potong di koordinat asli, lalu geser ke timeline klip (0-based).
            final absStart = Duration(milliseconds: st);
            final absEnd = Duration(milliseconds: en);
            words = SubtitleCue.wordTimingsInWindow(
              c.wordTimings,
              absStart,
              absEnd,
              rebaseToZeroFrom: Duration(milliseconds: shiftMs),
            );
            st -= shiftMs;
            en -= shiftMs;
          } else {
            words = SubtitleCue.wordTimingsInWindow(
              c.wordTimings,
              Duration(milliseconds: st.clamp(0, clipMs)),
              Duration(milliseconds: en.clamp(0, clipMs)),
            );
          }
          st = st.clamp(0, clipMs);
          en = en.clamp(st, clipMs);
          final start = Duration(milliseconds: st);
          final end = Duration(milliseconds: en);
          if (words != null) {
            words = SubtitleCue.wordTimingsInWindow(words, start, end);
          }
          return SubtitleCue(
            start: start,
            end: end,
            text: c.text,
            wordTimings: words,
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
    // Fontname ASS harus = family name internal font (bukan nama file), agar
    // libass memakai font kita, bukan fallback font sistem HP.
    final assFontName =
        _subtitleFontFamily[key] ?? _subtitleFontFamily[SubtitleFontKey.arial]!;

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

  /// Folder font Kinetic Mix / Rounded Story (semua Klip* .ttf di satu folder,
  /// = `public/fonts/apple-mix` desktop). Nama family ASS = nama internal font.
  Future<({String fontsDir, String assFontName})>
  _prepareAppleMixFonts() async {
    await AppleMixFonts.ensureLoaded();
    final tempDir = await getTemporaryDirectory();
    final fontsDir = Directory(
      '${tempDir.path}/klippod_burn_applemix_${DateTime.now().microsecondsSinceEpoch}',
    );
    if (await fontsDir.exists()) await fontsDir.delete(recursive: true);
    await fontsDir.create(recursive: true);
    for (final file in AppleMixFonts.fontFiles) {
      final data = await rootBundle.load('$kAppleMixFontsAssetDir/$file');
      await File('${fontsDir.path}/$file').writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    }
    debugPrint('Kinetic Mix fontsdir=${fontsDir.path}');
    return (fontsDir: fontsDir.path, assFontName: 'KlipAppleOutfit800');
  }

  /// Salin grid.mp4 dari asset ke storage (sekali; FFmpeg butuh path file).
  Future<File> _prepareKineticGrid() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'html_motion'));
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'grid.mp4'));
    final data = await rootBundle.load('assets/html_motion/grid.mp4');
    if (!await file.exists() || await file.length() != data.lengthInBytes) {
      await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    }
    return file;
  }

  /// All special-template rebuilds use the same user tuning as the first pass.
  String generateTemplateSubtitleAss({
    required List<SubtitleCue> cues,
    required SubtitleStyle style,
    required double duration,
    required int width,
    required int height,
    bool roundedFrame = false,
    List<AppleMixBeat>? beats,
  }) {
    final segs = _cuesToAppleMixSegs(cues);
    final fontScale = style.fontSize / SubtitleCaptionLayout.defaultUiFontSize;
    final offset = normalizeSubtitleOffset(style.verticalOffset);
    if (roundedFrame ||
        style.captionStyle == SubtitleCaptionStyle.roundedStory) {
      // Keep the preset's editorial placement at its default offset; move the
      // block by the user's adjustment, preserving the left/right composition.
      return buildRoundedStoryAss(
        segs,
        duration,
        width,
        height,
        fontScale: fontScale,
        verticalShift: offset - kRoundedStoryDefaultOffset,
      );
    }
    return buildAppleMixAss(
      segs,
      duration,
      (x: width.toDouble(), y: height.toDouble()),
      beats: beats,
      fontScale: fontScale,
      verticalOffset: offset,
    );
  }

  List<AppleMixSegIn> _cuesToAppleMixSegs(List<SubtitleCue> cues) => [
    for (final c in cues)
      AppleMixSegIn(
        start: c.start.inMilliseconds / 1000.0,
        end: c.end.inMilliseconds / 1000.0,
        text: c.text,
        words: c.wordTimings
            ?.map(
              (w) => AppleMixWordIn(
                start: w.start.inMilliseconds / 1000.0,
                end: w.end.inMilliseconds / 1000.0,
                text: w.word,
              ),
            )
            .toList(),
      ),
  ];

  ({double at, String sound, double gain})? _titleHookSfxAt({
    required OverlayConfig? titleCard,
    required OverlayConfig? introCard,
    required bool titleIntroTts,
    required Duration segmentStart,
    required double introPadSec,
    required double limitSec,
  }) {
    if (titleCard != null &&
        titleCard.enabled &&
        (titleCard.text?.trim().isNotEmpty ?? false)) {
      final rel =
          ((titleCard.textStart ?? segmentStart) - segmentStart)
              .inMilliseconds /
          1000.0;
      final cue = titleHookSfxEvent(
        style: titleCard.titleStyle,
        startSec: introPadSec + math.max(0.0, rel),
      );
      if (cue != null && cue.at >= 0 && cue.at < limitSec) return cue;
      return null;
    }
    if (titleIntroTts && introCard != null) {
      final cue = titleHookSfxEvent(
        style: introCard.titleStyle,
        startSec: 0.05,
      );
      if (cue != null && cue.at < limitSec) return cue;
    }
    return null;
  }

  /// Mix bed SFX ke audio klip (desktop: amix duration=first normalize=0).
  Future<File> _applyClipSfx(
    File video,
    List<ClipSfxEvent> events,
    double durationSec,
  ) async {
    final info = await probeLocalFile(video);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final bed = File(p.join(video.parent.path, 'selected_sfx_$stamp.wav'));
    final output = File(p.join(video.parent.path, 'selected_sfx_$stamp.mp4'));
    try {
      await writeClipSfxBed(bed, durationSec, events);
      final graph = info.hasAudio
          ? '[0:a][1:a]amix=inputs=2:duration=first:normalize=0:dropout_transition=0[aout]'
          : '[1:a]anull[aout]';
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i',
        video.path,
        '-i',
        bed.path,
        '-filter_complex',
        graph,
        '-map',
        '0:v',
        '-map',
        '[aout]',
        '-c:v',
        'copy',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-t',
        durationSec.toStringAsFixed(3),
        '-movflags',
        '+faststart',
        output.path,
      ]);
      final rc = await session.getReturnCode();
      if (rc?.isValueSuccess() != true || !await output.exists()) {
        final logs = await session.getAllLogsAsString();
        throw Exception('SFX gagal dicampur: $logs');
      }
      return output;
    } catch (_) {
      if (await output.exists()) {
        try {
          await output.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      try {
        if (await bed.exists()) await bed.delete();
      } catch (_) {}
    }
  }

  /// Pass 2: burn ASS ke video yang sudah di-render (AF + overlay).
  /// [gridWindows] (Kinetic Mix): overlay grid.mp4 di bawah subtitle, hanya
  /// pada jendela `between(t,start,end)` (mirror route cut-video desktop).
  Future<File> _burnSubtitlesOnVideo({
    required File input,
    required File assFile,
    required RenderQuality quality,
    double? totalDurationSec,
    void Function(double fraction)? onProgress,
    List<({double start, double end})> gridWindows = const [],
    bool gridRounded = false,
    String gridBackground = 'black',
    int outWidth = 0,
    int outHeight = 0,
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
    final escapedFontsDir = _escapeFilterPath(assFile.parent.path);
    const subFilter = 'subtitles=filename=';
    final primaryFilter = '$subFilter$escapedPath:fontsdir=$escapedFontsDir';
    final dir = await _resolveOutputDir();
    final output = File(
      '${dir.path}/klippod_subburn_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );

    final totalMs = (totalDurationSec ?? 0) * 1000;
    Future<void> runCmd(List<String> cmd, String label) async {
      debugPrint('FFmpeg $label: ${cmd.join(' ')}');
      final completer = Completer<void>();
      await FFmpegKit.executeWithArgumentsAsync(
        cmd,
        (session) async {
          final rc = await session.getReturnCode();
          if (rc == null || !rc.isValueSuccess()) {
            final logs = (await session.getAllLogsAsString()) ?? '';
            completer.completeError(Exception('$label gagal: $logs'));
          } else {
            completer.complete();
          }
        },
        null,
        (stats) {
          if (onProgress != null && totalMs > 0) {
            final f = (stats.getTime() / totalMs).clamp(0.0, 1.0);
            onProgress(f);
          }
        },
      );
      await completer.future;
    }

    final useGrid = gridWindows.isNotEmpty && outWidth > 0 && outHeight > 0;
    File? gridFile;
    if (useGrid) gridFile = await _prepareKineticGrid();

    List<String> videoCmd(String vf, {required String encoder}) {
      final isHw = encoder == 'h264_mediacodec';
      final grid = gridFile;
      String? gridGraph;
      if (useGrid && grid != null) {
        // Mirror desktop: grid di bawah subtitle, enable=between() per jendela.
        final w = outWidth;
        final h = outHeight;
        final enableParts = gridWindows
            .map(
              (win) =>
                  'between(t\\,${win.start.toStringAsFixed(3)}\\,${win.end.toStringAsFixed(3)})',
            )
            .join('+');
        final gridChain = gridRounded
            ? '[1:v]scale=$w:$w:force_original_aspect_ratio=increase,crop=$w:$w,${roundedVideoFilter(w, h, background: gridBackground, tag: 'mixrounded')}[amixbg]'
            : '[1:v]scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h,setsar=1,format=yuv420p[amixbg]';
        gridGraph =
            "$gridChain;[0:v][amixbg]overlay=0:0:format=auto:shortest=1:enable='$enableParts'[amixout];"
            '[amixout]$vf${isHw ? ',format=nv12' : ''}[vout]';
      }
      return [
        '-y',
        if (gridGraph != null) ...[
          '-i',
          input.path,
          '-stream_loop',
          '-1',
          '-i',
          grid!.path,
          '-filter_complex',
          gridGraph,
          '-map',
          '[vout]',
          '-map',
          '0:a?',
          if ((totalDurationSec ?? 0) > 0) ...[
            '-t',
            totalDurationSec!.toStringAsFixed(3),
          ],
        ] else ...[
          '-i',
          input.path,
          '-vf',
          isHw ? '$vf,format=nv12' : vf,
        ],
        '-c:v',
        encoder,
        if (!isHw) ...['-preset', _x264Preset(quality)],
        '-pix_fmt',
        isHw ? 'nv12' : 'yuv420p',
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
    }

    try {
      onProgress?.call(0.05);
      Object? lastErr;
      for (final enc in _transcodeEncoders(preferHardware: true)) {
        try {
          await runCmd(
            videoCmd(primaryFilter, encoder: enc),
            'subtitle pass ($enc)',
          );
          lastErr = null;
          break;
        } catch (e) {
          lastErr = e;
          debugPrint('Subtitle pass encoder $enc failed: $e');
          if (await output.exists()) {
            try {
              await output.delete();
            } catch (_) {}
          }
        }
      }
      if (lastErr != null) throw lastErr;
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
    return _subtitleFontFamily[key] ??
        _subtitleFontFamily[SubtitleFontKey.arial]!;
  }

  // ignore: unused_element
  String _subtitleFontFileBase(SubtitleFontKey key) {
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
        if (width > 0 && height > 0) continue;
        final w =
            s.getWidth() ??
            int.tryParse(props?['width']?.toString() ?? '') ??
            int.tryParse(props?['coded_width']?.toString() ?? '') ??
            0;
        final h =
            s.getHeight() ??
            int.tryParse(props?['height']?.toString() ?? '') ??
            int.tryParse(props?['coded_height']?.toString() ?? '') ??
            0;
        if (w > 0 && h > 0) {
          width = w;
          height = h;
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

class _TitleIntroBake {
  final File still;
  final File audio;
  final double durationSec;

  const _TitleIntroBake({
    required this.still,
    required this.audio,
    required this.durationSec,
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
