import 'dart:math' as math;

import 'apple_mix_design.dart';
import 'subtitle_template_tuning.dart';

/// Port 1:1 dari desktop `src/lib/apple-mix-ass.ts` (Kinetic Mix).

const double kSceneInsertGap = 0.6;

class SceneWindow {
  final double start;
  final double end;
  const SceneWindow(this.start, this.end);
}

bool sceneWindowsConflict(
  SceneWindow a,
  SceneWindow b, [
  double gap = kSceneInsertGap,
]) => a.start < b.end + gap && a.end > b.start - gap;

class AppleMixWord {
  final String text;
  final double start;
  final double end;
  const AppleMixWord(this.text, this.start, this.end);
}

/// Segmen input (setara `SegIn` desktop).
class AppleMixSegIn {
  final double? start;
  final double? end;
  final String? text;
  final List<AppleMixWordIn>? words;
  const AppleMixSegIn({this.start, this.end, this.text, this.words});
}

class AppleMixWordIn {
  final double? start;
  final double? end;
  final String? text;
  const AppleMixWordIn({this.start, this.end, this.text});
}

class AppleMixBeat {
  final String style;
  final List<int>? rowWordCounts;
  final double start;
  final double end;
  final List<AppleMixWord> words;
  final String band; // upper|lower|center
  final double nx;
  final double ny;
  const AppleMixBeat({
    required this.style,
    this.rowWordCounts,
    required this.start,
    required this.end,
    required this.words,
    required this.band,
    required this.nx,
    required this.ny,
  });
}

int _hashSeed(String s) {
  var h = 2166136261;
  for (var i = 0; i < s.length; i++) {
    h ^= s.codeUnitAt(i);
    h = (h * 16777619) & 0xFFFFFFFF;
  }
  return h & 0xFFFFFFFF;
}

const Map<String, double> _bandNy = {'upper': .66, 'lower': .66, 'center': .5};

bool appleMixNeedsMotionBg(String style) =>
    style == 'soft-stack' || style == 'stagger-mix';

String _pickStyle(
  int wordCount,
  String? prev,
  int seed,
  Map<String, int> uses, [
  bool allowGrid = true,
]) {
  List<String> candidates;
  if (wordCount <= 4) {
    candidates = [
      'whisper-punch',
      'dual-color',
      'outline-fill',
      'soft-keynote',
      'float-drift',
    ];
  } else if (wordCount <= 7) {
    candidates = [
      'soft-keynote',
      'soft-keynote',
      'dual-color',
      'stagger-2l',
      'stagger-mix',
      'marker-focus',
      'editorial-serif',
      'float-drift',
      'soft-stack',
    ];
  } else {
    candidates = [
      'soft-stack',
      'soft-stack',
      'stagger-mix',
      'soft-keynote',
      'stagger-2l',
      'editorial-serif',
      'marker-focus',
    ];
  }
  if (wordCount >= 3) candidates.addAll(['soft-stack', 'stagger-mix']);
  candidates.addAll(['editorial-serif', 'stagger-2l']);
  candidates = candidates
      .where((c) => allowGrid || !appleMixNeedsMotionBg(c))
      .toList();
  final unique = <String>[];
  for (final c in candidates) {
    if (!unique.contains(c)) unique.add(c);
  }
  final filtered = unique.where((c) => c != prev).toList();
  final pool = filtered.isNotEmpty ? filtered : candidates;
  final least = pool.map((c) => uses[c] ?? 0).reduce(math.min);
  final balanced = pool.where((c) => (uses[c] ?? 0) == least).toList();
  return balanced[seed % balanced.length];
}

List<({double start, double end})> appleMixMotionWindows(
  List<AppleMixBeat> beats,
) => [
  for (final b in beats)
    if (b.band == 'center' && appleMixNeedsMotionBg(b.style))
      (start: b.start, end: b.end),
];

List<String> _splitWords(String text) => text
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .split(' ')
    .where((s) => s.isNotEmpty)
    .toList();

