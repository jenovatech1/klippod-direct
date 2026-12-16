import '../models/clip_models.dart';
import '../models/clip_scene.dart';

class RecapPackedClip {
  final List<ClipScene> scenes;
  final Duration packedDuration;
  final String hookText;
  final double score;

  const RecapPackedClip({
    required this.scenes,
    required this.packedDuration,
    required this.hookText,
    required this.score,
  });
}

const recapSegmentMinSec = 12.0;
const recapSegmentMaxSec = 45.0;

({double min, double max, double ideal}) recapTargetFromClipLength(
  Duration minDuration,
  Duration maxDuration,
) {
  final min = minDuration.inMilliseconds / 1000.0;
  final max = maxDuration.inMilliseconds / 1000.0;
  if (min <= 0 || max <= 0) {
    return (min: 45, max: 120, ideal: 75);
  }
  return (min: min, max: max, ideal: (min + max) / 2);
}

/// Ambil highlight non-overlap terbaik lalu isi sampai total ≈ target durasi.
RecapPackedClip? packRecapClip(
  List<ClipSegment> suggestions, {
  required double minSec,
  required double maxSec,
  required double idealSec,
  String? id,
}) {
  final cands = <_RecapCand>[];
  for (final raw in suggestions) {
    final s = (raw.start ?? Duration.zero).inMilliseconds / 1000.0;
    final e = (raw.end ?? Duration.zero).inMilliseconds / 1000.0;
    if (!s.isFinite || !e.isFinite || e <= s + 0.5) continue;
    var end = e;
    if (end - s > recapSegmentMaxSec) end = s + recapSegmentMaxSec;
    if (end - s < recapSegmentMinSec * 0.7) continue;
    cands.add(
      _RecapCand(
        s: s,
        e: end,
        score: raw.hookScore ?? 0,
        hook: (raw.caption ?? '').trim(),
        raw: raw,
      ),
    );
  }
  if (cands.isEmpty) return null;

  cands.sort((a, b) => b.score.compareTo(a.score));
  final picked = <_RecapCand>[];
  var total = 0.0;
  final hardMax = maxSec;
  final softTarget = idealSec;

  for (final c in cands) {
    if (picked.length >= 20) break;
    if (total >= softTarget && picked.length >= 2) break;
    if (total + (c.e - c.s) > hardMax + 2 && picked.length >= 2) continue;
    final overlaps = picked.any((p) => _overlap(p.s, p.e, c.s, c.e) > 0.35);
    if (overlaps) continue;
    picked.add(c);
    total += c.e - c.s;
  }

  if (total < minSec && picked.length < 20) {
    for (final c in cands) {
      if (picked.length >= 20) break;
      if (total >= minSec) break;
      final overlaps = picked.any((p) => _overlap(p.s, p.e, c.s, c.e) > 0.35);
      if (overlaps) continue;
      final room = hardMax - total;
      if (room < recapSegmentMinSec * 0.6) break;
      var end = c.e;
      if (end - c.s > room) end = c.s + room;
      if (end <= c.s + 0.5) continue;
      picked.add(_RecapCand(s: c.s, e: end, score: c.score, hook: c.hook, raw: c.raw));
      total += end - c.s;
    }
  }

  if (picked.isEmpty) return null;

  picked.sort((a, b) => a.s.compareTo(b.s));
  while (picked.length > 2 && total > hardMax) {
    var worstIdx = 0;
    var worstScore = double.infinity;
    for (var i = 0; i < picked.length; i++) {
      if (picked[i].score < worstScore) {
        worstScore = picked[i].score;
        worstIdx = i;
      }
    }
    final drop = picked.removeAt(worstIdx);
    total -= drop.e - drop.s;
  }

  if (total > hardMax && picked.length == 1) {
    final only = picked.first;
    only.e = only.s + (only.e - only.s).clamp(0.5, hardMax);
    total = only.e - only.s;
  }

  picked.sort((a, b) => a.s.compareTo(b.s));
  final scenes = <ClipScene>[
    for (var i = 0; i < picked.length; i++)
      ClipScene(
        id: 'recap-$i',
        sourceStart: Duration(milliseconds: (picked[i].s * 1000).round()),
        sourceEnd: Duration(milliseconds: (picked[i].e * 1000).round()),
      ),
  ];
  final topHooks = [...picked]
    ..sort((a, b) => b.score.compareTo(a.score));
  final hooks = topHooks
      .map((p) => p.hook)
      .where((h) => h.isNotEmpty)
      .take(3)
      .toList();
  final avg =
      picked.fold<double>(0, (a, p) => a + p.score) / picked.length;
  return RecapPackedClip(
    scenes: scenes,
    packedDuration: Duration(milliseconds: (total * 1000).round()),
    hookText: hooks.isEmpty
        ? 'Highlight Recap · ${picked.length} momen'
        : 'Highlight Recap · ${hooks.first}',
    score: avg.clamp(1, 100),
  );
}

double _overlap(double a0, double a1, double b0, double b1) {
  final s = a0 > b0 ? a0 : b0;
  final e = a1 < b1 ? a1 : b1;
  return e > s ? e - s : 0;
}

class _RecapCand {
  final double s;
  double e;
  final double score;
  final String hook;
  final ClipSegment raw;

  _RecapCand({
    required this.s,
    required this.e,
    required this.score,
    required this.hook,
    required this.raw,
  });
}
