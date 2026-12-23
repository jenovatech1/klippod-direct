import '../models/clip_models.dart';

/// Cue hasil satu jendela transkrip; waktu sudah absolut terhadap timeline yang sama.
typedef TranscriptWindowCues = ({
  Duration start,
  Duration end,
  List<SubtitleCue> cues,
});

const _boundaryGuard = Duration(seconds: 15);

/// Gabung cue dari jendela transkrip yang saling tumpang tindih tanpa kalimat dobel.
///
/// Di setiap area overlap, cue dipotong di titik tengahnya: jendela kiri dipakai
/// sebelum titik itu, jendela kanan sesudahnya. Lalu cue yang masih mirip dan
/// bertabrakan waktu di dekat sambungan dibuang (yang lebih lengkap disimpan).
List<SubtitleCue> mergeWindowCues(List<TranscriptWindowCues> windows) {
  final ordered = [...windows]..sort((a, b) => a.start.compareTo(b.start));
  if (ordered.length <= 1) {
    return [if (ordered.isNotEmpty) ...ordered.first.cues]
      ..sort((a, b) => a.start.compareTo(b.start));
  }

  final boundaries = <Duration>[];
  final merged = <SubtitleCue>[];
  for (var i = 0; i < ordered.length; i++) {
    final w = ordered[i];
    Duration? from;
    if (i > 0) {
      final prev = ordered[i - 1];
      if (prev.end > w.start) {
        from = w.start + (prev.end - w.start) ~/ 2;
      } else {
        from = w.start;
      }
      boundaries.add(from);
    }
    Duration? until;
    if (i < ordered.length - 1) {
      final next = ordered[i + 1];
      until = w.end > next.start
          ? next.start + (w.end - next.start) ~/ 2
          : w.end;
    }
    for (final c in w.cues) {
      if (from != null && c.start < from) continue;
      if (until != null && c.start >= until) continue;
      merged.add(c);
    }
  }
  merged.sort((a, b) => a.start.compareTo(b.start));
  return _dropNearDuplicates(merged, boundaries);
}

List<SubtitleCue> _dropNearDuplicates(
  List<SubtitleCue> cues,
  List<Duration> boundaries,
) {
  bool nearBoundary(SubtitleCue c) => boundaries.any(
    (b) => (c.start - b).abs() <= _boundaryGuard ||
        (c.end - b).abs() <= _boundaryGuard,
  );

  final out = <SubtitleCue>[];
  for (final cue in cues) {
    if (out.isNotEmpty) {
      final last = out.last;
      if (cue.start < last.end &&
          nearBoundary(cue) &&
          nearBoundary(last) &&
          _similarText(last.text, cue.text)) {
        if (_words(cue.text).length > _words(last.text).length) {
          out[out.length - 1] = cue;
        }
        continue;
      }
    }
    out.add(cue);
  }
  return out;
}

List<String> _words(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
    .split(RegExp(r'\s+'))
    .where((w) => w.isNotEmpty)
    .toList();

bool _similarText(String a, String b) {
  final wa = _words(a), wb = _words(b);
  if (wa.isEmpty || wb.isEmpty) return false;
  final sb = wb.toSet();
  final common = wa.where(sb.contains).length;
  final shorter = wa.length < wb.length ? wa.length : wb.length;
  return common / shorter >= 0.6;
}
