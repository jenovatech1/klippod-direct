import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// Port 1:1 dari desktop `src/lib/apple-mix-design.ts`.

const String kAppleMixFontsAssetDir = 'assets/fonts/apple-mix';
const String kAppleMixFontsJsonAsset =
    'assets/fonts/apple-mix/apple-mix-fonts.json';

class FaceMetrics {
  final String face;
  final double baselineOffset;
  final double factor;
  final double asc;
  final double desc;
  final Map<String, double> adv;

  const FaceMetrics({
    required this.face,
    required this.baselineOffset,
    required this.factor,
    required this.asc,
    required this.desc,
    required this.adv,
  });

  factory FaceMetrics.fromJson(Map<String, dynamic> json) {
    final advRaw = (json['adv'] as Map?) ?? const {};
    return FaceMetrics(
      face: json['face'] as String,
      baselineOffset: (json['baselineOffset'] as num).toDouble(),
      factor: (json['factor'] as num).toDouble(),
      asc: (json['asc'] as num).toDouble(),
      desc: (json['desc'] as num).toDouble(),
      adv: {
        for (final e in advRaw.entries)
          e.key as String: (e.value as num).toDouble(),
      },
    );
  }
}

typedef Bezier = (double, double, double, double);

class RowDesign {
  final String font;
  final int weight;
  final double size;
  final double spacing;
  final double leading;
  final String color;
  final double opacity;
  final bool italic;
  final double duration;
  final double delay;
  final String motion; // rise|fade|settle|cinema|outline|float
  final Bezier ease;
  final double indent;

  const RowDesign({
    required this.font,
    required this.weight,
    required this.size,
    required this.spacing,
    required this.leading,
    required this.color,
    required this.opacity,
    required this.italic,
    required this.duration,
    required this.delay,
    required this.motion,
    required this.ease,
    required this.indent,
  });

  RowDesign copyWith({double? leading}) => RowDesign(
    font: font,
    weight: weight,
    size: size,
    spacing: spacing,
    leading: leading ?? this.leading,
    color: color,
    opacity: opacity,
    italic: italic,
    duration: duration,
    delay: delay,
    motion: motion,
    ease: ease,
    indent: indent,
  );
}

const Bezier _rise = (.22, .8, .22, 1);

RowDesign _row(
  double size, {
  String font = 'Outfit',
  int weight = 800,
  double spacing = -.04,
  double leading = 1.08,
  String color = '#ffffff',
  double opacity = 1,
  bool italic = false,
  double duration = 1.2,
  double delay = 0,
  String motion = 'rise',
  Bezier ease = _rise,
  double indent = 0,
}) => RowDesign(
  font: font,
  weight: weight,
  size: size,
  spacing: spacing,
  leading: leading,
  color: color,
  opacity: opacity,
  italic: italic,
  duration: duration,
  delay: delay,
  motion: motion,
  ease: ease,
  indent: indent,
);

