/// Port 1:1 dari desktop `src/html-motion/lib/timing.ts`.
class MotionBeat {
  final double audioStart;
  final double audioEnd;
  final double visualStart;
  final double visualEnd;
  const MotionBeat({
    required this.audioStart,
    required this.audioEnd,
    required this.visualStart,
    required this.visualEnd,
  });
}

/// Match each planned beat to its actual spoken line, including its following pause.
List<MotionBeat> buildMotionTimeline(
  List<double> beatTimes,
  List<double> durations,
  double audioDuration,
) {
  if (beatTimes.length != durations.length + 1 ||
      durations.isEmpty ||
      !audioDuration.isFinite ||
      audioDuration <= 0 ||
      durations.any((d) => !d.isFinite || d <= 0)) {
    throw Exception('Timing narasi dan adegan tidak cocok.');
  }
  final total = durations.fold<double>(0, (a, b) => a + b);
  var cursor = 0.0;
  final out = <MotionBeat>[];
  for (var i = 0; i < durations.length; i++) {
    final audioStart = cursor;
    cursor += durations[i] / total * audioDuration;
    out.add(
      MotionBeat(
        audioStart: audioStart,
        audioEnd: i == durations.length - 1 ? audioDuration : cursor,
        visualStart: beatTimes[i],
        visualEnd: beatTimes[i + 1],
      ),
    );
  }
  return out;
}

/// Shared by preview and export; never let a short HTML timeline freeze behind long TTS.
double visualTimeAt(double time, List<MotionBeat> beats) {
  if (beats.isEmpty) return time < 0 ? 0 : time;
  if (time <= 0) return beats.first.visualStart;
  MotionBeat beat = beats.last;
  for (final b in beats) {
    if (time < b.audioEnd) {
      beat = b;
      break;
    }
  }
  final progress = ((time - beat.audioStart) / (beat.audioEnd - beat.audioStart))
      .clamp(0.0, 1.0)
      .toDouble();
  return beat.visualStart + (beat.visualEnd - beat.visualStart) * progress;
}
