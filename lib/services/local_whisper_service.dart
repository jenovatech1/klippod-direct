import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:whisper_ggml/whisper_ggml.dart';

import '../models/clip_models.dart';
import 'transcript_cleaner.dart';
import 'video_pipeline.dart';

/// Whisper base on-device (~142MB). Lebih akurat dari Tiny; tetap opsional.
class LocalWhisperService {
  static const WhisperModel preferredModel = WhisperModel.base;
  static const approxSizeLabel = '~142 MB';
  // Exact size of ggml-base.bin in ggerganov/whisper.cpp (Hugging Face LFS).
  static const _expectedModelBytes = 147951465;

  final VideoPipeline pipeline;
  final WhisperController _controller = WhisperController();
  final Future<String> Function()? _modelPathProvider;
  final http.Client Function() _downloadClientFactory;
  Future<void>? _installing;

  LocalWhisperService({
    required this.pipeline,
    Future<String> Function()? modelPathProvider,
    http.Client Function()? downloadClientFactory,
  }) : _modelPathProvider = modelPathProvider,
       _downloadClientFactory = downloadClientFactory ?? http.Client.new;

  Future<String> modelPath() =>
      _modelPathProvider?.call() ?? _controller.getPath(preferredModel);

  static Future<bool> _isValidModelFile(File file) async {
    try {
      if (!await file.exists() || await file.length() != _expectedModelBytes) {
        return false;
      }
      final handle = await file.open();
      try {
        final magic = await handle.read(4);
        // GGML_FILE_MAGIC 0x67676d6c, as read by the bundled whisper.cpp.
        return magic.length == 4 &&
            magic[0] == 0x6c &&
            magic[1] == 0x6d &&
            magic[2] == 0x67 &&
            magic[3] == 0x67;
      } finally {
        await handle.close();
      }
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isModelInstalled() async {
    try {
      final path = await WhisperController().getPath(preferredModel);
      return _isValidModelFile(File(path));
    } catch (_) {
      return false;
    }
  }

  Future<bool> isInstalled() async {
    try {
      return _isValidModelFile(File(await modelPath()));
    } catch (_) {
      return false;
    }
  }

  Future<void> install({
    void Function(double progress, String label)? onProgress,
  }) {
    return _installing ??= _install(onProgress: onProgress).whenComplete(() {
      _installing = null;
    });
  }

  Future<void> _install({
    void Function(double progress, String label)? onProgress,
  }) async {
    final path = await modelPath();
    final file = File(path);
    if (await isInstalled()) {
      onProgress?.call(1, 'Model sudah terpasang');
      return;
    }
    await file.parent.create(recursive: true);
    final partial = File('$path.part');

    onProgress?.call(0.02, 'Mengunduh model lokal…');
    final uri = preferredModel.modelUri;
    final client = _downloadClientFactory();
    try {
      if (await partial.exists()) await partial.delete();
      final request = http.Request('GET', uri);
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 60));
      if (response.statusCode != 200) {
        throw Exception(
          'Gagal unduh model (${response.statusCode}). Cek koneksi.',
        );
      }
      final total = response.contentLength ?? 0;
      if (total > 0 && total != _expectedModelBytes) {
        throw Exception('Ukuran model tidak sesuai. Coba unduh lagi.');
      }
      final sink = partial.openWrite();
      var received = 0;
      var writeFailed = false;
      try {
        await sink.addStream(
          response.stream.timeout(const Duration(seconds: 60)).map((chunk) {
            received += chunk.length;
            if (received > _expectedModelBytes) {
              throw Exception('Ukuran model melebihi ukuran yang diharapkan.');
            }
            onProgress?.call(
              (received / _expectedModelBytes).clamp(0.0, 0.98),
              'Mengunduh ${(received / (1024 * 1024)).toStringAsFixed(0)} / '
              '${(_expectedModelBytes / (1024 * 1024)).toStringAsFixed(0)} MB…',
            );
            return chunk;
          }),
        );
        await sink.flush();
      } catch (_) {
        writeFailed = true;
        rethrow;
      } finally {
        try {
          await sink.close();
        } catch (_) {
          // addStream can already close the file on failure. Keep its error.
          if (!writeFailed) rethrow;
        }
      }
      if (received != _expectedModelBytes ||
          (total > 0 && received != total) ||
          !await _isValidModelFile(partial)) {
        throw Exception('Download model tidak lengkap. Coba lagi.');
      }
      // Publish only a complete file; a failed download never removes a model.
      if (await _isValidModelFile(file)) {
        await partial.delete();
      } else {
        await partial.rename(path);
      }
      onProgress?.call(1, 'Model lokal siap');
    } catch (e) {
      try {
        if (await partial.exists()) await partial.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close();
    }
  }

  Future<void> uninstall() async {
    final path = await modelPath();
    final f = File(path);
    if (await f.exists()) {
      await f.delete();
    }
  }

  Future<TranscriptResult> transcribeAudio({
    required File audioFile,

    /// Bahasa tetap `id` — hindari `auto` (deteksi bahasa jauh lebih lambat).
    String language = 'id',
    void Function(double progress, String label)? onProgress,
  }) async {
    if (!await isInstalled()) {
      throw Exception(
        'Model AI lokal belum terpasang. Install di Pengaturan, '
        'atau isi API key Groq/Gemini.',
      );
    }
    onProgress?.call(0.05, 'Menyiapkan audio untuk model lokal…');
    final wav = await pipeline.convertAudioToWav16kMono(audioFile);
    final createdTemp = wav.path != audioFile.path;
    try {
      onProgress?.call(0.12, 'Transkripsi lokal (Whisper Base)…');
      final cores = math.max(2, Platform.numberOfProcessors);
      final threads = math.min(4, cores);
      // 1 processor untuk klip pendek — parallel di HP sering macet/lambat.
      const nProcessors = 1;

      final result = await _controller.transcribe(
        model: preferredModel,
        audioPath: wav.path,
        lang: language,
        withSegments: true,
        suppressNonSpeechTokens: true,
        noContext: true,
        initialPrompt: 'Transkrip percakapan bahasa Indonesia.',
        threads: threads,
        nProcessors: nProcessors,
        speedUp: false,
        onProgress: (percent) {
          final pct = percent.clamp(0, 100);
          final p = 0.12 + (pct / 100.0) * 0.86;
          onProgress?.call(p, 'Transkripsi lokal… $pct%');
        },
      );
      if (result == null) {
        throw Exception(
          'Model lokal gagal mentranskripsi. Coba file lebih pendek '
          'atau pasang API key sebagai cadangan.',
        );
      }
      final cues = List<SubtitleCue>.from(
        _cuesFromSegments(result.transcription.segments),
      );
      final fullText = result.transcription.text.trim().isNotEmpty
          ? result.transcription.text.trim()
          : cues.map((c) => c.text).join(' ');
      if (cues.isEmpty && fullText.isNotEmpty) {
        cues.add(
          SubtitleCue(
            start: Duration.zero,
            end: const Duration(seconds: 5),
            text: fullText,
          ),
        );
      }
      if (cues.isEmpty) {
        throw Exception('Transkripsi lokal kosong.');
      }
      onProgress?.call(1, 'Transkripsi lokal selesai');
      return TranscriptResult(text: fullText, cues: cues);
    } finally {
      try {
        if (createdTemp &&
            await wav.exists() &&
            p.basename(wav.path).startsWith('klippod_wav_')) {
          await wav.delete();
        }
      } catch (_) {}
    }
  }

  /// Bersihkan segment Tiny yang sering berulang / terlalu panjang.
  static List<SubtitleCue> _cuesFromSegments(
    List<WhisperTranscribeSegment>? segments,
  ) {
    if (segments == null || segments.isEmpty) return [];
    final raw = <SubtitleCue>[];
    String? lastText;
    for (final seg in segments) {
      var text = stripNonSpeechTags(seg.text.trim());
      if (text.isEmpty) continue;
      final start = seg.fromTs;
      final end = seg.toTs;
      if (end <= start) continue;
      if (isRepetitiveHallucination(text, lastText)) continue;
      lastText = text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      raw.add(SubtitleCue(start: start, end: end, text: text));
    }
    return _splitLongCues(cleanSubtitleCues(raw));
  }

  /// Pecah cue panjang supaya subtitle tidak nyangkut di satu block.
  static List<SubtitleCue> _splitLongCues(List<SubtitleCue> cues) {
    const maxChars = 42;
    const maxSpan = Duration(seconds: 6);
    final out = <SubtitleCue>[];
    for (final c in cues) {
      final span = c.end - c.start;
      final words = c.text
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();
      final needsSplit =
          words.length > 8 || c.text.length > maxChars || span > maxSpan;
      if (!needsSplit || words.length < 2) {
        out.add(c);
        continue;
      }
      final chunkCount = math.max(
        2,
        (c.text.length / maxChars).ceil().clamp(2, words.length),
      );
      final perChunk = (words.length / chunkCount).ceil().clamp(
        1,
        words.length,
      );
      var wi = 0;
      var part = 0;
      while (wi < words.length) {
        final endWi = math.min(wi + perChunk, words.length);
        final chunkWords = words.sublist(wi, endWi);
        final t0 = c.start.inMilliseconds;
        final t1 = c.end.inMilliseconds;
        final a = t0 + ((t1 - t0) * wi / words.length).round();
        final b = t0 + ((t1 - t0) * endWi / words.length).round();
        final st = Duration(milliseconds: a);
        var en = Duration(milliseconds: math.max(a + 200, b));
        if (en > c.end) en = c.end;
        if (en > st) {
          out.add(SubtitleCue(start: st, end: en, text: chunkWords.join(' ')));
        }
        wi = endWi;
        part++;
        if (part > 40) break;
      }
    }
    return out;
  }
}

final localWhisperServiceProvider = Provider<LocalWhisperService>((ref) {
  return LocalWhisperService(pipeline: ref.watch(videoPipelineProvider));
});
