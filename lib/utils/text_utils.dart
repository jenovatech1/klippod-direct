import 'dart:math' as math;

/// Layout & skala subtitle (Opus-style: baris pendek, font besar relatif frame).
class SubtitleCaptionLayout {
  /// Slider UI default (~60); render lebih kecil dari skala lama.
  static const double defaultUiFontSize = 56;

  /// Maks slider = default lama (58) — tidak bisa lebih besar dari itu.
  static const double maxUiFontSize = 58;

  static const double minUiFontSize = 40;

  /// Maks kata tampil sekali (font default) — ~2 baris.
  static const int maxWordsPerFrameDefault = 5;

  /// Maks kata per baris (font default), biasanya 3+2.
  static const int maxWordsPerLineDefault = 3;

  /// CJK: max karakter per frame / baris (tanpa spasi).
  static const int maxCjkCharsPerFrameDefault = 10;
  static const int maxCjkCharsPerLineDefault = 5;

  static const int longWordMinChars = 11;

  static bool isMostlyCjk(String text) {
    if (text.isEmpty) return false;
    var cjk = 0;
    var counted = 0;
    for (final r in text.runes) {
      if (r <= 0x20) continue;
      counted++;
      if (_isCjkRune(r)) cjk++;
    }
    return counted > 0 && cjk / counted >= 0.35;
  }

  static bool _isCjkRune(int r) =>
      (r >= 0x4E00 && r <= 0x9FFF) ||
      (r >= 0x3400 && r <= 0x4DBF) ||
      (r >= 0x3040 && r <= 0x30FF) ||
      (r >= 0xAC00 && r <= 0xD7AF);

  /// Maks kata dalam satu "frame" subtitle di layar.
  static int maxWordsPerFrame(double? uiFontSize) {
    if (uiFontSize == null) return maxWordsPerFrameDefault;
    if (uiFontSize >= maxUiFontSize) return 6;
    if (uiFontSize >= 54) return 5;
    if (uiFontSize <= 44) return 4;
    return maxWordsPerFrameDefault;
  }

  static int maxCjkCharsPerFrame(double? uiFontSize) {
    if (uiFontSize == null) return maxCjkCharsPerFrameDefault;
    if (uiFontSize >= maxUiFontSize) return 12;
    if (uiFontSize >= 54) return 10;
    return maxCjkCharsPerFrameDefault;
  }

  /// Maks kata per baris (selalu ≤ setengah frame, max 3).
  static int maxWordsPerLine(double? uiFontSize) {
    final frame = maxWordsPerFrame(uiFontSize);
    return math.min(3, (frame / 2).ceil().clamp(2, 3));
  }

  static int maxCjkCharsPerLine(double? uiFontSize) {
    final frame = maxCjkCharsPerFrame(uiFontSize);
    return math.min(6, (frame / 2).ceil().clamp(3, 6));
  }

  /// Batas kata per baris untuk baris yang sedang diisi.
  static int lineWordLimit(
    List<String> currentLine, {
    double? uiFontSize,
  }) {
    final cap = maxWordsPerLine(uiFontSize);
    if (currentLine.isEmpty) return cap;
    if (currentLine.any((w) => w.length >= longWordMinChars)) {
      return math.min(cap, 2);
    }
    return cap;
  }

  /// Fontsize ASS dari slider UI + tinggi output (libass PlayResY).
  static double normalizeSavedUiFontSize(double? raw) {
    final v = raw ?? defaultUiFontSize;
    if (v < minUiFontSize) {
      return (v * defaultUiFontSize / 42)
          .clamp(minUiFontSize, maxUiFontSize)
          .toDouble();
    }
    return v.clamp(minUiFontSize, maxUiFontSize);
  }

  static int assFontSize({
    required double uiFontSize,
    required int playResY,
    required bool isBasic,
  }) {
    final h = playResY > 0 ? playResY : 1920;
    final base =
        (uiFontSize * h * 0.038 / defaultUiFontSize).round();
    final neonBump = (h * 0.01).round();
    final fs = isBasic ? base : base + neonBump;
    return fs.clamp(28, (h * 0.068).round());
  }
}

