import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/ui/settings/creator_settings.dart';
import 'package:klippod/ui/queue/queue_tile.dart';

void main() {
  testWidgets(
    'Cloudflare fields stay compact on narrow screens and save once',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: const [CreatorSettings(), Text('OpenRouter')],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final header = find.text('Cloudflare Workers AI');
      for (var i = 0; i < 3; i++) {
        await t.tap(header);
        await t.pumpAndSettle();
        expect(find.byType(TextField), findsNWidgets(2));
        expect(t.getSize(find.byType(TextField).first).height, lessThan(85));
        expect(t.getTopLeft(find.text('OpenRouter')).dy, lessThan(600));
        if (i < 2) {
          await t.tap(header);
          await t.pumpAndSettle();
        }
      }
      await t.enterText(find.byType(TextField).first, 'a' * 32);
      await t.enterText(find.byType(TextField).last, 'b' * 160);
      await t.pumpAndSettle();
      await t.tap(find.text('Simpan'));
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Gemma & FLUX · tersimpan'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'Completed clip has independent background and thumbnail controls',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: QueueTile(
              job: RenderJob(
                id: '1',
                label: 'Klip',
                segmentIndex: 0,
                status: RenderStatus.done,
                outputPath: 'test.mp4',
              ),
            ),
          ),
        ),
      );
      expect(find.text('Hapus latar'), findsOneWidget);
      expect(find.text('Thumbnail'), findsOneWidget);
    },
  );
}