// Values transcribed from desktop preview v2.1.
final Map<String, List<RowDesign>> kAppleMixDesigns = {
  'soft-keynote': [
    _row(
      7.2,
      font: 'Schibsted Grotesk',
      weight: 600,
      leading: 1.1,
      opacity: .9,
      duration: 1.15,
    ),
    _row(
      8.4,
      font: 'Schibsted Grotesk',
      weight: 900,
      leading: 1.1,
      duration: 1.25,
      delay: .2,
    ),
  ],
  'marker-focus': [
    _row(6.8, weight: 700, spacing: -.035, leading: 1.15, duration: 1.1),
    _row(8, spacing: -.035, leading: 1.15, duration: 1.15, delay: .18),
  ],
  'whisper-punch': [
    _row(
      4,
      weight: 500,
      spacing: .01,
      leading: 1.2,
      opacity: .74,
      motion: 'fade',
      ease: (.25, .1, .25, 1),
    ),
    _row(
      11,
      font: 'Schibsted Grotesk',
      weight: 900,
      spacing: -.045,
      leading: .95,
      duration: 1.35,
      delay: .25,
      motion: 'settle',
      ease: (.16, .84, .22, 1),
    ),
  ],
  'dual-color': [
    _row(7.4),
    _row(8.6, color: '#5ac8fa', duration: 1.25, delay: .28),
  ],
  'editorial-serif': [
    _row(
      7.6,
      font: 'Fraunces',
      weight: 500,
      spacing: -.02,
      italic: true,
      color: '#f4f1ea',
      duration: 1.4,
      motion: 'cinema',
      ease: (.2, .75, .2, 1),
    ),
    _row(
      8.8,
      font: 'Fraunces',
      weight: 700,
      spacing: -.02,
      duration: 1.55,
      delay: .22,
      motion: 'cinema',
      ease: (.2, .75, .2, 1),
    ),
  ],
  'soft-stack': [
    _row(
      4,
      weight: 500,
      spacing: 0,
      leading: 1.2,
      opacity: .78,
      duration: 1.1,
      ease: (.25, .1, .25, 1),
    ),
    _row(
      6.6,
      font: 'Schibsted Grotesk',
      spacing: -.035,
      leading: 1.2,
      color: '#5ac8fa',
      duration: 1.2,
      delay: .35,
      ease: (.25, .1, .25, 1),
    ),
    _row(
      9,
      font: 'Archivo Black',
      weight: 400,
      spacing: -.02,
      leading: .95,
      color: '#ffd60a',
      duration: 1.3,
      delay: .7,
      ease: (.2, .85, .2, 1),
    ),
  ],
  'outline-fill': [
    _row(
      7.8,
      font: 'Schibsted Grotesk',
      weight: 900,
      leading: .98,
      duration: 1.6,
      motion: 'outline',
      ease: (.22, .75, .22, 1),
    ),
    _row(
      9.2,
      font: 'Schibsted Grotesk',
      weight: 900,
      leading: .98,
      duration: 1.8,
      delay: .2,
      motion: 'outline',
      ease: (.22, .75, .22, 1),
    ),
  ],
  'float-drift': [
    _row(
      6.6,
      weight: 700,
      spacing: -.03,
      leading: 1.12,
      duration: 1.45,
      motion: 'float',
      ease: (.2, .7, .2, 1),
    ),
    _row(
      8.2,
      spacing: -.03,
      leading: 1.12,
      color: '#ff7ab8',
      duration: 1.6,
      delay: .22,
      motion: 'float',
      ease: (.2, .7, .2, 1),
    ),
  ],
  'stagger-mix': [
    _row(
      5.6,
      font: 'Schibsted Grotesk',
      weight: 500,
      spacing: -.045,
      leading: 1.02,
    ),
    _row(
      7,
      font: 'Schibsted Grotesk',
      spacing: -.045,
      leading: 1.02,
      duration: 1.3,
      delay: .28,
      indent: .55,
    ),
    _row(
      6.6,
      font: 'Schibsted Grotesk',
      spacing: -.045,
      leading: 1.02,
      duration: 1.35,
      delay: .55,
      indent: 1.35,
    ),
  ],
  'stagger-2l': [
    _row(
      5.8,
      font: 'Schibsted Grotesk',
      weight: 500,
      spacing: -.045,
      leading: 1.05,
      duration: 1.25,
    ),
    _row(
      6.8,
      font: 'Schibsted Grotesk',
      spacing: -.045,
      leading: 1.05,
      duration: 1.35,
      delay: .3,
      indent: .7,
    ),
  ],
};

/// Metrics font — dimuat dari asset JSON (sama dengan desktop `apple-mix-fonts.json`).
class AppleMixFonts {
  AppleMixFonts._();

  static Map<String, FaceMetrics>? _faces;

  static bool get isLoaded => _faces != null;

  static Future<void> ensureLoaded() async {
    if (_faces != null) return;
    loadFromJson(await rootBundle.loadString(kAppleMixFontsJsonAsset));
  }

  static void loadFromJson(String json) {
    final raw = jsonDecode(json) as Map<String, dynamic>;
    _faces = {
      for (final e in raw.entries)
        e.key: FaceMetrics.fromJson(Map<String, dynamic>.from(e.value as Map)),
    };
  }

