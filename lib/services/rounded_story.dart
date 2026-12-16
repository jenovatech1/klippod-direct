import 'dart:math' as math;

import 'apple_mix_ass.dart';
import 'apple_mix_design.dart';
import 'subtitle_template_tuning.dart';

/// Port 1:1 dari desktop `src/lib/rounded-story.ts` (Rounded Story caption).
const kRoundedStoryDefaultOffset = .81;

class RoundedStoryBeat {
  final double start;
  final double end;
  final List<AppleMixWord> words;
  final String side; // left|right|bottom
  final double zoom;
  final double previousZoom;
  const RoundedStoryBeat({
    required this.start,
    required this.end,
    required this.words,
    required this.side,
    required this.zoom,
    required this.previousZoom,
  });
}

List<RoundedStoryBeat> roundedStoryPlan(
  List<AppleMixSegIn> segments,
  double duration,
) {
  final base = buildAppleMixBeats(segments, duration);
  const zooms = [1.02, 1.22, 1.04, 1.16];
  const sides = ['right', 'left', 'bottom', 'right'];
  return [
    for (var i = 0; i < base.length; i++)
      RoundedStoryBeat(
        start: base[i].start,
        end: base[i].end,
        words: base[i].words,
        side: sides[i % 4],
        zoom: zooms[i % 4],
        previousZoom: i > 0 ? zooms[(i - 1) % 4] : 1.0,
      ),
  ];
}

double _smooth(double p) {
  p = clamp01(p);
  return p * p * (3 - 2 * p);
}

double roundedStoryZoom(List<RoundedStoryBeat> beats, double time) {
  var z = 1.0;
  for (final beat in beats) {
    if (time < beat.start) break;
    z =
        beat.previousZoom +
        (beat.zoom - beat.previousZoom) * _smooth((time - beat.start) / .32);
  }
  return z;
}

/// JS-style number → string (1.0 → "1").
String _js(double v) => v == v.truncateToDouble() && v.abs() < 1e15
    ? v.toInt().toString()
    : v.toString();

/// Runs on the square video before its rounded mask; the outer frame never zooms.
String roundedStoryCameraFilter(List<RoundedStoryBeat> beats, int width) {
  if (beats.isEmpty) return '';
  var expr = '1';
  for (final b in beats) {
    final p = 'min(1,max(0,(on/30-${b.start.toStringAsFixed(3)})/.32))';
    final ease = '($p)*($p)*(3-2*($p))';
    expr =
        'if(gte(on/30,${b.start.toStringAsFixed(3)}),${_js(b.previousZoom)}+${(b.zoom - b.previousZoom).toStringAsFixed(3)}*($ease),$expr)';
  }
  return "fps=30,scale=${width * 2}:${width * 2}:flags=lanczos,zoompan=z='$expr':x='iw/2-iw/zoom/2':y='ih*.42-ih*.42/zoom':d=1:s=${width}x$width:fps=30";
}

class RoundedStoryLine {
  final double x;
  final double y;
  final double fs;
  final double width;
  final double height;
  final FaceMetrics face;
  final List<AppleMixWord> words;
  final bool main;
  final double spacing;
  const RoundedStoryLine({
    required this.x,
    required this.y,
    required this.fs,
    required this.width,
    required this.height,
    required this.face,
    required this.words,
    required this.main,
    required this.spacing,
  });
}

double _widthOf(String text, FaceMetrics face, double fs, double spacing) {
  var sum = 0.0;
  for (final rune in text.runes) {
    sum += (face.adv[String.fromCharCode(rune)] ?? .55) * fs + spacing;
  }
  return sum;
}

class _Row {
  final List<AppleMixWord> words;
  final bool main;
  final FaceMetrics face;
  final double fs;
  _Row(this.words, this.main, this.face, this.fs);
}

