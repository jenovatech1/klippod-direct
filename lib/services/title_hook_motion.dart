import 'dart:math' as math;

import '../models/clip_models.dart';

/// Timing + SFX impact untuk hook title animasi (Stamp Slam / Ketik / Glitch).
class TitleKetik {
  static const desktopId = 'ketik';
  static const typeDur = 0.85;
  static const caretBlink = 0.22;
  static const holdUntil = 3.6;
  static const fadeEnd = 3.85;
  static const sfxAt = 0.04;
  static const sound = 'title_ketik';
  static const gain = 0.85;
}

class TitleGlitch {
  static const desktopId = 'glitch';
  static const burst = 0.42;
  static const settle = 0.55;
  static const holdUntil = 3.6;
  static const fadeEnd = 3.85;
  static const sfxAt = 0.06;
  static const sound = 'title_glitch';
  static const gain = 0.95;
}

class KetikPose {
  final double reveal;
  final bool caretOn;
  final double opacity;
  const KetikPose({
    required this.reveal,
    required this.caretOn,
    required this.opacity,
  });
}

class GlitchPose {
  final double opacity;
  final double shiftX;
  final double shiftY;
  final double rgbSplit;
  const GlitchPose({
    required this.opacity,
    required this.shiftX,
    required this.shiftY,
    required this.rgbSplit,
  });
}

KetikPose ketikPoseAt(double t, {required double visibleSec}) {
  final life = visibleSec.clamp(0.5, TitleKetik.fadeEnd);
  final fadeStart = TitleKetik.holdUntil
      .clamp(TitleKetik.typeDur, life - 0.2)
      .toDouble();
  final reveal = (t / TitleKetik.typeDur).clamp(0.0, 1.0);
  var opacity = 1.0;
  if (t >= fadeStart) {
    opacity = 1 - ((t - fadeStart) / 0.2).clamp(0.0, 1.0);
  }
  if (t >= life) opacity = 0;
  final caretOn =
      reveal < 1 && ((t / TitleKetik.caretBlink).floor() % 2 == 0);
  return KetikPose(reveal: reveal, caretOn: caretOn, opacity: opacity);
}

GlitchPose glitchPoseAt(double t, {required double visibleSec}) {
  final life = visibleSec.clamp(0.5, TitleGlitch.fadeEnd);
  final fadeStart = TitleGlitch.holdUntil
      .clamp(TitleGlitch.settle, life - 0.2)
      .toDouble();
  var opacity = 1.0;
  var shiftX = 0.0;
  var shiftY = 0.0;
  var rgbSplit = 0.0;
  if (t < TitleGlitch.burst) {
    final p = t / TitleGlitch.burst;
    rgbSplit = (1 - p) * 8;
    shiftX = math.sin(t * 55) * (6 * (1 - p));
    shiftY = math.cos(t * 41) * (3 * (1 - p));
    final flicker = 0.35 + 0.65 * (math.sin(t * 90) * 0.5 + 0.5);
    opacity = (0.2 + p * 1.2).clamp(0.0, 1.0) * flicker;
  } else if (t < TitleGlitch.settle) {
    final p =
        (t - TitleGlitch.burst) / (TitleGlitch.settle - TitleGlitch.burst);
    rgbSplit = (1 - p) * 2;
    shiftX = (1 - p) * math.sin(t * 20);
  }
  if (t >= fadeStart) {
    opacity *= 1 - ((t - fadeStart) / 0.2).clamp(0.0, 1.0);
  }
  if (t >= life) opacity = 0;
  return GlitchPose(
    opacity: opacity.clamp(0.0, 1.0),
    shiftX: shiftX,
    shiftY: shiftY,
    rgbSplit: rgbSplit,
  );
}

bool isAnimatedTitleTemplate(ClipTitleTemplateId id) =>
    id == ClipTitleTemplateId.stampSlam ||
    id == ClipTitleTemplateId.ketik ||
    id == ClipTitleTemplateId.glitch;

({double at, String sound, double gain})? titleHookSfxEvent({
  required ClipTitleTemplateId style,
  required double startSec,
}) {
  switch (style) {
    case ClipTitleTemplateId.stampSlam:
      return (at: startSec + 0.18, sound: 'thud', gain: 0.62);
    case ClipTitleTemplateId.ketik:
      return (
        at: startSec + TitleKetik.sfxAt,
        sound: TitleKetik.sound,
        gain: TitleKetik.gain,
      );
    case ClipTitleTemplateId.glitch:
      return (
        at: startSec + TitleGlitch.sfxAt,
        sound: TitleGlitch.sound,
        gain: TitleGlitch.gain,
      );
    default:
      return null;
  }
}
