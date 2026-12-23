import 'package:flutter/foundation.dart';

@immutable
class AutoFocusFaceBox {
  final double cx;
  final double cy;
  final double w;
  final double h;
  final double score;
  final int trackingId;

  /// Bukaan mulut relatif lebar mulut (landmark ML Kit); null kalau tidak terbaca.
  final double? mouthOpen;

  const AutoFocusFaceBox({
    required this.cx,
    required this.cy,
    required this.w,
    required this.h,
    required this.score,
    this.trackingId = -1,
    this.mouthOpen,
  });

  double get area => w * h;

  Map<String, dynamic> toJson() => {
    'cx': cx,
    'cy': cy,
    'w': w,
    'h': h,
    'score': score,
  };
}

@immutable
class AutoFocusTrackPoint {
  final double t;
  final double offsetX;
  final double offsetY;

  const AutoFocusTrackPoint({
    required this.t,
    required this.offsetX,
    required this.offsetY,
  });

  Map<String, dynamic> toJson() => {
    't': t,
    'offsetX': offsetX,
    'offsetY': offsetY,
  };
}

@immutable
class AutoFocusInterval {
  final double start;
  final double end;

  const AutoFocusInterval({required this.start, required this.end});

  double get duration => end - start;

  Map<String, dynamic> toJson() => {'start': start, 'end': end};
}

@immutable
class AutoFocusMultiFaceLayout {
  final double start;
  final double end;
  final List<AutoFocusFaceBox> faces;

  const AutoFocusMultiFaceLayout({
    required this.start,
    required this.end,
    required this.faces,
  });

  Map<String, dynamic> toJson() => {
    'start': start,
    'end': end,
    'faces': faces.map((face) => face.toJson()).toList(),
  };
}

@immutable
class AutoFocusResult {
  final List<AutoFocusTrackPoint> track;
  final int faceCount;
  final double singleFocusScale;
  final double multiFaceCoverage;
  final List<AutoFocusInterval> multiFaceIntervals;
  final List<AutoFocusMultiFaceLayout> multiFaceLayouts;

  /// Track berupa potongan per pembicara aktif (jangan di-smooth ulang saat render).
  final bool followsSpeaker;

  /// Diisi kalau mode "Ikuti pembicara" diminta tapi kembali ke fokus wajah biasa.
  final String? speakerFallbackReason;

  const AutoFocusResult({
    this.track = const [],
    this.faceCount = 0,
    this.singleFocusScale = 1.0,
    this.multiFaceCoverage = 0.0,
    this.multiFaceIntervals = const [],
    this.multiFaceLayouts = const [],
    this.followsSpeaker = false,
    this.speakerFallbackReason,
  });

  bool get hasSingleTrack => track.isNotEmpty;
  bool get hasReliableMultiFace => multiFaceLayouts.isNotEmpty;

  AutoFocusMultiFaceLayout? get dominantMultiFaceLayout {
    if (multiFaceLayouts.isEmpty) return null;
    final sorted = [...multiFaceLayouts]
      ..sort((a, b) => (b.end - b.start).compareTo(a.end - a.start));
    return sorted.first;
  }

  Map<String, dynamic> toJson() => {
    'track': track.map((point) => point.toJson()).toList(),
    'faceCount': faceCount,
    'singleFocusScale': singleFocusScale,
    'multiFaceCoverage': multiFaceCoverage,
    'multiFaceIntervals': multiFaceIntervals
        .map((interval) => interval.toJson())
        .toList(),
    'multiFaceLayouts': multiFaceLayouts
        .map((layout) => layout.toJson())
        .toList(),
  };
}