List<AppleMixWord> wordsWithTiming(AppleMixSegIn seg) {
  final start = seg.start ?? 0.0;
  final end = math.max(start + 0.05, seg.end ?? start + 1);
  final raw = seg.words ?? const <AppleMixWordIn>[];
  final fromWords = <AppleMixWord>[];
  for (final w in raw) {
    final text = (w.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final ws = math.max(start, w.start ?? start);
    final we = math.min(end, w.end ?? w.start ?? end);
    if (text.isNotEmpty && we > ws + 0.01) {
      fromWords.add(AppleMixWord(text, ws, we));
    }
  }
  if (fromWords.isNotEmpty) return fromWords;

  final tokens = _splitWords(seg.text ?? '');
  if (tokens.isEmpty) return const [];
  final dur = end - start;
  final weights = tokens.map((t) => math.max(1, t.length)).toList();
  final total = weights.fold<int>(0, (a, b) => a + b);
  var cursor = start;
  final out = <AppleMixWord>[];
  for (var i = 0; i < tokens.length; i++) {
    final share = dur * (weights[i] / total);
    final ws = cursor;
    final we = i == tokens.length - 1 ? end : cursor + math.max(0.05, share);
    cursor = we;
    out.add(AppleMixWord(tokens[i], ws, we));
  }
  return out;
}

final RegExp _sentenceEndRe = RegExp(r'''[.!?]["')]*$''');
bool _sentenceEnd(String text) => _sentenceEndRe.hasMatch(text);

final RegExp _connectorRe = RegExp(
  r'^(dan|atau|yang|di|ke|dari|untuk|dengan|karena|kalau|tapi|sebuah|suatu)$',
  caseSensitive: false,
);
bool _connector(String text) =>
    _connectorRe.hasMatch(text.replaceFirst(RegExp(r'[,;:]$'), ''));

final RegExp _trailPunctRe = RegExp(r'[,;:]$');
final RegExp _nextConnectorRe = RegExp(
  r'^(tapi|karena|kalau|padahal|jadi|sedangkan)$',
  caseSensitive: false,
);

/// Pilih batas frasa secara global (DP) — sama dengan desktop `phraseGroups`.
List<List<AppleMixWord>> _phraseGroups(List<AppleMixWord> words) {
  final count = words.length;
  final cost = List<double>.filled(count + 1, double.infinity);
  final ends = List<int?>.filled(count, null);
  cost[count] = 0;
  for (var i = count - 1; i >= 0; i--) {
    var chars = 0;
    for (var j = i + 1; j <= math.min(count, i + 10); j++) {
      final last = words[j - 1];
      final AppleMixWord? next = j < count ? words[j] : null;
      final n = j - i;
      chars += last.text.length + (n > 1 ? 1 : 0);
      if (n > 1 && (chars > 64 || last.end - words[i].start > 5.5)) break;
      var score = 4 + math.max(0, n - 6) * .8 + math.max(0, chars - 46) * .12;
      if (n < 3) score += (3 - n) * 5;
      if (next != null) {
        final gap = next.start - last.end;
        if (_sentenceEnd(last.text)) {
          score -= 5;
        } else if (gap >= .45) {
          score -= 3;
        } else {
          if (_connector(last.text)) score += 8;
          if (_trailPunctRe.hasMatch(last.text)) score -= 2;
          if (_nextConnectorRe.hasMatch(next.text)) score -= 1.5;
          score += math.max(0, .5 - (next.start - last.start)) * 8;
        }
      }
      if (score + cost[j] < cost[i]) {
        cost[i] = score + cost[j];
        ends[i] = j;
      }
      if (next == null ||
          _sentenceEnd(last.text) ||
          next.start - last.end >= .6) {
        break;
      }
    }
  }
  final groups = <List<AppleMixWord>>[];
  var i = 0;
  while (i < count) {
    final end = ends[i] ?? i + 1;
    groups.add(words.sublist(i, end));
    i = end;
  }
  return groups;
}

List<AppleMixBeat> buildAppleMixBeats(
  List<AppleMixSegIn> segments,
  double duration, [
  List<SceneWindow> occupied = const [],
]) {
  var previousStart = -1.0;
  final indexed = [for (var i = 0; i < segments.length; i++) (i, segments[i])]
    ..sort((a, b) {
      final d = (a.$2.start ?? 0).compareTo(b.$2.start ?? 0);
      return d != 0 ? d : a.$1.compareTo(b.$1);
    });
  final all = <AppleMixWord>[];
  for (final entry in indexed) {
    for (final w in wordsWithTiming(entry.$2)) {
      if (!(w.start.isFinite &&
          w.end.isFinite &&
          w.start < duration &&
          w.end > 0)) {
        continue;
      }
      final start = math.max(w.start, previousStart + .001);
      previousStart = start;
      all.add(AppleMixWord(w.text, start, math.max(start + .02, w.end)));
    }
  }
  final groups = _phraseGroups(all);
  final uses = <String, int>{};
  final beats = <AppleMixBeat>[];
  String? prev;
  for (var i = 0; i < groups.length; i++) {
    final words = groups[i];
    final last = words.last;
    final AppleMixWord? next = i + 1 < groups.length
        ? groups[i + 1].first
        : null;
    final start = math.max(
      0.0,
      math.max(words.first.start, beats.isEmpty ? 0.0 : beats.last.end),
    );
    // Let the final word finish and remain readable.
    final desiredEnd = math.max(last.end + .35, last.start + .55);
    final end = math.min(
      duration,
      math.min(desiredEnd, next != null ? next.start + .25 : duration),
    );
    if (end <= start) continue;
    final seed = _hashSeed(words.map((w) => w.text).join(' '));
    final style = _pickStyle(
      words.length,
      prev,
      seed,
      uses,
      end - start >= 1.8,
    );
    prev = style;
    uses[style] = (uses[style] ?? 0) + 1;
    final band =
        appleMixNeedsMotionBg(style) &&
            !occupied.any(
              (w) => sceneWindowsConflict(SceneWindow(start, end), w),
            )
        ? 'center'
        : 'lower';
    beats.add(
      AppleMixBeat(
        style: style,
        start: start,
        end: end,
        words: words,
        band: band,
        nx: .5,
        ny: _bandNy[band]!,
      ),
    );
  }
  return beats;
}

String _formatAssTime(double seconds) {
  final totalMs = math.max(0, ((seconds * 100 - 1e-7).ceil()) * 10);
  final cs = ((totalMs % 1000) / 10).floor();
  final totalSeconds = (totalMs / 1000).floor();
  final s = totalSeconds % 60;
  final m = (totalSeconds / 60).floor() % 60;
  final h = (totalSeconds / 3600).floor();
  String pad2(int n) => n.toString().padLeft(2, '0');
  return '${pad2(h)}:${pad2(m)}:${pad2(s)}.${cs.toString().padLeft(2, '0')}';
}

String _escapeAss(String text) =>
    text.replaceAll(r'\', r'\\').replaceAll('{', r'\{').replaceAll('}', r'\}');

({List<AppleMixWord> a, List<AppleMixWord> b}) _splitTwo(
  List<AppleMixWord> words,
) {
  if (words.length <= 1) return (a: words, b: const <AppleMixWord>[]);
  final mid = (words.length / 2).ceil();
  return (a: words.sublist(0, mid), b: words.sublist(mid));
}

({List<AppleMixWord> a, List<AppleMixWord> b, List<AppleMixWord> c})
_splitThree(List<AppleMixWord> words) {
  if (words.length <= 2) {
    final t = _splitTwo(words);
    return (a: t.a, b: t.b, c: const <AppleMixWord>[]);
  }
  final n = words.length;
  final i1 = math.max(1, (n / 3).ceil());
  final i2 = math.max(i1 + 1, ((2 * n) / 3).ceil());
  return (
    a: words.sublist(0, i1),
    b: words.sublist(i1, math.min(i2, n)),
    c: words.sublist(math.min(i2, n)),
  );
}

class AppleMixRun {
  final String text;
  final FaceMetrics face;
  final double spacing;
  const AppleMixRun(this.text, this.face, this.spacing);
}

class AppleMixPlacedLine {
  final String text;
  final List<AppleMixWord> words;
  final double fs;
  final double x;
  final double y;
  final double width;
  final double appearAt;
  final double end;
  final double duration;
  final RowDesign design;
  final int rowIndex;
  final List<AppleMixRun> runs;
  final bool marker;
  const AppleMixPlacedLine({
    required this.text,
    required this.words,
    required this.fs,
    required this.x,
    required this.y,
    required this.width,
    required this.appearAt,
    required this.end,
    required this.duration,
    required this.design,
    required this.rowIndex,
    required this.runs,
    required this.marker,
  });
}

double _measure(String text, FaceMetrics face, double fs, double spacing) {
  var sum = 0.0;
  for (final rune in text.runes) {
    sum += (face.adv[String.fromCharCode(rune)] ?? .6) * fs + spacing;
  }
  return sum;
}

final RegExp _accentWordRe = RegExp(r'^[A-Za-z?]{4,12}[,.!?]?$');
final RegExp _accentBlockRe = RegExp(
  r'^(jangan|hanya|sudah|belum|adalah|bukan|lebih|saya|kamu|kita|mereka|banget|cuma|harus)$',
  caseSensitive: false,
);

class _RawLine {
  final List<AppleMixWord> words;
  final RowDesign design;
  final double fs;
  final List<AppleMixRun> runs;
  final String text;
  final double width;
  final int rowIndex;
  _RawLine(
    this.words,
    this.design,
    this.fs,
    this.runs,
    this.text,
    this.width,
    this.rowIndex,
  );
}

List<AppleMixPlacedLine> appleMixLayout(
  AppleMixBeat beat,
  double width,
  double height, {
  double fontScale = 1,
  double? verticalOffset,
}) {
  final specs = kAppleMixDesigns[beat.style]!;
  List<List<AppleMixWord>> groups;
  final rwc = beat.rowWordCounts;
  if (rwc != null && rwc.fold<int>(0, (a, b) => a + b) == beat.words.length) {
    var cursor = 0;
    groups = [
      for (final n in rwc)
        () {
          final g = beat.words.sublist(cursor, cursor + n);
          cursor += n;
          return g;
        }(),
    ];
  } else if (beat.style == 'whisper-punch') {
    groups = [
      beat.words.sublist(0, beat.words.length - 1),
      beat.words.sublist(beat.words.length - 1),
    ];
  } else if (specs.length == 3) {
    final t = _splitThree(beat.words);
    groups = [t.a, t.b, t.c];
  } else {
    final t = _splitTwo(beat.words);
    groups = [t.a, t.b];
  }
  final mixed = beat.style == 'stagger-mix' || beat.style == 'stagger-2l';
  final maxW = width * .8;
  final seed = _hashSeed(beat.words.map((w) => w.text).join(' '));
  final accents = <({int row, int word})>[];
  for (var i = 0; i < groups.length; i++) {
    for (var j = 0; j < groups[i].length; j++) {
      final word = groups[i][j];
      if (specs[math.min(i, specs.length - 1)].font == 'Schibsted Grotesk' &&
          beat.style != 'outline-fill' &&
          _accentWordRe.hasMatch(word.text) &&
          !_connector(word.text) &&
          !_accentBlockRe.hasMatch(word.text)) {
        accents.add((row: i, word: j));
      }
    }
  }
  final accent = beat.words.length >= 4 && seed % 3 == 0 && accents.isNotEmpty
      ? accents[(seed >> 8) % accents.length]
      : null;
  final raw = <_RawLine>[];
  for (var i = 0; i < groups.length; i++) {
    final words = groups[i];
    if (words.isEmpty) continue;
    final baseDesign = specs[math.min(i, specs.length - 1)];
    final design = accent?.row == i
        ? baseDesign.copyWith(leading: math.max(1.3, baseDesign.leading))
        : baseDesign;
    final fs = width * design.size / 100;
    final runs = <AppleMixRun>[];
    for (var j = 0; j < words.length; j++) {
      final flourish = accent?.row == i && accent?.word == j;
      runs.add(
        AppleMixRun(
          beat.style == 'outline-fill'
              ? words[j].text.toUpperCase()
              : words[j].text,
          flourish
              ? appleMixFace('Great Vibes', 400)
              : appleMixWordFace(beat.style, i, j, design),
          flourish ? 0 : design.spacing,
        ),
      );
    }
    final text = runs.map((r) => r.text).join(' ');
    var rowW = 0.0;
    for (var j = 0; j < runs.length; j++) {
      final r = runs[j];
      rowW += _measure((j > 0 ? ' ' : '') + r.text, r.face, fs, fs * r.spacing);
    }
    raw.add(_RawLine(words, design, fs, runs, text, rowW, i));
  }
  if (raw.isEmpty) return const [];
  final fullWidth = raw
      .map(
        (l) =>
            l.width +
            l.design.indent * l.fs +
            (l.runs.any((r) => r.face.face == 'KlipAppleFlourish')
                ? l.fs * .35
                : l.design.italic
                ? l.fs * .15
                : 0),
      )
      .reduce(math.max);
  final gap = mixed ? width * .003 : width * .012;
  final fullHeight =
      raw.fold<double>(0, (sum, l) => sum + l.fs * l.design.leading) +
      gap * (raw.length - 1);
  final center = beat.band == 'center';
  final top = height * (center ? .36 : .5);
  final bottom = height * (center ? .68 : .79);
  final scale = math.min(
    1.0,
    math.min(maxW / fullWidth, (bottom - top) / fullHeight),
  );
  final totalH = fullHeight * scale;
  final blockW = fullWidth * scale;
  var cursor = math.max(
    top,
    math.min(bottom - totalH, height * (center ? .5 : .66) - totalH / 2),
  );
  final available = math.max(.08, beat.end - beat.start);
  final envelope = specs.map((s) => s.duration + s.delay).reduce(math.max);
  final timeScale = math.min(1.0, available * .78 / envelope);
  final out = <AppleMixPlacedLine>[];
  for (final l in raw) {
    final fs = l.fs * scale;
    final rowH = fs * l.design.leading;
    final w = l.width * scale;
    final x = mixed
        ? (width - blockW) / 2 + l.design.indent * fs + w / 2
        : width / 2;
    final y = cursor + rowH / 2;
    cursor += rowH + gap * scale;
    final appear = math.max(beat.start, l.words.first.start);
    out.add(
      AppleMixPlacedLine(
        text: l.text,
        words: l.words,
        fs: fs,
        x: x,
        y: y,
        width: w,
        appearAt: appear,
        end: beat.end,
        duration: math.min(
          l.design.duration * timeScale,
          math.max(.04, (beat.end - appear) * .78),
        ),
        design: l.design,
        rowIndex: l.rowIndex,
        runs: l.runs,
        marker: beat.style == 'marker-focus' && l.rowIndex == 1,
      ),
    );
  }
  if (fontScale == 1 && verticalOffset == null) return out;
  final transform = SubtitleTemplateTransform.fit(
    left: out.map((l) => l.x - l.width / 2).reduce(math.min),
    right: out.map((l) => l.x + l.width / 2).reduce(math.max),
    top: out.map((l) => l.y - l.fs * l.design.leading / 2).reduce(math.min),
    bottom: out.map((l) => l.y + l.fs * l.design.leading / 2).reduce(math.max),
    width: width,
    height: height,
    fontScale: fontScale,
    verticalOffset: verticalOffset,
  );
  return [
    for (final l in out)
      AppleMixPlacedLine(
        text: l.text,
        words: l.words,
        fs: l.fs * transform.scale,
        x: transform.x(l.x),
        y: transform.y(l.y),
        width: l.width * transform.scale,
        appearAt: l.appearAt,
        end: l.end,
        duration: l.duration,
        design: l.design,
        rowIndex: l.rowIndex,
        runs: l.runs,
        marker: l.marker,
      ),
  ];
}

/// Layout tetap dipesan; tiap kata muncul pada timestamp bicara.
double appleMixWordOpacity(AppleMixPlacedLine line, int index, double time) {
  final start = math.max(line.appearAt, line.words[index].start);
  final fade = math.min(.12, math.max(.02, (line.end - start) * .3));
  return clamp01((time - start) / fade);
}

class AppleMixLineMotion {
  final double scale;
  final double rise;
  final double opacity;
  final double blur;
  final double fill;
  final double stroke;
  final double marker;
  const AppleMixLineMotion({
    required this.scale,
    required this.rise,
    required this.opacity,
    required this.blur,
    required this.fill,
    required this.stroke,
    required this.marker,
  });
}

AppleMixLineMotion appleMixLineMotion(
  AppleMixPlacedLine line,
  double time,
  double width,
) {
  final m = appleMixMotion(
    line.design,
    time - line.appearAt,
    line.duration,
    line.fs,
    width / 400,
  );
  var runsW = 0.0;
  for (var i = 0; i < line.runs.length; i++) {
    final run = line.runs[i];
    runsW +=
        _measure(
          (i > 0 ? ' ' : '') + run.text,
          run.face,
          line.fs,
          line.fs * run.spacing,
        ) *
        appleMixWordOpacity(line, i, time);
  }
  return AppleMixLineMotion(
    scale: m.scale,
    rise: m.rise,
    opacity: m.opacity * clamp01((line.end - time) / .08),
    blur: m.blur,
    fill: m.fill,
    stroke: m.stroke,
    marker: math.min(
      appleMixEase(
        (time - line.appearAt - .12) / math.min(1.0, line.duration),
        (.2, .7, .2, 1),
      ),
      runsW / math.max(1, line.width),
    ),
  );
}

String _assColor(String hex) =>
    '&H00${hex.substring(5, 7)}${hex.substring(3, 5)}${hex.substring(1, 3)}&';

String _alpha(double opacity) =>
    '&H${(255 * (1 - clamp01(opacity))).round().toRadixString(16).padLeft(2, '0')}&';

/// `Number(v.toFixed(3))` lalu di-stringify seperti JS.
String _num(double v) {
  final r = double.parse(v.toStringAsFixed(3));
  if (r == 0) return '0';
  if (r == r.truncateToDouble() && r.abs() < 1e15) return r.toInt().toString();
  return r.toString();
}

String buildAppleMixAss(
  List<AppleMixSegIn> segments,
  double duration,
  ({double x, double y}) playRes, {
  List<AppleMixBeat>? beats,
  double fontScale = 1,
  double? verticalOffset,
}) {
  final width = math.max(2, playRes.x.round());
  final height = math.max(2, playRes.y.round());
  final w = width.toDouble();
  final h = height.toDouble();
  final useBeats = beats ?? buildAppleMixBeats(segments, duration);
  final header = <String>[
    '[Script Info]',
    'ScriptType: v4.00+',
    'PlayResX: $width',
    'PlayResY: $height',
    'ScaledBorderAndShadow: yes',
    'WrapStyle: 2',
    '',
    '[V4+ Styles]',
    'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    'Style: AppleMix,KlipAppleOutfit800,48,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,5,0,0,0,0',
    '',
    '[Events]',
    'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
  ];
  final events = <String>[];
  for (final beat in useBeats) {
    for (final line in appleMixLayout(
      beat,
      w,
      h,
      fontScale: fontScale,
      verticalOffset: verticalOffset,
    )) {
      final face = line.runs.first.face;
      final start = math.max(0.0, line.appearAt);
      final end = math.min(duration, line.end);
      var t = start;
      while (t < end - .005) {
        var next = math.min(end, t + 1 / 30);
        for (final wd in line.words) {
          if (wd.start > t + 1e-7) next = math.min(next, wd.start);
        }
        final a = appleMixLineMotion(line, t, w);
        final b = appleMixLineMotion(line, next, w);
        final ms = (next - t) * 1000;

        String text(bool shadow) {
          final sb = StringBuffer();
          for (var i = 0; i < line.runs.length; i++) {
            final run = line.runs[i];
            final opacityA = appleMixWordOpacity(line, i, t);
            final opacityB = appleMixWordOpacity(line, i, next);
            String runAlpha(AppleMixLineMotion s, double visible) =>
                '\\1a${_alpha(s.opacity * visible * (shadow ? .45 : s.fill))}\\3a${_alpha(s.opacity * visible)}';
            sb.write(
              '{\\fn${run.face.face}\\fs${_num(line.fs * run.face.factor)}\\b0\\i0\\fsp${_num(run.spacing * line.fs)}${runAlpha(a, opacityA)}\\t(0,${_num(ms)},${runAlpha(b, opacityB)})}${_escapeAss((i > 0 ? ' ' : '') + run.text)}',
            );
          }
          return sb.toString();
        }

        final y = line.y + face.baselineOffset * line.fs;
        String dyn(AppleMixLineMotion s) =>
            '\\fscx${_num(s.scale * 100)}\\fscy${_num(s.scale * 100)}\\blur${_num(s.blur)}\\1a${_alpha(s.opacity * s.fill)}\\3a${_alpha(s.opacity)}\\bord${_num(s.stroke)}';
        final tags =
            '\\an5\\move(${_num(line.x)},${_num(y + a.rise)},${_num(line.x)},${_num(y + b.rise)},0,${_num(ms)})\\fsp${_num(line.design.spacing * line.fs)}\\1c${_assColor(line.design.color)}\\3c&HFFFFFF&\\shad0${dyn(a)}\\t(0,${_num(ms)},${dyn(b)})';
        void event(int layer, String tg, String content) => events.add(
          'Dialogue: $layer,${_formatAssTime(t)},${_formatAssTime(next)},AppleMix,,0,0,0,,{$tg}$content',
        );
        if (line.marker) {
          final markerY = line.y + line.fs * .13;
          final mw = line.width + line.fs * .16;
          final mh = line.fs * .36;
          event(
            -1,
            '\\an7\\pos(${_num(line.x - mw / 2)},${_num(markerY)})\\p1\\bord0\\shad0\\1c&H00FAC85A&\\1a${_alpha(a.opacity * .55)}\\fscx${_num(a.marker * 100)}\\t(0,${_num(ms)},\\fscx${_num(b.marker * 100)}\\1a${_alpha(b.opacity * .55)})',
            'm 0 0 l ${_num(mw)} 0 ${_num(mw)} ${_num(mh)} 0 ${_num(mh)}',
          );
        }
        // Soft shadow, no hard black outline.
        if (line.design.motion != 'outline') {
          String shadow(AppleMixLineMotion s) =>
              '\\fscx${_num(s.scale * 100)}\\fscy${_num(s.scale * 100)}\\blur${_num(w * .012 + s.blur)}\\1a${_alpha(s.opacity * .45)}\\bord0';
          event(
            0,
            '\\an5\\move(${_num(line.x)},${_num(y + a.rise + w * .012)},${_num(line.x)},${_num(y + b.rise + w * .012)},0,${_num(ms)})\\fsp${_num(line.design.spacing * line.fs)}\\1c&H000000&\\shad0${shadow(a)}\\t(0,${_num(ms)},${shadow(b)})',
            text(true),
          );
        }
        event(1, tags, text(false));
        t = next;
      }
    }
  }
  return [...header, ...events].join('\n');
}

AppleMixBeat? appleMixStyleAtTime(
  List<AppleMixSegIn> segments,
  double t,
  double duration, [
  List<SceneWindow> occupied = const [],
]) {
  for (final b in buildAppleMixBeats(segments, duration, occupied)) {
    if (t >= b.start && t < b.end) return b;
  }
  return null;
}
