import 'dart:math' as math;

/// Ink Underline ASS contract (desktop `ink-underline`).
///
/// White text stays white for the whole line. The underline is a `\p1`
/// vector bar, not karaoke `\k`, not a box fill, and not a caret.
///
/// libass scales drawing units by `fontSize / 64`. Each word is placed with
/// `\pos` using the same width model as its bar, so the bar stays under that
/// word. The active Whisper word's bar grows left to right by redrawing a
/// wider rectangle with a fixed left edge. After the word ends, the full bar
/// stays as a faded trail until the frame ends. Upcoming words have no bar.
const String kInkUnderlineStyleName = 'InkUnderline';

// libass maps Fontsize onto usWinAscent+usWinDescent (1109+453), not the em square.
const double kInkUnderlineLatinEm = 0.58 * 1000 / (1109 + 453);
const double kInkUnderlineCjkEm = 1000 / (1109 + 453);
const double kInkUnderlineSpaceEm = 250 / (1109 + 453);

/// ASS alpha: `00` opaque, `FF` transparent. Trail is visibly quieter.
const String kInkUnderlineActiveAlpha = r'\1a&H00&';
const String kInkUnderlineTrailAlpha = r'\1a&H99&';

class InkUnderlineBar {
  final int wordIndex;
  final bool trail;
  final double startMs;
  final double endMs;
  final double x;
  final double y;
  final double widthPx;
  final String dialogue;

  const InkUnderlineBar({
    required this.wordIndex,
    required this.trail,
    required this.startMs,
    required this.endMs,
    required this.x,
    required this.y,
    required this.widthPx,
    required this.dialogue,
  });
}

class InkUnderlinePlan {
  final String textDialogue;
  final List<InkUnderlineBar> bars;

  const InkUnderlinePlan({required this.textDialogue, required this.bars});

  List<String> get dialogues => [
    textDialogue,
    for (final bar in bars) bar.dialogue,
  ];
}

String inkUnderlineAssTimestamp(double ms) {
  final d = Duration(milliseconds: ms.round());
  final h = d.inHours.toString().padLeft(1, '0');
  final m = (d.inMinutes % 60).toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  final cs = ((d.inMilliseconds % 1000) / 10).round().toString().padLeft(
    2,
    '0',
  );
  return '$h:$m:$s.$cs';
}

int inkUnderlineGrowSteps(double durationMs) {
  if (durationMs <= 0) return 1;
  final n = (durationMs / 48).round();
  if (n < 4) return 4;
  if (n > 10) return 10;
  return n;
}

bool _isCjkRune(int r) =>
    (r >= 0x4E00 && r <= 0x9FFF) ||
    (r >= 0x3400 && r <= 0x4DBF) ||
    (r >= 0x3040 && r <= 0x30FF) ||
    (r >= 0xAC00 && r <= 0xD7AF);

double inkUnderlineWordWidthPx(String word, int fontSize) {
  final fs = fontSize <= 0 ? 48.0 : fontSize.toDouble();
  var px = 0.0;
  for (final r in word.runes) {
    px += _isCjkRune(r) ? fs * kInkUnderlineCjkEm : fs * kInkUnderlineLatinEm;
  }
  return px;
}

String inkUnderlineDrawing(double widthPx, double heightPx, int fontSize) {
  final fs = fontSize <= 0 ? 48.0 : fontSize.toDouble();
  final w = math.max(0.5, widthPx) * 64.0 / fs;
  final h = math.max(0.5, heightPx) * 64.0 / fs;
  String n(double v) => v.toStringAsFixed(2);
  // Closed contour so libass fills the bar.
  return 'm 0 0 l ${n(w)} 0 ${n(w)} ${n(h)} 0 ${n(h)} 0 0';
}

class _PlacedWord {
  final int index;
  final double left;
  final double width;
  final double anchorY;
  final double barTop;
  final double barHeight;

  const _PlacedWord({
    required this.index,
    required this.left,
    required this.width,
    required this.anchorY,
    required this.barTop,
    required this.barHeight,
  });
}

