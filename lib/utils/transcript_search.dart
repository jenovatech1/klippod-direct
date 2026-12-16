import 'dart:math' as math;

import '../models/clip_models.dart';

/// Port 1:1 dari desktop `src/lib/transcript-search.ts`.
/// Cari kata/kalimat di transkrip Whisper, bangun jendela ~windowSec di sekitar hit.
/// Murni lokal — tanpa AI.
class TranscriptSearchHit {
  /// Awal / akhir jendela klip (detik, relatif ke transkrip).
  final double start;
  final double end;
  final String hookText;
  final int score;
  final List<String> keywords;
  final String viralityReason;
  final double matchStart;
  final double matchEnd;
  final String snippet;

  const TranscriptSearchHit({
    required this.start,
    required this.end,
    required this.hookText,
    required this.score,
    required this.keywords,
    required this.viralityReason,
    required this.matchStart,
    required this.matchEnd,
    required this.snippet,
  });

  Duration get startDuration => _secToDuration(start);
  Duration get endDuration => _secToDuration(end);
}

Duration _secToDuration(double sec) =>
    Duration(microseconds: (sec * 1000000).round());

double _durToSec(Duration d) => d.inMicroseconds / 1000000.0;

// ── Normalisasi (setara NFKD + buang combining marks) ──────────────────────
// Dart tidak punya normalize() bawaan → peta dekomposisi manual.

const Map<String, String> _decomp = {
  'a': 'àáâãäåāăąǎǻªáạảấầẩẫậắằẳẵặ',
  'c': 'çćĉċč',
  'd': 'ď',
  'e': 'èéêëēĕėęěẹẻẽếềểễệ',
  'g': 'ĝğġģ',
  'h': 'ĥ',
  'i': 'ìíîïĩīĭįǐịỉ',
  'j': 'ĵ',
  'k': 'ķ',
  'l': 'ĺļľ',
  'n': 'ñńņňǹ',
  'o': 'òóôõöōŏőơǒºọỏốồổỗộớờởỡợ',
  'r': 'ŕŗř',
  's': 'śŝşšſ',
  't': 'ţť',
  'u': 'ùúûüũūŭůűųưǔụủứừửữự',
  'w': 'ŵ',
  'y': 'ýÿŷỳỵỷỹ',
  'z': 'źżž',
};

final Map<int, String> _decompMap = () {
  final m = <int, String>{};
  _decomp.forEach((base, chars) {
    for (final r in chars.runes) {
      m[r] = base;
    }
  });
  // Ligatur / kompatibilitas
  m[0xFB01] = 'fi';
  m[0xFB02] = 'fl';
  m[0xFB00] = 'ff';
  m[0x0133] = 'ij';
  m[0x00B2] = '2';
  m[0x00B3] = '3';
  m[0x00B9] = '1';
  return m;
}();

final RegExp _combining = RegExp(r'[\u0300-\u036f]');
final RegExp _nonWord = RegExp(r'[^\p{L}\p{N}\s]+', unicode: true);
final RegExp _spaces = RegExp(r'\s+');

String _nfkdStrip(String s) {
  final buf = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0xFF01 && r <= 0xFF5E) {
      // Fullwidth ASCII → ASCII
      buf.writeCharCode(r - 0xFEE0);
      continue;
    }
    final rep = _decompMap[r];
    if (rep != null) {
      buf.write(rep);
    } else {
      buf.writeCharCode(r);
    }
  }
  return buf.toString();
}

String _normalize(String s) => _nfkdStrip(s.toLowerCase())
    .replaceAll(_combining, '')
    .replaceAll(_nonWord, ' ')
    .replaceAll(_spaces, ' ')
    .trim();

List<String> _tokensOf(String s) =>
    _normalize(s).split(' ').where((t) => t.isNotEmpty).toList();

