import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/thread_models.dart';

const double kCarouselW = 1080;
const double kCarouselH = 1350;
const String _font = 'Montserrat';

Color _hex(String h, {Color fallback = Colors.white}) {
  var s = h.trim().replaceAll('#', '');
  if (s.length == 3) {
    s = s.split('').map((c) => '$c$c').join();
  }
  if (s.length == 6) s = 'FF$s';
  final v = int.tryParse(s, radix: 16);
  if (v == null) return fallback;
  return Color(v);
}

double _clampZoom(double v) => v.clamp(0.4, 3.0);
double _clampPan(double v) => v.clamp(-1.0, 1.0);

/// Muat gambar lokal atau URL http jadi ui.Image (null kalau gagal).
Future<ui.Image?> loadUiImage(String? path) async {
  if (path == null || path.isEmpty) return null;
  try {
    Uint8List bytes;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      final res = await http.get(Uri.parse(path)).timeout(
        const Duration(seconds: 12),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      bytes = res.bodyBytes;
      if (bytes.length < 800) return null;
    } else {
      final f = File(path);
      if (!await f.exists()) return null;
      bytes = await f.readAsBytes();
    }
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  } catch (_) {
    return null;
  }
}

bool isSquareCoverFit(String fit) => fit == 'containTop';

double slideCanvasHeight(CarouselSlideSpec slide) =>
    isSquareCoverFit(slide.imageFit) ? kCarouselW : kCarouselH;

double slideAspectRatio(CarouselSlideSpec slide) =>
    kCarouselW / slideCanvasHeight(slide);

TextStyle _montserrat({
  required FontWeight weight,
  required double size,
  required Color color,
}) {
  return TextStyle(
    fontFamily: _font,
    fontWeight: weight,
    fontSize: size,
    height: 1,
    color: color,
    letterSpacing: 0,
  );
}

/// Ukuran + posisi teks sama canvas HTML (top baseline, height ≈ fontSize).
TextPainter _layoutRun(String text, TextStyle style) {
  return TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    strutStyle: StrutStyle(
      fontFamily: style.fontFamily,
      fontWeight: style.fontWeight,
      fontSize: style.fontSize,
      height: 1,
      forceStrutHeight: true,
    ),
    textHeightBehavior: const TextHeightBehavior(
      applyHeightToFirstAscent: false,
      applyHeightToLastDescent: false,
    ),
  )..layout();
}

double _measure(String text, TextStyle style) {
  if (text.isEmpty) return 0;
  return _layoutRun(text, style).width;
}

void _fillText(
  Canvas canvas,
  String text,
  double x,
  double y,
  TextStyle style, {
  String baseline = 'top',
  String align = 'left',
}) {
  if (text.isEmpty) return;
  final tp = _layoutRun(text, style);
  var dx = x;
  if (align == 'center') dx = x - tp.width / 2;
  if (align == 'right') dx = x - tp.width;
  var dy = y;
  if (baseline == 'middle') dy = y - tp.height / 2;
  tp.paint(canvas, Offset(dx, dy));
}

void _roundRect(Canvas canvas, double x, double y, double w, double h, double r, Color color) {
  final radius = math.min(r, math.min(w / 2, h / 2));
  canvas.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(radius)),
    Paint()..color = color,
  );
}

