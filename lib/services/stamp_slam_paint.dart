import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import '../models/clip_models.dart';
import '../utils/title_card_layout.dart';
import 'stamp_slam.dart';

class StampSlamRaw {
  final File file;
  final StampSlamPlacement placement;

  const StampSlamRaw({required this.file, required this.placement});
}

/// Raster kartu + ring ke raw RGBA (animasi singkat). Frame terakhir adalah
/// pose diam; FFmpeg yang menahan dan fade.
Future<StampSlamRaw> encodeStampSlamRaw({
  required OverlayConfig overlay,
  required int frameWidth,
  required int frameHeight,
  required double relStart,
  required double visibleSec,
}) async {
  final template = overlayTextTemplateSpec(overlay.textTemplate);
  final baseText = overlay.text?.trim() ?? '';
  final metrics = TitleCardLayout.fit(
    rawText: baseText,
    frameWidth: frameWidth.toDouble(),
    titleWidthFrac: overlay.textWidth,
    uppercase: template.uppercase,
  );
  final text = metrics.displayText.isEmpty
      ? (template.uppercase ? baseText.toUpperCase() : baseText)
      : metrics.displayText;
  final boxW = metrics.contentWidth + metrics.padH * 2;
  final boxH = metrics.contentHeight + metrics.padV * 2;
  final padX = boxW * 0.50;
  final padY = math.max(boxH * 0.70, boxW * 0.22);
  final canvasW = _even(boxW + padX * 2);
  final canvasH = _even(boxH + padY * 2);
  final card = Rect.fromLTWH(
    (canvasW - boxW) / 2,
    (canvasH - boxH) / 2,
    boxW,
    boxH,
  );
  final cx = overlay.textPosX.clamp(0.0, 1.0) * frameWidth;
  final cy = overlay.textPosY.clamp(0.0, 1.0) * frameHeight;
  final visible = math.max(0.12, visibleSec);
  final animSec = math.min(StampSlam.animEnd, visible);
  final frames = math.max(1, (animSec * StampSlam.fps).ceil());
  final fade = StampSlam.fadeWindow(visible);
  final out = File(
    '${(await getTemporaryDirectory()).path}/klippod_stamp_${DateTime.now().microsecondsSinceEpoch}.rgba',
  );
  final sink = out.openWrite();
  try {
    for (var i = 0; i < frames; i++) {
      final t = math.min(visible, (i + 0.5) / StampSlam.fps);
      final pose = StampSlam.poseAt(t, visibleSec: visible);
      final bytes = await _raster(
        canvasW: canvasW,
        canvasH: canvasH,
        card: card,
        pose: pose,
        text: text,
        fontSize: metrics.fontSize,
        padH: metrics.padH,
        maxTextWidth: metrics.maxTextWidth,
        contentW: metrics.contentWidth,
        masterOpacity: overlay.textOpacity.clamp(0.0, 1.0),
        impactFx: true,
      );
      sink.add(bytes);
    }
  } finally {
    await sink.flush();
    await sink.close();
  }
  return StampSlamRaw(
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
      fadeStart: fade.fadeStart,
      fadeDur: math.max(0.04, fade.fadeEnd - fade.fadeStart),
    ),
  );
}

/// Pose diam (intro TTS / fallback) di kanvas penuh.
void paintStampSlamStill(
  Canvas canvas,
  Rect card, {
  required String text,
  required double fontSize,
  required double padH,
  required double maxTextWidth,
  required double contentW,
  required double masterOpacity,
}) {
  paintStampSlamFrame(
    canvas: canvas,
    card: card,
    pose: StampSlam.settled,
    text: text,
    fontSize: fontSize,
    padH: padH,
    maxTextWidth: maxTextWidth,
    contentW: contentW,
    masterOpacity: masterOpacity,
    impactFx: false,
  );
}

