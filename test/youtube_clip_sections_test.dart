import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klippod/services/youtube_clip_sections.dart';

class _StreamingClient extends http.BaseClient {
  _StreamingClient(this.handle);
  final http.StreamedResponse Function(Uri uri) handle;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      handle(request.url);
}

void main() {
  const vod =
      '#EXTM3U\n#EXTINF:5.25,\n0.ts\n#EXTINF:4.75,\n1.ts\n#EXTINF:5,\n2.ts\n#EXT-X-ENDLIST';
  final video = Uri.https('media.example', '/video/list');
  final audio = Uri.https('media.example', '/audio/list');
  test(
    'Only downloads overlapping audio and video segments and reuses them across clips',
    () async {
      final calls = <String>[];
      final client = MockClient((r) async {
        calls.add(r.url.path);
        return http.Response(
          r.url.path.endsWith('/list') ? vod : 'segment bytes',
          200,
        );
      });
      final folder = await Directory.systemTemp.createTemp('yt-clip-test');
      addTearDown(() => folder.delete(recursive: true));
      final sections = YoutubeClipSections(client, folder);
      Future<List<String>> prepare(int from, int to) => sections.prepare(
        video: video,
        audio: audio,
        start: Duration(milliseconds: from),
        end: Duration(milliseconds: to),
        output: File('${folder.path}/clip.mp4'),
        progress: (_, __) {},
      );
      final args = await prepare(6000, 10000);
      expect(calls, [
        '/video/list',
        '/audio/list',
        '/video/1.ts',
        '/audio/1.ts',
      ]);
      expect(args, isNot(contains('-ss')));
      expect(args, contains('trim=start=0.750000,setpts=PTS-STARTPTS'));
      expect(args, contains('atrim=start=0.750000,asetpts=PTS-STARTPTS'));
      expect(args[args.indexOf('-t') + 1], '4.000000');
      expect(args.any((s) => s.startsWith('https:')), isFalse);
      await prepare(5250, 7500);
      expect(calls.length, 4);
      await prepare(9000, 11000);
      expect(calls.sublist(4), ['/video/2.ts', '/audio/2.ts']);
    },
  );

  group('Segment recovery', () {
    late Directory folder;
    setUp(() async {
      folder = await Directory.systemTemp.createTemp('yt_retry_');
    });
    tearDown(() => folder.delete(recursive: true));
    Future<List<String>> run(YoutubeSectionSession session) => session.prepare(
      start: Duration.zero,
      end: const Duration(seconds: 9),
      output: File('${folder.path}/out.mp4'),
      progress: (_, __) {},
    );

    test(
      'retry three times, resume only broken segment, discard partial bytes',
      () async {
        final calls = <String, int>{};
        final retries = <int>[];
        final client = _StreamingClient((uri) {
          final path = uri.path;
          final n = calls[path] = (calls[path] ?? 0) + 1;
          Stream<List<int>> stream() async* {
            if (path.endsWith('/list')) {
              yield vod.codeUnits;
            } else if (path == '/audio/1.ts' && n <= 4) {
              yield [9, 9, 9];
              throw http.ClientException(
                'Connection closed while receiving data',
                uri,
              );
            } else {
              yield [1, 2, 3, 4];
            }
          }

          return http.StreamedResponse(stream(), 200);
        });
        final session = YoutubeSectionSession(
          YoutubeClipSections(
            client,
            folder,
            retryDelay: Duration.zero,
            onRetry: retries.add,
          ),
          (video: video, audio: audio),
          () async => throw StateError('unexpected refresh'),
        );
        await expectLater(
          run(session),
          throwsA(isA<YoutubeDownloadInterrupted>()),
        );
        expect(retries, [1, 2, 3]);
        expect(session.downloader.received, 12);
        expect(
          folder.listSync().where((f) => f.path.endsWith('.ts')),
          hasLength(3),
        );
        await run(session);
        expect(calls['/audio/1.ts'], 5);
        expect(calls['/video/0.ts'], 1);
        expect(calls['/audio/0.ts'], 1);
        expect(session.downloader.received, 16);
      },
    );

    test(
      'renews expired URLs once and keeps matching completed track segments',
      () async {
        var renewals = 0;
        final requested = <String>[];
        final client = MockClient((r) async {
          requested.add(r.url.path);
          if (r.url.path.endsWith('/list')) return http.Response(vod, 200);
          if (r.url.path == '/video/1.ts') return http.Response('Expired', 403);
          return http.Response('ok', 200);
        });
        final session = YoutubeSectionSession(
          YoutubeClipSections(client, folder),
          (video: video, audio: audio),
          () async {
            renewals++;
            return (
              video: video.replace(path: '/new/video/list'),
              audio: audio.replace(path: '/new/audio/list'),
            );
          },
        );
        await run(session);
        expect(renewals, 1);
        expect(requested, isNot(contains('/new/video/0.ts')));
        expect(requested, contains('/new/video/1.ts'));
        expect(requested, contains('/new/audio/0.ts'));
      },
    );

    test('repeated forbidden does not loop or expose signed URL', () async {
      var renewals = 0;
      final session = YoutubeSectionSession(
        YoutubeClipSections(
          MockClient((r) async => http.Response('private', 403)),
          folder,
        ),
        (video: video, audio: audio),
        () async {
          renewals++;
          return (video: video, audio: audio);
        },
      );
      await expectLater(
        run(session),
        throwsA(isA<YoutubeDownloadInterrupted>()),
      );
      expect(renewals, 1);
      for (final error in [
        http.ClientException('closed', video),
        Exception('uri=https://example.org?key=secret'),
        FormatException('https://example.org'),
      ]) {
        expect(youtubeFailureMessage(error), isNot(contains('http')));
      }
    });
  });

  test(
    'Refuses live or incompatible playlists and invalid ranges without fallback',
    () {
      for (final body in [
        vod.replaceAll('#EXT-X-ENDLIST', ''),
        vod.replaceFirst('#EXTINF:', '#EXT-X-BYTERANGE:420@0\n#EXTINF:'),
        vod.replaceFirst('#EXTINF:5.25', '#EXTINF:NaN'),
      ]) {
        expect(() => parseYoutubeVod(video, body), throwsFormatException);
      }
      final parts = parseYoutubeVod(video, vod);
      expect(
        () => partsForRange(parts, Duration.zero, const Duration(minutes: 1)),
        throwsFormatException,
      );
      expect(
        () => partsForRange(
          parts,
          const Duration(seconds: 12),
          const Duration(seconds: 9),
        ),
        throwsFormatException,
      );
    },
  );
}
