import 'dart:math' as math;

import 'apple_mix_ass.dart' show SceneWindow, sceneWindowsConflict;

/// Port 1:1 dari desktop `src/lib/html-motion-broll-plan.ts`.
class HtmlMotionMoment {
  final double start;
  final double end;
  final String spoken;
  final String reason;
  const HtmlMotionMoment({
    required this.start,
    required this.end,
    required this.spoken,
    required this.reason,
  });
}

const double _hitDur = 5.5;

double _fixed2(double v) => double.parse(v.toStringAsFixed(2));

/// Berapa hit HTML Motion yang masuk akal — lebih banyak kalau timeline masih kosong.
int suggestHtmlMotionMaxSlots(double durationSec, [int occupiedCount = 0]) {
  final duration = durationSec.isFinite ? math.max(0.0, durationSec) : 0.0;
  if (duration < _hitDur + 2) return 0;
  // ~1 hit tiap ~10s usable (hit lebih panjang)
  final room = math.max(0.0, duration - 3);
  final cap = (room / 10).floor();
  if (occupiedCount <= 0) {
    return math.min(5, math.max(3, cap));
  }
  final leftover = math.max(1, cap - occupiedCount);
  return math.min(3, leftover);
}

double _scoreSegment(String text) {
  final t = text.trim();
  if (t.length < 12) return 0;
  var score = math.min(40.0, t.length / 2);
  if (RegExp(r'\d').hasMatch(t)) score += 18;
  if (RegExp(
    r'%|rp\b|ribu|juta|tahun|persen|tips|cara|kenapa|bagaimana|ingat|penting',
    caseSensitive: false,
  ).hasMatch(t)) {
    score += 14;
  }
  if (t.split(RegExp(r'\s+')).length >= 5) score += 8;
  return score;
}

class _Candidate {
  final double start;
  final double end;
  final String spoken;
  final String reason;
  final double score;
  const _Candidate(this.start, this.end, this.spoken, this.reason, this.score);
}

/// Rencana moment HTML Motion yang tidak nabrak B-roll / pack / overlay existing.
List<HtmlMotionMoment> planHtmlMotionBrollMoments({
  required double durationSec,
  required List<({double start, double end, String text})> segments,
  required List<SceneWindow> occupied,
  int? maxSlots,
  double? hitDurSec,
}) {
  final duration = durationSec.isFinite ? math.max(0.0, durationSec) : 0.0;
  final hitDur = math.min(6.5, math.max(4.5, hitDurSec ?? _hitDur));
  final occupiedIn =
      occupied
          .where((w) => w.start.isFinite && w.end.isFinite && w.end > w.start)
          .toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  final suggested = suggestHtmlMotionMaxSlots(duration, occupiedIn.length);
  final slots = math.min(
    5,
    math.max(1, maxSlots ?? (suggested == 0 ? 3 : suggested)),
  );
  if (duration < hitDur + 2 || slots < 1) return const [];

  final marginStart = math.max(1.0, duration * 0.06);
  final marginEnd = math.max(0.8, duration * 0.06);
  final occ = [...occupiedIn];

  final candidates = <_Candidate>[];
  for (final s in segments) {
    final text = s.text.trim();
    if (!(s.end > s.start) || text.isEmpty) continue;
    final start = math.max(
      marginStart,
      math.min(s.start, duration - hitDur - marginEnd),
    );
    final end = math.min(duration - 0.25, start + hitDur);
    final c = _Candidate(
      _fixed2(start),
      _fixed2(end),
      text,
      'transcript',
      _scoreSegment(text),
    );
    if (c.end - c.start >= 4.0 && c.score >= 12) candidates.add(c);
  }
  // Stable: score desc, then start asc.
  final indexed = [for (var i = 0; i < candidates.length; i++) (i, candidates[i])]
    ..sort((a, b) {
      var d = b.$2.score.compareTo(a.$2.score);
      if (d != 0) return d;
      d = a.$2.start.compareTo(b.$2.start);
      return d != 0 ? d : a.$1.compareTo(b.$1);
    });

  final picked = <HtmlMotionMoment>[];
  for (final entry in indexed) {
    final c = entry.$2;
    if (picked.length >= slots) break;
    final win = SceneWindow(c.start, c.end);
    if (occ.any((o) => sceneWindowsConflict(win, o))) continue;
    if (picked.any((p) => sceneWindowsConflict(win, SceneWindow(p.start, p.end)))) {
      continue;
    }
    picked.add(
      HtmlMotionMoment(
        start: c.start,
        end: c.end,
        spoken: c.spoken.length > 180 ? c.spoken.substring(0, 180) : c.spoken,
        reason: c.reason,
      ),
    );
    occ.add(win);
  }

  // Isi sisa slot di gap merata (juga kalau transcript tipis / kurang dari max)
  if (picked.length < slots) {
    final span = math.max(hitDur, duration - marginStart - marginEnd - hitDur);
    final need = slots - picked.length;
    final fracs = [for (var i = 0; i < need + 1; i++) (i + 1) / (need + 2)];
    for (final f in fracs) {
      if (picked.length >= slots) break;
      final start = _fixed2(
        math.max(
          marginStart,
          math.min(marginStart + span * f, duration - hitDur - marginEnd),
        ),
      );
      final end = _fixed2(math.min(duration - 0.25, start + hitDur));
      final win = SceneWindow(start, end);
      if (end - start < 4.0) continue;
      if (occ.any((o) => sceneWindowsConflict(win, o))) continue;
      String spoken = 'visual beat';
      for (final s in segments) {
        if (s.start <= start + 0.5 && s.end >= start) {
          spoken = s.text;
          break;
        }
      }
      var text = spoken.trim();
      if (text.length > 180) text = text.substring(0, 180);
      picked.add(
        HtmlMotionMoment(
          start: start,
          end: end,
          spoken: text.isEmpty ? 'visual beat' : text,
          reason: 'gap',
        ),
      );
      occ.add(win);
    }
  }

  picked.sort((a, b) => a.start.compareTo(b.start));
  return picked;
}

/// Window yang sudah terisi (B-roll / pack). Android belum punya overlay-clip terpisah.
List<SceneWindow> collectOccupiedWindows({
  required List<({double start, double end})> brollSlots,
}) => [for (final s in brollSlots) SceneWindow(s.start, s.end)];
