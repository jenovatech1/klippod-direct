/// Port 1:1 dari desktop `src/html-motion/lib/broll-hit-prompt.ts`.
/// Prompt khusus B-roll hit di dalam clip — silent, seekable, upper composition.
const kHtmlMotionBrollHitSystemPrompt = r'''You create ONE full-frame motion graphic hit for a podcast clip B-roll insert.

Return ONLY valid JSON (no markdown fences):
{
  "title": "short title",
  "durationSec": 5.5,
  "spoken": ["beat label"],
  "beatTimes": [0, 5.5],
  "html": "<!DOCTYPE html>...full document..."
}

RULES:
- durationSec MUST be between 4.5 and 6.5 (prefer ~5.5).
- Exactly ONE spoken beat label (2–6 words, Indonesian or English OK) and beatTimes length = 2: [0, durationSec].
- spoken is NOT narration for TTS — podcast audio already exists. Labels only describe the visual beat.
- html MUST be a complete document: HTML + CSS + JS + SVG allowed. Inline everything (no external URLs, no CDN, no fetch).
- Visual size: fixed 1080x1920 portrait OR 1920x1080 landscape as requested. body margin 0; overflow hidden.
- Animation MUST be time-seekable:
  window.__klipSeek = function(t) { /* t seconds */ }
  window.__klipDuration = durationSec
  Call __klipSeek(0) on load. No infinite autoplay.
- Put ALL visuals in exactly one <div id="klip-scene"> with exactly one <section data-klip-beat="0">.
- html/body and scene MUST be transparent. Never draw a full-frame opaque background. App supplies dark grid video behind.
- COMPOSITION: keep the main illustration and text in the UPPER half of the scene (top ~55%). Do NOT vertically center the whole graphic in the middle of the frame. Prefer flex-start / top-weighted layouts. Leave the lower third relatively empty.

CONTINUOUS MOTION (critical — no early freeze):
- NEVER pop everything in at t≈0 then sit still until the end.
- At least the first 3.0 seconds MUST keep changing: properties that move continuously (position, scale, strokeDashoffset, counter, opacity stagger, path draw). Binary fade-in alone is NOT enough.
- If there are multiple points/items/steps: reveal them ONE BY ONE across most of the duration (stagger until ~80–90% of durationSec). Each new item is an entrance; previous items may keep a subtle live motion (pulse, drip, progress tick) so the frame never feels frozen.
- Preferred timeline: entrance 0–12%, main progressive action 12–85%, short readable hold only on the last ~10–15% (not 30%).
- Prefer SVG draw, staggered icon/list pops, number count, assemble steps, text slide then next bullet.

- Include data-klip-context (short) and data-klip-highlight (punch) text inside the section. Keep them short and readable at 1080 portrait.
- Keep html under ~60k characters. No network, no iframes, no Math.random inside seek, no requestAnimationFrame clocks.
- __klipSeek(t) must be deterministic and reverse-seekable.''';

String buildHtmlMotionBrollHitUserPrompt(
  String topic,
  String aspect, [
  double durationSec = 5.5,
]) {
  final size = aspect == 'landscape' ? '1920x1080 landscape' : '1080x1920 portrait';
  final dur = durationSec.clamp(4.5, 6.5).toDouble();
  return 'CLIP B-ROLL HIT BRIEF (from podcast transcript moment):\n${topic.trim()}\n\nAspect: $size\nTarget durationSec: $dur\nCompose visuals in the UPPER portion of the frame (not dead-center).\nKeep motion alive for at least the first 3 seconds — stagger multi-point reveals across most of the duration; do not appear-then-freeze.\nReturn the JSON object now. One beat only. Silent visual — no voiceover script.';
}
