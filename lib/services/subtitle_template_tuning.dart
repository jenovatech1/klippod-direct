import 'dart:math' as math;

/// Move/scale an entire animated caption block together, retaining relative
/// line positions and keeping its resting bounds inside the canvas.
class SubtitleTemplateTransform {
  final double scale;
  final double originX;
  final double originY;
  final double centerX;
  final double centerY;

  const SubtitleTemplateTransform({
    required this.scale,
    required this.originX,
    required this.originY,
    required this.centerX,
    required this.centerY,
  });

  factory SubtitleTemplateTransform.fit({
    required double left,
    required double right,
    required double top,
    required double bottom,
    required double width,
    required double height,
    double fontScale = 1,
    double? verticalOffset,
  }) {
    final blockW = math.max(1.0, right - left);
    final blockH = math.max(1.0, bottom - top);
    final padX = width * .04;
    final padY = height * .02;
    final scale = math.min(
      fontScale.clamp(.25, 3.0),
      math.min((width - 2 * padX) / blockW, (height - 2 * padY) / blockH),
    );
    final halfW = blockW * scale / 2;
    final halfH = blockH * scale / 2;
    final originX = (left + right) / 2;
    final originY = (top + bottom) / 2;
    return SubtitleTemplateTransform(
      scale: scale,
      originX: originX,
      originY: originY,
      centerX: originX.clamp(padX + halfW, width - padX - halfW),
      centerY: (verticalOffset == null ? originY : verticalOffset * height)
          .clamp(padY + halfH, height - padY - halfH),
    );
  }

  double x(double value) => centerX + (value - originX) * scale;
  double y(double value) => centerY + (value - originY) * scale;
}
