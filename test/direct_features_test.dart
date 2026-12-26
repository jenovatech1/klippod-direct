import 'dart:io';
import 'package:klippod/ui/youtube/tool_video_source.dart';
import 'dart:convert';
import 'package:klippod/services/groq_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klippod/ui/youtube/youtube_preview.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:klippod/ui/youtube/youtube_paste_page.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:klippod/services/direct_activity.dart';
import 'package:klippod/services/viral_radar.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/ui/youtube/direct_insights.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Unavailable extends PathProviderPlatform {
  @override
  Future<String> getApplicationSupportPath() async =>
      throw UnsupportedError('No native storage');
}

class _Paths extends PathProviderPlatform {
  _Paths(this.dir);
  final Directory dir;
  @override
  Future<String> getTemporaryPath() async => dir.path;
  @override
  Future<String> getApplicationSupportPath() async => dir.path;
}

class _PlayerPlatform extends VideoPlayerPlatform {
  int created = 0;
  Duration? seek;
  bool playing = false;
  @override
  Future<void> play(int playerId) async {
    playing = true;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async =>
      const Duration(seconds: 21);
  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async =>
      ++created;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 120),
      size: const Size(1920, 1080),
    ),
  );
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> pause(int playerId) async {
    playing = false;
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seek = position;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
}

