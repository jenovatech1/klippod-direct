import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_16kb/ffprobe_kit.dart';
import 'package:flutter_edge_tts/flutter_edge_tts.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/wav_pcm.dart';
import 'gemini_speech_api.dart';

/// Port dari desktop `speech.ts`, `motion-studio/lib/edgeTts.ts`,
/// `audio.ts#concatAudioBuffersWithGaps` dan `uploaded-audio.ts`.

enum HtmlMotionSpeechProvider { edge, gemini, upload }

class EdgeVoiceOption {
  final String id;
  final String label;
  const EdgeVoiceOption(this.id, this.label);
}

const kHtmlMotionEdgeVoices = <EdgeVoiceOption>[
  EdgeVoiceOption('id-ID-GadisNeural', 'Gadis (wanita)'),
  EdgeVoiceOption('id-ID-ArdiNeural', 'Ardi (pria)'),
];

const kHtmlMotionGeminiVoices = <String>['Kore', 'Puck', 'Charon', 'Aoede'];

/// Audio upload limits (same as desktop).
const kHtmlMotionAudioMinSec = 5.0;
const kHtmlMotionAudioMaxSec = 90.0;
const kHtmlMotionAudioMaxBytes = 25 * 1024 * 1024;

class SpeechRequestError implements Exception {
  final String message;
  final int status;
  const SpeechRequestError(this.message, this.status);
  @override
  String toString() => message;
}

typedef SpeechResult<T> = ({T value, String provider});

Future<SpeechResult<T>> speechWithQuotaFallback<T>({
  required Future<T> Function() gemini,
  required Future<T> Function() edge,
  required void Function() onFallback,
}) async {
  try {
    return (value: await gemini(), provider: 'Gemini');
  } catch (error) {
    if (error is! SpeechRequestError ||
        !(error.status == 429 ||
            RegExp(
              r'RESOURCE_EXHAUSTED|quota exceeded|quota.*exhausted',
              caseSensitive: false,
            ).hasMatch(error.message))) {
      rethrow;
    }
    onFallback();
    final value = await edge();
    return (value: value, provider: 'Edge');
  }
}

Future<Directory> _workDir(String name) async {
  final dir = Directory(
    p.join(
      (await getTemporaryDirectory()).path,
      '${name}_${DateTime.now().microsecondsSinceEpoch}',
    ),
  );
  await dir.create(recursive: true);
  return dir;
}

/// Decode any audio file into mono/stereo PCM16 WAV via FFmpeg.
Future<File> convertToWav(
  File input,
  File output, {
  int? sampleRate,
  int? channels,
}) async {
  final session = await FFmpegKit.executeWithArguments([
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-i',
    input.path,
    '-vn',
    if (sampleRate != null) ...['-ar', '$sampleRate'],
    if (channels != null) ...['-ac', '$channels'],
    '-c:a',
    'pcm_s16le',
    output.path,
  ]);
  final rc = await session.getReturnCode();
  if (rc == null || !rc.isValueSuccess() || !await output.exists()) {
    throw Exception('Audio tidak bisa dibaca/diubah ke WAV.');
  }
  return output;
}

Future<double> probeAudioDurationSec(File file) async {
  final session = await FFprobeKit.getMediaInformation(file.path);
  final info = session.getMediaInformation();
  return double.tryParse(info?.getDuration() ?? '') ?? 0;
}

// ── Edge ────────────────────────────────────────────────────────────────────

