import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klippod/services/stock_media_service.dart';

void main() {
  test('legacy Pexels key is used only after empty Pixabay results', () async {
    final hosts = <String>[];
    final client = MockClient((request) async {
      hosts.add(request.url.host);
      return http.Response('{"hits":[],"photos":[]}', 200);
    });
    await StockMediaService(client: client).searchMedia(
      pexelsKey: 'old-key', pixabayKey: 'key',
      query: 'city', type: PexelsMediaType.photo,
    );
    expect(hosts, ['pixabay.com', 'api.pexels.com']);
  });

  test('prefers Pixabay even with an existing Pexels key', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'pixabay.com');
      expect(request.url.queryParameters['key'], 'pixabay-key');
      return http.Response(
        jsonEncode({
          'hits': [
            {
              'id': 9,
              'pageURL': 'https://pixabay.com/photos/9',
              'user': 'Alice',
              'webformatURL': 'https://cdn.pixabay.com/preview.jpg',
              'largeImageURL': 'https://cdn.pixabay.com/photo.jpg',
              'imageWidth': 1280,
              'imageHeight': 720,
            },
          ],
        }),
        200,
      );
    });

    final service = StockMediaService(client: client);
    final items = await service.searchMedia(
      pexelsKey: 'pexels-key',
      pixabayKey: 'pixabay-key',
      query: 'city',
      type: PexelsMediaType.photo,
    );

    expect(items, hasLength(1));
    expect(items.single.provider, StockProvider.pixabay);
    expect(items.single.downloadUrl, 'https://cdn.pixabay.com/photo.jpg');
    expect(items.single.author, 'Alice');
  });

  test('uses Pixabay only when Pexels key missing', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'pixabay.com');
      return http.Response(
        jsonEncode({
          'hits': [
            {
              'id': 3,
              'pageURL': 'https://pixabay.com/photos/3',
              'user': 'Bob',
              'webformatURL': 'https://cdn.pixabay.com/preview2.jpg',
              'largeImageURL': 'https://cdn.pixabay.com/photo2.jpg',
              'imageWidth': 800,
              'imageHeight': 600,
            },
          ],
        }),
        200,
      );
    });

    final service = StockMediaService(client: client);
    final items = await service.searchMedia(
      pexelsKey: '',
      pixabayKey: 'pixabay-key',
      query: 'nature',
      type: PexelsMediaType.photo,
    );

    expect(items, hasLength(1));
    expect(items.single.provider, StockProvider.pixabay);
  });
}
