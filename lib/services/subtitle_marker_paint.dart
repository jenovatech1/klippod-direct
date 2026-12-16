import 'dart:math' as math;

/// Marker Paint ASS contract (desktop `marker-paint`).
///
/// White glyphs stay white. Behind the active Whisper word only, a closed
/// `\p1` band clips the lower part of the glyphs. The band is sheared with `\fax`
/// and grows from its left edge with `\fscx` (`\an4`). Fill alpha is about
/// 55% opacity (`\1a&H73&`). Spoken words keep that full band as a faded
/// trail. Upcoming words have no band.
///
/// Not a neon box, not karaoke `\k`, not an underline, and not a typewriter.
const String kMarkerPaintStyleName = 'MarkerPaint';

/// Horizontal shear of the highlighter (`\fax`). Glyphs stay upright.
const double kMarkerPaintFax = -0.14;

/// libass win box. x-height 547 sits inside Fontsize, not inside a 1em square.
const double kMarkerPaintXHeightEm = 547 / (1109 + 453);

/// Center of the band above the baseline. Sits on the lower part of the glyphs.
const double kMarkerPaintMidXHeightEm = kMarkerPaintXHeightEm * 0.14;

/// Band thickness: 38% of x-height above the baseline plus 10% below it.
const double kMarkerPaintBandEm = kMarkerPaintXHeightEm * 0.48;

const double kMarkerPaintLatinEm = 0.58 * 1000 / (1109 + 453);
const double kMarkerPaintCjkEm = 1000 / (1109 + 453);
const double kMarkerPaintSpaceEm = 300 / (1109 + 453);

/// ASS alpha is inverted: `00` opaque, `FF` clear.
/// `0x73` → 1 - 115/255 ≈ 0.55 opacity.
const String kMarkerPaintActiveAlpha = r'\1a&H73&';

/// Spoken trail, quieter than the active stroke (~30% opacity).
const String kMarkerPaintTrailAlpha = r'\1a&HB3&';

class MarkerPaintBand {
  final int wordIndex;
  final bool trail;
  final double startMs;
  final double endMs;
  final double x;
  final double y;
  final double widthPx;
  final double heightPx;
  final String dialogue;

  const MarkerPaintBand({
    required this.wordIndex,
    required this.trail,
    required this.startMs,
    required this.endMs,
    required this.x,
    required this.y,
    required this.widthPx,
    required this.heightPx,
    required this.dialogue,
  });
}

class MarkerPaintPlan {
  final String textDialogue;
  final List<MarkerPaintBand> bands;

  const MarkerPaintPlan({required this.textDialogue, required this.bands});

  List<String> get dialogues => [
    textDialogue,
    for (final band in bands) band.dialogue,
  ];
}

