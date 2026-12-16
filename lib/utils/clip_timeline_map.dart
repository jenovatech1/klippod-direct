import '../models/clip_scene.dart';

/// A scene positioned on the concatenated output timeline.
class ClipTimelineEntry {
  final ClipScene scene;
  final Duration outputStart;
  final Duration outputEnd;

  const ClipTimelineEntry({
    required this.scene,
    required this.outputStart,
    required this.outputEnd,
  });

  Duration get duration => outputEnd - outputStart;

  bool containsOutput(Duration time, {bool includeEnd = false}) {
    return time >= outputStart &&
        (time < outputEnd || (includeEnd && time == outputEnd));
  }
}

/// Maps an ordered list of source scenes to their concatenated output timeline.
class ClipTimelineMap {
  final List<ClipTimelineEntry> entries;
  final Duration outputDuration;

  factory ClipTimelineMap(List<ClipScene> scenes) {
    var cursor = Duration.zero;
    final entries = <ClipTimelineEntry>[];
    for (final scene in scenes) {
      final end = cursor + scene.duration;
      entries.add(
        ClipTimelineEntry(scene: scene, outputStart: cursor, outputEnd: end),
      );
      cursor = end;
    }
    return ClipTimelineMap._(List.unmodifiable(entries), cursor);
  }

  const ClipTimelineMap._(this.entries, this.outputDuration);

  ClipTimelineEntry? entryAtOutput(Duration outputTime) {
    if (outputTime.isNegative || entries.isEmpty) return null;
    for (final entry in entries) {
      if (entry.containsOutput(outputTime)) return entry;
    }
    if (outputTime == outputDuration) return entries.last;
    return null;
  }

  /// Converts an output playhead to an absolute source timestamp.
  Duration? sourceTimeAt(Duration outputTime) {
    final entry = entryAtOutput(outputTime);
    if (entry == null) return null;
    final offset = outputTime - entry.outputStart;
    final boundedOffset = offset > entry.duration ? entry.duration : offset;
    return entry.scene.sourceStart + boundedOffset;
  }

  /// Converts a source timestamp in a specific scene to output time.
  Duration? outputTimeForSource(String sceneId, Duration sourceTime) {
    for (final entry in entries) {
      if (entry.scene.id != sceneId ||
          sourceTime < entry.scene.sourceStart ||
          sourceTime > entry.scene.sourceEnd) {
        continue;
      }
      return entry.outputStart + (sourceTime - entry.scene.sourceStart);
    }
    return null;
  }

  Duration? outputToSource(Duration outputTime) => sourceTimeAt(outputTime);

  Duration? sourceToOutput(String sceneId, Duration sourceTime) =>
      outputTimeForSource(sceneId, sourceTime);
}
