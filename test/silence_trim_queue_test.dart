import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/models/clip_scene.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/prefs_service.dart';
import 'package:klippod/services/process_recovery.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';

class _UnusedAi implements AiOrchestrator {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('AI must not be called');
}

class _RecordingPipeline implements VideoPipeline {
  final File source;
  final List<List<ClipScene>> compositions = [];
  Invocation? render;
  _RecordingPipeline(this.source);
  static const originalInfo = VideoSourceInfo(
    duration: Duration(minutes: 2),
    width: 1920,
    height: 1080,
    sizeBytes: 100,
    hasAudio: true,
  );
  static const composedInfo = VideoSourceInfo(
    duration: Duration(seconds: 10),
    width: 1920,
    height: 1080,
    sizeBytes: 99,
    hasAudio: true,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #useLocalSource:
        return Future.value(originalInfo);
      case #probeLocalFile:
        return Future.value(composedInfo);
      case #composeSceneSequence:
        compositions.add(invocation.namedArguments[#scenes] as List<ClipScene>);
        return Future.value(source);
      case #renderClip:
        render = invocation;
        return Future.value((source, ''));
      default:
        return super.noSuchMethod(invocation);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final alreadyComposed in [false, true]) {
    test(
      'queue silence trim uses ${alreadyComposed ? 'composed' : 'original'} coordinates and retains render metadata',
      () async {
        ProcessRecovery.resetForTesting();
        FlutterSecureStorage.setMockInitialValues({});
        final recoveryCalls = <MethodCall>[];
        String? activeRecovery;
        const recoveryChannel = MethodChannel(
          'com.jenovatech.klippod/recovery',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(recoveryChannel, (call) async {
          recoveryCalls.add(call);
          if (call.method == 'beginOperation') {
            activeRecovery = call.arguments['id'] as String;
          } else if (call.method == 'finishOperation' &&
              activeRecovery == call.arguments['id']) {
            activeRecovery = null;
          }
          return call.method == 'consumeRecoveryNotice' ? null : true;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(recoveryChannel, null),
        );
        final temp = await Directory.systemTemp.createTemp(
          'klippod-silence-test-',
        );
        final source = await File(
          '${temp.path}/video.mp4',
        ).writeAsString('source');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (call) async {
                if (call.method == 'getApplicationSupportDirectory') {
                  throw PlatformException(
                    code: 'preview_not_needed_for_queue_test',
                  );
                }
                return temp.path;
              },
            );
        final prefs = PrefsService();
        final notifier = ClipFormNotifier(prefs);
        for (var i = 0; i < 100 && !notifier.state.prefsLoaded; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        notifier.state = ClipFormState(
          localPath: source.path,
          sourceInfo: _RecordingPipeline.originalInfo,
          prefsLoaded: true,
          clipCount: 1,
          includeSubtitles: true,
          trimSilence: true,
          clipScopedEditing: alreadyComposed,
          scenes: alreadyComposed
              ? const [
                  ClipScene(
                    id: 'a',
                    sourceStart: Duration(seconds: 60),
                    sourceEnd: Duration(seconds: 65),
                  ),
                  ClipScene(
                    id: 'b',
                    sourceStart: Duration(seconds: 80),
                    sourceEnd: Duration(seconds: 85),
                  ),
                ]
              : const [],
          segments: const [
            ClipSegment(
              index: 0,
              start: Duration(seconds: 60),
              end: Duration(seconds: 90),
              caption: 'Caption retained',
              hookScore: 88,
            ),
          ],
          subtitleStyle: const ClipFormState().subtitleStyle.copyWith(
            subtitleOffsetMs: 0,
          ),
          transcriptCache: const {
            0: TranscriptResult(
              text: 'first second',
              cues: [
                SubtitleCue(
                  start: Duration(seconds: 1),
                  end: Duration(seconds: 3),
                  text: 'first',
                ),
                SubtitleCue(
                  start: Duration(seconds: 5),
                  end: Duration(seconds: 8),
                  text: 'second',
                ),
              ],
            ),
          },
          queue: [RenderJob(id: 'trim', label: 'trim', segmentIndex: 0)],
        );
        final pipeline = _RecordingPipeline(source);
        await notifier.processQueue(
          pipeline: pipeline,
          aiOrchestrator: _UnusedAi(),
        );
        // The result preview is asynchronous; let its own journal scope close.
        for (var i = 0; i < 30 && activeRecovery != null; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(activeRecovery, isNull);
        final beginCalls = recoveryCalls.where(
          (call) => call.method == 'beginOperation',
        );
        expect(
          beginCalls.any((call) => call.arguments['subtitles'] == true),
          isTrue,
        );
        final phases = recoveryCalls
            .where((call) => call.method == 'updatePhase')
            .map((call) => call.arguments['phase']);
        expect(
          phases,
          containsAll([
            'Menyiapkan subtitle klip',
            'Menghapus jeda video',
            'Merender klip video',
            'Menyimpan hasil render',
          ]),
        );
        final silenceScenes = pipeline.compositions.last;
        expect(
          silenceScenes.first.sourceStart.inMilliseconds,
          alreadyComposed ? 920 : 60920,
        );
        final args = pipeline.render!.namedArguments;
        final segment = args[#segment] as ClipSegment;
        expect(segment.start, Duration.zero);
        expect(segment.end!.inMilliseconds, 5260);
        expect(segment.caption, 'Caption retained');
        expect(segment.hookScore, 88);
        expect(args[#sourceInfo], same(_RecordingPipeline.composedInfo));
        expect(
          (args[#subtitleCues] as List<SubtitleCue>).last.end.inMilliseconds,
          5210,
        );
        final draft = await notifier.loadClipDraft('draft-trim');
        expect(draft, isNotNull);
        expect(draft!.localPath, source.path);
        expect(draft.scenes.first.sourceStart.inMilliseconds, 60920);
        expect(
          draft.scenes.last.sourceEnd.inMilliseconds,
          alreadyComposed ? 83050 : 68050,
        );
        expect(draft.clipDuration.inMilliseconds, 5260);
        expect(draft.subtitleCues.last.end.inMilliseconds, 5210);
        await prefs.waitForProjectWrites();
        notifier.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            );
        await temp.delete(recursive: true);
      },
    );
  }
}
