import 'dart:math' as math;

/// Typewriter Wipe ASS contract (desktop `typewriter-wipe`).
///
/// The full line stays in layout. Unrevealed glyphs are transparent.
/// The caret is an inline `\p1` drawing placed *after the revealed prefix*
/// and *before* that transparent tail, so it rides the wipe instead of
/// sitting at the end of the reserved line.

class TypewriterGlyph {
  final String assText;
  final bool isLineBreak;
  final bool isSpace;

  const TypewriterGlyph({
    required this.assText,
    this.isLineBreak = false,
    this.isSpace = false,
  });
}

class TypewriterRevealStep {
  final double startMs;
  final double endMs;
  final int revealedCount;

  const TypewriterRevealStep({
    required this.startMs,
    required this.endMs,
    required this.revealedCount,
  });
}

/// libass scales `\p1` coordinates by `fontSize / 64`.
/// y=0 is the top of the x-height; positive Y goes down to the baseline.
/// A negative top shifts the whole bar up, so the path stays all-positive.
/// Cap height 700 and x-height 547 are Montserrat units inside the win box.
String typewriterCaretDrawing({required bool cap}) {
  const winBox = 1109 + 453;
  final y1 = (cap ? 700 : 547) / winBox * 64;
  final w = 70 / winBox * 64;
  String n(double v) => v.toStringAsFixed(2);
  return 'm 0 0 l ${n(w)} 0 ${n(w)} ${n(y1)} 0 ${n(y1)}';
}

bool typewriterLineHasCap(List<TypewriterGlyph> glyphs) {
  for (final glyph in glyphs) {
    if (glyph.isLineBreak || glyph.isSpace || glyph.assText.isEmpty) continue;
    final code = glyph.assText.codeUnitAt(0);
    if (code >= 0x41 && code <= 0x5A) return true;
  }
  return false;
}

const double kTypewriterCaretOnMs = 460;
const double kTypewriterCaretOffMs = 280;

String escapeAssDialogueText(String text) {
  return text
      .replaceAll('\\', r'\\')
      .replaceAll('{', r'\{')
      .replaceAll('}', r'\}');
}

List<TypewriterGlyph> typewriterGlyphsFromLines(List<String> lines) {
  final glyphs = <TypewriterGlyph>[];
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) {
      glyphs.add(const TypewriterGlyph(assText: '', isLineBreak: true));
    }
    for (final rune in lines[i].runes) {
      final ch = String.fromCharCode(rune);
      final space = ch.trim().isEmpty;
      glyphs.add(
        TypewriterGlyph(
          assText: space ? ' ' : escapeAssDialogueText(ch),
          isSpace: space,
        ),
      );
    }
  }
  return glyphs;
}

/// Build glyphs from the same mobile tokens as karaoke (`displayWs` + `sep`).
List<TypewriterGlyph> typewriterGlyphsFromWords({
  required List<String> words,
  required int lineBreakIdx,
  bool alreadyEscaped = false,
}) {
  final glyphs = <TypewriterGlyph>[];
  for (var i = 0; i < words.length; i++) {
    if (i > 0) {
      if (lineBreakIdx > 0 && i == lineBreakIdx) {
        glyphs.add(const TypewriterGlyph(assText: '', isLineBreak: true));
      } else {
        glyphs.add(const TypewriterGlyph(assText: ' ', isSpace: true));
      }
    }
    final raw = words[i];
    if (raw.isEmpty) continue;
    final text = alreadyEscaped ? raw : escapeAssDialogueText(raw);
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      glyphs.add(TypewriterGlyph(assText: ch, isSpace: false));
    }
  }
  return glyphs;
}

