import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/broll_models.dart';

enum PackKind { ring, bars, blocks, pulse, number, arrow }

class PackAnimDef {
  final String id;
  final String name;
  final PackKind kind;
  final List<String> hints;
  final Color accent;

  const PackAnimDef({
    required this.id,
    required this.name,
    required this.kind,
    required this.hints,
    required this.accent,
  });
}

const kBuiltinPackAnims = <PackAnimDef>[
  PackAnimDef(
    id: 'pack-ring',
    name: 'Ring',
    kind: PackKind.ring,
    hints: ['progress', 'persen', 'target', 'goal', 'naik'],
    accent: Color(0xFF00D4B8),
  ),
  PackAnimDef(
    id: 'pack-bars',
    name: 'Bars',
    kind: PackKind.bars,
    hints: ['uang', 'cuan', 'invest', 'harga', 'chart', 'naik', 'turun', 'saham'],
    accent: Color(0xFF7CFFB2),
  ),
  PackAnimDef(
    id: 'pack-blocks',
    name: 'Blocks',
    kind: PackKind.blocks,
    hints: ['tahun', 'waktu', 'hidup', 'sisa', 'hari', 'minggu'],
    accent: Color(0xFFFFC857),
  ),
  PackAnimDef(
    id: 'pack-pulse',
    name: 'Pulse',
    kind: PackKind.pulse,
    hints: ['sehat', 'jantung', 'energi', 'tidur', 'stres', 'olahraga'],
    accent: Color(0xFFFF6B8A),
  ),
  PackAnimDef(
    id: 'pack-number',
    name: 'Number',
    kind: PackKind.number,
    hints: ['angka', 'persen', 'juta', 'miliar', 'rp', '%', 'kali'],
    accent: Color(0xFFFFFFFF),
  ),
  PackAnimDef(
    id: 'pack-arrow',
    name: 'Arrow',
    kind: PackKind.arrow,
    hints: ['tumbuh', 'naik', 'turun', 'level', 'growth', 'skala'],
    accent: Color(0xFF78A6FF),
  ),
];

class PackVisualSlot {
  final PackAnimDef pack;
  final double start;
  final double end;

  const PackVisualSlot({
    required this.pack,
    required this.start,
    required this.end,
  });
}

int scorePackForText(String spoken, PackAnimDef pack) {
  final t = spoken.toLowerCase();
  if (t.isEmpty) return 0;
  var score = 0;
  for (final hint in pack.hints) {
    if (t.contains(hint)) score += 10;
  }
  return score;
}

List<PackVisualSlot> planPackVisualSlots({
  required double durationSec,
  required List<({double start, double end, String text})> segments,
  int maxSlots = 2,
}) {
  if (durationSec < 18 || segments.isEmpty) return const [];
  final windows = <({double start, double end, String text})>[];
  final n = math.min(maxSlots, durationSec >= 45 ? 2 : 1);
  for (var i = 0; i < n; i++) {
    final t0 = durationSec * (0.22 + i * 0.38);
    final start = t0.clamp(3.0, durationSec - 5);
    final end = math.min(durationSec - 0.4, start + 3.4);
    final spoken = segments
        .where((s) => s.end >= start - 2 && s.start <= end + 2)
        .map((s) => s.text)
        .join(' ');
    windows.add((start: start, end: end, text: spoken));
  }

  final used = <String>{};
  final out = <PackVisualSlot>[];
  for (final w in windows) {
    PackAnimDef? best;
    var bestScore = -1;
    for (final pack in kBuiltinPackAnims) {
      if (used.contains(pack.id)) continue;
      final score = scorePackForText(w.text, pack);
      if (score > bestScore) {
        bestScore = score;
        best = pack;
      }
    }
    best ??= kBuiltinPackAnims[out.length % kBuiltinPackAnims.length];
    used.add(best.id);
    out.add(PackVisualSlot(pack: best, start: w.start, end: w.end));
  }
  return out;
}

