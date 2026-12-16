import 'dart:math' as math;

import 'package:flutter/foundation.dart';

const double defaultBgmVolume = 0.28;

double _clamp(double n, double min, double max) => math.min(max, math.max(min, n));

@immutable
class BgmTrackSettings {
  final String path;
  final String name;
  final double durationSec;
  final double volume;

  const BgmTrackSettings({
    required this.path,
    required this.name,
    required this.durationSec,
    this.volume = defaultBgmVolume,
  });

  BgmTrackSettings copyWith({
    String? path,
    String? name,
    double? durationSec,
    double? volume,
  }) {
    return BgmTrackSettings(
      path: path ?? this.path,
      name: name ?? this.name,
      durationSec: durationSec ?? this.durationSec,
      volume: volume ?? this.volume,
    );
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'name': name,
        'durationSec': durationSec,
        'volume': volume,
      };

  factory BgmTrackSettings.fromJson(Map<String, dynamic> json) {
    return BgmTrackSettings(
      path: (json['path'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      durationSec: (json['durationSec'] as num?)?.toDouble() ?? 0.5,
      volume: (json['volume'] as num?)?.toDouble() ?? defaultBgmVolume,
    );
  }
}

@immutable
class BgmClipSlice {
  final String localPath;
  final double volume;
  final double startSec;
  final double durationSec;
  final double fadeInSec;
  final double fadeOutSec;

  /// Delay BGM on the output timeline (e.g. after TTS intro).
  final double timelineStartSec;

  const BgmClipSlice({
    required this.localPath,
    required this.volume,
    required this.startSec,
    required this.durationSec,
    required this.fadeInSec,
    required this.fadeOutSec,
    this.timelineStartSec = 0,
  });

  BgmClipSlice copyWith({
    String? localPath,
    double? volume,
    double? startSec,
    double? durationSec,
    double? fadeInSec,
    double? fadeOutSec,
    double? timelineStartSec,
  }) {
    return BgmClipSlice(
      localPath: localPath ?? this.localPath,
      volume: volume ?? this.volume,
      startSec: startSec ?? this.startSec,
      durationSec: durationSec ?? this.durationSec,
      fadeInSec: fadeInSec ?? this.fadeInSec,
      fadeOutSec: fadeOutSec ?? this.fadeOutSec,
      timelineStartSec: timelineStartSec ?? this.timelineStartSec,
    );
  }

  Map<String, dynamic> toJson() => {
        'localPath': localPath,
        'volume': volume,
        'startSec': startSec,
        'durationSec': durationSec,
        'fadeInSec': fadeInSec,
        'fadeOutSec': fadeOutSec,
        'timelineStartSec': timelineStartSec,
      };

  factory BgmClipSlice.fromJson(Map<String, dynamic> json) {
    return BgmClipSlice(
      localPath: (json['localPath'] ?? '').toString(),
      volume: (json['volume'] as num?)?.toDouble() ?? defaultBgmVolume,
      startSec: (json['startSec'] as num?)?.toDouble() ?? 0,
      durationSec: (json['durationSec'] as num?)?.toDouble() ?? 0,
      fadeInSec: (json['fadeInSec'] as num?)?.toDouble() ?? 0,
      fadeOutSec: (json['fadeOutSec'] as num?)?.toDouble() ?? 0,
      timelineStartSec: (json['timelineStartSec'] as num?)?.toDouble() ?? 0,
    );
  }
}

({double fadeInSec, double fadeOutSec}) defaultBgmFades(double clipDurSec) {
  final d = math.max(0.2, clipDurSec);
  return (
    fadeInSec: _clamp(math.min(1.15, d * 0.12), 0.25, 1.5),
    fadeOutSec: _clamp(math.min(1.4, d * 0.15), 0.3, 1.8),
  );
}

/// Walk the music file and hand each clip a different region.
List<BgmClipSlice> assignBgmSlicesForClips(
  BgmTrackSettings track,
  List<double> clipDurationsSec,
) {
  final musicDur = math.max(0.5, track.durationSec);
  final volume = _clamp(track.volume, 0.05, 1.2);
  var cursor = 0.0;

  return [
    for (var index = 0; index < clipDurationsSec.length; index++)
      () {
        final clipDur = math.max(0.2, clipDurationsSec[index]);
        final need = clipDur;
        var start = cursor;

        if (need >= musicDur - 0.05) {
          start = (index * 23.7) % musicDur;
        } else if (start + need > musicDur) {
          start = (index * 17.3) % math.max(0.1, musicDur - need);
        }

        start = _clamp(start, 0, math.max(0, musicDur - 0.05));
        cursor = start + need + 1.25;
        if (cursor >= musicDur) cursor %= musicDur;

        final fades = defaultBgmFades(clipDur);
        return BgmClipSlice(
          localPath: track.path,
          volume: volume,
          startSec: double.parse(start.toStringAsFixed(3)),
          durationSec: double.parse(need.toStringAsFixed(3)),
          fadeInSec: fades.fadeInSec,
          fadeOutSec: fades.fadeOutSec,
        );
      }(),
  ];
}

BgmClipSlice bgmSliceForSingleClip(BgmTrackSettings track, double clipDurSec) {
  return assignBgmSlicesForClips(track, [clipDurSec]).first;
}
