import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/depth_template.dart';
import 'package:klippod/services/depth_moments.dart';

void main() {
  bool available;
  try {
    available = Process.runSync('ffmpeg', ['-version']).exitCode == 0;
  } on ProcessException {
    available = false;
  }
  for (final asset in ['grid', 'solar', 'cobalt']) {
    test(
      '$asset packed masks keep two highlights in sync and restore normal footage',
      () {
        final dir = Directory.systemTemp.createTempSync('depth_render_');
        addTearDown(() => dir.deleteSync(recursive: true));
        void render(List<String> args) {
          final p = Process.runSync('ffmpeg', [
            '-v',
            'error',
            '-filter_complex_threads',
            '1',
            ...args,
          ], workingDirectory: dir.path);
          expect(p.exitCode, 0, reason: p.stderr.toString());
        }

        final pass = DepthPass(1, 180, 320, asset, const [
          DepthMoment(12, 27, 'SATU'),
          DepthMoment(96, 112, 'DUA'),
        ]);
        final parts = ['[0:v]null[base]'];
        pass.append(parts, '[base]');
        const src = ['-f', 'lavfi', '-i', 'color=red:s=180x320:r=24:d=11'];
        render([
          ...src,
          '-filter_complex',
          pass.maskGraph,
          '-map',
          '[small]',
          '-pix_fmt',
          'rgb24',
          '-f',
          'rawvideo',
          'frames.rgb',
        ]);
        expect(File('${dir.path}/frames.rgb').lengthSync(), 36 * 192 * 192 * 3);
        final masks = Uint8List(36 * 192 * 192);
        for (var frame = 1; frame < 36; frame++) {
          final x = frame < 18 ? 48 : 144;
          for (var y = 70; y < 160; y++) {
            final offset = (frame * 192 + y) * 192 + x;
            masks.fillRange(offset - 24, offset + 24, 255);
          }
        }
        File('${dir.path}/mask.gray').writeAsBytesSync(masks);
        for (int i = 0; i < 2; i++) {
          render([
            '-f',
            'lavfi',
            '-i',
            'color=${i == 0 ? 'yellow' : 'lime'}:s=540x222',
            '-frames:v',
            '1',
            'title0$i.png',
          ]);
        }
        parts.add('[depth]scale=18:32,format=rgb24[proof]');
        render([
          ...src,
          '-f',
          'rawvideo',
          '-pixel_format',
          'gray',
          '-video_size',
          '192x192',
          '-framerate',
          '12',
          '-i',
          'mask.gray',
          '-stream_loop',
          '-1',
          '-i',
          File('assets/html_motion/$asset.mp4').absolute.path,
          '-framerate',
          '12',
          '-start_number',
          '0',
          '-i',
          'title%02d.png',
          '-filter_complex',
          parts.join(';'),
          '-map',
          '[proof]',
          '-frames:v',
          '270',
          '-f',
          'rawvideo',
          'proof.rgb',
        ]);
        final bytes = File('${dir.path}/proof.rgb').readAsBytesSync();
        expect(bytes.length, 264 * 18 * 32 * 3);
        List<bool> pixel(double time, [int x = 9, int y = 3]) {
          final i = ((time * 24).round() * 18 * 32 + y * 18 + x) * 3;
          return bytes.sublist(i, i + 3).map((x) => x > 140).toList();
        }

        for (final t in [.4, 4.0, 10.0]) {
          expect(pixel(t), [true, false, false]);
        }
        expect(pixel(1.6), [true, true, false]);
        expect(pixel(8.6), [false, true, false]);
        expect(pixel(1.6, 4, 20), [true, false, false]);
        expect(pixel(8.6, 13, 20), [true, false, false]);
      },
      skip: !available,
    );
  }
}
