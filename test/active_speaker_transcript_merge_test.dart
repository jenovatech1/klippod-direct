import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/auto_focus_result.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/active_speaker_planner.dart';
import 'package:klippod/utils/transcript_merge.dart';

AutoFocusFaceBox _face(double cx, double? mouth) => AutoFocusFaceBox(
  cx: cx,
  cy: 0.4,
  w: 0.12,
  h: 0.2,
  score: 1,
  mouthOpen: mouth,
);

/// Wajah kiri bicara 0–6 dtk, kanan bicara 6–12 dtk (5 fps).
List<SpeakerFrameSample> _twoSpeakers({bool mouths = true}) {
  final out = <SpeakerFrameSample>[];
  for (var i = 0; i < 60; i++) {
    final t = i / 5;
    final talk = (i.isEven ? 0.45 : 0.15);
    const still = 0.2;
    final leftTalks = t < 6;
    out.add(
      SpeakerFrameSample(
        t: t,
        faces: [
          _face(0.3, mouths ? (leftTalks ? talk : still) : null),
          _face(0.7, mouths ? (leftTalks ? still : talk) : null),
        ],
      ),
    );
  }
  return out;
}

SubtitleCue _cue(double s, double e, String text) => SubtitleCue(
  start: Duration(milliseconds: (s * 1000).round()),
  end: Duration(milliseconds: (e * 1000).round()),
  text: text,
);

void main() {
  group('planActiveSpeaker', () {
    test('switches to the person who talks and holds >= 1s', () {
      final plan = planActiveSpeaker(
        samples: _twoSpeakers(),
        durationSec: 12,
        voiceAt: (_) => 1,
      );
      expect(plan.usable, isTrue);
      expect(plan.runs.length, 2);
      expect(plan.runs.first.cx, closeTo(0.3, 0.01));
      expect(plan.runs.last.cx, closeTo(0.7, 0.01));
      expect(plan.runs.last.start, closeTo(6, 0.6));
      expect(plan.runs.every((r) => r.duration >= 1), isTrue);
    });

    test('ignores a short blip under 1s', () {
      final samples = _twoSpeakers();
      // Kanan bicara singkat 0,4 dtk di detik 2.
      for (var i = 10; i < 12; i++) {
        final s = samples[i];
        samples[i] = SpeakerFrameSample(
          t: s.t,
          faces: [_face(0.3, 0.2), _face(0.7, i.isEven ? 0.45 : 0.15)],
        );
      }
      final plan = planActiveSpeaker(
        samples: samples,
        durationSec: 12,
        voiceAt: (_) => 1,
      );
      expect(plan.usable, isTrue);
      expect(plan.runs.length, 2);
    });

    test('falls back when only one face', () {
      final samples = [
        for (var i = 0; i < 30; i++)
          SpeakerFrameSample(t: i / 5, faces: [_face(0.5, i.isEven ? 0.4 : 0.1)]),
      ];
      final plan = planActiveSpeaker(samples: samples, durationSec: 6);
      expect(plan.usable, isFalse);
      expect(plan.fallbackReason, isNotNull);
    });

    test('falls back when mouths not readable', () {
      final plan = planActiveSpeaker(
        samples: _twoSpeakers(mouths: false),
        durationSec: 12,
      );
      expect(plan.usable, isFalse);
    });

    test('falls back when nobody speaks (silent audio)', () {
      final plan = planActiveSpeaker(
        samples: _twoSpeakers(),
        durationSec: 12,
        voiceAt: (_) => 0,
      );
      expect(plan.usable, isFalse);
    });

    test('caps number of runs', () {
      final samples = <SpeakerFrameSample>[];
      for (var i = 0; i < 300; i++) {
        final t = i / 5;
        final leftTalks = (t ~/ 1.2).isEven;
        final talk = i.isEven ? 0.45 : 0.15;
        samples.add(
          SpeakerFrameSample(
            t: t,
            faces: [
              _face(0.3, leftTalks ? talk : 0.2),
              _face(0.7, leftTalks ? 0.2 : talk),
            ],
          ),
        );
      }
      final plan = planActiveSpeaker(
        samples: samples,
        durationSec: 60,
        voiceAt: (_) => 1,
      );
      expect(plan.usable, isTrue);
      expect(plan.runs.length, lessThanOrEqualTo(20));
      expect(plan.runs.first.start, 0);
      expect(plan.runs.last.end, 60);
      for (var i = 1; i < plan.runs.length; i++) {
        expect(plan.runs[i].start, plan.runs[i - 1].end);
      }
    });
  });

  group('mergeWindowCues', () {
    test('drops duplicated lines in the overlap area', () {
      // Jendela 1: 0–52:00, jendela 2: 51:50–60:00 (overlap 10 dtk).
      const w1End = 3120.0, w2Start = 3110.0;
      final merged = mergeWindowCues([
        (
          start: Duration.zero,
          end: const Duration(seconds: 3120),
          cues: [
            _cue(3100, 3104, 'kita lanjut ke bagian berikutnya'),
            _cue(3108, 3113, 'jadi intinya begini teman teman'),
            _cue(3116, w1End, 'yang paling penting adalah'),
          ],
        ),
        (
          start: const Duration(seconds: 3110),
          end: const Duration(seconds: 3600),
          cues: [
            _cue(w2Start, 3113, 'intinya begini teman teman'),
            _cue(3116.2, 3121, 'yang paling penting adalah konsisten'),
            _cue(3125, 3130, 'oke berikutnya'),
          ],
        ),
      ]);
      final texts = merged.map((c) => c.text).toList();
      expect(texts.where((t) => t.contains('intinya begini')).length, 1);
      expect(texts.where((t) => t.contains('paling penting')).length, 1);
      expect(texts.last, 'oke berikutnya');
      for (var i = 1; i < merged.length; i++) {
        expect(
          merged[i].start >= merged[i - 1].start,
          isTrue,
          reason: 'sorted',
        );
      }
    });

    test('keeps repeated phrases away from the seam', () {
      final merged = mergeWindowCues([
        (
          start: Duration.zero,
          end: const Duration(seconds: 100),
          cues: [_cue(10, 12, 'iya betul'), _cue(11.5, 13, 'iya betul')],
        ),
      ]);
      expect(merged.length, 2);
    });
  });
}
