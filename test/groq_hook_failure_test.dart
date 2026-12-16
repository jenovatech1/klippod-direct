import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/groq_service.dart';

void main() {
  Future<List<ClipSegment>> run(http.Response response) =>
      GroqService(client: MockClient((_) async => response)).suggestHooks(
        transcript: '[00:00:00.000-00:00:20.000] Percakapan uji.',
        videoDuration: const Duration(seconds: 20),
        apiKey: 'test-key',
        model: GroqService.defaultClipPlanningModel,
        promptMode: GroqPromptMode.balanced,
        engine: AutoClipEngine.classic,
        clipDurationHint: '10-20 detik',
        minClips: 1,
        maxClips: 1,
      );

  test(
    'rejected API key is not reported as a token or format problem',
    () async {
      await expectLater(
        run(http.Response('unauthorized', 401)),
        throwsA(
          predicate(
            (e) =>
                '$e'.contains('API key Groq ditolak') && !'$e'.contains('TPM'),
          ),
        ),
      );
    },
  );
  test(
    'valid response without usable clips asks for another range or manual mode',
    () async {
      final response = http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '{"clips":[]}'},
            },
          ],
        }),
        200,
      );
      await expectLater(
        run(response),
        throwsA(
          predicate(
            (e) =>
                '$e'.contains('klip manual') &&
                !'$e'.contains('Batas penggunaan'),
          ),
        ),
      );
    },
  );
}
