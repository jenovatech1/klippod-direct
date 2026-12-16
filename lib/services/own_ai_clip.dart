import '../models/clip_models.dart';
import 'groq_service.dart';

class OwnAiParseResult {
  const OwnAiParseResult.ok(this.clips) : error = null, ok = true;
  const OwnAiParseResult.err(this.error) : clips = const [], ok = false;

  final bool ok;
  final List<ClipSegment> clips;
  final String? error;
}

String secondsToTimestamp(double sec) {
  final s = sec < 0 ? 0.0 : sec;
  final h = s ~/ 3600;
  final m = ((s % 3600) ~/ 60);
  final rest = (s % 60).toStringAsFixed(3).padLeft(6, '0');
  String p(int n) => n.toString().padLeft(2, '0');
  return '${p(h)}:${p(m)}:$rest';
}

String formatTimedTranscriptFromCues(List<SubtitleCue> segments) {
  final buf = StringBuffer();
  for (final seg in segments) {
    if (seg.text.trim().isEmpty) continue;
    buf.writeln(
      '[${secondsToTimestamp(seg.start.inMilliseconds / 1000)}-'
      '${secondsToTimestamp(seg.end.inMilliseconds / 1000)}] ${seg.text.trim()}',
    );
  }
  return buf.toString().trim();
}

String ownAiExportFileName(String? title) {
  final safe = (title ?? 'video')
      .replaceAll(RegExp(r'[^\w\s-]'), '')
      .trim()
      .replaceAll(RegExp(r'\s+'), '-')
      .toLowerCase();
  final slug = safe.isEmpty ? 'video' : safe;
  return 'klippod-clip-ai-${slug.length > 40 ? slug.substring(0, 40) : slug}.txt';
}

String buildOwnAiExportFile({
  required String transcript,
  String? clipCountRange,
  String? extraPrompt,
  String? videoTitle,
  int? durationSeconds,
  String durationHint = '60–120 detik',
}) {
  final extra = extraPrompt?.trim() ?? '';
  final durationMin = durationSeconds != null && durationSeconds > 0
      ? 'Video duration is about ${(durationSeconds / 60).round()} minutes.'
      : 'Video duration is unknown.';
  final titleLine =
      videoTitle?.trim().isNotEmpty == true ? 'Video: ${videoTitle!.trim()}\n' : '';

  return '''KLIPPOD IMPORT TASK — MACHINE OUTPUT ONLY
==========================================
$titleLine$durationMin

STOP. You are not a strategist. You are not writing a briefing.
You are filling a JSON import for software named KlipPod.
If you write any sentence, heading, numbered list, emoji, or markdown, the import FAILS.

Your ENTIRE reply must be exactly one JSON object.
- First character: {
- Last character: }
- No ```json
- No intro, no outro, no "here are the clips"

CLIP RULES
- Each clip MUST be $durationHint.
- ${clipCountRange ?? 'Return 8–15 clips if there are enough strong moments.'}
- Copy start_time and end_time from transcript timestamps. Do not invent times.
- Use HH:MM:SS.mmm (example 00:10:50.000).
- hook_text: 4–10 words, SAME language as the transcript, punchy.
- score: 1–100, highest first (not chronological).
- No overlapping clips. Spread across the video.
- keywords: 1–4 short words.
${extra.isNotEmpty ? '- Extra constraint: $extra' : ''}

TRANSCRIPT [HH:MM:SS.mmm-HH:MM:SS.mmm]
--------------------------------------
${transcript.trim().isEmpty ? '(empty transcript)' : transcript.trim()}

END OF TRANSCRIPT.
NOW OUTPUT THE JSON OBJECT. START WITH { AND STOP AFTER THE MATCHING }.
''';
}

OwnAiParseResult parseOwnAiClipPaste(String text, Duration videoDuration) {
  final raw = text.trim();
  if (raw.isEmpty) {
    return const OwnAiParseResult.err('Paste dulu balasan dari AI kamu.');
  }
  final clips = parseHookSegments(raw, videoDuration);
  if (clips.isNotEmpty) return OwnAiParseResult.ok(clips);
  return const OwnAiParseResult.err(
    'JSON tidak ketemu. Di chat AI ketik: "balas JSON saja", '
    'atau copy perintah JSON dari file export.',
  );
}