({List<TypewriterGlyph> glyphs, List<TypewriterRevealStep> steps})
planTypewriterWipe({
  List<String>? lines,
  required List<String> words,
  required List<(double, double)> wordSlots,
  required double windowStartMs,
  required double windowEndMs,
  int lineBreakIdx = 0,
  bool wordsAlreadyEscaped = false,
}) {
  final glyphs = lines != null && lines.isNotEmpty
      ? typewriterGlyphsFromLines(lines)
      : typewriterGlyphsFromWords(
          words: words,
          lineBreakIdx: lineBreakIdx,
          alreadyEscaped: wordsAlreadyEscaped,
        );
  if (glyphs.isEmpty || windowEndMs <= windowStartMs) {
    return (glyphs: glyphs, steps: const <TypewriterRevealStep>[]);
  }

  final marks = <(double, int)>[(windowStartMs, 0)];
  var gi = 0;
  final limit = math.min(words.length, wordSlots.length);
  for (var wi = 0; wi < limit; wi++) {
    // Reveal the leading space / line break just before this word.
    while (gi < glyphs.length &&
        (glyphs[gi].isLineBreak || glyphs[gi].isSpace)) {
      marks.add((wordSlots[wi].$1, gi + 1));
      gi++;
    }
    final runes = words[wi].runes.toList();
    if (runes.isEmpty) continue;
    final slotStart = wordSlots[wi].$1;
    final slotEnd = wordSlots[wi].$2;
    final span = math.max(1.0, slotEnd - slotStart);
    final slice = span / runes.length;
    for (var r = 0; r < runes.length; r++) {
      if (gi >= glyphs.length) break;
      marks.add((slotStart + slice * r, gi + 1));
      gi++;
    }
  }
  if (gi < glyphs.length) {
    final leftover = glyphs.length - gi;
    final tailStart = marks.last.$1;
    final tailSpan = math.max(1.0, windowEndMs - tailStart);
    final slice = tailSpan / (leftover + 1);
    for (var k = 0; k < leftover; k++) {
      marks.add((tailStart + slice * (k + 1), gi + 1 + k));
    }
  }

  marks.sort((a, b) {
    final byTime = a.$1.compareTo(b.$1);
    if (byTime != 0) return byTime;
    return a.$2.compareTo(b.$2);
  });

  final compact = <(double, int)>[];
  for (final mark in marks) {
    final t = mark.$1.clamp(windowStartMs, windowEndMs);
    if (compact.isNotEmpty && (t - compact.last.$1).abs() < 0.5) {
      if (mark.$2 > compact.last.$2) {
        compact[compact.length - 1] = (t, mark.$2);
      }
      continue;
    }
    compact.add((t, mark.$2));
  }

  final steps = <TypewriterRevealStep>[];
  for (var i = 0; i < compact.length; i++) {
    final t0 = compact[i].$1;
    final t1 = (i + 1 < compact.length ? compact[i + 1].$1 : windowEndMs).clamp(
      windowStartMs,
      windowEndMs,
    );
    if (t1 - t0 < 1) continue;
    steps.add(
      TypewriterRevealStep(
        startMs: t0,
        endMs: t1,
        revealedCount: compact[i].$2.clamp(0, glyphs.length),
      ),
    );
  }
  if (steps.isEmpty) {
    steps.add(
      TypewriterRevealStep(
        startMs: windowStartMs,
        endMs: windowEndMs,
        revealedCount: glyphs.length,
      ),
    );
  }
  return (glyphs: glyphs, steps: steps);
}

/// Short typing slices keep the caret lit. Longer holds blink 460/280 ms
/// on a clock anchored at [originMs] so the phase doesn't reset per glyph.
List<({double startMs, double endMs, bool caretVisible})>
typewriterCaretSlices({
  required double startMs,
  required double endMs,
  required double originMs,
}) {
  if (endMs - startMs < 1) return const [];
  if (endMs - startMs < 90) {
    return [(startMs: startMs, endMs: endMs, caretVisible: true)];
  }
  const period = kTypewriterCaretOnMs + kTypewriterCaretOffMs;
  final out = <({double startMs, double endMs, bool caretVisible})>[];
  var t = startMs;
  var guard = 0;
  while (t < endMs - 0.5 && guard < 64) {
    guard++;
    var phase = (t - originMs) % period;
    if (phase < 0) phase += period;
    final visible = phase < kTypewriterCaretOnMs;
    final remain = visible ? kTypewriterCaretOnMs - phase : period - phase;
    final next = math.min(endMs, t + math.max(1.0, remain));
    out.add((startMs: t, endMs: next, caretVisible: visible));
    if (next <= t) break;
    t = next;
  }
  return out;
}

String _glyphsAss(List<TypewriterGlyph> glyphs, int from, int to) {
  final sb = StringBuffer();
  final end = math.min(to, glyphs.length);
  for (var i = math.max(0, from); i < end; i++) {
    final glyph = glyphs[i];
    sb.write(glyph.isLineBreak ? r'\N' : glyph.assText);
  }
  return sb.toString();
}

String typewriterWipeDialogueBody({
  required List<TypewriterGlyph> glyphs,
  required int revealedCount,
  required bool caretVisible,
  required String caretColor,
}) {
  final n = revealedCount.clamp(0, glyphs.length);
  final shown = _glyphsAss(glyphs, 0, n);
  final hidden = _glyphsAss(glyphs, n, glyphs.length);
  final caretAlpha = caretVisible ? r'\1a&H00&' : r'\1a&HFF&';
  final caretPath = typewriterCaretDrawing(cap: typewriterLineHasCap(glyphs));
  // \rTypewriter resets drawing tags so they do not leak onto following glyphs.
  final caret =
      '{\\rTypewriter$caretAlpha\\bord0\\shad0\\p1\\1c$caretColor\\3a&HFF&\\4a&HFF&}'
      '$caretPath{\\p0}';
  if (hidden.isEmpty) {
    return '{\\rTypewriter}$shown$caret';
  }
  return '{\\rTypewriter}$shown$caret'
      '{\\rTypewriter\\alpha&HFF&\\1a&HFF&\\3a&HFF&\\4a&HFF&}$hidden';
}

/// Rune count through the end of [activeWordIndex] in [text].
/// Spaces and line breaks before that word are included; the tail is not.
int typewriterRevealedRunesThroughWord(String text, int activeWordIndex) {
  if (text.isEmpty) return 0;
  final words = text
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return text.runes.length;
  final idx = activeWordIndex.clamp(0, words.length - 1);
  var from = 0;
  var end = 0;
  for (var i = 0; i <= idx; i++) {
    final at = text.indexOf(words[i], from);
    if (at < 0) return text.runes.length;
    end = at + words[i].length;
    from = end;
  }
  return text.substring(0, end).runes.length;
}
