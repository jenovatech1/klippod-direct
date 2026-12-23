import 'dart:math' as math;

import '../models/auto_focus_result.dart';

/// Satu sampel frame untuk mode "Ikuti pembicara" (waktu relatif awal klip).
class SpeakerFrameSample {
  final double t;
  final List<AutoFocusFaceBox> faces;

  const SpeakerFrameSample({required this.t, required this.faces});
}

/// Rentang waktu kamera diam di satu pembicara (posisi wajah ternormalisasi 0..1).
class SpeakerRun {
  final double start;
  final double end;
  final double cx;
  final double cy;
  final int speakerId;

  const SpeakerRun({
    required this.start,
    required this.end,
    required this.cx,
    required this.cy,
    required this.speakerId,
  });

  double get duration => end - start;
}

class ActiveSpeakerPlan {
  final List<SpeakerRun> runs;

  /// Alasan pakai fokus wajah biasa; null kalau [runs] bisa dipakai.
  final String? fallbackReason;

  const ActiveSpeakerPlan._(this.runs, this.fallbackReason);

  const ActiveSpeakerPlan.fallback(String reason) : this._(const [], reason);

  const ActiveSpeakerPlan.ok(List<SpeakerRun> runs) : this._(runs, null);

  bool get usable => fallbackReason == null && runs.isNotEmpty;
}

class _Obs {
  final double t;
  final AutoFocusFaceBox box;
  double movement = -1;

  _Obs(this.t, this.box);
}

class _Identity {
  final int id;
  final List<_Obs> obs = [];

  _Identity(this.id);

  _Obs get last => obs.last;
}

/// Pilih pembicara aktif per waktu: skor = gerak bibir × aktivitas suara.
///
/// [voiceAt] mengembalikan 0..1 (porsi frame bersuara di sekitar t); null kalau
/// audio tidak bisa dibaca — keputusan lalu hanya dari gerak bibir.
ActiveSpeakerPlan planActiveSpeaker({
  required List<SpeakerFrameSample> samples,
  required double durationSec,
  double Function(double t)? voiceAt,
  double minHoldSec = 1.0,
  double windowSec = 0.5,
  int maxRuns = 20,
}) {
  if (samples.length < 6 || durationSec <= 0) {
    return const ActiveSpeakerPlan.fallback('klip terlalu pendek');
  }

  final identities = _assignIdentities(samples);
  final minObs = math.max(3, (samples.length * 0.15).ceil());
  final valid = identities.where((id) {
    if (id.obs.length < minObs) return false;
    final areas = id.obs.map((o) => o.box.area).toList()..sort();
    return areas[areas.length ~/ 2] >= 0.006;
  }).toList();
  if (valid.length < 2) {
    return const ActiveSpeakerPlan.fallback('hanya 1 wajah terlihat');
  }

  var withMouth = 0, total = 0;
  for (final id in valid) {
    for (final o in id.obs) {
      total++;
      if (o.box.mouthOpen != null) withMouth++;
    }
  }
  if (total == 0 || withMouth / total < 0.5) {
    return const ActiveSpeakerPlan.fallback('gerak bibir tidak terbaca');
  }

  for (final id in valid) {
    for (var i = 1; i < id.obs.length; i++) {
      final a = id.obs[i - 1], b = id.obs[i];
      final ma = a.box.mouthOpen, mb = b.box.mouthOpen;
      if (ma == null || mb == null || b.t - a.t > 0.8) continue;
      b.movement = (mb - ma).abs();
    }
  }

  final minLip = voiceAt == null ? 0.045 : 0.025;
  final labels = List<int?>.filled(samples.length, null);
  for (var si = 0; si < samples.length; si++) {
    final t = samples[si].t;
    final voice = voiceAt == null ? 1.0 : voiceAt(t).clamp(0.0, 1.0);
    if (voice < 0.2) continue;
    int? bestId;
    var best = 0.0, second = 0.0, bestLip = 0.0;
    for (final id in valid) {
      var sum = 0.0;
      var n = 0;
      for (final o in id.obs) {
        if (o.movement < 0) continue;
        if ((o.t - t).abs() > windowSec) continue;
        sum += o.movement;
        n++;
      }
      if (n == 0) continue;
      final lip = sum / n;
      final score = lip * voice;
      if (score > best) {
        second = best;
        best = score;
        bestLip = lip;
        bestId = id.id;
      } else if (score > second) {
        second = score;
      }
    }
    if (bestId == null || bestLip < minLip) continue;
    if (second > 0 && best < second * 1.4) continue;
    labels[si] = bestId;
  }

  final decided = labels.whereType<int>().length;
  if (decided < math.max(3, samples.length * 0.1)) {
    return const ActiveSpeakerPlan.fallback('pembicara tidak jelas');
  }

  final firstLabel = labels.firstWhere((l) => l != null)!;
  int current = firstLabel;
  for (var i = 0; i < labels.length; i++) {
    if (labels[i] == null) {
      labels[i] = current;
    } else {
      current = labels[i]!;
    }
  }

  final runs = <_RunDraft>[];
  for (var i = 0; i < samples.length; i++) {
    final label = labels[i]!;
    final t = i == 0 ? 0.0 : samples[i].t;
    if (runs.isEmpty || runs.last.id != label) {
      if (runs.isNotEmpty) runs.last.end = t;
      runs.add(_RunDraft(label, t, durationSec));
    }
  }
  runs.last.end = durationSec;

  _mergeShortRuns(runs, minHoldSec);
  while (runs.length > maxRuns) {
    _mergeShortRuns(runs, runs.map((r) => r.duration).reduce(math.min) + 0.001);
  }

  final byId = {for (final id in valid) id.id: id};
  final out = <SpeakerRun>[];
  for (final r in runs) {
    final id = byId[r.id]!;
    var inRun = id.obs.where((o) => o.t >= r.start && o.t <= r.end).toList();
    if (inRun.isEmpty) inRun = id.obs;
    out.add(
      SpeakerRun(
        start: r.start,
        end: r.end,
        cx: _median(inRun.map((o) => o.box.cx)),
        cy: _median(inRun.map((o) => o.box.cy)),
        speakerId: r.id,
      ),
    );
  }
  return ActiveSpeakerPlan.ok(out);
}

