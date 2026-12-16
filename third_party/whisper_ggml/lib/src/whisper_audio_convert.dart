import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:universal_io/io.dart';

/// Converts audio to 16 kHz mono WAV for whisper.cpp.
///
/// Klippod patch: no second FFmpeg plugin — caller must pre-convert
/// (see [VideoPipeline.convertAudioToWav16kMono]).
class WhisperAudioConvert {
  const WhisperAudioConvert({
    required this.audioInput,
    required this.audioOutput,
  });

  final File audioInput;
  final File audioOutput;

  Future<File?> convert() async {
    if (audioInput.path.toLowerCase().endsWith('.wav')) {
      return audioInput;
    }
    debugPrint(
      'WhisperAudioConvert: input bukan WAV. '
      'Konversi dulu sebelum transkripsi lokal.',
    );
    return null;
  }
}
