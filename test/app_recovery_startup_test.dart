import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/main.dart';
import 'package:klippod/services/process_recovery.dart';

void main() {
  testWidgets('startup explains interrupted work once and then opens Home', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    const channel = MethodChannel('klippod_test/startup_recovery');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'consumeRecoveryNotice') return true;
      reads++;
      return {
        'interrupted': true,
        'id': 'prior-render',
        'operation': 'Membuat klip',
        'phase': 'Menganalisis wajah untuk Auto Focus',
        'reason': 'lowMemory',
        'autofocus': true,
      };
    });
    ProcessRecovery.resetForTesting(ProcessRecovery(channel: channel));
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      ProcessRecovery.resetForTesting();
    });
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const ProviderScope(child: KlippodApp()));
    await tester.pumpAndSettle();
    expect(find.text('Proses sebelumnya terhenti'), findsOneWidget);
    expect(find.textContaining('memori perangkat menipis'), findsOneWidget);
    expect(
      find.text('Tahap terakhir: Menganalisis wajah untuk Auto Focus'),
      findsOneWidget,
    );
    await tester.tap(find.text('Mengerti'));
    await tester.pumpAndSettle();
    expect(find.text('Tempel tautan'), findsOneWidget);
    expect(find.text('Proses sebelumnya terhenti'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const ProviderScope(child: KlippodApp()));
    await tester.pumpAndSettle();
    expect(find.text('Proses sebelumnya terhenti'), findsNothing);
    expect(reads, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
