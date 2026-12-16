import '../models/clip_models.dart';

/// Tag non-speech Whisper: [musik], (laughs), dll.
final _nonSpeechTag = RegExp(
  r'''[\[【（(]\s*(?:musik|music|lagu|song|tertawa|laughs?|laughter|applause|tepuk\s*tangan|silence|sunyi|blank|inaudible|unclear|noise|desah|batuk|cough|sigh|breath|napas|instrumen|instrumental|bgm|sfx|sound\s*effect|konten\s*disponsori|♪+|humming|whistling)\s*[\]】）)]''',
  caseSensitive: false,
);

final _bracketAny = RegExp(r'\[[^\]]*\]|\([^)]*\)|【[^】]*】|（[^）]*）');

String stripNonSpeechTags(String text) {
  var out = text;
  out = out.replaceAll(_nonSpeechTag, ' ');
  out = out.replaceAllMapped(_bracketAny, (m) {
    final raw = m.group(0) ?? '';
    if (raw.length < 2) return ' ';
    final inner = raw.substring(1, raw.length - 1).trim();
    if (inner.isEmpty) return ' ';
    if (RegExp(r'^[\d:.\s-]+$').hasMatch(inner)) return raw;
    final words = inner.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.length <= 4 && !RegExp(r'[.!?…]').hasMatch(inner)) return ' ';
    return raw;
  });
  return out.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _normalizeForDedup(String text) => stripNonSpeechTags(text)
    .toLowerCase()
    .replaceAll(RegExp(r'''[^a-z0-9\u00c0-\u024f\u1e00-\u1eff\s]+'''), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool isRepetitiveHallucination(String text, [String? prevNorm]) {
  final norm = _normalizeForDedup(text);
  if (norm.isEmpty) return true;
  if (prevNorm != null && norm == prevNorm) return true;
  final tokens = norm.split(' ').where((t) => t.isNotEmpty).toList();
  if (tokens.length >= 4) {
    final uniq = tokens.toSet();
    if (uniq.length <= 2 && tokens.length >= 6) return true;
    var run = 1;
    for (var i = 1; i < tokens.length; i++) {
      run = tokens[i] == tokens[i - 1] ? run + 1 : 1;
      if (run >= 4) return true;
    }
  }
  if (tokens.length >= 6) {
    for (var n = 2; n <= 3; n++) {
      if (tokens.length < n * 3) continue;
      final phrase = tokens.sublist(0, n).join(' ');
      var hits = 0;
      for (var i = 0; i + n <= tokens.length; i += n) {
        if (tokens.sublist(i, i + n).join(' ') == phrase) {
          hits++;
        } else {
          break;
        }
      }
      if (hits >= 3) return true;
    }
  }
  return false;
}

double? _noSpeechProb(Map<String, dynamic> map) {
  final raw = map['no_speech_prob'] ?? map['noSpeechProb'];
  if (raw is num) return raw.toDouble();
  return null;
}

/// Filter segment Whisper: no_speech_prob tinggi, bracket non-speech, repetisi.
List<SubtitleCue> cleanSubtitleCues(
  List<SubtitleCue> cues, {
  List<Map<String, dynamic>>? rawSegments,
}) {
  final nspByIndex = <int, double>{};
  if (rawSegments != null) {
    for (var i = 0; i < rawSegments.length; i++) {
      final nsp = _noSpeechProb(rawSegments[i]);
      if (nsp != null) nspByIndex[i] = nsp;
    }
  }
  final out = <SubtitleCue>[];
  String? lastNorm;
  for (var i = 0; i < cues.length; i++) {
    final cue = cues[i];
    final nsp = nspByIndex[i];
    if (nsp != null && nsp > 0.6) continue;
    final cleaned = stripNonSpeechTags(cue.text);
    if (cleaned.isEmpty) continue;
    if (isRepetitiveHallucination(cleaned, lastNorm)) continue;
    lastNorm = _normalizeForDedup(cleaned);
    final words = cue.wordTimings
        ?.map(
          (w) => SubtitleWordTiming(
            word: stripNonSpeechTags(w.word),
            start: w.start,
            end: w.end,
          ),
        )
        .where((w) => w.word.isNotEmpty)
        .toList();
    out.add(
      SubtitleCue(
        start: cue.start,
        end: cue.end,
        text: cleaned,
        wordTimings: words == null || words.isEmpty ? cue.wordTimings : words,
      ),
    );
  }
  return out;
}

TranscriptResult cleanTranscriptResult(
  TranscriptResult result, {
  List<Map<String, dynamic>>? rawSegments,
}) {
  final cues = cleanSubtitleCues(result.cues, rawSegments: rawSegments);
  final text = cues.map((c) => c.text).join(' ').trim();
  return TranscriptResult(
    text: text.isEmpty ? stripNonSpeechTags(result.text) : text,
    cues: cues,
  );
}
