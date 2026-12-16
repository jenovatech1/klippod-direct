/// Emphasis zoom: slow ~5s in/out, only when framed face stays stable.
/// Port of desktop `src/lib/emphasis-zoom.ts`.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

@immutable
class EmphasisWordSeg {
  final double start;
  final double end;
  final String text;
  final List<EmphasisWordTiming>? words;

  const EmphasisWordSeg({
    required this.start,
    required this.end,
    required this.text,
    this.words,
  });
}

@immutable
class EmphasisWordTiming {
  final double start;
  final double end;
  final String text;

  const EmphasisWordTiming({
    required this.start,
    required this.end,
    required this.text,
  });
}

@immutable
class EmphasisPulse {
  final double t;
  final double? peak;

  const EmphasisPulse({required this.t, this.peak});
}

@immutable
class FaceTrackPoint {
  final double t;
  final double offsetX;
  final double offsetY;

  const FaceTrackPoint({
    required this.t,
    required this.offsetX,
    required this.offsetY,
  });
}

@immutable
class EmphasisZoomOpts {
  final double? peak;
  final int? easeInMs;
  final int? holdMs;
  final int? easeOutMs;
  final int? easeMs;
  final int? maxPulses;
  final double? minGapSec;
  final List<String>? keywords;
  final double? durationSec;

  const EmphasisZoomOpts({
    this.peak,
    this.easeInMs,
    this.holdMs,
    this.easeOutMs,
    this.easeMs,
    this.maxPulses,
    this.minGapSec,
    this.keywords,
    this.durationSec,
  });
}

const double defaultEmphasisPeak = 1.12;
const int defaultEmphasisEaseInMs = 2200;
const int defaultEmphasisHoldMs = 600;
const int defaultEmphasisEaseOutMs = 2200;
const int defaultEmphasisMaxPulses = 4;
const double defaultEmphasisMinGapSec = 6.5;
const double defaultStableFaceSpread = 0.1;

final Set<String> _stopwords = {
  'yang', 'dan', 'atau', 'ini', 'itu', 'dengan', 'untuk', 'dari', 'pada', 'ada',
  'juga', 'sudah', 'akan', 'bisa', 'kalau', 'kalo', 'udah', 'nggak', 'tidak',
  'gak', 'ga', 'ya', 'yah', 'sih', 'dong', 'deh', 'lah', 'kan', 'kok', 'apa',
  'siapa', 'mana', 'gimana', 'kenapa', 'karena', 'jadi', 'tapi', 'namun', 'lalu',
  'kemudian', 'saat', 'ketika', 'bahwa', 'oleh', 'para', 'mereka', 'kita', 'kami',
  'anda', 'kamu', 'dia', 'beliau', 'tersebut', 'seperti', 'lebih', 'sangat',
  'sekali', 'banget', 'aja', 'saja', 'nih', 'tuh', 'loh', 'wow', 'oh', 'eh',
  'hmm', 'em', 'um', 'ah', 'the', 'a', 'an', 'and', 'or', 'but', 'if', 'so',
  'to', 'of', 'in', 'on', 'at', 'for', 'from', 'with', 'is', 'are', 'was',
  'were', 'be', 'been', 'being', 'have', 'has', 'had', 'do', 'does', 'did',
  'will', 'would', 'can', 'could', 'should', 'this', 'that', 'these', 'those',
  'it', 'its', 'i', 'you', 'he', 'she', 'we', 'they', 'my', 'your', 'his',
  'her', 'our', 'their', 'me', 'him', 'us', 'them', 'as', 'by', 'not', 'no',
  'yes', 'just', 'like', 'really', 'very', 'about', 'into', 'out', 'up', 'down',
  'then', 'than', 'when', 'what', 'who', 'how', 'why', 'which', 'there', 'here',
  'okay', 'ok', 'uh',
};

double _clamp(double v, double lo, double hi) => math.max(lo, math.min(hi, v));

String _normalizeToken(String raw) {
  return raw
      .toLowerCase()
      .replaceAll(RegExp(r'^[^\w\u00C0-\u024F]+|[^\w\u00C0-\u024F]+$', unicode: true), '')
      .trim();
}

