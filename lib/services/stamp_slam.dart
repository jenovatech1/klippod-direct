import 'dart:math' as math;
import 'dart:typed_data';

/// Hook title `stamp-slam` (Stamp Slam).
///
/// Timing mengikuti preview CSS: kartu mulai 1.6x / −6° transparan, menghantam
/// 1.0x / −3° dalam 0.18 dtk, squash kecil, ring tinta ~0.30 dtk, tahan lalu
/// fade. Intro 5 dtk fade di ~3.7 dtk; durasi full-clip menahan kartu sampai
/// akhir lalu fade singkat.
class StampSlam {
  static const desktopId = 'stamp-slam';
  static const paper = 0xFFF4EFE6;
  static const ink = 0xFFD7262E;
  static const impact = 0.18;
  static const squash = 0.23;
  static const settle = 0.30;
  static const animEnd = 0.55;
  static const holdEnd = 3.70;
  static const fadeEnd = 3.90;
  static const introWindow = 5.0;
  static const fps = 30;
  static const thudSound = 'thud';

  static const settled = StampSlamPose(
    scaleX: 1,
    scaleY: 1,
    rotationDeg: -3,
    opacity: 1,
    ringScale: 1.35,
    ringOpacity: 0,
    puffScale: 1.25,
    puffOpacity: 0,
  );

  static ({double fadeStart, double fadeEnd}) fadeWindow(double visibleSec) {
    final visible = visibleSec.isFinite ? math.max(0.12, visibleSec) : introWindow;
    if (visible > introWindow + 0.05) {
      final start = math.max(settle, visible - 0.22);
      return (fadeStart: start, fadeEnd: math.max(start + 0.12, visible));
    }
    final end = math.min(fadeEnd, visible);
    var start = math.min(holdEnd, math.max(settle, end - 0.20));
    if (start >= end - 0.04) start = math.max(0.0, end - 0.16);
    return (fadeStart: start, fadeEnd: math.max(start + 0.08, end));
  }

  static StampSlamPose poseAt(double t, {required double visibleSec}) {
    final fade = fadeWindow(visibleSec);
    var scaleX = 1.0;
    var scaleY = 1.0;
    var rotation = -3.0;
    var opacity = 1.0;
    var ringScale = 1.35;
    var ringOpacity = 0.0;
    var puffScale = 1.25;
    var puffOpacity = 0.0;

    if (t <= 0) {
      scaleX = scaleY = 1.6;
      rotation = -6;
      opacity = 0;
    } else if (t < impact) {
      final u = _easeIn((t / impact).clamp(0.0, 1.0));
      scaleX = scaleY = _lerp(1.6, 1.0, u);
      rotation = _lerp(-6, -3, u);
      opacity = u;
    } else if (t < squash) {
      final u = _easeOut(((t - impact) / (squash - impact)).clamp(0.0, 1.0));
      scaleX = _lerp(1.0, 1.03, u);
      scaleY = _lerp(1.0, 0.96, u);
    } else if (t < settle) {
      final u = _easeOut(((t - squash) / (settle - squash)).clamp(0.0, 1.0));
      scaleX = _lerp(1.03, 1.0, u);
      scaleY = _lerp(0.96, 1.0, u);
    }

    const ringDur = 0.30;
    if (t < impact) {
      ringScale = 0.70;
      puffScale = 0.60;
    } else if (t < impact + ringDur) {
      final u = ((t - impact) / ringDur).clamp(0.0, 1.0);
      final e = _easeOut(u);
      ringScale = _lerp(0.75, 1.35, e);
      ringOpacity = (1 - u) * 0.90;
      puffScale = _lerp(0.70, 1.25, e);
      puffOpacity = 1 - u;
    }

    if (t >= fade.fadeStart) {
      final span = math.max(0.04, fade.fadeEnd - fade.fadeStart);
      final u = ((t - fade.fadeStart) / span).clamp(0.0, 1.0);
      opacity *= 1 - u;
      final shrink = _lerp(1.0, 0.98, u);
      scaleX *= shrink;
      scaleY *= shrink;
    }
    if (t >= fade.fadeEnd) opacity = 0;

    return StampSlamPose(
      scaleX: scaleX,
      scaleY: scaleY,
      rotationDeg: rotation,
      opacity: opacity.clamp(0.0, 1.0),
      ringScale: ringScale,
      ringOpacity: ringOpacity.clamp(0.0, 1.0),
      puffScale: puffScale,
      puffOpacity: puffOpacity.clamp(0.0, 1.0),
    );
  }

  /// Goyang frame 3 langkah (~3 frame @30fps) tepat setelah impact.
  static ({double x, double y}) shakePx(double t, double frameWidth) {
    final amp = (frameWidth * 12 / 1080).clamp(4.0, 22.0);
    final local = t;
    final hit = impact;
    double mx = 0;
    double my = 0;
    if (local >= hit && local < hit + 0.033) {
      mx = -1;
      my = 0.75;
    } else if (local >= hit + 0.033 && local < hit + 0.066) {
      mx = 1;
      my = -0.5;
    } else if (local >= hit + 0.066 && local < hit + 0.100) {
      mx = -0.5;
      my = 0.45;
    }
    return (x: amp * mx, y: amp * my);
  }
}

class StampSlamPose {
  final double scaleX;
  final double scaleY;
  final double rotationDeg;
  final double opacity;
  final double ringScale;
  final double ringOpacity;
  final double puffScale;
  final double puffOpacity;

