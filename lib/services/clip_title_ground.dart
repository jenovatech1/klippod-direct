import '../models/clip_models.dart';

const _stop = {
  'yang', 'dan', 'atau', 'ini', 'itu', 'dengan', 'untuk', 'dari', 'pada', 'ke', 'di', 'ada', 'jadi',
  'kalau', 'kalo', 'karena', 'tapi', 'juga', 'sudah', 'udah', 'akan', 'bisa', 'tidak', 'nggak', 'gak',
  'ya', 'yah', 'sih', 'dong', 'nih', 'kan', 'lah', 'pun', 'the', 'a', 'an', 'to', 'of', 'in', 'is',
  'are', 'was', 'were', 'be', 'we', 'you', 'i', 'they', 'he', 'she', 'it', 'aku', 'saya', 'kamu',
  'dia', 'mereka', 'kita', 'kami', 'apa', 'berapa', 'gimana', 'bagaimana', 'kenapa', 'mengapa',
};

List<String> meaningfulTokens(String text) {
  return text
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
      .split(RegExp(r'\s+'))
      .map((t) => t.trim())
      .where((t) => t.length >= 3 && !_stop.contains(t))
      .toList();
}

double tokenOverlapRatio(String a, String b) {
  final ta = meaningfulTokens(a).toSet();
  final tb = meaningfulTokens(b);
  if (ta.isEmpty || tb.isEmpty) return 0;
  var hit = 0;
  for (final t in tb) {
    if (ta.contains(t)) hit++;
  }
  final denom = ta.length < tb.toSet().length ? ta.length : tb.toSet().length;
  return hit / (denom < 1 ? 1 : denom);
}

/// `en` / `id` / null (unclear)
String? detectLangLean(String text) {
  final t = text.toLowerCase();
  final idHits = RegExp(
    r'\b(yang|dan|dengan|untuk|dari|tidak|bisa|sudah|karena|kalau|jadi|ini|itu|ada|kenapa|gimana)\b',
  ).allMatches(t).length;
  final enHits = RegExp(
    r'\b(the|and|with|for|from|not|this|that|what|why|how|you|your|is|are|was)\b',
  ).allMatches(t).length;
  if (enHits >= 2 && enHits > idHits) return 'en';
  if (idHits >= 2 && idHits > enHits) return 'id';
  if (enHits > idHits) return 'en';
  if (idHits > enHits) return 'id';
  return null;
}

String textInWindow(TranscriptResult transcript, Duration start, Duration end) {
  final parts = <String>[];
  for (final c in transcript.cues) {
    if (c.end > start - const Duration(milliseconds: 50) &&
        c.start < end + const Duration(milliseconds: 50)) {
      final t = c.text.trim();
      if (t.isNotEmpty) parts.add(t);
    }
  }
  if (parts.isNotEmpty) return parts.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  // Fallback: no cues — use raw text blob (weak)
  return transcript.text.trim();
}

String phraseFromSegment(String segment) {
  final clean = segment.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (clean.isEmpty) return '';
  final sentences = clean
      .split(RegExp(r'(?<=[.!?…])\s+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final pool = sentences.isNotEmpty ? sentences : [clean];
  ({String s, int score}) best = (s: pool.first, score: -999);
  for (final s in pool) {
    var score = 0;
    if (s.contains('?')) score += 12;
    if (RegExp(
      r'rahasia|ternyata|salah|jangan|wajib|kenapa|gimana|bukti|fakta|bohong|gagal|sukses',
      caseSensitive: false,
    ).hasMatch(s)) {
      score += 10;
    }
    final words = s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    if (words >= 4 && words <= 14) score += 6;
    if (words > 18) score -= 4;
    if (score > best.score) best = (s: s, score: score);
  }
  final words = best.s
      .replaceAll(RegExp(r'^["\s]+|["\s]+$'), '')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.length <= 10) return words.join(' ');
  final tokens = meaningfulTokens(best.s);
  if (tokens.length >= 4) {
    final n = tokens.length.clamp(4, 8);
    return tokens.take(n).join(' ');
  }
  return words.take(10).join(' ');
}

/// Pastikan caption/reason nyambung ke isi window. Clickbait OK.
List<ClipSegment> groundClipTitles(
  List<ClipSegment> clips,
  TranscriptResult transcript,
) {
  if (transcript.cues.isEmpty && transcript.text.trim().isEmpty) return clips;
  return [
    for (final clip in clips)
      () {
        final start = clip.start ?? Duration.zero;
        final end = clip.end ?? start;
        if (end <= start) return clip;
        final segment = textInWindow(transcript, start, end);
        if (segment.length < 20) return clip;
        final hook = (clip.caption ?? '').trim();
        final overlap = hook.isEmpty ? 0.0 : tokenOverlapRatio(hook, segment);
        final hookLang = hook.isEmpty ? null : detectLangLean(hook);
        final segLang = detectLangLean(segment);
        final langMismatch =
            hook.isNotEmpty &&
            hookLang != null &&
            segLang != null &&
            hookLang != segLang;
        if (hook.isNotEmpty && overlap >= 0.18 && !langMismatch) return clip;
        final grounded = phraseFromSegment(segment);
        if (grounded.length < 8) return clip;
        final capped = grounded.length > 80 ? grounded.substring(0, 80) : grounded;
        return clip.copyWith(caption: capped);
      }(),
  ];
}