bool _isKwHint(String token, Set<String> keywordSet) {
  if (keywordSet.isEmpty) return false;
  if (keywordSet.contains(token)) return true;
  return keywordSet.any((k) => token.contains(k) || k.contains(token));
}

({double easeIn, double hold, double easeOut, double total}) emphasisZoomTotalSec({
  int? easeInMs,
  int? holdMs,
  int? easeOutMs,
}) {
  final easeIn = _clamp((easeInMs ?? defaultEmphasisEaseInMs) / 1000.0, 0.4, 3.5);
  final hold = _clamp((holdMs ?? defaultEmphasisHoldMs) / 1000.0, 0.1, 2);
  final easeOut = _clamp((easeOutMs ?? defaultEmphasisEaseOutMs) / 1000.0, 0.4, 3.5);
  return (easeIn: easeIn, hold: hold, easeOut: easeOut, total: easeIn + hold + easeOut);
}

({double t0, double t1, double t2, double t3, double easeIn, double hold, double easeOut})
    pulseWindow(EmphasisPulse pulse, {int? easeInMs, int? holdMs, int? easeOutMs}) {
  final timing = emphasisZoomTotalSec(
    easeInMs: easeInMs,
    holdMs: holdMs,
    easeOutMs: easeOutMs,
  );
  final t = pulse.t;
  final t0 = t - timing.easeIn - timing.hold / 2;
  final t1 = t - timing.hold / 2;
  final t2 = t + timing.hold / 2;
  final t3 = t + timing.hold / 2 + timing.easeOut;
  return (
    t0: t0,
    t1: t1,
    t2: t2,
    t3: t3,
    easeIn: timing.easeIn,
    hold: timing.hold,
    easeOut: timing.easeOut,
  );
}

bool isFaceStableInRange(
  List<FaceTrackPoint>? track,
  double start,
  double end, {
  double maxSpread = defaultStableFaceSpread,
}) {
  final pts = (track ?? [])
      .where((p) => p.t.isFinite && p.t >= start - 0.05 && p.t <= end + 0.05)
      .map(
        (p) => FaceTrackPoint(
          t: p.t,
          offsetX: p.offsetX.isFinite ? _clamp(p.offsetX, -1, 1) : 0,
          offsetY: p.offsetY.isFinite ? _clamp(p.offsetY, -1, 1) : 0,
        ),
      )
      .toList()
    ..sort((a, b) => a.t.compareTo(b.t));

  if (track == null || track.isEmpty) return true;
  if (pts.length < 2) return false;

  var minX = pts.first.offsetX;
  var maxX = pts.first.offsetX;
  var minY = pts.first.offsetY;
  var maxY = pts.first.offsetY;
  var maxStep = 0.0;
  for (var i = 0; i < pts.length; i++) {
    final p = pts[i];
    minX = math.min(minX, p.offsetX);
    maxX = math.max(maxX, p.offsetX);
    minY = math.min(minY, p.offsetY);
    maxY = math.max(maxY, p.offsetY);
    if (i > 0) {
      final prev = pts[i - 1];
      final dt = math.max(0.001, p.t - prev.t);
      final step = math.sqrt(
        math.pow(p.offsetX - prev.offsetX, 2) + math.pow(p.offsetY - prev.offsetY, 2),
      );
      if (dt >= 0.08) maxStep = math.max(maxStep, step);
    }
  }
  return (maxX - minX) <= maxSpread &&
      (maxY - minY) <= maxSpread &&
      maxStep <= maxSpread * 1.35;
}

List<EmphasisPulse> filterPulsesOnStableFace(
  List<EmphasisPulse> pulses,
  List<FaceTrackPoint>? track, {
  int? easeInMs,
  int? holdMs,
  int? easeOutMs,
  double? durationSec,
  double maxSpread = defaultStableFaceSpread,
}) {
  if (pulses.isEmpty) return pulses;
  return pulses.where((p) {
    final w = pulseWindow(p, easeInMs: easeInMs, holdMs: holdMs, easeOutMs: easeOutMs);
    if (w.t0 < -0.05) return false;
    if (durationSec != null && w.t3 > durationSec + 0.05) return false;
    return isFaceStableInRange(track, w.t0, w.t3, maxSpread: maxSpread);
  }).toList();
}