class PackVisualService {
  Future<List<BrollItem>> prepareItems({
    required List<PackVisualSlot> slots,
    required int width,
    required int height,
    void Function(double progress, String label)? onProgress,
  }) async {
    final items = <BrollItem>[];
    for (var i = 0; i < slots.length; i++) {
      final slot = slots[i];
      onProgress?.call(
        (i / math.max(1, slots.length)) * 0.9,
        'Pack visual ${i + 1}/${slots.length}: ${slot.pack.name}',
      );
      final dur = (slot.end - slot.start).clamp(1.6, 4.0);
      final file = await _renderPackMp4(
        pack: slot.pack,
        durationSec: dur,
        width: width,
        height: height,
      );
      if (file == null) continue;
      items.add(
        BrollItem(
          id: 'pack-${slot.pack.id}-$i',
          mediaType: BrollMediaType.video,
          source: BrollSource.pack,
          localPath: file.path,
          startSeconds: slot.start,
          endSeconds: slot.end,
          label: slot.pack.name,
        ),
      );
    }
    onProgress?.call(1, 'Pack visual siap');
    return items;
  }

  /// Overlay grafik kecil di tengah-bawah — bukan cutaway full-screen.
  Future<File> applyToVideo({
    required File source,
    required List<BrollItem> items,
    required int width,
    required int height,
  }) async {
    if (items.isEmpty) return source;
    final dir = await getTemporaryDirectory();
    final out = File(
      '${dir.path}/klippod_pack_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    final args = <String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-i',
      source.path,
    ];
    for (final item in items) {
      args.addAll(['-i', item.localPath]);
    }
    final filters = <String>[];
    var last = '[0:v]';
    final pw = math.max(2, ((width * 0.42).round() ~/ 2) * 2);
    final ph = math.max(2, ((height * 0.28).round() ~/ 2) * 2);
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final t0 = item.startSeconds.toStringAsFixed(2);
      final scaled = '[pk$i]';
      filters.add(
        '[${i + 1}:v]setpts=PTS+$t0/TB,scale=$pw:$ph:force_original_aspect_ratio=decrease,setsar=1$scaled',
      );
      final t1 = item.endSeconds.toStringAsFixed(2);
      final outL = i == items.length - 1 ? '[vout]' : '[ps$i]';
      filters.add(
        '$last$scaled overlay=(W-w)/2:(H-h)*0.62:enable=\'between(t,$t0,$t1)\':eof_action=pass$outL',
      );
      last = outL;
    }
    args.addAll([
      '-filter_complex',
      filters.join(';'),
      '-map',
      '[vout]',
      '-map',
      '0:a?',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'copy',
      '-shortest',
      '-movflags',
      '+faststart',
      out.path,
    ]);
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess() || !await out.exists()) {
      return source;
    }
    return out;
  }

  Future<File?> _renderPackMp4({
    required PackAnimDef pack,
    required double durationSec,
    required int width,
    required int height,
  }) async {
    const fps = 16;
    final w = math.max(2, (((width * 0.42).round().clamp(320, 540)) ~/ 2) * 2);
    final h = math.max(2, (((height * 0.28).round().clamp(220, 420)) ~/ 2) * 2);
    final frames = math.max(16, (durationSec * fps).round());
    final dir = Directory(
      p.join(
        (await getTemporaryDirectory()).path,
        'pack_${pack.id}_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await dir.create(recursive: true);
    final rawFile = File(p.join(dir.path, 'frames.rgba'));
    try {
      final sink = rawFile.openWrite();
      for (var i = 0; i < frames; i++) {
        final t = i / math.max(1, frames - 1);
        sink.add(await _paintFrame(pack: pack, t: t, width: w, height: h));
      }
      await sink.close();
      final out = File(p.join(dir.path, 'pack.mp4'));
      final args = <String>[
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-f',
        'rawvideo',
        '-pix_fmt',
        'rgba',
        '-s',
        '${w}x$h',
        '-r',
        '$fps',
        '-i',
        rawFile.path,
        '-frames:v',
        '$frames',
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '23',
        '-pix_fmt',
        'yuv420p',
        '-an',
        '-movflags',
        '+faststart',
        out.path,
      ];
      final session = await FFmpegKit.executeWithArguments(args);
      final rc = await session.getReturnCode();
      try {
        if (await rawFile.exists()) await rawFile.delete();
      } catch (_) {}
      if (rc == null || !rc.isValueSuccess() || !await out.exists()) {
        return null;
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  Future<List<int>> _paintFrame({
    required PackAnimDef pack,
    required double t,
    required int width,
    required int height,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()));
    final card = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      const Radius.circular(28),
    );
    canvas.clipRRect(card);
    canvas.drawRRect(card, Paint()..color = const Color(0xE60B1220));
    final ease = Curves.easeOutCubic.transform(t.clamp(0.0, 1.0));
    final cx = width / 2;
    final cy = height * 0.48;
    final paint = Paint()
      ..color = pack.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;

    switch (pack.kind) {
      case PackKind.ring:
        canvas.drawCircle(
          Offset(cx, cy),
          width * 0.22,
          Paint()
            ..color = Colors.white12
            ..style = PaintingStyle.stroke
            ..strokeWidth = 10,
        );
        canvas.drawArc(
          Rect.fromCircle(center: Offset(cx, cy), radius: width * 0.22),
          -math.pi / 2,
          math.pi * 2 * (0.12 + 0.7 * ease),
          false,
          paint,
        );
        _label(canvas, '${((12 + 70 * ease).round())}%', cx, cy, 42);
      case PackKind.bars:
        final n = 5;
        final gap = width * 0.04;
        final barW = width * 0.08;
        final base = cy + height * 0.18;
        final originX = cx - (n * barW + (n - 1) * gap) / 2;
        for (var i = 0; i < n; i++) {
          final h = height * (0.08 + (0.08 + i * 0.04) * ease);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(originX + i * (barW + gap), base - h, barW, h),
              const Radius.circular(8),
            ),
            Paint()..color = pack.accent.withValues(alpha: 0.35 + i * 0.12),
          );
        }
      case PackKind.blocks:
        const cols = 8;
        const rows = 5;
        final cell = width * 0.07;
        final ox = cx - cols * cell / 2;
        final oy = cy - rows * cell / 2;
        final filled = (cols * rows * ease).round();
        var n = 0;
        for (var r = 0; r < rows; r++) {
          for (var c = 0; c < cols; c++) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromLTWH(ox + c * cell + 3, oy + r * cell + 3, cell - 6, cell - 6),
                const Radius.circular(4),
              ),
              Paint()
                ..color = n < filled
                    ? pack.accent
                    : Colors.white.withValues(alpha: 0.08),
            );
            n++;
          }
        }
      case PackKind.pulse:
        final r = width * (0.08 + 0.18 * (0.5 + 0.5 * math.sin(t * math.pi * 4)));
        canvas.drawCircle(
          Offset(cx, cy),
          r,
          Paint()
            ..color = pack.accent.withValues(alpha: 0.22)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(Offset(cx, cy), width * 0.08, Paint()..color = pack.accent);
      case PackKind.number:
        _label(canvas, '${(10 + 88 * ease).round()}', cx, cy, 72);
      case PackKind.arrow:
        final path = Path()
          ..moveTo(cx - width * 0.12, cy + height * 0.08)
          ..lineTo(cx, cy - height * 0.16 * ease)
          ..lineTo(cx + width * 0.12, cy + height * 0.08);
        canvas.drawPath(
          path,
          Paint()
            ..color = pack.accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 12
            ..strokeJoin = StrokeJoin.round,
        );
    }

    _label(canvas, pack.name.toUpperCase(), cx, height * 0.82, 22);
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (data == null) throw Exception('pack frame gagal');
    return data.buffer.asUint8List();
  }

  void _label(Canvas canvas, String text, double cx, double cy, double size) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: Colors.white,
          fontSize: size,
          fontWeight: FontWeight.w800,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));
  }
}
