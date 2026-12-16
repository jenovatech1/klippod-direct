import 'package:klippod/models/clip_models.dart';

class ManualRangeParseIssue {
  final int lineNumber;
  final String message;

  const ManualRangeParseIssue({
    required this.lineNumber,
    required this.message,
  });
}

class ManualRangeParseResult {
  final List<ClipSegment> segments;
  final List<ManualRangeParseIssue> issues;

  const ManualRangeParseResult({required this.segments, required this.issues});

  bool get isValid => issues.isEmpty && segments.isNotEmpty;
}

ManualRangeParseResult parseManualRanges(
  String raw, {
  Duration? videoDuration,
}) {
  final lines = raw.split(RegExp(r'\r?\n'));
  final issues = <ManualRangeParseIssue>[];
  final segments = <ClipSegment>[];

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    final parts = line.split(RegExp(r'\s*(?:-|–|—|to)\s*'));
    if (parts.length != 2) {
      issues.add(
        ManualRangeParseIssue(
          lineNumber: i + 1,
          message: 'Gunakan format `mulai - selesai`.',
        ),
      );
      continue;
    }

    final start = _parseFlexibleTime(parts.first);
    final end = _parseFlexibleTime(parts.last);
    if (start == null || end == null) {
      issues.add(
        ManualRangeParseIssue(
          lineNumber: i + 1,
          message: 'Waktu tidak valid. Contoh: `1:24:30 - 1:24:55`.',
        ),
      );
      continue;
    }

    if (end <= start) {
      issues.add(
        ManualRangeParseIssue(
          lineNumber: i + 1,
          message: 'Waktu selesai harus lebih besar dari waktu mulai.',
        ),
      );
      continue;
    }

    if (videoDuration != null && end > videoDuration) {
      issues.add(
        ManualRangeParseIssue(
          lineNumber: i + 1,
          message: 'Melebihi durasi video (${_formatTime(videoDuration)}).',
        ),
      );
      continue;
    }

    segments.add(ClipSegment(index: segments.length, start: start, end: end));
  }

  if (segments.isEmpty && issues.isEmpty) {
    issues.add(
      const ManualRangeParseIssue(
        lineNumber: 1,
        message: 'Masukkan minimal satu range clip.',
      ),
    );
  }

  return ManualRangeParseResult(segments: segments, issues: issues);
}

Duration? _parseFlexibleTime(String raw) {
  final clean = raw.trim();
  if (clean.isEmpty) return null;

  final parts = clean.split(':').map((part) => int.tryParse(part)).toList();
  if (parts.any((part) => part == null)) return null;

  if (parts.length == 1) {
    return Duration(seconds: parts[0]!.clamp(0, 999999));
  }
  if (parts.length == 2) {
    final minutes = parts[0]!.clamp(0, 999999);
    final seconds = parts[1]!.clamp(0, 59);
    return Duration(minutes: minutes, seconds: seconds);
  }
  if (parts.length == 3) {
    final hours = parts[0]!.clamp(0, 999999);
    final minutes = parts[1]!.clamp(0, 59);
    final seconds = parts[2]!.clamp(0, 59);
    return Duration(hours: hours, minutes: minutes, seconds: seconds);
  }
  return null;
}

String formatSegmentsForInput(List<ClipSegment> segments) {
  return segments
      .where((segment) => segment.start != null && segment.end != null)
      .map(
        (segment) =>
            '${_formatTime(segment.start!)} - ${_formatTime(segment.end!)}',
      )
      .join('\n');
}

String _formatTime(Duration value) {
  final hours = value.inHours;
  final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$hours:$minutes:$seconds';
}