void paintStampSlamFrame({
  required Canvas canvas,
  required Rect card,
  required StampSlamPose pose,
  required String text,
  required double fontSize,
  required double padH,
  required double maxTextWidth,
  required double contentW,
  required double masterOpacity,
  required bool impactFx,
}) {
  final opacity = (pose.opacity * masterOpacity).clamp(0.0, 1.0);
  if (impactFx && pose.puffOpacity > 0.02) {
    _paintPuff(canvas, card, pose, fontSize);
  }
  if (impactFx && pose.ringOpacity > 0.02) {
    _paintRing(canvas, card, pose, fontSize);
  }
  if (opacity < 0.01) return;

  final origin = Offset(card.center.dx, card.top + card.height * 0.60);
  canvas.save();
  canvas.translate(origin.dx, origin.dy);
  canvas.rotate(pose.rotationDeg * math.pi / 180);
  canvas.scale(pose.scaleX, pose.scaleY);
  canvas.translate(-origin.dx, -origin.dy);
  canvas.saveLayer(
    card.inflate(fontSize),
    Paint()..color = Color.fromRGBO(255, 255, 255, opacity),
  );

  final outer = (fontSize * 0.16).clamp(2.5, 16.0);
  final gap = (fontSize * 0.09).clamp(2.0, 10.0);
  final inner = (fontSize * 0.05).clamp(1.2, 5.0);
  final radius = (fontSize * 0.16).clamp(4.0, 18.0);
  final rrect = RRect.fromRectAndRadius(card, Radius.circular(radius));
  canvas.drawRRect(
    rrect.shift(Offset(0, fontSize * 0.08)),
    Paint()
      ..color = const Color(0x59000000)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, fontSize * 0.16),
  );
  canvas.drawRRect(rrect, Paint()..color = const Color(StampSlam.paper));
  canvas.save();
  canvas.clipRRect(rrect);
  _paintSpeckle(canvas, card);
  canvas.restore();
  canvas.drawRRect(
    rrect,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = outer
      ..color = const Color(StampSlam.ink),
  );
  final inset = math.min(
    outer * 0.55 + gap,
    math.min(card.width, card.height) / 4,
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(card.deflate(inset), Radius.circular(radius * 0.7)),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = inner
      ..color = const Color(StampSlam.ink),
  );

  if (text.isNotEmpty) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontFamily: TitleCardLayout.fontFamily,
          fontWeight: FontWeight.w900,
          letterSpacing: TitleCardLayout.letterSpacing,
          height: TitleCardLayout.lineHeight,
          color: const Color(StampSlam.ink),
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: TitleCardLayout.maxLines,
    )..layout(maxWidth: maxTextWidth);
    painter.paint(
      canvas,
      Offset(
        card.left + padH + (contentW - painter.width) / 2,
        card.top + (card.height - painter.height) / 2,
      ),
    );
  }

  canvas.restore();
  canvas.restore();
}

void _paintRing(Canvas canvas, Rect card, StampSlamPose pose, double fontSize) {
  final rx = card.width * 0.575 * pose.ringScale;
  final ry = rx / 2.1;
  final path = Path();
  const steps = 56;
  for (var i = 0; i <= steps; i++) {
    final a = i / steps * math.pi * 2;
    final w = stampRingWobble(a);
    final p = Offset(
      card.center.dx + math.cos(a) * rx * w,
      card.center.dy + math.sin(a) * ry * w,
    );
    if (i == 0) {
      path.moveTo(p.dx, p.dy);
    } else {
      path.lineTo(p.dx, p.dy);
    }
  }
  path.close();
  canvas.drawPath(
    path,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (fontSize * 0.14).clamp(2.0, 14.0)
      ..color = const Color(StampSlam.ink).withValues(alpha: 0.55 * pose.ringOpacity),
  );
}

void _paintPuff(Canvas canvas, Rect card, StampSlamPose pose, double fontSize) {
  const spots = <(double, double, bool)>[
    (-0.46, 0.05, true),
    (0.48, -0.08, true),
    (-0.22, -0.42, false),
    (0.28, 0.40, false),
    (-0.50, -0.28, false),
    (0.52, 0.30, true),
  ];
  final reach = card.width * 0.55 * pose.puffScale;
  for (final spot in spots) {
    final c = Offset(
      card.center.dx + spot.$1 * reach,
      card.center.dy + spot.$2 * reach * 0.55,
    );
    final rad = (fontSize * (spot.$3 ? 0.16 : 0.10)).clamp(1.5, 10.0);
    canvas.drawCircle(
      c,
      rad,
      Paint()
        ..color = Color(spot.$3 ? StampSlam.paper : StampSlam.ink)
            .withValues(alpha: (spot.$3 ? 0.75 : 0.55) * pose.puffOpacity),
    );
  }
}

void _paintSpeckle(Canvas canvas, Rect card) {
  var rng = 0x51A11;
  for (var i = 0; i < 36; i++) {
    rng = (1103515245 * rng + 12345) & 0x7fffffff;
    final u = rng / 0x7fffffff;
    rng = (1103515245 * rng + 12345) & 0x7fffffff;
    final v = rng / 0x7fffffff;
    final ink = i.isEven;
    canvas.drawCircle(
      Offset(card.left + u * card.width, card.top + v * card.height),
      ink ? 1.1 : 1.6,
      Paint()
        ..color = Color(ink ? StampSlam.ink : 0xFFD9D0C2)
            .withValues(alpha: ink ? 0.16 : 0.55),
    );
  }
}

Future<Uint8List> _raster({
  required int canvasW,
  required int canvasH,
  required Rect card,
  required StampSlamPose pose,
  required String text,
  required double fontSize,
  required double padH,
  required double maxTextWidth,
  required double contentW,
  required double masterOpacity,
  required bool impactFx,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, canvasW.toDouble(), canvasH.toDouble()),
  );
  paintStampSlamFrame(
    canvas: canvas,
    card: card,
    pose: pose,
    text: text,
    fontSize: fontSize,
    padH: padH,
    maxTextWidth: maxTextWidth,
    contentW: contentW,
    masterOpacity: masterOpacity,
    impactFx: impactFx,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(canvasW, canvasH);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  if (data == null) {
    throw Exception('Gagal raster stamp-slam.');
  }
  return data.buffer.asUint8List();
}

int _even(double v) {
  final n = v.ceil();
  return n.isEven ? n : n + 1;
}
