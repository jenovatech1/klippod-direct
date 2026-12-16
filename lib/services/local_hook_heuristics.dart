import '../models/clip_models.dart';

/// Deteksi hook lokal sederhana dari cue transkrip (tanpa LLM).
List<ClipSegment> suggestHooksHeuristic({
  required TranscriptResult transcript,
  required Duration videoDuration,
  required String clipDurationHint,
  int maxClips = 8,
}) {
  final cues = transcript.cues;
  if (cues.isEmpty || videoDuration <= Duration.zero) return const [];

  final (parsedMin, parsedMax) = _parseDurationHint(clipDurationHint);
  final totalMs = videoDuration.inMilliseconds;
  // Longgarkan kalau video/rentang lebih pendek dari min hint.
  var minMs = parsedMin.inMilliseconds;
  var maxMs = parsedMax.inMilliseconds;
  if (totalMs < minMs) {
    minMs = (totalMs * 0.55).round().clamp(8 * 1000, totalMs);
    maxMs = totalMs;
  } else if (totalMs < maxMs) {
    maxMs = totalMs;
  }
  if (maxMs < minMs) maxMs = minMs;

  final candidates = <({int startMs, int endMs, double score, String reason})>[];

  for (var i = 0; i < cues.length; i++) {
    final startMs = cues[i].start.inMilliseconds.clamp(0, totalMs);
    var endMs = startMs;
    final buf = StringBuffer();
    for (var j = i; j < cues.length; j++) {
      final cueEnd = cues[j].end.inMilliseconds.clamp(0, totalMs);
      endMs = cueEnd;
      if (buf.isNotEmpty) buf.write(' ');
      buf.write(cues[j].text.trim());
      final len = endMs - startMs;
      if (len < minMs) continue;
      if (len > maxMs) break;
      final text = buf.toString();
      final score = _scoreWindow(text, len, minMs, maxMs);
      if (score <= 0) continue;
      candidates.add((
        startMs: startMs,
        endMs: endMs,
        score: score,
        reason: _reasonFor(text),
      ));
    }
  }

  if (candidates.isEmpty) {
    final span = (maxMs - minMs).clamp(0, 1 << 30);
    var idx = 0;
    for (var start = 0; start + minMs <= totalMs && idx < maxClips; ) {
      final target = span == 0
          ? minMs
          : (minMs + ((idx + 1) * 41 + totalMs % 97) % (span + 1));
      final end = (start + target).clamp(0, totalMs);
      if (end - start < minMs && start + minMs <= totalMs) {
        candidates.add((
          startMs: start,
          endMs: start + minMs,
          score: 1.0 - idx * 0.05,
          reason: 'Cuplikan',
        ));
      } else if (end > start) {
        candidates.add((
          startMs: start,
          endMs: end,
          score: 1.0 - idx * 0.05,
          reason: 'Cuplikan',
        ));
      }
      final step = (target * 0.85).round().clamp(minMs ~/ 2, maxMs);
      start += step;
      idx++;
    }
  }

  candidates.sort((a, b) => b.score.compareTo(a.score));

  final picked = <({int startMs, int endMs, double score, String reason})>[];
  for (final c in candidates) {
    final overlaps = picked.any((p) {
      final overlap = _overlapMs(p.startMs, p.endMs, c.startMs, c.endMs);
      final shorter = (c.endMs - c.startMs).clamp(1, 1 << 30);
      return overlap / shorter > 0.45;
    });
    if (overlaps) continue;
    picked.add(c);
    if (picked.length >= maxClips) break;
  }

  picked.sort((a, b) => a.startMs.compareTo(b.startMs));
  return [
    for (var i = 0; i < picked.length; i++)
      ClipSegment(
        index: i,
        start: Duration(milliseconds: picked[i].startMs),
        end: Duration(milliseconds: picked[i].endMs),
        enabled: true,
        caption: picked[i].reason,
        hookScore: picked[i].score,
      ),
  ];
}

(Duration, Duration) _parseDurationHint(String hint) {
  final nums = RegExp(r'(\d+)')
      .allMatches(hint)
      .map((m) => int.tryParse(m.group(1) ?? '') ?? 0)
      .where((n) => n > 0)
      .toList();
  if (nums.length >= 2) {
    final a = nums[0];
    final b = nums[1];
    return (
      Duration(seconds: a < b ? a : b),
      Duration(seconds: a < b ? b : a),
    );
  }
  if (nums.length == 1) {
    final n = nums.first;
    return (Duration(seconds: (n * 0.7).round()), Duration(seconds: n));
  }
  return (const Duration(seconds: 25), const Duration(seconds: 60));
}

double _scoreWindow(String text, int lenMs, int minMs, int maxMs) {
  final t = text.toLowerCase();
  if (t.trim().length < 12) return 0;
  var score = 1.0;

  final mid = (minMs + maxMs) / 2;
  final durPenalty = (lenMs - mid).abs() / mid;
  score += (1.0 - durPenalty.clamp(0.0, 1.0)) * 1.5;

  if (t.contains('?')) score += 2.5;
  const boosters = <String>[
    'kenapa',
    'bagaimana',
    'ternyata',
    'rahasia',
    'tips',
    'jangan',
    'penting',
    'viral',
    'shock',
    'padahal',
    'tapi',
    'why',
    'how to',
    'secret',
    'wait',
    "don't",
    'actually',
    'because',
    'never',
    'always',
  ];
  for (final w in boosters) {
    if (t.contains(w)) score += 1.2;
  }
  return score;
}

String _reasonFor(String text) {
  final t = text.trim();
  if (t.isEmpty) return 'Cuplikan';
  final first = t.split(RegExp(r'[.!?…]')).first.trim();
  if (first.length <= 48) return first.isEmpty ? 'Cuplikan' : first;
  return '${first.substring(0, 45).trim()}…';
}

int _overlapMs(int a0, int a1, int b0, int b1) {
  final start = a0 > b0 ? a0 : b0;
  final end = a1 < b1 ? a1 : b1;
  final o = end - start;
  return o > 0 ? o : 0;
}
