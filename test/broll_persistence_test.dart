import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/broll_models.dart';
import 'package:klippod/models/clip_draft.dart';

void main() {
  group('BrollItem', () {
    test('normalizes timing and round-trips JSON', () {
      final item = BrollItem(
        id: ' item-1 ',
        mediaType: BrollMediaType.video,
        source: BrollSource.pexels,
        localPath: ' /support/broll_assets/item-1.mp4 ',
        startSeconds: -4,
        endSeconds: double.nan,
        sourceOffsetSeconds: -2,
        label: ' Scene ',
        query: ' city traffic ',
        remoteUrl: ' https://example.test/video.mp4 ',
      );

      expect(item.id, 'item-1');
      expect(item.startSeconds, 0);
      expect(item.endSeconds, BrollItem.minimumDurationSeconds);
      expect(item.sourceOffsetSeconds, 0);
      expect(BrollItem.fromJson(item.toJson()), item);
    });

    test('reads legacy millisecond timing', () {
      final item = BrollItem.fromJson({
        'id': 'legacy',
        'type': 'photo',
        'sourceType': 'local',
        'path': '/support/broll_assets/legacy.jpg',
        'startMs': 1250,
        'endMs': 4750,
        'sourceOffsetMs': 900,
      });

      expect(item.startSeconds, 1.25);
      expect(item.endSeconds, 4.75);
      expect(item.sourceOffsetSeconds, 0);
    });
  });

  group('ClipDraft B-roll migration', () {
    test('migrates legacy brollInsert to auto-fill', () {
      final draft = ClipDraft.fromJson({
        'draftId': 'legacy-draft',
        'schemaVersion': 1,
        'localPath': '/video.mp4',
        'startMs': 0,
        'endMs': 10000,
        'brollInsert': true,
      });

      expect(draft.schemaVersion, ClipDraft.currentSchemaVersion);
      expect(draft.brollInsert, isTrue);
      expect(draft.brollAutoFill, isTrue);
      expect(draft.brollItems, isEmpty);
    });

    test('round-trips B-roll fields', () {
      final original = ClipDraft.fromJson({
        'draftId': 'draft-2',
        'localPath': '/video.mp4',
        'startMs': 0,
        'endMs': 10000,
        'brollInsert': false,
        'brollAutoFill': true,
        'brollItems': [
          {
            'id': 'asset-1',
            'mediaType': 'video',
            'source': 'local',
            'localPath': '/support/broll_assets/asset-1.mp4',
            'startSeconds': 2,
            'endSeconds': 5,
            'sourceOffsetSeconds': 1,
          },
        ],
      });
      final restored = ClipDraft.fromJson(original.toJson());

      expect(restored.brollInsert, isFalse);
      expect(restored.brollAutoFill, isTrue);
      expect(restored.brollItems, original.brollItems);
    });
  });
}
