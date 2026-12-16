// Device-only QA entry point. Never used by the production main.dart.
// Put input.mp4 (120s), speech.mp4, and pip.mp4 (2s) in app files/qa first.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/services/prefs_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('Klippod device QA — running'))),
    ),
  );
  runQa();
}

Future<void> runQa() async {
  final root = Directory(
    '${(await getApplicationSupportDirectory()).parent.path}/files/qa',
  );
  await root.create(recursive: true);
  final results = <Map<String, dynamic>>[];
  final pipeline = VideoPipeline();
  Future<void> check(
    String name,
    Future<Map<String, dynamic>> Function() body,
  ) async {
    const selected = String.fromEnvironment('QA_CASE');
    if (selected.isNotEmpty && !selected.split(',').contains(name)) return;
    final clock = Stopwatch()..start();
    try {
      final data = await body();
      results.add({
        'test': name,
        'passed': true,
        'ms': clock.elapsedMilliseconds,
        ...data,
      });
    } catch (e) {
      // No provider bodies, API keys, or transcripts in the report.
      results.add({
        'test': name,
        'passed': false,
        'ms': clock.elapsedMilliseconds,
        'errorType': e.runtimeType.toString(),
      });
    }
    await File(
      '${root.path}/report.json',
    ).writeAsString(const JsonEncoder.withIndent('  ').convert(results));
    debugPrint('DEVICE_QA $name ${results.last['passed']}');
  }

  final input = File('${root.path}/input.mp4');
  const segment = ClipSegment(
    index: 0,
    start: Duration(seconds: 5),
    end: Duration(seconds: 91),
  );
  Future<Map<String, dynamic>> render(
    String name,
    RatioOption ratio, {
    SubtitleStyle? style,
    GamerLayoutConfig? layout,
  }) async {
    final result = await pipeline.renderClip(
      source: input,
      segment: segment,
      ratio: ratio,
      quality: RenderQuality.lite,
      subtitles: style != null,
      subtitleStyle: style,
      subtitleCues: style == null
          ? null
          : const [
              SubtitleCue(
                start: Duration.zero,
                end: Duration(seconds: 86),
                text: 'Uji subtitle Klippod',
              ),
            ],
      gamerLayout: layout,
    );
    final saved = await result.$1.copy('${root.path}/$name.mp4');
    final info = await pipeline.probeLocalFile(saved);
    if ((info.duration.inMilliseconds - 86000).abs() > 1500) {
      throw StateError('duration mismatch');
    }
    if (ratio == RatioOption.square11 && info.width != info.height) {
      throw StateError('aspect mismatch');
    }
    return {
      'durationMs': info.duration.inMilliseconds,
      'width': info.width,
      'height': info.height,
      'file': saved.path,
    };
  }

  await check('copy86', () => render('copy86', RatioOption.original));
  await check(
    'square_stale_rounded',
    () => render(
      'square_stale_rounded',
      RatioOption.square11,
      style: const SubtitleStyle(
        textColor: Colors.white,
        backgroundColor: Colors.transparent,
        captionStyle: SubtitleCaptionStyle.roundedStory,
      ),
    ),
  );
  await check(
    'portrait_blur',
    () => render(
      'portrait_blur',
      RatioOption.portrait916,
      style: const SubtitleStyle(
        textColor: Colors.white,
        backgroundColor: Colors.transparent,
      ),
      layout: const GamerLayoutConfig(backgroundFill: BackgroundFill.blur),
    ),
  );
  await check('pip_short', () async {
    final output = await pipeline.applyPipOverlay(
      source: File('${root.path}/copy86.mp4'),
      overlay: OverlayConfig(pipPath: '${root.path}/pip.mp4', pipIsVideo: true),
    );
    if (output.path == '${root.path}/copy86.mp4') {
      throw StateError('PIP silently skipped');
    }
    final saved = await output.copy('${root.path}/pip_short.mp4');
    final info = await pipeline.probeLocalFile(saved);
    if ((info.duration.inMilliseconds - 86000).abs() > 1500) {
      throw StateError('PIP truncated video');
    }
    return {'durationMs': info.duration.inMilliseconds};
  });
  await check('rounded_caption', () async {
    final output = await pipeline.renderClip(
      source: input,
      segment: const ClipSegment(
        index: 0,
        start: Duration(seconds: 5),
        end: Duration(seconds: 13),
      ),
      ratio: RatioOption.rounded,
      quality: RenderQuality.lite,
      subtitles: true,
      subtitleStyle: const SubtitleStyle(
        textColor: Colors.white,
        backgroundColor: Colors.transparent,
        captionStyle: SubtitleCaptionStyle.roundedStory,
      ),
      subtitleCues: const [
        SubtitleCue(
          start: Duration.zero,
          end: Duration(seconds: 8),
          text: 'Uji template rounded dan subtitle',
        ),
      ],
    );
    final saved = await output.$1.copy('${root.path}/rounded_caption.mp4');
    final info = await pipeline.probeLocalFile(saved);
    if ((info.duration.inMilliseconds - 8000).abs() > 500 ||
        info.width * 16 != info.height * 9) {
      throw StateError('Rounded dimensions or duration mismatch');
    }
    return {
      'durationMs': info.duration.inMilliseconds,
      'width': info.width,
      'height': info.height,
    };
  });
  await check('extract_30_minutes', () async {
    var maxProgress = 0.0;
    final audio = await pipeline.extractAudioSegment(
      File('${root.path}/long30.mp4'),
      duration: const Duration(minutes: 30),
      mono16k: true,
      onProgress: (p) {
        if (p > maxProgress) maxProgress = p;
      },
    );
    final info = await pipeline.probeLocalFile(audio);
    if ((info.duration.inMilliseconds - 1800000).abs() > 1000) {
      throw StateError('Audio truncated');
    }
    return {
      'durationMs': info.duration.inMilliseconds,
      'maxProgress': maxProgress,
    };
  });
  await check('extract_cancel', () async {
    var cancelled = false;
    try {
      await pipeline.extractAudioSegment(
        input,
        duration: const Duration(seconds: 120),
        isCancelled: () => true,
      );
    } catch (_) {
      cancelled = true;
    }
    if (!cancelled) throw StateError('Cancellation ignored');
    return {};
  });
  await check('invalid_file_rejected', () async {
    final bad = await File(
      '${root.path}/invalid.mp4',
    ).writeAsString('not a video');
    var rejected = false;
    try {
      await pipeline.useLocalSource(bad);
    } catch (_) {
      rejected = true;
    }
    if (!rejected) throw StateError('Invalid source accepted');
    return {};
  });
  await check('groq_speech', () async {
    final key = (await PrefsService().load()).groqApiKey ?? '';
    if (key.isEmpty) throw StateError('missing saved key');
    final speech = File('${root.path}/speech.mp4');
    final info = await pipeline.probeLocalFile(speech);
    final audio = await pipeline.extractAudioSegment(
      speech,
      duration: info.duration,
      mono16k: true,
    );
    final transcript = await GroqService().transcribeAudio(
      audioFile: audio,
      apiKey: key,
      model: GroqService.defaultTranscriptionModel,
    );
    if (transcript.cues.isEmpty) throw StateError('no speech cues');
    final hooks = await GroqService().suggestHooks(
      transcript: transcript.toTimestampedTranscript(),
      videoDuration: info.duration,
      apiKey: key,
      model: GroqService.defaultClipPlanningModel,
      promptMode: GroqPromptMode.balanced,
      engine: AutoClipEngine.classic,
      clipDurationHint: '10-20 detik',
      minClips: 1,
      maxClips: 2,
    );
    return {'cues': transcript.cues.length, 'hooks': hooks.length};
  });
  debugPrint('DEVICE_QA COMPLETE');
}
