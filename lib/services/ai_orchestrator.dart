import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/clip_models.dart';
import '../utils/ai_errors.dart';
import 'gemini_service.dart';
import '../utils/gemini_links.dart';
import 'groq_service.dart';
import 'local_hook_heuristics.dart';
import 'local_whisper_service.dart';
import 'openrouter_service.dart';
import 'openai_compatible_service.dart';

class AiOrchestrator {
  final GroqService groq;
  final GeminiService gemini;
  final OpenRouterService openrouter;
  final LocalWhisperService localWhisper;
  final OpenAiCompatibleService openAiCompatible;

  const AiOrchestrator({
    required this.groq,
    required this.gemini,
    required this.openrouter,
    required this.localWhisper,
    this.openAiCompatible = const OpenAiCompatibleService(),
  });

  bool _hasGroq(String key) => key.trim().isNotEmpty;
  bool _hasGemini(String key) => key.trim().isNotEmpty;
  bool _hasOpenRouter(String key) => key.trim().isNotEmpty;

  Future<TranscriptResult> transcribeAudio({
    required File audioFile,
    required String groqApiKey,
    required String geminiApiKey,
    required String groqModel,
    Duration requestTimeout = const Duration(seconds: 180),
    TranscriptSourceLanguage sourceLanguage = TranscriptSourceLanguage.auto,
    String? promptHint,
    void Function(double progress, String label, String provider)? onProgress,
    void Function(String message)? onFallbackToLocal,
  }) async {
    if ((await const FlutterSecureStorage().read(key: 'transcribeOne')) ==
        'true') {
      if (geminiApiKey.trim().isEmpty)
        throw const FormatException('Isi API key Gemini di Pengaturan.');
      return gemini.transcribeAudio(
        audioFile: audioFile,
        apiKey: geminiApiKey,
        transcribeOne: true,
        onProgress: (v, l) => onProgress?.call(v, l, 'Gemini Transcribe 1'),
      );
    }
    final errors = <String>[];
    final hasCloud = _hasGroq(groqApiKey) || _hasGemini(geminiApiKey);

    Future<TranscriptResult> runLocalFallback(String failedProvider) async {
      final msg =
          '$failedProvider gagal. Lanjut model lokal (bisa lebih lambat)…';
      onFallbackToLocal?.call(msg);
      onProgress?.call(0.0, msg, 'Lokal');
      final code = transcriptSourceLanguageCode(sourceLanguage);
      return localWhisper.transcribeAudio(
        audioFile: audioFile,
        language: code.isEmpty ? 'id' : code,
        onProgress: (p, label) => onProgress?.call(p, label, 'Lokal'),
      );
    }

    // Cloud lebih akurat & cepat — lokal hanya jika tanpa key / sebagai fallback.
    if (_hasGroq(groqApiKey)) {
      try {
        return await groq.transcribeAudio(
          audioFile: audioFile,
          apiKey: groqApiKey,
          model: groqModel,
          requestTimeout: requestTimeout,
          language: transcriptSourceLanguageCode(sourceLanguage),
          prompt: promptHint,
          onProgress: (p, label) => onProgress?.call(p, label, 'Groq'),
        );
      } catch (e) {
        errors.add('Groq: $e');
        if (!isAiRateLimitError(e) && !_hasGemini(geminiApiKey)) {
          if (await localWhisper.isInstalled()) {
            return runLocalFallback('Groq');
          }
          rethrow;
        }
      }
    }

    if (_hasGemini(geminiApiKey)) {
      try {
        return await gemini.transcribeAudio(
          audioFile: audioFile,
          apiKey: geminiApiKey,
          requestTimeout: requestTimeout,
          languageHint: transcriptSourceLanguageCode(sourceLanguage),
          dictionaryHint: promptHint,
          onProgress: (p, label) => onProgress?.call(p, label, 'Gemini'),
        );
      } catch (e) {
        errors.add('Gemini: $e');
        if (!isAiRateLimitError(e) || !_hasGroq(groqApiKey)) {
          if (await localWhisper.isInstalled()) {
            return runLocalFallback('Gemini');
          }
          rethrow;
        }
      }
    }

    if (await localWhisper.isInstalled()) {
      if (hasCloud) {
        return runLocalFallback('AI cloud');
      }
      final code = transcriptSourceLanguageCode(sourceLanguage);
      return localWhisper.transcribeAudio(
        audioFile: audioFile,
        language: code.isEmpty ? 'id' : code,
        onProgress: (p, label) => onProgress?.call(p, label, 'Lokal'),
      );
    }

    throw Exception(
      errors.isEmpty
          ? (hasCloud
                ? 'Semua AI gagal dan model lokal belum dipasang.'
                : 'Tidak ada API key AI dan model lokal belum dipasang. '
                      'Isi Groq/Gemini atau install model lokal di Pengaturan.')
          : errors.join('\n'),
    );
  }

