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
String _plain(String text) =>
    _clean(text).replaceFirst(RegExp(r'[.,;:…]+$'), '');
String _join(List<_Word> items) => items.map((w) => w.text).join(' ');
final _filler = RegExp(
  r'^(dan|yang|lo|gue|gua|kita|itu|ya|di|ke|saya|dia|dari|untuk|dengan|mau|aja|kalau|mungkin|lagi|tau|ini|kalian|bisa|kan|dulu|pake|namanya|beli|masih|macam-macam|the|a|to|of|you|and|in|is|my|it|i|that|on|we|for|was|are|an)$',
  caseSensitive: false,
);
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

List<_Word> _speech(
  List<AppleMixSegIn> segments,
  double duration,
  bool raymond,
) {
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
      if (raymond && _plain(tokens[i]).isEmpty) continue;
      final at = raymond
          ? math.min(
              duration - .01,
              math.max((result.lastOrNull?.start ?? -.08) + .08, start),
            )
          : math.max(0.0, start);
      result.add(_Word(tokens[i], at, math.min(duration, end)));
    }
  }
  return result;
}

/// ASS and the FFmpeg camera share exactly the same speech boundaries.
class VideoPresetPlan {
  static final _capital = RegExp(r'^[A-Z]');
  final ClipLayoutTemplate preset;
  final double duration;
  final List<AppleMixWord> words;
  double? side, back;
  late final inserts = _inserts();
  double get backdropStart => duration >= 7 ? 4.1 : 0;
  double get backdropDuration => math.min(4.5, duration - backdropStart);
  String? get stockQuery {
    const topics = <String, String>{
      r'\b(?:investasi|saham|investing|stocks?|trading|index fund|portofolio|portfolio)\b':
          'stock market chart',
      r'\b(?:bitcoin|crypto|kripto)\b': 'bitcoin',
      r'\b(?:kopi|coffee|starling)\b': 'coffee street vendor',
      r'\b(?:bisnis|usaha|umkm|business|jualan)\b': 'small business',
      r'\b(?:uang|gaji|money|rupiah|penghasilan|tabungan|finance)\b':
          'counting money',
      r'\b(?:olahraga|sport|gym|fitness)\b': 'fitness training',
      r'\b(?:belajar|sekolah|kampus|pendidikan|study)\b': 'student studying',
      r'\b(?:teknologi|komputer|software|coding|artificial intelligence|ai)\b':
          'computer technology',
      r'\b(?:makan|kuliner|food|restoran)\b': 'cooking food',
      r'\b(?:kerja|karier|pekerjaan|office)\b': 'office work',
      r'\b(?:sehat|dokter|sakit|health)\b': 'healthcare',
      r'\b(?:mobil|otomotif|cars?)\b': 'car driving',
      r'\b(?:rumah|properti|real estate)\b': 'real estate',
      r'\b(?:liburan|wisata|travel)\b': 'travel',
      r'\b(?:waktu|time|jam)\b': 'clock time',
    };
    String? match(String text) {
      for (final topic in topics.entries) {
        if (RegExp(topic.key, caseSensitive: false).hasMatch(text))
          return topic.value;
      }
      return null;
    }

    final context = words.where(
      (w) =>
          w.start >= backdropStart - 2 &&
          w.start <= backdropStart + backdropDuration + 4,
    );
    return match(_join(context.toList())) ?? match(_join(words));
  }

  List<({double start, double end})> _inserts() {
    final result = <({double start, double end})>[];
    if (midnight) return result;
    for (double min = 15; min < duration; min += 32) {
      final pool = words
          .where((w) => w.start >= min && w.start < min + 4)
          .toList();
      if (pool.isEmpty) continue;
      final start =
          (pool
                      .where(
                        (w) => _capital.hasMatch(w.text) && w.start >= min + 1,
                      )
                      .firstOrNull ??
                  pool.first)
              .start;
      final limit = math.min(duration - 1.4, start + 5.6);
      final end =
          words
              .where(
                (w) =>
                    w.start >= start + 4.5 &&
                    w.start <= limit &&
                    _capital.hasMatch(w.text),
              )
              .firstOrNull
              ?.start ??
          limit;
      if (end - start >= 2.4 &&
          words.where((w) => w.start >= start && w.start < end).length >= 5)
        result.add((start: start, end: end));
    }
    return result;
  }