  static Map<String, FaceMetrics> get faces {
    final f = _faces;
    if (f == null) {
      throw StateError('AppleMixFonts belum dimuat (panggil ensureLoaded).');
    }
    return f;
  }

  /// Nama file .ttf unik (= `APPLE_MIX_FONT_FILES` desktop).
  static List<String> get fontFiles {
    final names = <String>[];
    for (final face in faces.values) {
      final n = '${face.face}.ttf';
      if (!names.contains(n)) names.add(n);
    }
    return names;
  }
}

FaceMetrics appleMixFace(String family, int weight, [bool italic = false]) {
  final faces = AppleMixFonts.faces;
  return faces[family.replaceAll(' ', '') +
          weight.toString() +
          (italic ? 'Italic' : '')] ??
      faces['Outfit800']!;
}

FaceMetrics appleMixWordFace(
  String style,
  int rowIndex,
  int wordIndex,
  RowDesign design,
) {
  if (style == 'stagger-mix') {
    const patterns = [
      [(500, false), (800, false)],
      [(800, false), (500, true)],
      [(500, false), (800, true)],
    ];
    final pt = patterns[rowIndex % 3][wordIndex < 1 ? wordIndex : 1];
    return appleMixFace(design.font, pt.$1, pt.$2);
  }
  if (style == 'stagger-2l') {
    const patterns = [
      [(500, false), (800, false), (800, false)],
      [(500, true), (500, false), (800, true)],
    ];
    final pt = patterns[rowIndex % 2][wordIndex < 2 ? wordIndex : 2];
    return appleMixFace(design.font, pt.$1, pt.$2);
  }
  return appleMixFace(design.font, design.weight, design.italic);
}

double clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

double appleMixEase(double t, Bezier ease) {
  t = clamp01(t);
  final x1 = ease.$1, y1 = ease.$2, x2 = ease.$3, y2 = ease.$4;
  double bez(double s, double a, double b) =>
      3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s;
  var lo = 0.0, hi = 1.0;
  for (var i = 0; i < 18; i++) {
    final mid = (lo + hi) / 2;
    if (bez(mid, x1, x2) < t) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return bez((lo + hi) / 2, y1, y2);
}

class AppleMixMotion {
  final double scale;
  final double rise;
  final double opacity;
  final double blur;
  final double fill;
  final double stroke;

  const AppleMixMotion({
    required this.scale,
    required this.rise,
    required this.opacity,
    required this.blur,
    required this.fill,
    required this.stroke,
  });
}

AppleMixMotion appleMixMotion(
  RowDesign design,
  double age,
  double duration,
  double fs,
  double unit,
) {
  final t = clamp01(age / duration);
  final p = appleMixEase(t, design.ease);
  final fade = design.motion == 'settle'
      ? appleMixEase(t / .6, design.ease)
      : design.motion == 'outline'
      ? appleMixEase(t / .35, design.ease)
      : p;
  const initialMap = {
    'rise': .98,
    'fade': 1.0,
    'settle': 1.12,
    'cinema': 1.05,
    'outline': 1.05,
    'float': .96,
  };
  const riseEmMap = {
    'rise': .45,
    'fade': .35,
    'settle': 0.0,
    'cinema': .15,
    'outline': 0.0,
    'float': 1.1,
  };
  const blurPxMap = {
    'rise': 5.0,
    'fade': 0.0,
    'settle': 10.0,
    'cinema': 12.0,
    'outline': 0.0,
    'float': 8.0,
  };
  final initial = initialMap[design.motion]!;
  final riseEm = riseEmMap[design.motion]!;
  final blurPx = blurPxMap[design.motion]!;
  final scaleProgress = design.motion == 'outline' ? fade : p;
  final fill = design.motion == 'outline'
      ? appleMixEase((t - .35) / .65, design.ease)
      : 1.0;
  return AppleMixMotion(
    scale: initial + (1 - initial) * scaleProgress,
    rise: fs * riseEm * (1 - p),
    opacity: age < 0 ? 0 : fade * design.opacity,
    blur: blurPx * unit * (1 - (design.motion == 'settle' ? fade : p)),
    fill: fill,
    stroke: design.motion == 'outline' ? 1.6 * unit * (1 - fill) : 0,
  );
}
