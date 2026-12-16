import 'dart:math' as math;

/// Hop Bounce ASS contract (desktop `hop-bounce`).
///
/// Every word on the line stays visible on the baseline. The spoken word is
/// its own dialogue: it `\move`s up, then back down, and `\t`s `\fscx`/`\fscy`
/// into a soft squash as it lands. Not karaoke `\k`, not a box, not an
/// underline, not a caret wipe.
///
/// libass can only `\move` a whole dialogue, so each word is placed with
/// `\pos` / `\move` (`\an2`, bottom-center — same origin as the CSS
/// `transform-origin: 50% 100%`). Keyframes match the preview hop:
/// up at 28%, squash overshoot at 58%, small rebound at 78%, rest at 100%.
const String kHopBounceStyleName = 'HopBounce';

const int kHopBounceAnimMs = 420;

/// ASS alpha `73` ≈ 55% opacity for words not spoken yet.
const String kHopBounceUpcomingAlpha = r'\1a&H73&';
const String kHopBounceSpokenAlpha = r'\1a&H00&';

const double kHopBounceLatinEm = 0.50;
const double kHopBounceCjkEm = 1.0;
const double kHopBounceSpaceEm = 0.42;

class HopBounceKeyframe {
  final double t;
  final double dyEm;
  final double scaleX;
  final double scaleY;

  const HopBounceKeyframe(this.t, this.dyEm, this.scaleX, this.scaleY);
}

/// `dyEm` is negative when the word is above the baseline.
const List<HopBounceKeyframe> kHopBounceKeyframes = [
  HopBounceKeyframe(0.00, 0.0, 1.0, 1.0),
  HopBounceKeyframe(0.28, -0.42, 0.94, 1.08),
  HopBounceKeyframe(0.58, 0.04, 1.08, 0.88),
  HopBounceKeyframe(0.78, -0.06, 0.98, 1.04),
  HopBounceKeyframe(1.00, 0.0, 1.0, 1.0),
];

const List<String> kHopBouncePhases = ['hopUp', 'land', 'rebound', 'settle'];

class HopBouncePose {
  final double dyEm;
  final double scaleX;
  final double scaleY;

  const HopBouncePose({
    required this.dyEm,
    required this.scaleX,
    required this.scaleY,
  });
}

HopBouncePose hopBouncePose(double t) {
  final u = t.isNaN ? 0.0 : t.clamp(0.0, 1.0);
  final frames = kHopBounceKeyframes;
  if (u <= frames.first.t) {
    final f = frames.first;
    return HopBouncePose(dyEm: f.dyEm, scaleX: f.scaleX, scaleY: f.scaleY);
  }
  for (var i = 0; i < frames.length - 1; i++) {
    final a = frames[i];
    final b = frames[i + 1];
    if (u > b.t) continue;
    final span = b.t - a.t;
    final p = span <= 0 ? 1.0 : (u - a.t) / span;
    return HopBouncePose(
      dyEm: a.dyEm + (b.dyEm - a.dyEm) * p,
      scaleX: a.scaleX + (b.scaleX - a.scaleX) * p,
      scaleY: a.scaleY + (b.scaleY - a.scaleY) * p,
    );
  }
  final f = frames.last;
  return HopBouncePose(dyEm: f.dyEm, scaleX: f.scaleX, scaleY: f.scaleY);
}

class HopBounceEvent {
  final int wordIndex;
  final bool active;
  final String phase;
  final int startMs;
  final int endMs;
  final int x;
  final int y1;
  final int y2;
  final String dialogue;

  const HopBounceEvent({
    required this.wordIndex,
    required this.active,
    required this.phase,
    required this.startMs,
    required this.endMs,
    required this.x,
    required this.y1,
    required this.y2,
    required this.dialogue,
  });

  bool get moves => dialogue.contains(r'\move(');
}

class HopBouncePlan {
  final List<HopBounceEvent> events;

  const HopBouncePlan({required this.events});

  List<String> get dialogues => [
    for (final event in events)
      if (event.dialogue.isNotEmpty) event.dialogue,
  ];
}

String hopBounceAssTimestamp(int ms) {
  final safe = ms < 0 ? 0 : ms;
  final d = Duration(milliseconds: safe);
  final h = d.inHours.toString().padLeft(1, '0');
  final m = (d.inMinutes % 60).toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  final cs = ((d.inMilliseconds % 1000) / 10).round().toString().padLeft(
    2,
    '0',
  );
  return '$h:$m:$s.$cs';
}

