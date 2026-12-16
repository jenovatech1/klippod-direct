import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/subtitle_ink_underline.dart';

void main() {
  test('ink-underline preset keeps white text and a teal bar color', () {
    final spec = subtitlePresetById('ink-underline');
    expect(spec.id, 'ink-underline');
    expect(spec.title, 'Ink Underline');
    expect(spec.style.captionStyle, SubtitleCaptionStyle.inkUnderline);
    expect(spec.style.textColor, Colors.white);
    expect(spec.style.activeTextColor, Colors.white);
    expect(spec.style.activeBackgroundColor, const Color(0xFF2EE0C6));
    expect(spec.style.backgroundColor, const Color(0x00000000));
  });

  test('active bar grows left to right and upcoming words have no bar', () {
    const teal = '&H00C6E02E';
    final plan = planInkUnderline(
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
      barColorAss: teal,
    );

    // Text layer is emitted by video_pipeline (dlg + spaces), not here.
    expect(plan.textDialogue, isEmpty);
    expect(plan.dialogues.every((d) => !d.contains(r'\pos(') || d.contains(r'\p1')), isTrue);

    final active0 = plan.bars
        .where((b) => b.wordIndex == 0 && !b.trail)
        .toList();
    expect(active0.length, inkUnderlineGrowSteps(400));
    expect(active0.first.widthPx, lessThan(active0.last.widthPx));
    expect(active0.first.x, active0.last.x);
    expect(active0.last.widthPx, inkUnderlineWordWidthPx('halo', 80));
    final fullDrawW = (inkUnderlineWordWidthPx('halo', 80) * 64 / 80)
        .toStringAsFixed(2);
    expect(active0.last.dialogue, contains(fullDrawW));
    expect(active0.first.dialogue, isNot(contains(fullDrawW)));
    expect(active0.first.dialogue, contains(r'\p1'));
    expect(active0.first.dialogue, contains(kInkUnderlineActiveAlpha));
    expect(active0.first.dialogue, contains(teal));
    expect(active0.first.dialogue, isNot(contains(r'\k')));
    expect(active0.map((b) => b.x).toSet(), hasLength(1));

    final pos = RegExp(r'\\pos\((\d+),');
    final lefts = active0
        .map((b) => pos.firstMatch(b.dialogue)!.group(1))
        .toSet();
    expect(lefts, hasLength(1));

    bool covers(InkUnderlineBar b, double t) => t >= b.startMs && t < b.endMs;
    final duringFirst = plan.bars.where((b) => covers(b, 120)).toList();
    expect(duringFirst.map((b) => b.wordIndex).toSet(), {0});
    expect(duringFirst.every((b) => !b.trail), isTrue);

    final duringSecond = plan.bars.where((b) => covers(b, 500)).toList();
    expect(duringSecond.any((b) => b.wordIndex == 0 && b.trail), isTrue);
    expect(duringSecond.any((b) => b.wordIndex == 1 && !b.trail), isTrue);
    expect(duringSecond.any((b) => b.wordIndex == 2), isFalse);

    final trail = duringSecond.firstWhere((b) => b.wordIndex == 0 && b.trail);
    expect(trail.widthPx, inkUnderlineWordWidthPx('halo', 80));
    expect(trail.dialogue, contains(kInkUnderlineTrailAlpha));
    expect(trail.dialogue, contains(r'\p1'));
    expect(trail.x, active0.first.x);
  });

  test('whisper slots drive the bar, not an even split', () {
    final plan = planInkUnderline(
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
      barColorAss: '&H00C6E02E',
    );

    final second = plan.bars.where((b) => b.wordIndex == 1 && !b.trail);
    expect(second.first.startMs, 100);
    expect(second.last.endMs, 700);
    expect(
      plan.bars.where((b) => b.wordIndex == 0 && !b.trail).first.startMs,
      40,
    );
  });

  test('second line bar sits lower than the first line', () {
    final plan = planInkUnderline(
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
      barColorAss: '&H00C6E02E',
    );

    final top = plan.bars.firstWhere((b) => b.wordIndex == 0);
    final bottom = plan.bars.firstWhere((b) => b.wordIndex == 1);
    expect(bottom.y, greaterThan(top.y));
    expect(plan.textDialogue, isEmpty);
  });
}
