import 'dart:math' as math;
import '../models/clip_models.dart';

/// Frame coordinates in the low resolution mask stream, end exclusive.
class DepthMoment {
  static const fps = 12;
  final int first, last;
  final String label;
  const DepthMoment(this.first, this.last, this.label);
  double get start => first / fps;
  double get end => last / fps;
}

final _tokens = RegExp(
  r'(?:rp|\$)?\d+(?:[.,]\d+)*(?:%|x|k|jt|rb)?|[\p{L}][\p{L}\p{N}-]*',
  unicode: true,
  caseSensitive: false,
);
final _skip =
    'aku ada adalah agar aja akan anda apa apakah atau banget banyak baru bisa buat bukan cara cuma dalam dan dari dengan dia dulu gak gue gua harus itu ini jadi jangan juga kalau kalo kami kamu kan karena kata kayak kita kok lagi lalu lebih lo lu mau memang mereka mungkin nah oleh orang pada paling saya sama satu seperti sudah sih saja tapi tentang terus tidak yang untuk udah ya yaitu the and are this that have just your you with from for what then when they about like actually really'
        .split(' ')
        .toSet();
final _impact =
    'gagal rugi untung bahaya penting rahasia sukses sulit hilang menang rugi risiko masalah solusi uang investasi profit loss gagal salah kunci gratis krisis takut ingin percaya fakta alasan target hasil'
        .split(' ')
        .toSet();
final _units =
    'juta miliar milyar ribu triliun persen kali detik menit jam hari bulan tahun million billion percent hours days'
        .split(' ')
        .toSet();

List<DepthMoment> planDepthMoments(
  List<SubtitleCue> cues,
  Duration duration, {
  List<String> keywords = const [],
  Duration avoidIntro = Duration.zero,
}) {
  final limit = (duration.inMilliseconds * .012).floor();
  final intro = math.max(0, (avoidIntro.inMilliseconds * .012).ceil());
  if (limit - intro < 12) return [];
  final keys = keywords
      .expand((k) => _tokens.allMatches(k.toLowerCase()).map((m) => m[0]!))
      .toSet();
  final choices = <({int frame, String label, int score})>[];
  for (final cue in cues) {
    if (cue.end <= cue.start ||
        cue.end <= avoidIntro ||
        cue.start >= duration) {
      continue;
    }
    final words = _tokens.allMatches(cue.text).map((m) => m[0]!).toList();
    final times = cue.wordTimings ?? const <SubtitleWordTiming>[];
    int cursor = 0;
    for (int i = 0; i < words.length; i++) {
      final token = words[i].toLowerCase();
      final numeric = RegExp(r'\d').hasMatch(token);
      final next = i + 1 < words.length ? words[i + 1].toLowerCase() : '';
      final previous = i > 0 ? words[i - 1].toLowerCase() : '';
      final unit = numeric && _units.contains(next);
      final compound =
          keys.contains(token) &&
          keys.contains(next) &&
          !_skip.contains(next) &&
          token.length + next.length <= 14;
      var label = unit || compound ? '$token $next' : token;
      if (numeric && previous == 'rp') label = 'Rp$label';
      // Prefer the word timestamp. Edited or translated cues may no longer match.
      var ms =
          cue.start.inMilliseconds +
          ((cue.end - cue.start).inMilliseconds * i / words.length).round();
      for (var j = cursor; j < times.length && j < cursor + 4; j++) {
        final w = times[j];
        if (!_tokens
            .allMatches(w.word.toLowerCase())
            .any((m) => m[0] == token)) {
          continue;
        }
        if (w.start >= cue.start && w.start < cue.end) {
          ms = w.start.inMilliseconds;
        }
        cursor = j + 1;
        break;
      }
      if (_skip.contains(token) ||
          _units.contains(token) ||
          label.length > 18 ||
          (!numeric && !keys.contains(token) && token.length < 4)) {
        continue;
      }
      if (numeric && !unit && token.length < 2 && !keys.contains(token)) {
        continue;
      }
      final frame = (ms * .012).round();
      if (frame < intro || frame > limit - 9) continue;
      final score =
          (keys.contains(token) ? 35 : 0) +
          (compound ? 10 : 0) +
          (numeric ? 28 : 0) +
          (unit ? 12 : 0) +
          (_impact.contains(token) ? 15 : 0) +
          (i == words.length - 1 ? 4 : 0) +
          math.min<int>(9, token.length);
      choices.add((frame: frame, label: label.toUpperCase(), score: score));
    }
  }
  if (choices.isEmpty) {
    // A silent clip gets one short visual cut, never invented words.
    if (cues.isNotEmpty) return [];
    final at = intro + ((limit - intro) * .28).floor();
    return [
      DepthMoment(
        at,
        math.min(limit, at + math.min(18, (limit - intro) ~/ 3)),
        '',
      ),
    ];
  }
  choices.sort(
    (a, b) => b.score != a.score
        ? b.score.compareTo(a.score)
        : a.frame.compareTo(b.frame),
  );
  final result = <DepthMoment>[];
  final maxCount = math.min(16, math.max(1, ((limit - intro) / 84).round()));
  final used = <String>{};
  for (final c in choices) {
    final start = math.max(intro, c.frame - 1);
    if (used.contains(c.label) ||
        result.any((e) => (e.first - start).abs() < 65)) {
      continue;
    }
    final len = math.min((limit - intro) ~/ 3, c.label.length > 8 ? 21 : 16);
    result.add(DepthMoment(start, math.min(limit, start + len), c.label));
    used.add(c.label);
    if (result.length >= maxCount) break;
  }
  return result..sort((a, b) => a.first.compareTo(b.first));
}
