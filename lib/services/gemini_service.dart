import 'creator_ai.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../models/clip_models.dart';
import '../utils/clip_suggest_prompt.dart';
import '../utils/gemini_links.dart';
import 'groq_service.dart';

import 'gemini_speech_api.dart';

class GeminiService {
  static const defaultTextModel = 'gemini-3.5-flash-lite';

  static const transcribeModels = <String>[
    defaultTextModel,
    ...fallbackTextModels,
  ];
  static const fallbackTextModels = <String>[
    'gemini-3.1-flash-lite',
    'gemini-3.6-flash',
  ];

  static const _base = 'https://generativelanguage.googleapis.com/v1beta';

  final http.Client _client;

  GeminiService({http.Client? client}) : _client = client ?? http.Client();

  Future<void> verifyApiKey({required String apiKey}) async {
    final uri = Uri.parse('$_base/models?key=${Uri.encodeComponent(apiKey)}');
    final response = await _client
        .get(uri)
        .timeout(
          const Duration(seconds: 15),
          onTimeout: () => throw Exception('Koneksi Gemini timeout.'),
        );
    if (response.statusCode == 400 || response.statusCode == 401) {
      throw Exception('401 API key Gemini tidak valid.');
    }
    if (response.statusCode == 429) {
      throw Exception('429 rate limit Gemini.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Gagal cek Gemini: ${response.statusCode}');
    }
  }

  Future<List<ClipSegment>> suggestHooks({
    String? special,
    required String transcript,
    required Duration videoDuration,
    required String apiKey,
    required GroqPromptMode promptMode,
    required AutoClipEngine engine,
    required String clipDurationHint,
    String? youtubeUrl,
    int? minClips,
    int? maxClips,
    List<(Duration start, Duration end)>? excludeRanges,
    String? customPrompt,
  }) async {
    final fitted = special != 'cf-gemma' && transcript.length > 48000
        ? TranscriptResult.trimForClipPlan(transcript, maxChars: 48000)
        : transcript;
    final normalizedYt = special == 'cf-gemma'
        ? null
        : normalizeYoutubeWatchUrl(youtubeUrl);
    final ytHint = normalizedYt == null
        ? ''
        : ' Gunakan juga video YouTube publik yang dilampirkan untuk menilai reaksi visual / momen tanpa dialog.';
    final prompt =
        '${buildClipSuggestPrompt(transcript: fitted, videoDuration: videoDuration, promptMode: promptMode, engine: engine, clipDurationHint: clipDurationHint, minClips: minClips, maxClips: maxClips, excludeRanges: excludeRanges, customPrompt: customPrompt)}$ytHint';

    if (special == 'cf-gemma' || special == 'agentic-yt') {
      final text = special == 'cf-gemma'
          ? await cloudRun(prompt)
          : await agentVideo(apiKey, normalizedYt, prompt);
      return parseHookSegments(text, videoDuration);
    }
    final parts = <Map<String, dynamic>>[
      {'text': prompt},
      if (normalizedYt != null)
        {
          'file_data': {'file_uri': normalizedYt, 'mime_type': 'video/mp4'},
        },
    ];

    Map<String, dynamic> response;
    try {
      response = await _generateJson(
        apiKey: apiKey,
        parts: parts,
        temperature: 0.45,
      );
    } catch (e) {
      final s = e.toString();
      if (normalizedYt == null || fitted.trim().isEmpty || s.contains('429')) {
        rethrow;
      }
      response = await _generateJson(
        apiKey: apiKey,
        parts: [
          {'text': prompt.replaceFirst(ytHint, '')},
        ],
        temperature: 0.45,
      );
    }
    final text = _extractText(response);
    return parseHookSegments(text, videoDuration);
  }