  const StampSlamPose({
    required this.scaleX,
    required this.scaleY,
    required this.rotationDeg,
    required this.opacity,
    required this.ringScale,
    required this.ringOpacity,
    required this.puffScale,
    required this.puffOpacity,
  });
}

/// Jitter tepi ring tinta (seed tetap, bukan noise SVG).
double stampRingWobble(double angle) =>
    1 +
    0.035 * math.sin(angle * 5 + 1.7) +
    0.020 * math.sin(angle * 11);

class StampSlamPlacement {
  final int width;
  final int height;
  final int x;
  final int y;
  final int frames;
  final double relStart;
  final double visibleSec;
  final double animSec;
  final double fadeStart;
  final double fadeDur;

  const StampSlamPlacement({
    required this.width,
    required this.height,
    required this.x,
    required this.y,
    required this.frames,
    required this.relStart,
    required this.visibleSec,
    required this.animSec,
    required this.fadeStart,
    required this.fadeDur,
  });
}

/// Filter graph: sprite slam (raw RGBA) di-hold dengan `tpad`, fade, lalu
/// goyang seluruh frame lewat pad+crop.
String stampSlamOverlayChain({
  required String baseLabel,
  required String stampLabel,
  required StampSlamPlacement placement,
}) {
  final start = placement.relStart;
  final visible = placement.visibleSec;
  final end = start + visible;
  final hold = math.max(0.0, visible - placement.animSec);
  final fadeAt = start + placement.fadeStart;
  final fadeDur = math.max(0.04, placement.fadeDur);
  final bakeFadeInFrames = placement.fadeStart < placement.animSec - 0.02;
  final prep = <String>[
    'format=rgba',
    if (start >= 0.001) 'setpts=PTS+${start.toStringAsFixed(3)}/TB',
    if (hold >= 0.02)
      'tpad=stop_mode=clone:stop_duration=${hold.toStringAsFixed(3)}',
    if (!bakeFadeInFrames && placement.fadeStart + 0.02 < visible)
      'fade=t=out:st=${fadeAt.toStringAsFixed(3)}:d=${fadeDur.toStringAsFixed(3)}:alpha=1',
  ];
  final enable = _q(
    'between(t,${start.toStringAsFixed(3)},${end.toStringAsFixed(3)})',
  );
  return '$stampLabel${prep.join(',')}[stamp_src];'
      '$baseLabel[stamp_src]overlay=${placement.x}:${placement.y}'
      ':format=auto:eof_action=pass:enable=$enable[stamp_v]';
}

String stampSlamShakeChain({
  required String inputLabel,
  required int width,
  required int height,
  required double relStart,
}) {
  final amp = (width * 12 / 1080).clamp(4.0, 22.0);
  final pad = (amp + 8).ceil();
  final t0 = relStart + StampSlam.impact;
  final t1 = t0 + 0.033;
  final t2 = t0 + 0.066;
  final t3 = t0 + 0.100;
  final mx = _shakeStep(t0, t1, t2, t3, -1, 1, -0.5);
  final my = _shakeStep(t0, t1, t2, t3, 0.75, -0.5, 0.45);
  final x = _q('$pad+${amp.toStringAsFixed(2)}*($mx)');
  final y = _q('$pad+${amp.toStringAsFixed(2)}*($my)');
  final paddedW = width + pad * 2;
  final paddedH = height + pad * 2;
  return '$inputLabel'
      'pad=$paddedW:$paddedH:$pad:$pad:black,'
      'crop=$width:$height:x=$x:y=$y[stamp_shake]';
}

/// Thud: sine turun 140→42 Hz + klik noise pendek. 24 kHz mono s16.
Int16List stampSlamThudPcm({int rate = 24000}) {
  const dur = 0.35;
  final n = (rate * dur).round();
  final out = Int16List(n);
  var phase = 0.0;
  var rng = 0x1234567;
  for (var i = 0; i < n; i++) {
    final t = i / rate;
    final freq = t < 0.20 ? 140 * math.pow(42 / 140, t / 0.20) : 42.0;
    phase += 2 * math.pi * freq / rate;
    final attack = t < 0.006 ? t / 0.006 : 1.0;
    final env = attack * math.exp(-t / 0.055);
    final sine = math.sin(phase) * 0.90 * env;
    rng = (1103515245 * rng + 12345) & 0x7fffffff;
    final noise = rng / 0x3fffffff - 1.0;
    final nEnv = t < 0.07 ? math.pow(1 - t / 0.07, 3).toDouble() : 0.0;
    final sample = (sine + noise * 0.45 * nEnv).clamp(-1.0, 1.0);
    out[i] = (sample * 32767).round().clamp(-32768, 32767);
  }
  return out;
}

String _shakeStep(
  double t0,
  double t1,
  double t2,
  double t3,
  double a,
  double b,
  double c,
) {
  String n(double v) => v.toStringAsFixed(3);
  String k(double v) => v.toStringAsFixed(2);
  return 'if(lt(t,${n(t0)}),0,if(lt(t,${n(t1)}),${k(a)},if(lt(t,${n(t2)}),${k(b)},if(lt(t,${n(t3)}),${k(c)},0))))';
}

String _q(String expr) => "'${expr.replaceAll(',', r'\,')}'";

double _lerp(double a, double b, double u) => a + (b - a) * u;

double _easeIn(double u) {
  final x = u.clamp(0.0, 1.0);
  return x * x * x;
}

double _easeOut(double u) {
  final x = 1 - u.clamp(0.0, 1.0);
  return 1 - x * x * x;
}
