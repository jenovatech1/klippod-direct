import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/silence_trim.dart';

void main() {
  test(
    'source intervals include clip offset while cue times remain relative',
    () {
      const cues = [
        SubtitleCue(
          start: Duration(seconds: 1),
          end: Duration(seconds: 3),
          text: 'first',
        ),
        SubtitleCue(
          start: Duration(seconds: 5),
          end: Duration(seconds: 8),
          text: 'second',
        ),
      ];
      final keep = buildSilenceKeepIntervals(cues: cues, durationSec: 30)!;
      final sourceScenes = scenesFromIntervals(
        keep,
        sourceOffset: const Duration(seconds: 60),
      );
      final composedScenes = scenesFromIntervals(keep);
      expect(sourceScenes.first.sourceStart.inMilliseconds, 60920);
      expect(sourceScenes.last.sourceEnd.inMilliseconds, 68050);
      expect(composedScenes.first.sourceStart.inMilliseconds, 920);
      expect(sourceScenes.first.duration, composedScenes.first.duration);
      final remapped = remapCuesByIntervals(cues, keep);
      expect(remapped.first.start.inMilliseconds, 80);
      expect(remapped.last.end.inMilliseconds, 5210);
      expect(remapped.last.text, 'second');
    },
  );
}
