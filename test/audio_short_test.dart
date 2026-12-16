import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/audio_short_service.dart';

void main() {
  test('constants match desktop', () {
    expect(kAudioShortMaxSec, 180);
    expect(kAudioShortMinClipSec, 5);
  });

  test('clampAudioShortRange caps at 180s and min 5s', () {
    var r = clampAudioShortRange(600, 0, 600);
    expect(r.end - r.start, 180);
    r = clampAudioShortRange(600, 100, 101);
    expect(r.end - r.start, 5);
    r = clampAudioShortRange(60, 50, 200);
    expect(r.end, 60);
    expect(r.end - r.start, greaterThanOrEqualTo(5));
    r = clampAudioShortRange(3, 0, 3);
    expect(r.start, 0);
    expect(r.end, 5);
  });

  test('prepare clamp matches route', () {
    final r = clampAudioShortPrepareRange(3, 0, 3);
    expect(r.clipSec, 5);
    final d = defaultAudioShortRange(1000);
    expect(d.end, 180);
  });

  test('detect kind', () {
    expect(detectAudioShortMediaKind('a.mp3'), AudioShortMediaKind.audio);
    expect(detectAudioShortMediaKind('a.MP4'), AudioShortMediaKind.video);
    expect(formatAudioShortDur(125), '2:05');
  });
}
