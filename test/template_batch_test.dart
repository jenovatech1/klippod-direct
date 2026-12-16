import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:klippod/ui/home/imported_clips_batch_page.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/models/clip_models.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _PlayerPlatform extends VideoPlayerPlatform {
  int created = 0;
  int active = 0;
  final paths = <String>[];
  bool fail = false;
  Duration? seek;
  bool playing = false;
  @override
  Future<void> play(int playerId) async {
    playing = true;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async =>
      const Duration(seconds: 21);
  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    paths.add(options.dataSource.uri!);
    active++;
    return ++created;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final events = StreamController<VideoEvent>();
    events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: fail
            ? Duration.zero
            : playerId == 1
            ? const Duration(seconds: 120)
            : const Duration(milliseconds: 600),
        size: const Size(1920, 1080),
      ),
    );
    return events.stream;
  }

  @override
  Future<void> dispose(int playerId) async {
    active--;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> pause(int playerId) async {
    playing = false;
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seek = position;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
}

void main() {
  testWidgets(
    'Batch switches local clip preview, cancels or applies one template',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final previous = VideoPlayerPlatform.instance;
      final player = _PlayerPlatform();
      VideoPlayerPlatform.instance = player;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(clipFormProvider.notifier);
      notifier.replaceSegments([
        for (int i = 0; i < 2; i++)
          ClipSegment(
            index: i,
            caption: 'Momen $i',
            sourcePath: '/clip_$i.mp4',
            start: Duration.zero,
            end: const Duration(seconds: 120),
          ),
      ]);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ImportedClipsBatchPage(
              pipeline: VideoPipeline(),
              sourceTitle: 'Podcast',
              onOpenSettings: () {},
              onPickOverlayImage: () {},
              onPickVideo: () async {},
              onPickSecondaryVideo: () async {},
              onGenerateQueue: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final original = container.read(clipFormProvider).layoutTemplate;
      Future<void> tap(String label) async {
        final target = find.text(label).last;
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        // Controller disposal awaits the platform stream cancellation outside
        // the fake animation clock.
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }

      await tap('Preview');
      expect(player.paths.single, endsWith('clip_0.mp4'));
      expect(player.seek, const Duration(seconds: 55));
      await tap('Klip 2');
      expect(player.paths.last, endsWith('clip_1.mp4'));
      expect(player.seek, Duration.zero);
      expect(player.active, 1);
      await tap('Portrait Clean');
      await tap('Batal');
      expect(player.active, 0);
      expect(container.read(clipFormProvider).layoutTemplate, original);
      player.fail = true;
      await tap('Preview');
      expect(find.text('Coba lagi'), findsOneWidget);
      player.fail = false;
      await tap('Coba lagi');
      expect(player.active, 1);
      await tap('Portrait Clean');
      await tap('Pakai');
      expect(
        container.read(clipFormProvider).layoutTemplate,
        ClipLayoutTemplate.portraitClean,
      );
      expect(container.read(clipFormProvider).segments.length, 2);
      expect(player.active, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
