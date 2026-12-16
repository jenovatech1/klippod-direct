import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/subtitle_marker_paint.dart';

void main() {
  test('marker-paint spec is white glyphs on butter yellow', () {
    final spec = subtitlePresetById('marker-paint');
    expect(spec.id, 'marker-paint');
    expect(spec.title, 'Marker Paint');
    expect(spec.style.captionStyle, SubtitleCaptionStyle.markerPaint);
    expect(spec.style.textColor, Colors.white);
    expect(spec.style.activeTextColor, Colors.white);
    expect(spec.style.activeBackgroundColor, const Color(0xFFFFE566));
    expect(spec.style.backgroundColor, const Color(0x00000000));
    expect(spec.style.caseTransform, SubtitleCaseTransform.none);
  });

  test('active alpha is about 55% opacity', () {
    expect(kMarkerPaintActiveAlpha, r'\1a&H73&');
    const byte = 0x73;
    expect(1 - byte / 255, closeTo(0.55, 0.02));
    expect(kMarkerPaintTrailAlpha, isNot(kMarkerPaintActiveAlpha));
  });

  test('active band is a skewed lower stroke that grows with fscx', () {
    const butter = '&H0066E5FF';
    final plan = planMarkerPaint(
      assWords: const ['halo', 'dunia', 'baru'],
      measureWords: const ['halo', 'dunia', 'baru'],
      lineBreakIdx: 0,
      slots: const [(0, 400), (400, 800), (800, 1200)],
      frameStartMs: 0,
      frameEndMs: 1200,
      playResX: 1080,
      playResY: 1920,
      marginV: 180,
      lineStep: 90,
      fontSize: 80,
      multiLine: false,
      bandColorAss: butter,
    );

    // Text layer is emitted by video_pipeline (dlg + spaces), not here.
    expect(plan.textDialogue, isEmpty);

    final active0 = plan.bands.where((b) => b.wordIndex == 0 && !b.trail);
    expect(active0.length, 1);
    final grow = active0.single;
    expect(grow.startMs, 0);
    expect(grow.endMs, 400);
    expect(grow.dialogue, contains('Dialogue: 0,'));
    expect(grow.dialogue, contains(r'\p1'));
    expect(grow.dialogue, contains(r'\p0'));
    expect(grow.dialogue, contains(markerPaintFaxTag()));
    expect(grow.dialogue, contains(r'\fscx0'));
    expect(grow.dialogue, contains(r'\t(0,400,\fscx100)'));
    expect(grow.dialogue, contains(kMarkerPaintActiveAlpha));
    expect(grow.dialogue, contains(butter));
    expect(grow.dialogue, contains(r'\an4'));
    expect(grow.dialogue, contains(r'\bord0'));
    expect(grow.dialogue, isNot(contains(r'\k')));
    expect(grow.dialogue, isNot(contains(r'\u1')));

    final bandH = 80 * kMarkerPaintBandEm;
    expect(grow.heightPx, bandH);
    expect(grow.heightPx, lessThan(80 * 0.25));
    expect(grow.heightPx, greaterThan(80 * 0.12));
    final drawH = (bandH * 64 / 80).toStringAsFixed(2);
    expect(grow.dialogue, contains(drawH));

    final bandY = RegExp(
      r'\\pos\(\d+,(\d+)\)',
    ).firstMatch(grow.dialogue)!.group(1)!;
    final baseline = 1920 - 180;
    final lift = baseline - int.parse(bandY);
    expect(lift, closeTo(80 * kMarkerPaintMidXHeightEm, 1));
  });

  test('spoken trail stays, upcoming words have no band', () {
    final plan = planMarkerPaint(
      assWords: const ['halo', 'dunia', 'baru'],
      measureWords: const ['halo', 'dunia', 'baru'],
      lineBreakIdx: 0,
      slots: const [(0, 400), (400, 800), (800, 1200)],
      frameStartMs: 0,
      frameEndMs: 1200,
      playResX: 1080,
      playResY: 1920,
      marginV: 180,
      lineStep: 90,
      fontSize: 80,
      multiLine: false,
      bandColorAss: '&H0066E5FF',
    );

    bool covers(MarkerPaintBand b, double t) => t >= b.startMs && t < b.endMs;

    final duringFirst = plan.bands.where((b) => covers(b, 120)).toList();
    expect(duringFirst.map((b) => b.wordIndex).toSet(), {0});
    expect(duringFirst.single.trail, isFalse);

    final duringSecond = plan.bands.where((b) => covers(b, 500)).toList();
    expect(duringSecond.any((b) => b.wordIndex == 0 && b.trail), isTrue);
    expect(duringSecond.any((b) => b.wordIndex == 1 && !b.trail), isTrue);
    expect(duringSecond.any((b) => b.wordIndex == 2), isFalse);

    final trail = duringSecond.firstWhere((b) => b.wordIndex == 0 && b.trail);
    final grow = plan.bands.singleWhere((b) => b.wordIndex == 0 && !b.trail);
    expect(trail.dialogue, contains(kMarkerPaintTrailAlpha));
    expect(trail.dialogue, contains(r'\fscx100'));
    expect(trail.dialogue, contains(r'\p1'));
    expect(trail.dialogue, contains(markerPaintFaxTag()));
    expect(trail.dialogue, isNot(contains(r'\t(')));
    expect(trail.x, grow.x);
    expect(trail.y, grow.y);
    expect(trail.widthPx, markerPaintWordWidthPx('halo', 80));
  });

  test('whisper slots drive the band', () {
    final plan = planMarkerPaint(
      assWords: const ['satu', 'dua'],
      measureWords: const ['satu', 'dua'],
      lineBreakIdx: 0,
      slots: const [(40, 100), (100, 700)],
      frameStartMs: 0,
      frameEndMs: 700,
      playResX: 1080,
      playResY: 1920,
      marginV: 160,
      lineStep: 80,
      fontSize: 64,
      multiLine: false,
      bandColorAss: '&H0066E5FF',
    );

    final second = plan.bands.singleWhere((b) => b.wordIndex == 1 && !b.trail);
    expect(second.startMs, 100);
    expect(second.endMs, 700);
    expect(second.dialogue, contains(r'\t(0,600,\fscx100)'));
    final first = plan.bands.singleWhere((b) => b.wordIndex == 0 && !b.trail);
    expect(first.startMs, 40);
    expect(first.dialogue, contains(r'\t(0,60,\fscx100)'));
  });

  test('second line band sits lower on the glyphs', () {
    final plan = planMarkerPaint(
      assWords: const ['atas', 'bawah'],
      measureWords: const ['atas', 'bawah'],
      lineBreakIdx: 1,
      slots: const [(0, 300), (300, 600)],
      frameStartMs: 0,
      frameEndMs: 600,
      playResX: 1080,
      playResY: 1920,
      marginV: 200,
      lineStep: 100,
      fontSize: 72,
      multiLine: true,
      bandColorAss: '&H0066E5FF',
    );

    final top = plan.bands.firstWhere((b) => b.wordIndex == 0);
    final bottom = plan.bands.firstWhere((b) => b.wordIndex == 1);
    expect(bottom.y, greaterThan(top.y));
    expect(bottom.y - top.y, closeTo(100, 1));
    expect(plan.textDialogue, isEmpty);
  });
}
