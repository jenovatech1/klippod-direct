import 'package:klippod/services/depth_moments.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/depth_template.dart';

void main() {
  test('Only the three portrait cutout templates request segmentation', () {
    final all = kClipLayoutTemplateSpecs
        .where((s) => s.id.depthAsset != null)
        .toList();
    expect(all.map((e) => e.id.depthAsset), ['grid', 'solar', 'cobalt']);
    for (final s in all) {
      expect(s.ratio, RatioOption.portrait916);
      expect(s.lockCaptionStyle, isFalse);
      expect(
        File('assets/html_motion/${s.id.depthAsset}.mp4').existsSync(),
        isTrue,
      );
    }
  });
  test(
    'Keyword and timed numbers use the subtitle and leave the original in between',
    () {
      const cues = [
        SubtitleCue(
          start: Duration.zero,
          end: Duration(seconds: 4),
          text: 'yang kita cari investasi',
          wordTimings: [
            SubtitleWordTiming(
              word: 'investasi',
              start: Duration(seconds: 2),
              end: Duration(seconds: 3),
            ),
          ],
        ),
        SubtitleCue(
          start: Duration(seconds: 9),
          end: Duration(seconds: 12),
          text: 'naik 50% sekarang',
        ),
      ];
      final m = planDepthMoments(
        cues,
        const Duration(seconds: 16),
        keywords: ['investasi'],
      );
      expect(m.map((v) => v.label), ['INVESTASI', '50%']);
      expect(m.first.first, 23);
      expect(m.last.first, 119);
      expect(m.first.end, lessThan(m.last.start - 4));
    },
  );
  test('No fake words when captions are absent or only filler', () {
    final silent = planDepthMoments([], const Duration(seconds: 20));
    expect(silent.single.label, isEmpty);
    expect(silent.single.end - silent.single.start, lessThan(2));
    expect(
      planDepthMoments([
        const SubtitleCue(
          start: Duration.zero,
          end: Duration(seconds: 1),
          text: 'yang ini aja',
        ),
      ], const Duration(seconds: 10)),
      isEmpty,
    );
  });
  test('No repeated word, no title collision, preserve currency unit', () {
    final m = planDepthMoments(
      [
        for (int i = 0; i < 4; i++)
          SubtitleCue(
            start: Duration(seconds: 8 * i),
            end: Duration(seconds: 8 * i + 2),
            text: 'Rp 500 juta',
          ),
      ],
      const Duration(seconds: 32),
      avoidIntro: const Duration(seconds: 3),
    );
    expect(m.single.label, 'RP500 JUTA');
    expect(m.first.start, greaterThan(3));
  });
  test('Mask only samples the accents and restores their timestamps', () {
    for (final asset in ['grid', 'solar', 'cobalt']) {
      final pass = DepthPass(4, 360, 640, asset, const [
        DepthMoment(12, 27, 'SATU'),
        DepthMoment(96, 112, 'DUA'),
      ]);
      final parts = ['[0:v]scale=360:640[base]'];
      expect(pass.append(parts, '[base]'), '[depth]');
      expect(pass.maskGraph, contains('between(n,11,27)'));
      expect(pass.maskGraph, contains('between(n,95,112)'));
      expect(parts.join(';'), contains('[4:v]setpts='));
      expect(parts.join(';'), contains('gte(N,18)*67'));
      expect(parts.join(';'), contains('[6:v]settb='));
    }
  });
}
