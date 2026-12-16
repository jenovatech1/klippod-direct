import '../models/clip_models.dart';
import 'transcript_cleaner.dart';

const _maxClip = Duration(minutes: 3);
const _startSnapMax = Duration(seconds: 2);

bool looksLikeSentenceEnd(String text) {
  return RegExp(r'''[.!?…]"?\s*$''').hasMatch(text.trim());
}

bool _looksLikeSentenceStart(String text) {
  final t = text.trim();
  if (t.isEmpty) return false;
  return RegExp(r'''^["'(\[]?[A-ZÀ-ÖØ-ÝА-Я]''').hasMatch(t) ||
      RegExp(r'''^["'(\[]?\d''').hasMatch(t);
}

bool clipWindowLooksIncomplete(ClipSegment clip, TranscriptResult transcript) {
  final cues = cleanSubtitleCues(transcript.cues);
  final end = clip.end ?? Duration.zero;
  final near = cues
      .where(
        (c) =>
            c.end <= end + const Duration(milliseconds: 150) &&
            c.end >= end - const Duration(milliseconds: 2500),
      )
      .toList();
  if (near.isEmpty) return true;
  final last = near.last;
  if (!looksLikeSentenceEnd(last.text)) return true;
  if (RegExp(
    r'(jadi|karena|tapi|nah|kemudian|lalu|misalnya)\s*$',
    caseSensitive: false,
  ).hasMatch(last.text.trim())) {
    return true;
  }
  return false;
}

Duration _snapStartToSentence(
  List<SubtitleCue> cues,
  Duration start,
  Duration end,
) {
  final hardMin = start > _startSnapMax ? start - _startSnapMax : Duration.zero;
  final before = cues
      .where(
        (c) =>
            c.end <= start + const Duration(milliseconds: 200) &&
            c.start >= hardMin - const Duration(milliseconds: 50),
      )
      .toList();
  if (before.isEmpty) {
    final overlapping = cues
        .where(
          (c) =>
              c.end > start - const Duration(milliseconds: 50) &&
              c.start < end + const Duration(milliseconds: 50),
        )
        .toList();
    if (overlapping.isNotEmpty) {
      final first = overlapping.first;
      if (first.start < start &&
          first.start >= hardMin &&
          start - first.start <= _startSnapMax) {
        return first.start;
      }
    }
    return start;
  }
  var best = start;
  for (var i = before.length - 1; i >= 0; i--) {
    final u = before[i];
    final prev = i > 0 ? before[i - 1] : null;
    final afterPause =
        prev == null ||
        u.start - prev.end >= const Duration(milliseconds: 350);
    if (_looksLikeSentenceStart(u.text) ||
        afterPause ||
        (prev != null && looksLikeSentenceEnd(prev.text))) {
      if (start - u.start <= _startSnapMax + const Duration(milliseconds: 50)) {
        best = u.start;
      }
      break;
    }
    if (start - u.start <= _startSnapMax + const Duration(milliseconds: 50)) {
      best = u.start;
    }
  }
  return best < start ? best : start;
}

/// Snap start ke awal kalimat + geser end ke akhir unit pembahasan.
List<ClipSegment> extendClipsToPayoff(
  List<ClipSegment> clips,
  TranscriptResult transcript, {
  required AiClipDurationPreset preset,
}) {
  final cues = cleanSubtitleCues(transcript.cues);
  if (cues.isEmpty) return clips;

  final maxSpan = preset.maxDuration > _maxClip ? _maxClip : preset.maxDuration;
  final aggressive = preset == AiClipDurationPreset.fullContext;
  final soft = preset == AiClipDurationPreset.autoRange;
  final limitUnits = aggressive
      ? 12
      : soft
      ? 6
      : 3;

  final refined = <ClipSegment>[];
  for (final clip in clips) {
    var start = clip.start ?? Duration.zero;
    var end = clip.end ?? start;
    if (end <= start) {
      refined.add(clip);
      continue;
    }

    final originalStart = start;
    start = _snapStartToSentence(cues, start, end);

    final incomplete = clipWindowLooksIncomplete(
      clip.copyWith(start: start, end: end),
      TranscriptResult(text: transcript.text, cues: cues),
    );
    if (!aggressive && !incomplete && start >= originalStart) {
      if (start == originalStart) {
        refined.add(clip);
      } else {
        refined.add(clip.copyWith(start: start));
      }
      continue;
    }

    final hardMax = start + maxSpan;
    final after = cues
        .where(
          (c) =>
              c.start >= end - const Duration(milliseconds: 350) &&
              c.end <= hardMax + const Duration(milliseconds: 50),
        )
        .toList();

    var newEnd = end;
    if (after.isEmpty) {
      final overlapping = cues
          .where(
            (c) =>
                c.end > start - const Duration(milliseconds: 50) &&
                c.start < end + const Duration(milliseconds: 50),
          )
          .toList();
      if (overlapping.isNotEmpty) {
        final last = overlapping.last;
        if (last.end > end && last.end <= hardMax) newEnd = last.end;
      }
    } else {
      var count = 0;
      for (final u in after) {
        if (u.end > hardMax) break;
        newEnd = u.end;
        count++;
        if (looksLikeSentenceEnd(u.text) &&
            !RegExp(
              r'(jadi|karena|tapi|nah)\s*$',
              caseSensitive: false,
            ).hasMatch(u.text.trim())) {
          break;
        }
        if (count >= limitUnits) break;
      }
    }

    if (newEnd - start > _maxClip) newEnd = start + _maxClip;

    final startChanged = start < originalStart;
    final endChanged = newEnd > end + const Duration(milliseconds: 200);
    if (!startChanged && !endChanged) {
      refined.add(clip);
    } else {
      refined.add(
        clip.copyWith(
          start: start,
          end: endChanged ? newEnd : end,
        ),
      );
    }
  }

  // Hindari overlap kasar
  final byTime = [...refined]
    ..sort((a, b) => (a.start ?? Duration.zero).compareTo(b.start ?? Duration.zero));
  for (var i = 0; i < byTime.length - 1; i++) {
    final cur = byTime[i];
    final next = byTime[i + 1];
    final curEnd = cur.end ?? Duration.zero;
    final nextStart = next.start ?? Duration.zero;
    if (curEnd > nextStart - const Duration(milliseconds: 400)) {
      final minEnd = (cur.start ?? Duration.zero) + const Duration(seconds: 8);
      final trimmed = nextStart - const Duration(milliseconds: 500);
      final end = trimmed > minEnd ? trimmed : minEnd;
      byTime[i] = cur.copyWith(end: end);
    }
  }

  final byIndex = {for (final c in byTime) c.index: c};
  return [for (final c in refined) byIndex[c.index] ?? c];
}