/// Render satu slide — cover thread = 1080×1080, carousel = 1080×1350 (port desktop).
Future<Uint8List> renderCarouselSlide(
  CarouselSlideSpec slide, {
  ui.Image? image,
}) async {
  final isSquare = isSquareCoverFit(slide.imageFit);
  final cw = kCarouselW;
  final ch = isSquare ? kCarouselW : kCarouselH;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, cw, ch));
  final paint = Paint()..filterQuality = FilterQuality.medium;

  canvas.drawRect(
    Rect.fromLTWH(0, 0, cw, ch),
    Paint()..color = const Color(0xFF0A0A0C),
  );

  var imageBottom = 0.0;
  if (image != null) {
    if (isSquare) {
      imageBottom = _drawContainTop(canvas, image, cw, ch, slide, paint);
    } else {
      _drawCover(canvas, image, cw, ch, slide, paint);
      imageBottom = ch;
    }
  }

  if (!isSquare) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, cw, 220),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 0),
          const Offset(0, 220),
          [const Color(0x8C000000), const Color(0x00000000)],
        ),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, ch * 0.48, cw, ch * 0.52),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, ch * 0.48),
          Offset(0, ch),
          [
            const Color(0x00000000),
            const Color(0x8C000000),
            const Color(0xE6000000),
          ],
          [0.0, 0.3, 1.0],
        ),
    );
  } else if (imageBottom > 0 && imageBottom < ch) {
    final fadeH = math.min(48.0, ch - imageBottom);
    if (fadeH > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, imageBottom - fadeH, cw, fadeH),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0, imageBottom - fadeH),
            Offset(0, imageBottom),
            [const Color(0x000A0A0C), const Color(0x8C0A0A0C)],
          ),
      );
    }
  }

  final badge = slide.badge.trim();
  if (badge.isNotEmpty) {
    final badgeStyle = _montserrat(
      weight: FontWeight.w700,
      size: 28,
      color: _hex(slide.badgeFg, fallback: Colors.white),
    );
    final bw = _measure(badge, badgeStyle) + 36;
    _roundRect(
      canvas,
      48,
      48,
      bw,
      48,
      10,
      _hex(slide.badgeBg, fallback: const Color(0xFFE11D2E)),
    );
    _fillText(canvas, badge, 48 + 18, 48 + 24, badgeStyle, baseline: 'middle');
  }

  const textX = 48.0;
  final textMax = cw - 96;
  final headlineAlign = slide.headlineAlign == 'center' ? 'center' : 'left';
  final fontSize = isSquare
      ? (slide.headline.length > 100
            ? 48.0
            : slide.headline.length > 80
            ? 54.0
            : slide.headline.length > 55
            ? 62.0
            : slide.headline.length > 35
            ? 70.0
            : 78.0)
      : (slide.headline.length > 90
            ? 42.0
            : slide.headline.length > 70
            ? 46.0
            : slide.headline.length > 45
            ? 52.0
            : 58.0);

  final watermark = slide.watermark.trim();
  final wmSize = isSquare ? 40.0 : 26.0;
  final wmReserve = watermark.isEmpty ? 48.0 : (isSquare ? 88.0 : 72.0);

  double ty;
  if (isSquare) {
    final bandTop = imageBottom + 20;
    final bandBottom = ch - wmReserve;
    final approxLines = math.min(5, (slide.headline.length / 28).ceil());
    final approxH = approxLines * fontSize * 1.22;
    ty = math.max(bandTop, bandTop + (bandBottom - bandTop - approxH) / 2);
  } else {
    ty = ch * 0.64;
  }

  ty = _drawHighlightedHeadline(
    canvas,
    text: slide.headline,
    highlightPhrase: slide.highlightPhrase,
    highlightBg: _hex(slide.highlightBg, fallback: const Color(0xFF39FF14)),
    highlightFg: _hex(slide.highlightFg, fallback: const Color(0xFF0A0A0A)),
    x: textX,
    y: ty,
    maxWidth: textMax,
    fontSize: fontSize,
    align: headlineAlign,
  );
  ty += 22;

  if (slide.body.trim().isNotEmpty) {
    final bodyStyle = _montserrat(
      weight: FontWeight.w500,
      size: 28,
      color: const Color(0xEBFFFFFF),
    );
    final bodyLines = _wrapLines(slide.body, textMax, bodyStyle, maxLines: 6);
    for (final line in bodyLines) {
      if (ty > ch - wmReserve - 20) break;
      if (headlineAlign == 'center') {
        final lw = _measure(line, bodyStyle);
        _fillText(canvas, line, textX + (textMax - lw) / 2, ty, bodyStyle);
      } else {
        _fillText(canvas, line, textX, ty, bodyStyle);
      }
      ty += 36;
    }
  }

  if (slide.sourceDomain != null && slide.sourceDomain!.isNotEmpty) {
    ty = math.min(ty + 14, ch - wmReserve - 10);
    _fillText(
      canvas,
      'Sumber: ${slide.sourceDomain}',
      textX,
      ty,
      _montserrat(
        weight: FontWeight.w600,
        size: 22,
        color: const Color(0xA6FFFFFF),
      ),
    );
  }

  if (watermark.isNotEmpty) {
    final wmStyle = _montserrat(
      weight: FontWeight.w700,
      size: wmSize,
      color: isSquare ? const Color(0xF2FFFFFF) : const Color(0xD9FFFFFF),
    );
    if (badge.isEmpty || isSquare) {
      if (isSquare) {
        final lineY = ch - wmReserve + 8;
        canvas.drawLine(
          Offset(cw * 0.35, lineY),
          Offset(cw * 0.65, lineY),
          Paint()
            ..color = const Color(0x38FFFFFF)
            ..strokeWidth = 2,
        );
      }
      _fillText(
        canvas,
        watermark,
        cw / 2,
        ch - (isSquare ? 44 : 48),
        wmStyle,
        baseline: 'middle',
        align: 'center',
      );
    } else {
      _fillText(
        canvas,
        watermark,
        cw - 48,
        48 + 24,
        wmStyle,
        baseline: 'middle',
        align: 'right',
      );
    }
  }

  if (slide.showSwipeHint && slide.swipeHint.trim().isNotEmpty) {
    _fillText(
      canvas,
      slide.swipeHint.trim(),
      cw - 48,
      ch - 56,
      _montserrat(weight: FontWeight.w700, size: 28, color: Colors.white),
      baseline: 'middle',
      align: 'right',
    );
  }

  final picture = recorder.endRecording();
  final img = await picture.toImage(cw.toInt(), ch.toInt());
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

