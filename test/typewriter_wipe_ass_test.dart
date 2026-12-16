import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/subtitle_typewriter_wipe.dart';

void main() {
  String bodyFor({
    required List<TypewriterGlyph> glyphs,
    required int revealed,
    bool caretVisible = true,
  }) {
    return typewriterWipeDialogueBody(
      glyphs: glyphs,
      revealedCount: revealed,
      caretVisible: caretVisible,
      caretColor: '&H00FFFFFF',
    );
  }

  test('typewriter-wipe preset id matches desktop', () {
    final spec = subtitlePresetById('typewriter-wipe');
    expect(spec.id, 'typewriter-wipe');
    expect(spec.title, 'Typewriter Wipe');
    expect(spec.style.captionStyle, SubtitleCaptionStyle.typewriterWipe);
    expect(spec.style.fontKey, SubtitleFontKey.montserrat);
  });

  test('caret follows the wipe and hidden chars stay in layout', () {
    final glyphs = typewriterGlyphsFromLines(['Hello']);
    final body = bodyFor(glyphs: glyphs, revealed: 2);

    final caretAt = body.indexOf(r'\p1');
    final hiddenAt = body.indexOf(r'\alpha&HFF&');
    expect(caretAt, greaterThanOrEqualTo(0));
    expect(hiddenAt, greaterThan(caretAt));
    expect(body, contains(r'\rTypewriter'));
    expect(
      body.indexOf(typewriterCaretDrawing(cap: true)),
      greaterThan(caretAt - 1),
    );

    final beforeCaret = body.split(r'\p1').first;
    final afterCaret = body.split(r'\p1').last;
    expect(beforeCaret, contains('He'));
    expect(beforeCaret.contains('llo'), isFalse);
    expect(afterCaret, contains('llo'));
    expect(afterCaret.contains(r'\alpha&HFF&'), isTrue);
  });

  test('mobile words path keeps spaces between tokens', () {
    final plan = planTypewriterWipe(
      words: ['Halo', 'dunia'],
      wordSlots: [(0, 200), (200, 400)],
      windowStartMs: 0,
      windowEndMs: 400,
      lineBreakIdx: 0,
    );
    expect(plan.glyphs.any((g) => g.isSpace), isTrue);
    final full = bodyFor(glyphs: plan.glyphs, revealed: plan.glyphs.length);
    expect(full, contains('Halo dunia'));
  });

  test('caret is not parked at the end while earlier text is hidden', () {
    final plan = planTypewriterWipe(
      lines: ['Hi', 'Yo'],
      words: ['Hi', 'Yo'],
      wordSlots: [(0, 200), (200, 400)],
      windowStartMs: 0,
      windowEndMs: 400,
    );

    final midLine = plan.steps.where((s) => s.revealedCount == 2);
    expect(midLine, isNotEmpty);
    final partial = bodyFor(
      glyphs: plan.glyphs,
      revealed: midLine.first.revealedCount,
    );
    expect(partial.indexOf(r'\p1'), lessThan(partial.indexOf(r'\N')));
    expect(partial.split(r'\p1').first.contains('Yo'), isFalse);

    final onSecondLine = plan.steps.where((s) => s.revealedCount == 4);
    expect(onSecondLine, isNotEmpty);
    final second = bodyFor(
      glyphs: plan.glyphs,
      revealed: onSecondLine.first.revealedCount,
    );
    expect(second.indexOf(r'\N'), lessThan(second.indexOf(r'\p1')));
    final after = second.split(r'\p1').last;
    expect(after.contains('o'), isTrue);
    expect(after.startsWith('o'), isFalse);
  });

  test('one word wipes character by character', () {
    final plan = planTypewriterWipe(
      lines: ['Hi'],
      words: ['Hi'],
      wordSlots: [(0, 200)],
      windowStartMs: 0,
      windowEndMs: 200,
    );
    final counts = plan.steps.map((s) => s.revealedCount).toList();
    expect(counts, containsAll([1, 2]));
    expect(counts.first, lessThan(counts.last));
  });

  test('long hold blinks the caret without dropping it from layout', () {
    final slices = typewriterCaretSlices(startMs: 0, endMs: 1200, originMs: 0);
    expect(slices.any((s) => s.caretVisible), isTrue);
    expect(slices.any((s) => !s.caretVisible), isTrue);

    final glyphs = typewriterGlyphsFromLines(['Ab']);
    final off = bodyFor(glyphs: glyphs, revealed: 1, caretVisible: false);
    expect(off, contains(typewriterCaretDrawing(cap: true)));
    expect(off, contains(r'\1a&HFF&'));
    final hiddenAt = off.indexOf(r'\alpha&HFF&');
    expect(off.indexOf(r'\p1'), lessThan(hiddenAt));
    expect(off.substring(hiddenAt), endsWith('b'));
    expect(off.indexOf('A'), lessThan(off.indexOf(r'\p1')));
  });
}
