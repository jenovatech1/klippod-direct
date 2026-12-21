import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:klippod/main.dart';
import 'package:klippod/services/process_recovery.dart';

void main() {
  testWidgets('Klippod Direct home is minimal paste-first', (
    WidgetTester tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    ProcessRecovery.resetForTesting();
    addTearDown(() => ProcessRecovery.resetForTesting());
    const recoveryChannel = MethodChannel('com.jenovatech.klippod/recovery');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const imports = MethodChannel('com.jenovatech.klippod/import_events');
    messenger.setMockMethodCallHandler(imports, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(imports, null));
    messenger.setMockMethodCallHandler(recoveryChannel, (_) async => null);
    addTearDown(
      () => messenger.setMockMethodCallHandler(recoveryChannel, null),
    );
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const ProviderScope(child: KlippodApp()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Klippod'), findsOneWidget);
    expect(find.text('Link YouTube'), findsOneWidget);
    expect(find.text('Tempel tautan'), findsOneWidget);
    expect(find.text('Dari galeri'), findsOneWidget);
    expect(find.text('Cam'), findsOneWidget);
    await tester.tap(find.text('Preset'));
    await tester.pumpAndSettle();
    expect(find.text('Pilih video dari perangkat'), findsOneWidget);
    expect(find.text('Atau tempel tautan YouTube'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.textContaining('langsung mulai klip'), findsNothing);
    expect(find.text('TTS'), findsNothing);
    expect(find.text('Channel saya'), findsOneWidget);
    expect(find.text('Buka tautan'), findsNothing);
    final tutorial = find.text('Panduan Klippod');
    expect(tutorial, findsOneWidget);
    expect(
      tester.getTopLeft(tutorial).dy,
      greaterThan(tester.getBottomLeft(find.text('Split')).dy),
    );
    expect(
      tester.getBottomLeft(tutorial).dy,
      lessThan(tester.getTopLeft(find.text('Proyek saya')).dy),
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return {'text': ' https://youtu.be/test '};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.tap(find.text('Tempel tautan'));
    await tester.pumpAndSettle();
    expect(find.text('https://youtu.be/test'), findsOneWidget);
    expect(find.text('Buka tautan'), findsOneWidget);
    await tester.tap(find.byTooltip('Hapus tautan'));
    await tester.pumpAndSettle();
    expect(find.text('Tempel tautan'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField).first,
      'https://youtu.be/example',
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Buka tautan'),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byTooltip('Pengaturan'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Default proyek'), findsOneWidget);
    expect(find.text('Ambil API key'), findsNothing);
    await tester.tap(find.text('Groq'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Ambil API key'), findsOneWidget);
    await tester.tap(find.text('Integrasi'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Media stok'), findsOneWidget);
    await tester.tap(find.text('Aplikasi'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Cek update'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
