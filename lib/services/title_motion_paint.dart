import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import '../models/clip_models.dart';
import '../utils/title_card_layout.dart';
import 'stamp_slam.dart';
import 'title_hook_motion.dart';

class TitleMotionRaw {
  final File file;
  final StampSlamPlacement placement;
  const TitleMotionRaw({required this.file, required this.placement});
}

/// Raster animasi Ketik / Glitch ke raw RGBA (pola Stamp Slam).
Future<TitleMotionRaw?> encodeTitleMotionRaw({
  required OverlayConfig overlay,
  required int frameWidth,
  required int frameHeight,
  required double relStart,
  required double visibleSec,
}) async {
  final style = overlay.titleStyle;
  if (style != ClipTitleTemplateId.ketik &&
      style != ClipTitleTemplateId.glitch) {
    return null;
  }
  final template = overlayTextTemplateSpec(overlay.textTemplate);
  final baseText = overlay.text?.trim() ?? '';
  if (baseText.isEmpty) return null;
  final metrics = TitleCardLayout.fit(
    rawText: baseText,
    frameWidth: frameWidth.toDouble(),
    titleWidthFrac: overlay.textWidth,
    uppercase: template.uppercase,
  );
  final fullText = metrics.displayText.isEmpty
      ? (template.uppercase ? baseText.toUpperCase() : baseText)
      : metrics.displayText;
  final boxW = metrics.contentWidth + metrics.padH * 2;
  final boxH = metrics.contentHeight + metrics.padV * 2;
  final padX = boxW * 0.35;
  final padY = boxH * 0.45;
  final canvasW = _even(boxW + padX * 2);
  final canvasH = _even(boxH + padY * 2);
  final cx = overlay.textPosX.clamp(0.0, 1.0) * frameWidth;
  final cy = overlay.textPosY.clamp(0.0, 1.0) * frameHeight;
  final visible = math.max(0.12, visibleSec);
  final animSec = style == ClipTitleTemplateId.ketik
      ? math.min(TitleKetik.typeDur + 0.05, visible)
      : math.min(TitleGlitch.settle + 0.05, visible);
  const fps = 30;
  final frames = math.max(1, (animSec * fps).ceil());
  final fadeStart = style == ClipTitleTemplateId.ketik
      ? TitleKetik.holdUntil.clamp(TitleKetik.typeDur, visible - 0.2)
      : TitleGlitch.holdUntil.clamp(TitleGlitch.settle, visible - 0.2);
  final out = File(
    '${(await getTemporaryDirectory()).path}/klippod_title_${style.name}_${DateTime.now().microsecondsSinceEpoch}.rgba',
  );
  final sink = out.openWrite();
  try {
    for (var i = 0; i < frames; i++) {
      final t = math.min(visible, (i + 0.5) / fps);
      final bytes = style == ClipTitleTemplateId.ketik
          ? await _rasterKetik(
              canvasW: canvasW,
              canvasH: canvasH,
              fullText: fullText,
              fontSize: metrics.fontSize,
              padH: metrics.padH,
              maxTextWidth: metrics.maxTextWidth,
              contentW: metrics.contentWidth,
              masterOpacity: overlay.textOpacity.clamp(0.0, 1.0),
              t: t,
              visibleSec: visible,
            )
          : await _rasterGlitch(
              canvasW: canvasW,
              canvasH: canvasH,
              fullText: fullText,
              fontSize: metrics.fontSize,
              padH: metrics.padH,
              maxTextWidth: metrics.maxTextWidth,
              contentW: metrics.contentWidth,
              masterOpacity: overlay.textOpacity.clamp(0.0, 1.0),
              t: t,
              visibleSec: visible,
            );
      sink.add(bytes);
    }
  } finally {
    await sink.flush();
    await sink.close();
  }
  return TitleMotionRaw(
    file: out,
    placement: StampSlamPlacement(
      width: canvasW,
      height: canvasH,
      x: (cx - canvasW / 2).round(),
      y: (cy - canvasH / 2).round(),
      frames: frames,
      relStart: relStart,
      visibleSec: visible,
      animSec: animSec,
      fadeStart: fadeStart,
      fadeDur: 0.2,
    ),
  );
}

Future<Uint8List> _rasterKetik({
  required int canvasW,
  required int canvasH,
  required String fullText,
  required double fontSize,
  required double padH,
  required double maxTextWidth,
  required double contentW,
  required double masterOpacity,
  required double t,
  required double visibleSec,
}) async {
  final pose = ketikPoseAt(t, visibleSec: visibleSec);
  final count = (fullText.length * pose.reveal).floor().clamp(0, fullText.length);
  final shown = fullText.substring(0, count);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final opacity = (pose.opacity * masterOpacity).clamp(0.0, 1.0);
  final style = TextStyle(
    fontSize: fontSize,
    fontFamily: TitleCardLayout.fontFamily,
    fontWeight: FontWeight.w900,
    color: const Color(0xFFFFFFFF).withValues(alpha: opacity),
    shadows: [
      Shadow(
        color: const Color(0xFF000000).withValues(alpha: opacity),
        blurRadius: 2,
        offset: const Offset(1.5, 1.5),
      ),
    ],
  );
  final tp = TextPainter(
    text: TextSpan(
      text: shown + (pose.caretOn ? '▌' : ''),
      style: style,
    ),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
  )..layout(maxWidth: maxTextWidth);
  tp.paint(
    canvas,
    Offset((canvasW - contentW) / 2 + padH, (canvasH - tp.height) / 2),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(canvasW, canvasH);
  final bd = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return bd!.buffer.asUint8List();
}

Future<Uint8List> _rasterGlitch({
  required int canvasW,
  required int canvasH,
  required String fullText,
  required double fontSize,
  required double padH,
  required double maxTextWidth,
  required double contentW,
  required double masterOpacity,
  required double t,
  required double visibleSec,
}) async {
  final pose = glitchPoseAt(t, visibleSec: visibleSec);
  final opacity = (pose.opacity * masterOpacity).clamp(0.0, 1.0);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);

  void paintColored(Color color, Offset shift, double a) {
    final tp = TextPainter(
      text: TextSpan(
        text: fullText,
        style: TextStyle(
          fontSize: fontSize,
          fontFamily: TitleCardLayout.fontFamily,
          fontWeight: FontWeight.w900,
          color: color.withValues(alpha: a),
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: maxTextWidth);
    tp.paint(
      canvas,
      Offset(
        (canvasW - contentW) / 2 + padH + shift.dx,
        (canvasH - tp.height) / 2 + shift.dy,
      ),
    );
  }

  if (pose.rgbSplit > 0.4) {
    paintColored(
      const Color(0xFFFF3B5C),
      Offset(pose.rgbSplit + pose.shiftX, pose.shiftY),
      opacity * 0.55,
    );
    paintColored(
      const Color(0xFF3BFFF0),
      Offset(-pose.rgbSplit + pose.shiftX, pose.shiftY + 1),
      opacity * 0.45,
    );
  }
  paintColored(
    const Color(0xFFE8FFF8),
    Offset(pose.shiftX, pose.shiftY),
    opacity,
  );

  final picture = recorder.endRecording();
  final image = await picture.toImage(canvasW, canvasH);
  final bd = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return bd!.buffer.asUint8List();
}

int _even(double n) => math.max(2, (n / 2).ceil() * 2);