String _snippetAround(String text, String query, {int maxLen = 120}) {
  final raw = text.replaceAll(_spaces, ' ').trim();
  if (raw.isEmpty) return '';
  final lower = raw.toLowerCase();
  final q = query.trim().toLowerCase();
  final idx = q.isNotEmpty ? lower.indexOf(q) : -1;
  if (idx < 0) {
    return raw.length <= maxLen ? raw : '${raw.substring(0, maxLen - 1)}…';
  }
  final half = ((maxLen - q.length) / 2).floor();
  final start = math.max(0, idx - half);
  final end = math.min(raw.length, idx + q.length + half);
  final slice = raw.substring(start, end);
  return '${start > 0 ? '…' : ''}$slice${end < raw.length ? '…' : ''}';
}

class _RawHit {
  double start;
  double end;
  double score;
  String snippet;
  List<String> keywords;

  _RawHit({
    required this.start,
    required this.end,
    required this.score,
    required this.snippet,
    required this.keywords,
  });

  _RawHit copy() => _RawHit(
    start: start,
    end: end,
    score: score,
    snippet: snippet,
    keywords: List<String>.from(keywords),
  );
}

class _WordRange {
  final double start;
  final double end;
  const _WordRange(this.start, this.end);
}

_WordRange? _findWordRange(
  List<SubtitleWordTiming> words,
  List<String> queryTokens,
) {
  if (words.isEmpty || queryTokens.isEmpty) return null;
  final norm = [for (final w in words) _normalize(w.word)];

  // Exact phrase as consecutive words
  outer:
  for (var i = 0; i <= words.length - queryTokens.length; i++) {
    for (var j = 0; j < queryTokens.length; j++) {
      if (!norm[i + j].contains(queryTokens[j])) continue outer;
    }
    final a = words[i];
    final b = words[i + queryTokens.length - 1];
    return _WordRange(_durToSec(a.start), _durToSec(b.end));
  }
  // Any single token hit
  for (final tok in queryTokens) {
    final idx = norm.indexWhere((n) => n.contains(tok));
    if (idx >= 0) {
      return _WordRange(_durToSec(words[idx].start), _durToSec(words[idx].end));
    }
  }
  return null;
}

List<_RawHit> _mergeWindows(List<_RawHit> hits, double gapSec) {
  if (hits.isEmpty) return [];
  final indexed = [for (var i = 0; i < hits.length; i++) (i, hits[i])];
  indexed.sort((a, b) {
    final c = a.$2.start.compareTo(b.$2.start);
    return c != 0 ? c : a.$1.compareTo(b.$1); // stable
  });
  final sorted = [for (final e in indexed) e.$2];
  final out = <_RawHit>[];
  var cur = sorted.first.copy();
  for (var i = 1; i < sorted.length; i++) {
    final n = sorted[i];
    if (n.start <= cur.end + gapSec) {
      cur.end = math.max(cur.end, n.end);
      cur.score = math.max(cur.score, n.score);
      if (n.snippet.length > cur.snippet.length) cur.snippet = n.snippet;
      final kw = <String>{...cur.keywords, ...n.keywords};
      cur.keywords = kw.toList();
    } else {
      out.add(cur);
      cur = n.copy();
    }
  }
  out.add(cur);
  return out;
}

int _jsRound(double v) => (v + 0.5).floor();

