import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/apple_mix_ass.dart';
import 'package:klippod/services/html_motion_broll_plan.dart';
import 'package:klippod/services/html_motion_service.dart';
import 'package:klippod/services/html_motion_sfx.dart';
import 'package:klippod/services/html_motion_speech.dart';
import 'package:klippod/services/html_motion_timing.dart';
import 'package:klippod/utils/wav_pcm.dart';

String _doc(int beats) {
  final sections = [
    for (var i = 0; i < beats; i++)
      '<section data-klip-beat="$i"><p data-klip-context>a</p><p data-klip-highlight>b</p></section>',
  ].join();
  return '<!DOCTYPE html><html><head></head><body><div id="klip-scene">$sections</div>'
      '<script>window.__klipSeek=function(t){};</script>'
      '${'x' * 80}</body></html>';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parseHtmlMotionJson', () {
    test('parses sfxCues and drops invalid ones', () {
      final raw = jsonEncode({
        'title': 'T',
        'durationSec': 12,
        'spoken': ['a b', 'c d'],
        'beatTimes': [0, 6, 12],
        'sfxCues': [
          {'at': 1.4, 'kind': 'text'},
          {'at': 3, 'kind': 'bogus'},
          {'at': 99, 'kind': 'move'},
          {'at': 8, 'kind': 'impact'},
        ],
        'html': _doc(2),
      });
      final r = parseHtmlMotionJson(raw);
      expect(r.sfxCues.map((c) => c.kind), ['text', 'impact']);
      expect(r.beatTimes, [0, 6, 12]);
    });

    test('rejects beatTimes that do not end on durationSec', () {
      final raw = jsonEncode({
        'durationSec': 12,
        'spoken': ['a', 'b'],
        'beatTimes': [0, 6, 11],
        'html': _doc(2),
      });
      expect(() => parseHtmlMotionJson(raw), throwsException);
    });

    test('presentation requires one scene per beat', () {
      expect(() => addMotionPresentation(_doc(1), [0, 5, 10]), throwsException);
      final ok = ensureSeekableHtml(
        addMotionPresentation(_doc(2), [0, 5, 10]),
        10,
      );
      expect(ok, contains('data-klip-presentation'));
      expect(ok, contains('data-klip-seek'));
      expect(ok, contains('var D = 10;'));
    });

    test('broll hit parse clamps duration and forces one beat', () {
      final r = finalizeBrollHitHtml(
        parseHtmlMotionBrollHitJson(
          jsonEncode({'durationSec': 30, 'spoken': ['x', 'y'], 'html': _doc(1)}),
        ),
      );
      expect(r.durationSec, 6.5);
      expect(r.spoken, ['x']);
      expect(r.beatTimes, [0, 6.5]);
    });
  });

  group('timeline + sfx', () {
    test('timeline stretches beats to audio duration', () {
      final t = buildMotionTimeline([0, 5, 15], [1, 3], 8);
      expect(t[0].audioEnd, closeTo(2, 1e-9));
      expect(t[1].audioEnd, 8);
      expect(visualTimeAt(1, t), closeTo(2.5, 1e-9));
      expect(visualTimeAt(0, t), 0);
    });

    test('planMotionSfx spaces events and honours disabled', () {
      final t = buildMotionTimeline([0, 10, 20], [5, 5], 20);
      expect(planMotionSfx(false, const [], t), isEmpty);
      final events = planMotionSfx(
        true,
        const [
          MotionCue(at: 3, kind: 'text'),
          MotionCue(at: 3.5, kind: 'impact'),
          MotionCue(at: 14, kind: 'move'),
        ],
        t,
      );
      expect(events.first.sound, 'open_001');
      for (var i = 1; i < events.length; i++) {
        expect(events[i].at - events[i - 1].at, greaterThanOrEqualTo(1.2));
      }
    });

    test('mixMotionSfx keeps length and adds energy', () async {
      final voice = WavPcm(
        sampleRate: 24000,
        channels: 1,
        samples: Int16List(24000 * 2),
      );
      final mixed = await mixMotionSfx(voice, const [
        MotionSfxEvent(at: 0.5, sound: 'motion_drop', gain: .18),
      ]);
      expect(mixed.samples.length, voice.samples.length);
      expect(mixed.samples.any((s) => s != 0), isTrue);
    });
  });

  group('uploaded narration', () {
    test('groups segments into >=5s beats', () {
      final n = narrationFromTranscript([
        (start: 0.0, end: 2.0, text: 'satu'),
        (start: 2.0, end: 4.0, text: 'dua'),
        (start: 6.0, end: 8.0, text: 'tiga'),
      ], 10);
      expect(n.spoken, ['satu dua', 'tiga']);
      expect(n.beatTimes, [0, 6, 10]);
      validateAudioNarration(n);
    });

    test('rejects out-of-range duration', () {
      expect(
        () => narrationFromTranscript([(start: 0.0, end: 1.0, text: 'a')], 3),
        throwsException,
      );
    });

    test('concat with gaps reports per-line durations', () {
      WavPcm line(int n) =>
          WavPcm(sampleRate: 24000, channels: 1, samples: Int16List(n));
      final mix = concatAudioWithGaps([line(24000), line(12000)], 0.12);
      expect(mix.durationsSec[0], closeTo(1.12, 1e-6));
      expect(mix.durationsSec[1], closeTo(0.5, 1e-6));
      expect(mix.wav.frames, 24000 + 2880 + 12000);
    });
  });

  group('html motion b-roll plan', () {
    test('max slots follow desktop rules', () {
      expect(suggestHtmlMotionMaxSlots(7), 0);
      expect(suggestHtmlMotionMaxSlots(60), 5);
      expect(suggestHtmlMotionMaxSlots(60, 2), 3);
    });

    test('moments avoid occupied windows', () {
      final moments = planHtmlMotionBrollMoments(
        durationSec: 60,
        segments: [
          (start: 10.0, end: 14.0, text: 'Tips penting 5 cara hemat uang bulanan kamu'),
        ],
        occupied: const [SceneWindow(20, 26)],
      );
      expect(moments, isNotEmpty);
      for (final m in moments) {
        expect(
          sceneWindowsConflict(
            SceneWindow(m.start, m.end),
            const SceneWindow(20, 26),
          ),
          isFalse,
        );
      }
      for (var i = 1; i < moments.length; i++) {
        expect(moments[i].start, greaterThanOrEqualTo(moments[i - 1].end));
      }
    });
  });
}