  /// Ringkas instruksi user (1–2 baris) sebelum deteksi klip.
  Future<String> summarizeClipInstruction({
    required String instruction,
    required String apiKey,
  }) async {
    final trimmed = instruction.trim();
    if (trimmed.isEmpty) return '';
    final clipped = trimmed.length > kAiClipInstructionMaxChars
        ? trimmed.substring(0, kAiClipInstructionMaxChars)
        : trimmed;
    final prompt =
        'Ringkas instruksi pencarian klip user dalam 1-2 kalimat bahasa Indonesia. '
        'Sebut topik, rentang waktu jika disebut, dan niat jumlah/durasi kalau ada. '
        'Instruksi: "$clipped"\n'
        'Balas HANYA JSON: {"summary":"..."}';
    final response = await _generateJson(
      apiKey: apiKey,
      parts: [
        {'text': prompt},
      ],
      temperature: 0.2,
      timeout: const Duration(seconds: 25),
    );
    final text = _extractText(response).trim();
    if (text.isEmpty) return clipped;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map && decoded['summary'] is String) {
        final s = (decoded['summary'] as String).trim();
        if (s.isNotEmpty) return s;
      }
    } catch (_) {}
    return text.length > 280 ? '${text.substring(0, 278)}…' : text;
  }

  Future<TranscriptResult> translateTranscript({
    required TranscriptResult source,
    required SubtitleTranslateTarget target,
    required String apiKey,
    void Function(int done, int total)? onBatchProgress,
  }) async {
    if (target == SubtitleTranslateTarget.auto || source.cues.isEmpty) {
      return source;
    }
    final language = switch (target) {
      SubtitleTranslateTarget.english => 'English',
      SubtitleTranslateTarget.indonesian => 'Indonesian',
      SubtitleTranslateTarget.chinese => 'Simplified Chinese',
      SubtitleTranslateTarget.auto => 'English',
    };

    final lines = source.cues.map((c) => c.text).toList();
    onBatchProgress?.call(0, 1);
    final translated = await _translateLines(
      lines: lines,
      language: language,
      apiKey: apiKey,
    );
    onBatchProgress?.call(1, 1);

    final translatedCues = <SubtitleCue>[];
    for (var i = 0; i < source.cues.length; i++) {
      final cue = source.cues[i];
      final raw = i < translated.length ? translated[i].trim() : '';
      translatedCues.add(raw.isEmpty ? cue : cue.withEditedText(raw));
    }
    if (translatedCues.isEmpty) return source;
    return TranscriptResult(
      text: translatedCues.map((c) => c.text).join(' '),
      cues: translatedCues,
    );
  }

  /// Fallback transkrip (tanpa word timing karaoke).
  Future<TranscriptResult> transcribeAudio({
    bool transcribeOne = false,
    required File audioFile,
    required String apiKey,
    Duration requestTimeout = const Duration(seconds: 300),
    String languageHint = '',
    String? dictionaryHint,
    void Function(double progress, String label)? onProgress,
  }) async {
    onProgress?.call(0.05, 'Mengunggah audio ke Gemini…');
    final uploaded = await _uploadFile(
      apiKey: apiKey,
      file: audioFile,
      mimeType: 'audio/mp4',
    );
    onProgress?.call(0.45, 'Gemini mentranskripsi…');

    if (transcribeOne)
      return timedCues(
        await interaction(
          apiKey,
          'gemini-transcribe-1',
          [
            {
              'type': 'audio',
              'uri': uploaded.uri,
              'mime_type': uploaded.mimeType,
            },
          ],
          config: {
            'transcription_config': {
              'mode': {
                'type': 'verbatim',
                'timestamp_granularities': ['word'],
              },
            },
          },
        ),
      );
    final langLine = languageHint.trim().isEmpty
        ? ''
        : 'The spoken language is likely "$languageHint". ';
    final dictLine = (dictionaryHint ?? '').trim().isEmpty
        ? ''
        : '${dictionaryHint!.trim()} ';
    final prompt =
        'Transcribe this audio to subtitle cues. $langLine$dictLine'
        'CRITICAL: Keep the ORIGINAL spoken language exactly — do NOT translate. '
        'If the speaker speaks Indonesian, write Indonesian text (not English). '
        'If English, keep English. Same for any other language. '
        'Return ONLY a JSON array: '
        '[{"start":0.0,"end":2.5,"text":"..."}]. '
        'Timestamps in seconds from clip start. One cue per phrase.';

    final audioParts = uploaded.uri == 'inline'
        ? [
            {
              'inline_data': {
                'mime_type': uploaded.mimeType,
                'data': base64Encode(await audioFile.readAsBytes()),
              },
            },
          ]
        : [
            {
              'file_data': {
                'file_uri': uploaded.uri,
                'mime_type': uploaded.mimeType,
              },
            },
          ];

    final response = await _generateJson(
      apiKey: apiKey,
      parts: [
        {'text': prompt},
        ...audioParts,
      ],
      temperature: 0.0,
      timeout: requestTimeout,
      models: transcribeModels,
    ).timeout(requestTimeout);

    onProgress?.call(0.9, 'Memproses hasil Gemini…');
    final text = _extractText(response);
    final cues = _parseGeminiTranscriptCues(text);
    if (cues.isEmpty) {
      throw Exception(
        'Gemini tidak mengembalikan subtitle. '
        'Coba lagi atau tambahkan Groq sebagai cadangan.',
      );
    }
    final fullText = cues.map((c) => c.text).join(' ');
    onProgress?.call(1.0, 'Transkripsi selesai');
    return TranscriptResult(text: fullText, cues: cues);
  }

  Future<List<String>> _translateLines({
    required List<String> lines,
    required String language,
    required String apiKey,
  }) async {
    if (lines.isEmpty) return const [];
    final n = lines.length;
    final prompt =
        'Translate each subtitle line to $language. '
        'Return ONLY a JSON array with EXACTLY $n strings in the same order. '
        'No markdown.\n${jsonEncode(lines)}';

    final response = await _generateJson(
      apiKey: apiKey,
      parts: [
        {'text': prompt},
      ],
      temperature: 0.0,
    );
    return GroqService.parseTranslationLines(_extractText(response), n);
  }

  Future<Map<String, dynamic>> _generateJson({
    required String apiKey,
    required List<Map<String, dynamic>> parts,
    required double temperature,
    Duration timeout = const Duration(seconds: 180),
    List<String>? models,
  }) async {
    final tryModels = models ?? [defaultTextModel, ...fallbackTextModels];
    Object? lastError;
    for (final model in tryModels) {
      try {
        return await _generateContent(
          apiKey: apiKey,
          model: model,
          parts: parts,
          temperature: temperature,
          timeout: timeout,
        );
      } catch (e) {
        lastError = e;
        if (!_isModelUnavailable(e)) rethrow;
      }
    }
    throw lastError ?? Exception('Semua model Gemini gagal.');
  }

  bool _isModelUnavailable(Object error) {
    final s = error.toString().toLowerCase();
    return s.contains('not found') ||
        s.contains('not supported') ||
        s.contains('404');
  }

  Future<Map<String, dynamic>> _generateContent({
    required String apiKey,
    required String model,
    required List<Map<String, dynamic>> parts,
    required double temperature,
    required Duration timeout,
  }) async {
    final uri = Uri.parse(
      '$_base/models/$model:generateContent?key=${Uri.encodeComponent(apiKey)}',
    );
    final hasVideo = parts.any((p) => p.containsKey('file_data'));
    final body = <String, dynamic>{
      'contents': [
        {'parts': parts},
      ],
      'generationConfig': {
        'temperature': temperature,
        'responseMimeType': 'application/json',
        // Resolusi default membuat video >~45 menit melewati batas token (400).
        if (hasVideo) 'mediaResolution': 'MEDIA_RESOLUTION_LOW',
      },
    };
    final response = await _client
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(
          timeout,
          onTimeout: () => throw Exception('Gemini timeout (network).'),
        );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Gemini gagal (${response.statusCode}): ${geminiErrorText(response.body)}',
      );
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  String _extractText(Map<String, dynamic> json) {
    final candidates = json['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return '';
    final content = candidates.first['content'] as Map<String, dynamic>?;
    final parts = content?['parts'] as List<dynamic>?;
    if (parts == null || parts.isEmpty) return '';
    final buffer = StringBuffer();
    for (final part in parts) {
      if (part is! Map) continue;
      final text = part['text'];
      if (text is String && text.isNotEmpty) {
        buffer.write(text);
      }
    }
    return buffer.toString();
  }

  String _stripMarkdownFence(String content) {
    var s = content.trim();
    if (!s.startsWith('```')) return s;
    s = s.replaceFirst(RegExp(r'^```\w*\n?'), '');
    return s.replaceFirst(RegExp(r'\n?```\s*$'), '').trim();
  }

  List<SubtitleCue> _parseGeminiTranscriptCues(String content) {
    final trimmed = _stripMarkdownFence(content.trim());
    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      final match = RegExp(r'(\[[\s\S]*\]|\{[\s\S]*\})').firstMatch(trimmed);
      if (match != null) {
        try {
          decoded = jsonDecode(match.group(1)!);
        } catch (_) {}
      }
    }
    if (decoded == null) return const [];

    List<dynamic> items = const [];
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map) {
      for (final key in const [
        'cues',
        'subtitles',
        'segments',
        'items',
        'data',
      ]) {
        final raw = decoded[key];
        if (raw is List) {
          items = raw;
          break;
        }
      }
    }
    if (items.isEmpty) return const [];

    final out = <SubtitleCue>[];
    for (final item in items) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final startSec = _readCueSeconds(map, const [
        'start',
        'start_time',
        'startTime',
        'from',
        'begin',
      ]);
      final endSec = _readCueSeconds(map, const [
        'end',
        'end_time',
        'endTime',
        'to',
        'finish',
      ]);
      final text = (map['text'] ?? map['content'] ?? map['subtitle'] ?? '')
          .toString()
          .trim();
      if (startSec == null || endSec == null || endSec <= startSec) continue;
      if (text.isEmpty) continue;
      out.add(
        SubtitleCue(
          start: Duration(milliseconds: (startSec * 1000).round()),
          end: Duration(milliseconds: (endSec * 1000).round()),
          text: text,
        ),
      );
    }
    return out;
  }

  double? _readCueSeconds(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final v = map[key];
      if (v is num) return v.toDouble();
      if (v is String) {
        final direct = double.tryParse(v.trim());
        if (direct != null) return direct;
        final parts = v.split(':');
        if (parts.length == 2) {
          final m = double.tryParse(parts[0]);
          final s = double.tryParse(parts[1]);
          if (m != null && s != null) return m * 60 + s;
        }
        if (parts.length == 3) {
          final h = double.tryParse(parts[0]);
          final m = double.tryParse(parts[1]);
          final s = double.tryParse(parts[2]);
          if (h != null && m != null && s != null) return h * 3600 + m * 60 + s;
        }
      }
    }
    return null;
  }

  Future<({String uri, String mimeType})> _uploadFile({
    required String apiKey,
    required File file,
    required String mimeType,
  }) async {
    final bytes = await file.readAsBytes();
    if (bytes.length <= 18 * 1024 * 1024) {
      return (uri: 'inline', mimeType: mimeType);
    }

    final startUri = Uri.parse(
      '$_base/upload/v1beta/files?key=${Uri.encodeComponent(apiKey)}',
    );
    final displayName = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : 'audio.m4a';
    final startResponse = await _client.post(
      startUri,
      headers: {
        'Content-Type': 'application/json',
        'X-Goog-Upload-Protocol': 'resumable',
        'X-Goog-Upload-Command': 'start',
        'X-Goog-Upload-Header-Content-Length': '${bytes.length}',
        'X-Goog-Upload-Header-Content-Type': mimeType,
      },
      body: jsonEncode({
        'file': {'display_name': displayName},
      }),
    );
    if (startResponse.statusCode < 200 || startResponse.statusCode >= 300) {
      throw Exception('Gagal memulai upload Gemini: ${startResponse.body}');
    }
    final uploadUrl = startResponse.headers['x-goog-upload-url'];
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw Exception('Upload Gemini tidak mengembalikan URL.');
    }
    final uploadResponse = await _client.post(
      Uri.parse(uploadUrl),
      headers: {
        'Content-Length': '${bytes.length}',
        'X-Goog-Upload-Offset': '0',
        'X-Goog-Upload-Command': 'upload, finalize',
      },
      body: bytes,
    );
    if (uploadResponse.statusCode < 200 || uploadResponse.statusCode >= 300) {
      throw Exception('Gagal upload audio Gemini: ${uploadResponse.body}');
    }
    final json = jsonDecode(uploadResponse.body) as Map<String, dynamic>;
    final fileObj = json['file'] as Map<String, dynamic>? ?? json;
    final name = fileObj['name'] as String?;
    var fileUri = fileObj['uri'] as String?;
    var state = fileObj['state'] as String? ?? 'ACTIVE';
    if (name == null || name.isEmpty) {
      throw Exception('Upload Gemini tidak mengembalikan file name.');
    }
    for (var i = 0; i < 40 && state != 'ACTIVE'; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      final metaUri = Uri.parse(
        '$_base/$name?key=${Uri.encodeComponent(apiKey)}',
      );
      final metaResp = await _client.get(metaUri);
      if (metaResp.statusCode >= 200 && metaResp.statusCode < 300) {
        final meta = jsonDecode(metaResp.body) as Map<String, dynamic>;
        state = meta['state'] as String? ?? state;
        fileUri = meta['uri'] as String? ?? fileUri;
      }
    }
    if (fileUri == null || fileUri.isEmpty) {
      throw Exception('File Gemini belum siap diproses.');
    }
    return (uri: fileUri, mimeType: mimeType);
  }

  static const ttsFlash = geminiFlashTts;
  static const ttsLite = geminiLiteTts;

  static const ttsVoices = <(String id, String label)>[
    ('Kore', 'Kore'),
    ('Puck', 'Puck'),
    ('Aoede', 'Aoede'),
    ('Charon', 'Charon'),
    ('Fenrir', 'Fenrir'),
    ('Leda', 'Leda'),
    ('Orus', 'Orus'),
    ('Zephyr', 'Zephyr'),
  ];

  /// Text → WAV (PCM 24 kHz mono) via Gemini TTS models.
  Future<File> synthesizeSpeech({
    required String text,
    required String apiKey,
    required String model,
    String voiceName = 'Kore',
    void Function(String label)? onStatus,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw Exception('Teks kosong.');
    }
    onStatus?.call('Mengirim ke Gemini TTS…');
    final pcm =
        await speechPcm(
          _client,
          key: apiKey,
          text: trimmed,
          voice: voiceName,
          preferred: model,
        ).timeout(
          const Duration(seconds: 120),
          onTimeout: () => throw Exception('Gemini TTS timeout.'),
        );
    onStatus?.call('Menyimpan audio…');
    const rate = 24000;
    final dir = await Directory.systemTemp.createTemp('klippod_gemini_tts_');
    final out = File(
      '${dir.path}/tts_${DateTime.now().millisecondsSinceEpoch}.wav',
    );
    await out.writeAsBytes(_pcmToWav(pcm, sampleRate: rate));
    return out;
  }

  List<int> _pcmToWav(List<int> pcm, {required int sampleRate}) {
    const channels = 1;
    const bitsPerSample = 16;
    final byteRate = sampleRate * channels * bitsPerSample ~/ 8;
    final blockAlign = channels * bitsPerSample ~/ 8;
    final dataSize = pcm.length;
    final buffer = ByteData(44 + dataSize);
    void writeString(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        buffer.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeString(0, 'RIFF');
    buffer.setUint32(4, 36 + dataSize, Endian.little);
    writeString(8, 'WAVE');
    writeString(12, 'fmt ');
    buffer.setUint32(16, 16, Endian.little);
    buffer.setUint16(20, 1, Endian.little);
    buffer.setUint16(22, channels, Endian.little);
    buffer.setUint32(24, sampleRate, Endian.little);
    buffer.setUint32(28, byteRate, Endian.little);
    buffer.setUint16(32, blockAlign, Endian.little);
    buffer.setUint16(34, bitsPerSample, Endian.little);
    writeString(36, 'data');
    buffer.setUint32(40, dataSize, Endian.little);
    final bytes = buffer.buffer.asUint8List();
    bytes.setRange(44, 44 + dataSize, pcm);
    return bytes;
  }
}

/// Pesan satu baris dari body error Gemini (JSON `{"error":{"message":...}}`).
String geminiErrorText(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map && decoded['error'] is Map) {
      final err = decoded['error'] as Map;
      final msg = err['message']?.toString().trim() ?? '';
      final status = err['status']?.toString() ?? '';
      if (msg.isNotEmpty) {
        final text = status.isEmpty ? msg : '$status: $msg';
        return text.replaceAll(RegExp(r'\s+'), ' ');
      }
    }
  } catch (_) {}
  final flat = body.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > 300 ? '${flat.substring(0, 300)}…' : flat;
}

final geminiServiceProvider = Provider<GeminiService>((ref) => GeminiService());
