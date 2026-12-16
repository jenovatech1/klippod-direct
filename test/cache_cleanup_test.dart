import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/video_pipeline.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'cache cleanup retains project sources, overlays and rendered videos',
    () async {
      final root = await Directory.systemTemp.createTemp('klippod-cache-test-');
      final temp = await Directory('${root.path}/temp').create();
      final support = await Directory('${root.path}/support').create();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            call.method == 'getTemporaryDirectory' ? temp.path : support.path,
      );
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await root.delete(recursive: true);
      });
      Future<File> write(String path) async {
        final file = File(path);
        await file.parent.create(recursive: true);
        return file.writeAsString('keep');
      }

      final source = await write('${support.path}/sources/project.mp4');
      final overlay = await write('${support.path}/overlays/logo.png');
      final output = await write('${temp.path}/klippod_clip_saved.mp4');
      final audio = await write('${temp.path}/klippod_audio_cache.wav');
      final preview = await write('${support.path}/preview_proxy/cache.mp4');

      expect(await VideoPipeline().cleanOutputCache(), 2);
      expect(await source.readAsString(), 'keep');
      expect(await overlay.readAsString(), 'keep');
      expect(await output.readAsString(), 'keep');
      expect(await audio.exists(), isFalse);
      expect(await preview.exists(), isFalse);
    },
  );
}
