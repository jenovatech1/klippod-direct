import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// Shared preview/export layout. Unlike caption segmentation, this never
/// discards words. Fit two lines where possible, then retain additional lines
/// at the minimum font size for unusually long input.
class OverlayTextLayout {
  static OverlayTextMetrics fit({
    required String text,
    required double frameWidth,
    required double widthFraction,
  }) {
    final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final maxWidth = frameWidth * widthFraction.clamp(0.2, 1.0) * 0.95;
    var fontSize = (frameWidth * widthFraction.clamp(0.2, 1.0) * 0.08)
        .clamp(frameWidth / 60, frameWidth * 0.06)
        .toDouble();
    final minFontSize = frameWidth / 120;
    final step = frameWidth / 1080;
    late TextPainter painter;
    while (true) {
      painter = TextPainter(
        text: TextSpan(text: clean, style: style(fontSize)),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: maxWidth);
      if (painter.computeLineMetrics().length <= 2 || fontSize <= minFontSize) {
        break;
      }
      painter.dispose();
      fontSize = math.max(minFontSize, fontSize - step);
    }
    final result = OverlayTextMetrics(
      text: clean,
      fontSize: fontSize,
      width: painter.width,
      height: painter.height,
      maxTextWidth: maxWidth,
    );
    painter.dispose();
    return result;
  }

  static TextStyle style(double fontSize) => TextStyle(
    fontFamily: 'RobotoRender',
    fontWeight: FontWeight.w700,
    fontSize: fontSize,
  );
}

class OverlayTextMetrics {
  final String text;
  final double fontSize;
  final double width;
  final double height;
  final double maxTextWidth;

  const OverlayTextMetrics({
    required this.text,
    required this.fontSize,
    required this.width,
    required this.height,
    required this.maxTextWidth,
  });
}
