import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import '../utils/wav_pcm.dart';
import 'html_motion_timing.dart';

/// Port 1:1 dari desktop `src/html-motion/lib/sfx.ts` (+ `parseMotionCues` di parse.ts).
class MotionCue {
  final double at;
  final String kind; // text | move | impact
  const MotionCue({required this.at, required this.kind});

  Map<String, dynamic> toJson() => {'at': at, 'kind': kind};
}

class MotionSfxEvent {
  final double at;
  final String sound;
  final double gain;
  const MotionSfxEvent({
    required this.at,
    required this.sound,
    required this.gain,
  });
}

List<MotionCue> parseMotionCues(Object? value, double duration) {
  if (value is! List) return const [];
  final out = <MotionCue>[];
  for (final c in value) {
    if (c is! Map) continue;
    final at = c['at'];
    final kind = c['kind'];
    if (at is! num || !at.isFinite) continue;
    if (at < 0 || at >= duration) continue;
    if (kind is! String || !const ['text', 'move', 'impact'].contains(kind)) {
      continue;
    }
    out.add(MotionCue(at: at.toDouble(), kind: kind));
    if (out.length >= 60) break;
  }
  return out;
}

class _Candidate {
  final double at;
  final String kind;
  const _Candidate(this.at, this.kind);
}

/// The AI supplies visual timestamps; voice timing can stretch each beat independently.
List<MotionSfxEvent> planMotionSfx(
  bool enabled,
  List<MotionCue> cues,
  List<MotionBeat> timeline,
) {
  if (!enabled || timeline.isEmpty) return const [];
  final candidates = <_Candidate>[
    for (var i = 0; i < timeline.length; i += 2)
      _Candidate(timeline[i].audioStart, 'scene'),
  ];
  for (final cue in cues) {
    MotionBeat? beat;
    for (final b in timeline) {
      if (cue.at >= b.visualStart && cue.at < b.visualEnd) {
        beat = b;
        break;
      }
    }
    if (beat == null) continue;
    candidates.add(
      _Candidate(
        beat.audioStart +
            (cue.at - beat.visualStart) /
                (beat.visualEnd - beat.visualStart) *
                (beat.audioEnd - beat.audioStart),
        cue.kind,
      ),
    );
  }
  // Stable sort by time (JS Array.sort is stable).
  final indexed = [for (var i = 0; i < candidates.length; i++) (i, candidates[i])]
    ..sort((a, b) {
      final d = a.$2.at.compareTo(b.$2.at);
      return d != 0 ? d : a.$1.compareTo(b.$1);
    });
  final events = <MotionSfxEvent>[];
  final counts = <String, int>{};
  const sounds = <String, List<String>>{
    'scene': ['open_001', 'motion_slide'],
    'text': ['tick_001', 'click_001'],
    'move': ['motion_slide', 'open_001'],
    'impact': ['motion_drop', 'toggle_001'],
  };
  for (final entry in indexed) {
    final cue = entry.$2;
    final prev = events.isEmpty ? null : events.last;
    if (prev != null && cue.at - prev.at < 1.2) continue;
    if (events.where((e) => cue.at - e.at < 5).length >= 3) continue;
    final options = sounds[cue.kind]!;
    final index = counts[cue.kind] ?? 0;
    var sound = options[index % options.length];
    if (sound == prev?.sound) sound = options[(index + 1) % options.length];
    counts[cue.kind] = index + 1;
    events.add(
      MotionSfxEvent(
        at: cue.at,
        sound: sound,
        gain: cue.kind == 'text'
            ? .12
            : cue.kind == 'impact'
            ? .18
            : .20,
      ),
    );
  }
  return events;
}

Future<WavPcm> _loadSfx(String sound) async {
  try {
    final bd = await rootBundle.load('assets/sfx/$sound.wav');
    return parseWavPcm16(
      bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes),
    );
  } catch (_) {
    throw Exception('SFX $sound gagal dimuat. Coba lagi atau matikan SFX.');
  }
}

/// Make one shared preview/export track; leave original narration untouched.
Future<WavPcm> mixMotionSfx(WavPcm voice, List<MotionSfxEvent> events) async {
  if (events.isEmpty) return voice;
  final samples = <String, WavPcm>{};
  for (final sound in {for (final e in events) e.sound}) {
    samples[sound] = await _loadSfx(sound);
  }
  final ch = voice.channels;
  final frames = voice.frames;
  final rate = voice.sampleRate;
  final dst = [
    for (var c = 0; c < ch; c++)
      Float64List.fromList([
        for (var i = 0; i < frames; i++) voice.samples[i * ch + c] / 32768,
      ]),
  ];
  for (var c = 0; c < ch; c++) {
    final d = dst[c];
    for (final event in events) {
      final sample = samples[event.sound]!;
      final sc = math.min(c, sample.channels - 1);
      final sFrames = sample.frames;
      double srcAt(int idx) => idx >= 0 && idx < sFrames
          ? sample.samples[idx * sample.channels + sc] / 32768
          : 0;
      final offset = (event.at * rate).round();
      final length = math.min(
        d.length - offset,
        (sample.durationSec * rate).floor(),
      );
      for (var i = 0; i < length; i++) {
        final pos = i * sample.sampleRate / rate;
        final a = pos.floor();
        final f = pos - a;
        final value = srcAt(a) * (1 - f) + srcAt(a + 1) * f;
        // Keep headroom around loud narration instead of clipping or lowering the entire voice.
        final headroom = math.max(0.0, 1 - d[offset + i].abs());
        final fade = math.min(1.0, (length - i) / (rate * .008));
        d[offset + i] += value * event.gain * headroom * fade;
      }
    }
  }
  final out = Int16List(frames * ch);
  for (var i = 0; i < frames; i++) {
    for (var c = 0; c < ch; c++) {
      out[i * ch + c] = (dst[c][i] * 32768).round().clamp(-32768, 32767);
    }
  }
  return WavPcm(sampleRate: rate, channels: ch, samples: out);
}

/// Convenience: read narration WAV, mix [events], write a new WAV beside it.
Future<File> mixMotionSfxFile(
  File narrationWav,
  List<MotionSfxEvent> events,
) async {
  if (events.isEmpty) return narrationWav;
  final voice = parseWavPcm16(await narrationWav.readAsBytes());
  final mixed = await mixMotionSfx(voice, events);
  final out = File(
    '${narrationWav.path.replaceAll(RegExp(r'\.wav$'), '')}_sfx.wav',
  );
  await writeWavPcm16(out, mixed);
  return out;
}
