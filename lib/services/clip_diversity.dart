import '../models/clip_models.dart';

class DiverseClip {
  final Duration start;
  final Duration end;
  final double score;

  const DiverseClip({
    required this.start,
    required this.end,
    required this.score,
  });
}

typedef ScoredClip = ({Duration start, Duration end, double score});

List<T> pickDiverseNonOverlappingClips<T>(
  List<T> clips, {
  required int maxCount,
  double maxOverlapFrac = 0.35,
}) {
  if (maxCount <= 0 || clips.isEmpty) return <T>[];
  final overlapLimit = maxOverlapFrac.clamp(0, 1).toDouble();
  final candidates = <_Candidate<T>>[];

  for (var i = 0; i < clips.length; i++) {
    final clip = clips[i];
    final values = _valuesOf(clip);
    if (values == null || values.end <= values.start) continue;
    candidates.add(
      _Candidate(
        value: clip,
        startMs: values.start.inMilliseconds,
        endMs: values.end.inMilliseconds,
        score: values.score.isFinite ? values.score : 0,
        originalIndex: i,
      ),
    );
  }
  if (candidates.isEmpty) return <T>[];

  candidates.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0 ? byScore : a.originalIndex.compareTo(b.originalIndex);
  });

  final timelineStart = candidates
      .map((item) => item.startMs)
      .reduce((a, b) => a < b ? a : b);
  final timelineEnd = candidates
      .map((item) => item.endMs)
      .reduce((a, b) => a > b ? a : b);
  final timelineSpan = (timelineEnd - timelineStart).clamp(1, 1 << 62);
  final minScore = candidates
      .map((item) => item.score)
      .reduce((a, b) => a < b ? a : b);
  final maxScore = candidates
      .map((item) => item.score)
      .reduce((a, b) => a > b ? a : b);
  final scoreSpan = (maxScore - minScore).abs();

  final selected = <_Candidate<T>>[];
  final remaining = List<_Candidate<T>>.from(candidates);
  while (remaining.isNotEmpty && selected.length < maxCount) {
    _Candidate<T>? best;
    var bestUtility = double.negativeInfinity;
    for (final candidate in remaining) {
      if (selected.any(
        (picked) => _overlapFraction(candidate, picked) > overlapLimit,
      )) {
        continue;
      }

      final scoreValue = scoreSpan == 0
          ? 1.0
          : (candidate.score - minScore) / scoreSpan;
      final center = (candidate.startMs + candidate.endMs) / 2;
      final spreadValue = selected.isEmpty
          ? 1.0
          : selected
                .map(
                  (picked) =>
                      (center - (picked.startMs + picked.endMs) / 2).abs() /
                      timelineSpan,
                )
                .reduce((a, b) => a < b ? a : b)
                .clamp(0, 1)
                .toDouble();
      final utility = scoreValue * 0.72 + spreadValue * 0.28;
      if (utility > bestUtility ||
          (utility == bestUtility &&
              (best == null || candidate.originalIndex < best.originalIndex))) {
        best = candidate;
        bestUtility = utility;
      }
    }
    if (best == null) break;
    selected.add(best);
    remaining.remove(best);
  }

  selected.sort((a, b) => a.startMs.compareTo(b.startMs));
  return selected.map((item) => item.value).toList(growable: false);
}

ScoredClip? _valuesOf(Object? clip) {
  if (clip is DiverseClip) {
    return (start: clip.start, end: clip.end, score: clip.score);
  }
  if (clip is ClipSegment && clip.start != null && clip.end != null) {
    return (start: clip.start!, end: clip.end!, score: clip.hookScore ?? 0);
  }
  if (clip is ScoredClip) return clip;
  if (clip is Map) {
    final start = clip['start'];
    final end = clip['end'];
    final score = clip['score'];
    if (start is Duration && end is Duration && score is num) {
      return (start: start, end: end, score: score.toDouble());
    }
  }
  return null;
}

double _overlapFraction<T>(_Candidate<T> a, _Candidate<T> b) {
  final overlap =
      (a.endMs < b.endMs ? a.endMs : b.endMs) -
      (a.startMs > b.startMs ? a.startMs : b.startMs);
  if (overlap <= 0) return 0;
  final shortest = (a.endMs - a.startMs) < (b.endMs - b.startMs)
      ? a.endMs - a.startMs
      : b.endMs - b.startMs;
  return shortest <= 0 ? 0 : overlap / shortest;
}

class _Candidate<T> {
  final T value;
  final int startMs;
  final int endMs;
  final double score;
  final int originalIndex;

  const _Candidate({
    required this.value,
    required this.startMs,
    required this.endMs,
    required this.score,
    required this.originalIndex,
  });
}