InkUnderlinePlan planInkUnderline({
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
  required String barColorAss,
}) {
  final count = math.min(
    assWords.length,
    math.min(measureWords.length, slots.length),
  );
  if (count == 0 || frameEndMs <= frameStartMs) {
    return const InkUnderlinePlan(textDialogue: '', bars: []);
  }

  final fs = fontSize <= 0 ? 48 : fontSize;
  final barH = math.max(6, (fs * 0.075).round()).toDouble();
  final space = fs * kInkUnderlineSpaceEm;
  final byLine = <int, List<int>>{};
  for (var i = 0; i < count; i++) {
    final line = lineBreakIdx > 0 && i >= lineBreakIdx ? 1 : 0;
    byLine.putIfAbsent(line, () => []).add(i);
  }

  // [marginV] must already be the ASS Style MarginV (marginVFor).
  // Alignment 2 pins the bottom line at playResY - marginV.
  double anchorYFor(int lineIndex) {
    final bottom = (playResY - marginV).toDouble();
    if (!multiLine || lineIndex > 0) return bottom;
    return bottom - lineStep;
  }

  final placed = List<_PlacedWord?>.filled(count, null);
  for (final entry in byLine.entries) {
    final idxs = entry.value;
    final widths = [
      for (final i in idxs) inkUnderlineWordWidthPx(measureWords[i], fs),
    ];
    final gapCount = math.max(0, idxs.length - 1);
    final total = widths.fold<double>(0, (a, b) => a + b) + gapCount * space;
    var x = (playResX - total) / 2;
    if (x < 24) x = 24;
    final anchorY = anchorYFor(entry.key);
    final barTop = anchorY - barH * 0.35;
    for (var k = 0; k < idxs.length; k++) {
      placed[idxs[k]] = _PlacedWord(
        index: idxs[k],
        left: x,
        width: widths[k],
        anchorY: anchorY,
        barTop: barTop,
        barHeight: barH,
      );
      x += widths[k];
      if (k + 1 < idxs.length) x += space;
    }
  }

  // Text is owned by video_pipeline (displayWs + sep + dlg). Bars only here.

  String dialogue(int layer, double t0, double t1, String body) {
    return 'Dialogue: $layer,${inkUnderlineAssTimestamp(t0)},'
        '${inkUnderlineAssTimestamp(t1)},$kInkUnderlineStyleName,,0,0,0,,$body';
  }

  const textDialogue = '';

  final bars = <InkUnderlineBar>[];
  for (var i = 0; i < count; i++) {
    final word = placed[i];
    if (word == null || word.width <= 0) continue;
    final slot = slots[i];
    final wStart = slot.$1;
    final wEnd = slot.$2;
    if (wEnd <= wStart) continue;

    final steps = inkUnderlineGrowSteps(wEnd - wStart);
    final dur = wEnd - wStart;
    for (var s = 0; s < steps; s++) {
      final t0 = wStart + dur * s / steps;
      final t1 = s == steps - 1 ? wEnd : wStart + dur * (s + 1) / steps;
      if (t1 <= t0) continue;
      final width = word.width * (s + 1) / steps;
      final body = _barBody(
        word: word,
        widthPx: width,
        fontSize: fs,
        barColorAss: barColorAss,
        alphaTag: kInkUnderlineActiveAlpha,
      );
      bars.add(
        InkUnderlineBar(
          wordIndex: i,
          trail: false,
          startMs: t0,
          endMs: t1,
          x: word.left,
          y: word.barTop,
          widthPx: width,
          dialogue: dialogue(0, t0, t1, body),
        ),
      );
    }

    if (frameEndMs - wEnd >= 20) {
      final body = _barBody(
        word: word,
        widthPx: word.width,
        fontSize: fs,
        barColorAss: barColorAss,
        alphaTag: kInkUnderlineTrailAlpha,
      );
      bars.add(
        InkUnderlineBar(
          wordIndex: i,
          trail: true,
          startMs: wEnd,
          endMs: frameEndMs,
          x: word.left,
          y: word.barTop,
          widthPx: word.width,
          dialogue: dialogue(0, wEnd, frameEndMs, body),
        ),
      );
    }
  }

  return InkUnderlinePlan(textDialogue: textDialogue, bars: bars);
}

String _barBody({
  required _PlacedWord word,
  required double widthPx,
  required int fontSize,
  required String barColorAss,
  required String alphaTag,
}) {
  final drawing = inkUnderlineDrawing(widthPx, word.barHeight, fontSize);
  final x = word.left.round();
  final y = word.barTop.round();
  return '{\\an7\\pos($x,$y)\\p1\\bord0\\shad0\\1c$barColorAss'
      '$alphaTag\\3a&HFF&\\4a&HFF&}$drawing{\\p0}';
}
