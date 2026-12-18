import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'portrait.dart';

String depthHeadline(String text, String asset) {
  final words = text
      .toUpperCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N} ]', unicode: true), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.length >= 3)
      .take(2)
      .toList();
  if (words.isEmpty) return asset == 'grid' ? 'ON AIR' : 'SPOTLIGHT';
  return words.join(' ').length <= 12 ? words.join(' ') : words.first;
}

Future<void> depthTitle(File file, String asset, String title) async {
  final word = depthHeadline(title, asset);
  await paintPng(file, 540, 220, (c, r) {
    final text = TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
      text: TextSpan(
        text: word,
        style: const TextStyle(
          fontSize: 120,
          fontWeight: FontWeight.w900,
          letterSpacing: -4,
          height: 1,
          color: Color(0xfffffbed),
        ),
      ),
    )..layout();
    final scale = (500 / text.width).clamp(.01, 1.8);
    c.save();
    c.translate((540 - text.width * scale) / 2, 48);
    c.scale(scale, 1.16);
    text.paint(c, Offset.zero);
    c.restore();
    text.dispose();
    if (asset == 'grid') {
      final ink = Paint()..color = const Color(0xffc7ff46);
      c.drawRect(const Rect.fromLTWH(24, 190, 492, 4), ink);
      for (int i = 0; i < 8; i++) {
        c.drawRect(Rect.fromLTWH(24 + i * 10, 24, 5, 15), ink);
      }
    }
  });
}

class DepthPass {
  final int input, w, h;
  final String asset;
  late String maskGraph;
  DepthPass(this.input, this.w, this.h, this.asset);
  String append(List<String> parts, String current) {
    maskGraph = [...parts, '${current}fps=12,scale=192:192[small]'].join(';');
    parts.addAll([
      '[$input:v]scale=$w:$h:flags=bilinear,format=gray[dmask]',
      '${current}format=rgba[dsrc]',
      '[dsrc][dmask]alphamerge,split[dperson][dclock]',
      '[${input + 1}:v]scale=$w:$h,setsar=1,format=rgba[dplate]',
      '[dclock][dplate]overlay=shortest=1:format=auto[dbase]',
      if (asset != 'solar') ...[
        '[${input + 2}:v]scale=$w:-2,format=rgba[dtype]',
        "[dbase][dtype]overlay=x=0:y='H*(0.015+0.009*sin(PI*t/3))-h*pow(max(0,1-t/0.45),3)':format=auto[dtitled]",
      ],
      (asset == 'solar' ? '[dbase]' : '[dtitled]') +
          "[dperson]overlay=y=${asset == 'solar' ? '0' : 'H*0.13'}:format=auto,format=yuv420p[depth]",
    ]);
    return '[depth]';
  }

  Future<List<String>> prepare(
    Directory dir,
    List<String> source,
    String title,
    void Function(String) status,
  ) async {
    final rgb = File('${dir.path}/frames.rgb');
    status('Membaca siluet…');
    await ff([
      ...source,
      '-an',
      '-filter_complex',
      maskGraph,
      '-map',
      '[small]',
      '-pix_fmt',
      'rgb24',
      '-f',
      'rawvideo',
      '-frames:v',
      '2160',
      rgb.path,
    ]);
    await runPortraitMask(rgb, status);
    final plate = File('${dir.path}/$asset.mp4');
    final data = await rootBundle.load('assets/html_motion/$asset.mp4');
    await plate.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    final png = File('${dir.path}/heading.png');
    if (asset != 'solar') await depthTitle(png, asset, title);
    return [
      '-f',
      'rawvideo',
      '-pixel_format',
      'gray',
      '-video_size',
      '192x192',
      '-framerate',
      '12',
      '-i',
      '${dir.path}/mask.gray',
      '-stream_loop',
      '-1',
      '-i',
      plate.path,
      if (asset != 'solar') ...['-i', png.path],
    ];
  }
}
