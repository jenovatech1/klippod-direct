import 'dart:math' as math;
import '../models/clip_models.dart';
import 'apple_mix_ass.dart';
import 'apple_mix_design.dart';

typedef _Word = AppleMixWord;
const _regular = 'SchibstedGrotesk500',
    _bold = 'SchibstedGrotesk800',
    _heavy = 'SchibstedGrotesk900';
const _white = 'FFFFFF', _yellow = '24F1FF';

String _clean(String text) => text
    .replaceAll(RegExp(r'[{}\\]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
String _line(List<_Word> words) =>
    words.map((w) => w.text).join(' ').replaceFirst(RegExp(r'[.,!?;:…]+$'), '');
double _width(String text, String face) {
  final f = AppleMixFonts.faces[face]!;
  return text.runes.fold<double>(
        0,
        (w, r) => w + (f.adv[String.fromCharCode(r)] ?? .6),
      ) /
      f.factor;
}

int _fit(String text, String face, int size, int max) => math
    .min(size, (max / math.max(.01, _width(text, face))).floor())
    .clamp(1, size);
String _time(double t) {
  final n = (t * 100).round();
  String two(int i) => i.toString().padLeft(2, '0');
  return '${n ~/ 360000}:${two(n ~/ 6000 % 60)}:${two(n ~/ 100 % 60)}.${two(n % 100)}';
}

List<_Word> _speech(List<AppleMixSegIn> segments, double duration) {
  final result = <_Word>[];
  for (final seg in segments) {
    final a = seg.start ?? 0, b = seg.end ?? duration;
    final tokens = _clean(seg.text ?? '').split(' ');
    final timing = seg.words;
    for (int i = 0; i < tokens.length; i++) {
      final w = timing != null && timing.length == tokens.length
          ? timing[i]
          : null;
      final start = w?.start ?? a + (b - a) * i / tokens.length;
      final end = w?.end ?? a + (b - a) * (i + 1) / tokens.length;
      if (end <= 0 || start >= duration || tokens[i].isEmpty) continue;
      result.add(_Word(tokens[i], math.max(0, start), math.min(duration, end)));
    }
  }
  return result;
}

/// ASS and the FFmpeg camera share exactly the same speech boundaries.
class VideoPresetPlan {
  final ClipLayoutTemplate preset;
  final double duration;
  final List<AppleMixWord> words;
  double? side, back;
  VideoPresetPlan(this.preset, List<AppleMixSegIn> segments, this.duration)
    : words = _speech(segments, duration) {
    if (words.isEmpty) {
      throw const FormatException(
        'Preset membutuhkan subtitle. Pilih rentang berisi ucapan.',
      );
    }
    if (preset != ClipLayoutTemplate.raymondCut ||
        duration < 3.4 ||
        words.first.start > .65) {
      return;
    }
    double? closest(double target, double min, double max) {
      double? best;
      for (final w in words) {
        if (w.start >= min &&
            w.start <= max &&
            (best == null ||
                (w.start - target).abs() < (best - target).abs())) {
          best = w.start;
        }
      }
      return best;
    }

    final s = closest(1.51, 1.18, 1.86);
    final b = closest(3.08, 2.76, math.min(duration - .24, 3.55)) ?? 3.08;
    if (s == null ||
        b - s < 1.1 ||
        words.where((w) => w.start < s).length < 2) {
      return;
    }
    side = s;
    back = b;
  }
  bool get midnight => preset == ClipLayoutTemplate.midnightStory;
  String append(List<String> parts, String current, int w, int h) {
    final gh = (h * .28).round() * 2;
    if (midnight) {
      parts.add(
        '${current}eq=contrast=1.12:brightness=-0.055:saturation=0.78,colorbalance=rm=0.035:bm=-0.035,vignette=PI/5[vp_cut]',
      );
    } else {
      String ease(double start, double span) =>
          '(1-cos(PI*clip((t-$start)/$span,0,1)))/2';
      final shift = side == null
          ? '0'
          : '(lt(t,$back)*${ease(side! - .22, .58)})';
      String pulse(double s, double e) =>
          '(${ease(s, .28)}-${ease(e - .24, .24)})';
      final zoom =
          '1+0.54*$shift+0.21*${pulse(4.1, 5.85)}+0.17*${pulse(14.85, 16.92)}+0.23*${pulse(25.62, 28.45)}';
      parts.addAll([
        '${current}eq=contrast=1.06:saturation=0.93:brightness=0.018,colorbalance=rm=0.035:bm=-0.025,split[vp_back][vp_detail]',
        "[vp_detail]scale=w='2*round($w*($zoom)/2)':h=-2:eval=frame:flags=bicubic,setsar=1[vp_zoom]",
        "[vp_back][vp_zoom]overlay=x='(W-w)*(.5+.465*$shift)':y='(H-h)*(.27-.15*$shift)'[vp_cut]",
      ]);
    }
    parts.addAll([
      "color=c=black:s=${w}x$gh:r=30:d=0.1,format=rgba,geq=r='0':g='0':b='0':a='232*pow(Y/H,1.15)'[vp_shade]",
      '[vp_cut][vp_shade]overlay=0:${h - gh},format=yuv420p[vp_out]',
    ]);
    return '[vp_out]';
  }

  String ass(String? hook) {
    final out = StringBuffer('''[Script Info]
ScriptType: v4.00+
PlayResX: 1080
PlayResY: 1920
ScaledBorderAndShadow: yes
WrapStyle: 2
[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,KlipAppleOutfit500,75,&H00FFFFFF,&H00FFFFFF,&H7A000000,&H78000000,0,0,0,0,100,100,0,0,1,2,0,5,0,0,0,1
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
''');
    void event(int layer, double start, double end, String tags, String text) {
      if (text.isEmpty || end <= start) return;
      out.writeln(
        'Dialogue: $layer,${_time(start)},${_time(end)},Default,,0,0,0,,{$tags}$text',
      );
    }

    if (midnight) {
      final title = _clean(hook ?? '');
      final tokens = title.isEmpty
          ? words.take(6).map((w) => w.text).toList()
          : title.split(' ').take(8).toList();
      final lines = <String>[];
      for (final word in tokens) {
        if (lines.isEmpty || lines.last.length + word.length > 12) {
          lines.add(word);
        } else {
          lines.last += ' $word';
        }
      }
      final end = math.min(3.0, duration);
      final rows = lines.take(4).toList();
      final fs = rows
          .map((t) => _fit(t, 'Outfit800', 136, 528))
          .reduce(math.min);
      for (int i = 0; i < rows.length; i++) {
        final y = (806 + (i - (rows.length - 1) / 2) * fs * .84).round();
        event(
          3,
          .18 + i * .25,
          end,
          '\\pos(745,$y)\\fnKlipAppleOutfit800\\fs$fs\\blur1.2\\fad(140,120)\\fscx92\\fscy92\\t(0,220,\\fscx100\\fscy100)',
          rows[i],
        );
      }
      event(
        2,
        .16,
        end,
        r'\an5\pos(745,806)\p1\1a&HFF&\3c&H3A2BF0&\3a&H00&\bord7\blur2\frz6\fad(180,120)',
        'm 0 225 b 0 -70 624 -70 624 225 b 624 520 0 520 0 225',
      );
    }

    List<List<_Word>> rows(List<_Word> ws) {
      final n = math.min(3, ws.length);
      return [
        for (int i = 0; i < n; i++)
          ws.sublist(
            (i * ws.length / n).ceil(),
            ((i + 1) * ws.length / n).ceil(),
          ),
      ];
    }

    if (side != null) {
      final first = rows(words.where((w) => w.start < side!).toList());
      final next = rows(
        words.where((w) => w.start >= side! && w.start < back!).toList(),
      );
      for (int i = 0; i < first.length; i++) {
        final enter = i * .135, y = 1210 + i * 112;
        final face = i == 0 ? _regular : _bold;
        final text = _line(first[i]);
        final size = _fit(text, face, i == 0 ? 104 : 152, 840);
        final a = ((side! - .22 - enter) * 1000).round(), b = a + 580;
        event(
          8,
          enter,
          back!,
          '\\move(540,$y,205,${y + 134 + i * 51},$a,$b)\\fnKlipApple$face\\fs$size\\shad2\\blur5\\t(0,175,\\blur0.35)\\t($a,$b,\\blur15\\fscx150\\fscy150\\1a&H34&)',
          text,
        );
      }
      for (int i = 0; i < next.length; i++) {
        final lead = i == 0 && next.length > 1;
        final face = lead ? 'Fraunces500Italic' : _bold;
        final fs = _fit(_line(next[i]), face, lead ? 65 : 101, 423);
        final y = next.length == 1 ? 988 : 935 + i * 80;
        double x = 612;
        for (int j = 0; j < next[i].length; j++) {
          final w = next[i][j], text = _line([w]);
          final start = math.min(
            side! + .56 + i * .075,
            math.max(side! + .075 + i * .16 + j * .05, w.start - .13),
          );
          event(
            9,
            start,
            back!,
            '\\an4\\move(${x.round() + 14},${y + 9},${x.round()},$y,0,153)\\fnKlipApple$face\\fs$fs\\1c&H${lead ? _white : _yellow}&\\shad2\\blur4\\t(0,153,\\blur0.45)\\fad(135,45)',
            text,
          );
          x += _width('$text ', face) * fs;
        }
      }
      event(
        11,
        back! - .065,
        back! + .115,
        r'\an7\pos(0,0)\p1\bord0\1c&HDCEEFF&\1a&H45&\fad(60,118)',
        'm 0 0 l 1080 0 1080 1920 0 1920',
      );
    }

    final groups = <List<_Word>>[];
    var group = <_Word>[];
    for (final w in words.where((w) => w.start >= (back ?? 0))) {
      if (group.isNotEmpty &&
          (group.length >= (midnight ? 3 : 5) ||
              _line([...group, w]).length > (midnight ? 20 : 32) ||
              w.start - group.last.end > .45 ||
              RegExp(r'[.,!?;:]$').hasMatch(group.last.text))) {
        group = [];
      }
      if (group.isEmpty) groups.add(group);
      group.add(w);
    }
    var start = back ?? 0.0;
    final span = math.min(.12, (duration - start) / math.max(1, groups.length));
    for (int i = 0; i < groups.length; i++) {
      final g = groups[i];
      final end = i + 1 == groups.length
          ? duration
          : math.min(
              duration - span * (groups.length - i - 1),
              math.max(start + span, groups[i + 1].first.start),
            );
      if (midnight) {
        final text = _line(g);
        final fs = _fit(text, 'Outfit500', 75, 940);
        event(5, start, end, '\\pos(540,1325)\\fs$fs\\blur1.2', text);
      } else {
        final split = g.length <= 2 ? 0 : (g.length * .48).ceil();
        final parts = [
          if (split > 0) g.take(split).toList(),
          g.skip(split).toList(),
        ];
        for (int j = 0; j < parts.length; j++) {
          final hero = j == parts.length - 1;
          final face = hero
              ? _heavy
              : i.isOdd
              ? 'Fraunces500'
              : _regular;
          final texts = parts[j]
              .map((w) => hero ? _line([w]).toUpperCase() : _line([w]))
              .toList();
          final fs = _fit(texts.join(' '), face, hero ? 170 : 99, 900);
          final color = hero && i % 3 != 2 ? _yellow : _white;
          final y = hero ? 1220 : 1098;
          double x = 540 - _width(texts.join(' '), face) * fs / 2;
          for (int k = 0; k < texts.length; k++) {
            final first = j == 0 && k == 0;
            final at = first
                ? start
                : math.max(start, math.min(end - .37, parts[j][k].start - .12));
            final fade = first ? '' : r'\fad(108,0)';
            event(
              6,
              at,
              end,
              '\\an4\\pos(${x.round()},$y)\\fnKlipApple$face\\fs$fs\\1c&H$color&\\shad2\\blur4\\t(0,145,\\blur0.3)$fade',
              texts[k],
            );
            x += _width('${texts[k]} ', face) * fs;
          }
        }
      }
      start = end;
    }
    return out.toString();
  }
}
