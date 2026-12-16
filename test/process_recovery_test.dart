import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/process_recovery.dart';
import 'package:klippod/ui/dialogs/process_recovery_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('klippod_test/process_recovery');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late ProcessRecovery recovery;
  late List<MethodCall> calls;
  Map<String, Object?>? marker;
  Map<String, Object?>? previousNotice;

  setUp(() {
    recovery = ProcessRecovery(channel: channel);
    calls = [];
    marker = null;
    previousNotice = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'consumeRecoveryNotice':
          final notice = previousNotice;
          previousNotice = null;
          return notice;
        case 'beginOperation':
          marker = Map<String, Object?>.from(call.arguments as Map);
          return true;
        case 'updatePhase':
          final args = Map<String, Object?>.from(call.arguments as Map);
          if (args['id'] == marker?['id']) marker?['phase'] = args['phase'];
          return true;
        case 'finishOperation':
          final args = Map<String, Object?>.from(call.arguments as Map);
          if (args['id'] == marker?['id']) marker = null;
          return true;
        default:
          throw MissingPluginException();
      }
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'records the phase before work and clears a normally completed operation',
    () async {
      final operation = await recovery.begin(
        operation: 'Render klip',
        phase: 'Menyiapkan video',
        autofocus: true,
        subtitles: true,
      );
      expect(calls.map((c) => c.method), [
        'consumeRecoveryNotice',
        'beginOperation',
      ]);
      expect(marker?['id'], operation.id);
      expect(marker?['autofocus'], isTrue);
      expect(marker?['subtitles'], isTrue);
      await operation.phase('Membakar subtitle');
      expect(marker?['phase'], 'Membakar subtitle');
      await operation.finish();
      expect(marker, isNull);
      final count = calls.length;
      await operation.phase('Late callback');
      await operation.finish();
      await recovery.setPhase('No active process');
      expect(calls, hasLength(count));
    },
  );

  test(
    'nested work restores its active parent and never clears it prematurely',
    () async {
      final parent = await recovery.begin(
        operation: 'Render klip',
        phase: 'Encode',
      );
      final parentStart = marker?['startedAtMillis'];
      final child = await recovery.begin(
        operation: 'Auto fokus',
        phase: 'Deteksi wajah',
      );
      final count = calls.length;
      await parent.phase('Siap melanjutkan encode');
      expect(calls, hasLength(count));
      expect(marker?['id'], child.id);
      await child.finish();
      expect(marker?['id'], parent.id);
      expect(marker?['phase'], 'Siap melanjutkan encode');
      expect(marker?['startedAtMillis'], parentStart);
      await child.phase('Late detection callback');
      expect(marker?['id'], parent.id);
      await parent.finish();
      expect(marker, isNull);
    },
  );

  test(
    'finishing older concurrent work does not clear newer running work',
    () async {
      final pending = [
        recovery.begin(operation: 'A', phase: 'Prepare A'),
        recovery.begin(operation: 'B', phase: 'Prepare B'),
      ];
      final scopes = await Future.wait(pending);
      expect(marker?['id'], scopes[1].id);
      final count = calls.length;
      await scopes[0].finish();
      expect(calls, hasLength(count));
      expect(marker?['id'], scopes[1].id);
      await scopes[1].finish();
      expect(marker, isNull);
    },
  );

  test(
    'background preview never steals render phase and is promoted after render finishes',
    () async {
      final render = await recovery.begin(
        operation: 'Render klip',
        phase: 'Encode',
      );
      final preview = await recovery.begin(
        operation: 'Preview',
        phase: 'Prepare preview',
        background: true,
      );
      expect(marker?['id'], render.id);
      await preview.phase('Encode preview');
      await recovery.setPhase('Membakar subtitle');
      expect(marker?['id'], render.id);
      expect(marker?['phase'], 'Membakar subtitle');
      await render.finish();
      expect(marker?['id'], preview.id);
      expect(marker?['phase'], 'Encode preview');
      await preview.finish();
      expect(marker, isNull);
    },
  );

  test(
    'background preview finishing during render does not clear its record',
    () async {
      final render = await recovery.begin(
        operation: 'Render klip',
        phase: 'Encode',
      );
      final preview = await recovery.begin(
        operation: 'Preview',
        phase: 'Prepare preview',
        background: true,
      );
      final count = calls.length;
      await preview.finish();
      expect(calls, hasLength(count));
      expect(marker?['id'], render.id);
      await render.finish();
      expect(marker, isNull);
    },
  );

  test(
    'begin and finish writes stay ordered even when native persistence is slow',
    () async {
      final barrier = Completer<void>();
      final seen = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        seen.add(call.method);
        if (call.method == 'consumeRecoveryNotice') return null;
        if (seen.where((method) => method == 'beginOperation').length == 1 &&
            call.method == 'beginOperation') {
          await barrier.future;
        }
        return true;
      });
      final first = recovery.begin(operation: 'A', phase: 'Prepare A');
      final second = recovery.begin(operation: 'B', phase: 'Prepare B');
      await Future<void>.delayed(Duration.zero);
      expect(seen, ['consumeRecoveryNotice', 'beginOperation']);
      barrier.complete();
      final scopes = await Future.wait([first, second]);
      await scopes[1].phase('Encode B');
      await scopes[1].finish();
      await scopes[0].finish();
      expect(seen, [
        'consumeRecoveryNotice',
        'beginOperation',
        'beginOperation',
        'updatePhase',
        'beginOperation',
        'finishOperation',
      ]);
    },
  );

  test(
    'startup notice is preserved before new work and delivered only once',
    () async {
      previousNotice = {
        'interrupted': true,
        'id': 'old',
        'operation': 'Render klip',
        'phase': 'Membakar subtitle',
        'reason': 'nativeCrash',
      };
      final operation = await recovery.begin(
        operation: 'New',
        phase: 'Prepare',
      );
      expect(marker?['id'], operation.id);
      final notices = await Future.wait([
        recovery.consumeNotice(),
        recovery.consumeNotice(),
      ]);
      expect(notices.whereType<RecoveryNotice>(), hasLength(1));
      expect(
        notices.whereType<RecoveryNotice>().single.phase,
        'Membakar subtitle',
      );
      expect(await recovery.consumeNotice(), isNull);
      expect(
        calls.where((c) => c.method == 'consumeRecoveryNotice'),
        hasLength(1),
      );
      await operation.finish();
    },
  );

  for (final reason in [
    'userStopped',
    'updated',
    'selfExit',
    'permissionChanged',
  ]) {
    test('does not report deliberate $reason as a crash', () async {
      previousNotice = {'interrupted': true, 'reason': reason};
      expect(await recovery.consumeNotice(), isNull);
    });
  }

  test(
    'missing or failing native diagnostics never prevent work or cleanup',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw MissingPluginException(),
      );
      final operation = await recovery.begin(
        operation: 'Render klip',
        phase: 'Prepare',
      );
      await operation.phase('Encode');
      await operation.finish();
      expect(await recovery.consumeNotice(), isNull);

      final broken = ProcessRecovery(channel: channel);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'STORAGE_ERROR'),
      );
      final next = await broken.begin(
        operation: 'Render klip',
        phase: 'Prepare',
      );
      await next.finish();
      expect(await broken.consumeNotice(), isNull);
    },
  );

  test(
    'unknown cause does not claim low memory or diagnose the recorded phase',
    () {
      final notice = RecoveryNotice.fromMap({
        'interrupted': true,
        'phase': 'Deteksi wajah',
        'reason': 'unknown',
        'startedAtMillis': 'invalid',
      });
      expect(notice.explanation, contains('belum dapat dipastikan'));
      expect(notice.explanation.toLowerCase(), isNot(contains('memori')));
      expect(notice.phase, 'Deteksi wajah');
      expect(notice.startedAtMillis, isNull);
      final confirmed = RecoveryNotice.fromMap({'reason': 'lowMemory'});
      expect(confirmed.explanation, contains('Android melaporkan'));
      expect(confirmed.suggestion, contains('Lite'));
    },
  );

  test('unresponsive diagnostics time out without blocking work', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) => Completer<Object?>().future,
    );
    final bounded = ProcessRecovery(
      channel: channel,
      channelTimeout: const Duration(milliseconds: 20),
    );
    expect(await bounded.consumeNotice(), isNull);
    final operation = await bounded.begin(
      operation: 'Render',
      phase: 'Prepare',
    );
    await operation.phase('Encode');
    await operation.finish();
    expect(await bounded.consumeNotice(), isNull);
  });

  testWidgets(
    'recovery dialog displays the last stage and can be acknowledged',
    (tester) async {
      const notice = RecoveryNotice(
        id: 'test',
        operation: 'Render klip',
        phase: 'Membakar subtitle',
        reason: 'unknown',
        subtitles: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showProcessRecoveryDialog(context, notice),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Proses sebelumnya terhenti'), findsOneWidget);
      expect(find.text('Tahap terakhir: Membakar subtitle'), findsOneWidget);
      expect(find.text('Fitur aktif: Subtitle'), findsOneWidget);
      expect(find.textContaining('belum dapat dipastikan'), findsOneWidget);
      await tester.tap(find.text('Mengerti'));
      await tester.pumpAndSettle();
      expect(find.text('Proses sebelumnya terhenti'), findsNothing);
    },
  );

  testWidgets(
    'copy details requires user action and copies only recovery metadata',
    (tester) async {
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      const notice = RecoveryNotice(
        id: 'test',
        operation: 'Render klip',
        phase: 'Deteksi wajah',
        reason: 'nativeCrash',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showProcessRecoveryDialog(context, notice),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(copied, isNull);
      await tester.tap(find.text('Salin detail'));
      await tester.pumpAndSettle();
      expect(copied, contains('Alasan Android: nativeCrash'));
      expect(copied, contains('Tahap terakhir: Deteksi wajah'));
      await tester.tap(find.text('Mengerti'));
      await tester.pumpAndSettle();
    },
  );
}
