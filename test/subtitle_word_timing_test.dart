import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';

void main() {
  test('clips and rebases imported word timestamps', () {
    const words = [
      SubtitleWordTiming(
        word: 'sebelum',
        start: Duration(milliseconds: 900),
        end: Duration(milliseconds: 1100),
      ),
      SubtitleWordTiming(
        word: 'halo',
        start: Duration(milliseconds: 1200),
        end: Duration(milliseconds: 1500),
      ),
      SubtitleWordTiming(
        word: 'dunia',
        start: Duration(milliseconds: 1600),
        end: Duration(milliseconds: 2000),
      ),
    ];

    final clipped = SubtitleCue.wordTimingsInWindow(
      words,
      const Duration(milliseconds: 1000),
      const Duration(milliseconds: 1800),
      rebaseToZeroFrom: const Duration(milliseconds: 1000),
    );

    expect(clipped, hasLength(3));
    expect(clipped!.first.start, Duration.zero);
    expect(clipped[1].start, const Duration(milliseconds: 200));
    expect(clipped.last.end, const Duration(milliseconds: 800));
  });

  test('moves and resizes cue without dropping word timings', () {
    const cue = SubtitleCue(
      start: Duration(seconds: 1),
      end: Duration(seconds: 3),
      text: 'halo dunia',
      wordTimings: [
        SubtitleWordTiming(
          word: 'halo',
          start: Duration(seconds: 1),
          end: Duration(seconds: 2),
        ),
        SubtitleWordTiming(
          word: 'dunia',
          start: Duration(seconds: 2),
          end: Duration(seconds: 3),
        ),
      ],
    );

    final moved = cue.movedBy(const Duration(milliseconds: 500));
    expect(moved.start, const Duration(milliseconds: 1500));
    expect(moved.wordTimings!.first.start, const Duration(milliseconds: 1500));

    final resized = moved.resized(
      const Duration(seconds: 2),
      const Duration(seconds: 6),
    );
    expect(resized.wordTimings, hasLength(2));
    expect(resized.wordTimings!.first.end, const Duration(seconds: 4));
    expect(resized.wordTimings!.last.start, const Duration(seconds: 4));
  });

  test('splits on a word boundary and merges losslessly', () {
    const cue = SubtitleCue(
      start: Duration.zero,
      end: Duration(seconds: 3),
      text: 'satu dua tiga',
      wordTimings: [
        SubtitleWordTiming(
          word: 'satu',
          start: Duration.zero,
          end: Duration(milliseconds: 800),
        ),
        SubtitleWordTiming(
          word: 'dua',
          start: Duration(seconds: 1),
          end: Duration(milliseconds: 1800),
        ),
        SubtitleWordTiming(
          word: 'tiga',
          start: Duration(seconds: 2),
          end: Duration(seconds: 3),
        ),
      ],
    );

    final split = cue.splitAtWord(2);
    expect(split, hasLength(2));
    expect(split.first.text, 'satu dua');
    expect(split.last.text, 'tiga');
    expect(split.first.wordTimings, hasLength(2));
    expect(split.last.wordTimings, hasLength(1));
    expect(split.first.end, split.last.start);
    expect(split.first.wordTimings!.last.end <= split.first.end, isTrue);
    expect(split.last.wordTimings!.first.start >= split.last.start, isTrue);

    final merged = split.first.mergedWith(split.last);
    expect(merged.text, 'satu dua tiga');
    expect(merged.wordTimings, hasLength(3));
    expect(merged.start, cue.start);
    expect(merged.end, cue.end);
  });

  test('normalizes order, overlap, empty text, and maximum duration', () {
    final normalized = SubtitleCue.normalizeList(const [
      SubtitleCue(
        start: Duration(milliseconds: 900),
        end: Duration(milliseconds: 1400),
        text: 'kedua',
      ),
      SubtitleCue(
        start: Duration(milliseconds: 100),
        end: Duration(seconds: 1),
        text: 'pertama',
      ),
      SubtitleCue(start: Duration.zero, end: Duration(seconds: 1), text: '   '),
      SubtitleCue(
        start: Duration(milliseconds: 1950),
        end: Duration(seconds: 3),
        text: 'terlalu jauh',
      ),
    ], maxDuration: const Duration(seconds: 2));

    expect(normalized.map((cue) => cue.text), ['pertama', 'kedua']);
    expect(normalized[1].start, normalized[0].end);
    expect(normalized[1].end, const Duration(milliseconds: 1400));
  });

  test('edited text keeps timings when word count is unchanged', () {
    const cue = SubtitleCue(
      start: Duration.zero,
      end: Duration(seconds: 2),
      text: 'halo dunia',
      wordTimings: [
        SubtitleWordTiming(
          word: 'halo',
          start: Duration.zero,
          end: Duration(seconds: 1),
        ),
        SubtitleWordTiming(
          word: 'dunia',
          start: Duration(seconds: 1),
          end: Duration(seconds: 2),
        ),
      ],
    );

    final edited = cue.withEditedText('hai semua');
    expect(edited.wordTimings!.map((word) => word.word), ['hai', 'semua']);
    expect(edited.wordTimings!.last.end, const Duration(seconds: 2));
  });
}