class SubtitleSegmenter {
  /// Normalizes whitespace and internal newlines.
  static String normalizeCaptionText(String text) {
    return text
        .replaceAll('\n', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static List<String> _tokenize(String text) {
    final clean = normalizeCaptionText(text);
    if (clean.isEmpty) return const [];
    if (SubtitleCaptionLayout.isMostlyCjk(clean)) {
      return clean.runes.map((r) => String.fromCharCode(r)).toList();
    }
    return clean.split(' ').where((w) => w.isNotEmpty).toList();
  }

  /// Split text into caption chunks (max [maxLines] lines).
  static List<String> segment(
    String text, {
    int maxLines = 2,
    double? uiFontSize,
  }) {
    final frames = segmentFrames(
      text,
      maxLinesPerFrame: maxLines,
      uiFontSize: uiFontSize,
    );
    if (frames.isEmpty) return const [];
    return frames.first;
  }

  /// Tiap frame: max 2 baris, max kata/karakter per frame.
  static List<List<String>> segmentFrames(
    String text, {
    int maxLinesPerFrame = 2,
    double? uiFontSize,
  }) {
    final tokens = _tokenize(text);
    if (tokens.isEmpty) return const [];
    final cjk = SubtitleCaptionLayout.isMostlyCjk(text);
    final maxFrame = cjk
        ? SubtitleCaptionLayout.maxCjkCharsPerFrame(uiFontSize)
        : SubtitleCaptionLayout.maxWordsPerFrame(uiFontSize);
    final maxLine = cjk
        ? SubtitleCaptionLayout.maxCjkCharsPerLine(uiFontSize)
        : SubtitleCaptionLayout.maxWordsPerLine(uiFontSize);

    final frames = <List<String>>[];
    var lines = <String>[];
    var current = <String>[];

    int unitsInFrame() {
      var n = current.length;
      for (final ln in lines) {
        n += cjk ? ln.runes.length : ln.split(' ').length;
      }
      return n;
    }

    void flushLine() {
      if (current.isEmpty) return;
      lines.add(cjk ? current.join() : current.join(' '));
      current = <String>[];
    }

    void flushFrame() {
      flushLine();
      if (lines.isNotEmpty) {
        frames.add(List<String>.from(lines.take(maxLinesPerFrame)));
        lines = <String>[];
      }
    }

    for (final t in tokens) {
      if (current.isNotEmpty && current.length >= maxLine) {
        flushLine();
      }
      if (lines.length >= maxLinesPerFrame) {
        flushFrame();
      }
      if (unitsInFrame() >= maxFrame) {
        flushFrame();
      }
      current.add(t);
    }
    flushLine();
    if (lines.isNotEmpty) {
      frames.add(lines.take(maxLinesPerFrame).toList());
    }
    return frames;
  }

  /// Potong ke max [maxLines] baris dan max [maxWordsTotal] kata/karakter.
  static List<String> clampVisualLines(
    List<String> lines, {
    required int maxLines,
    required int maxWordsPerLine,
    required int maxWordsTotal,
  }) {
    final joined = lines.join(cjkJoinHint(lines) ? '' : ' ');
    final cjk = SubtitleCaptionLayout.isMostlyCjk(joined);
    final tokens = cjk
        ? joined.runes.map((r) => String.fromCharCode(r)).toList()
        : joined
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty)
              .toList();
    if (tokens.isEmpty) return const [];

    final taken = tokens.take(maxWordsTotal).toList();
    final out = <String>[];
    var current = <String>[];

    void flushLine() {
      if (current.isEmpty) return;
      out.add(cjk ? current.join() : current.join(' '));
      current = <String>[];
    }

    for (final t in taken) {
      if (current.length >= maxWordsPerLine) {
        flushLine();
        if (out.length >= maxLines) break;
      }
      if (out.length >= maxLines) break;
      current.add(t);
    }
    if (out.length < maxLines) flushLine();
    return out.take(maxLines).toList();
  }

  static bool cjkJoinHint(List<String> lines) {
    if (lines.isEmpty) return false;
    return SubtitleCaptionLayout.isMostlyCjk(lines.join());
  }

  static int _unitsInLines(List<String> lines, {required bool cjk}) {
    if (cjk) {
      var n = 0;
      for (final ln in lines) {
        n += ln.runes.length;
      }
      return n;
    }
    var n = 0;
    for (final ln in lines) {
      n += ln.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    }
    return n;
  }

  /// Frame yang sedang tampil (sama pecahan seperti export ASS).
  static ({List<String> lines, int localWordIndex}) visibleFrame({
    required String text,
    required int wordIndex,
    int maxLinesPerFrame = 2,
    double? uiFontSize,
  }) {
    final frames = segmentFrames(
      text,
      maxLinesPerFrame: maxLinesPerFrame,
      uiFontSize: uiFontSize,
    );
    if (frames.isEmpty) {
      return (lines: const <String>[], localWordIndex: 0);
    }
    final cjk = SubtitleCaptionLayout.isMostlyCjk(text);
    final idx = wordIndex < 0 ? 0 : wordIndex;
    var cursor = 0;
    for (var i = 0; i < frames.length; i++) {
      final lines = frames[i];
      final n = math.max(1, _unitsInLines(lines, cjk: cjk));
      final last = i == frames.length - 1;
      if (idx < cursor + n || last) {
        return (
          lines: lines,
          localWordIndex: (idx - cursor).clamp(0, n - 1),
        );
      }
      cursor += n;
    }
    final last = frames.last;
    final n = math.max(1, _unitsInLines(last, cjk: cjk));
    return (lines: last, localWordIndex: n - 1);
  }
}
