import 'package:flutter/foundation.dart';

/// One contiguous range from the source video.
///
/// [sourceStart] and [sourceEnd] are absolute source-video timestamps.
@immutable
class ClipScene {
  final String id;
  final Duration sourceStart;
  final Duration sourceEnd;

  const ClipScene({
    required this.id,
    required this.sourceStart,
    required this.sourceEnd,
  });

  Duration get duration {
    final value = sourceEnd - sourceStart;
    return value.isNegative ? Duration.zero : value;
  }

  ClipScene copyWith({String? id, Duration? sourceStart, Duration? sourceEnd}) {
    return ClipScene(
      id: id ?? this.id,
      sourceStart: sourceStart ?? this.sourceStart,
      sourceEnd: sourceEnd ?? this.sourceEnd,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'sourceStartMs': sourceStart.inMilliseconds,
    'sourceEndMs': sourceEnd.inMilliseconds,
  };

  factory ClipScene.fromJson(Map<String, dynamic> json) {
    return ClipScene(
      id: (json['id'] ?? '').toString(),
      sourceStart: Duration(
        milliseconds:
            (json['sourceStartMs'] ?? json['startMs'] as num?)?.toInt() ?? 0,
      ),
      sourceEnd: Duration(
        milliseconds:
            (json['sourceEndMs'] ?? json['endMs'] as num?)?.toInt() ?? 0,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClipScene &&
          id == other.id &&
          sourceStart == other.sourceStart &&
          sourceEnd == other.sourceEnd;

  @override
  int get hashCode => Object.hash(id, sourceStart, sourceEnd);
}