List<EmphasisPulse> filterPulsesOutsideIntervals(
  List<EmphasisPulse> pulses,
  List<({double start, double end})>? intervals,
) {
  if (pulses.isEmpty) return pulses;
  final blocked = (intervals ?? [])
      .where((iv) => iv.start.isFinite && iv.end.isFinite && iv.end > iv.start)
      .toList();
  if (blocked.isEmpty) return pulses;
  return pulses.where((p) {
    final w = pulseWindow(p);
    return !blocked.any((iv) => w.t0 < iv.end && w.t3 > iv.start);
  }).toList();
}

List<EmphasisPulse> _rhythmicFallback(
  double durationSec,
  double peak,
  int maxPulses,
  double minGap,
) {
  final out = <EmphasisPulse>[];
  if (!(durationSec > 8)) return out;
  for (var t = 3.2; t < durationSec - 3.2; t += minGap) {
    out.add(EmphasisPulse(t: t, peak: peak));
    if (out.length >= math.min(maxPulses, 4)) break;
  }
  return out;
}

List<EmphasisPulse> pickEmphasisPulses(
  List<EmphasisWordSeg>? segments, {
  EmphasisZoomOpts opts = const EmphasisZoomOpts(),
}) {
  final peak = _clamp(opts.peak ?? defaultEmphasisPeak, 1.06, 1.22);
  final maxPulses = math.max(1, opts.maxPulses ?? defaultEmphasisMaxPulses);
  final minGap = _clamp(opts.minGapSec ?? defaultEmphasisMinGapSec, 4, 12);
  final total = emphasisZoomTotalSec(
    easeInMs: opts.easeInMs,
    holdMs: opts.holdMs,
    easeOutMs: opts.easeOutMs,
  ).total;
  final half = total / 2;
  final durationSec = opts.durationSec;
  final keywordSet = (opts.keywords ?? [])
      .map(_normalizeToken)
      .where((k) => k.length >= 2)
      .toSet();

  final cands = <({double t, double score, double dur, int len})>[];

  for (final seg in segments ?? const <EmphasisWordSeg>[]) {
    List<EmphasisWordTiming> words;
    if (seg.words != null && seg.words!.isNotEmpty) {
      words = seg.words!;
    } else {
      final tokens = seg.text.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
      if (tokens.isEmpty) continue;
      final span = math.max(0.05, seg.end - seg.start);
      final step = span / tokens.length;
      words = [
        for (var i = 0; i < tokens.length; i++)
          EmphasisWordTiming(
            text: tokens[i],
            start: seg.start + i * step,
            end: seg.start + (i + 1) * step,
          ),
      ];
    }

    for (final w in words) {
      final token = _normalizeToken(w.text);
      if (token.length < 2) continue;
      if (_stopwords.contains(token) && !_isKwHint(token, keywordSet)) continue;
      final start = w.start;
      final end = w.end;
      if (!start.isFinite || !end.isFinite || end <= start) continue;
      final mid = start + (end - start) * 0.35;
      if (durationSec != null && (mid < half + 0.1 || mid > durationSec - half - 0.1)) {
        continue;
      }
      final dur = end - start;
      final isKw = _isKwHint(token, keywordSet);
      final score = (isKw ? 100.0 : 0.0) +
          math.min(14, token.length) +
          math.min(10, dur * 12) +
          (token.length >= 6 ? 5 : 0) +
          (token.length >= 4 && !_stopwords.contains(token) ? 3 : 0);
      cands.add((t: mid, score: score, dur: dur, len: token.length));
    }
  }

  if (cands.length < 2) {
    for (final seg in segments ?? const <EmphasisWordSeg>[]) {
      final tokens = seg.text
          .trim()
          .split(RegExp(r'\s+'))
          .map(_normalizeToken)
          .where((t) => t.length >= 4 && !_stopwords.contains(t))
          .toList();
      if (tokens.isEmpty) continue;
      tokens.sort((a, b) => b.length.compareTo(a.length));
      final best = tokens.first;
      final mid = (seg.start + seg.end) / 2;
      if (!mid.isFinite) continue;
      if (durationSec != null && (mid < half + 0.1 || mid > durationSec - half - 0.1)) {
        continue;
      }
      cands.add((t: mid, score: 20.0 + best.length, dur: 0.2, len: best.length));
    }
  }

  cands.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    final byLen = b.len.compareTo(a.len);
    if (byLen != 0) return byLen;
    return a.t.compareTo(b.t);
  });

  final picked = <EmphasisPulse>[];
  for (final c in cands) {
    if (picked.length >= maxPulses) break;
    if (picked.any((p) => (p.t - c.t).abs() < minGap)) continue;
    picked.add(EmphasisPulse(t: c.t, peak: peak));
  }

  picked.sort((a, b) => a.t.compareTo(b.t));
  if (picked.isNotEmpty) return picked;
  return _rhythmicFallback(durationSec ?? 0, peak, maxPulses, minGap);
}