  /// Ringkas instruksi AI user sebelum transkrip/cari klip (gate UX).
  Future<String> summarizeClipInstruction({
    required String instruction,
    required String groqApiKey,
    required String geminiApiKey,
  }) async {
    final trimmed = instruction.trim();
    if (trimmed.isEmpty) return '';
    if (_hasGemini(geminiApiKey)) {
      try {
        return await gemini.summarizeClipInstruction(
          instruction: trimmed,
          apiKey: geminiApiKey,
        );
      } catch (_) {}
    }
    if (_hasGroq(groqApiKey)) {
      try {
        return await groq.summarizeClipInstruction(
          instruction: trimmed,
          apiKey: groqApiKey,
        );
      } catch (_) {}
    }
    // Fallback lokal: tetap tampilkan gate, jangan blokir alur.
    final clipped = trimmed.length > 220
        ? '${trimmed.substring(0, 218)}…'
        : trimmed;
    return 'Mencari klip sesuai: $clipped';
  }

  Future<List<ClipSegment>> suggestHooks({
    required String transcript,
    required TranscriptResult? transcriptResult,
    required Duration videoDuration,
    required String groqApiKey,
    required String geminiApiKey,
    String openrouterApiKey = '',
    required String groqModel,
    required GroqPromptMode promptMode,
    required AutoClipEngine engine,
    required String clipDurationHint,
    String? youtubeUrl,
    int? minClips,
    int? maxClips,
    List<(Duration start, Duration end)>? excludeRanges,
    String? customPrompt,
    bool requirePrompt = false,
    ({String baseUrl, String apiKey, String model})? openAiCompatible,
    String? prefer,
  }) async {
    final errors = <String>[];
    final hasYt = normalizeYoutubeWatchUrl(youtubeUrl) != null;
    final preferOpenAiCompat =
        openAiCompatible != null &&
        openAiCompatible.apiKey.trim().isNotEmpty &&
        openAiCompatible.model.trim().isNotEmpty;
    final preferOpenRouter =
        !preferOpenAiCompat &&
        OpenRouterService.isOpenRouterClipModel(groqModel) &&
        _hasOpenRouter(openrouterApiKey);

    Future<List<ClipSegment>> runGemini() => gemini.suggestHooks(
      special: groqModel,
      transcript: transcript,
      videoDuration: videoDuration,
      apiKey: geminiApiKey,
      promptMode: promptMode,
      engine: engine,
      clipDurationHint: clipDurationHint,
      youtubeUrl: youtubeUrl,
      minClips: minClips,
      maxClips: maxClips,
      excludeRanges: excludeRanges,
      customPrompt: customPrompt,
    );

    if (groqModel == 'agentic-yt' || groqModel == 'cf-gemma')
      return runGemini();
    Future<List<ClipSegment>> runGroq() => groq.suggestHooks(
      transcript: transcript,
      videoDuration: videoDuration,
      apiKey: groqApiKey,
      model: groqModel,
      promptMode: promptMode,
      engine: engine,
      clipDurationHint: clipDurationHint,
      minClips: minClips,
      maxClips: maxClips,
      excludeRanges: excludeRanges,
      customPrompt: customPrompt,
    );

    Future<List<ClipSegment>> runOpenRouter() => openrouter.suggestHooks(
      transcript: transcript,
      videoDuration: videoDuration,
      apiKey: openrouterApiKey,
      promptMode: promptMode,
      engine: engine,
      clipDurationHint: clipDurationHint,
      minClips: minClips,
      maxClips: maxClips,
      excludeRanges: excludeRanges,
      customPrompt: customPrompt,
    );

    List<ClipSegment> runLocal() {
      if (requirePrompt)
        throw const FormatException(
          'AI belum bisa menjalankan arahan. Periksa API key dan kuota atau cari tanpa arahan.',
        );
      final src =
          transcriptResult ??
          TranscriptResult(
            text: transcript,
            cues: [
              SubtitleCue(
                start: Duration.zero,
                end: videoDuration,
                text: transcript,
              ),
            ],
          );
      return suggestHooksHeuristic(
        transcript: src,
        videoDuration: videoDuration,
        clipDurationHint: clipDurationHint,
      );
    }

    // Pilihan user di "Cari momen": AI ini dicoba dulu, sisanya tetap fallback.
    if (prefer != null) {
      final runners = <String, (bool, Future<List<ClipSegment>> Function())>{
        'gemini': (_hasGemini(geminiApiKey), runGemini),
        'groq': (
          _hasGroq(groqApiKey),
          () => groq.suggestHooks(
            transcript: transcript,
            videoDuration: videoDuration,
            apiKey: groqApiKey,
            model: OpenRouterService.isOpenRouterClipModel(groqModel)
                ? GroqService.defaultClipPlanningModel
                : groqModel,
            promptMode: promptMode,
            engine: engine,
            clipDurationHint: clipDurationHint,
            minClips: minClips,
            maxClips: maxClips,
            excludeRanges: excludeRanges,
            customPrompt: customPrompt,
          ),
        ),
        'openrouter': (_hasOpenRouter(openrouterApiKey), runOpenRouter),
      };
      final order = {prefer, 'gemini', 'groq', 'openrouter'};
      for (final name in order) {
        final runner = runners[name];
        if (runner == null || !runner.$1) continue;
        if (name != 'gemini' && transcript.trim().isEmpty) continue;
        try {
          return await runner.$2();
        } catch (e) {
          errors.add('${name[0].toUpperCase()}${name.substring(1)}: $e');
        }
      }
      if (await localWhisper.isInstalled() || transcriptResult != null) {
        final hooks = runLocal();
        if (hooks.isNotEmpty) return hooks;
      }
      throw Exception(
        errors.isEmpty
            ? 'AI yang dipilih belum punya API key.'
            : errors.join('\n'),
      );
    }

    if (preferOpenAiCompat) {
      try {
        return await this.openAiCompatible.suggestHooks(
          transcript: transcript,
          videoDuration: videoDuration,
          baseUrl: openAiCompatible.baseUrl,
          apiKey: openAiCompatible.apiKey,
          model: openAiCompatible.model,
          promptMode: promptMode,
          engine: engine,
          clipDurationHint: clipDurationHint,
          minClips: minClips,
          maxClips: maxClips,
          excludeRanges: excludeRanges,
          customPrompt: customPrompt,
        );
      } catch (e) {
        errors.add('OpenAI-compatible: $e');
      }
    }

    if (preferOpenRouter) {
      try {
        return await runOpenRouter();
      } catch (e) {
        errors.add('OpenRouter: $e');
      }
    }

    if (_hasGemini(geminiApiKey) && (hasYt || !_hasGroq(groqApiKey))) {
      try {
        return await runGemini();
      } catch (e) {
        errors.add('Gemini: $e');
        if (!isAiRateLimitError(e) && !_hasGroq(groqApiKey)) {
          if (await localWhisper.isInstalled()) return runLocal();
          if (!_hasOpenRouter(openrouterApiKey)) rethrow;
        }
      }
    }

    if (_hasGroq(groqApiKey) && !preferOpenRouter) {
      try {
        return await runGroq();
      } catch (e) {
        errors.add('Groq: $e');
        if (!isAiRateLimitError(e) ||
            (!_hasGemini(geminiApiKey) && !_hasOpenRouter(openrouterApiKey))) {
          if (await localWhisper.isInstalled()) return runLocal();
          if (!_hasOpenRouter(openrouterApiKey) && !_hasGemini(geminiApiKey)) {
            rethrow;
          }
        }
      }
    }

    if (_hasGemini(geminiApiKey)) {
      try {
        return await runGemini();
      } catch (e) {
        errors.add('Gemini retry: $e');
      }
    }

    if (_hasOpenRouter(openrouterApiKey) && !preferOpenRouter) {
      try {
        return await runOpenRouter();
      } catch (e) {
        errors.add('OpenRouter: $e');
      }
    }

    if (await localWhisper.isInstalled() || transcriptResult != null) {
      final hooks = runLocal();
      if (hooks.isNotEmpty) return hooks;
    }

    throw Exception(
      errors.isEmpty
          ? 'Tidak ada API key AI dan model lokal belum siap untuk mencari hook.'
          : errors.join('\n'),
    );
  }

