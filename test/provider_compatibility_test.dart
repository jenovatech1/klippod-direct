import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klippod/services/gemini_speech_api.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/models/clip_models.dart';

void main() {
  test('Groq retries a retired clip model with the same transcript', () async {
    expect(
      GroqService.normalizeClipModelId('qwen/qwen3.6-27b'),
      'qwen/qwen3.8-27b',
    );
    final models = <String>[];
    final service = GroqService(
      client: MockClient((r) async {
        final body = jsonDecode(r.body);
        models.add(body['model']);
        if (models.length == 1) {
          return http.Response(
            '{"error":{"code":"model_decommissioned"}}',
            400,
          );
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'clips': [
                      {
                        'start_time': '00:00:01',
                        'end_time': '00:00:28',
                        'hook_text': 'Cuplikan',
                        'score': 89,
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
    final clips = await service.suggestHooks(
      transcript:
          '[00:00:01.000-00:00:28.000] Ini adalah contoh percakapan untuk uji cuplikan video.',
      videoDuration: const Duration(minutes: 1),
      apiKey: 'test',
      model: GroqService.defaultClipPlanningModel,
      promptMode: GroqPromptMode.balanced,
      engine: AutoClipEngine.classic,
      clipDurationHint: '30 detik',
    );
    expect(models, ['openai/gpt-oss-120b', 'openai/gpt-oss-20b']);
    expect(clips, hasLength(1));
  });

  test('Gemini TTS retries missing model and preserves spoken text', () async {
    final models = <String>[];
    final client = MockClient((r) async {
      final body = jsonDecode(r.body);
      models.add(body['model']);
      expect(r.url.query, isEmpty);
      expect(r.headers['x-goog-api-key'], 'AQ.test');
      expect(body['store'], false);
      expect(body['input'][0]['content'][0]['text'], 'Halo');
      expect(body['response_format']['mime_type'], 'audio/l16');
      if (models.length == 1) return http.Response('', 404);
      return http.Response(
        '{"steps":[{"type":"model_output","content":[{"type":"audio","data":"AQI="}]}]}',
        200,
      );
    });
    expect(
      await speechPcm(
        client,
        key: 'AQ.test',
        voice: 'Kore',
        text: 'Halo',
        style: 'Natural',
      ),
      [1, 2],
    );
    expect(models, [geminiFlashTts, geminiLiteTts]);
  });
  test(
    'Gemini does not retry rejected credentials or exhausted quota',
    () async {
      for (final code in [403, 429]) {
        var calls = 0;
        final client = MockClient((r) async {
          calls++;
          return http.Response('', code);
        });
        await expectLater(
          speechPcm(client, key: 'bad', voice: 'Kore', text: 'Halo'),
          throwsA(isA<GeminiSpeechFailure>()),
        );
        expect(calls, 1);
      }
    },
  );
}
