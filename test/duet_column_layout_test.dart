import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/render/duet_column_layout.dart';

void main() {
  test('Retired layout restores Portrait Clean without changing Podcast Side', () {
    expect(savedLayoutTemplateName('podcastFocus'), 'portraitClean');
    expect(savedLayoutTemplateName('podcastSide'), 'podcastSide');
    expect(savedLayoutTemplateName(null), isNull);
  });

  test('duet_column id and label match desktop', () {
    final spec = clipLayoutTemplateSpec(ClipLayoutTemplate.duet_column);
    expect(spec.id.name, 'duet_column');
    expect(spec.label, 'Kolom Duet');
    expect(spec.layout.mode, LayoutMode.columnSplit);
    expect(spec.ratio, RatioOption.portrait916);
    expect(
      kClipLayoutTemplateSpecs.where((s) => s.id.name == 'duet_column').length,
      1,
    );
    expect(
      [
        for (final item in kClipLayoutTemplateSpecs)
          if (item.id != ClipLayoutTemplate.duet_column) item.id.name,
      ],
      [
        'none',
        'portraitClean',
        'gridType',
        'solarEcho',
        'cobaltCut',
        'portraitBlur',
        'gamerLeft',
        'gamerRight',
        'podcastSide',
        'cinematic',
        'roundedCornerVideo',
      ],
    );
  });

  test('column graph is left-right hstack with a center seam, not vstack', () {
    final parts = buildDuetColumnFilterParts(
      frameW: 1080,
      frameH: 1920,
      leftChain: 'scale=540:1920,crop=540:1920',
      rightChain: 'scale=540:1920,crop=540:1920',
      durationSec: 8,
    );
    final graph = parts.join(';');
    expect(duetColumnWidths(1080), (540, 540));
    expect(graph, contains('[0:v]setpts=PTS-STARTPTS[dc_l]'));
    expect(graph, contains('[1:v]setpts=PTS-STARTPTS[dc_r]'));
    expect(graph, contains('hstack=inputs=2'));
    expect(graph, contains('drawbox=x=539:y=0:w=2:h=1920:color=white:t=fill'));
    expect(graph, isNot(contains('vstack')));
    expect(graph, isNot(contains('subtitles=')));
    expect(graph, isNot(contains('colorchannelmixer')));
  });

  test('dim overlay is skipped when there is no enable expression', () {
    final quiet = parseSilenceDetectLog(
      '[silencedetect @ x] silence_start: 0.5\n'
      '[silencedetect @ x] silence_end: 1.25 | silence_duration: 0.75\n'
      '[silencedetect @ x] silence_start: 4\n',
      6,
    );
    expect(quiet.length, 2);
    expect(quiet.first.start, closeTo(0.5, 0.001));
    expect(quiet.first.end, closeTo(1.25, 0.001));
    expect(quiet.last.end, closeTo(6, 0.001));

    final leftDim = duetDimWindows(
      selfSilence: quiet,
      otherSilence: const [],
      durationSec: 6,
    );
    final rightDim = duetDimWindows(
      selfSilence: const [],
      otherSilence: quiet,
      durationSec: 6,
    );
    expect(leftDim, isNotEmpty);
    expect(rightDim, isEmpty);

    final bothQuiet = duetDimWindows(
      selfSilence: [const DuetTimeSpan(0, 10)],
      otherSilence: [const DuetTimeSpan(0, 10)],
      durationSec: 10,
    );
    expect(bothQuiet, isEmpty);
    expect(duetDimEnableExpr(bothQuiet), isNull);

    final enable = duetDimEnableExpr(leftDim);
    expect(enable, contains(r'between(t\,'));
    final parts = buildDuetColumnFilterParts(
      frameW: 1080,
      frameH: 1920,
      leftChain: 'scale=540:1920',
      rightChain: 'scale=540:1920',
      durationSec: 6,
      leftDimEnable: enable,
    );
    final graph = parts.join(';');
    expect(graph, contains('colorchannelmixer=aa=0.450'));
    expect(graph, contains("enable='$enable'"));
    expect(graph, contains('hstack=inputs=2'));
  });

  test('speaker windows only overlap when the other side is talking', () {
    const duration = 10.0;
    final leftSilence = [const DuetTimeSpan(0, 5)];
    final rightSilence = [const DuetTimeSpan(2, 10)];
    final leftDim = duetDimWindows(
      selfSilence: leftSilence,
      otherSilence: rightSilence,
      durationSec: duration,
    );
    final rightDim = duetDimWindows(
      selfSilence: rightSilence,
      otherSilence: leftSilence,
      durationSec: duration,
    );
    expect(leftDim.single.start, closeTo(0, 0.001));
    expect(leftDim.single.end, closeTo(2, 0.001));
    expect(rightDim.single.start, closeTo(5, 0.001));
    expect(rightDim.single.end, closeTo(10, 0.001));
  });
}
