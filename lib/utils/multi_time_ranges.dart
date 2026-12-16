import 'package:flutter/foundation.dart';

/// Beberapa rentang waktu → 1 klip AI per rentang (selaras desktop).
const int kMaxAiRanges = 6;
const int kMinRangeSec = 15;
const Duration kMaxMultiRangeTranscribeDuration = Duration(minutes: 52);

@immutable
class AiTimeRange {
  final Duration start;
  final Duration end;

  const AiTimeRange({required this.start, required this.end});

  Duration get span => end - start;

  (Duration, Duration) toRecord() => (start, end);
}

sealed class AiRangesValidation {}

class AiRangesValid extends AiRangesValidation {
  final List<(Duration, Duration)> ranges;
  final Duration totalSpan;

  AiRangesValid({required this.ranges, required this.totalSpan});
}

class AiRangesInvalid extends AiRangesValidation {
  final String error;

  AiRangesInvalid(this.error);
}

AiTimeRange clampAiRange(AiTimeRange range, Duration maxDuration) {
  if (maxDuration <= Duration.zero) {
    return const AiTimeRange(start: Duration.zero, end: Duration.zero);
  }
  var start = range.start;
  var end = range.end;
  if (start.isNegative) start = Duration.zero;
  if (start > maxDuration) start = maxDuration;
  if (end > maxDuration) end = maxDuration;
  if (end < start + const Duration(seconds: kMinRangeSec)) {
    end = start + const Duration(seconds: kMinRangeSec);
    if (end > maxDuration) {
      end = maxDuration;
      start = end - const Duration(seconds: kMinRangeSec);
      if (start.isNegative) start = Duration.zero;
    }
  }
  return AiTimeRange(start: start, end: end);
}

Duration totalAiRangeSpan(List<(Duration, Duration)> ranges) {
  var sum = Duration.zero;
  for (final r in ranges) {
    final span = r.$2 - r.$1;
    if (span > Duration.zero) sum += span;
  }
  return sum;
}

AiRangesValidation validateAiRanges(
  List<(Duration, Duration)> ranges,
  Duration maxDuration,
) {
  if (ranges.isEmpty) {
    return AiRangesInvalid('Minimal 1 rentang.');
  }
  if (ranges.length > kMaxAiRanges) {
    return AiRangesInvalid('Maksimal $kMaxAiRanges rentang.');
  }
  final next = <(Duration, Duration)>[];
  for (final raw in ranges) {
    final clamped = clampAiRange(
      AiTimeRange(start: raw.$1, end: raw.$2),
      maxDuration,
    );
    final span = clamped.span;
    if (span.inSeconds < kMinRangeSec) {
      return AiRangesInvalid('Tiap rentang minimal $kMinRangeSec detik.');
    }
    if (clamped.end <= clamped.start) {
      return AiRangesInvalid('Rentang tidak valid.');
    }
    next.add((clamped.start, clamped.end));
  }
  final total = totalAiRangeSpan(next);
  if (total > kMaxMultiRangeTranscribeDuration) {
    final mins = (total.inSeconds / 60).ceil();
    return AiRangesInvalid(
      'Total audio yang ditranskrip maksimal 52 menit per proses AI '
      '(sekarang $mins menit).',
    );
  }
  return AiRangesValid(ranges: next, totalSpan: total);
}

AiTimeRange? suggestNextAiRange(
  List<(Duration, Duration)> existing,
  Duration maxDuration,
) {
  if (existing.length >= kMaxAiRanges || maxDuration <= Duration.zero) {
    return null;
  }
  var lastEnd = Duration.zero;
  for (final r in existing) {
    if (r.$2 > lastEnd) lastEnd = r.$2;
  }
  var start = lastEnd + const Duration(seconds: 30);
  if (start > maxDuration - const Duration(seconds: kMinRangeSec)) {
    start = maxDuration - const Duration(seconds: kMinRangeSec);
  }
  if (start.isNegative) start = Duration.zero;
  if (maxDuration - start < const Duration(seconds: kMinRangeSec)) {
    return null;
  }
  final spanCap = const Duration(seconds: 180);
  var end = start + spanCap;
  if (end > maxDuration) end = maxDuration;
  return clampAiRange(AiTimeRange(start: start, end: end), maxDuration);
}

String formatTimeRangeClock(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (h > 0) return '$h:$m:$s';
  return '$m:$s';
}

String formatTotalSpanLabel(Duration total) => formatTimeRangeClock(total);