/// [segments] = cue transkrip (dengan `wordTimings` bila ada), waktu relatif.
List<TranscriptSearchHit> searchTranscriptClips(
  List<SubtitleCue> segments,
  String query, {
  double? windowSec,
  int? maxResults,
  double? durationSec,
  double? mergeGapSec,
}) {
  final q = query.trim();
  if (q.isEmpty || segments.isEmpty) return [];

  final win = math.max(20.0, math.min(180.0, windowSec ?? 60.0));
  final half = win / 2;
  final maxRes = math.max(1, math.min(40, maxResults ?? 20));
  final mergeGap = mergeGapSec ?? 5.0;
  final duration = (durationSec != null && durationSec > 0)
      ? durationSec
      : segments.map((s) => _durToSec(s.end)).fold<double>(0, math.max);

  final qNorm = _normalize(q);
  final qTokens = _tokensOf(q);
  if (qNorm.isEmpty || qTokens.isEmpty) return [];

  final raw = <_RawHit>[];

  for (var i = 0; i < segments.length; i++) {
    final seg = segments[i];
    final textNorm = _normalize(seg.text);
    if (textNorm.isEmpty) continue;

    double score = 0;
    double matchStart = _durToSec(seg.start);
    double matchEnd = _durToSec(seg.end);
    final words = seg.wordTimings;
    final hasWords = words != null && words.isNotEmpty;

    if (textNorm.contains(qNorm)) {
      score = 100 + math.min(40, qTokens.length * 8).toDouble();
      if (hasWords) {
        final wr = _findWordRange(words, qTokens);
        if (wr != null) {
          matchStart = wr.start;
          matchEnd = wr.end;
        }
      }
    } else if (qTokens.every((t) => textNorm.contains(t))) {
      score = 70 + qTokens.length * 4.0;
      if (hasWords) {
        final wr = _findWordRange(words, qTokens);
        if (wr != null) {
          matchStart = wr.start;
          matchEnd = wr.end;
        }
      }
    } else {
      // Token spread across nearby segments (hingga ~3 seg)
      final windowSegs = segments.sublist(
        i,
        math.min(segments.length, i + 3),
      );
      final joined = _normalize(windowSegs.map((s) => s.text).join(' '));
      final covered = qTokens.where((t) => joined.contains(t)).toList();
      if (covered.length < math.max(1, (qTokens.length * 0.6).ceil())) {
        continue;
      }
      score = 40 + covered.length * 10.0;
      matchStart = _durToSec(windowSegs.first.start);
      matchEnd = _durToSec(windowSegs.last.end);
      final w0 = windowSegs.first.wordTimings;
      if (w0 != null && w0.isNotEmpty) {
        final wr = _findWordRange(w0, qTokens);
        if (wr != null) matchStart = wr.start;
      }
    }

    if (score <= 0) continue;

    final start = math.max(0.0, matchStart - half);
    final end = math.min(
      duration,
      math.max(matchStart + 0.5, matchEnd + half),
    );
    // Pastikan jendela ~windowSec jika memungkinkan
    var s = start;
    var e = end;
    if (e - s < win * 0.85) {
      final need = win - (e - s);
      s = math.max(0.0, s - need / 2);
      e = math.min(duration, e + need / 2);
    }
    if (e - s < 8) continue;

    raw.add(
      _RawHit(
        start: s,
        end: e,
        score: score,
        snippet: _snippetAround(seg.text, q),
        keywords: qTokens.take(4).toList(),
      ),
    );
  }

  final mergedRaw = _mergeWindows(raw, mergeGap);
  final indexed = [for (var i = 0; i < mergedRaw.length; i++) (i, mergedRaw[i])];
  indexed.sort((a, b) {
    var c = b.$2.score.compareTo(a.$2.score);
    if (c != 0) return c;
    c = a.$2.start.compareTo(b.$2.start);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  final merged = [for (final e in indexed.take(maxRes)) e.$2];

  return [
    for (var i = 0; i < merged.length; i++)
      TranscriptSearchHit(
        start: merged[i].start,
        end: merged[i].end,
        hookText: merged[i].snippet.isNotEmpty
            ? merged[i].snippet
            : 'Match ${i + 1}',
        score: math.min(100, _jsRound(merged[i].score)),
        keywords: merged[i].keywords,
        viralityReason:
            'Keyword match · ${_jsRound(merged[i].end - merged[i].start)}s window',
        matchStart: merged[i].start,
        matchEnd: merged[i].end,
        snippet: merged[i].snippet,
      ),
  ];
}
