import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/subtitle_hop_bounce.dart';

void main() {
  HopBouncePlan sample() {
    return planHopBounce(
      assWords: ['KATA', 'AKTIF'],
      measureWords: ['KATA', 'AKTIF'],
      lineBreakIdx: 0,
      slots: [(0, 500), (500, 1000)],
      frameStartMs: 0,
      frameEndMs: 1000,
      playResX: 1080,
      playResY: 1920,
      marginV: 180,
      lineStep: 70,
      fontSize: 54,
      multiLine: false,
      textColorAss: '&H00FFFFFF&',
      outlineColorAss: '&H00000000&',
      outlineWidth: 3,
    );
  }

  test('hop-bounce preset id matches desktop', () {
    final spec = subtitlePresetById('hop-bounce');
    expect(spec.id, 'hop-bounce');
    expect(spec.title, 'Hop Bounce');
    expect(spec.style.captionStyle, SubtitleCaptionStyle.hopBounce);
    expect(spec.style.fontKey, SubtitleFontKey.anton);
    expect(spec.style.caseTransform, SubtitleCaseTransform.upper);
    expect(spec.style.textColor, spec.style.activeTextColor);
  });

  test('pose hops up then squashes on landing', () {
    final up = hopBouncePose(0.28);
    expect(up.dyEm, lessThan(0));
    expect(up.scaleY, greaterThan(1));
    expect(up.scaleX, lessThan(1));

    final land = hopBouncePose(0.58);
    expect(land.dyEm, greaterThan(0));
    expect(land.scaleX, closeTo(1.08, 0.001));
    expect(land.scaleY, closeTo(0.88, 0.001));

    final rest = hopBouncePose(1);
    expect(rest.dyEm, 0);
    expect(rest.scaleX, 1);
    expect(rest.scaleY, 1);
  });

  test('active word moves up then back with landing squash', () {
    final plan = sample();
    final anchor = hopBounceAnchorY(
      playResY: 1920,
      marginV: 180,
      lineStep: 70,
      multiLine: false,
      lineIndex: 0,
    );
    final active = plan.events.where((e) => e.wordIndex == 0 && e.active);
    final up = active.firstWhere((e) => e.phase == 'hopUp');
    final land = active.firstWhere((e) => e.phase == 'land');
    final settle = active.firstWhere((e) => e.phase == 'settle');

    expect(up.y1, closeTo(anchor, 0.6));
    expect(up.y2, lessThan(up.y1));
    expect(up.moves, isTrue);

    expect(land.y2, greaterThan(land.y1));
    expect(land.y2, greaterThan(anchor));
    expect(land.dialogue, contains(r'\fscx108'));
    expect(land.dialogue, contains(r'\fscy88'));
    expect(land.dialogue, contains(r'\t('));

    expect(settle.y2, closeTo(anchor, 0.6));
    expect(settle.moves, isTrue);

    final other = plan.events.where((e) => e.wordIndex == 1 && !e.active);
    expect(other, isNotEmpty);
    for (final event in other) {
      expect(event.moves, isFalse);
      expect(event.dialogue, contains(r'\pos('));
      expect(event.y1, closeTo(anchor, 0.6));
      expect(event.y2, event.y1);
    }

    final joined = plan.dialogues.join('\n');
    expect(joined, contains('HopBounce'));
    expect(joined.contains(r'\k'), isFalse);
    expect(joined.contains(r'\p1'), isFalse);
    expect(joined.contains(r'\clip'), isFalse);
    expect(joined.contains(r'\u'), isFalse);

    // One word per Dialogue — never the multi-\pos glued-text bug.
    for (final event in plan.events) {
      final body = event.dialogue.split(',,').last;
      final posCount = RegExp(r'\\(?:pos|move)\(').allMatches(body).length;
      expect(posCount, 1, reason: event.dialogue);
      expect(body.contains('KATAAKTIF'), isFalse);
      final hasKata = body.contains('KATA');
      final hasAktif = body.contains('AKTIF');
      expect(hasKata && hasAktif, isFalse, reason: event.dialogue);
    }
  });

  test('baseline copy does not sit under the hop', () {
    final plan = sample();
    bool overlaps(HopBounceEvent a, HopBounceEvent b) =>
        a.startMs < b.endMs && b.startMs < a.endMs;

    for (final word in [0, 1]) {
      final hopping = plan.events.where((e) => e.wordIndex == word && e.active);
      final resting = plan.events.where(
        (e) => e.wordIndex == word && !e.active,
      );
      for (final hop in hopping) {
        for (final rest in resting) {
          expect(overlaps(hop, rest), isFalse, reason: '${hop.phase} overlaps');
        }
      }
    }

    final upcoming = plan.events.firstWhere(
      (e) => e.wordIndex == 1 && e.phase == 'baseline' && e.startMs == 0,
    );
    expect(upcoming.dialogue, contains(kHopBounceUpcomingAlpha));

    final spoken = plan.events.firstWhere(
      (e) => e.wordIndex == 0 && e.phase == 'baseline',
    );
    expect(spoken.startMs, 500);
    expect(spoken.dialogue, contains(kHopBounceSpokenAlpha));
    expect(spoken.dialogue, contains(r'\fscx100\fscy100'));
  });

  test('second line sits lower than the first', () {
    final plan = planHopBounce(
      assWords: ['SATU', 'DUA', 'TIGA'],
      measureWords: ['SATU', 'DUA', 'TIGA'],
      lineBreakIdx: 2,
      slots: [(0, 300), (300, 600), (600, 900)],
      frameStartMs: 0,
      frameEndMs: 900,
      playResX: 1080,
      playResY: 1920,
      marginV: 180,
      lineStep: 70,
      fontSize: 54,
      multiLine: true,
      textColorAss: '&H00FFFFFF&',
      outlineColorAss: '&H00000000&',
      outlineWidth: 3,
    );
    final top = plan.events.firstWhere((e) => e.wordIndex == 0);
    final bottom = plan.events.firstWhere((e) => e.wordIndex == 2);
    expect(bottom.y1, greaterThan(top.y1));
  });
}
