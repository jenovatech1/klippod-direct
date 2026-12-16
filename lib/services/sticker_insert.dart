import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class StickerHit {
  final String emoji;
  final double appearAt;
  final double end;
  final double nx;
  final double ny;

  const StickerHit({
    required this.emoji,
    required this.appearAt,
    required this.end,
    required this.nx,
    required this.ny,
  });
}

final _keywordEmoji = <({RegExp re, List<String> emojis})>[
  (re: RegExp(r'nasi\s*goreng|fried\s*rice', caseSensitive: false), emojis: ['🍜', '🍳']),
  (re: RegExp(r'\bnasi\b|\brice\b', caseSensitive: false), emojis: ['🍚']),
  (re: RegExp(r'investasi|investment|invest', caseSensitive: false), emojis: ['📈', '💼']),
  (re: RegExp(r'crypto|bitcoin|ethereum', caseSensitive: false), emojis: ['🪙', '🚀']),
  (re: RegExp(r'uang|money|cuan|gaji|dollar|rupiah|miliar|juta', caseSensitive: false), emojis: ['💰', '💸']),
  (re: RegExp(r'makan|food|lapar', caseSensitive: false), emojis: ['🍔', '😋']),
  (re: RegExp(r'olahraga|sport|gym', caseSensitive: false), emojis: ['⚽', '💪']),
  (re: RegExp(r'sekolah|kuliah|belajar', caseSensitive: false), emojis: ['📚', '🧠']),
  (re: RegExp(r'cinta|pacar|nikah', caseSensitive: false), emojis: ['❤️']),
  (re: RegExp(r'kerja|kantor|job', caseSensitive: false), emojis: ['💻']),
  (re: RegExp(r'bahaya|rugi|jangan|bodong', caseSensitive: false), emojis: ['⚠️']),
  (re: RegExp(r'sukses|kaya|profit', caseSensitive: false), emojis: ['🏆']),
  (re: RegExp(r'waktu|jam|deadline', caseSensitive: false), emojis: ['⏰']),
  (re: RegExp(r'hp|gadget|iphone|android', caseSensitive: false), emojis: ['📱']),
  (re: RegExp(r'youtube|tiktok|instagram|medsos', caseSensitive: false), emojis: ['🎬']),
];

const _layouts = [
  [
    (nx: 0.13, ny: 0.11),
    (nx: 0.87, ny: 0.11),
    (nx: 0.13, ny: 0.84),
    (nx: 0.87, ny: 0.84),
  ],
  [
    (nx: 0.87, ny: 0.10),
    (nx: 0.13, ny: 0.10),
    (nx: 0.87, ny: 0.86),
    (nx: 0.13, ny: 0.86),
  ],
];

const _fallbackEmojis = ['🔥', '✨', '💥', '😂'];

List<StickerHit> planStickers({
  required double durationSec,
  required List<({double start, double end, String text})> segments,
}) {
  if (durationSec < 4) return const [];
  final windows = _stickerWindows(durationSec);
  final used = <String>{};
  final hits = <StickerHit>[];
  final layout = _layouts[durationSec.round() % _layouts.length];
  var slot = 0;
  for (final w in windows) {
    final emojis = <({String emoji, double at})>[];
    for (final seg in segments) {
      if (seg.end <= w.start || seg.start >= w.end) continue;
      for (final e in _emojisFromText(seg.text)) {
        if (used.contains(e)) continue;
        emojis.add((emoji: e, at: math.max(w.start, seg.start)));
        used.add(e);
        if (emojis.length >= 2) break;
      }
      if (emojis.length >= 2) break;
    }
    if (emojis.isEmpty) {
      final fallback = _fallbackEmojis[slot % _fallbackEmojis.length];
      if (!used.contains(fallback)) {
        emojis.add((emoji: fallback, at: w.start));
        used.add(fallback);
      }
    }
    for (final item in emojis) {
      final pos = layout[slot % layout.length];
      hits.add(
        StickerHit(
          emoji: item.emoji,
          appearAt: item.at,
          end: math.min(durationSec - 0.1, item.at + 2.4),
          nx: pos.nx,
          ny: pos.ny,
        ),
      );
      slot++;
    }
  }
  return hits.take(6).toList();
}

List<({double start, double end})> _stickerWindows(double durationSec) {
  final hold = math.min(10.0, math.max(7.0, durationSec * 0.16));
  ({double start, double end}) clampWin(double start, double end) {
    final s = math.max(0.8, start);
    final e = math.min(durationSec - 0.25, math.max(s + 6, end));
    return (start: s, end: e);
  }

  if (durationSec < 22) {
    final a0 = math.min(4.0, durationSec * 0.12);
    return [clampWin(a0, a0 + hold)];
  }
  if (durationSec < 42) {
    final a0 = math.min(5.0, durationSec * 0.12);
    final b0 = math.max(durationSec - hold - 0.4, durationSec * 0.62);
    return [clampWin(a0, a0 + hold), clampWin(b0, b0 + hold)];
  }
  final s = durationSec / 60;
  return [
    clampWin(5 * s, 5 * s + hold),
    clampWin(35 * s, 35 * s + hold),
    clampWin(
      math.min(durationSec - hold - 0.35, 50 * s),
      math.min(durationSec - 0.25, 50 * s + hold),
    ),
  ];
}