class _Word {
  _Word(this.text, this.hi);
  String text;
  final bool hi;
}

/// Port 1:1 `drawHighlightedHeadline` desktop (wrap kata + pill per run).
double _drawHighlightedHeadline(
  Canvas canvas, {
  required String text,
  required String highlightPhrase,
  required Color highlightBg,
  required Color highlightFg,
  required double x,
  required double y,
  required double maxWidth,
  required double fontSize,
  required String align,
}) {
  final lineHeight = fontSize * 1.22;
  const padX = 12.0;
  const padY = 6.0;
  final white = _montserrat(
    weight: FontWeight.w800,
    size: fontSize,
    color: Colors.white,
  );
  final hiStyle = _montserrat(
    weight: FontWeight.w800,
    size: fontSize,
    color: highlightFg,
  );

  final phrase = highlightPhrase.trim();
  final lower = text.toLowerCase();
  final pLower = phrase.toLowerCase();
  final hiStart = phrase.isNotEmpty ? lower.indexOf(pLower) : -1;
  final hiEnd = hiStart >= 0 ? hiStart + phrase.length : -1;

  final tokens = <({String text, bool hi})>[];
  if (hiStart < 0) {
    tokens.add((text: text, hi: false));
  } else {
    if (hiStart > 0) tokens.add((text: text.substring(0, hiStart), hi: false));
    tokens.add((text: text.substring(hiStart, hiEnd), hi: true));
    if (hiEnd < text.length) {
      tokens.add((text: text.substring(hiEnd), hi: false));
    }
  }

  final words = <_Word>[];
  for (final tok in tokens) {
    // Dart split() buang captured group — pakai splitMapJoin biar spasi ikut.
    tok.text.splitMapJoin(
      RegExp(r'\s+'),
      onMatch: (m) {
        if (words.isNotEmpty) words.last.text += m.group(0)!;
        return '';
      },
      onNonMatch: (s) {
        if (s.isNotEmpty) words.add(_Word(s, tok.hi));
        return '';
      },
    );
  }

  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    if (!w.hi) continue;
    final next = i + 1 < words.length ? words[i + 1] : null;
    if (next?.hi == true) continue;
    final m = RegExp(r'^(.*?)(\s+)$').firstMatch(w.text);
    if (m == null || (m.group(1) ?? '').isEmpty) continue;
    w.text = m.group(1)!;
    if (next != null) next.text = '${m.group(2)}${next.text}';
  }

  final maxLines = align == 'center' ? 5 : 4;
  final lines = <List<_Word>>[];
  var row = <_Word>[];
  var rowW = 0.0;
  for (final w in words) {
    final tw = _measure(w.text, w.hi ? hiStyle : white);
    if (row.isNotEmpty && rowW + tw > maxWidth) {
      row.last.text = row.last.text.replaceFirst(RegExp(r'\s+$'), '');
      lines.add(row);
      if (lines.length >= maxLines) break;
      row = [_Word(w.text.replaceFirst(RegExp(r'^\s+'), ''), w.hi)];
      rowW = _measure(row[0].text, row[0].hi ? hiStyle : white);
    } else {
      row.add(w);
      rowW += tw;
    }
    if (lines.length >= maxLines) break;
  }
  if (row.isNotEmpty && lines.length < maxLines) {
    row.last.text = row.last.text.replaceFirst(RegExp(r'\s+$'), '');
    lines.add(row);
  }

  var cy = y;
  for (final line in lines) {
    var lineWidth = 0.0;
    for (final w in line) {
      lineWidth += _measure(w.text, w.hi ? hiStyle : white);
    }
    final lineStart = align == 'center' ? x + (maxWidth - lineWidth) / 2 : x;

    final runs = <({double x0, double x1})>[];
    ({double x0, double x1})? run;
    var measureX = lineStart;
    for (final w in line) {
      final ww = _measure(w.text, w.hi ? hiStyle : white);
      if (w.hi) {
        run = run == null
            ? (x0: measureX, x1: measureX + ww)
            : (x0: run.x0, x1: measureX + ww);
      } else if (run != null) {
        runs.add(run);
        run = null;
      }
      measureX += ww;
    }
    if (run != null) runs.add(run);

    for (final r in runs) {
      _roundRect(
        canvas,
        r.x0 - padX / 2,
        cy - padY / 2,
        r.x1 - r.x0 + padX,
        lineHeight * 0.92,
        8,
        highlightBg,
      );
    }

    var cx = lineStart;
    for (final w in line) {
      final style = w.hi ? hiStyle : white;
      _fillText(canvas, w.text, cx, cy, style);
      cx += _measure(w.text, style);
    }
    cy += lineHeight;
  }
  return cy;
}

