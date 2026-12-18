import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/speech_hook.dart';
import 'package:klippod/ui/style_reference.dart';
import 'package:klippod/ui/clip_inspect.dart';
import 'package:klippod/ui/moment_deck.dart';
import 'package:flutter/material.dart';

void main() {
  const first = SubtitleCue(
    start: Duration.zero,
    end: Duration(seconds: 2),
    text: 'Kita mulai hari ini.',
  );
  const punch = SubtitleCue(
    start: Duration(seconds: 7),
    end: Duration(seconds: 10),
    text: 'Saya rugi 100 juta!',
    wordTimings: [
      SubtitleWordTiming(
        word: 'Saya',
        start: Duration(seconds: 7),
        end: Duration(milliseconds: 7350),
      ),
    ],
  );
  test('duplicate quote and preserve timestamps', () {
    expect(speechHook([first], const Duration(seconds: 5)), isNull);
    expect(speechHook([first, punch], const Duration(seconds: 14)), punch);
    final result = hookTimeline([first, punch], punch);
    expect(result.map((c) => c.start.inSeconds), [0, 3, 10]);
    expect(result.last.wordTimings!.first.start.inSeconds, 10);
    expect(result.first.wordTimings!.first.start, Duration.zero);
    expect(
      hookScenes(
        const Duration(seconds: 30),
        const Duration(seconds: 60),
        punch,
      ).first.sourceStart.inSeconds,
      37,
    );
  });
  test('exact campaign tokens and seconds', () {
    expect(campaignTags('Hai @Brand #Wow #wow.'), {'@brand', '#wow'});
    expect(campaignTags('#wowbanget').contains('#wow'), false);
    expect(campaignSeconds('Minimal 2 menit'), 120);
    expect(campaignSeconds('2 hari'), 0);
  });
  test('blank reference avoids claiming text detection', () {
    expect(readStyle(Uint8List(96 * 160 * 3)).detected, false);
    final f = Uint8List(96 * 160 * 3);
    for (int y = 112; y < 120; y++)
      for (int x = 20; x < 70; x += 2) {
        f[(96 * y + x) * 3] = 255;
        f[(96 * y + x) * 3 + 1] = 230;
      }
    expect(readStyle(f).pop, true);
    expect(readStyle(f).y, closeTo(.72, .04));
  });
  testWidgets('review commits only kept items', (t) async {
    Set<int>? out;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              out = await reviewMoments(
                context,
                [
                  for (var i = 0; i < 2; i++)
                    ClipSegment(
                      index: i,
                      start: Duration.zero,
                      end: const Duration(seconds: 20),
                      caption: 'Judul $i',
                    ),
                ],
                {0, 1},
                (i) => Text('Video $i'),
              );
            },
            child: const Text('Go'),
          ),
        ),
      ),
    );
    await t.tap(find.text('Go'));
    await t.pumpAndSettle();
    await t.tap(find.text('Lewati'));
    await t.pumpAndSettle();
    expect(find.text('Video 1'), findsOneWidget);
    await t.tap(find.text('Simpan (1)'));
    await t.pumpAndSettle();
    expect(out, {1});
  });
}
