import 'dart:io';
import 'package:http/http.dart' as http;
import 'stock_media_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'depth_moments.dart';
import 'portrait.dart';

Future<void> depthTitle(File file, String asset, String word) async {
  await paintPng(file, 540, 222, (c, r) {
    if (word.isEmpty) return;
    final cobalt = asset == 'cobalt', solar = asset == 'solar';
    if (cobalt) {
      c.translate(0, 18);
      c.rotate(-.065);
    }
    final accent = Paint()
      ..color = solar ? const Color(0xffffd37d) : const Color(0xffc7ff46);
    if (cobalt) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(17, 34, 506, 149),
          const Radius.circular(10),
        ),
        accent,
      );
    } else if (!solar) {
      c.drawRect(const Rect.fromLTWH(24, 187, 492, 5), accent);
      for (int i = 0; i < 8; i++) {
        c.drawRect(Rect.fromLTWH(24 + i * 10, 23, 5, 15), accent);
      }
    } else {
      c.drawCircle(const Offset(270, 31), 6, accent);
      c.drawRect(const Rect.fromLTWH(120, 30, 126, 2), accent);
      c.drawRect(const Rect.fromLTWH(294, 30, 126, 2), accent);
    }
    final text = TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
      text: TextSpan(
        text: word,
        style: TextStyle(
          fontSize: 120,
          fontWeight: FontWeight.w900,
          letterSpacing: -3,
          height: 1,
          color: cobalt
              ? const Color(0xff101857)
              : solar
              ? const Color(0xffffe8b8)
              : const Color(0xfffcfff1),
          shadows: cobalt
              ? null
              : const [
                  Shadow(
                    blurRadius: 10,
                    offset: Offset(0, 4),
                    color: Colors.black54,
                  ),
                ],
        ),
      ),
    )..layout();
    final scale = ((cobalt ? 480 : 496) / text.width).clamp(.01, 1.7);
    c.translate((540 - text.width * scale) / 2, 37);
    c.scale(scale, 1.14);
    text.paint(c, Offset.zero);
    text.dispose();
  });
}

class DepthPass {
  final int input, w, h;
  final String asset;
  final List<DepthMoment> moments;
  late String maskGraph;
  final double backdropStart, backdropDuration;
  final String? stockQuery;
  final ({String pexels, String pixabay})? stockKeys;
  DepthPass(
    this.input,
    this.w,
    this.h,
    this.asset,
    this.moments, {
    this.backdropStart = 0,
    this.backdropDuration = 3,
    this.stockQuery,
    this.stockKeys,
  });

