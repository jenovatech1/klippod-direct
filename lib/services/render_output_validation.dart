import 'dart:math' as math;
import '../models/clip_models.dart';

/// Codec rounding is allowed; silently truncated or wrongly sized clips are not.
void validateRenderOutput(
  VideoSourceInfo info, {
  required Duration expectedDuration,
  int? expectedWidth,
  int? expectedHeight,
}) {
  final expectedMs = expectedDuration.inMilliseconds;
  final toleranceMs = math.max(250, math.min(1500, expectedMs * .01));
  if (info.sizeBytes <= 0 ||
      info.width <= 0 ||
      info.height <= 0 ||
      info.duration.inMilliseconds <= 0 ||
      (expectedMs > 0 &&
          (info.duration.inMilliseconds - expectedMs).abs() > toleranceMs)) {
    throw const FormatException(
      'Hasil render tidak lengkap atau durasinya tidak sesuai. '
      'Coba render ulang; video ini belum ditandai selesai.',
    );
  }
  if ((expectedWidth != null && info.width != expectedWidth) ||
      (expectedHeight != null && info.height != expectedHeight)) {
    throw const FormatException(
      'Ukuran hasil render tidak sesuai rasio yang dipilih.',
    );
  }
}