List<RoundedStoryLine> roundedStoryLines(
  RoundedStoryBeat beat,
  double width,
  double height, {
  double fontScale = 1,
  double? verticalOffset,
  double verticalShift = 0,
}) {
  final card = width * .9;
  final top = (height - card) / 2;
  final left = width * .05;
  final bottom = beat.side == 'bottom';
  final maxW = card * (bottom ? .7 : .38);
  final n = beat.words.length;
  final cut = n <= 1
      ? 0
      : n > 5
      ? n - 2
      : n - 1;
  final context = beat.words.sublist(0, cut);
  final main = beat.words.sublist(cut);
  final face = appleMixFace('Schibsted Grotesk', 600);
  final hero = bottom
      ? appleMixFace('Schibsted Grotesk', 800)
      : appleMixFace(
          'Fraunces',
          beat.side == 'left' ? 500 : 700,
          beat.side == 'left',
        );
  final rows = <_Row>[];
  if (context.isNotEmpty) {
    var group = <AppleMixWord>[];
    for (final w in context) {
      if (group.isNotEmpty &&
          _widthOf(
                [...group, w].map((e) => e.text).join(' '),
                face,
                card * .036,
                0,
              ) >
              maxW) {
        rows.add(_Row(group, false, face, card * .036));
        group = <AppleMixWord>[];
      }
      group.add(w);
    }
    if (group.isNotEmpty) rows.add(_Row(group, false, face, card * .036));
  }
  rows.add(_Row(main, true, hero, card * (bottom ? .077 : .071)));
  final partial = rows.map((r) {
    final text = r.words.map((w) => w.text).join(' ');
    final wanted = _widthOf(text, r.face, r.fs, 0);
    final fs = r.fs * math.min(1.0, maxW / math.max(1.0, wanted));
    return (
      row: r,
      fs: fs,
      width: _widthOf(text, r.face, fs, 0),
      height: fs * 1.3,
    );
  }).toList();
  final totalH = partial.fold<double>(0, (sum, l) => sum + l.height);
  var y = top + card * (bottom ? .76 : .42) - totalH / 2;
  final x = left + card * (bottom ? .5 : (beat.side == 'left' ? .23 : .77));
  final out = <RoundedStoryLine>[];
  for (final l in partial) {
    out.add(
      RoundedStoryLine(
        x: x,
        y: y + l.height / 2,
        fs: l.fs,
        width: l.width,
        height: l.height,
        face: l.row.face,
        words: l.row.words,
        main: l.row.main,
        spacing: 0,
      ),
    );
    y += l.height;
  }
  if (fontScale == 1 && verticalOffset == null && verticalShift == 0) {
    return out;
  }
  final blockTop = out.map((l) => l.y - l.height / 2).reduce(math.min);
  final blockBottom = out.map((l) => l.y + l.height / 2).reduce(math.max);
  final transform = SubtitleTemplateTransform.fit(
    left: out.map((l) => l.x - l.width / 2).reduce(math.min),
    right: out.map((l) => l.x + l.width / 2).reduce(math.max),
    top: out.map((l) => l.y - l.height / 2).reduce(math.min),
    bottom: out.map((l) => l.y + l.height / 2).reduce(math.max),
    width: width,
    height: height,
    fontScale: fontScale,
    verticalOffset:
        verticalOffset ??
        (verticalShift == 0
            ? null
            : (blockTop + blockBottom) / 2 / height + verticalShift),
  );
  return [
    for (final l in out)
      RoundedStoryLine(
        x: transform.x(l.x),
        y: transform.y(l.y),
        fs: l.fs * transform.scale,
        width: l.width * transform.scale,
        height: l.height * transform.scale,
        face: l.face,
        words: l.words,
        main: l.main,
        spacing: l.spacing * transform.scale,
      ),
  ];
}

class RoundedStoryLetter {
  final String char;
  final double x;
  final FaceMetrics face;
  final double opacity;
  final double rise;
  final double angle;
  const RoundedStoryLetter({
    required this.char,
    required this.x,
    required this.face,
    required this.opacity,
    required this.rise,
    required this.angle,
  });
}

