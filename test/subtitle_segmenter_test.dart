import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/utils/text_utils.dart';

void main() {
  test('visibleFrame advances past the first 2-line chunk', () {
    const text = 'satu dua tiga empat lima enam tujuh delapan';
    final first = SubtitleSegmenter.visibleFrame(text: text, wordIndex: 0);
    final later = SubtitleSegmenter.visibleFrame(text: text, wordIndex: 6);

    expect(first.lines, isNotEmpty);
    expect(first.lines.join(' '), isNot(later.lines.join(' ')));
    expect(first.localWordIndex, 0);
    expect(later.localWordIndex, greaterThanOrEqualTo(0));
  });

  test('visibleFrame pins local index inside the current chunk', () {
    const text = 'alpha beta gamma delta epsilon';
    final frame = SubtitleSegmenter.visibleFrame(text: text, wordIndex: 2);
    final units = frame.lines
        .join(' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .length;
    expect(frame.localWordIndex, lessThan(units));
  });
}
