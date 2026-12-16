import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

const geminiFlashTts = 'gemini-3.8-flash-tts';
const geminiLiteTts = 'gemini-3.8-flash-lite-tts';

class GeminiSpeechFailure implements Exception {
  final int status;
  final String message;
  const GeminiSpeechFailure(this.status, this.message);
  @override
  String toString() => message;
}

/// Output for both WAV export and Motion's PCM mixer.
Future<Uint8List> speechPcm(
  http.Client client, {
  required String key,
  required String text,
  required String voice,
  String preferred = geminiFlashTts,
  String? style,
}) async {
  final models = [geminiFlashTts, geminiLiteTts];
  for (final model in preferred == geminiLiteTts ? models.reversed : models) {
    final response = await client.post(
      Uri.https('generativelanguage.googleapis.com', '/v1beta/interactions'),
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': key.trim(),
      },
      body: jsonEncode({
        'model': model,
        'store': false,
        'input': [
          {
            'type': 'user_input',
            'content': [
              {
                'type': 'text',
                'text': text,
                if (style != null)
                  'annotations': [
                    {'type': 'speech_metadata', 'style': style},
                  ],
              },
            ],
          },
        ],
        'response_format': {
          'type': 'audio',
          'mime_type': 'audio/l16',
          'sample_rate': 24000,
        },
        'generation_config': {
          'speech_config': [
            {'voice': voice.isEmpty ? 'Kore' : voice},
          ],
        },
      }),
    );
    final status = response.statusCode;
    if (status == 404 ||
        status == 503 ||
        (status == 400 &&
            RegExp(
              'model.*(not found|unavailable|not supported)',
              caseSensitive: false,
            ).hasMatch(response.body))) {
      continue;
    }
    if (status < 200 || status >= 300) {
      throw GeminiSpeechFailure(status, switch (status) {
        401 || 403 => 'Periksa API key dan akses Gemini TTS.',
        429 => '429 Kuota Gemini TTS habis. Coba lagi nanti.',
        _ => 'Gemini TTS gagal (HTTP $status).',
      });
    }
    final data = jsonDecode(response.body) as Map;
    for (final step
        in (data['steps'] as List? ?? []).reversed.whereType<Map>()) {
      if (step['type'] != 'model_output') continue;
      for (final part
          in (step['content'] as List? ?? []).reversed.whereType<Map>()) {
        if (part['type'] != 'audio' || part['data'] is! String) continue;
        final mime = (part['mime_type'] ?? 'audio/l16')
            .toString()
            .toLowerCase();
        if (mime.split(';').first != 'audio/l16') break;
        final bytes = base64Decode(part['data'] as String);
        if (bytes.isNotEmpty && bytes.length.isEven) return bytes;
      }
    }
    throw const GeminiSpeechFailure(
      502,
      'Gemini tidak mengembalikan audio PCM.',
    );
  }
  throw const GeminiSpeechFailure(404, 'Model Gemini TTS tidak tersedia.');
}
