import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/ui/preview/editor_timeline.dart';

void main() {
  testWidgets('timeline renders layered cues and seeks', (tester) async {
    double? seekMs;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: EditorTimelineStrip(
              playMs: 1000,
              durationMs: 10000,
              trimStartMs: 0,
              trimEndMs: 10000,
              hasBgm: true,
              hasSubtitles: true,
              subtitleCues: const [
                SubtitleCue(
                  start: Duration(seconds: 1),
                  end: Duration(seconds: 3),
                  text: 'Caption',
                ),
              ],
              brollBlocks: const [
                BrollTimelineBlock(
                  id: 'b1',
                  startMs: 3000,
                  endMs: 6000,
                  label: 'Cutaway',
                ),
              ],
              onSeek: (value) => seekMs = value,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Cutaway'), findsOneWidget);
    expect(find.text('BGM'), findsNWidgets(2));
    expect(find.text('Subs'), findsNWidgets(2));

    final timeline = find.byType(EditorTimelineStrip);
    final topLeft = tester.getTopLeft(timeline);
    await tester.tapAt(topLeft + const Offset(250, 12));
    expect(seekMs, isNotNull);
    expect(seekMs!, closeTo(3678, 200));
  });

  testWidgets('B-roll block can move and resize', (tester) async {
    String? movedId;
    String? resizedId;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: EditorTimelineStrip(
              playMs: 0,
              durationMs: 10000,
              trimStartMs: 0,
              trimEndMs: 10000,
              brollBlocks: const [
                BrollTimelineBlock(
                  id: 'b1',
                  startMs: 2000,
                  endMs: 5000,
                  label: 'Cutaway',
                ),
              ],
              selectedBrollId: 'b1',
              armedBrollId: 'b1',
              onSeek: (_) {},
              onBrollMoved: (id, _, __) => movedId = id,
              onBrollResized: (id, _, __) => resizedId = id,
            ),
          ),
        ),
      ),
    );

    final moveGesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('broll-block-b1'))),
    );
    await moveGesture.moveBy(const Offset(20, 0));
    await moveGesture.moveBy(const Offset(20, 0));
    await moveGesture.up();
    expect(movedId, 'b1');

    final resizeGesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('broll-right-b1'))),
    );
    await resizeGesture.moveBy(const Offset(20, 0));
    await resizeGesture.moveBy(const Offset(15, 0));
    await resizeGesture.up();
    expect(resizedId, 'b1');
  });
}
