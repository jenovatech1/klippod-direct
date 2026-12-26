import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/services/process_recovery.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/ui/autocut/autocut_page.dart';
import 'package:klippod/ui/split/split_video_page.dart';
// The platform fake replaces the native player used by the video_player dependency.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  late Directory temp;
  late File source;
  late File replacement;
  late File audio;
  late _PlayerPlatform players;
  late VideoPlayerPlatform originalPlayers;
  final recoveryCalls = <MethodCall>[];
  String? activeRecovery;
  const recoveryChannel = MethodChannel('com.jenovatech.klippod/recovery');

  setUp(() async {
    recoveryCalls.clear();
    activeRecovery = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(recoveryChannel, (call) async {
          recoveryCalls.add(call);
          if (call.method == 'beginOperation') {
            activeRecovery = call.arguments['id'] as String;
          } else if (call.method == 'finishOperation' &&
              activeRecovery == call.arguments['id']) {
            activeRecovery = null;
          }
          return call.method == 'consumeRecoveryNotice' ? null : true;
        });
    FlutterSecureStorage.setMockInitialValues({'groq_key': 'test-key'});
    temp = await Directory.systemTemp.createTemp('klippod_video_recovery_');
    source = await File('${temp.path}/first.mp4').writeAsBytes([0]);
    replacement = await File('${temp.path}/second.mp4').writeAsBytes([0]);
    audio = await File('${temp.path}/audio.wav').writeAsBytes([0]);
    originalPlayers = VideoPlayerPlatform.instance;
    players = _PlayerPlatform();
    VideoPlayerPlatform.instance = players;
    FilePicker.platform = _Picker([source, replacement]);
  });

  tearDown(() async {
    expect(activeRecovery, isNull);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(recoveryChannel, null);
    VideoPlayerPlatform.instance = originalPlayers;
    for (final file in [source, replacement, audio]) {
      if (await file.exists()) await file.delete();
    }
    await temp.delete();
  });

  Future<ProviderContainer> showPage(
    WidgetTester tester,
    Widget page, {
    _Ai? ai,
  }) async {
    ProcessRecovery.resetForTesting();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer(
      overrides: [
        aiOrchestratorProvider.overrideWithValue(ai ?? _Ai()),
        purchaseNotifierProvider.overrideWith((ref) => _Purchases()),
      ],
    );
    addTearDown(container.dispose);
    container.read(clipFormProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: ThemeData.dark(), home: page),
      ),
    );
    await flush(tester);
    if (page is SplitVideoPage) {
      expect(find.text('YouTube'), findsOneWidget);
      await tester.tap(find.text('Galeri'));
      await flush(tester);
    }
    return container;
  }

  testWidgets('Template restores its controls after transcription fails', (
    tester,
  ) async {
    final pipeline = _Pipeline(audio)..failExtraction = true;
    await showPage(
      tester,
      AutocutPage(pipeline: pipeline, initialVideoPath: source.path),
    );
    await tester.tap(find.text('Render'));
    await flush(tester);
    expect(find.text('Render'), findsOneWidget);
    expect(find.byTooltip('Ganti video'), findsOneWidget);
    expect(players.created, 2);
    expect(find.textContaining('Gagal transkripsi'), findsOneWidget);
    expect(
      recoveryCalls.any((call) => call.method == 'beginOperation'),
      isTrue,
    );
    expect(activeRecovery, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Template uses the key saved during its settings prompt', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final ai = _Ai()..failTranscription = true;
    final container = await showPage(
      tester,
      AutocutPage(pipeline: _Pipeline(audio), initialVideoPath: source.path),
      ai: ai,
    );
    await tester.tap(find.text('Render'));
    await tester.pumpAndSettle();
    expect(
      recoveryCalls.where((call) => call.method == 'beginOperation'),
      isEmpty,
    );
    await tester.tap(find.text('Ke pengaturan'));
    await flush(tester);
    container.read(clipFormProvider.notifier).setGroqApiKey('new-key');
    final settingsContext = tester.element(find.text('Pengaturan').first);
    Navigator.of(settingsContext).pop();
    await flush(tester);
    expect(
      ai.usedKey,
      'new-key',
      reason:
          '${recoveryCalls.map((call) => call.method).join(', ')}\n'
          '${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).join(' | ')}',
    );
    expect(find.text('Render'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Template offers both sources and rejects invalid YouTube links', (tester) async {
    await showPage(tester, AutocutPage(pipeline: _Pipeline(audio)));
    expect(find.text('Galeri'), findsOneWidget);
    await tester.tap(find.text('YouTube'));
    await flush(tester);
    await tester.enterText(find.byType(TextField).last, 'https://example.org/');
    await tester.tap(find.text('Lihat video'));
    await flush(tester);
    expect(find.text('Masukkan tautan satu video YouTube.'), findsOneWidget);
    await tester.tap(find.text('Galeri'));
    await flush(tester);
    expect(find.byTooltip('Ganti video'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Bagi Video restores controls after splitting fails', (
    tester,
  ) async {
    await showPage(tester, SplitVideoPage(pipeline: _Pipeline(audio)));
    await tester.tap(find.text('Bagi'));
    await flush(tester);
    expect(find.text('Bagi'), findsOneWidget);
    expect(find.byTooltip('Ganti video'), findsOneWidget);
    expect(players.created, 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Bagi Video clears recovery marker after user cancellation', (
    tester,
  ) async {
    final pending = Completer<File>();
    final pipeline = _Pipeline(audio)..pendingSplit = pending;
    await showPage(tester, SplitVideoPage(pipeline: pipeline));
    await tester.tap(find.text('Bagi'));
    await flush(tester);
    expect(activeRecovery, isNotNull);
    await tester.tap(find.text('Batal'));
    pending.completeError(Exception('Dibatalkan'));
    await flush(tester);
    expect(activeRecovery, isNull);
    expect(find.text('Bagi'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Bagi Video clears AI ranges after choosing another source', (
    tester,
  ) async {
    await showPage(tester, SplitVideoPage(pipeline: _Pipeline(audio)));
    await tester.tap(find.text('AI klip'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Deteksi AI'));
    await tester.tap(find.text('Deteksi AI'));
    await flush(tester);
    expect(
      find.textContaining('Siap potong 1 klip hasil AI'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .join(' | '),
    );
    await tester.tap(find.byTooltip('Ganti video'));
    await flush(tester);
    await tester.tap(find.text('Galeri'));
    await flush(tester);
    expect(find.textContaining('Siap potong 1 klip hasil AI'), findsNothing);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Bagi'),
    );
    expect(button.onPressed, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _Pipeline extends VideoPipeline {
  final File audio;
  bool failExtraction = false;
  Completer<File>? pendingSplit;
  _Pipeline(this.audio);

  @override
  Future<void> cancelActiveRender() async {}

  @override
  Future<VideoSourceInfo> useLocalSource(File file) async =>
      const VideoSourceInfo(
        duration: Duration(seconds: 120),
        width: 1920,
        height: 1080,
        sizeBytes: 1,
      );

  @override
  Future<File> cachePickedFile(
    PlatformFile file, {
    void Function(double progress, String label)? onProgress,
  }) async => File(file.path!);

  @override
  Future<File> extractAudioSegment(
    File source, {
    Duration? start,
    Duration? duration,
    bool mono16k = false,
    bool asWavPcm = false,
    void Function(double fraction)? onProgress,
    bool Function()? isCancelled,
    Duration? timeout,
  }) async {
    if (failExtraction) throw Exception('test extraction failure');
    return audio;
  }

  @override
  Future<File> splitClip({
    required File source,
    required Duration start,
    required Duration clipDuration,
    required int index,
  }) async {
    if (pendingSplit != null) return pendingSplit!.future;
    throw Exception('test split failure');
  }
}

class _Ai implements AiOrchestrator {
  bool failTranscription = false;
  String? usedKey;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #transcribeAudio) {
      usedKey = invocation.namedArguments[#groqApiKey] as String;
      if (failTranscription) {
        return Future<TranscriptResult>.error(Exception('test ASR failure'));
      }
      return Future.value(
        const TranscriptResult(
          text: 'Test',
          cues: [
            SubtitleCue(
              start: Duration.zero,
              end: Duration(seconds: 10),
              text: 'Test',
            ),
          ],
        ),
      );
    }
    if (invocation.memberName == #suggestHooks) {
      return Future.value(const [
        ClipSegment(index: 0, start: Duration.zero, end: Duration(seconds: 10)),
      ]);
    }
    return super.noSuchMethod(invocation);
  }
}

class _Purchases extends PurchaseNotifier {
  _Purchases() : super(_NoBillingService());
  @override
  Future<bool> hasEntitlementForRender() async => true;
  @override
  Future<bool> shouldAddBrandingWatermark() async => false;
}

class _NoBillingService implements PurchaseService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Picker extends FilePicker {
  final List<File> files;
  int next = 0;
  _Picker(this.files);
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final file = files[next++];
    return FilePickerResult([
      PlatformFile(name: file.uri.pathSegments.last, size: 1, path: file.path),
    ]);
  }
}

class _PlayerPlatform extends VideoPlayerPlatform {
  int created = 0;
  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async =>
      ++created;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 120),
      size: const Size(1920, 1080),
    ),
  );
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
}