List<RoundedStoryLetter> roundedStoryLetters(
  RoundedStoryLine line,
  double time,
) {
  var offset = -line.width / 2;
  final out = <RoundedStoryLetter>[];
  for (var wi = 0; wi < line.words.length; wi++) {
    final word = line.words[wi];
    if (wi > 0) offset += _widthOf(' ', line.face, line.fs, 0);
    final chars = word.text.runes.map(String.fromCharCode).toList();
    for (var ci = 0; ci < chars.length; ci++) {
      final char = chars[ci];
      final w = _widthOf(char, line.face, line.fs, 0);
      final x = offset + w / 2;
      offset += w;
      final age =
          time -
          word.start -
          ci * math.min(.028, .18 / math.max(1, chars.length));
      final p = _smooth(age / (line.main ? .22 : .12));
      out.add(
        RoundedStoryLetter(
          char: char,
          x: x,
          face: !line.main && wi == 0
              ? appleMixFace('Schibsted Grotesk', 500, true)
              : line.face,
          opacity: age < 0 ? 0 : p,
          rise: line.main ? line.fs * .3 * (1 - p) : 0,
          angle: line.main ? -7 * (1 - p) : 0,
        ),
      );
    }
  }
  return out;
}

String _assTime(double time) {
  final t = math.max(0, (time * 100 - 1e-6).ceil());
  String pad2(int n) => n.toString().padLeft(2, '0');
  return '${t ~/ 360000}:${pad2((t ~/ 6000) % 60)}:${pad2((t ~/ 100) % 60)}.${pad2(t % 100)}';
}

String _escape(String s) => s.replaceAll(RegExp(r'[{}\\]'), '');

String _alphaHex(double v) =>
    (255 * (1 - clamp01(v))).round().toRadixString(16).padLeft(2, '0');

String buildRoundedStoryAss(
  List<AppleMixSegIn> segments,
  double duration,
  int width,
  int height, {
  double fontScale = 1,
  double? verticalOffset,
  double verticalShift = 0,
}) {
  final w = width.toDouble();
  final h = height.toDouble();
  final beats = roundedStoryPlan(segments, duration);
  final out = <String>[
    '[Script Info]',
    'ScriptType: v4.00+',
    'PlayResX: $width',
    'PlayResY: $height',
    'ScaledBorderAndShadow: yes',
    'WrapStyle: 2',
    '[V4+ Styles]',
    'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    'Style: Rounded,KlipAppleSchibstedGrotesk600,40,&H00FFFFFF,&H00FFFFFF,&H99000000,&H99000000,0,0,0,0,100,100,0,0,1,0,1,5,0,0,0,0',
    '[Events]',
    'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
  ];
  for (final beat in beats) {
    for (final line in roundedStoryLines(
      beat,
      w,
      h,
      fontScale: fontScale,
      verticalOffset: verticalOffset,
      verticalShift: verticalShift,
    )) {
      for (
        var t = math.max(beat.start, line.words.first.start);
        t < beat.end - .01;
        t += 1 / 30
      ) {
        final end = math.min(beat.end, t + 1 / 30);
        final fade = clamp01((beat.end - t) / .16);
        for (final letter in roundedStoryLetters(line, t)) {
          if (letter.opacity == 0) continue;
          final y = line.y + line.face.baselineOffset * line.fs + letter.rise;
          out.add(
            'Dialogue: 0,${_assTime(t)},${_assTime(end)},Rounded,,0,0,0,,{\\an5\\pos(${(line.x + letter.x).toStringAsFixed(2)},${y.toStringAsFixed(2)})\\fn${letter.face.face}\\fs${(line.fs * letter.face.factor).toStringAsFixed(2)}\\b0\\i0\\alpha&H${_alphaHex(letter.opacity * fade)}&\\frz${letter.angle.toStringAsFixed(2)}\\blur${((1 - letter.opacity) * w * .004).toStringAsFixed(2)}}${_escape(letter.char)}',
          );
        }
        if (line.main && t > line.words.last.start + .25) {
          final grow = _smooth((t - line.words.last.start - .25) / .3);
          final lw = line.width * .72 * grow;
          out.add(
            'Dialogue: 0,${_assTime(t)},${_assTime(end)},Rounded,,0,0,0,,{\\an7\\pos(${(line.x - line.width * .36).toStringAsFixed(2)},${(line.y + line.fs * .47).toStringAsFixed(2)})\\p1\\bord0\\shad0\\1c&HFFFFFF&\\alpha&H${_alphaHex(fade * .6)}&}m 0 0 l ${lw.toStringAsFixed(2)} 0 ${lw.toStringAsFixed(2)} ${(w * .0015).toStringAsFixed(2)} 0 ${(w * .0015).toStringAsFixed(2)}',
          );
        }
      }
    }
  }
  return out.join('\n');
}
