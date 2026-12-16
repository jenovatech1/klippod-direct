import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/prefs_service.dart';
import 'package:klippod/state/clip_form.dart';

const info = VideoSourceInfo(
  duration: Duration(minutes: 2),
  width: 1920,
  height: 1080,
  sizeBytes: 100,
  hasAudio: true,
);

Future<void> save(
  PrefsService prefs,
  String path,
  String title, {
  RatioOption ratio = RatioOption.square11,
  OverlayConfig overlay = const OverlayConfig(),
  List<RenderJob> queue = const [],
}) => prefs.saveProject(
  localPath: path,
  secondaryLocalPath: null,
  sourceInfo: info,
  secondarySourceInfo: null,
  mode: ClipMode.manual,
  clipCount: 1,
  segments: [
    ClipSegment(
      index: 0,
      start: const Duration(seconds: 60),
      end: const Duration(seconds: 90),
      caption: title,
    ),
  ],
  overlay: overlay,
  gamerLayout: const GamerLayoutConfig(),
  layoutTemplate: ClipLayoutTemplate.none,
  clipTitleCardEnabled: false,
  clipTitleCardPosX: .5,
  clipTitleCardPosY: .5,
  clipTitleCardWidth: .86,
  bgmTrack: null,
  titleIntroTts: false,
  emphasisZoom: false,
  brollInsert: false,
  brollAutoFill: false,
  brollItems: const [],
  voiceVolume: 1,
  aiClipCountPreset: AiClipCountPreset.auto,
  projectKind: ProjectKind.clip,
  projectEntryRoute: ProjectEntryRoute.oneClick,
  ratio: ratio,
  sourceYoutubeUrl: null,
  updatedAt: DateTime(2026, 10, 29),
  includeSubtitles: true,
  subtitleStyle: const SubtitleStyle(
    textColor: Colors.red,
    backgroundColor: Colors.black,
    captionStyle: SubtitleCaptionStyle.basic,
    subtitleOffsetMs: 321,
  ),
  renderQuality: RenderQuality.high,
  queue: queue,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late String a;
  late String b;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('klippod-project-test-');
    a = (await File('${temp.path}/a.mp4').writeAsString('a')).path;
    b = (await File('${temp.path}/b.mp4').writeAsString('b')).path;
  });
  tearDown(() async => temp.delete(recursive: true));

  test(
    'concurrent project saves retain each source, style, queue and overlay',
    () async {
      final prefs = PrefsService();
      final first = save(
        prefs,
        a,
        'Project A',
        overlay: const OverlayConfig(enabled: true, text: 'A'),
        queue: [RenderJob(id: 'a-job', label: 'A', segmentIndex: 0)],
      );
      final second = save(
        prefs,
        b,
        'Project B',
        ratio: RatioOption.original,
        overlay: const OverlayConfig(enabled: true, text: 'B'),
        queue: [RenderJob(id: 'b-job', label: 'B', segmentIndex: 0)],
      );
      await Future.wait([first, second]);
      await prefs.saveOverlay(
        const OverlayConfig(enabled: true, text: 'global B'),
      );
      final restored = await prefs.load(projectPath: a);
      expect(restored.segments!.single.caption, 'Project A');
      expect(restored.ratio, RatioOption.square11);
      expect(restored.overlay!.text, 'A');
      expect(restored.subtitleStyle!.subtitleOffsetMs, 321);
      expect(restored.includeSubtitles, isTrue);
      expect(restored.renderQuality, RenderQuality.high);
      expect((await prefs.loadQueue(localPath: a)).single.id, 'a-job');
      expect((await prefs.loadQueue(localPath: b)).single.id, 'b-job');
      expect((await prefs.load()).localPath, b);
    },
  );

  test(
    'saving B preserves the legacy active A snapshot and legacy queue',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'project_cache': jsonEncode({
          'localPath': a,
          'clipCount': 1,
          'segments': [
            {'index': 0, 'startMs': 1000, 'endMs': 9000, 'caption': 'Legacy A'},
          ],
          'overlay': {'enabled': true, 'text': 'legacy logo'},
          'projectEntryRoute': 'oneClick',
        }),
        'render_queue': jsonEncode([
          RenderJob(id: 'legacy-a', label: 'A', segmentIndex: 0).toJson(),
        ]),
        'recent_projects': jsonEncode([
          RecentProject(
            id: a.toLowerCase(),
            title: 'Nama asli A',
            localPath: a,
            updatedAt: DateTime(2026),
            ratio: RatioOption.square11,
            entryRoute: ProjectEntryRoute.oneClick,
          ).toJson(),
        ]),
      });
      final prefs = PrefsService();
      await save(prefs, b, 'B');
      final restored = await prefs.load(projectPath: a);
      expect(restored.segments!.single.caption, 'Legacy A');
      expect(restored.overlay!.text, 'legacy logo');
      expect((await prefs.loadQueue(localPath: a)).single.id, 'legacy-a');
      expect(
        (await prefs.loadRecentProjects())
            .firstWhere((p) => p.localPath == a)
            .title,
        'Nama asli A',
      );
    },
  );

  test(
    'queue update stays with A while B becomes the active project',
    () async {
      final prefs = PrefsService();
      final writes = [
        save(
          prefs,
          a,
          'A',
          queue: [RenderJob(id: 'a-old', label: 'A', segmentIndex: 0)],
        ),
        prefs.saveQueue([
          RenderJob(id: 'a-new', label: 'A', segmentIndex: 0),
        ], localPath: a),
        save(
          prefs,
          b,
          'B',
          queue: [RenderJob(id: 'b', label: 'B', segmentIndex: 0)],
        ),
      ];
      final restored = await prefs.load(projectPath: a);
      await Future.wait(writes);
      expect(restored.segments!.single.caption, 'A');
      expect((await prefs.loadQueue(localPath: a)).single.id, 'a-new');
      expect((await prefs.loadQueue(localPath: b)).single.id, 'b');
      expect((await prefs.load()).localPath, b);
    },
  );

  test(
    'legacy preferences are captured before another project changes them',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'project_cache': jsonEncode({
          'localPath': a,
          'clipCount': 0,
          'segments': [],
        }),
        'ratio': RatioOption.square11.name,
        'include_subtitles': 'true',
        'sub_text_color': '4294901760',
        'sub_bg_color': '4278190080',
        'sub_offset_ms': '456',
      });
      final prefs = PrefsService();
      await prefs.load();
      await save(prefs, b, 'B');
      await prefs.saveRatio(RatioOption.original);
      await prefs.saveIncludeSubtitles(false);
      await prefs.saveSubtitleStyle(
        const SubtitleStyle(
          textColor: Colors.blue,
          backgroundColor: Colors.black,
        ),
      );
      final restored = await prefs.load(projectPath: a);
      expect(restored.ratio, RatioOption.square11);
      expect(restored.includeSubtitles, isTrue);
      expect(restored.subtitleStyle!.textColor, const Color(0xFFFF0000));
      expect(restored.subtitleStyle!.subtitleOffsetMs, 456);
    },
  );

  test(
    'switching B to A restores A during startup; an unavailable snapshot starts clean',
    () async {
      final prefs = PrefsService();
      await save(prefs, a, 'A');
      await save(
        prefs,
        b,
        'B',
        overlay: const OverlayConfig(enabled: true, text: 'B'),
        queue: [RenderJob(id: 'b-job', label: 'B', segmentIndex: 0)],
      );
      final notifier = ClipFormNotifier(prefs);
      expect(await notifier.restoreCachedProjectForPath(a, info), isTrue);
      expect(notifier.state.prefsLoaded, isTrue);
      expect(notifier.state.segments.single.caption, 'A');
      expect(notifier.state.overlay.enabled, isFalse);
      expect(notifier.state.queue, isEmpty);
      final missing = (await File(
        '${temp.path}/older.mp4',
      ).writeAsString('old')).path;
      expect(
        await notifier.restoreCachedProjectForPath(
          missing,
          info,
          kind: ProjectKind.clip,
          fallbackRatio: RatioOption.original,
        ),
        isFalse,
      );
      expect(notifier.state.localPath, missing);
      expect(notifier.state.overlay.enabled, isFalse);
      expect(notifier.state.queue, isEmpty);
      expect(notifier.state.segments.every((s) => s.caption == null), isTrue);
      expect(notifier.state.ratio, RatioOption.original);
      await prefs.waitForProjectWrites();
      notifier.dispose();
    },
  );
}