/// Per-kalimat — sync pas, gratis, cepat (tanpa antri kuota Gemini).
Future<List<WavPcm>> edgeSpeechLines(
  List<String> lines,
  String voice, {
  void Function(int done, int total, String? note)? onProgress,
}) async {
  final dir = await _workDir('html_motion_edge');
  final out = <WavPcm>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    onProgress?.call(i, lines.length, 'Edge TTS · kalimat ${i + 1}/${lines.length}…');
    if (line.isEmpty) {
      out.add(
        WavPcm(
          sampleRate: 24000,
          channels: 1,
          samples: Int16List((0.2 * 24000).ceil()),
        ),
      );
      onProgress?.call(i + 1, lines.length, null);
      continue;
    }
    // Jeda antar kalimat biar Microsoft tidak throttle / hang.
    if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 350));

    WavPcm? buf;
    Object? lastErr;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        if (attempt > 0) {
          onProgress?.call(i, lines.length, 'Edge TTS retry · kalimat ${i + 1}…');
          await Future<void>.delayed(const Duration(milliseconds: 800));
        }
        final mp3 = File(p.join(dir.path, 'line_$i.mp3'));
        final edge = FlutterEdgeTts(
          voice: voice,
          voiceLocale: 'id-ID',
          outputFormat: EdgeTtsOutputFormat.audio24Khz96KbitrateMonoMp3,
        );
        try {
          await edge.synthesizeToFile(line, audioFilePath: mp3.path);
        } finally {
          await edge.close();
        }
        if (!await mp3.exists() || await mp3.length() == 0) {
          buf = WavPcm(sampleRate: 24000, channels: 1, samples: Int16List(1));
        } else {
          final wav = await convertToWav(
            mp3,
            File(p.join(dir.path, 'line_$i.wav')),
            sampleRate: 24000,
            channels: 1,
          );
          buf = parseWavPcm16(await wav.readAsBytes());
        }
        break;
      } catch (e) {
        lastErr = e;
      }
    }
    if (buf == null) {
      throw lastErr is Exception ? lastErr : Exception('Edge TTS gagal');
    }
    out.add(buf);
    onProgress?.call(i + 1, lines.length, 'Edge TTS OK');
  }
  return out;
}

// ── Gemini ──────────────────────────────────────────────────────────────────

Future<List<WavPcm>> geminiSpeechLines(
  List<String> lines,
  String voice, {
  required String apiKey,
  http.Client? client,
  void Function(int done, int total)? onProgress,
}) async {
  final http_ = client ?? http.Client();
  final buffers = <WavPcm>[];
  try {
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      onProgress?.call(i, lines.length);
      final Uint8List bytes;
      try {
        bytes = await speechPcm(
          http_, key: apiKey, text: line, voice: voice,
          style: 'Narator bahasa Indonesia, natural dan tempo sedang',
        ).timeout(const Duration(seconds: 65));
      } on TimeoutException {
        throw const SpeechRequestError('Gemini TTS timeout.', 504);
      } on GeminiSpeechFailure catch (error) {
        throw SpeechRequestError(error.message, error.status);
      }
      const rate = 24000;
      buffers.add(
        WavPcm(
          sampleRate: rate,
          channels: 1,
          samples: Int16List.view(Uint8List.fromList(bytes).buffer),
        ),
      );
    }
  } finally {
    if (client == null) http_.close();
  }
  return buffers;
}

// ── Concat ──────────────────────────────────────────────────────────────────

typedef NarrationMix = ({WavPcm wav, List<double> durationsSec});

/// Port `concatAudioBuffersWithGaps` (mono).
NarrationMix concatAudioWithGaps(List<WavPcm> buffers, [double gapSec = 0.15]) {
  var rate = 24000;
  for (final b in buffers) {
    if (b.frames > 0) {
      rate = b.sampleRate;
      break;
    }
  }
  final gapSamples = math.max(0, (gapSec * rate).floor());
  final mono = <Int16List>[];
  for (final b in buffers) {
    mono.add(_toMono(b, rate));
  }
  final durationsSec = <double>[];
  var total = 0;
  for (var i = 0; i < mono.length; i++) {
    final gapThis = i < mono.length - 1 ? gapSec : 0.0;
    durationsSec.add(math.max(0.2, mono[i].length / rate + gapThis));
    total += mono[i].length;
    if (i < mono.length - 1) total += gapSamples;
  }
  final out = Int16List(math.max(1, total));
  var offset = 0;
  for (var i = 0; i < mono.length; i++) {
    out.setRange(offset, offset + mono[i].length, mono[i]);
    offset += mono[i].length;
    if (i < mono.length - 1) offset += gapSamples;
  }
  return (
    wav: WavPcm(sampleRate: rate, channels: 1, samples: out),
    durationsSec: durationsSec,
  );
}

Int16List _toMono(WavPcm b, int rate) {
  final ch = math.max(1, b.channels);
  final frames = b.frames;
  final mono = Int16List(frames);
  for (var i = 0; i < frames; i++) {
    var sum = 0;
    for (var c = 0; c < ch; c++) {
      sum += b.samples[i * ch + c];
    }
    mono[i] = (sum / ch).round();
  }
  if (b.sampleRate == rate) return mono;
  final n = math.max(1, (frames * rate / b.sampleRate).round());
  final out = Int16List(n);
  for (var i = 0; i < n; i++) {
    final pos = i * b.sampleRate / rate;
    final a = pos.floor();
    final f = pos - a;
    final s0 = a < frames ? mono[a] : 0;
    final s1 = a + 1 < frames ? mono[a + 1] : s0;
    out[i] = (s0 * (1 - f) + s1 * f).round();
  }
  return out;
}

