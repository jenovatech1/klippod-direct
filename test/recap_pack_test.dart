import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/pack_visual_service.dart';
import 'package:klippod/services/recap_pack.dart';
import 'package:klippod/services/silence_trim.dart';

void main() {
  test('pack recap merges highlights into one packed clip', () {
    final clips = [
      const ClipSegment(
        index: 0,
        start: Duration(seconds: 10),
        end: Duration(seconds: 28),
        caption: 'Hook A',
        hookScore: 90,
      ),
      const ClipSegment(
        index: 1,
        start: Duration(seconds: 80),
        end: Duration(seconds: 100),
        caption: 'Hook B',
        hookScore: 80,
      ),
      const ClipSegment(
        index: 2,
        start: Duration(seconds: 12),
        end: Duration(seconds: 30),
        caption: 'Overlap',
        hookScore: 40,
      ),
    ];
    final packed = packRecapClip(
      clips,
      minSec: 30,
      maxSec: 90,
      idealSec: 50,
    );
    expect(packed, isNotNull);
    expect(packed!.scenes.length, greaterThanOrEqualTo(2));
    expect(packed.packedDuration.inSeconds, greaterThan(20));
    expect(packed.hookText, contains('Highlight Recap'));
  });

  test('silence keep intervals skip tiny gaps', () {
    final cues = [
      const SubtitleCue(
        start: Duration.zero,
        end: Duration(seconds: 2),
        text: 'halo',
      ),
      const SubtitleCue(
        start: Duration(milliseconds: 2400),
        end: Duration(seconds: 4),
        text: 'dunia',
      ),
      const SubtitleCue(
        start: Duration(seconds: 8),
        end: Duration(seconds: 10),
        text: 'payoff',
      ),
    ];
    final keep = buildSilenceKeepIntervals(cues: cues, durationSec: 12);
    expect(keep, isNotNull);
    expect(keep!.length, 2);
  });

  test('pack visual picks a matching graphic from spoken text', () {
    final slots = planPackVisualSlots(
      durationSec: 40,
      segments: [
        (start: 8, end: 14, text: 'investasi saham naik'),
        (start: 20, end: 26, text: 'target persen'),
      ],
    );
    expect(slots, isNotEmpty);
    expect(slots.first.pack.id, isNotEmpty);
  });
}
