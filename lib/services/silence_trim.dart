import '../models/clip_models.dart';
import '../models/clip_scene.dart';

class TimeInterval {
  final double start;
  final double end;

  const TimeInterval(this.start, this.end);

  double get duration => end - start;
}

/// Keep-interval dari cue subtitle (port desktop buildSilenceKeepIntervals).
List<TimeInterval>? buildSilenceKeepIntervals({
  required List<SubtitleCue> cues,
  required double durationSec,
  double minGapSec = 0.75,
}) {
  if (durationSec <= 1.2 || cues.isEmpty) return null;
  final raw =
      cues
          .map(
            (c) => TimeInterval(
              (c.start.inMilliseconds / 1000.0).clamp(0.0, durationSec),
              (c.end.inMilliseconds / 1000.0).clamp(0.0, durationSec),
            ),
          )
          .where((s) => s.end > s.start + 0.02)
          .toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  if (raw.isEmpty) return null;

  const prePad = 0.08;
  const postPad = 0.05;
  final padded = [
    for (final s in raw)
      TimeInterval(
        (s.start - prePad).clamp(0.0, durationSec),
        (s.end + postPad).clamp(0.0, durationSec),
      ),
  ];

  final merged = <TimeInterval>[];
  for (final s in padded) {
    if (merged.isEmpty) {
      merged.add(s);
      continue;
    }
    final last = merged.last;
    if (s.start <= last.end + 0.03) {
      merged[merged.length - 1] = TimeInterval(
        last.start,
        s.end > last.end ? s.end : last.end,
      );
    } else {
      merged.add(s);
    }
  }

  final keep = <TimeInterval>[];
  for (final s in merged) {
    if (keep.isEmpty) {
      keep.add(s);
      continue;
    }
    final last = keep.last;
    final gap = s.start - last.end;
    if (gap < minGapSec) {
      keep[keep.length - 1] = TimeInterval(
        last.start,
        s.end > last.end ? s.end : last.end,
      );
    } else {
      keep.add(s);
    }
  }

  if (keep.length > 24) return null;
  if (keep.length == 1 &&
      keep.first.start <= 0.05 &&
      keep.first.end >= durationSec - 0.05) {
    return null;
  }
  return keep;
}

List<ClipScene> scenesFromIntervals(
  List<TimeInterval> intervals, {
  Duration sourceOffset = Duration.zero,
}) {
  return [
    for (var i = 0; i < intervals.length; i++)
      ClipScene(
        id: 'keep-$i',
        sourceStart:
            sourceOffset +
            Duration(milliseconds: (intervals[i].start * 1000).round()),
        sourceEnd:
            sourceOffset +
            Duration(milliseconds: (intervals[i].end * 1000).round()),
      ),
  ];
}

/// Keep source coordinates when cutting a timeline that already joins scenes.
List<ClipScene> trimScenesByIntervals(
  List<ClipScene> scenes,
  List<TimeInterval> intervals,
) {
  final result = <ClipScene>[];
  for (final interval in intervals) {
    final keepStart = Duration(milliseconds: (interval.start * 1000).round());
    final keepEnd = Duration(milliseconds: (interval.end * 1000).round());
    var cursor = Duration.zero;
    for (final scene in scenes) {
      final sceneEnd = cursor + scene.duration;
      final start = keepStart > cursor ? keepStart : cursor;
      final end = keepEnd < sceneEnd ? keepEnd : sceneEnd;
      if (end > start) {
        result.add(
          ClipScene(
            id: 'keep-${result.length}',
            sourceStart: scene.sourceStart + start - cursor,
            sourceEnd: scene.sourceStart + end - cursor,
          ),
        );
      }
      cursor = sceneEnd;
    }
  }
  return result;
}

double remapTimeByIntervals(double t, List<TimeInterval> intervals) {
  final tt = t.isFinite ? (t < 0 ? 0.0 : t) : 0.0;
  var cursor = 0.0;
  for (final seg in intervals) {
    final len = seg.duration < 0 ? 0.0 : seg.duration;
    if (tt < seg.start) return cursor;
    if (tt <= seg.end) return cursor + (tt - seg.start);
    cursor += len;
  }
  return cursor;
}

List<SubtitleCue> remapCuesByIntervals(
  List<SubtitleCue> cues,
  List<TimeInterval> intervals,
) {
  if (intervals.isEmpty) return cues;
  final out = <SubtitleCue>[];
  for (final cue in cues) {
    final start = remapTimeByIntervals(
      cue.start.inMilliseconds / 1000.0,
      intervals,
    );
    final end = remapTimeByIntervals(
      cue.end.inMilliseconds / 1000.0,
      intervals,
    );
    if (end <= start + 0.04) continue;
    List<SubtitleWordTiming>? words;
    final srcWords = cue.wordTimings;
    if (srcWords != null && srcWords.isNotEmpty) {
      words = [
        for (final w in srcWords)
          SubtitleWordTiming(
            word: w.word,
            start: Duration(
              milliseconds:
                  (remapTimeByIntervals(
                            w.start.inMilliseconds / 1000.0,
                            intervals,
                          ) *
                          1000)
                      .round(),
            ),
            end: Duration(
              milliseconds:
                  (remapTimeByIntervals(
                            w.end.inMilliseconds / 1000.0,
                            intervals,
                          ) *
                          1000)
                      .round(),
            ),
          ),
      ];
    }
    out.add(
      SubtitleCue(
        start: Duration(milliseconds: (start * 1000).round()),
        end: Duration(milliseconds: (end * 1000).round()),
        text: cue.text,
        wordTimings: words,
      ),
    );
  }
  return out;
}

List<TimeInterval> intervalsFromScenes(List<ClipScene> scenes) {
  return [
    for (final s in scenes)
      TimeInterval(
        s.sourceStart.inMilliseconds / 1000.0,
        s.sourceEnd.inMilliseconds / 1000.0,
      ),
  ];
}
