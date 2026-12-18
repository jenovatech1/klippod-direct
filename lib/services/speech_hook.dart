import '../models/clip_models.dart';
import '../models/clip_scene.dart';
import 'silence_trim.dart';

SubtitleCue? speechHook(List<SubtitleCue> cues, Duration length) {
  SubtitleCue? best;
  var high = 0;
  for (final c in cues) {
    final ms = (c.end - c.start).inMilliseconds;
    if (c.start.inMilliseconds < 3500 ||
        c.end > length ||
        ms < 1200 ||
        ms > 5000 ||
        c.text.trim().split(RegExp(r'\s+')).length < 3)
      continue;
    if (RegExp(
      r'\b(dan|atau|karena|yang|but|and|if|kalau)[,.]?$',
      caseSensitive: false,
    ).hasMatch(c.text.trim()))
      continue;
    final score =
        (RegExp(r'[?!]').hasMatch(c.text) ? 3 : 0) +
        (RegExp(
              r'\d|\b(rahasia|rugi|berhasil|takut|bahaya|gagal|juta|miliar|ternyata|kenapa|jangan|never|lost|million|why)\b',
              caseSensitive: false,
            ).hasMatch(c.text)
            ? 3
            : 0) +
        (RegExp(r'[.!?]$').hasMatch(c.text.trim()) ? 1 : 0);
    if (score > high) {
      high = score;
      best = c;
    }
  }
  return best;
}

List<SubtitleCue> hookTimeline(List<SubtitleCue> cues, SubtitleCue hook) {
  final delta = hook.end - hook.start;
  return [
    ...remapCuesByIntervals(
      [hook],
      [
        TimeInterval(
          hook.start.inMilliseconds / 1000,
          hook.end.inMilliseconds / 1000,
        ),
      ],
    ),
    for (final c in cues)
      SubtitleCue(
        start: c.start + delta,
        end: c.end + delta,
        text: c.text,
        wordTimings: c.wordTimings
            ?.map(
              (w) => SubtitleWordTiming(
                word: w.word,
                start: w.start + delta,
                end: w.end + delta,
              ),
            )
            .toList(),
      ),
  ];
}

List<ClipScene> hookScenes(Duration start, Duration end, SubtitleCue c) => [
  ClipScene(
    id: 'speech-intro',
    sourceStart: start + c.start,
    sourceEnd: start + c.end,
  ),
  ClipScene(id: 'speech-body', sourceStart: start, sourceEnd: end),
];
