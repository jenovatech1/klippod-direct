import 'dart:math' as math;

/// Port 1:1 dari desktop `src/lib/rounded-video.ts`.

class RoundedVideoSpec {
  final double width;
  final double radius;
  const RoundedVideoSpec({required this.width, required this.radius});
}

/// Shared card geometry for template previews and rendered video.
const kRoundedVideo = RoundedVideoSpec(width: .9, radius: .045);

const int kDefaultBackgroundBlur = 50;

int normalizeBackgroundBlur(num? value) {
  if (value == null || !value.isFinite) return kDefaultBackgroundBlur;
  return math.max(0, math.min(100, value)).round();
}

int _jsRound(double v) => (v + 0.5).floor();

/// Filter kartu rounded; [background] `black` atau `blur`.
/// Untuk `blur`, hasilnya berupa graph (mengandung `;` + label) yang harus
/// dipakai sebagai `[in]...[out]` di filter_complex.
String roundedVideoFilter(
  int width,
  int height, {
  String background = 'black',
  String tag = 'rounded',
  int blurStrength = kDefaultBackgroundBlur,
}) {
  final box = _jsRound(width * kRoundedVideo.width / 2) * 2;
  final radius = _jsRound(width * kRoundedVideo.radius);
  // The corner shape is fixed: calculate it once, not per pixel on every frame.
  final corners = <String>[];
  final blur = background == 'blur';
  for (var y = 0; y < radius; y++) {
    final dy = math.max((y - (box - 1) / 2).abs() - (box / 2 - radius), 0.0);
    var inset = 0;
    while (inset < radius) {
      final dx = math.max(
        (inset - (box - 1) / 2).abs() - (box / 2 - radius),
        0.0,
      );
      if (dx * dx + dy * dy <= radius * radius) break;
      inset++;
    }
    if (inset == 0) continue;
    for (final row in [y, box - 1 - y]) {
      for (final x in [0, box - inset]) {
        corners.add(
          'drawbox=x=$x:y=$row:w=$inset:h=1:color=${blur ? 'black@0' : 'black'}:t=fill${blur ? ':replace=1' : ''}',
        );
      }
    }
  }
  if (blur) {
    final blurRadius = _jsRound(normalizeBackgroundBlur(blurStrength) * .4);
    return 'split[${tag}bg][${tag}fg];'
        '[${tag}bg]scale=$width:$height:force_original_aspect_ratio=increase,crop=$width:$height,boxblur=$blurRadius:2[${tag}back];'
        '[${tag}fg]scale=$box:$box,format=rgba,${corners.join(',')}[${tag}front];'
        '[${tag}back][${tag}front]overlay=(W-w)/2:(H-h)/2:format=auto,setsar=1,format=yuv420p';
  }
  return [
    'scale=$box:$box',
    'format=yuv444p',
    ...corners,
    'pad=$width:$height:(ow-iw)/2:(oh-ih)/2:black',
    'setsar=1',
    'format=yuv420p',
  ].join(',');
}

/// Apakah filter hasil [roundedVideoFilter] berupa graph multi-chain.
bool roundedVideoFilterIsGraph(String background) => background == 'blur';