  VideoPresetPlan(this.preset, List<AppleMixSegIn> segments, this.duration)
    : words = _speech(
        segments,
        duration,
        preset == ClipLayoutTemplate.raymondCut,
      ) {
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
        !words.any((w) => w.start >= s && w.start < b) ||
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
    var label = '[vp_out]';
    final diagrams = inserts
        .map((x) => 'gte(t,${x.start})*lt(t,${x.end})')
        .join('+');
    if (diagrams.isNotEmpty) {
      parts.addAll([
        'gradients=s=540x960:r=1:d=1:c0=0xa41022:c1=0x4f0511:c2=0x130911:n=3:x0=190:y0=355:x1=600:y1=730:t=radial:speed=0,drawgrid=w=25:h=25:t=1:c=white@0.032,scale=$w:$h,format=yuv420p[vp_grid]',
        "${label}[vp_grid]overlay=enable='$diagrams'[vp_chart]",
      ]);
      label = '[vp_chart]';
    }
    return label;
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
${midnight ? 'Style: Default,KlipAppleOutfit500,75,&H00FFFFFF,&H00FFFFFF,&H7A000000,&H78000000,0,0,0,0,100,100,0,0,1,2,0,5,0,0,0,1' : 'Style: Default,KlipAppleSchibstedGrotesk500,64,&H00FFFFFF,&H00FFFFFF,&H00000000,&H92000000,0,0,0,0,100,100,0,0,1,0,0,5,0,0,0,0'}
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
''');
    void event(int layer, double start, double end, String tags, String text) {
      if (text.isEmpty || end <= start || _time(start) == _time(end)) return;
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
      if (ws.length < 3) return ws.map((w) => [w]).toList();
      final a = (ws.length / 3).ceil();
      int b = a + 1;
      var best = double.infinity;
      for (int i = a + 1; i < ws.length; i++) {
        final score =
            (_join(ws.sublist(a, i)).length - _join(ws.sublist(i)).length)
                .abs();
        if (score < best) {
          best = score.toDouble();
          b = i;
        }
      }
      return [ws.sublist(0, a), ws.sublist(a, b), ws.sublist(b)];
    }

    if (side != null) {
      final first = rows(words.where((w) => w.start < side!).toList());
      final next = rows(
        words.where((w) => w.start >= side! && w.start < back!).toList(),
      );
      for (int i = 0; i < first.length; i++) {
        final enter = i * .135, y = 1210 + i * 112;
        final face = i == 0 ? _regular : _bold;
        final text = _plain(_join(first[i]));
        final size = _fit(text, face, i == 0 ? 104 : 152, 840);
        final a = ((side! - .22 - enter) * 1000).round(), b = a + 580;
        event(
          8,
          enter,
          back!,
          '\\move(540,$y,205,${y + 134 + i * 51},$a,$b)\\fnKlipApple$face\\fs$size\\shad2\\blur${i == 0 ? 5 : 9}\\t(0,175,\\blur0.35)\\t($a,$b,\\blur15\\fscx150\\fscy150\\1a&H34&)${i == 0 ? r'\fad(0,60)' : r'\fad(145,60)'}',
          text,
        );
      }
      for (int i = 0; i < next.length; i++) {
        final lead = i == 0 && next.length > 1;
        final face = lead ? 'Fraunces500Italic' : _bold;
        final fs = _fit(
          next[i].map((w) => _plain(w.text)).join(" "),
          face,
          lead ? 65 : 101,
          423,
        );
        final y = next.length == 1 ? 988 : 935 + i * 80;
        double x = 612;
        for (int j = 0; j < next[i].length; j++) {
          final w = next[i][j], text = _plain(w.text);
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
        r'\an7\pos(0,0)\1c&HDCEEFF&\1a&H45&\fad(60,118)\p1',
        'm 0 0 l 1080 0 1080 1920 0 1920',
      );
    }

    const regular = _regular,
        bold = _bold,
        heavy = _heavy,
        white = _white,
        yellow = _yellow,
        italic = 'Fraunces500Italic',
        serif = 'Fraunces500';
    void shape(
      int layer,
      double s,
      double e,
      int x,
      int y,
      String color,
      String path, [
      String fx = '',
    ]) {
      event(layer, s, e, '\\an7\\pos($x,$y)\\1c&H$color&$fx\\p1', path);
    }

    void rect(
      double s,
      double e,
      int x,
      int y,
      int w,
      int h,
      String color, [
      int layer = 1,
      String fx = '',
    ]) {
      shape(layer, s, e, x, y, color, 'm 0 0 l $w 0 $w $h 0 $h', fx);
    }

    void label(
      double s,
      double e,
      int x,
      int y,
      String text,
      String face,
      int size,
      String color,
      int max, [
      String fx = '',
      int layer = 5,
    ]) {
      final fs = _fit(text, face, size, max);
      event(
        layer,
        s,
        e,
        '\\pos($x,$y)\\fnKlipApple$face\\fs$fs\\1c&H$color&$fx',
        text,
      );
    }

    void diagram(double s, double e, List<_Word> items) {
      final topics = <List<_Word>>[];
      for (final item in items) {
        final last = topics.lastOrNull;
        if (last == null ||
            (last.length >= 2 &&
                (RegExp(r'[.!?,;:]$').hasMatch(last.last.text) ||
                    RegExp(r'^[A-Z]').hasMatch(item.text) ||
                    RegExp(
                      r'^(lalu|kemudian|setelah|tetapi|tapi|dan|then|and|but)$',
                      caseSensitive: false,
                    ).hasMatch(item.text) ||
                    last.length >= 5))) {
          topics.add([item]);
        } else {
          last.add(item);
        }
      }
      if (topics.length > 1 && topics.last.length == 1) {
        final tail = topics.removeLast();
        topics.last.addAll(tail);
      }

      final concepts = <List<_Word>>[];
      final cue = RegExp(
        r'^(di|namanya|pakai|pake|yakni|yaitu|bernama|called|using)$',
        caseSensitive: false,
      );
      final stop = RegExp(
        r'^(lalu|tapi|sama|terus|kemudian|atau|adalah|kalau)$',
        caseSensitive: false,
      );
      for (int i = 1; i < items.length; i++) {
        if (!cue.hasMatch(_plain(items[i - 1].text))) continue;
        final term = <_Word>[];
        for (final w in items.skip(i).take(3)) {
          if (_filler.hasMatch(_plain(w.text)) || stop.hasMatch(_plain(w.text)))
            break;
          term.add(w);
          if (RegExp(r'[.,;:!?]$').hasMatch(w.text)) break;
        }
        if (term.isNotEmpty && _plain(term.first.text).length >= 3)
          concepts.add(term);
      }
      final nodes = (concepts.length >= 3 ? concepts : topics).take(3).toList();
      final labels = nodes.map((g) => _plain(_join(g))).toList();
      // Simple line illustrations for the numbered steps.
      const icons = [
        "m 0 78 l 0 48 19 48 19 78 m 31 78 l 31 28 50 28 50 78 m 62 78 l 62 0 81 0 81 78",
        "m 0 12 l 90 12 90 28 0 28 m 4 0 l 86 0 86 6 4 6 m 0 36 l 90 36 90 52 0 52 m 0 60 l 90 60 90 76 0 76",
        "m 0 60 l 29 28 49 45 84 7 70 7 70 0 96 0 96 27 89 27 89 14 50 58 30 41 7 68",
      ];
      const r = 105;
      for (int i = 0; i < labels.length; i++) {
        final t = i == 0 ? s : math.min(e - 0.4, nodes[i].first.start);
        final y = 434 + i * 326;
        if (i > 0)
          rect(
            t - 0.25,
            e,
            244,
            y - 221,
            4,
            116,
            "9DCDF8",
            3,
            "\\fscy0\\t(0,280,\\fscy100)",
          );
        const circle =
            'm 76 0 b 118 0 152 34 152 76 152 118 118 152 76 152 34 152 0 118 0 76 0 34 34 0 76 0';
        shape(
          4,
          t,
          e,
          246 - r,
          y - r,
          "24131B",
          circle,
          "\\fscx138\\fscy138\\bord3\\3c&HCCECFF&\\fad(140,0)",
        );
        shape(6, t, e, 202, y - 37, "D9F5FF", icons[i], "\\fad(180,0)");
        label(
          t,
          e,
          402,
          y - 49,
          "0${i + 1}",
          italic,
          52,
          yellow,
          120,
          "\\an4\\fad(160,0)",
        );
        rect(t, e, 475, y - 49, 90, 3, yellow, 4, "\\fad(180,0)");
        label(
          t,
          e,
          402,
          y + 20,
          labels[i].toUpperCase(),
          bold,
          78,
          white,
          623,
          "\\an4\\fad(200,0)\\blur5\\t(0,210,\\blur0.5)",
        );
      }
    }

    if (midnight) {
      final groups = <List<_Word>>[];
      var group = <_Word>[];
      for (final w in words.where((w) => w.start >= (back ?? 0))) {
        if (group.isNotEmpty &&
            (group.length >= 3 ||
                _line([...group, w]).length > 20 ||
                w.start - group.last.end > .45 ||
                RegExp(r'[.,!?;:]$').hasMatch(group.last.text))) {
          group = [];
        }
        if (group.isEmpty) groups.add(group);
        group.add(w);
      }
      var start = back ?? 0.0;
      final span = math.min(
        .12,
        (duration - start) / math.max(1, groups.length),
      );
      for (int i = 0; i < groups.length; i++) {
        final g = groups[i];
        final end = i + 1 == groups.length
            ? duration
            : math.min(
                duration - span * (groups.length - i - 1),
                math.max(start + span, groups[i + 1].first.start),
              );

        final text = _line(g);
        final fs = _fit(text, 'Outfit500', 75, 940);
        event(5, start, end, '\\pos(540,1325)\\fs$fs\\blur1.2', text);
        start = end;
      }
      return out.toString();
    }
    void row(
      List<_Word> items,
      double s,
      double e,
      int y,
      String face,
      num size,
      String color,
      bool first,
    ) {
      if (items.isEmpty) return;
      final texts = items
          .map(
            (w) =>
                face == heavy ? _plain(w.text).toUpperCase() : _plain(w.text),
          )
          .toList();
      final fs = _fit(texts.join(' '), face, size.floor(), 902);
      double x = 540 - _width(texts.join(' '), face) * fs / 2;
      for (int i = 0; i < items.length; i++) {
        final w = _width(texts[i], face) * fs;
        final at = first && i == 0
            ? s
            : math.max(
                s,
                math.min(
                  e - .37,
                  items[i].start - (face == italic ? 0.23 : 0.12),
                ),
              );
        final fade = first && i == 0 ? '' : r'\fad(108,0)';
        final blur = face == heavy ? 4 : 2,
            lift = face == heavy ? 23 : 13,
            cx = (x + w / 2).round();
        event(
          9,
          at,
          e,
          '\\move($cx,${y + lift},$cx,$y,0,135)\\fnKlipApple$face\\fs$fs\\1c&H$color&\\shad3\\blur$blur\\fscx96\\fscy96\\t(0,135,\\blur0.45\\fscx100\\fscy100)$fade',
          texts[i],
        );
        x += w + _width(' ', face) * fs;
      }
    }

    int index = side == null ? 0 : 1;
    void caption(List<_Word> g, double s, double e, bool compact) {
      final idx = index++;
      if (compact) {
        final text = _plain(_join(g)), fs = _fit(text, regular, 64, 900);
        final w = (_width(text, regular) * fs).ceil() + 48;
        rect(
          s,
          e,
          (540 - w / 2).round(),
          1352,
          w,
          fs + 24,
          '090909',
          8,
          r'\1a&H26&',
        );
        label(
          s,
          e,
          540,
          1364 + (fs / 2).round(),
          text,
          regular,
          fs,
          white,
          906,
          '',
          9,
        );
        return;
      }
      final n = g.length, top = n <= 2 ? 0 : math.min(4, (n * .48).ceil());
      final bottom =
          n - top >= 3 ||
          (n - top == 2 && (n == 2 || _filler.hasMatch(_plain(g.last.text))));
      final split = n - (bottom ? 1 : 0),
          accent = idx % 3 == 1 || (idx.isEven && !bottom);
      final main = g.sublist(top, split);
      final size = math.min(
        170.0,
        900 /
            _width(
              main.map((w) => _plain(w.text).toUpperCase()).join(' '),
              heavy,
            ),
      );
      final center = bottom ? 1180 : 1220;
      row(
        g.sublist(0, top),
        s,
        e,
        center - (size * .41 + 47).round(),
        idx.isOdd ? serif : regular,
        99,
        white,
        true,
      );
      row(main, s, e, center, heavy, size, accent ? yellow : white, top == 0);
      if (bottom)
        row(
          g.sublist(split),
          s,
          e,
          center + (size * .37 + 45).round(),
          italic,
          140,
          yellow,
          false,
        );
    }

    final cuts = <double>[
      back ?? 0,
      for (final m in inserts) ...[m.start, m.end],
      duration,
    ];
    for (int i = 0; i < cuts.length - 1; i++) {
      final s = cuts[i], e = cuts[i + 1], compact = i.isOdd;
      final items = words.where((w) => w.start >= s && w.start < e).toList();
      if (items.isEmpty) {
        caption(
          [words.where((w) => w.start < s).lastOrNull ?? words.first],
          s,
          e,
          compact,
        );
        continue;
      }
      if (compact) diagram(s, e, items);
      final groups = <List<_Word>>[];
      var cur = <_Word>[];
      for (final w in items) {
        final last = cur.lastOrNull;
        final boundary =
            cur.length >= 2 &&
            (RegExp(r'[.!?]$').hasMatch(cur.last.text) ||
                w.start - cur.last.end > .4 ||
                (!compact && _capital.hasMatch(w.text)) ||
                (cur.length >= 5 &&
                    RegExp(
                      r'^(gue|aku|saya|kita|kamu|lo|dan|tapi|and|but|we|you|i)$',
                      caseSensitive: false,
                    ).hasMatch(w.text)));
        if (last != null &&
            (cur.length >= (compact ? 4 : 6) ||
                _join(cur).length + w.text.length > (compact ? 31 : 39) ||
                boundary ||
                (cur.length >= 3 &&
                    w.start - cur.first.start > 1.85 &&
                    !_filler.hasMatch(_plain(w.text))))) {
          groups.add(cur);
          cur = [];
        }
        cur.add(w);
      }
      if (cur.length <= 2 &&
          groups.isNotEmpty &&
          groups.last.length + cur.length <= 8) {
        groups.last.addAll(cur);
      } else if (cur.isNotEmpty) {
        groups.add(cur);
      }
      for (int j = 0; j < groups.length; j++) {
        caption(
          groups[j],
          j == 0 ? s : groups[j].first.start,
          j + 1 == groups.length ? e : groups[j + 1].first.start,
          compact,
        );
      }
    }
    return out.toString();
  }
}
