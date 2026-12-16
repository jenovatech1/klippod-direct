import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_draft.dart';
import 'package:klippod/models/clip_scene.dart';
import 'package:klippod/utils/clip_timeline_map.dart';

void main() {
  group('ClipScene', () {
    test('round-trips absolute source range', () {
      const scene = ClipScene(
        id: 'scene-a',
        sourceStart: Duration(seconds: 12),
        sourceEnd: Duration(seconds: 19),
      );

      expect(scene.duration, const Duration(seconds: 7));
      expect(ClipScene.fromJson(scene.toJson()), scene);
    });
  });

  group('ClipTimelineMap', () {
    const scenes = [
      ClipScene(
        id: 'a',
        sourceStart: Duration(seconds: 10),
        sourceEnd: Duration(seconds: 15),
      ),
      ClipScene(
        id: 'b',
        sourceStart: Duration(seconds: 30),
        sourceEnd: Duration(seconds: 38),
      ),
    ];

    test('maps concatenated output to absolute source time', () {
      final map = ClipTimelineMap(scenes);

      expect(map.outputDuration, const Duration(seconds: 13));
      expect(
        map.sourceTimeAt(const Duration(seconds: 3)),
        const Duration(seconds: 13),
      );
      expect(
        map.sourceTimeAt(const Duration(seconds: 7)),
        const Duration(seconds: 32),
      );
    });

    test('maps a scene source time back to output', () {
      final map = ClipTimelineMap(scenes);

      expect(
        map.outputTimeForSource('b', const Duration(seconds: 34)),
        const Duration(seconds: 9),
      );
      expect(map.outputTimeForSource('b', const Duration(seconds: 29)), isNull);
    });
  });

  group('ClipDraft schema v3', () {
    test('migrates legacy start/end into one scene', () {
      final draft = ClipDraft.fromJson({
        'schemaVersion': 2,
        'draftId': 'legacy',
        'localPath': '/video.mp4',
        'startMs': 4000,
        'endMs': 11000,
      });

      expect(draft.schemaVersion, 3);
      expect(draft.scenes, [
        const ClipScene(
          id: 'scene-0',
          sourceStart: Duration(seconds: 4),
          sourceEnd: Duration(seconds: 11),
        ),
      ]);
    });

    test('round-trips ordered scenes and sums output duration', () {
      final draft = ClipDraft.fromJson({
        'schemaVersion': 3,
        'draftId': 'multi',
        'localPath': '/video.mp4',
        'startMs': 1000,
        'endMs': 20000,
        'scenes': [
          {'id': 'first', 'sourceStartMs': 1000, 'sourceEndMs': 5000},
          {'id': 'second', 'sourceStartMs': 12000, 'sourceEndMs': 15000},
        ],
      });
      final restored = ClipDraft.fromJson(draft.toJson());

      expect(restored.scenes, draft.scenes);
      expect(restored.clipDuration, const Duration(seconds: 7));
    });
  });
}
