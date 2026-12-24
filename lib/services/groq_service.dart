import 'dart:io';
import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/clip_models.dart';
import '../utils/clip_suggest_prompt.dart';
import 'clip_plan_shards.dart';
import 'groq_usage.dart';
import 'openrouter_service.dart';
import 'transcript_cleaner.dart';

int? whisperRetrySeconds(http.Response r) {
  if (r.statusCode != 429 ||
      RegExp(
        r'audio seconds per day|\bASD\b',
        caseSensitive: false,
      ).hasMatch(r.body))
    return null;
  final delay = double.tryParse(r.headers['retry-after'] ?? '');
  if (delay == null || !delay.isFinite || delay < 0 || delay > 60) return null;
  return delay.ceil().clamp(1, 60);
}

class GroqService {
  /// Transkrip & clip planning — selaras desktop Klippod (Agu 2026).
  static const defaultTranscriptionModel = 'whisper-large-v3-turbo';

  /// Pengganti resmi Groq untuk llama-3.3-70b-versatile (shutdown 16 Agu 2026).
  static const defaultClipPlanningModel = 'openai/gpt-oss-120b';
  static const defaultTranslateModel = 'openai/gpt-oss-20b';
  static const ownAiClipModelId = 'own-ai';

  static bool isOwnAiClipModel(String? modelId) {
    final id = (modelId ?? '').trim().toLowerCase();
    return id == ownAiClipModelId ||
        id == 'own_ai' ||
        id == 'chatgpt' ||
        id == 'byo-ai';
  }

  static const clipModelFallbackChain = [
    defaultClipPlanningModel,
    defaultTranslateModel, // openai/gpt-oss-20b
    'qwen/qwen3.8-27b',
  ];

  static const whisperModelChain = [
    defaultTranscriptionModel,
    'whisper-large-v3',
  ];

  /// Budget clip-plan — selaras desktop (request 5200, output 2048, shard multi-model).
  static const clipPlanMaxRequestTokens = ClipPlanBudget.maxRequestTokens;
  static const clipPlanMaxOutputTokens = ClipPlanBudget.maxOutputTokens;
  static int get clipPlanMaxTranscriptChars =>
      ClipPlanBudget.maxTranscriptChars;

  static const deprecatedClipModels = {
    'deepseek-r1-distill-llama-70b',
    'deepseek-r1-distill-llama-70b-specdec',
    'deepseek-r1-distill-qwen-32b',
    'llama-3.3-70b-versatile',
    'llama-3.3-70b-specdec',
    'llama-3.1-8b-instant',
    'llama-3.1-70b-versatile',
    'llama3-70b-8192',
    'llama3-8b-8192',
    'gemma2-9b-it',
    'mixtral-8x7b-32768',
    'qwen-2.5-32b',
    'qwen/qwen3-32b',
    'qwen-qwq-32b',
    'qwen-qwq-32b-preview',
    'meta-llama/llama-4-scout-17b-16e-instruct',
    'meta-llama/llama-4-maverick-17b-128e-instruct',
    'moonshotai/kimi-k2-instruct',
    'moonshotai/kimi-k2-instruct-0905',
  };

  static String normalizeClipModelId(String? modelId) {
    final id = (modelId ?? '').trim();
    if (id == 'cf-gemma') return id;
    if (id == 'qwen/qwen3.6-27b') return 'qwen/qwen3.8-27b';
    if (id.isEmpty || deprecatedClipModels.contains(id)) {
      return defaultClipPlanningModel;
    }
    if (isOwnAiClipModel(id)) return ownAiClipModelId;
    if (OpenRouterService.isOpenRouterClipModel(id)) {
      return OpenRouterService.clipModelId;
    }
    if (clipModelFallbackChain.contains(id)) return id;
    return defaultClipPlanningModel;
  }

  static GroqModelCatalog defaultModelCatalog() {
    return const GroqModelCatalog(
      transcriptionModels: [defaultTranscriptionModel],
      clipModels: clipModelFallbackChain,
      syncedFromApi: false,
      message: null,
    );
  }

