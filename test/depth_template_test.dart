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
  test('Title uses speech or a short fallback, never FFmpeg expressions', () {
    expect(depthHeadline("Suara kita!", 'grid'), 'SUARA KITA');
    expect(depthHeadline("", 'grid'), 'ON AIR');
    expect(depthHeadline("50% [filter];", 'grid'), 'FILTER');
  });
  test('Mask uses the exact crop and reserves earlier overlay inputs', () {
    for (final asset in ['solar', 'grid', 'cobalt']) {
      final pass = DepthPass(4, 360, 640, asset);
      final parts = ['[0:v]scale=360:640[base]'];
      expect(pass.append(parts, '[base]'), '[depth]');
      expect(
        pass.maskGraph,
        '[0:v]scale=360:640[base];[base]fps=12,scale=192:192[small]',
      );
      expect(parts.join(';'), contains('[4:v]scale=360:640'));
      expect(parts.join(';').contains('[6:v]'), asset != 'solar');
    }
  });
}