double hopBounceAnchorY({
  required int playResY,
  required int marginV,
  required int lineStep,
  required bool multiLine,
  required int lineIndex,
}) {
  if (!multiLine || lineIndex <= 0) {
    return (playResY - marginV - lineStep).toDouble();
  }
  return (playResY - marginV).toDouble();
}

bool _isCjkRune(int r) =>
    (r >= 0x4E00 && r <= 0x9FFF) ||
    (r >= 0x3400 && r <= 0x4DBF) ||
    (r >= 0x3040 && r <= 0x30FF) ||
    (r >= 0xAC00 && r <= 0xD7AF);

double hopBounceWordWidthPx(String word, int fontSize) {
  final fs = fontSize <= 0 ? 48.0 : fontSize.toDouble();
  var px = 0.0;
  for (final r in word.runes) {
    px += _isCjkRune(r) ? fs * kHopBounceCjkEm : fs * kHopBounceLatinEm;
  }
  return math.max(px, fs * 0.3);
}

class _PlacedWord {
  final int index;
  final int x;
  final double anchorY;

  const _PlacedWord({
    required this.index,
    required this.x,
    required this.anchorY,
  });
}

HopBouncePlan planHopBounce({
  required List<String> assWords,
  required List<String> measureWords,
  required int lineBreakIdx,
  required List<(double, double)> slots,
  required double frameStartMs,
  required double frameEndMs,
  required int playResX,
  required int playResY,
  required int marginV,
  required int lineStep,
  required int fontSize,
  required bool multiLine,
  required String textColorAss,
  required String outlineColorAss,
  required int outlineWidth,
}) {
  final count = math.min(
    assWords.length,
    math.min(measureWords.length, slots.length),
  );
  if (count == 0 || frameEndMs <= frameStartMs) {
    return const HopBouncePlan(events: []);
  }

  final fs = fontSize <= 0 ? 48 : fontSize;
  final space = fs * kHopBounceSpaceEm;
  final byLine = <int, List<int>>{};
  for (var i = 0; i < count; i++) {
    final line = lineBreakIdx > 0 && i >= lineBreakIdx ? 1 : 0;
    byLine.putIfAbsent(line, () => []).add(i);
  }

  final placed = List<_PlacedWord?>.filled(count, null);
  for (final entry in byLine.entries) {
    final idxs = entry.value;
    final widths = [
      for (final i in idxs) hopBounceWordWidthPx(measureWords[i], fs),
    ];
    final gapCount = math.max(0, idxs.length - 1);
    final total = widths.fold<double>(0, (a, b) => a + b) + gapCount * space;
    var left = (playResX - total) / 2;
    if (left < 24) left = 24;
    final anchorY = hopBounceAnchorY(
      playResY: playResY,
      marginV: marginV,
      lineStep: lineStep,
      multiLine: multiLine || byLine.length > 1,
      lineIndex: entry.key,
    );
    for (var k = 0; k < idxs.length; k++) {
      placed[idxs[k]] = _PlacedWord(
        index: idxs[k],
        x: (left + widths[k] / 2).round(),
        anchorY: anchorY,
      );
      left += widths[k];
      if (k + 1 < idxs.length) left += space;
    }
  }

  final frameS = frameStartMs.round();
  final frameE = frameEndMs.round();
  final events = <HopBounceEvent>[];

  String dialogue(int layer, int t0, int t1, String body) {
    return 'Dialogue: $layer,${hopBounceAssTimestamp(t0)},'
        '${hopBounceAssTimestamp(t1)},$kHopBounceStyleName,,0,0,0,,$body';
  }

  String body({
    required _PlacedWord word,
    required String text,
    required int y1,
    required int y2,
    required int sx1,
    required int sy1,
    required int sx2,
    required int sy2,
    required int durMs,
    required String alphaTag,
  }) {
    final place = y1 == y2
        ? '\\pos(${word.x},$y1)'
        : '\\move(${word.x},$y1,${word.x},$y2)';
    final scale = sx1 == sx2 && sy1 == sy2
        ? '\\fscx$sx1\\fscy$sy1'
        : '\\fscx$sx1\\fscy$sy1\\t(0,$durMs,\\fscx$sx2\\fscy$sy2)';
    return '{\\an2\\q2$place$scale\\1c$textColorAss\\3c$outlineColorAss'
        '\\bord$outlineWidth\\shad0$alphaTag}$text';
  }

  int yOf(_PlacedWord word, double dyEm) =>
      (word.anchorY + dyEm * fs).round();

  for (var i = 0; i < count; i++) {
    final word = placed[i];
    final text = assWords[i];
    if (word == null || text.isEmpty) continue;
    final slot = slots[i];
    var slotS = slot.$1.round();
    var slotE = slot.$2.round();
    if (slotS < frameS) slotS = frameS;
    if (slotE > frameE) slotE = frameE;

    void addBaseline(int t0, int t1, String alphaTag) {
      if (t1 <= t0) return;
      final y = yOf(word, 0);
      events.add(
        HopBounceEvent(
          wordIndex: i,
          active: false,
          phase: 'baseline',
          startMs: t0,
          endMs: t1,
          x: word.x,
          y1: y,
          y2: y,
          dialogue: dialogue(
            0,
            t0,
            t1,
            body(
              word: word,
              text: text,
              y1: y,
              y2: y,
              sx1: 100,
              sy1: 100,
              sx2: 100,
              sy2: 100,
              durMs: t1 - t0,
              alphaTag: alphaTag,
            ),
          ),
        ),
      );
    }

    if (slotE <= slotS) {
      addBaseline(frameS, frameE, kHopBounceSpokenAlpha);
      continue;
    }

    addBaseline(frameS, slotS, kHopBounceUpcomingAlpha);
    addBaseline(slotE, frameE, kHopBounceSpokenAlpha);

    final anim = math.min(kHopBounceAnimMs.toDouble(), (slotE - slotS).toDouble());
    final marks = <int>[];
    for (final frame in kHopBounceKeyframes) {
      var m = slotS + (anim * frame.t).round();
      if (marks.isNotEmpty && m <= marks.last) m = marks.last + 1;
      if (m > slotE) break;
      marks.add(m);
    }
    if (marks.isEmpty || marks.first != slotS) {
      marks.insert(0, slotS);
    }

    final segments = math.min(kHopBouncePhases.length, marks.length - 1);
    for (var s = 0; s < segments; s++) {
      final t0 = marks[s];
      final t1 = marks[s + 1];
      if (t1 <= t0) continue;
      final a = kHopBounceKeyframes[s];
      final b = kHopBounceKeyframes[s + 1];
      final y1 = yOf(word, a.dyEm);
      final y2 = yOf(word, b.dyEm);
      final sx1 = (a.scaleX * 100).round();
      final sy1 = (a.scaleY * 100).round();
      final sx2 = (b.scaleX * 100).round();
      final sy2 = (b.scaleY * 100).round();
      events.add(
        HopBounceEvent(
          wordIndex: i,
          active: true,
          phase: kHopBouncePhases[s],
          startMs: t0,
          endMs: t1,
          x: word.x,
          y1: y1,
          y2: y2,
          dialogue: dialogue(
            1,
            t0,
            t1,
            body(
              word: word,
              text: text,
              y1: y1,
              y2: y2,
              sx1: sx1,
              sy1: sy1,
              sx2: sx2,
              sy2: sy2,
              durMs: t1 - t0,
              alphaTag: kHopBounceSpokenAlpha,
            ),
          ),
        ),
      );
    }

    final hoppedUntil = marks.length >= 2 ? marks[segments] : slotS;
    if (slotE - hoppedUntil >= 1) {
      final y = yOf(word, 0);
      events.add(
        HopBounceEvent(
          wordIndex: i,
          active: true,
          phase: 'hold',
          startMs: hoppedUntil,
          endMs: slotE,
          x: word.x,
          y1: y,
          y2: y,
          dialogue: dialogue(
            1,
            hoppedUntil,
            slotE,
            body(
              word: word,
              text: text,
              y1: y,
              y2: y,
              sx1: 100,
              sy1: 100,
              sx2: 100,
              sy2: 100,
              durMs: slotE - hoppedUntil,
              alphaTag: kHopBounceSpokenAlpha,
            ),
          ),
        ),
      );
    }
  }

  return HopBouncePlan(events: events);
}