String markerPaintAssTimestamp(double ms) {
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

bool _isCjkRune(int r) =>
    (r >= 0x4E00 && r <= 0x9FFF) ||
    (r >= 0x3400 && r <= 0x4DBF) ||
    (r >= 0x3040 && r <= 0x30FF) ||
    (r >= 0xAC00 && r <= 0xD7AF);

double markerPaintWordWidthPx(String word, int fontSize) {
  final fs = fontSize <= 0 ? 48.0 : fontSize.toDouble();
  var px = 0.0;
  for (final r in word.runes) {
    px += _isCjkRune(r) ? fs * kMarkerPaintCjkEm : fs * kMarkerPaintLatinEm;
  }
  return px;
}

String markerPaintDrawing(double widthPx, double heightPx, int fontSize) {
  final fs = fontSize <= 0 ? 48.0 : fontSize.toDouble();
  final w = math.max(0.5, widthPx) * 64.0 / fs;
  final h = math.max(0.5, heightPx) * 64.0 / fs;
  String n(double v) => v.toStringAsFixed(2);
  return 'm 0 0 l ${n(w)} 0 ${n(w)} ${n(h)} 0 ${n(h)} 0 0';
}

String markerPaintFaxTag() {
  final v = kMarkerPaintFax;
  final body = v < 0 ? '-${v.abs().toStringAsFixed(2)}' : v.toStringAsFixed(2);
  return '\\fax$body';
}

class _PlacedWord {
  final int index;
  final double left;
  final double width;
  final double baselineY;
  final double bandCenterY;
  final double bandHeight;

  const _PlacedWord({
    required this.index,
    required this.left,
    required this.width,
    required this.baselineY,
    required this.bandCenterY,
    required this.bandHeight,
  });
}

MarkerPaintPlan planMarkerPaint({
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
  required String bandColorAss,
}) {
  final count = math.min(
    assWords.length,
    math.min(measureWords.length, slots.length),
  );
  if (count == 0 || frameEndMs <= frameStartMs) {
    return const MarkerPaintPlan(textDialogue: '', bands: []);
  }

  final fs = fontSize <= 0 ? 48 : fontSize;
  final bandH = math.max(8.0, fs * kMarkerPaintBandEm);
  final space = fs * kMarkerPaintSpaceEm;
  final byLine = <int, List<int>>{};
  for (var i = 0; i < count; i++) {
    final line = lineBreakIdx > 0 && i >= lineBreakIdx ? 1 : 0;
    byLine.putIfAbsent(line, () => []).add(i);
  }

  // [marginV] must already be the ASS Style MarginV (marginVFor).
  double baselineFor(int lineIndex) {
    final bottom = (playResY - marginV).toDouble();
    if (!multiLine || lineIndex > 0) return bottom;
    return bottom - lineStep;
  }

  final placed = List<_PlacedWord?>.filled(count, null);
  for (final entry in byLine.entries) {
    final idxs = entry.value;
    final widths = [
      for (final i in idxs) markerPaintWordWidthPx(measureWords[i], fs),
    ];
    final gapCount = math.max(0, idxs.length - 1);
    final total = widths.fold<double>(0, (a, b) => a + b) + gapCount * space;
    var x = (playResX - total) / 2;
    if (x < 24) x = 24;
    final baseline = baselineFor(entry.key);
    final bandCenter = baseline - fs * kMarkerPaintMidXHeightEm;
    for (var k = 0; k < idxs.length; k++) {
      placed[idxs[k]] = _PlacedWord(
        index: idxs[k],
        left: x,
        width: widths[k],
        baselineY: baseline,
        bandCenterY: bandCenter,
        bandHeight: bandH,
      );
      x += widths[k];
      if (k + 1 < idxs.length) x += space;
    }
  }

  // Text is owned by video_pipeline (displayWs + sep + dlg). Bands only here.

  String dialogue(int layer, double t0, double t1, String body) {
    return 'Dialogue: $layer,${markerPaintAssTimestamp(t0)},'
        '${markerPaintAssTimestamp(t1)},$kMarkerPaintStyleName,,0,0,0,,$body';
  }

  const textDialogue = '';

  final bands = <MarkerPaintBand>[];
  for (var i = 0; i < count; i++) {
    final word = placed[i];
    if (word == null || word.width <= 0) continue;
    final slot = slots[i];
    final wStart = slot.$1;
    final wEnd = slot.$2;
    if (wEnd <= wStart) continue;

    final growMs = math.max(1, (wEnd - wStart).round());
    bands.add(
      MarkerPaintBand(
        wordIndex: i,
        trail: false,
        startMs: wStart,
        endMs: wEnd,
        x: word.left,
        y: word.bandCenterY,
        widthPx: word.width,
        heightPx: word.bandHeight,
        dialogue: dialogue(
          0,
          wStart,
          wEnd,
          _bandBody(
            word: word,
            fontSize: fs,
            bandColorAss: bandColorAss,
            alphaTag: kMarkerPaintActiveAlpha,
            growMs: growMs,
          ),
        ),
      ),
    );

    if (frameEndMs - wEnd >= 20) {
      bands.add(
        MarkerPaintBand(
          wordIndex: i,
          trail: true,
          startMs: wEnd,
          endMs: frameEndMs,
          x: word.left,
          y: word.bandCenterY,
          widthPx: word.width,
          heightPx: word.bandHeight,
          dialogue: dialogue(
            0,
            wEnd,
            frameEndMs,
            _bandBody(
              word: word,
              fontSize: fs,
              bandColorAss: bandColorAss,
              alphaTag: kMarkerPaintTrailAlpha,
              growMs: null,
            ),
          ),
        ),
      );
    }
  }

  return MarkerPaintPlan(textDialogue: textDialogue, bands: bands);
}

String _bandBody({
  required _PlacedWord word,
  required int fontSize,
  required String bandColorAss,
  required String alphaTag,
  required int? growMs,
}) {
  final drawing = markerPaintDrawing(word.width, word.bandHeight, fontSize);
  final x = word.left.round();
  final y = word.bandCenterY.round();
  final fax = markerPaintFaxTag();
  final scale = growMs == null
      ? r'\fscx100'
      : '\\fscx0\\t(0,$growMs,\\fscx100)';
  return '{\\an4\\pos($x,$y)$fax$scale\\p1\\bord0\\shad0'
      '\\1c$bandColorAss$alphaTag\\3a&HFF&\\4a&HFF&}$drawing{\\p0}';
}
