import 'package:flutter/foundation.dart';

enum SideShadeSide { left, right }

@immutable
class SideShadeConfig {
  final SideShadeSide side;
  final double widthFrac;
  final double opacity;

  const SideShadeConfig({
    this.side = SideShadeSide.left,
    this.widthFrac = 0.42,
    this.opacity = 0.72,
  });

  SideShadeConfig copyWith({
    SideShadeSide? side,
    double? widthFrac,
    double? opacity,
  }) {
    return SideShadeConfig(
      side: side ?? this.side,
      widthFrac: widthFrac ?? this.widthFrac,
      opacity: opacity ?? this.opacity,
    );
  }

  Map<String, dynamic> toJson() => {
        'side': side.name,
        'widthFrac': widthFrac,
        'opacity': opacity,
      };

  factory SideShadeConfig.fromJson(Map<String, dynamic> json) {
    return SideShadeConfig(
      side: SideShadeSide.values.firstWhere(
        (value) => value.name == json['side'],
        orElse: () => SideShadeSide.left,
      ),
      widthFrac: (json['widthFrac'] as num?)?.toDouble() ?? 0.42,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 0.72,
    );
  }
}

enum AiClipCountPreset {
  threeToFive,
  fiveToEight,
  eightToTwelve,
  twelveToFifteen,
  fifteenToTwenty,
  auto,
}

extension AiClipCountPresetRange on AiClipCountPreset {
  int? get minClipCount => switch (this) {
    AiClipCountPreset.threeToFive => 3,
    AiClipCountPreset.fiveToEight => 5,
    AiClipCountPreset.eightToTwelve => 8,
    AiClipCountPreset.twelveToFifteen => 12,
    AiClipCountPreset.fifteenToTwenty => 15,
    AiClipCountPreset.auto => null,
  };

  int? get maxClipCount => switch (this) {
    AiClipCountPreset.threeToFive => 5,
    AiClipCountPreset.fiveToEight => 8,
    AiClipCountPreset.eightToTwelve => 12,
    AiClipCountPreset.twelveToFifteen => 15,
    AiClipCountPreset.fifteenToTwenty => 20,
    AiClipCountPreset.auto => null,
  };

  String get rangeLabel => switch (this) {
    AiClipCountPreset.threeToFive => '3–5 klip',
    AiClipCountPreset.fiveToEight => '5–8 klip',
    AiClipCountPreset.eightToTwelve => '8–12 klip',
    AiClipCountPreset.twelveToFifteen => '12–15 klip',
    AiClipCountPreset.fifteenToTwenty => '15–20 klip',
    AiClipCountPreset.auto => 'Auto (8–15)',
  };
}
