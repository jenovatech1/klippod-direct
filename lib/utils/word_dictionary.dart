/// Kamus kata lokal untuk prompt Whisper/Gemini + koreksi massal subtitle.
library;

const kWordDictionaryMaxEntries = 80;
const kWordDictionaryMaxPromptChars = 800; // ~224 token Whisper budget

String normalizeDictWord(String raw) =>
    raw.replaceAll(RegExp(r'\s+'), ' ').trim();

List<String> sanitizeDictionary(Iterable<String> words) {
  final out = <String>[];
  final seen = <String>{};
  for (final w in words) {
    final t = normalizeDictWord(w);
    if (t.isEmpty || t.length > 48) continue;
    final key = t.toLowerCase();
    if (!seen.add(key)) continue;
    out.add(t);
    if (out.length >= kWordDictionaryMaxEntries) break;
  }
  return out;
}

/// Prompt Whisper `prompt` field — daftar kosakata khusus, dipotong aman.
String buildTranscriptionDictionaryPrompt(List<String> words) {
  final cleaned = sanitizeDictionary(words);
  if (cleaned.isEmpty) return '';
  final buf = StringBuffer(
    'Kosakata / ejaan yang benar (jangan ubah): ',
  );
  for (var i = 0; i < cleaned.length; i++) {
    final piece = i == 0 ? cleaned[i] : ', ${cleaned[i]}';
    if (buf.length + piece.length > kWordDictionaryMaxPromptChars) break;
    buf.write(piece);
  }
  return buf.toString();
}

/// Hint singkat untuk Gemini / clip-suggest.
String buildDictionaryHintForLlm(List<String> words) {
  final cleaned = sanitizeDictionary(words);
  if (cleaned.isEmpty) return '';
  final joined = cleaned.take(40).join(', ');
  return 'Respect these spellings/names exactly: $joined.';
}

/// Ganti kata (case-insensitive, whole-word) di teks.
String replaceWordInText(String text, String from, String to) {
  final src = normalizeDictWord(from);
  final dst = normalizeDictWord(to);
  if (src.isEmpty || text.isEmpty) return text;
  final pattern = RegExp(
    '\\b${RegExp.escape(src)}\\b',
    caseSensitive: false,
  );
  return text.replaceAllMapped(pattern, (_) => dst);
}
