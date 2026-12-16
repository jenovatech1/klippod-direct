import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/apple_mix_ass.dart';
import 'package:klippod/services/apple_mix_design.dart';
import 'package:klippod/services/rounded_story.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/utils/overlay_text_layout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final pipeline = VideoPipeline();
  const baseStyle = SubtitleStyle(
    textColor: Colors.white,
    backgroundColor: Colors.transparent,
  );

  List<String> dialogues(String ass) =>
      ass.split('\n').where((line) => line.startsWith('Dialogue:')).toList();

  double milliseconds(String timestamp) {
    final parts = timestamp.split(':');
    return (int.parse(parts[0]) * 3600 +
            int.parse(parts[1]) * 60 +
            double.parse(parts[2])) *
        1000;
  }

  String generate(
    List<SubtitleCue> cues, {
    SubtitleCaptionStyle caption = SubtitleCaptionStyle.basic,
    int durationMs = 30000,
  }) => pipeline
      .generateSubtitleAss(
        cues: cues,
        style: baseStyle.copyWith(captionStyle: caption),
        totalDuration: Duration(milliseconds: durationMs),
        posX: 540,
        posY: 1500,
        playResX: 1080,
        playResY: 1920,
      )
      .content;

  test(
    'contiguous cues keep their speech times without cumulative padding',
    () {
      final cues = List.generate(
        10,
        (i) => SubtitleCue(
          start: Duration(seconds: i),
          end: Duration(seconds: i + 1),
          text: 'kata$i',
        ),
      );
      final events = dialogues(
        generate(cues.reversed.toList(), durationMs: 10000),
      );
      expect(events, hasLength(10));
      for (var i = 0; i < events.length; i++) {
        final fields = events[i].split(',');
        expect(milliseconds(fields[1]), i * 1000);
        expect(milliseconds(fields[2]), (i + 1) * 1000);
      }
    },
  );

  test('padding may fill silence but never push the next cue later', () {
    final events = dialogues(
      generate(const [
        SubtitleCue(
          start: Duration.zero,
          end: Duration(seconds: 1),
          text: 'awal',
        ),
        SubtitleCue(
          start: Duration(milliseconds: 1050),
          end: Duration(seconds: 2),
          text: 'akhir',
        ),
      ]),
    );
    expect(milliseconds(events.first.split(',')[2]), 1050);
    expect(milliseconds(events.last.split(',')[1]), 1050);
  });

  test(
    'clip-relative leading silence and word timings survive normalization',
    () {
      const cues = [
        SubtitleCue(
          start: Duration(seconds: 5),
          end: Duration(seconds: 7),
          text: 'halo',
          wordTimings: [
            SubtitleWordTiming(
              word: 'halo',
              start: Duration(seconds: 5),
              end: Duration(seconds: 7),
            ),
          ],
        ),
      ];
      final result = pipeline.normalizeSubtitleCuesForRender(
        cues,
        clipLen: const Duration(seconds: 10),
      );
      expect(result.first.start, const Duration(seconds: 5));
      expect(result.first.wordTimings!.first.start, const Duration(seconds: 5));
      final repeated = pipeline.normalizeSubtitleCuesForRender(
        result,
        clipLen: const Duration(seconds: 10),
      );
      expect(repeated.first.start, result.first.start);
    },
  );

  test(
    'source-relative timestamps rebase only with an explicit time origin',
    () {
      const cues = [
        SubtitleCue(
          start: Duration(seconds: 105),
          end: Duration(seconds: 107),
          text: 'halo',
          wordTimings: [
            SubtitleWordTiming(
              word: 'halo',
              start: Duration(seconds: 105),
              end: Duration(seconds: 107),
            ),
          ],
        ),
      ];
      final result = pipeline.normalizeSubtitleCuesForRender(
        cues,
        sourceTimeOrigin: const Duration(seconds: 100),
        clipLen: const Duration(seconds: 10),
      );
      expect(result.first.start, const Duration(seconds: 5));
      expect(result.first.end, const Duration(seconds: 7));
      expect(result.first.wordTimings!.first.end, const Duration(seconds: 7));
    },
  );

  test(
    'normalization trims overflow without manufacturing out-of-range cues',
    () {
      final result = pipeline.normalizeSubtitleCuesForRender(const [
        SubtitleCue(
          start: Duration(seconds: -2),
          end: Duration(seconds: -1),
          text: 'before',
        ),
        SubtitleCue(
          start: Duration(milliseconds: 990),
          end: Duration(seconds: 2),
          text: 'tail',
        ),
        SubtitleCue(
          start: Duration(seconds: 2),
          end: Duration(seconds: 3),
          text: 'after',
        ),
      ], clipLen: const Duration(seconds: 1));
      expect(result, hasLength(1));
      expect(result.single.start, const Duration(milliseconds: 990));
      expect(result.single.end, const Duration(seconds: 1));
    },
  );

  for (final caption in SubtitleCaptionStyle.values.where(
    (c) =>
        c != SubtitleCaptionStyle.appleMix &&
        c != SubtitleCaptionStyle.roundedStory,
  )) {
    test('${caption.name}: short final word generates bounded ASS', () {
      const words = ['satu', 'dua', 'tiga', 'empat', 'lima', 'enam'];
      final cue = SubtitleCue(
        start: Duration.zero,
        end: const Duration(milliseconds: 600),
        text: words.join(' '),
        wordTimings: List.generate(
          6,
          (i) => SubtitleWordTiming(
            word: words[i],
            start: Duration(milliseconds: i == 0 ? 0 : 550 + (i - 1) * 10),
            end: Duration(milliseconds: i == 0 ? 550 : 550 + i * 10),
          ),
        ),
      );
      final ass = generate([cue], caption: caption, durationMs: 600);
      expect(dialogues(ass), isNotEmpty);
      for (final event in dialogues(ass)) {
        final fields = event.split(',');
        expect(milliseconds(fields[1]), inInclusiveRange(0, 600));
        expect(milliseconds(fields[2]), inInclusiveRange(0, 600));
        expect(
          milliseconds(fields[2]),
          greaterThanOrEqualTo(milliseconds(fields[1])),
        );
      }
      expect(ass.toLowerCase(), contains('enam'));
      if (caption == SubtitleCaptionStyle.basic) {
        final frames = dialogues(ass);
        for (var i = 1; i < frames.length; i++) {
          expect(
            milliseconds(frames[i].split(',')[1]),
            greaterThanOrEqualTo(milliseconds(frames[i - 1].split(',')[2])),
          );
        }
      }
    });
  }

  test('ASS rounding carries into the next second', () {
    final event = dialogues(
      generate(const [
        SubtitleCue(
          start: Duration(milliseconds: 995),
          end: Duration(seconds: 2),
          text: 'halo',
        ),
      ]),
    ).single;
    expect(event.split(',')[1], '0:00:01.00');
  });

  test(
    'overlay retains every word and scales identically in preview/export',
    () {
      const text = 'satu dua tiga empat lima enam tujuh delapan';
      final large = OverlayTextLayout.fit(
        text: text,
        frameWidth: 1080,
        widthFraction: .8,
      );
      final small = OverlayTextLayout.fit(
        text: text,
        frameWidth: 270,
        widthFraction: .8,
      );
      expect(large.text, text);
      expect(small.text, text);
      expect(small.fontSize * 4, closeTo(large.fontSize, .001));
      // Flutter rounds line heights to physical pixels at each canvas size.
      expect(small.height * 4, closeTo(large.height, 4));
      final painter = TextPainter(
        text: TextSpan(
          text: large.text,
          style: OverlayTextLayout.style(large.fontSize),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: large.maxTextWidth);
      expect(painter.computeLineMetrics().length, lessThanOrEqualTo(2));
      painter.dispose();
      final longText = List.filled(100, 'panjang').join(' ');
      expect(
        OverlayTextLayout.fit(
          text: longText,
          frameWidth: 1080,
          widthFraction: .2,
        ).text,
        longText,
      );
    },
  );

  group('special subtitle template tuning', () {
    setUpAll(AppleMixFonts.ensureLoaded);
    const segments = [
      AppleMixSegIn(start: 0, end: 3, text: 'satu dua tiga empat'),
    ];
    const cues = [
      SubtitleCue(
        start: Duration.zero,
        end: Duration(seconds: 3),
        text: 'satu dua tiga empat',
      ),
    ];

    test(
      'Kinetic Mix layout applies font scale and requested block center',
      () {
        final beat = buildAppleMixBeats(segments, 3).first;
        final native = appleMixLayout(beat, 1080, 1920);
        final tuned = appleMixLayout(
          beat,
          1080,
          1920,
          fontScale: .8,
          verticalOffset: .4,
        );
        expect(tuned.first.fs, closeTo(native.first.fs * .8, .001));
        final top = tuned
            .map((l) => l.y - l.fs * l.design.leading / 2)
            .reduce((a, b) => a < b ? a : b);
        final bottom = tuned
            .map((l) => l.y + l.fs * l.design.leading / 2)
            .reduce((a, b) => a > b ? a : b);
        expect((top + bottom) / 2, closeTo(1920 * .4, .001));
      },
    );

    test(
      'Rounded Story layout applies font scale and requested block center',
      () {
        final beat = roundedStoryPlan(segments, 3).first;
        final native = roundedStoryLines(beat, 1080, 1920);
        final tuned = roundedStoryLines(
          beat,
          1080,
          1920,
          fontScale: .8,
          verticalOffset: .4,
        );
        expect(tuned.first.fs, closeTo(native.first.fs * .8, .001));
        final top = tuned
            .map((l) => l.y - l.height / 2)
            .reduce((a, b) => a < b ? a : b);
        final bottom = tuned
            .map((l) => l.y + l.height / 2)
            .reduce((a, b) => a > b ? a : b);
        expect((top + bottom) / 2, closeTo(1920 * .4, .001));
      },
    );

    for (final caption in [
      SubtitleCaptionStyle.appleMix,
      SubtitleCaptionStyle.roundedStory,
    ]) {
      test(
        '${caption.name}: export uses tuning including explicit beat rebuilds',
        () {
          final style = baseStyle.copyWith(
            captionStyle: caption,
            verticalOffset: .4,
            fontSize: 44,
          );
          String build(SubtitleStyle s, {List<AppleMixBeat>? beats}) =>
              pipeline.generateTemplateSubtitleAss(
                cues: cues,
                style: s,
                duration: 3,
                width: 1080,
                height: 1920,
                beats: beats,
              );
          final ass = build(style);
          expect(dialogues(ass), isNotEmpty);
          expect(build(style.copyWith(verticalOffset: .8)), isNot(ass));
          expect(build(style.copyWith(fontSize: 56)), isNot(ass));
          expect(build(style, beats: buildAppleMixBeats(segments, 3)), ass);
        },
      );
    }

    test('extreme tuning keeps caption blocks inside the canvas', () {
      final kinetic = buildAppleMixBeats(segments, 3).first;
      final rounded = roundedStoryPlan(segments, 3).first;
      for (final offset in [0.0, 1.0]) {
        for (final line in appleMixLayout(
          kinetic,
          1080,
          1920,
          fontScale: 3,
          verticalOffset: offset,
        )) {
          expect(
            line.y - line.fs * line.design.leading / 2,
            greaterThanOrEqualTo(0),
          );
          expect(
            line.y + line.fs * line.design.leading / 2,
            lessThanOrEqualTo(1920),
          );
        }
        for (final line in roundedStoryLines(
          rounded,
          1080,
          1920,
          fontScale: 3,
          verticalOffset: offset,
        )) {
          expect(line.y - line.height / 2, greaterThanOrEqualTo(0));
          expect(line.y + line.height / 2, lessThanOrEqualTo(1920));
        }
      }
    });
  });
}
