import 'dart:math' as math;

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';

/// Event analisis audio untuk indikator UI (volume turun/naik, jeda).
class AudioActivityEvent {
  final Duration at;
  final String kind; // silence_start | silence_end | speech
  final String label;

  const AudioActivityEvent({
    required this.at,
    required this.kind,
    required this.label,
  });
}

/// Kandidat hook dari pola audio (belum transcript).
class AudioHookCandidate {
  final Duration start;
  final Duration end;
  final double score;
  final String reason;

  const AudioHookCandidate({
    required this.start,
    required this.end,
    required this.score,
    required this.reason,
  });

  Duration get span => end - start;
}

class AudioScanResult {
  final List<AudioActivityEvent> events;
  final List<AudioHookCandidate> candidates;

  const AudioScanResult({
    required this.events,
    required this.candidates,
  });
}

/// Scan cepat via FFmpeg `silencedetect` — tanpa Whisper/LLM.
class AudioHookScanner {
  Future<AudioScanResult> scan({
    required String sourcePath,
    required Duration windowStart,
    required Duration windowEnd,
    required Duration minClip,
    required Duration maxClip,
    int maxCandidates = 8,
  }) async {
    final span = windowEnd - windowStart;
    if (span < minClip || sourcePath.isEmpty) {
      return const AudioScanResult(events: [], candidates: []);
    }

    final args = <String>[
      '-hide_banner',
      '-ss',
      _sec(windowStart),
      '-t',
      _sec(span),
      '-i',
      sourcePath,
      '-vn',
      '-af',
      // 8 kHz mono cukup untuk deteksi jeda — jauh lebih cepat dari decode penuh.
      'aresample=8000,aformat=channel_layouts=mono,silencedetect=noise=-32dB:d=0.35',
      '-f',
      'null',
      '-',
    ];

    final session = await FFmpegKit.executeWithArguments(args);
    final logs = (await session.getAllLogsAsString()) ?? '';

    final silences = <(double, double)>[];
    final events = <AudioActivityEvent>[];
    double? pendingStart;
    final lineRe = RegExp(
      r'silence_(start|end):\s*([0-9.]+)',
      caseSensitive: false,
    );
    for (final m in lineRe.allMatches(logs)) {
      final kind = m.group(1)!.toLowerCase();
      final sec = double.tryParse(m.group(2) ?? '');
      if (sec == null) continue;
      final at = windowStart + _dur(sec);
      if (kind == 'start') {
        pendingStart = sec;
        events.add(
          AudioActivityEvent(
            at: at,
            kind: 'silence_start',
            label: 'Volume turun · ${_fmt(at)}',
          ),
        );
      } else {
        final a = pendingStart ?? sec;
        final b = math.max(a, sec);
        silences.add((a, b));
        pendingStart = null;
        events.add(
          AudioActivityEvent(
            at: at,
            kind: 'silence_end',
            label: 'Volume naik · ${_fmt(at)}',
          ),
        );
      }
    }
    events.sort((a, b) => a.at.compareTo(b.at));

    final spanSec = span.inMilliseconds / 1000.0;
    final speech = _speechRegions(spanSec: spanSec, silences: silences);
    final silenceEnds = [
      for (final e in events)
        if (e.kind == 'silence_end')
          (e.at - windowStart).inMilliseconds / 1000.0,
    ];

    final minS = minClip.inMilliseconds / 1000.0;
    final maxS = maxClip.inMilliseconds / 1000.0;
    final candidates = <AudioHookCandidate>[];

    for (var i = 0; i < silenceEnds.length; i++) {
      final relStart = silenceEnds[i];
      final followingSpeech = _speechLenAfter(speech, relStart);
      if (followingSpeech < minS * 0.45) continue;
      final targetLen = _pickLen(
        minS: minS,
        maxS: maxS,
        available: followingSpeech,
        salt: i * 17,
      );
      final relEnd = math.min(relStart + targetLen, spanSec);
      if (relEnd - relStart < minS * 0.7) continue;
      final silenceBefore = i < silences.length
          ? (silences[i].$2 - silences[i].$1).clamp(0.0, 8.0)
          : 0.5;
      final score = 3.0 +
          silenceBefore.clamp(0.0, 4.0) +
          (followingSpeech / maxS).clamp(0.0, 2.0);
      candidates.add(
        AudioHookCandidate(
          start: windowStart + _dur(relStart),
          end: windowStart + _dur(relEnd),
          score: score,
          reason: 'Setelah jeda (volume naik)',
        ),
      );
    }

    for (var i = 0; i < speech.length; i++) {
      final (s0, s1) = speech[i];
      final len = s1 - s0;
      if (len < minS * 0.8) continue;
      final targetLen = _pickLen(
        minS: minS,
        maxS: maxS,
        available: len,
        salt: i * 31 + 3,
      );
      final inset = math.min(len * 0.08, 2.0);
      final relStart = s0 + inset;
      final relEnd = math.min(relStart + targetLen, s1);
      if (relEnd - relStart < minS * 0.7) continue;
      candidates.add(
        AudioHookCandidate(
          start: windowStart + _dur(relStart),
          end: windowStart + _dur(relEnd),
          score: 2.2 + (len / maxS).clamp(0.0, 2.5),
          reason: 'Blok bicara padat',
        ),
      );
    }

    if (candidates.isEmpty) {
      final target = ((minS + maxS) / 2).clamp(minS, maxS);
      var idx = 0;
      for (var t = 0.0;
          t + target <= spanSec && idx < maxCandidates;
          t += target * 0.9) {
        candidates.add(
          AudioHookCandidate(
            start: windowStart + _dur(t),
            end: windowStart + _dur(t + target),
            score: 1.0 - idx * 0.05,
            reason: 'Cuplikan tersebar',
          ),
        );
        idx++;
      }
    }

    candidates.sort((a, b) => b.score.compareTo(a.score));
    final picked = <AudioHookCandidate>[];
    for (final c in candidates) {
      final overlaps = picked.any((p) {
        final o = _overlap(p.start, p.end, c.start, c.end);
        final shorter = math
            .min(p.span.inMilliseconds, c.span.inMilliseconds)
            .clamp(1, 1 << 30);
        return o / shorter > 0.45;
      });
      if (overlaps) continue;
      picked.add(c);
      if (picked.length >= maxCandidates) break;
    }
    picked.sort((a, b) => a.start.compareTo(b.start));

    return AudioScanResult(events: events, candidates: picked);
  }

