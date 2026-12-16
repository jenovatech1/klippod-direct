import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/youtube_sources.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

void main() {
  test('shared URL preserves zero in video ID', () {
    expect(
      VideoId.parseVideoId('https://youtu.be/sk2EY0KjQz0?si=FHr9jdh5rXWoWr-3'),
      'sk2EY0KjQz0',
    );
  });
  test('missing HLS tracks retries the original segmented client', () async {
    final calls = <List<YoutubeApiClient>?>[];
    await youtubeSources(YoutubeSource.sections, (clients) async {
      calls.add(clients);
      return StreamManifest([]);
    });
    expect(calls.length, 2);
    expect(
      calls.first!.single.payload['context']['client']['clientName'],
      'VISIONOS',
    );
    expect(calls.last!.single, YoutubeApiClient.ios);
  });
  for (final source in [YoutubeSource.audio, YoutubeSource.full]) {
    test('403 on $source retries default client once', () async {
      final calls = <List<YoutubeApiClient>?>[];
      await youtubeSources(source, (clients) async {
        calls.add(clients);
        if (clients != null) throw YoutubeExplodeException('403');
        return StreamManifest([]);
      });
      expect(calls.length, 2);
      expect(calls.last, isNull);
    });
  }
  test('repeated refusal has readable error', () async {
    await expectLater(
      youtubeSources(
        YoutubeSource.sections,
        (_) async => throw YoutubeExplodeException('403 (stream: 137)'),
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('YouTube menolak'),
        ),
      ),
    );
  });
}
