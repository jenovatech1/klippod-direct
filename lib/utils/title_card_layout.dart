import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Layout title card yang dipakai preview + burn (ukuran/teks harus match).
class TitleCardLayout {
  /// Padding minimum; aktual naik proporsional font (kotak besar, tidak dempet).
  static const double padH = 44;
  static const double padV = 34;
  static const double boxRadius = 14;
  static const double letterSpacing = 0.4;
  static const double lineHeight = 1.22;
  static const int maxLines = 3;
  static const String fontFamily = 'ArchivoBlack';

  /// Font dasar dari lebar frame + width title card (fraksi 0..1).
  static double baseFontSize({
    required double frameWidth,
    required double titleWidthFrac,
  }) {
    final raw = frameWidth * titleWidthFrac.clamp(0.35, 1.0) * 0.135;
    // Preview kecil jangan di-floor terlalu besar (kebesaran relatif).
    if (frameWidth < 420) {
      return raw.clamp(12.0, 42.0);
    }
    return raw.clamp(40.0, 96.0);
  }

  static double padForFontH(double fontSize) =>
      math.max(padH, fontSize * 0.68);

  static double padForFontV(double fontSize) =>
      math.max(padV, fontSize * 0.48);

  /// Layout untuk preview: hitung di lebar desain (1080) lalu scale ke frame preview.
  static TitleCardMetrics fitForDisplay({
    required String rawText,
    required double displayFrameWidth,
    required double titleWidthFrac,
    double designFrameWidth = 1080,
    bool uppercase = true,
  }) {
    final design = fit(
      rawText: rawText,
      frameWidth: designFrameWidth,
      titleWidthFrac: titleWidthFrac,
      uppercase: uppercase,
    );
    final scale = (displayFrameWidth / designFrameWidth).clamp(0.05, 2.0);
    if ((scale - 1.0).abs() < 0.01) return design;
    return TitleCardMetrics(
      displayText: design.displayText,
      fontSize: design.fontSize * scale,
      contentWidth: design.contentWidth * scale,
      contentHeight: design.contentHeight * scale,
      boxWidth: design.boxWidth * scale,
      boxHeight: design.boxHeight * scale,
      maxTextWidth: design.maxTextWidth * scale,
      padH: design.padH * scale,
      padV: design.padV * scale,
      boxRadius: design.boxRadius * scale,
    );
  }

  /// Perkecil font sampai SEMUA teks muat di [maxTextWidth] max [maxLines] baris.
  /// Tidak memotong kata (beda dari SubtitleSegmenter yang drop frame).
  static TitleCardMetrics fit({
    required String rawText,
    required double frameWidth,
    required double titleWidthFrac,
    bool uppercase = true,
  }) {
    final text = (uppercase ? rawText.toUpperCase() : rawText).trim();
    final maxBoxW = frameWidth * titleWidthFrac.clamp(0.35, 0.95);
    var fontSize = baseFontSize(
      frameWidth: frameWidth,
      titleWidthFrac: titleWidthFrac,
    );
    final minFont = frameWidth < 420 ? 10.0 : 22.0;

    if (text.isEmpty) {
      final emptyPadH = padForFontH(fontSize);
      final emptyPadV = padForFontV(fontSize);
      return TitleCardMetrics(
        displayText: '',
        fontSize: fontSize,
        contentWidth: 0,
        contentHeight: fontSize * lineHeight,
        boxWidth: emptyPadH * 2,
        boxHeight: fontSize * lineHeight + emptyPadV * 2,
        maxTextWidth: maxBoxW,
        padH: emptyPadH,
        padV: emptyPadV,
      );
    }

    List<String> lines = const [];
    var padHDyn = padForFontH(fontSize);
    var padVDyn = padForFontV(fontSize);
    var maxTextWidth = math.max(40.0, maxBoxW - padHDyn * 2);

    while (true) {
      padHDyn = padForFontH(fontSize);
      padVDyn = padForFontV(fontSize);
      maxTextWidth = math.max(40.0, maxBoxW - padHDyn * 2);
      final style = _style(fontSize);
      final wrapped = _wrapWords(text, style, maxTextWidth);
      final fits = wrapped.fits && wrapped.lines.length <= maxLines;
      lines = wrapped.lines.take(maxLines).toList();
      if (fits || fontSize <= minFont) break;
      fontSize -= 1.0;
    }

    final style = _style(fontSize);
    final displayText = lines.join('\n');
    var longest = 0.0;
    for (final line in lines) {
      final lp = TextPainter(
        text: TextSpan(text: line, style: style),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
      )..layout();
      longest = math.max(longest, lp.width);
    }
    final painter = TextPainter(
      text: TextSpan(text: displayText, style: style),
      textAlign: TextAlign.center,
      textDirection: ui.TextDirection.ltr,
      maxLines: maxLines,
    )..layout(maxWidth: maxTextWidth);

    final contentW = math.min(longest, maxTextWidth);
    final contentH = painter.height;
    return TitleCardMetrics(
      displayText: displayText,
      fontSize: fontSize,
      contentWidth: contentW,
      contentHeight: contentH,
      boxWidth: math.min(maxBoxW, contentW + padHDyn * 2),
      boxHeight: contentH + padVDyn * 2,
      maxTextWidth: maxTextWidth,
      padH: padHDyn,
      padV: padVDyn,
    );
  }

  static TextStyle _style(double fontSize) => TextStyle(
        fontSize: fontSize,
        fontFamily: fontFamily,
        fontWeight: FontWeight.w900,
        letterSpacing: letterSpacing,
        height: lineHeight,
      );

  static ({List<String> lines, bool fits}) _wrapWords(
    String text,
    TextStyle style,
    double maxWidth,
  ) {
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return (lines: const [''], fits: true);

    double widthOf(String s) {
      final tp = TextPainter(
        text: TextSpan(text: s, style: style),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
      )..layout();
      return tp.width;
    }

    final lines = <String>[];
    var current = <String>[];
    var wordIndex = 0;
    while (wordIndex < words.length) {
      final w = words[wordIndex];
      final trial = current.isEmpty ? w : '${current.join(' ')} $w';
      if (current.isNotEmpty && widthOf(trial) > maxWidth) {
        lines.add(current.join(' '));
        current = [];
        if (lines.length >= maxLines) break;
        continue;
      }
      // Kata tunggal lebih panjang dari maxWidth — tetap taruh (font sudah min).
      current.add(w);
      wordIndex++;
    }
    if (current.isNotEmpty) {
      if (lines.length < maxLines) {
        lines.add(current.join(' '));
      } else {
        return (lines: lines, fits: false);
      }
    }
    return (lines: lines, fits: wordIndex >= words.length);
  }
}

class TitleCardMetrics {
  final String displayText;
  final double fontSize;
  final double contentWidth;
  final double contentHeight;
  final double boxWidth;
  final double boxHeight;
  final double maxTextWidth;
  final double padH;
  final double padV;
  final double boxRadius;

  const TitleCardMetrics({
    required this.displayText,
    required this.fontSize,
    required this.contentWidth,
    required this.contentHeight,
    required this.boxWidth,
    required this.boxHeight,
    required this.maxTextWidth,
    this.padH = TitleCardLayout.padH,
    this.padV = TitleCardLayout.padV,
    this.boxRadius = TitleCardLayout.boxRadius,
  });
}
