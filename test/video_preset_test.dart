import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/ui/home/project_detail_page.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:klippod/services/prefs_service.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/ui/clips/manual_clips_section.dart';
import 'package:klippod/utils/manual_ranges_parser.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/apple_mix_design.dart';
import 'package:klippod/services/apple_mix_ass.dart';
import 'package:klippod/services/video_preset.dart';
import 'package:klippod/services/depth_template.dart';
import 'package:klippod/services/depth_moments.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Preset switches preserve manual ranges, watermark and reset on normal clip',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final form = ClipFormNotifier(PrefsService());
      addTearDown(form.dispose);
      for (int i = 0; i < 100 && !form.state.prefsLoaded; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(form.state.prefsLoaded, isTrue);
      form.prepareForNormalClip();
      form.setMode(ClipMode.manual);
      form.setOverlayText('Klippod');
      const duration = Duration(minutes: 6);
      final initial = ManualClipsSectionState.sampleRangesFor(duration);
      final ranges = parseManualRanges(initial, videoDuration: duration);
      expect(ranges.isValid, isTrue);
      form.replaceSegments(ranges.segments);
      for (final preset in [
        ClipLayoutTemplate.midnightStory,
        ClipLayoutTemplate.raymondCut,
      ]) {
        form.selectVideoPreset(preset);
        expect(form.state.layoutTemplate, preset);
        expect(form.state.mode, ClipMode.manual);
        expect(form.state.segments, hasLength(3));
        expect(form.state.overlay.text, 'Klippod');
        expect(form.state.captionStyleLocked, isTrue);
        expect(form.state.includeSubtitles, isTrue);
        expect(form.state.gamerLayout.autoFocusEnabled, isTrue);
      }
      form.prepareForNormalClip();
      expect(form.state.layoutTemplate.isVideoPreset, isFalse);
    },
  );
  testWidgets('Preset detail shows editable ranges and locked controls', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scope = ProviderContainer();
    addTearDown(scope.dispose);
    final form = scope.read(clipFormProvider.notifier);
    await tester.pumpAndSettle();
    form.prepareForNormalClip();
    form.selectVideoPreset(ClipLayoutTemplate.midnightStory);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          home: ProjectDetailPage(
            pipeline: VideoPipeline(),
            onPickVideo: () {},
            onPickSecondaryVideo: () {},
            onOpenSettings: () {},
            onOpenEditor: () {},
            onPickOverlayImage: () {},
            onGenerateQueue: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Render klip'), findsOneWidget);
    expect(find.text('Template'), findsNothing);
    expect(find.text('Editor'), findsNothing);
    expect(find.text('Siapkan transkripsi'), findsOneWidget);
    expect(find.text('Unduh Whisper lokal · 142 MB'), findsOneWidget);
    await tester.drag(find.text('Siapkan transkripsi'), const Offset(0, -320));
    await tester.pumpAndSettle();
    final ranges = find.descendant(
      of: find.byType(ManualClipsSection),
      matching: find.byType(TextField),
    );
    expect(
      tester.widget<TextField>(ranges.first).controller!.text.split('\n'),
      hasLength(3),
    );
    await tester.enterText(ranges.first, '0:01 - 0:05');
    await tester.pumpAndSettle();
    await tester.drag(ranges.first, const Offset(0, 420));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Raymond Cut'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Raymond Cut'));
    await tester.pumpAndSettle();
    expect(form.state.layoutTemplate, ClipLayoutTemplate.raymondCut);
    await tester.drag(find.text('Siapkan transkripsi'), const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(ranges.first).controller!.text,
      '0:01 - 0:05',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
  setUpAll(
    () => AppleMixFonts.loadFromJson(
      File(kAppleMixFontsJsonAsset).readAsStringSync(),
    ),
  );
  const speech = [
    AppleMixSegIn(start: 0, end: 1.5, text: 'Ini dia cara'),
    AppleMixSegIn(start: 1.5, end: 3.1, text: 'kita mulai sekarang'),
    AppleMixSegIn(start: 3.1, end: 5, text: 'dari yang paling sederhana'),
  ];
  test('Raymond uses a short mask and only inserts spoken excerpts', () {
    final plan = VideoPresetPlan(ClipLayoutTemplate.raymondCut, const [
      AppleMixSegIn(
        start: 6,
        end: 10,
        text: 'Omzet mencapai 500 juta per bulan',
      ),
      AppleMixSegIn(
        start: 16,
        end: 21,
        text: 'Pedagang membeli bahan lalu menjual kopi',
      ),
    ], 25);
    final parts = <String>[];
    final pass = DepthPass(
      1,
      270,
      480,
      'raymond',
      const [DepthMoment(0, 36, '')],
      backdropStart: plan.backdropStart,
      backdropDuration: plan.backdropDuration,
    );
    final input = pass.append(parts, '[0:v]');
    expect(pass.maskGraph, contains('trim=start=4.1:duration=4.5'));
    expect(parts.join(';'), contains('[2:v]trim=duration=4.5'));
    expect(plan.append(parts, input, 270, 480), '[vp_chart]');
    expect(plan.inserts.length, 1);
    final ass = plan.ass(null);
    expect(ass, isNot(contains('Kutipan')));
    expect(plan.stockQuery, 'coffee street vendor');
    expect(ass, contains('PEDAGANG MEMBELI BAHAN'));
    expect(
      VideoPresetPlan(ClipLayoutTemplate.raymondCut, speech, 25).inserts,
      isEmpty,
    );
  });
  test('Preset stays separate from layout templates', () {
    expect(kClipLayoutTemplateSpecs.where((s) => s.id.isVideoPreset), isEmpty);
    expect(
      ClipLayoutTemplate.values.where((s) => s.isVideoPreset),
      hasLength(2),
    );
  });
  test('Midnight covers both edges and has shared caption boundaries', () {
    final plan = VideoPresetPlan(ClipLayoutTemplate.midnightStory, speech, 6);
    final lines = plan
        .ass(null)
        .split('\n')
        .where((s) => s.startsWith('Dialogue: 5,'))
        .map((s) => s.split(','))
        .toList();
    expect(lines.first[1], '0:00:00.00');
    expect(lines.last[2], '0:00:06.00');
    for (int i = 1; i < lines.length; i++) {
      expect(lines[i - 1][2], lines[i][1]);
    }
  });
  test('Raymond synchronizes the first zoom with the side text', () {
    final plan = VideoPresetPlan(ClipLayoutTemplate.raymondCut, speech, 6);
    expect(plan.side, 1.5);
    expect(plan.back, 3.1);
    final ass = plan.ass(null);
    expect(ass, contains(r'\move(540,1210,205,1344,1280,1860)'));
    expect(ass, contains(r'\move(626,944,612,935'));
    expect(ass, contains('24F1FF'));
    expect(ass, contains('SEDERHANA'));
    final parts = <String>[];
    plan.append(parts, '[base]', 360, 640);
    expect(parts.join(';'), contains('lt(t,3.1)'));
  });
  test('Short clips preserve words and never interpret ASS commands', () {
    final plan = VideoPresetPlan(ClipLayoutTemplate.raymondCut, const [
      AppleMixSegIn(start: 0, end: 1, text: r'{\pos}halo'),
    ], 1);
    expect(plan.side, isNull);
    expect(plan.ass(null), contains('POSHALO'));
  });
  test('Reject missing speech', () {
    expect(
      () => VideoPresetPlan(ClipLayoutTemplate.midnightStory, [], 4),
      throwsFormatException,
    );
  });
  for (final preset in ClipLayoutTemplate.values.where(
    (p) => p.isVideoPreset,
  )) {
    test('Graph and subtitles for ${preset.name}', () {
      final plan = VideoPresetPlan(preset, speech, 6);
      final parts = <String>[];
      var input = '[0:v]';
      if (plan.midnight) {
        final pass = DepthPass(1, 360, 640, 'midnight', const [
          DepthMoment(0, 36, ''),
        ]);
        input = pass.append(parts, input);
        expect(pass.maskGraph, contains('trim=duration=3'));
      }
      final output = plan.append(parts, input, 360, 640);
      expect(output, '[vp_out]');
      final dir = Platform.environment['KLIPPOD_PRESET_TEST_DIR'];
      if (dir != null) {
        File('$dir/${preset.name}.ass').writeAsStringSync(plan.ass(null));
        File('$dir/${preset.name}.txt').writeAsStringSync(parts.join(';'));
      }
    });
  }
}
