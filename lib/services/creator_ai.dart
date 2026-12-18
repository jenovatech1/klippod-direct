import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/clip_models.dart';

Future<Map> _send(http.BaseRequest request, String name) async {
  final client = http.Client();
  try {
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(minutes: 5));
    final code = response.statusCode;
    if (code != 200)
      throw FormatException(
        '$name ($code). ' +
            (code == 429
                ? 'Kuota habis. Coba lagi nanti.'
                : code == 401 || code == 403
                ? 'Periksa API key dan akses model.'
                : 'Periksa media dan ketersediaan model.'),
      );
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map;
  } finally {
    client.close();
  }
}

Future<String> cloudRun(String prompt, {bool image = false}) async {
  const prefs = FlutterSecureStorage();
  final id = await prefs.read(key: 'cfAccount') ?? '',
      token = await prefs.read(key: 'cfToken') ?? '';
  if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(id) || token.isEmpty)
    throw const FormatException(
      'Isi Account ID dan token Cloudflare di Pengaturan.',
    );
  final model = image
      ? 'black-forest-labs/flux-2-klein-4b'
      : 'google/gemma-4-26b-a4b-it';
  final uri = Uri.parse(
    'https://api.cloudflare.com/client/v4/accounts/$id/ai/run/@cf/$model',
  );
  final http.BaseRequest req;
  if (image) {
    req = http.MultipartRequest('POST', uri)
      ..fields.addAll({'prompt': prompt, 'width': '768', 'height': '1024'});
  } else {
    req = http.Request('POST', uri)
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({
        'messages': [
          {'role': 'user', 'content': prompt},
        ],
        'max_tokens': 4096,
        'temperature': 0.3,
      });
  }
  req.headers['Authorization'] = 'Bearer $token';
  final result = (await _send(req, 'Cloudflare'))['result'];
  final choices = result?['choices'];
  final text = image
      ? result['image']
      : (result?['response'] ??
            (choices is List && choices.isNotEmpty
                ? choices.first['message']['content']
                : null));
  if (text is! String || text.trim().isEmpty)
    throw const FormatException('Cloudflare tidak memberikan hasil.');
  return text;
}

Future<File> generateArt(String prompt, {bool broll = false}) async {
  final data = await cloudRun(
    (broll
            ? 'Cinematic documentary still, natural lighting, immersive detail. '
            : 'Editorial cover photo, dramatic rim light, vivid contrast, subject in upper center, dark negative space below. ') +
        prompt +
        '. Portrait composition, no letters, no watermark.',
    image: true,
  );
  final bytes = base64Decode(data.split(',').last);
  final file = File(
    '${Directory.systemTemp.path}/flux-${DateTime.now().microsecondsSinceEpoch}.' +
        (bytes.first == 137 ? 'png' : 'jpg'),
  );
  return file.writeAsBytes(bytes);
}

Future<List<Map>> interaction(
  String key,
  String model,
  List<Map> input, {
  Map? config,
}) async {
  if (key.trim().isEmpty)
    throw const FormatException('Isi API key Gemini di Pengaturan.');
  final req =
      http.Request(
          'POST',
          Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/interactions',
          ),
        )
        ..headers.addAll({
          'Content-Type': 'application/json',
          'x-goog-api-key': key.trim(),
        })
        ..body = jsonEncode({
          'input': input,
          'model': model,
          'store': false,
          if (config != null) 'generation_config': config,
        });
  final data = await _send(req, model);
  return [
    for (final step in data['steps'] ?? [])
      if (step['type'] == 'model_output')
        ...List<Map>.from(step['content'] ?? []),
  ];
}

Future<String> agentVideo(String key, String? url, String prompt) async {
  if (url == null)
    throw const FormatException('Agentic Video memerlukan YouTube publik.');
  final parts = await interaction(key, 'gemini-3.8-flash', [
    {
      'type': 'video',
      'uri': url,
      'mime_type': 'video/mp4',
      'processing': 'agentic',
    },
    {'type': 'text', 'text': prompt},
  ]);
  return parts.map((p) => p['text'] ?? '').join();
}

TranscriptResult timedCues(List<Map> parts) {
  final cues = <SubtitleCue>[];
  var words = <SubtitleWordTiming>[];
  void flush() {
    if (words.isEmpty) return;
    cues.add(
      SubtitleCue(
        start: words.first.start,
        end: words.last.end,
        text: words.map((w) => w.word).join(' '),
        wordTimings: words,
      ),
    );
    words = [];
  }

  int? ms(dynamic v) {
    final n = double.tryParse('$v'.replaceFirst(RegExp(r's$'), ''));
    return n != null && n.isFinite ? (n * 1000).round() : null;
  }

  for (final part in parts) {
    final bytes = utf8.encode(part['text'] ?? '');
    for (final w in part['annotations'] ?? []) {
      if (w['type'] != 'word_info') continue;
      final a = ms(w['start_offset'] ?? 0), b = ms(w['end_offset']);
      if (a == null || b == null || a < 0 || a >= b) continue;
      final i = w['start_index'] ?? 0, j = w['end_index'] ?? 0;
      final text =
          (w['text'] ??
                  w['word'] ??
                  (i >= 0 && j > i && j <= bytes.length
                      ? utf8.decode(bytes.sublist(i, j))
                      : ''))
              .toString()
              .trim();
      if (text.isEmpty) continue;
      if (words.isNotEmpty &&
          (a - words.last.end.inMilliseconds > 550 ||
              b - words.first.start.inMilliseconds > 4000 ||
              words.length >= 7 ||
              RegExp(r'[.!?]$').hasMatch(words.last.word)))
        flush();
      words.add(
        SubtitleWordTiming(
          word: text,
          start: Duration(milliseconds: a),
          end: Duration(milliseconds: b),
        ),
      );
    }
  }
  flush();
  if (cues.isEmpty)
    throw const FormatException(
      'Waktu kata tidak tersedia. Coba transkripsi otomatis.',
    );
  return TranscriptResult(text: cues.map((c) => c.text).join(' '), cues: cues);
}