List<String> _wrapLines(
  String text,
  double maxWidth,
  TextStyle style, {
  int maxLines = 8,
}) {
  final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final lines = <String>[];
  var line = '';
  for (final word in words) {
    final next = line.isEmpty ? word : '$line $word';
    if (_measure(next, style) <= maxWidth) {
      line = next;
    } else {
      if (line.isNotEmpty) lines.add(line);
      line = word;
      if (lines.length >= maxLines) break;
    }
  }
  if (line.isNotEmpty && lines.length < maxLines) lines.add(line);
  if (lines.length == maxLines && words.isNotEmpty) {
    final last = lines[maxLines - 1];
    lines[maxLines - 1] = '${last.replaceFirst(RegExp(r'\s+\S*$'), '')}…';
  }
  return lines;
}

({double dx, double dy, double dw, double dh}) _placedRect({
  required double imgW,
  required double imgH,
  required double boxW,
  required double boxH,
  required double baseScale,
  required CarouselSlideSpec slide,
}) {
  final zoom = _clampZoom(slide.imageScale);
  final scale = baseScale * zoom;
  final dw = imgW * scale;
  final dh = imgH * scale;
  final slackX = (dw - boxW).abs() / 2;
  final slackY = (dh - boxH).abs() / 2;
  final dx = (boxW - dw) / 2 + _clampPan(slide.imagePanX) * slackX;
  final dy = (boxH - dh) / 2 + _clampPan(slide.imagePanY) * slackY;
  return (dx: dx, dy: dy, dw: dw, dh: dh);
}

void _drawImageInBox(
  Canvas canvas,
  ui.Image image,
  Rect box,
  ({double dx, double dy, double dw, double dh}) placed,
  Paint paint,
) {
  canvas.save();
  canvas.clipRect(box);
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    Rect.fromLTWH(
      box.left + placed.dx,
      box.top + placed.dy,
      placed.dw,
      placed.dh,
    ),
    paint,
  );
  canvas.restore();
}

void _drawCover(
  Canvas canvas,
  ui.Image image,
  double w,
  double h,
  CarouselSlideSpec slide,
  Paint paint,
) {
  final iw = image.width.toDouble();
  final ih = image.height.toDouble();
  final base = math.max(w / iw, h / ih);
  final placed = _placedRect(
    imgW: iw,
    imgH: ih,
    boxW: w,
    boxH: h,
    baseScale: base,
    slide: slide,
  );
  _drawImageInBox(canvas, image, Rect.fromLTWH(0, 0, w, h), placed, paint);
}

double _drawContainTop(
  Canvas canvas,
  ui.Image image,
  double w,
  double h,
  CarouselSlideSpec slide,
  Paint paint,
) {
  final iw = image.width.toDouble();
  final ih = image.height.toDouble();
  final fit = math.min(w / iw, h / ih);
  final bandH = math.min(h, math.max(1.0, (ih * fit).roundToDouble()));
  final base = math.min(w / iw, bandH / ih);
  final placed = _placedRect(
    imgW: iw,
    imgH: ih,
    boxW: w,
    boxH: bandH,
    baseScale: base,
    slide: slide,
  );
  _drawImageInBox(canvas, image, Rect.fromLTWH(0, 0, w, bandH), placed, paint);
  return bandH;
}
