import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../models/clip_models.dart';
import '../utils/clip_suggest_prompt.dart';
import 'groq_service.dart';

/// Mirror desktop `src/lib/openrouter.ts` — clip plan / translate (bukan Whisper).
class OpenRouterService {
  OpenRouterService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const apiUrl = 'https://openrouter.ai/api/v1';
  static const freeModel = 'openrouter/free';
  static const keysUrl = 'https://openrouter.ai/keys';
  static const clipModelId = 'openrouter/free';
  static const maxTranscriptChars = 80000;
  static const maxOutputTokens = 32768;

  static bool isOpenRouterClipModel(String? modelId) {
    final id = (modelId ?? '').trim().toLowerCase();
    return id == clipModelId ||
        id == 'openrouter' ||
        id.startsWith('openrouter/');
  }

  Future<void> verifyApiKey({required String apiKey}) async {
    final key = apiKey.trim();
    if (key.isEmpty) throw Exception('OpenRouter API key kosong');
    final res = await _client
        .get(
          Uri.parse('$apiUrl/models'),
          headers: {'Authorization': 'Bearer $key'},
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw Exception('API key OpenRouter tidak valid');
    }
    if (res.statusCode == 429) {
      throw Exception('OpenRouter rate limit saat verifikasi key');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('OpenRouter verify gagal (${res.statusCode})');
    }
  }

  Future<List<ClipSegment>> suggestHooks({
    required String transcript,
    required Duration videoDuration,
    required String apiKey,
    required GroqPromptMode promptMode,
    required AutoClipEngine engine,
    required String clipDurationHint,
    int? minClips,
    int? maxClips,
    List<(Duration start, Duration end)>? excludeRanges,
    String? customPrompt,
  }) async {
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

    Object? last;
    for (final effort in ['none', 'minimal']) {
      try {
        final text = await _chat(
          apiKey: apiKey,
          prompt: prompt,
          reasoningEffort: effort,
          appTitle: 'Klippod',
        );
        final hooks = parseHookSegments(text, videoDuration);
        if (hooks.isNotEmpty) return hooks;
        last = Exception('OpenRouter response kosong');
      } catch (e) {
        last = e;
        if (effort == 'minimal') rethrow;
      }
    }
    throw last ?? Exception('OpenRouter suggestHooks gagal');
  }

  Future<String> _chat({
    required String apiKey,
    required String prompt,
    required String reasoningEffort,
    required String appTitle,
  }) async {
    Future<http.Response> post(bool includeReasoning) {
      final body = <String, dynamic>{
        'model': freeModel,
        'temperature': 0.2,
        'max_tokens': maxOutputTokens,
        'messages': [
          {'role': 'user', 'content': prompt},
        ],
      };
      if (includeReasoning) {
        body['reasoning'] = {
          'effort': reasoningEffort,
          'exclude': reasoningEffort == 'none',
        };
      }
      return _client
          .post(
            Uri.parse('$apiUrl/chat/completions'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${apiKey.trim()}',
              'HTTP-Referer':
                  'https://github.com/jenovatech1/klippod-releases',
              'X-Title': appTitle,
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 180));
    }

    var res = await post(true);
    if (res.statusCode == 400 || res.statusCode == 422) {
      if (res.body.toLowerCase().contains('reason')) {
        res = await post(false);
      }
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('OpenRouter ${res.statusCode}: ${res.body}');
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final choice = (json['choices'] as List?)?.first;
    if (choice is! Map) throw Exception('OpenRouter response kosong');
    final msg = choice['message'];
    if (msg is Map && msg['content'] != null) {
      final c = msg['content'];
      if (c is String && c.trim().isNotEmpty) return c;
      if (c is List) {
        final buf = StringBuffer();
        for (final p in c) {
          if (p is Map && p['text'] != null) buf.write(p['text']);
        }
        if (buf.isNotEmpty) return buf.toString();
      }
    }
    final reasoning = msg is Map
        ? (msg['reasoning'] ?? msg['reasoning_content'] ?? '').toString()
        : '';
    if (reasoning.trim().isNotEmpty) {
      final i = reasoning.indexOf(RegExp(r'[\[{]'));
      return i >= 0 ? reasoning.substring(i) : reasoning;
    }
    throw Exception('OpenRouter mengembalikan respons kosong');
  }
}

final openRouterServiceProvider = Provider<OpenRouterService>(
  (ref) => OpenRouterService(),
);
