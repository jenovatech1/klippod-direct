import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klippod/services/pexels_service.dart';

void main() {
  test(
    'rich photo results retain metadata and legacy API returns URLs',
    () async {
      final client = MockClient((request) async {
        expect(request.headers['Authorization'], 'key');
        return http.Response(
          jsonEncode({
            'photos': [
              {
                'id': 42,
                'width': 1920,
                'height': 1080,
                'url': 'https://pexels.test/photo/42',
                'photographer': 'Author',
                'photographer_url': 'https://pexels.test/author',
                'src': {
                  'large2x': 'https://cdn.test/photo.jpg',
                  'medium': 'https://cdn.test/preview.jpg',
                },
              },
            ],
          }),
          200,
        );
      });
      final service = PexelsService(client: client);

      final rich = await service.searchPhotoResults('key', 'city');
      expect(rich, hasLength(1));
      expect(rich.single.id, 42);
      expect(rich.single.type, PexelsMediaType.photo);
      expect(rich.single.previewUrl, 'https://cdn.test/preview.jpg');
      expect(rich.single.author, 'Author');

      final legacy = await service.searchPhotos('key', 'city');
      expect(legacy, ['https://cdn.test/photo.jpg']);
    },
  );

  test(
    'rich video result selects suitable file and includes duration',
    () async {
      final service = PexelsService(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'videos': [
                {
                  'id': 7,
                  'duration': 8.5,
                  'url': 'https://pexels.test/video/7',
                  'image': 'https://cdn.test/video-preview.jpg',
                  'user': {
                    'name': 'Videographer',
                    'url': 'https://pexels.test/videographer',
                  },
                  'video_files': [
                    {
                      'width': 1920,
                      'height': 1080,
                      'link': 'https://cdn.test/large.mp4',
                    },
                    {
                      'width': 960,
                      'height': 540,
                      'link': 'https://cdn.test/selected.mp4',
                    },
                  ],
                },
              ],
            }),
            200,
          ),
        ),
      );

      final result = await service.searchVideoResults('key', 'ocean');
      expect(result, hasLength(1));
      expect(result.single.type, PexelsMediaType.video);
      expect(result.single.downloadUrl, 'https://cdn.test/selected.mp4');
      expect(result.single.durationSec, 8.5);
      expect(result.single.author, 'Videographer');
    },
  );

  test('authorization errors close gate until reset', () async {
    var calls = 0;
    final service = PexelsService(
      client: MockClient((_) async {
        calls++;
        return http.Response('{}', calls == 1 ? 429 : 200);
      }),
    );

    expect(await service.searchPhotos('key', 'one'), isEmpty);
    expect(await service.searchPhotos('key', 'two'), isEmpty);
    expect(calls, 1);

    service.resetGate();
    expect(await service.searchPhotos('key', 'three'), isEmpty);
    expect(calls, 2);
  });
}
