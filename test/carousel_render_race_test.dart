import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/thread_models.dart';
import 'package:klippod/ui/thread/carousel_panel.dart';

void main() {
  testWidgets(
    'switching slides during image render keeps each preview on its slide',
    (tester) async {
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final first = Uint8List.fromList(png);
      final second = Uint8List.fromList(png);
      final updated = Uint8List.fromList(png);
      late Directory dir;
      late File image;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('klippod-carousel-test-');
        image = await File('${dir.path}/image.png').writeAsBytes(png);
      });
      addTearDown(() async => dir.delete(recursive: true));
      final pending = Completer<Uint8List>();
      var updating = false;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: CarouselPanel(
                  thread: ThreadClipItem(
                    id: 'thread',
                    title: 'Title',
                    startSec: 0,
                    endSec: 10,
                    longText:
                        'Paragraf pertama cukup panjang.\n\nParagraf kedua cukup panjang.',
                    shortText:
                        'Judul pertama cukup panjang\nJudul kedua cukup panjang',
                    scenes: [ThreadScene(timeSec: 0, path: image.path)],
                  ),
                  slideRenderer: (slide) async => updating
                      ? pending.future
                      : (slide.index == 0 ? first : second),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      updating = true;
      final imageChoice = find.byKey(const ValueKey('carousel-image-0'));
      await tester.ensureVisible(imageChoice);
      await tester.tap(imageChoice);
      await tester.pump();
      await tester.ensureVisible(find.text('Slide 2'));
      await tester.tap(find.text('Slide 2'));
      pending.complete(updated);
      await tester.pumpAndSettle();
      Image preview() => tester.widget<Image>(
        find.descendant(
          of: find.byType(AspectRatio).first,
          matching: find.byType(Image),
        ),
      );
      expect((preview().image as MemoryImage).bytes, same(second));
      await tester.tap(find.text('Slide 1'));
      await tester.pumpAndSettle();
      expect((preview().image as MemoryImage).bytes, same(updated));
      expect(tester.takeException(), isNull);
    },
  );
}