  Future<File?> _background(Directory dir, void Function(String) status) async {
    final keys = stockKeys, query = stockQuery;
    if (query == null ||
        keys == null ||
        (keys.pexels.trim().isEmpty && keys.pixabay.trim().isEmpty))
      return null;
    final client = http.Client();
    try {
      status('Raymond Cut · mencari B-roll sesuai topik…');
      final results = await StockMediaService(client: client)
          .searchMedia(
            pexelsKey: keys.pexels,
            pixabayKey: keys.pixabay,
            query: query,
            type: PexelsMediaType.video,
            perPage: 6,
          )
          .timeout(const Duration(seconds: 12));
      final video = results
          .where(
            (v) =>
                v.isVideo &&
                (v.durationSec <= 0 || v.durationSec >= 2.5) &&
                StockMediaService.downloadProvider(v.downloadUrl) != null,
          )
          .firstOrNull;
      if (video == null) return null;
      final request = http.Request('GET', Uri.parse(video.downloadUrl))
        ..followRedirects = false;
      request.headers['Referer'] = StockMediaService.refererFor(video.provider);
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 12));
      const maxBytes = 18000000;
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > maxBytes)
        return null;
      final raw = File('${dir.path}/ray-source.mp4'),
          out = File('${dir.path}/ray-bg.mp4');
      final sink = raw.openWrite();
      var size = 0;
      try {
        await sink.addStream(
          response.stream.timeout(const Duration(seconds: 12)).map((chunk) {
            size += chunk.length;
            if (size > maxBytes)
              throw const FormatException('B-roll terlalu besar');
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      if (size < 80000) return null;
      await ff([
        '-protocol_whitelist',
        'file',
        '-i',
        raw.path,
        '-t',
        backdropDuration.toStringAsFixed(3),
        '-an',
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-pix_fmt',
        'yuv420p',
        out.path,
      ]);
      return await out.length() > 1000 ? out : null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  // Keep only the selected frames for segmentation. Restore their timestamps
  // when reading the packed mask so inference doesn't run between accents.
  String append(List<String> parts, String current) {
    final enable = moments
        .map((m) => 'gte(t,${m.start})*lt(t,${m.end})')
        .join('+');
    final select = <String>['eq(n,0)'];
    final gaps = <String>['N'];
    var prior = 0, count = 1;
    for (final m in moments) {
      final from = m.first > 1 ? m.first - 1 : 1;
      select.add('between(n,$from,${m.last})');
      final gap = from - prior - 1;
      if (gap > 0) gaps.add('gte(N,$count)*$gap');
      count += m.last - from + 1;
      prior = m.last;
    }
    maskGraph = [
      ...parts,
      "${current}fps=12,select='${select.join('+')}',setpts=N/(12*TB),scale=192:192[small]",
    ].join(';');
    if (asset == 'raymond') {
      maskGraph = [
        ...parts,
        '${current}trim=start=$backdropStart:duration=$backdropDuration,setpts=PTS-STARTPTS,fps=12,scale=192:192[small]',
      ].join(';');
      parts.addAll([
        '[$input:v]scale=$w:$h:flags=bilinear,format=gray,boxblur=3:1[r_mask]',
        '${current}split[r_main][r_src]',
        '[r_src]trim=start=$backdropStart:duration=$backdropDuration,setpts=PTS-STARTPTS,format=rgba[r_rgb]',
        '[r_rgb][r_mask]alphamerge[r_person]',
        '[${input + 1}:v]trim=duration=$backdropDuration,setpts=PTS-STARTPTS,scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h,setsar=1,eq=brightness=-0.11:saturation=0.84,vignette=PI/5[r_bg]',
        '[r_bg][r_person]overlay,format=rgba,fade=t=in:st=0:d=0.16:alpha=1,fade=t=out:st=${(backdropDuration - .24).clamp(0.0, backdropDuration)}:d=0.24:alpha=1,setpts=PTS-STARTPTS+$backdropStart/TB[r_open]',
        '[r_main][r_open]overlay=eof_action=pass,format=yuv420p[depth]',
      ]);
      return '[depth]';
    }
    if (asset == 'midnight') {
      // Only the three-second intro needs a foreground mask.
      maskGraph = [
        ...parts,
        '${current}trim=duration=3,fps=12,scale=192:192[small]',
      ].join(';');
      parts.addAll([
        '[$input:v]scale=$w:$h:flags=bilinear,format=gray,boxblur=3:1[m_mask]',
        '${current}split=3[m_main][m_src][m_bgsrc]',
        '[m_src]trim=duration=3,format=rgba[m_rgb]',
        '[m_rgb][m_mask]alphamerge,scale=${(w * .57).round() * 2}:-2[m_person]',
        '[m_bgsrc]trim=duration=3,hue=s=0,boxblur=18:2,eq=contrast=1.25:brightness=-0.12[m_bg]',
        "[m_bg][m_person]overlay=x='-0.35*W*(1-0.8*pow(max(0,1-t/0.38),3))':y=-0.048*H,format=rgba,fade=t=out:st=2.77:d=0.23:alpha=1[m_open]",
        '[m_main][m_open]overlay=eof_action=pass,format=yuv420p[depth]',
      ]);
      return '[depth]';
    }
    final switching = <String>['0'];
    for (int i = 1; i < moments.length; i++) {
      switching.add(
        'gte(N,$i)*${moments[i].first - (i == 1 ? 0 : moments[i - 1].first)}',
      );
    }
    final local = moments
        .map((m) => 'gte(t,${m.start})*lt(t,${m.end})*(t-${m.start})')
        .join('+');
    final ease = 'pow(max(0,1-($local)/0.19),3)';
    final typeMotion = asset == 'cobalt'
        ? "x='-w*$ease':y='H*0.02'"
        : "x=0:y='H*0.018-h*$ease'";
    parts.addAll([
      "[$input:v]setpts='${gaps.join('+')}',scale=$w:$h:flags=bilinear,format=gray[dmask]",
      '${current}split[doriginal][dsrc]',
      '[dsrc]format=rgba[dcolor]',
      '[dcolor][dmask]alphamerge[dperson]',
      '[${input + 1}:v]scale=$w:$h,setsar=1,format=yuv420p[dplate]',
      "[doriginal][dplate]overlay=shortest=1:enable='$enable'[dbase]",
      "[${input + 2}:v]settb=1/12,setpts='${switching.join('+')}',scale=$w:-2,format=rgba[dtype]",
      "[dbase][dtype]overlay=$typeMotion:enable='$enable'[dtitled]",
      "[dtitled][dperson]overlay=y=${asset == 'solar' ? 'H*0.105' : 'H*0.13'}:enable='$enable',format=yuv420p[depth]",
    ]);
    return '[depth]';
  }

  Future<List<String>> prepare(
    Directory dir,
    List<String> source,
    void Function(String) status,
  ) async {
    final rgb = File('${dir.path}/frames.rgb');
    status('Menyiapkan ${moments.length} sorotan…');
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
    final maskInput = [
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
    ];
    if (asset == 'midnight') return maskInput;
    if (asset == 'raymond') {
      var plate = await _background(dir, status);
      if (plate == null) {
        status('Raymond Cut · memakai grid bawaan');
        final data = await rootBundle.load('assets/html_motion/grid.mp4');
        plate = await File('${dir.path}/grid.mp4').writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      }
      return [...maskInput, '-stream_loop', '-1', '-i', plate.path];
    }
    final plate = File('${dir.path}/$asset.mp4');
    final data = await rootBundle.load('assets/html_motion/$asset.mp4');
    await plate.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    for (var i = 0; i < moments.length; i++) {
      await depthTitle(
        File('${dir.path}/title${i.toString().padLeft(2, '0')}.png'),
        asset,
        moments[i].label,
      );
    }
    return [
      ...maskInput,
      '-stream_loop',
      '-1',
      '-i',
      plate.path,
      '-framerate',
      '12',
      '-start_number',
      '0',
      '-i',
      '${dir.path}/title%02d.png',
    ];
  }
}