// ── Uploaded audio (uploaded-audio.ts) ──────────────────────────────────────

class AudioNarration {
  final double durationSec;
  final List<String> spoken;
  final List<double> beatTimes;
  const AudioNarration({
    required this.durationSec,
    required this.spoken,
    required this.beatTimes,
  });

  Map<String, dynamic> toJson() => {
    'durationSec': durationSec,
    'spoken': spoken,
    'beatTimes': beatTimes,
  };
}

/// Group consecutive transcript segments without moving their timestamps or rewriting speech.
AudioNarration narrationFromTranscript(
  List<({double start, double end, String text})> segments,
  double durationSec,
) {
  if (!durationSec.isFinite || durationSec < 5 || durationSec > 90) {
    throw Exception('Audio HTML Motion harus berdurasi 5–90 detik.');
  }
  final clean =
      segments
          .where(
            (s) =>
                s.start.isFinite &&
                s.end.isFinite &&
                s.end > s.start &&
                s.start >= 0 &&
                s.start < durationSec &&
                s.text.trim().isNotEmpty,
          )
          .toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  if (clean.isEmpty) {
    throw Exception('Ucapan tidak terbaca pada audio. Gunakan rekaman narasi yang jelas.');
  }
  final spoken = <String>[];
  final beatTimes = <double>[];
  for (final segment in clean) {
    final last = spoken.length - 1;
    if (last < 0 || (segment.start - beatTimes[last] >= 5 && spoken.length < 20)) {
      beatTimes.add(last < 0 ? 0 : segment.start);
      spoken.add(segment.text.trim());
    } else {
      spoken[last] += ' ${segment.text.trim()}';
    }
  }
  beatTimes.add(durationSec);
  return AudioNarration(
    durationSec: durationSec,
    spoken: spoken,
    beatTimes: beatTimes,
  );
}

AudioNarration validateAudioNarration(AudioNarration value) {
  final bt = value.beatTimes;
  final ok =
      value.durationSec.isFinite &&
      value.durationSec >= 5 &&
      value.durationSec <= 90 &&
      value.spoken.isNotEmpty &&
      value.spoken.length <= 20 &&
      !value.spoken.any((s) => s.trim().isEmpty || s.length > 6000) &&
      bt.length == value.spoken.length + 1 &&
      bt.first == 0 &&
      bt.last == value.durationSec &&
      !bt.asMap().entries.any(
        (e) => !e.value.isFinite || (e.key > 0 && e.value <= bt[e.key - 1]),
      );
  if (!ok) throw Exception('Timing audio upload tidak valid.');
  return value;
}

/// Validate (5–90s, ≤25 MB) and decode an uploaded narration into a WAV.
Future<({File wav, double durationSec})> prepareUploadedNarration(
  File source,
) async {
  final size = await source.length();
  if (size > kHtmlMotionAudioMaxBytes) throw Exception('Audio maksimal 25 MB.');
  final dur = await probeAudioDurationSec(source);
  if (dur < kHtmlMotionAudioMinSec || dur > kHtmlMotionAudioMaxSec) {
    throw Exception('Audio HTML Motion harus berdurasi 5–90 detik.');
  }
  final dir = await _workDir('html_motion_upload');
  final wav = await convertToWav(source, File(p.join(dir.path, 'narration.wav')));
  final parsed = parseWavPcm16(await wav.readAsBytes());
  return (wav: wav, durationSec: parsed.durationSec);
}

/// 16 kHz mono WAV for the transcription providers.
Future<File> transcriptionWavFor(File narrationWav) async {
  final out = File(
    '${narrationWav.path.replaceAll(RegExp(r'\.wav$'), '')}_16k.wav',
  );
  return convertToWav(narrationWav, out, sampleRate: 16000, channels: 1);
}

/// Write [wav] to a fresh narration file.
Future<File> writeNarrationWav(WavPcm wav) async {
  final dir = await _workDir('html_motion_tts');
  final file = File(p.join(dir.path, 'narration.wav'));
  await writeWavPcm16(file, wav);
  return file;
}
