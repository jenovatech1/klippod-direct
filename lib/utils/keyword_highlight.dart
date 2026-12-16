import 'dart:math' as math;

List<String> parseKeywordList(Object? raw) {
  if (raw is! List) return const [];
  final out = <String>[];
  final seen = <String>{};
  for (final item in raw) {
    final t = item.toString().trim();
    if (t.isEmpty) continue;
    final key = t.toLowerCase();
    if (seen.add(key)) out.add(t);
  }
  return out.take(12).toList();
}

Duration overlapDuration(Duration aStart, Duration aEnd, Duration bStart, Duration bEnd) {
  final start = aStart > bStart ? aStart : bStart;
  final end = aEnd < bEnd ? aEnd : bEnd;
  if (end <= start) return Duration.zero;
  return end - start;
}

bool overlapsMoreThan(
  Duration aStart,
  Duration aEnd,
  Duration bStart,
  Duration bEnd, {
  Duration threshold = const Duration(seconds: 5),
}) {
  return overlapDuration(aStart, aEnd, bStart, bEnd) > threshold;
}

/// Pecah rentang panjang jadi window ≤ [maxSpan] dengan overlap [overlap].
List<(Duration start, Duration end)> splitProcessWindows({
  required Duration rangeStart,
  required Duration rangeEnd,
  Duration maxSpan = const Duration(minutes: 52),
  Duration overlap = const Duration(seconds: 10),
}) {
  if (rangeEnd <= rangeStart) return const [];
  final span = rangeEnd - rangeStart;
  if (span <= maxSpan) return [(rangeStart, rangeEnd)];

  final stepMs = math.max(
    1000,
    maxSpan.inMilliseconds - overlap.inMilliseconds,
  );
  final out = <(Duration, Duration)>[];
  var cursor = rangeStart;
  while (cursor < rangeEnd) {
    var end = cursor + maxSpan;
    if (end > rangeEnd) end = rangeEnd;
    out.add((cursor, end));
    if (end >= rangeEnd) break;
    cursor = Duration(milliseconds: cursor.inMilliseconds + stepMs);
    if (cursor >= rangeEnd) break;
  }
  return out;
}
