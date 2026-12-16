import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/app_update_service.dart';
import 'package:klippod/ui/dialogs/app_update_sheet.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.dir);
  final Directory dir;
  @override
  Future<String> getTemporaryPath() async => dir.path;
}

class _Loopback extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('klippod_direct/updater');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var allowed = false;
  var revoke = false;
  final calls = <String>[];
  setUp(() {
    allowed = false;
    revoke = false;
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'canInstallUpdates':
        case 'requestInstallPermission':
          return allowed;
        case 'installApk':
          if (revoke) {
            allowed = false;
            return 'need_permission';
          }
          return 'ok';
      }
      throw UnsupportedError(call.method);
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('Permission prompt precedes download and rechecks on return', (
    tester,
  ) async {
    final service = AppUpdateService();
    const info = AppUpdateInfo(
      version: '2',
      versionCode: 2,
      apkUrl: 'https://example.invalid/update.apk',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  showAppUpdateSheet(context, info: info, service: service),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update sekarang'));
    await tester.pumpAndSettle();
    expect(calls, ['canInstallUpdates']);
    expect(find.text('Mengunduh update…'), findsNothing);
    await tester.tap(find.text('Buka pengaturan'));
    await tester.pumpAndSettle();
    expect(calls.last, 'requestInstallPermission');
    expect(find.text('Izinkan pemasangan'), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(calls, isNot(contains('installApk')));
  });

  test(
    'Only one transfer after permission changes or retry, truncated file is rejected',
    () async {
      final tmp = await Directory.systemTemp.createTemp('direct_update_test');
      final old = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TestPaths(tmp);
      addTearDown(() async {
        PathProviderPlatform.instance = old;
        await tmp.delete(recursive: true);
      });
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;
      server.listen((r) async {
        requests++;
        r.response.contentLength = 4;
        r.response.add([1, 2, 3, 4]);
        await r.response.close();
      });
      final info = AppUpdateInfo(
        version: '2',
        versionCode: 2,
        apkUrl: 'http://127.0.0.1:${server.port}/update.apk',
      );
      final service = AppUpdateService()..available.value = info;
      Future<void> start() => service.downloadAndInstall(onProgress: (_) {});
      await HttpOverrides.runWithHttpOverrides(() async {
        await expectLater(
          start(),
          throwsA(isA<AppUpdatePermissionException>()),
        );
        expect(requests, 0);
        allowed = true;
        revoke = true;
        await expectLater(
          start(),
          throwsA(isA<AppUpdatePermissionException>()),
        );
        expect(requests, 1);
        allowed = true;
        revoke = false;
        await start();
        final reopened = AppUpdateService()..available.value = info;
        await reopened.downloadAndInstall(onProgress: (_) {});
        expect(requests, 1);
        expect(calls.where((c) => c == 'installApk').length, 3);
        await File('${tmp.path}/klippod-direct-update.apk').writeAsBytes([1]);
        await start();
        expect(requests, 2);
      }, _Loopback());
    },
  );
}
