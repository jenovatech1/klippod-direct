import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/android_app_paths.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.jenovatech.klippod/paths');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final paths = AndroidAppPaths();

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'cache, fonts and draft directories use the Android storage channel',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => '/app/' + call.method,
      );
      expect(await paths.getTemporaryPath(), '/app/cache');
      expect(await paths.getApplicationCachePath(), '/app/cache');
      expect(await paths.getApplicationSupportPath(), '/app/files');
      expect(await paths.getApplicationDocumentsPath(), '/app/documents');
      expect(await paths.getExternalStoragePath(), '/app/external');
    },
  );

  test(
    'external directories preserve type and handle unavailable downloads',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'externalCaches') return ['/external/cache'];
        expect(call.method, 'externalDirs');
        return call.arguments == 'downloads'
            ? <String>[]
            : [call.arguments ?? 'root'];
      });
      expect(await paths.getExternalCachePaths(), ['/external/cache']);
      expect(await paths.getExternalStoragePaths(), ['root']);
      expect(await paths.getExternalStoragePaths(type: StorageDirectory.dcim), [
        'dcim',
      ]);
      expect(await paths.getDownloadsPath(), isNull);
    },
  );
}
