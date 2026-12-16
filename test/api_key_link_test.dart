import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/utils/gemini_links.dart';
import 'package:url_launcher_android/url_launcher_android.dart';

void main() {
  const device = MethodChannel('com.jenovatech.klippod/device');
  for (final canOpen in [true, false]) {
    testWidgets(
      'missing launcher uses Android fallback (canOpen=$canOpen)',
      (tester) async {
        UrlLauncherAndroid.registerWith();
        final messenger = tester.binding.defaultBinaryMessenger;
        const launcher =
            'dev.flutter.pigeon.url_launcher_android.UrlLauncherApi.launchUrl';
        messenger.setMockMessageHandler(launcher, (_) async => null);
        addTearDown(() => messenger.setMockMessageHandler(launcher, null));
        String? opened;
        String? copied;
        messenger.setMockMethodCallHandler(device, (call) async {
          expect(call.method, 'openWebLink');
          opened = call.arguments as String;
          return canOpen;
        });
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData')
            copied = call.arguments['text'];
          return null;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(device, null);
          messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => openGeminiApiKeys(context),
                  child: const Text('Gemini'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Gemini'));
        await tester.pumpAndSettle();
        expect(opened, geminiApiKeysUrl);
        if (canOpen) {
          expect(find.byType(AlertDialog), findsNothing);
        } else {
          expect(find.text(geminiApiKeysUrl), findsOneWidget);
          await tester.tap(find.text('Salin tautan'));
          await tester.pumpAndSettle();
          expect(copied, geminiApiKeysUrl);
          expect(find.byType(AlertDialog), findsNothing);
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
}