class _RunDraft {
  final int id;
  double start;
  double end;

  _RunDraft(this.id, this.start, this.end);

  double get duration => end - start;
}

void _mergeShortRuns(List<_RunDraft> runs, double minHoldSec) {
  while (runs.length > 1) {
    var idx = -1;
    var shortest = double.infinity;
    for (var i = 0; i < runs.length; i++) {
      final d = runs[i].duration;
      if (d < minHoldSec && d < shortest) {
        shortest = d;
        idx = i;
      }
    }
    if (idx < 0) return;
    final prev = idx > 0 ? runs[idx - 1] : null;
    final next = idx < runs.length - 1 ? runs[idx + 1] : null;
    final run = runs[idx];
    if (prev != null && next != null && prev.id == next.id) {
      prev.end = next.end;
      runs.removeAt(idx + 1);
      runs.removeAt(idx);
    } else if (prev != null &&
        (next == null || prev.duration >= next.duration)) {
      prev.end = run.end;
      runs.removeAt(idx);
    } else {
      next!.start = run.start;
      runs.removeAt(idx);
    }
  }
}

List<_Identity> _assignIdentities(List<SpeakerFrameSample> samples) {
  final ids = <_Identity>[];
  var nextId = 0;
  for (final s in samples) {
    final faces = s.faces.where((f) => f.area >= 0.002).toList();
    final pairs = <(double, int, _Identity)>[];
    for (var fi = 0; fi < faces.length; fi++) {
      for (final id in ids) {
        if (s.t - id.last.t > 2.0) continue;
        final d = _dist(faces[fi], id.last.box);
        if (d < 0.15) pairs.add((d, fi, id));
      }
    }
    pairs.sort((a, b) => a.$1.compareTo(b.$1));
    final usedFaces = <int>{};
    final usedIds = <int>{};
    for (final (_, fi, id) in pairs) {
      if (usedFaces.contains(fi) || usedIds.contains(id.id)) continue;
      usedFaces.add(fi);
      usedIds.add(id.id);
      id.obs.add(_Obs(s.t, faces[fi]));
    }
    for (var fi = 0; fi < faces.length; fi++) {
      if (usedFaces.contains(fi)) continue;
      ids.add(_Identity(nextId++)..obs.add(_Obs(s.t, faces[fi])));
    }
  }
  return ids;
}

double _dist(AutoFocusFaceBox a, AutoFocusFaceBox b) {
  final dx = a.cx - b.cx, dy = a.cy - b.cy;
  return math.sqrt(dx * dx + dy * dy);
}

double _median(Iterable<double> values) {
  final list = values.toList()..sort();
  if (list.isEmpty) return 0.5;
  return list[list.length ~/ 2];
}