List<String> _emojisFromText(String text) {
  final found = <String>[];
  for (final row in _keywordEmoji) {
    if (!row.re.hasMatch(text)) continue;
    for (final e in row.emojis) {
      if (!found.contains(e)) found.add(e);
    }
    if (found.length >= 3) break;
  }
  return found;
}

String _emojiToHex(String emoji) {
  final cps = <String>[];
  for (final ch in emoji.runes) {
    if (ch == 0xfe0f) continue;
    cps.add(ch.toRadixString(16));
  }
  return cps.join('-');
}

class StickerService {
  Future<File> applyStickers({
    required File source,
    required List<StickerHit> stickers,
    required int width,
    required int height,
    void Function(double progress, String label)? onProgress,
  }) async {
    if (stickers.isEmpty) return source;
    final total = stickers.length;
    onProgress?.call(0.05, 'Sticker: 0/$total diunduh…');
    final dir = await getTemporaryDirectory();
    final assets = <_StickerRaw>[];
    for (var i = 0; i < stickers.length; i++) {
      onProgress?.call(
        0.08 + 0.37 * (i / total),
        'Sticker: unduh ${i + 1}/$total…',
      );
      final dur = math.max(0.8, stickers[i].end - stickers[i].appearAt);
      assets.add(
        await _renderEmojiRaw(
          stickers[i].emoji,
          Directory(dir.path),
          size: math.max(96, (width * 0.16).round()),
          durationSec: dur,
        ),
      );
    }

    onProgress?.call(0.5, 'Sticker: overlay $total/$total…');
    final out = File(
      '${dir.path}/klippod_sticker_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    const fps = 8;
    final args = <String>['-y', '-hide_banner', '-loglevel', 'error', '-i', source.path];
    for (final a in assets) {
      args.addAll([
        '-f',
        'rawvideo',
        '-pix_fmt',
        'rgba',
        '-s',
        '${a.width}x${a.height}',
        '-r',
        '$fps',
        '-i',
        a.file.path,
      ]);
    }
    final filters = <String>[];
    var last = '[0:v]';
    for (var i = 0; i < stickers.length; i++) {
      final s = stickers[i];
      final a = assets[i];
      final x = ((s.nx * width) - a.width / 2).round().clamp(0, width - a.width);
      final y = ((s.ny * height) - a.height / 2).round().clamp(
        0,
        height - a.height,
      );
      final t0 = s.appearAt.toStringAsFixed(2);
      final t1 = s.end.toStringAsFixed(2);
      final shifted = '[sk$i]';
      final outL = i == stickers.length - 1 ? '[vout]' : '[st$i]';
      filters.add('[${i + 1}:v]setpts=PTS+$t0/TB$shifted');
      filters.add(
        '$last$shifted overlay=$x:$y:enable=\'between(t,$t0,$t1)\':eof_action=pass$outL',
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
    onProgress?.call(0.72, 'Sticker: render $total/$total…');
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    for (final a in assets) {
      try {
        if (await a.file.exists()) await a.file.delete();
      } catch (_) {}
    }
    if (rc == null || !rc.isValueSuccess() || !await out.exists()) {
      return source;
    }
    onProgress?.call(1, 'Sticker selesai');
    return out;
  }

  Future<_StickerRaw> _renderEmojiRaw(
    String emoji,
    Directory dir, {
    required int size,
    required double durationSec,
  }) async {
    const fps = 8;
    final frames = math.max(8, (durationSec * fps).round());
    final rgba = await _emojiRgba(emoji, size);
    final file = File(
      '${dir.path}/sticker_${emoji.hashCode}_${DateTime.now().microsecondsSinceEpoch}.rgba',
    );
    final sink = file.openWrite();
    for (var i = 0; i < frames; i++) {
      sink.add(rgba);
    }
    await sink.close();
    return _StickerRaw(file: file, width: size, height: size);
  }

  Future<List<int>> _emojiRgba(String emoji, int size) async {
    final hex = _emojiToHex(emoji);
    try {
      final uri = Uri.parse(
        'https://cdnjs.cloudflare.com/ajax/libs/twemoji/14.0.2/72x72/$hex.png',
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode >= 200 && res.statusCode < 300 && res.bodyBytes.length > 80) {
        final codec = await ui.instantiateImageCodec(
          res.bodyBytes,
          targetWidth: size,
          targetHeight: size,
        );
        final frame = await codec.getNextFrame();
        final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
        frame.image.dispose();
        if (data != null) return data.buffer.asUint8List();
      }
    } catch (_) {}
    return _paintFallback(emoji, size);
  }

  Future<List<int>> _paintFallback(String emoji, int size) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()));
    canvas.drawCircle(
      Offset(size / 2, size / 2),
      size * 0.46,
      Paint()..color = const Color(0xFFFFC857),
    );
    final painter = TextPainter(
      text: TextSpan(
        text: emoji,
        style: TextStyle(fontSize: size * 0.62, height: 1),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: size.toDouble());
    painter.paint(
      canvas,
      Offset((size - painter.width) / 2, (size - painter.height) / 2),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(size, size);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (data == null) throw Exception('Gagal render sticker');
    return data.buffer.asUint8List();
  }
}

class _StickerRaw {
  final File file;
  final int width;
  final int height;
  const _StickerRaw({
    required this.file,
    required this.width,
    required this.height,
  });
}
