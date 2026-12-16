import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../models/clip_models.dart';
import '../utils/clip_suggest_prompt.dart';
import 'groq_service.dart';

/// Provider OpenAI-compatible (OpenRouter / DeepSeek / OpenAI / custom)
/// untuk pilih klip — bukan Whisper.
class OpenAiCompatibleService {
  const OpenAiCompatibleService();

  static const defaultBaseUrl = 'https://openrouter.ai/api/v1';
  static const maxTranscriptChars = 80000;
  static const maxOutputTokens = 8192;

  static String normalizeBaseUrl(String raw) {
    var u = raw.trim();
    if (u.isEmpty) return defaultBaseUrl;
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (u.endsWith('/chat/completions')) {
      u = u.substring(0, u.length - '/chat/completions'.length);
    }
    return u;
  }

  Uri _chatUri(String baseUrl) =>
      Uri.parse('${normalizeBaseUrl(baseUrl)}/chat/completions');

  Future<String> testConnection({
    required String baseUrl,
    required String apiKey,
    required String model,
    http.Client? client,
  }) async {
    final key = apiKey.trim();
    final modelId = model.trim();
    if (key.isEmpty) throw Exception('API key kosong');
    if (modelId.isEmpty) throw Exception('Nama model kosong');
    final httpClient = client ?? http.Client();
    try {
      final res = await httpClient
          .post(
            _chatUri(baseUrl),
            headers: {
              'Authorization': 'Bearer $key',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'model': modelId,
              'messages': [
                {'role': 'user', 'content': 'Reply with exactly: OK'},
              ],
              'max_tokens': 16,
              'temperature': 0,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw Exception('API key ditolak (${res.statusCode})');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final body =
            res.body.length > 240 ? '${res.body.substring(0, 240)}…' : res.body;
        throw Exception('Gagal (${res.statusCode}): $body');
      }
      final data = jsonDecode(res.body);
      final text = _extractAssistantText(data).trim();
      if (text.isEmpty) return 'Koneksi OK (respons kosong)';
      return 'Koneksi OK · ${text.length > 40 ? '${text.substring(0, 40)}…' : text}';
    } finally {
      if (client == null) httpClient.close();
    }
  }

  Future<List<ClipSegment>> suggestHooks({
    required String transcript,
    required Duration videoDuration,
    required String baseUrl,
    required String apiKey,
    required String model,
    required GroqPromptMode promptMode,
    required AutoClipEngine engine,
    required String clipDurationHint,
    int? minClips,
    int? maxClips,
    List<(Duration start, Duration end)>? excludeRanges,
    String? customPrompt,
    http.Client? client,
  }) async {
    final key = apiKey.trim();
    final modelId = model.trim();
    if (key.isEmpty) throw Exception('OpenAI-compatible API key kosong');
    if (modelId.isEmpty) throw Exception('Nama model OpenAI-compatible kosong');

    final fitted = transcript.length > maxTranscriptChars
        ? TranscriptResult.trimForClipPlan(
            transcript,
            maxChars: maxTranscriptChars,
          )
        : transcript;
    final prompt = buildClipSuggestPrompt(
      transcript: fitted,
      videoDuration: videoDuration,
      promptMode: promptMode,
      engine: engine,
      clipDurationHint: clipDurationHint,
      minClips: minClips,
      maxClips: maxClips,
      excludeRanges: excludeRanges,
      customPrompt: customPrompt,
    );

    final httpClient = client ?? http.Client();
    try {
      final res = await httpClient
          .post(
            _chatUri(baseUrl),
            headers: {
              'Authorization': 'Bearer $key',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'model': modelId,
              'messages': [
                {
                  'role': 'system',
                  'content':
                      'You return JSON only for short-form clip suggestions.',
                },
                {'role': 'user', 'content': prompt},
              ],
              'temperature': 0.2,
              'max_tokens': maxOutputTokens,
            }),
          )
          .timeout(const Duration(seconds: 180));

      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception(
          'OpenAI-compatible gagal (${res.statusCode}): ${res.body}',
        );
      }
      final data = jsonDecode(res.body);
      final text = _extractAssistantText(data);
      return parseHookSegments(text, videoDuration);
    } finally {
      if (client == null) httpClient.close();
    }
  }

  String _extractAssistantText(Object? data) {
    if (data is! Map) return '';
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) return '';
    final first = choices.first;
    if (first is! Map) return '';
    final message = first['message'];
    if (message is Map && message['content'] is String) {
      return message['content'] as String;
    }
    if (first['text'] is String) return first['text'] as String;
    return '';
  }
}

final openAiCompatibleServiceProvider = Provider<OpenAiCompatibleService>(
  (ref) => const OpenAiCompatibleService(),
);
