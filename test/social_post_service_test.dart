import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klippod/services/social_post_service.dart';
import 'package:klippod/services/social_prefs.dart';

void main() {
  const settings = SocialPostSettings(
    provider: SocialPostProviderId.zernio,
    zernioApiKey: 'test-key',
  );

  test('Zernio rejects attached images before making any request', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    final result = await SocialPostService(client: client).postText(
      settings: settings,
      title: 'Thread',
      text: 'Text with an image',
      images: [File('thread-image.jpg')],
    );

    expect(result.ok, isFalse);
    expect(result.message, contains('gambar melalui Zernio belum didukung'));
    expect(requests, 0);
  });

  test('Zernio text posting remains available without attachments', () async {
    var posts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        expect(request.url.path, '/api/v1/accounts');
        return http.Response(
          jsonEncode({
            'accounts': [
              {'platform': 'twitter', 'isActive': true},
            ],
          }),
          200,
        );
      }
      posts++;
      expect(request.url.path, '/api/v1/posts');
      expect(jsonDecode(request.body)['text'], 'Plain text');
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    final result = await SocialPostService(
      client: client,
    ).postText(settings: settings, title: 'Thread', text: 'Plain text');

    expect(result.ok, isTrue);
    expect(posts, 1);
  });
}
