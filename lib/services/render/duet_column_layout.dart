import 'dart:math' as math;

/// silencedetect desktop tidak terbaca dari repo ini.
/// Ambang Android: noise -30 dB, durasi minimum 0,35 dtk.
/// Kalau analisis gagal atau audio tidak ada, pemanggil membiarkan kedua kolom terang.
const duetSilenceDetectNoise = '-30dB';
const duetSilenceDetectDuration = '0.35';

/// Overlay hitam di kolom yang diam sementara kolom lain bicara.
const duetColumnDimAlpha = 0.450;

class DuetTimeSpan {
  final double start;
  final double end;

  const DuetTimeSpan(this.start, this.end);
}

/// Lebar kiri/kanan genap yang jumlahnya = lebar frame genap.
(int left, int right) duetColumnWidths(int frameW) {
  final even = frameW.isEven ? frameW : frameW - 1;
  if (even <= 4) return (2, 2);
  var left = even ~/ 2;
  if (left.isOdd) left -= 1;
  var right = even - left;
  if (right < 2) {
    right = 2;
    left = even - right;
  }
  return (left, right);
}

/// Log FFmpeg `silencedetect`. Daftar kosong = tidak ada jeda (selalu bicara).
List<DuetTimeSpan> parseSilenceDetectLog(String log, double durationSec) {
  if (durationSec <= 0) return const [];
  final re = RegExp(r'silence_(start|end):\s*(-?\d+(?:\.\d+)?)');
  final raw = <DuetTimeSpan>[];
  double? open;
  for (final match in re.allMatches(log)) {
    final kind = match.group(1);
    final t = double.tryParse(match.group(2) ?? '');
    if (t == null) continue;
    if (kind == 'start') {
      if (open != null && t > open) raw.add(DuetTimeSpan(open, t));
      open = t;
    } else if (open != null) {
      if (t > open) raw.add(DuetTimeSpan(open, t));
      open = null;
    }
  }
  if (open != null) raw.add(DuetTimeSpan(open, durationSec));
  final clipped = <DuetTimeSpan>[];
  for (final span in raw) {
    final start = span.start.clamp(0.0, durationSec);
    final end = span.end.clamp(0.0, durationSec);
    if (end - start >= 0.05) clipped.add(DuetTimeSpan(start, end));
  }
  return _mergeSpans(clipped);
}

/// Redupkan [selfSilence] hanya saat sisi lain sedang bicara.
/// Dua sisi diam, atau dua sisi bicara → tidak ada jendela redup.
List<DuetTimeSpan> duetDimWindows({
  required List<DuetTimeSpan> selfSilence,
  required List<DuetTimeSpan> otherSilence,
  required double durationSec,
}) {
  if (durationSec <= 0) return const [];
  final otherSpeech = _complement(otherSilence, durationSec);
  return _intersect(selfSilence, otherSpeech);
}

/// Ekspresi `enable` FFmpeg. Komanya di-escape supaya tidak memecah filtergraph.
/// Null = jangan pasang filter redup.
String? duetDimEnableExpr(List<DuetTimeSpan> windows) {
  final parts = <String>[];
  for (final span in windows) {
    if (span.end - span.start < 0.08) continue;
    parts.add(
      'between(t\\,${span.start.toStringAsFixed(3)}\\,${span.end.toStringAsFixed(3)})',
    );
    if (parts.length >= 24) break;
  }
  if (parts.isEmpty) return null;
  return parts.join('+');
}

/// Dua panel setinggi frame, hstack kiri-kanan, seam 2px di batas kolom.
/// Subtitle tidak masuk graph ini — dibakar sekali di atas komposit.
List<String> buildDuetColumnFilterParts({
  required int frameW,
  required int frameH,
  required String leftChain,
  required String rightChain,
  required double durationSec,
  String? leftDimEnable,
  String? rightDimEnable,
}) {
  final (leftW, rightW) = duetColumnWidths(frameW);
  final height = frameH.isEven ? frameH : frameH - 1;
  final dur = (durationSec.isFinite ? durationSec : 0.1).clamp(0.1, 86400.0);
  final colorDur = (dur + 1).toStringAsFixed(3);
  final parts = <String>[
    '[0:v]setpts=PTS-STARTPTS[dc_l]',
    '[1:v]setpts=PTS-STARTPTS[dc_r]',
    '[dc_l]$leftChain,fps=30[dc_lf0]',
    '[dc_r]$rightChain,fps=30[dc_rf0]',
  ];
  final leftLabel = _appendDim(
    parts,
    srcLabel: 'dc_lf0',
    outLabel: 'dc_lf',
    dimLabel: 'dc_ldim',
    width: leftW,
    height: height,
    colorDur: colorDur,
    enable: leftDimEnable,
  );
  final rightLabel = _appendDim(
    parts,
    srcLabel: 'dc_rf0',
    outLabel: 'dc_rf',
    dimLabel: 'dc_rdim',
    width: rightW,
    height: height,
    colorDur: colorDur,
    enable: rightDimEnable,
  );
  final seamX = leftW - 1;
  parts.add('[$leftLabel][$rightLabel]hstack=inputs=2[dc_h]');
  parts.add(
    '[dc_h]drawbox=x=$seamX:y=0:w=2:h=$height:color=white:t=fill[v_out]',
  );
  return parts;
}

String _appendDim(
  List<String> parts, {
  required String srcLabel,
  required String outLabel,
  required String dimLabel,
  required int width,
  required int height,
  required String colorDur,
  required String? enable,
}) {
  if (enable == null || enable.isEmpty) return srcLabel;
  final alpha = duetColumnDimAlpha.toStringAsFixed(3);
  parts.add(
    'color=c=black:s=${width}x$height:d=$colorDur:r=30,format=rgba,'
    'colorchannelmixer=aa=$alpha[$dimLabel]',
  );
  parts.add(
    '[$srcLabel][$dimLabel]overlay=0:0:shortest=1:enable=\'$enable\'[$outLabel]',
  );
  return outLabel;
}

List<DuetTimeSpan> _complement(List<DuetTimeSpan> silence, double duration) {
  final out = <DuetTimeSpan>[];
  var cursor = 0.0;
  for (final span in silence) {
    final start = span.start.clamp(0.0, duration);
    final end = span.end.clamp(0.0, duration);
    if (start - cursor >= 0.05) out.add(DuetTimeSpan(cursor, start));
    if (end > cursor) cursor = end;
  }
  if (duration - cursor >= 0.05) out.add(DuetTimeSpan(cursor, duration));
  return out;
}

List<DuetTimeSpan> _intersect(List<DuetTimeSpan> a, List<DuetTimeSpan> b) {
  final out = <DuetTimeSpan>[];
  var i = 0;
  var j = 0;
  while (i < a.length && j < b.length) {
    final start = math.max(a[i].start, b[j].start);
    final end = math.min(a[i].end, b[j].end);
    if (end - start >= 0.05) out.add(DuetTimeSpan(start, end));
    if (a[i].end <= b[j].end) {
      i++;
    } else {
      j++;
    }
  }
  return _mergeSpans(out);
}

List<DuetTimeSpan> _mergeSpans(List<DuetTimeSpan> spans) {
  if (spans.isEmpty) return const [];
  final sorted = [...spans]..sort((a, b) => a.start.compareTo(b.start));
  final out = <DuetTimeSpan>[sorted.first];
  for (final span in sorted.skip(1)) {
    final last = out.last;
    if (span.start - last.end <= 0.08) {
      out[out.length - 1] = DuetTimeSpan(
        last.start,
        math.max(last.end, span.end),
      );
    } else {
      out.add(span);
    }
  }
  return out;
}
