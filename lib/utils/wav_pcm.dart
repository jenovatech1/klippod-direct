import 'dart:io';
import 'dart:typed_data';

/// PCM16 WAV in memory (interleaved samples).
class WavPcm {
  final int sampleRate;
  final int channels;
  final Int16List samples;
  const WavPcm({
    required this.sampleRate,
    required this.channels,
    required this.samples,
  });

  int get frames => channels <= 0 ? 0 : samples.length ~/ channels;
  double get durationSec => sampleRate <= 0 ? 0 : frames / sampleRate;
}

WavPcm parseWavPcm16(Uint8List wav) {
  if (wav.length < 44 ||
      String.fromCharCodes(wav, 0, 4) != 'RIFF' ||
      String.fromCharCodes(wav, 8, 12) != 'WAVE') {
    throw Exception('Audio WAV tidak valid.');
  }
  final view = ByteData.sublistView(wav);
  var offset = 12;
  int? rate;
  int? channels;
  int? bits;
  int? format;
  while (offset + 8 <= wav.length) {
    final id = String.fromCharCodes(wav, offset, offset + 4);
    final size = view.getUint32(offset + 4, Endian.little);
    if (id == 'fmt ') {
      format = view.getUint16(offset + 8, Endian.little);
      channels = view.getUint16(offset + 10, Endian.little);
      rate = view.getUint32(offset + 12, Endian.little);
      bits = view.getUint16(offset + 22, Endian.little);
    } else if (id == 'data') {
      if (format != 1 || bits != 16 || rate == null || channels == null) {
        throw Exception('Audio WAV harus PCM 16-bit.');
      }
      final end = (offset + 8 + size).clamp(0, wav.length);
      final len = (end - (offset + 8)) - ((end - (offset + 8)) % 2);
      final bytes = Uint8List.fromList(
        Uint8List.sublistView(wav, offset + 8, offset + 8 + len),
      );
      return WavPcm(
        sampleRate: rate,
        channels: channels,
        samples: Int16List.view(bytes.buffer),
      );
    }
    offset += 8 + size + (size % 2);
  }
  throw Exception('Audio WAV tidak punya data.');
}

Uint8List encodeWavPcm16(WavPcm wav) {
  final pcm = wav.samples.buffer.asUint8List(
    wav.samples.offsetInBytes,
    wav.samples.lengthInBytes,
  );
  final h = ByteData(44);
  void tag(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      h.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  tag(8, 'WAVEfmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, wav.channels, Endian.little);
  h.setUint32(24, wav.sampleRate, Endian.little);
  h.setUint32(28, wav.sampleRate * wav.channels * 2, Endian.little);
  h.setUint16(32, wav.channels * 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  final out = BytesBuilder(copy: false)
    ..add(h.buffer.asUint8List())
    ..add(pcm);
  return out.takeBytes();
}

Future<void> writeWavPcm16(File file, WavPcm wav) =>
    file.writeAsBytes(encodeWavPcm16(wav), flush: true);
