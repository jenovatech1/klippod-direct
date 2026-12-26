import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/models/clip_scene.dart';
import 'package:klippod/services/video_pipeline.dart';

class _Pipeline extends VideoPipeline {
  @override
  Future<VideoSourceInfo> probeLocalFile(File source) async =>
      const VideoSourceInfo(
        duration: Duration(minutes: 1),
        width: 320,
        height: 180,
        sizeBytes: 100,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter.arthenica.com/ffmpeg_kit');
  const events = MethodChannel('flutter.arthenica.com/ffmpeg_kit_event');
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory temp;
  late List<String> args;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('klippod-scene-test-');
    args = [];
    messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'ffmpegSession':
          args = List<String>.from(call.arguments['arguments'] as List);
          return {'sessionId': 1};
        case 'ffmpegSessionExecute':
          await File(args.last).writeAsString('rendered');
          return null;
        case 'abstractSessionGetReturnCode':
          return 0;
        case 'getLogLevel':
          return 16;
        case 'isLTSBuild':
          return false;
        case 'getPlatform':
        case 'getArch':
        case 'getPackageName':
          return 'test';
        default:
          return null;
      }
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(events, null);
    messenger.setMockMethodCallHandler(paths, null);
    await temp.delete(recursive: true);
  });
  List<ClipScene> scenes(int count) => List.generate(
    count,
    (i) => ClipScene(
      id: '$i',
      sourceStart: Duration(seconds: i * 2),
      sourceEnd: Duration(seconds: i * 2 + 1),
    ),
  );

  test(
    'all 24 kept intervals reach the composer, including the final four',
    () async {
      await _Pipeline().composeSceneSequence(
        source: File('${temp.path}/source.mp4'),
        scenes: scenes(24),
      );
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(graph, contains('concat=n=24:'));
      expect(graph, contains('trim=start=46.000:end=47.000'));
      expect(graph, contains('[v23][a23]'));
    },
  );
  test(
    'a single kept interval is trimmed instead of returning the whole source',
    () async {
      final source = File('${temp.path}/source.mp4');
      final output = await _Pipeline().composeSceneSequence(
        source: source,
        scenes: const [
          ClipScene(
            id: 'one',
            sourceStart: Duration(seconds: 10),
            sourceEnd: Duration(seconds: 12),
          ),
        ],
      );
      expect(output.path, isNot(source.path));
      // The input seeks to the source start before applying relative filters.
      expect(args.indexOf('-ss'), inInclusiveRange(0, args.indexOf('-i') - 1));
      expect(args[args.indexOf('-ss') + 1], '10.000');
      final filters = args[args.indexOf('-filter_complex') + 1];
      expect(filters, contains('[0:v]trim=start=0.000:end=2.000'));
      expect(filters, contains('[0:a]atrim=start=0.000:end=2.000'));
    },
  );
  test(
    'unsupported scene counts fail explicitly instead of dropping scenes',
    () async {
      await expectLater(
        _Pipeline().composeSceneSequence(
          source: File('${temp.path}/source.mp4'),
          scenes: scenes(25),
        ),
        throwsA(predicate((e) => '$e'.contains('24'))),
      );
      expect(args, isEmpty);
    },
  );
}
