// Caption + hashtag siap tempel ke TikTok.

class TikTokCaptionInput {
  final String hookText;
  final String? viralityReason;
  final List<String>? keywords;
  final String? transcriptSnippet;

  /// YouTube channel / author — appended as `Sumber: <channel>`.
  final String? sourceChannel;

  const TikTokCaptionInput({
    required this.hookText,
    this.viralityReason,
    this.keywords,
    this.transcriptSnippet,
    this.sourceChannel,
  });
}

bool _looksEnglish(String text) {
  final t = text.toLowerCase();
  final idHits = RegExp(
    r'\b(yang|dan|dengan|untuk|dari|tidak|bisa|sudah|karena|kalau|jadi|ini|itu|ada|kenapa)\b',
  ).allMatches(t).length;
  final enHits = RegExp(
    r'\b(the|and|with|for|from|not|this|that|what|why|how|you|your|is|are|was)\b',
  ).allMatches(t).length;
  if (enHits >= 2 && enHits > idHits) return true;
  if (idHits >= 2 && idHits > enHits) return false;
  return enHits > idHits;
}

String _cleanHook(String raw) => raw
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .replaceAll(RegExp(r'[.!?…]+$'), '');

String _cleanSnippet(String? raw, [int max = 140]) {
  final t = (raw ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.isEmpty) return '';
  if (t.length <= max) return t;
  final cut = t.substring(0, max);
  final sp = cut.lastIndexOf(' ');
  final base = sp > 60 ? cut.substring(0, sp) : cut;
  return '${base.trim()}…';
}

String? _toHashtag(String raw) {
  final base = raw
      .replaceAll(RegExp(r'[^a-zA-Z0-9\u00C0-\u024F]+'), '')
      .substringSafe(0, 28);
  if (base.length < 2) return null;
  if (RegExp(r'^\d+$').hasMatch(base)) return null;
  return '#$base';
}

extension on String {
  String substringSafe(int start, int end) {
    if (isEmpty) return '';
    final e = end > length ? length : end;
    final s = start > e ? e : start;
    return substring(s, e);
  }
}

const _stopId = {
  'yang', 'dan', 'dengan', 'untuk', 'dari', 'tidak', 'bisa', 'sudah', 'karena',
  'kalau', 'jadi', 'ini', 'itu', 'ada', 'apa', 'siapa', 'kenapa', 'bagaimana',
  'gimana', 'pada', 'oleh', 'atau', 'juga', 'akan', 'kami', 'kita', 'mereka',
  'dia', 'anda', 'saya', 'saat', 'lebih', 'sangat', 'hanya', 'masih', 'bukan',
  'agar', 'kalo', 'udah',
};
const _stopEn = {
  'the', 'and', 'with', 'for', 'from', 'not', 'this', 'that', 'what', 'why',
  'how', 'you', 'your', 'is', 'are', 'was', 'were', 'have', 'has', 'had',
  'will', 'would', 'can', 'could', 'should', 'about', 'into', 'just', 'than',
  'then', 'they', 'them', 'their', 'our', 'out', 'all', 'any', 'but', 'or',
  'if', 'so', 'to', 'of', 'in', 'on', 'a', 'an',
};

List<String> _topicTagsFromHook(String hook, bool english, [int limit = 4]) {
  final stop = english ? _stopEn : _stopId;
  final words = hook
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\u00C0-\u024F\s]+', caseSensitive: false), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.length >= 4 && !stop.contains(w));
  final out = <String>[];
  final seen = <String>{};
  for (final w in words) {
    final tag = _toHashtag(w);
    if (tag == null) continue;
    final key = tag.toLowerCase();
    if (seen.contains(key)) continue;
    seen.add(key);
    out.add(tag);
    if (out.length >= limit) break;
  }
  return out;
}

String _capFirst(String s) {
  if (s.isEmpty) return s;
  return '${s[0].toUpperCase()}${s.substring(1)}';
}

String _buildDescription({
  required String hook,
  String? reason,
  String? snippet,
  required bool english,
}) {
  final r = (reason ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  final snip = _cleanSnippet(snippet, 120);
  if (english) {
    final lines = <String>[
      'Short clip about: $hook.',
      r.isNotEmpty
          ? 'Why watch: ${_capFirst(r)}.'
          : 'Clear payoff — watch to the end.',
    ];
    if (snip.isNotEmpty) lines.add('Context: “$snip”');
    lines.add('Save & share if this hit.');
    return lines.join('\n');
  }
  final lines = <String>[
    'Cuplikan singkat tentang: $hook.',
    r.isNotEmpty
        ? 'Kenapa worth watch: ${_capFirst(r)}.'
        : 'Isinya sampai poin — tonton sampai akhir biar ngerti konteksnya.',
  ];
  if (snip.isNotEmpty) lines.add('Cuplikan isi: “$snip”');
  lines.add('Kalau relevan, simpan & share ya.');
  return lines.join('\n');
}

String _buildHashtags({
  required String hook,
  List<String>? keywords,
  required bool english,
}) {
  final base = english
      ? ['#fyp', '#foryou', '#foryoupage', '#viral', '#shorts', '#trending']
      : [
          '#fyp',
          '#foryou',
          '#foryoupage',
          '#viral',
          '#fypindonesia',
          '#shorts',
          '#konten',
          '#reels',
        ];
  final fromKw = <String>[
    for (final k in keywords ?? const <String>[])
      if (_toHashtag(k) != null) _toHashtag(k)!,
  ];
  final fromHook = _topicTagsFromHook(hook, english, 5);
  final out = <String>[];
  final seen = <String>{};
  for (final tag in [...base, ...fromKw, ...fromHook]) {
    final key = tag.toLowerCase();
    if (seen.contains(key)) continue;
    seen.add(key);
    out.add(tag);
    if (out.length >= 14) break;
  }
  return out.join(' ');
}

String buildTikTokCaption(TikTokCaptionInput input) {
  final hook = _cleanHook(input.hookText).isNotEmpty
      ? _cleanHook(input.hookText)
      : (_looksEnglish(input.hookText) ? 'Watch this' : 'Tonton ini');
  final english = _looksEnglish(
    '$hook ${input.viralityReason ?? ''} ${input.transcriptSnippet ?? ''}',
  );
  final description = _buildDescription(
    hook: hook,
    reason: input.viralityReason,
    snippet: input.transcriptSnippet,
    english: english,
  );
  final hashtags = _buildHashtags(
    hook: hook,
    keywords: input.keywords,
    english: english,
  );
  final channel = (input.sourceChannel ?? '').trim();
  final sumber = channel.isNotEmpty && channel.toLowerCase() != 'youtube'
      ? '\n\nSumber: $channel'
      : '';
  return '$hook\n\n$description$sumber\n\n$hashtags';
}