  static GroqModelCatalog sanitizeCatalog(GroqModelCatalog _) =>
      defaultModelCatalog();
  final http.Client _client;
  // Keep only successful results for this provider instance, never audio or raw keys.
  final _completed = <String, ({DateTime until, TranscriptResult result})>{};
  GroqUsageInfo? lastUsage;
  final void Function(GroqUsageInfo? usage)? onUsage;

  GroqService({http.Client? client, this.onUsage})
    : _client = client ?? http.Client();

  void _captureUsage(http.Response response, String model) {
    lastUsage = mergeGroqUsage(
      lastUsage,
      extractGroqUsage(response.headers, model: model),
    );
    onUsage?.call(lastUsage);
  }

  Future<TranscriptResult> transcribeAudio({
    required File audioFile,
    required String apiKey,
    required String model,
    Duration requestTimeout = const Duration(seconds: 180),
    String language = '',
    String? prompt,
    void Function(double progress, String label)? onProgress,
  }) async {
    final fileBytes = await audioFile.readAsBytes();
    final cacheKey = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              apiKey,
              model,
              language,
              prompt,
              sha256.convert(fileBytes).toString(),
            ]),
          ),
        )
        .toString();
    final now = DateTime.now();
    _completed.removeWhere((_, e) => !e.until.isAfter(now));
    final cached = _completed[cacheKey];
    if (cached != null) {
      onProgress?.call(1, 'Memakai transkrip bagian yang sudah selesai');
      return cached.result;
    }
    Future<http.Response> callModel(String candidate) async {
      final uri = Uri.parse(
        'https://api.groq.com/openai/v1/audio/transcriptions',
      );
      onProgress?.call(0.05, 'Membaca file audio...');
      onProgress?.call(0.35, 'Mengunggah ke Groq...');
      final fileName = audioFile.uri.pathSegments.isNotEmpty
          ? audioFile.uri.pathSegments.last
          : 'audio.m4a';
      final body = _buildTranscriptionMultipart(
        model: candidate,
        fileName: fileName,
        fileBytes: fileBytes,
        language: language,
        prompt: prompt,
      );
      onProgress?.call(0.55, 'Whisper memproses...');
      return _client
          .post(
            uri,
            headers: {
              'Authorization': 'Bearer $apiKey',
              'Content-Type': 'multipart/form-data; boundary=${body.boundary}',
            },
            body: body.bytes,
          )
          .timeout(
            requestTimeout,
            onTimeout: () => throw Exception('Transkripsi timeout (network).'),
          );
    }

    final preferred = model.trim().isEmpty
        ? defaultTranscriptionModel
        : model.trim();
    final chain = <String>[
      preferred,
      ...whisperModelChain.where((id) => id != preferred),
    ];

    Object? lastError;
    http.Response? response;
    var usedModel = preferred;
    for (final candidate in chain) {
      try {
        var res = await callModel(candidate);
        if (res.statusCode == 429) {
          final wait = whisperRetrySeconds(res);
          if (wait != null) {
            onProgress?.call(
              0.55,
              'Kuota Groq · mencoba lagi dalam $wait detik',
            );
            await Future<void>.delayed(Duration(seconds: wait));
            res = await callModel(candidate);
          }
          if (res.statusCode == 429) {
            _captureUsage(res, candidate);
            lastError = Exception(
              '429 Kuota audio Groq tercapai. Coba lagi setelah kuota tersedia atau gunakan AI lain.',
            );
            continue;
          }
        }
        _captureUsage(res, candidate);
        if (res.statusCode >= 200 && res.statusCode < 300) {
          response = res;
          usedModel = candidate;
          break;
        }
        lastError = Exception('Gagal transkrip: ${res.statusCode} ${res.body}');
        final body = res.body.toLowerCase();
        final canFallback =
            res.statusCode == 400 ||
            res.statusCode == 404 ||
            body.contains('model') ||
            body.contains('decommission') ||
            body.contains('not found') ||
            body.contains('unsupported');
        if (!canFallback) throw lastError;
      } catch (e) {
        lastError = e;
        final s = '$e'.toLowerCase();
        final canFallback =
            s.contains('400') ||
            s.contains('404') ||
            s.contains('model') ||
            s.contains('not found');
        if (!canFallback) rethrow;
      }
    }
    if (response == null) {
      throw lastError ?? Exception('Transkrip Groq gagal');
    }
    void _ = usedModel;

    onProgress?.call(0.92, 'Memproses hasil...');
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final text = (json['text'] ?? '') as String? ?? '';
    final allWords = _collectWordTimings(json);

    final segmentsRaw = (json['segments'] as List<dynamic>?) ?? [];
    final rawMaps = <Map<String, dynamic>>[];
    var cues = segmentsRaw
        .map((seg) {
          final map = seg as Map<String, dynamic>? ?? {};
          rawMaps.add(map);
          final start = (map['start'] as num?)?.toDouble() ?? 0.0;
          final end = (map['end'] as num?)?.toDouble() ?? start;
          final t = (map['text'] ?? '') as String? ?? '';
          final cueStart = Duration(milliseconds: (start * 1000).round());
          final cueEnd = Duration(milliseconds: (end * 1000).round());
          final segWords = _parseWordList(map['words']);
          final wordTimings = segWords.isNotEmpty
              ? segWords
              : allWords
                    .where((w) => w.end > cueStart && w.start < cueEnd)
                    .toList();
          return SubtitleCue(
            start: cueStart,
            end: cueEnd,
            text: t.trim(),
            wordTimings: wordTimings.isEmpty ? null : wordTimings,
          );
        })
        .where((c) => c.text.isNotEmpty && c.end > c.start)
        .toList();

    if (cues.isEmpty && allWords.isNotEmpty) {
      cues = cuesFromWordTimings(allWords);
    }

    onProgress?.call(1.0, 'Transkripsi selesai');
    final cleaned = cleanTranscriptResult(
      TranscriptResult(text: text, cues: cues),
      rawSegments: rawMaps,
    );
    if (cleaned.cues.isNotEmpty) {
      if (_completed.length >= 16) _completed.remove(_completed.keys.first);
      _completed[cacheKey] = (
        until: DateTime.now().add(const Duration(minutes: 90)),
        result: cleaned,
      );
    }
    return cleaned;
  }

  static List<SubtitleWordTiming> _collectWordTimings(
    Map<String, dynamic> json,
  ) {
    final out = <SubtitleWordTiming>[];
    final seen = <String>{};

    void addAll(List<SubtitleWordTiming> list) {
      for (final w in list) {
        final key =
            '${w.start.inMilliseconds}:${w.end.inMilliseconds}:${w.word}';
        if (seen.add(key)) out.add(w);
      }
    }

    addAll(_parseWordList(json['words']));
    for (final seg in (json['segments'] as List<dynamic>?) ?? []) {
      if (seg is! Map) continue;
      addAll(_parseWordList(Map<String, dynamic>.from(seg)['words']));
    }

    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  static List<SubtitleWordTiming> _parseWordList(Object? raw) {
    final out = <SubtitleWordTiming>[];
    for (final item in (raw as List<dynamic>?) ?? []) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final w = (map['word'] ?? '').toString().trim();
      if (w.isEmpty) continue;
      final start = (map['start'] as num?)?.toDouble() ?? 0.0;
      final end = (map['end'] as num?)?.toDouble() ?? start;
      if (end <= start) continue;
      out.add(
        SubtitleWordTiming(
          word: w,
          start: Duration(milliseconds: (start * 1000).round()),
          end: Duration(milliseconds: (end * 1000).round()),
        ),
      );
    }
    return out;
  }

  /// Grup kata Whisper jadi cue (desktop: gap>0.9s / span>4.5s / count>=12).
  static List<SubtitleCue> cuesFromWordTimings(List<SubtitleWordTiming> words) {
    if (words.isEmpty) return const [];
    const gapBreak = Duration(milliseconds: 900);
    const maxSpan = Duration(milliseconds: 4500);
    const maxWords = 12;
    final cues = <SubtitleCue>[];
    var group = <SubtitleWordTiming>[words.first];

    void flush() {
      if (group.isEmpty) return;
      final text = group.map((w) => w.word).join(' ').trim();
      if (text.isEmpty) {
        group = [];
        return;
      }
      cues.add(
        SubtitleCue(
          start: group.first.start,
          end: group.last.end,
          text: text,
          wordTimings: List<SubtitleWordTiming>.from(group),
        ),
      );
      group = [];
    }

    for (var i = 1; i < words.length; i++) {
      final prev = words[i - 1];
      final w = words[i];
      final gap = w.start - prev.end;
      final span = w.end - group.first.start;
      if (gap > gapBreak || span > maxSpan || group.length >= maxWords) {
        flush();
        group = [w];
      } else {
        group.add(w);
      }
    }
    flush();
    return cues;
  }

  static ({String boundary, List<int> bytes}) _buildTranscriptionMultipart({
    required String model,
    required String fileName,
    required List<int> fileBytes,
    String language = '',
    String? prompt,
  }) {
    final boundary =
        'klippod${DateTime.now().microsecondsSinceEpoch}${math.Random().nextInt(99999)}';
    final buf = <int>[];

    void field(String name, String value) {
      buf.addAll(utf8.encode('--$boundary\r\n'));
      buf.addAll(
        utf8.encode('Content-Disposition: form-data; name="$name"\r\n\r\n'),
      );
      buf.addAll(utf8.encode('$value\r\n'));
    }

    field('model', model);
    field('response_format', 'verbose_json');
    field('temperature', '0');
    if (language.trim().isNotEmpty) {
      field('language', language.trim());
    }
    final promptText = (prompt ?? '').trim();
    if (promptText.isNotEmpty) {
      field('prompt', promptText);
    }
    // Map di MultipartRequest hanya simpan satu nilai -- kirim dua field sama.
    field('timestamp_granularities[]', 'word');
    field('timestamp_granularities[]', 'segment');

    buf.addAll(utf8.encode('--$boundary\r\n'));
    buf.addAll(
      utf8.encode(
        'Content-Disposition: form-data; name="file"; filename="$fileName"\r\n',
      ),
    );
    buf.addAll(utf8.encode('Content-Type: application/octet-stream\r\n\r\n'));
    buf.addAll(fileBytes);
    buf.addAll(utf8.encode('\r\n'));
    buf.addAll(utf8.encode('--$boundary--\r\n'));

    return (boundary: boundary, bytes: buf);
  }

  Future<List<ClipSegment>> suggestHooks({
    required String transcript,
    required Duration videoDuration,
    required String apiKey,
    required String model,
    required GroqPromptMode promptMode,
    required AutoClipEngine engine,
    required String clipDurationHint,
    int? minClips,
    int? maxClips,
    List<(Duration start, Duration end)>? excludeRanges,
    String? customPrompt,
  }) async {
    final primary = normalizeClipModelId(model);
    final shards = buildClipPlanShards(
      transcript,
      modelChain: clipModelFallbackChain,
      preferredModel: primary,
      minClips: minClips ?? 8,
      maxClips: maxClips ?? 15,
    );
    if (shards.isEmpty) {
      throw Exception('Transkrip kosong untuk clip plan');
    }

    final byModel = <String, List<ClipPlanShard>>{};
    for (final s in shards) {
      byModel.putIfAbsent(s.model, () => []).add(s);
    }

    final parts = await Future.wait([
      for (final entry in byModel.entries)
        _runClipShardQueue(
          model: entry.key,
          shards: entry.value,
          apiKey: apiKey,
          videoDuration: videoDuration,
          promptMode: promptMode,
          engine: engine,
          clipDurationHint: clipDurationHint,
          excludeRanges: excludeRanges,
          customPrompt: customPrompt,
        ),
    ]);

    final merged = <ClipSegment>[];
    final seen = <String>{};
    for (final part in parts) {
      for (final seg in part.clips) {
        final key = '${seg.start?.inMilliseconds}-${seg.end?.inMilliseconds}';
        if (seen.add(key)) merged.add(seg);
      }
    }
    merged.sort((a, b) => (b.hookScore ?? 0).compareTo(a.hookScore ?? 0));
    if (merged.isEmpty) {
      for (final part in parts) {
        final error = part.error;
        if (error != null) throw error;
      }
      throw Exception(
        'Tidak ditemukan klip yang sesuai. Coba rentang lain atau buat klip manual.',
      );
    }
    final keep = math.max(maxClips ?? 15, 8);
    final n = math.min(keep, merged.length);
    return [for (var i = 0; i < n; i++) merged[i].copyWith(index: i)];
  }

  Future<({List<ClipSegment> clips, Object? error})> _runClipShardQueue({
    required String model,
    required List<ClipPlanShard> shards,
    required String apiKey,
    required Duration videoDuration,
    required GroqPromptMode promptMode,
    required AutoClipEngine engine,
    required String clipDurationHint,
    List<(Duration start, Duration end)>? excludeRanges,
    String? customPrompt,
  }) async {
    final out = <ClipSegment>[];
    Object? lastError;
    for (final shard in shards) {
      final excerpt = shard.text.length > ClipPlanBudget.maxTranscriptChars
          ? ClipPlanBudget.trimTranscript(shard.text)
          : shard.text;
      try {
        final hooks = await _requestClipPlanOnce(
          model: model,
          excerpt: excerpt,
          minClips: shard.minClips,
          maxClips: shard.maxClips,
          apiKey: apiKey,
          videoDuration: videoDuration,
          promptMode: promptMode,
          engine: engine,
          clipDurationHint: clipDurationHint,
          excludeRanges: excludeRanges,
          customPrompt: customPrompt,
        );
        out.addAll(hooks);
      } catch (e) {
        lastError = e;
        final s = '$e'.toLowerCase();
        final isTpm = s.contains('429') || s.contains('rate limit');
        if (!isTpm) continue;
        await Future<void>.delayed(const Duration(seconds: 28));
        final smaller = ClipPlanBudget.trimTranscript(
          excerpt,
          maxChars: math.max(800, excerpt.length ~/ 2),
        );
        try {
          final hooks = await _requestClipPlanOnce(
            model: model,
            excerpt: smaller,
            minClips: shard.minClips,
            maxClips: math.min(shard.maxClips, 6),
            apiKey: apiKey,
            videoDuration: videoDuration,
            promptMode: promptMode,
            engine: engine,
            clipDurationHint: clipDurationHint,
            excludeRanges: excludeRanges,
            customPrompt: customPrompt,
          );
          out.addAll(hooks);
        } catch (retryError) {
          lastError = retryError;
        }
      }
    }
    return (clips: out, error: lastError);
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
    final body = <String, dynamic>{
      'model': defaultTranslateModel,
      'temperature': 0.2,
      'max_tokens': 180,
      'response_format': {'type': 'json_object'},
      'messages': [
        {
          'role': 'system',
          'content':
              'Ringkas instruksi pencarian klip user dalam 1-2 kalimat bahasa Indonesia. '
              'Sebut topik, rentang waktu jika disebut, dan niat jumlah/durasi kalau ada. '
              'Balas HANYA JSON: {"summary":"..."}.',
        },
        {'role': 'user', 'content': clipped},
      ],
    };
    final response = await _client
        .post(
          Uri.parse('https://api.groq.com/openai/v1/chat/completions'),
          headers: {
            'Authorization': 'Bearer $apiKey',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(
          const Duration(seconds: 25),
          onTimeout: () => throw Exception('Ringkas instruksi timeout.'),
        );
    _captureUsage(response, defaultTranslateModel);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Gagal ringkas instruksi: ${response.statusCode} ${response.body}',
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final content =
        (json['choices'] as List?)?.first?['message']?['content'] as String? ??
        '';
    return _parseInstructionSummary(content, fallback: clipped);
  }

  static String _parseInstructionSummary(
    String content, {
    required String fallback,
  }) {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return fallback;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map && decoded['summary'] is String) {
        final s = (decoded['summary'] as String).trim();
        if (s.isNotEmpty) return s;
      }
    } catch (_) {
      // plain text fallback
    }
    return trimmed.length > 280 ? '${trimmed.substring(0, 278)}…' : trimmed;
  }

  Future<List<ClipSegment>> _requestClipPlanOnce({
    required String model,
    required String excerpt,
    required int minClips,
    required int maxClips,
    required String apiKey,
    required Duration videoDuration,
    required GroqPromptMode promptMode,
    required AutoClipEngine engine,
    required String clipDurationHint,
    List<(Duration start, Duration end)>? excludeRanges,
    String? customPrompt,
  }) async {
    final prompt = buildClipSuggestPrompt(
      transcript: excerpt,
      videoDuration: videoDuration,
      promptMode: promptMode,
      engine: engine,
      clipDurationHint: clipDurationHint,
      minClips: minClips,
      maxClips: maxClips,
      excludeRanges: excludeRanges,
      customPrompt: customPrompt,
    );
    final body = <String, dynamic>{
      'model': model,
      'temperature': 0.35,
      'max_tokens': ClipPlanBudget.maxOutputTokens,
      'response_format': {'type': 'json_object'},
      'messages': [
        {
          'role': 'system',
          'content':
              'Balas HANYA JSON valid. Prefer {"clips":[...]} '
              'atau array langsung. Tanpa markdown.',
        },
        {'role': 'user', 'content': 'Tidak ada hook awal.'},
        {'role': 'user', 'content': prompt},
      ],
    };
    for (final candidate in {model, ...clipModelFallbackChain}) {
      body['model'] = candidate;
      if (candidate.contains('gpt-oss')) {
        body['reasoning_effort'] = 'low';
      } else if (candidate.contains('qwen')) {
        body['reasoning_effort'] = 'none';
      }

      final response = await _client
          .post(
            Uri.parse('https://api.groq.com/openai/v1/chat/completions'),
            headers: {
              'Authorization': 'Bearer $apiKey',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(
            const Duration(seconds: 120),
            onTimeout: () => throw Exception('AI hook timeout.'),
          );
      _captureUsage(response, candidate);
      if (response.statusCode == 404 ||
          (response.statusCode == 400 &&
              RegExp(
                'decommission|model[_ ](not[_ ]found|unavailable)|model.*(does not exist|no longer|not supported)',
                caseSensitive: false,
              ).hasMatch(response.body))) {
        continue;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401) {
          throw Exception('API key Groq ditolak. Periksa kunci di Pengaturan.');
        }
        if (response.statusCode == 429) {
          throw Exception(
            'Batas penggunaan Groq tercapai (HTTP 429). Coba lagi sebentar.',
          );
        }
        throw Exception(
          'Gagal meminta klip ke Groq (HTTP ${response.statusCode}).',
        );
      }
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final content =
          (json['choices'] as List?)?.first?['message']?['content']
              as String? ??
          '';
      return parseHookSegments(content, videoDuration);
    }
    throw Exception('Model klip Groq tidak tersedia. Coba penyedia AI lain.');
  }

  /// Terjemahkan cue subtitle ke bahasa target (setelah Whisper).
  Future<TranscriptResult> translateTranscript({
    required TranscriptResult source,
    required SubtitleTranslateTarget target,
    required String apiKey,
    String model = defaultTranslateModel,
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

    final translatedCues = <SubtitleCue>[];
    const batchSize = 12;
    final batchCount = (source.cues.length + batchSize - 1) ~/ batchSize;
    var batchIndex = 0;
    for (var i = 0; i < source.cues.length; i += batchSize) {
      final batch = source.cues.skip(i).take(batchSize).toList();
      batchIndex++;
      onBatchProgress?.call(batchIndex, batchCount);
      final lines = batch.map((c) => c.text).toList();
      final translated = await _translateSubtitleBatch(
        lines: lines,
        language: language,
        apiKey: apiKey,
        model: model,
      );
      for (var j = 0; j < batch.length; j++) {
        final raw = translated[j].trim();
        final cue = batch[j];
        translatedCues.add(raw.isEmpty ? cue : cue.withEditedText(raw));
      }
    }

    if (translatedCues.isEmpty) return source;
    final fullText = translatedCues.map((c) => c.text).join(' ');
    return TranscriptResult(text: fullText, cues: translatedCues);
  }

  Future<List<String>> _translateSubtitleBatch({
    required List<String> lines,
    required String language,
    required String apiKey,
    required String model,
  }) async {
    if (lines.isEmpty) return const [];

    Future<List<String>> requestOnce({required bool strict}) async {
      final n = lines.length;
      final uri = Uri.parse('https://api.groq.com/openai/v1/chat/completions');
      final body = {
        'model': model,
        'temperature': 0.0,
        'messages': [
          {
            'role': 'system',
            'content':
                'Translate each subtitle line to $language. '
                'Output MUST be a JSON array with EXACTLY $n strings, same order. '
                'One string per input line, no merging or splitting. '
                'No markdown, no commentary, only the JSON array.',
          },
          if (strict)
            {
              'role': 'user',
              'content':
                  'Input has $n lines. Return JSON array of exactly $n strings:\n'
                  '${jsonEncode(lines)}',
            }
          else
            {'role': 'user', 'content': jsonEncode(lines)},
        ],
      };
      final response = await _client
          .post(
            uri,
            headers: {
              'Authorization': 'Bearer $apiKey',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(
            const Duration(seconds: 120),
            onTimeout: () => throw Exception('Terjemahan timeout.'),
          );
      _captureUsage(response, model);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          'Gagal terjemah subtitle: ${response.statusCode} ${response.body}',
        );
      }
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final content =
          (json['choices'] as List?)?.first?['message']?['content']
              as String? ??
          '';
      return _parseTranslationLines(content, n);
    }

    try {
      return await requestOnce(strict: false);
    } catch (_) {
      return await requestOnce(strict: true);
    }
  }

  static List<String> parseTranslationLines(String content, int expected) {
    return _parseTranslationLines(content, expected);
  }

  static List<String> _parseTranslationLines(String content, int expected) {
    var text = content.trim();
    if (text.startsWith('```')) {
      text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\n?'), '');
      text = text.replaceFirst(RegExp(r'\n?```\s*$'), '');
      text = text.trim();
    }

    Object? decoded;
    final arrayMatch = RegExp(r'\[[\s\S]*\]').firstMatch(text);
    if (arrayMatch != null) {
      try {
        decoded = jsonDecode(arrayMatch.group(0)!);
      } catch (_) {}
    }
    if (decoded == null) {
      try {
        decoded = jsonDecode(text);
      } catch (_) {}
    }

    List<String>? strings;
    if (decoded is List) {
      strings = decoded.map((e) => e.toString().trim()).toList();
    } else if (decoded is Map) {
      for (final key in ['lines', 'translations', 'result', 'data']) {
        final v = decoded[key];
        if (v is List) {
          strings = v.map((e) => e.toString().trim()).toList();
          break;
        }
      }
    }

    if (strings == null || strings.isEmpty) {
      throw Exception('Format terjemahan tidak valid.');
    }

    if (strings.length == expected) return strings;
    if (strings.length > expected) {
      return strings.sublist(0, expected);
    }
    // LLM menggabung baris -- pad supaya tidak gagal total
    return [...strings, ...List.filled(expected - strings.length, '')];
  }

  /// Cek API key valid; model tetap fixed (tanpa dropdown).
  Future<void> verifyApiKey({required String apiKey}) async {
    final uri = Uri.parse('https://api.groq.com/openai/v1/models');
    final response = await _client
        .get(uri, headers: {'Authorization': 'Bearer $apiKey'})
        .timeout(
          const Duration(seconds: 15),
          onTimeout: () => throw Exception('Koneksi Groq timeout.'),
        );
    if (response.statusCode == 401) {
      throw Exception('401 API key tidak valid.');
    }
    if (response.statusCode == 429) {
      throw Exception('429 rate limit Groq.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Gagal cek Groq: ${response.statusCode}');
    }
  }
}

List<ClipSegment> parseHookSegments(String content, Duration videoDuration) {
  dynamic decoded;
  try {
    decoded = jsonDecode(content);
  } catch (_) {
    final obj = RegExp(r'\{[\s\S]*\}').firstMatch(content);
    if (obj != null) {
      try {
        decoded = jsonDecode(obj.group(0)!);
      } catch (_) {}
    }
    if (decoded == null) {
      final arr = RegExp(r'\[[\s\S]*\]').firstMatch(content);
      if (arr != null) {
        try {
          decoded = jsonDecode(arr.group(0)!);
        } catch (_) {}
      }
    }
  }
  if (decoded == null) return const [];

  final List list;
  if (decoded is List) {
    list = decoded;
  } else if (decoded is Map && decoded['clips'] is List) {
    list = decoded['clips'] as List;
  } else {
    return const [];
  }

  final maxSec = videoDuration.inSeconds;
  final out = <ClipSegment>[];
  for (var i = 0; i < list.length; i++) {
    final item = list[i];
    if (item is! Map) continue;
    final map = Map<String, dynamic>.from(item);
    final startSec = _hookSeconds(
      map['start_time'] ?? map['startTime'] ?? map['starttime'] ?? map['start'],
    );
    final endSec = _hookSeconds(
      map['end_time'] ?? map['endTime'] ?? map['endtime'] ?? map['end'],
    );
    if (startSec == null || endSec == null || endSec <= startSec) continue;
    final cappedEnd = maxSec > 0 ? math.min(endSec, maxSec.toDouble()) : endSec;
    final cappedStart = maxSec > 0
        ? startSec.clamp(0, maxSec.toDouble())
        : math.max(0, startSec);
    if (cappedEnd <= cappedStart) continue;
    final reason = (map['hook_text'] ??
            map['hookText'] ??
            map['hooktext'] ??
            map['title'] ??
            map['reason'] ??
            map['caption'] ??
            '')
        .toString()
        .trim();
    final scoreRaw = map['score'] ?? map['hookScore'];
    double? hookScore;
    if (scoreRaw is num) {
      hookScore = scoreRaw.toDouble();
    } else if (scoreRaw is String) {
      hookScore = double.tryParse(scoreRaw.trim());
    }
    final keywords = <String>[];
    final seenKw = <String>{};
    final kwRaw = map['keywords'] ?? map['keyword'];
    if (kwRaw is List) {
      for (final item in kwRaw) {
        final t = item.toString().trim();
        if (t.isEmpty) continue;
        if (seenKw.add(t.toLowerCase())) keywords.add(t);
      }
    } else if (kwRaw is String && kwRaw.trim().isNotEmpty) {
      for (final part in kwRaw.split(RegExp(r'[,|;]'))) {
        final t = part.trim();
        if (t.isEmpty) continue;
        if (seenKw.add(t.toLowerCase())) keywords.add(t);
      }
    }
    out.add(
      ClipSegment(
        index: i,
        start: Duration(milliseconds: (cappedStart * 1000).round()),
        end: Duration(milliseconds: (cappedEnd * 1000).round()),
        caption: reason.isEmpty ? null : reason,
        hookScore: hookScore,
        keywords: keywords.take(12).toList(),
      ),
    );
  }
  out.sort((a, b) => (b.hookScore ?? 0).compareTo(a.hookScore ?? 0));
  return out;
}

double? _hookSeconds(Object? value) {
  if (value is num) return value.toDouble();
  if (value is! String) return null;
  final raw = value.trim();
  final asNum = double.tryParse(raw);
  if (asNum != null) return asNum;
  final parts = raw.split(':');
  if (parts.length == 3) {
    final h = double.tryParse(parts[0]) ?? 0;
    final m = double.tryParse(parts[1]) ?? 0;
    final s = double.tryParse(parts[2]) ?? 0;
    return h * 3600 + m * 60 + s;
  }
  if (parts.length == 2) {
    final m = double.tryParse(parts[0]) ?? 0;
    final s = double.tryParse(parts[1]) ?? 0;
    return m * 60 + s;
  }
  return null;
}

final groqServiceProvider = Provider<GroqService>((ref) => GroqService());