class _Media implements MuxedStreamInfo {
  @override
  Uri get url => Uri.parse('https://example.invalid/video.mp4');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('Tool picker accepts video links only', () {
    const watch = 'https://www.youtube.com/watch?v=sk2EY0KjQz0';
    for(final url in [watch,'youtu.be/sk2EY0KjQz0?t=10','https://m.youtube.com/shorts/sk2EY0KjQz0']) {
      expect(toolYoutubeUrl(url),watch);
    }
    expect(toolYoutubeUrl('https://youtube.com/@channel'),isNull);
    expect(toolYoutubeUrl('https://notyoutube.com/watch?v=sk2EY0KjQz0'),isNull);
  });
  testWidgets('Cam source offers one range or full video without AI', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final old = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Unavailable();
    addTearDown(() => PathProviderPlatform.instance = old);
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(child: MaterialApp(
      home: YoutubePastePage(toolLabel:'Cam · Video atas',url:'https://youtu.be/sk2EY0KjQz0',
        loadMetadata:(id)async=>Video(VideoId(id),'Video','Channel',
          ChannelId('UCX6OQ3DkcsbYNE6H8uQQuVA'),null,null,null,'',const Duration(minutes:3),
          ThumbnailSet(id),null,const Engagement(400,null,null),false)))));
    await tester.pumpAndSettle();
    expect(find.text('Cari momen'), findsNothing);
    expect(find.text('Unduh video penuh'), findsOneWidget);
    final button=find.widgetWithText(FilledButton,'Gunakan bagian ini');
    expect(tester.widget<FilledButton>(button).onPressed,isNotNull);
    await tester.enterText(find.byType(TextField),'0:30 - 3:30');
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed,isNull);
    await tester.enterText(find.byType(TextField),'0:30 - 1:30');
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed,isNotNull);
  });
  test('Clip prompt reaches AI and preserves hook and time', () async {
    final groq = GroqService(
      client: MockClient((request) async {
        expect(utf8.decode(request.bodyBytes), contains('Ambil debat Bitcoin'));
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'clips': [
                      {
                        'start_time': '00:00:10.000',
                        'end_time': '00:00:30.000',
                        'hook_text': 'Mengapa harga Bitcoin berubah?',
                        'score': 84,
                      },
                    ],
                  }),
                },
              },
            ],
          }),
          200,
        );
      }),
    );
    final clips = await groq.suggestHooks(
      transcript: '[00:00:10.000-00:00:30.000] Debat tentang Bitcoin.',
      videoDuration: const Duration(seconds: 45),
      apiKey: 'test',
      model: GroqService.defaultClipPlanningModel,
      promptMode: GroqPromptMode.balanced,
      engine: AutoClipEngine.classic,
      clipDurationHint: '20 detik',
      minClips: 1,
      maxClips: 1,
      customPrompt: 'Ambil debat Bitcoin',
    );
    expect(clips.single.start, const Duration(seconds: 10));
    expect(clips.single.caption, contains('Bitcoin'));
  });
  testWidgets('Moment preview seeks then pauses at end', (tester) async {
    final previous = VideoPlayerPlatform.instance;
    final player = _PlayerPlatform();
    VideoPlayerPlatform.instance = player;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    const id = 'sk2EY0KjQz0';
    final video = Video(
      VideoId(id),
      'Judul video',
      'Channel',
      ChannelId('UCX6OQ3DkcsbYNE6H8uQQuVA'),
      null,
      null,
      null,
      '',
      const Duration(minutes: 2),
      const ThumbnailSet(id),
      null,
      const Engagement(400, null, null),
      false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: YoutubePreview(
            video: video,
            sources: () async => StreamManifest([_Media()]),
            start: const Duration(seconds: 10),
            end: const Duration(seconds: 20),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(player.seek, const Duration(seconds: 10));
    expect(player.playing, true);
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pump();
    expect(player.playing, false);
    await tester.pumpWidget(const SizedBox());
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  const clip = ClipSegment(
    index: 1,
    start: Duration(seconds: 10),
    end: Duration(seconds: 20),
    caption: 'test',
  );
  test('Radar distinguishes initial average from actual growth', () {
    final now = DateTime.utc(2026, 12, 13).millisecondsSinceEpoch;
    final videos = feedVideos(
      '<feed xmlns:yt="urn:yt" xmlns:media="urn:media">${List.generate(4, (i) => '<entry><yt:videoId>abcdefghij$i</yt:videoId><title>Video $i</title><published>2026-12-12T23:00:00Z</published><media:group><media:statistics views="${i == 2 ? 250 : 100}"/></media:group></entry>').join()}</feed>',
      'A',
    );
    expect(videos.length, 4);
    final first = rankVideos(videos, now, {});
    expect(first.first.measured, false);
    expect(first.first.ratio, 2.5);
    final later = rankVideos(videos, now, {
      'time': now - 1800000,
      for (final v in videos) v.id: 90,
    });
    expect(later.first.measured, true);
    expect(later.first.ratio, 16);
    expect(later.first.perHour, 320);
  });
  test('History isolated per source and 80% overlap threshold', () async {
    final tmp = await Directory.systemTemp.createTemp('activity_test_');
    final old = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(tmp);
    addTearDown(() async {
      PathProviderPlatform.instance = old;
      await tmp.delete(recursive: true);
    });
    await Future.wait([
      DirectActivity.record('clip', id: 'a', ranges: [clip]),
      DirectActivity.record('render'),
    ]);
    expect((await DirectActivity.read()).length, 2);
    expect(alreadyClipped(await DirectActivity.history('a'), clip), true);
    expect(alreadyClipped(await DirectActivity.history('b'), clip), false);
    expect(alreadyClipped([(12000, 22000)], clip), true);
    expect(alreadyClipped([(12001, 22000)], clip), false);
  });
  test('Analysis shares transcript only for a different prompt', () async {
    final tmp = await Directory.systemTemp.createTemp('analysis_test_');
    final old = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(tmp);
    addTearDown(() async {
      PathProviderPlatform.instance = old;
      await tmp.delete(recursive: true);
    });
    const transcript = TranscriptResult(
      text: 'Halo',
      cues: [
        SubtitleCue(
          start: Duration.zero,
          end: Duration(seconds: 1),
          text: 'Halo',
        ),
      ],
    );
    await YoutubeAnalysis.write('a', 'prompt', transcript, [clip]);
    expect(
      (await YoutubeAnalysis.read('a', 'prompt')).$2.single.caption,
      'test',
    );
    final other = await YoutubeAnalysis.read('a', 'changed');
    expect(other.$1!.text, 'Halo');
    expect(other.$2, isEmpty);
    expect((await YoutubeAnalysis.read('b', 'prompt')).$1, isNull);
  });
  test(
    'Cleanup keeps clips, sources, unrelated files and current segments',
    () async {
      final tmp = await Directory.systemTemp.createTemp('cleanup_test_');
      addTearDown(() => tmp.delete(recursive: true));
      for (final name in [
        'yt_import_123/part_1.ts',
        'yt_import_123/clip_1.mp4',
        'yt_import_123/source.mp4',
        'sources/part_1.ts',
        'yt_preview_abc/preview.m3u8',
      ]) {
        await File('${tmp.path}/$name').create(recursive: true);
      }
      await cleanYoutubeTemp(tmp, DateTime.now());
      expect(File('${tmp.path}/yt_import_123/part_1.ts').existsSync(), true);
      await cleanYoutubeTemp(tmp, DateTime.now().add(const Duration(days: 2)));
      expect(File('${tmp.path}/yt_import_123/part_1.ts').existsSync(), false);
      expect(
        File('${tmp.path}/yt_preview_abc/preview.m3u8').existsSync(),
        false,
      );
      for (final name in [
        'yt_import_123/clip_1.mp4',
        'yt_import_123/source.mp4',
        'sources/part_1.ts',
      ]) {
        expect(File('${tmp.path}/$name').existsSync(), true);
      }
    },
  );
  testWidgets('Dashboard fits a narrow screen', (tester) async {
    final old = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Unavailable();
    addTearDown(() => PathProviderPlatform.instance = old);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: ClipperDashboard()));
    await tester.pumpAndSettle();
    expect(find.text('30 hari terakhir'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Prompt without key offers setup and preserves manual choice', (
    tester,
  ) async {
    final old = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Unavailable();
    addTearDown(() => PathProviderPlatform.instance = old);
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: YoutubePastePage(
            url: 'https://youtu.be/sk2EY0KjQz0',
            loadMetadata: (id) async => Video(
              VideoId(id),
              'Judul video',
              'Nama channel',
              ChannelId('UCX6OQ3DkcsbYNE6H8uQQuVA'),
              null,
              null,
              null,
              '',
              const Duration(minutes: 3),
              ThumbnailSet(id),
              null,
              const Engagement(400, null, null),
              false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cari momen'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Cari otomatis'), 100, scrollable:find.byType(Scrollable).first);
    expect(find.text('Cari otomatis'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Bitcoin');
    await tester.pumpAndSettle();
    expect(find.text('Atur API key'), findsOneWidget);
    expect(find.text('Cari sesuai arahan'), findsNothing);
    await tester.ensureVisible(find.text('Waktu sendiri'));
    await tester.tap(find.text('Waktu sendiri'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField).first;
    expect(tester.widget<TextField>(input).controller!.text.split('\n'), hasLength(3));
    await tester.enterText(input, '0:00 - 0:05');
    await tester.pumpAndSettle();
    expect(find.text('Ambil klip'), findsOneWidget);
    await tester.enterText(input, '0:00 - 0:05\n\n2:55 - 3:05');
    await tester.pumpAndSettle();
    expect(find.textContaining('Baris 3:'), findsOneWidget);
    final ranges = List.generate(
      7,
      (i) => '0:${10 + i * 5} - 0:${15 + i * 5}',
    ).join('\n');
    await tester.enterText(input, ranges);
    await tester.pumpAndSettle();
    expect(find.textContaining('Baris 3:'), findsNothing);
    await tester.drag(find.byType(ListView).first, const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(find.text('Ambil 7 klip'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