String? buildEmphasisZoomFactorExpr(
  List<EmphasisPulse> pulses, {
  EmphasisZoomOpts opts = const EmphasisZoomOpts(),
}) {
  if (pulses.isEmpty) return null;
  final defaultPeak = _clamp(opts.peak ?? defaultEmphasisPeak, 1.06, 1.22);
  final legacyEase = opts.easeMs;
  final easeInMs = opts.easeInMs ?? legacyEase ?? defaultEmphasisEaseInMs;
  final easeOutMs = opts.easeOutMs ?? legacyEase ?? defaultEmphasisEaseOutMs;
  final timing = emphasisZoomTotalSec(
    easeInMs: easeInMs,
    holdMs: opts.holdMs,
    easeOutMs: easeOutMs,
  );
  final easeInS = timing.easeIn.toStringAsFixed(3);
  final easeOutS = timing.easeOut.toStringAsFixed(3);

  var expr = '1';
  for (var i = pulses.length - 1; i >= 0; i--) {
    final p = pulses[i];
    final peak = _clamp(p.peak ?? defaultPeak, 1.06, 1.22);
    final amp = (peak - 1).toStringAsFixed(4);
    final peakS = peak.toStringAsFixed(4);
    final w = pulseWindow(p, easeInMs: easeInMs, holdMs: opts.holdMs, easeOutMs: easeOutMs);
    final uIn = '((t-${w.t0.toStringAsFixed(3)})/$easeInS)';
    final uOut = '((t-${w.t2.toStringAsFixed(3)})/$easeOutS)';
    final sIn = '(($uIn)*($uIn)*(3-2*($uIn)))';
    final sOut = '(($uOut)*($uOut)*(3-2*($uOut)))';
    expr =
        'if(between(t,${w.t0.toStringAsFixed(3)},${w.t1.toStringAsFixed(3)}),1+$amp*$sIn,'
        'if(between(t,${w.t1.toStringAsFixed(3)},${w.t2.toStringAsFixed(3)}),$peakS,'
        'if(between(t,${w.t2.toStringAsFixed(3)},${w.t3.toStringAsFixed(3)}),$peakS-$amp*$sOut,$expr)))';
  }
  return expr;
}

String? buildEmphasisZoomFilterSuffix(
  List<EmphasisPulse> pulses,
  int outW,
  int outH, {
  EmphasisZoomOpts opts = const EmphasisZoomOpts(),
}) {
  final zExpr = buildEmphasisZoomFactorExpr(pulses, opts: opts);
  if (zExpr == null) return null;
  final w = math.max(2, (outW / 2).round() * 2);
  final h = math.max(2, (outH / 2).round() * 2);
  return "scale=w='iw*($zExpr)':h='ih*($zExpr)':eval=frame,crop=$w:$h:(iw-ow)/2:(ih-oh)/2";
}
