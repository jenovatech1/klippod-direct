import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/preview_proxy_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ffmpeg = MethodChannel('flutter.arthenica.com/ffmpeg_kit');
  const events = MethodChannel('flutter.arthenica.com/ffmpeg_kit_event');
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late List<String> args;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('preview-audio-test-');
    args = [];
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(ffmpeg, (call) async {
      switch (call.method) {
        case 'ffmpegSession':
          args = List<String>.from(call.arguments['arguments'] as List);
          return {'sessionId': 1};
        case 'ffmpegSessionExecute':
          await File(args.last).writeAsString('proxy');
          return null;
        case 'abstractSessionGetReturnCode': return 0;
        case 'abstractSessionGetLogs': return [];
        case 'getLogLevel': return 16;
        case 'isLTSBuild': return false;
        case 'getPlatform':
        case 'getArch':
        case 'getPackageName': return 'test';
        default: return null;
      }
    });
  });
  tearDown(() async {
    for (final channel in [ffmpeg, events, paths]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    await root.delete(recursive: true);
  });

  test('audible fallback cannot reuse an existing silent preview', () async {
    final source = await File('${root.path}/clip.mp4').writeAsString('source');
    const service = PreviewProxyService();
    final silent = await service.prepare(source);
    expect(args, contains('-an'));
    final audible = await service.prepare(source, includeAudio: true);
    expect(audible.file.path, isNot(silent.file.path));
    expect(args, isNot(contains('-an')));
    expect(args, contains('0:a?'));
    expect(args[args.indexOf('-c:a') + 1], 'aac');
    final cached = await service.prepare(source, includeAudio: true);
    expect(cached.file.path, audible.file.path);
    expect(cached.codec, 'video-cache');
  });
}