  Future<TranscriptResult> translateTranscript({
    required TranscriptResult source,
    required SubtitleTranslateTarget target,
    required String groqApiKey,
    required String geminiApiKey,
    String groqModel = GroqService.defaultClipPlanningModel,
    void Function(int done, int total, String provider)? onBatchProgress,
  }) async {
    if (target == SubtitleTranslateTarget.auto || source.cues.isEmpty) {
      return source;
    }
    // Tanpa API key (model lokal) tidak bisa menerjemahkan — pakai apa adanya
    // (Whisper lokal sudah keluar bahasa asli / Indonesia). Jangan lempar error.
    if (!_hasGroq(groqApiKey) && !_hasGemini(geminiApiKey)) {
      return source;
    }
    final errors = <String>[];

    if (_hasGemini(geminiApiKey)) {
      try {
        return await gemini.translateTranscript(
          source: source,
          target: target,
          apiKey: geminiApiKey,
          onBatchProgress: (done, total) =>
              onBatchProgress?.call(done, total, 'Gemini'),
        );
      } catch (e) {
        errors.add('Gemini: $e');
        if (!isAiRateLimitError(e) && !_hasGroq(groqApiKey)) rethrow;
      }
    }

    if (_hasGroq(groqApiKey)) {
      try {
        return await groq.translateTranscript(
          source: source,
          target: target,
          apiKey: groqApiKey,
          model: groqModel,
          onBatchProgress: (done, total) =>
              onBatchProgress?.call(done, total, 'Groq'),
        );
      } catch (e) {
        errors.add('Groq: $e');
        if (!isAiRateLimitError(e) || !_hasGemini(geminiApiKey)) rethrow;
      }
    }

    if (_hasGemini(geminiApiKey)) {
      return gemini.translateTranscript(
        source: source,
        target: target,
        apiKey: geminiApiKey,
        onBatchProgress: (done, total) =>
            onBatchProgress?.call(done, total, 'Gemini'),
      );
    }

    throw Exception(
      errors.isEmpty
          ? 'Terjemahan subtitle butuh API key Groq atau Gemini.'
          : errors.join('\n'),
    );
  }
}

final aiOrchestratorProvider = Provider<AiOrchestrator>((ref) {
  return AiOrchestrator(
    groq: ref.watch(groqServiceProvider),
    gemini: ref.watch(geminiServiceProvider),
    openrouter: ref.watch(openRouterServiceProvider),
    localWhisper: ref.watch(localWhisperServiceProvider),
  );
});
