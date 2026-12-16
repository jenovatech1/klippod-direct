import 'dart:math' as math;

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/utils/text_utils.dart';

/// Hitung ukuran font UI otomatis agar baris muat ≤2 baris
/// dengan margin ~10% kiri-kanan di semua rasio.
double autoFitSubtitleFontSize({
  required RatioOption ratio,
  required String sampleText,
  double? longestLineChars,
}) {
  final aspect = switch (ratio) {
    RatioOption.portrait916 ||
    RatioOption.rounded ||
    RatioOption.portrait45 => 9 / 16,
    RatioOption.square11 => 1.0,
    RatioOption.letterboxLandscape => 16 / 9,
    RatioOption.original => 9 / 16,
  };
  // Lebar efektif relatif tinggi 1920 (PlayResY).
  final frameH = 1920.0;
  final frameW = frameH * aspect;
  final usableW = frameW * 0.80; // sisakan ~10% kiri-kanan

  final text = sampleText.replaceAll(RegExp(r'\s+'), ' ').trim();
  final chars = longestLineChars ??
      (text.isEmpty
          ? 18.0
          : text
                .split(RegExp(r'\s+'))
                .fold<double>(0, (m, w) => math.max(m, w.length.toDouble()))
                .clamp(8, 28));

  // Estimasi: ~0.55 * fontSize per karakter (ASS-ish).
  var ui = usableW / (chars * 0.62);
  // Map ke skala slider UI (40–58).
  ui = ui.clamp(
    SubtitleCaptionLayout.minUiFontSize,
    SubtitleCaptionLayout.maxUiFontSize,
  );

  // Kalimat sangat pendek → boleh lebih besar; panjang → kecilkan.
  final wordCount = text.isEmpty ? 4 : text.split(RegExp(r'\s+')).length;
  if (wordCount <= 3) {
    ui = math.min(SubtitleCaptionLayout.maxUiFontSize, ui + 2);
  } else if (wordCount >= 8) {
    ui = math.max(SubtitleCaptionLayout.minUiFontSize, ui - 2);
  }
  return SubtitleCaptionLayout.normalizeSavedUiFontSize(ui);
}

double resolveSubtitleFontSize({
  required SubtitleStyle style,
  required RatioOption ratio,
  String sampleText = '',
}) {
  if (!style.fontSizeAuto) return style.fontSize;
  return autoFitSubtitleFontSize(ratio: ratio, sampleText: sampleText);
}