  static List<(double, double)> _speechRegions({
    required double spanSec,
    required List<(double, double)> silences,
  }) {
    final speech = <(double, double)>[];
    var cursor = 0.0;
    for (final (a, b) in silences) {
      if (a > cursor + 0.2) speech.add((cursor, a));
      cursor = math.max(cursor, b);
    }
    if (spanSec > cursor + 0.2) speech.add((cursor, spanSec));
    if (speech.isEmpty && spanSec > 0.5) speech.add((0.0, spanSec));
    return speech;
  }

  static double _speechLenAfter(List<(double, double)> speech, double t) {
    for (final (a, b) in speech) {
      if (t >= a && t < b) return b - t;
      if (t < a) return b - a;
    }
    return 0;
  }

  static double _pickLen({
    required double minS,
    required double maxS,
    required double available,
    required int salt,
  }) {
    if (maxS <= minS) return math.min(minS, available);
    final span = maxS - minS;
    final jitter = (salt % 100) / 100.0;
    final target = minS + span * (0.35 + jitter * 0.55);
    return math.min(target, available).clamp(minS * 0.7, maxS);
  }

  static int _overlap(Duration a0, Duration a1, Duration b0, Duration b1) {
    final start = a0 > b0 ? a0 : b0;
    final end = a1 < b1 ? a1 : b1;
    final o = end.inMilliseconds - start.inMilliseconds;
    return o > 0 ? o : 0;
  }

  static String _sec(Duration d) =>
      (d.inMilliseconds / 1000.0).toStringAsFixed(3);

  static Duration _dur(double sec) =>
      Duration(milliseconds: (sec * 1000).round());

  static String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) return '${d.inHours}:$m:$s';
    return '$m:$s';
  }
}
