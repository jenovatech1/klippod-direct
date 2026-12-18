import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_16kb/return_code.dart';
import 'package:path_provider/path_provider.dart';

const studios = {
  'Aurora': [Color(0xff12bca1), Color(0xff071529)],
  'Cobalt': [Color(0xff8870ff), Color(0xff10105d)],
  'Sunset': [Color(0xffffc36d), Color(0xff9e275c)],
  'Green': [Color(0xff00ff00), Color(0xff00ff00)],
};
Future<void> paintPng(
  File file,
  int w,
  int h,
  void Function(Canvas, Rect) draw,
) async {
  final rec = ui.PictureRecorder();
  draw(Canvas(rec), Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
  final pic = rec.endRecording();
  final img = await pic.toImage(w, h);
  pic.dispose();
  try {
    await file.writeAsBytes(
      (await img.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List(),
    );
  } finally {
    img.dispose();
  }
}

Future<void> poster(File source, String title, Color accent, File out) async {
  final codec = await ui.instantiateImageCodec(await source.readAsBytes());
  final img = (await codec.getNextFrame()).image;
  codec.dispose();
  try {
    await paintPng(out, 1080, 1920, (c, r) {
      paintImage(canvas: c, rect: r, image: img, fit: BoxFit.cover);
      c.drawRect(
        r,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.black87],
            stops: [.36, .94],
          ).createShader(r),
      );
      if (title.trim().isEmpty) return;
      final t = TextPainter(
        textDirection: TextDirection.ltr,
        maxLines: 5,
        ellipsis: '…',
        text: TextSpan(
          text: title.trim(),
          style: const TextStyle(
            fontWeight: FontWeight.w900,
            color: Colors.white,
            fontSize: 96,
            height: 1.07,
          ),
        ),
      )..layout(maxWidth: 920);
      c.drawRect(
        Rect.fromLTWH(80, 1550 - t.height, 160, 18),
        Paint()..color = accent,
      );
      t.paint(c, Offset(80, 1610 - t.height));
      t.dispose();
    });
  } finally {
    img.dispose();
  }
}

Future<void> ff(List<String> args) async {
  final session = await FFmpegKit.executeWithArguments([
    '-y',
    '-v',
    'error',
    ...args,
  ]);
  if (!ReturnCode.isSuccess(await session.getReturnCode()))
    throw const FormatException(
      'Video gagal diproses. Cek file dan ruang penyimpanan.',
    );
}

Future<Directory> studioTemp() async =>
    (await getTemporaryDirectory()).createTemp('portrait');
const _channel = MethodChannel('klippod/portrait');
Future<void> replaceScene(
  String source,
  File out,
  int w,
  int h,
  String style,
  bool preview,
  void Function(String) status,
) async {
  final dir = await studioTemp();
  try {
    final bg = File('${dir.path}/bg.png');
    await paintPng(
      bg,
      540,
      960,
      (c, r) => c.drawRect(
        r,
        Paint()
          ..shader = RadialGradient(
            colors: studios[style]!,
            center: const Alignment(-.3, -.36),
            radius: 1.15,
          ).createShader(r),
      ),
    );
    status('Membaca frame…');
    final rgb = File('${dir.path}/frames.rgb');
    await ff([
      '-i',
      source,
      '-an',
      '-vf',
      preview ? 'scale=192:192' : 'fps=12,scale=192:192',
      '-pix_fmt',
      'rgb24',
      '-f',
      'rawvideo',
      '-frames:v',
      preview ? '1' : '2160',
      rgb.path,
    ]);
    await runPortraitMask(rgb, status);
    status('Menggabungkan latar…');
    final graph =
        '[1:v]scale=$w:$h:flags=bilinear,format=gray[m];[0:v]format=rgba[v];[v][m]alphamerge[fg];[2:v]scale=$w:$h,format=rgba[bg];[fg]split[person][clock];[clock][bg]overlay=format=auto[base];[base][person]overlay=format=auto,format=yuv420p[out]';
    await ff([
      '-filter_complex_threads',
      '1',
      '-i',
      source,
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
      '-i',
      bg.path,
      '-filter_complex',
      graph,
      '-map',
      '[out]',
      if (preview) ...[
        '-frames:v',
        '1',
      ] else ...[
        '-map',
        '0:a?',
        '-c:a',
        'aac',
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '19',
        '-threads',
        '3',
      ],
      out.path,
    ]);
  } finally {
    await dir.delete(recursive: true);
  }
}

Future<void> runPortraitMask(File rgb, void Function(String) status) async {
  try {
    _channel.setMethodCallHandler((call) async {
      status(
        'Memisahkan orang · ${((call.arguments as double) * 100).round()}%',
      );
    });
    await _channel.invokeMethod('mask', {'source': rgb.path});
    await rgb.delete();
  } finally {
    _channel.setMethodCallHandler(null);
  }
}
