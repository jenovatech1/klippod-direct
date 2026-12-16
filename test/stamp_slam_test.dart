import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/clip_sfx.dart';
import 'package:klippod/services/project_defaults.dart';
import 'package:klippod/services/stamp_slam.dart';

void main() {
  test('desktop id is stamp-slam and other titles stay put', () {
    expect(clipTitleIdToDesktop(ClipTitleTemplateId.stampSlam), 'stamp-slam');
    expect(clipTitleIdFromDesktop('stamp-slam'), ClipTitleTemplateId.stampSlam);
    expect(clipTitleTemplateLabel(ClipTitleTemplateId.stampSlam), 'Stamp Slam');
    expect(clipTitleIdToDesktop(ClipTitleTemplateId.whiteCard), 'white-card');
    expect(clipTitleIdToDesktop(ClipTitleTemplateId.blackCard), 'black-card');
    expect(clipTitleIdToDesktop(ClipTitleTemplateId.keywordPop), 'keyword-pop');
    expect(clipTitleIdFromDesktop('white-card'), ClipTitleTemplateId.whiteCard);
    expect(clipTitleIdFromDesktop('nope'), ClipTitleTemplateId.whiteCard);
  });

  test('slam starts big and transparent, hits, then squashes', () {
    final start = StampSlam.poseAt(0, visibleSec: 5);
    expect(start.scaleX, closeTo(1.6, 0.001));
    expect(start.rotationDeg, closeTo(-6, 0.001));
    expect(start.opacity, 0);

    final hit = StampSlam.poseAt(StampSlam.impact, visibleSec: 5);
    expect(hit.scaleX, closeTo(1, 0.02));
    expect(hit.scaleY, closeTo(1, 0.02));
    expect(hit.rotationDeg, closeTo(-3, 0.001));
    expect(hit.opacity, closeTo(1, 0.001));
    expect(hit.ringOpacity, greaterThan(0.5));

    final squash = StampSlam.poseAt(0.21, visibleSec: 5);
    expect(squash.scaleX, greaterThan(1));
    expect(squash.scaleY, lessThan(1));
    expect(squash.rotationDeg, closeTo(-3, 0.001));

    final held = StampSlam.poseAt(1.2, visibleSec: 5);
    expect(held.scaleX, closeTo(1, 0.001));
    expect(held.rotationDeg, closeTo(-3, 0.001));
    expect(held.opacity, 1);
    expect(held.ringOpacity, 0);

    final fading = StampSlam.poseAt(3.8, visibleSec: 5);
    expect(fading.opacity, lessThan(0.6));
    expect(fading.opacity, greaterThan(0.05));

    final full = StampSlam.poseAt(12, visibleSec: 30);
    expect(full.opacity, 1);
    expect(StampSlam.poseAt(29.95, visibleSec: 30).opacity, lessThan(0.6));
  });

  test('frame shake is only the impact burst', () {
    expect(StampSlam.shakePx(0.05, 1080).x, 0);
    final hit = StampSlam.shakePx(StampSlam.impact + 0.01, 1080);
    expect(hit.x, isNot(0));
    expect(hit.x.abs(), lessThan(24));
    expect(StampSlam.shakePx(1.0, 1080).x, 0);
    expect(StampSlam.shakePx(StampSlam.impact + 0.2, 1080).y, 0);
  });

  test('thud is mixed into the sfx bed', () async {
    final pcm = stampSlamThudPcm();
    final peak = pcm.fold<int>(0, (m, s) => math.max(m, s.abs()));
    expect(peak, greaterThan(4000));
    final file = File('${Directory.systemTemp.path}/klippod_thud_test.wav');
    await writeClipSfxBed(file, 1, [
      const ClipSfxEvent(at: 0.18, sound: StampSlam.thudSound, gain: 0.62),
    ]);
    expect(await file.length(), greaterThan(4000));
    await file.delete();
  });

  test('ffmpeg graph slams, fades, and shakes', () async {
    final which = await Process.run('ffmpeg', ['-version']);
    if (which.exitCode != 0) return;
    const placement = StampSlamPlacement(
      width: 80,
      height: 40,
      x: 40,
      y: 20,
      frames: 6,
      relStart: 0,
      visibleSec: 1.2,
      animSec: 0.2,
      fadeStart: 0.8,
      fadeDur: 0.2,
    );
    final chain = stampSlamOverlayChain(
      baseLabel: '[0:v]',
      stampLabel: '[1:v]',
      placement: placement,
    );
    final shake = stampSlamShakeChain(
      inputLabel: '[stamp_v]',
      width: 160,
      height: 90,
      relStart: 0,
    );
    expect(chain, contains('tpad=stop_mode=clone'));
    expect(chain, contains('fade=t=out'));
    expect(chain, contains('eof_action=pass'));
    expect(shake, contains('[stamp_shake]'));
    expect(chain, isNot(contains('drawtext')));

    final dir = Directory.systemTemp.createTempSync('stamp_graph');
    final rgba = File('${dir.path}/anim.rgba');
    final bytes = List<int>.filled(80 * 40 * 4, 0);
    for (var n = 0; n < 6; n++) {
      final alpha = (40 + n * 40).clamp(0, 255);
      for (var y = 8; y < 32; y++) {
        for (var x = 10; x < 70; x++) {
          final i = (y * 80 + x) * 4;
          bytes[i] = 0xD7;
          bytes[i + 1] = 0x26;
          bytes[i + 2] = 0x2E;
          bytes[i + 3] = alpha;
        }
      }
      rgba.writeAsBytesSync(bytes, mode: FileMode.append);
    }
    final out = File('${dir.path}/out.mp4');
    final graph = '$chain;$shake';
    final run = await Process.run('ffmpeg', [
      '-y',
      '-hide_banner',
      '-f',
      'lavfi',
      '-i',
      'color=c=0x224466:s=160x90:d=1.2:r=30',
      '-framerate',
      '30',
      '-f',
      'rawvideo',
      '-pix_fmt',
      'rgba',
      '-s',
      '80x40',
      '-i',
      rgba.path,
      '-filter_complex',
      graph,
      '-map',
      '[stamp_shake]',
      '-frames:v',
      '36',
      '-pix_fmt',
      'yuv420p',
      out.path,
    ]);
    expect(run.exitCode, 0, reason: run.stderr.toString());
    expect(await out.exists(), isTrue);

    Future<List<int>> rgbAt(String ss) async {
      final raw = File('${dir.path}/$ss.rgb');
      final shot = await Process.run('ffmpeg', [
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-ss',
        ss,
        '-i',
        out.path,
        '-frames:v',
        '1',
        '-f',
        'rawvideo',
        '-pix_fmt',
        'rgb24',
        raw.path,
      ]);
      expect(shot.exitCode, 0, reason: shot.stderr.toString());
      return raw.readAsBytes();
    }

    List<int> px(List<int> data, int x, int y) {
      final i = (y * 160 + x) * 3;
      return data.sublist(i, i + 3);
    }

    final mid = await rgbAt('0.35');
    final card = px(mid, 80, 40);
    expect(card[0], greaterThan(150));
    expect(card[1], lessThan(80));

    final gone = await rgbAt('1.05');
    final after = px(gone, 80, 40);
    expect(card[0] - after[0], greaterThan(60));
    dir.deleteSync(recursive: true);
  });
}
