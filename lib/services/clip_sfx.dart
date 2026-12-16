import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import 'apple_mix_ass.dart';
import 'rounded_story.dart';
import 'stamp_slam.dart';

/// Port 1:1 dari desktop `src/lib/clip-sfx.ts` + `clip-sfx-audio.ts`.

class ClipSfxEvent {
  final double at;
  final String sound; // open_001|click_001|tick_001|toggle_001
  final double gain;
  const ClipSfxEvent({required this.at, required this.sound, required this.gain});
}

class _Accent {
  final double at;
  final String preferred;
  final int phrase;
  const _Accent(this.at, this.preferred, this.phrase);
}

/// Konversi nama enum Flutter (`borderPop`) → id style desktop (`border-pop`).
String clipSfxStyleId(String enumName) => enumName.replaceAllMapped(
  RegExp(r'[A-Z]'),
  (m) => '-${m[0]!.toLowerCase()}',
);

List<T> _stableSortBy<T>(List<T> list, double Function(T) key) {
  final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])];
  indexed.sort((a, b) {
    final d = key(a.$2).compareTo(key(b.$2));
    return d != 0 ? d : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

List<ClipSfxEvent> planClipSfx({
  required bool enabled,
  required double duration,
  required bool burnSubtitles,
  required String style,
  required List<AppleMixSegIn> segments,
  required List<({double start, double end})> inserts,
  List<({double start, double end})> gridWindows = const [],
}) {
  if (!enabled) return const [];
  bool valid(double at) => at.isFinite && at >= 0 && at < duration;

  // One cue on entrance, not another identical sound when every insert ends.
  final scenes = <ClipSfxEvent>[];
  final windows = _stableSortBy<({double start, double end})>([
    ...inserts,
    ...gridWindows,
  ], (w) => w.start);
  for (final window in windows) {
    if (valid(window.start) &&
        (scenes.isEmpty || window.start - scenes.last.at >= 1.5)) {
      scenes.add(
        ClipSfxEvent(at: window.start, sound: 'open_001', gain: .28),
      );
    }
  }
  final candidates = <_Accent>[];
  if (burnSubtitles) {
    if (style == 'rounded-story') {
      final plan = roundedStoryPlan(segments, duration);
      for (var phrase = 0; phrase < plan.length; phrase++) {
        final beat = plan[phrase];
        // Match the actual first rising letter of the main word.
        RoundedStoryLine? main;
        for (final line in roundedStoryLines(beat, 1080, 1920)) {
          if (line.main) {
            main = line;
            break;
          }
        }
        final at = main?.words.isNotEmpty == true ? main!.words.first.start : null;
        if (at != null) {
          candidates.add(
            _Accent(
              at > beat.start ? at : beat.start,
              beat.zoom - beat.previousZoom > .1 || beat.side == 'bottom'
                  ? 'toggle_001'
                  : beat.side == 'left'
                  ? 'tick_001'
                  : 'click_001',
              phrase,
            ),
          );
        }
      }
    } else if (style == 'apple-mix') {
      final beats = buildAppleMixBeats(segments, duration, [
        for (final w in inserts) SceneWindow(w.start, w.end),
      ]);
      for (var phrase = 0; phrase < beats.length; phrase++) {
        final lines = appleMixLayout(beats[phrase], 1080, 1920);
        AppleMixPlacedLine? hero;
        for (final line in lines) {
          if (hero == null || line.fs > hero.fs) hero = line;
        }
        if (hero != null) {
          final first = hero.words.first.start;
          candidates.add(
            _Accent(
              hero.appearAt > first ? hero.appearAt : first,
              hero.design.motion == 'settle'
                  ? 'toggle_001'
                  : hero.design.motion == 'fade' || hero.design.motion == 'float'
                  ? 'tick_001'
                  : 'click_001',
              phrase,
            ),
          );
        }
      }
    } else {
      final withText = segments
          .where((s) => (s.text ?? '').trim().isNotEmpty)
          .toList();
      final popLike = RegExp(r'pop|bounce').hasMatch(style);
      for (var phrase = 0; phrase < withText.length; phrase++) {
        final s = withText[phrase];
        final firstWord = (s.words != null && s.words!.isNotEmpty)
            ? s.words!.first.start
            : null;
        candidates.add(
          _Accent(
            firstWord ?? s.start ?? 0,
            popLike ? 'toggle_001' : 'click_001',
            phrase,
          ),
        );
      }
    }
  }
  final accents = <ClipSfxEvent>[];
  var lastPhrase = -2;
  var lastToggle = double.negativeInfinity;
  for (final c in _stableSortBy<_Accent>(candidates, (a) => a.at)) {
    final previous = accents.isEmpty ? null : accents.last;
    if (!valid(c.at) ||
        c.phrase <= lastPhrase + 1 ||
        (previous != null && c.at - previous.at < 4)) {
      continue;
    }
    // Reserve space on BOTH sides of scene entrances.
    if (scenes.any((scene) => (scene.at - c.at).abs() < .7)) continue;
    var sound = c.preferred;
    if (sound == 'toggle_001' && c.at - lastToggle < 10) sound = 'click_001';
    if (sound == previous?.sound) {
      sound = sound == 'tick_001' ? 'click_001' : 'tick_001';
    }
    if (sound == 'toggle_001') lastToggle = c.at;
    accents.add(
      ClipSfxEvent(
        at: c.at,
        sound: sound,
        gain: sound == 'toggle_001'
            ? .15
            : sound == 'tick_001'
            ? .10
            : .13,
      ),
    );
    lastPhrase = c.phrase;
  }
  return _stableSortBy<ClipSfxEvent>([...scenes, ...accents], (e) => e.at);
}

Future<Int16List> _soundPcm(String sound) async {
  if (sound == StampSlam.thudSound) return stampSlamThudPcm();
  final raw = await _dataChunk(sound);
  return Int16List.sublistView(
    Uint8List.fromList(raw.sublist(0, raw.length - (raw.length % 2))),
  );
}

// title_ketik / title_glitch loaded from assets/sfx/*.wav via _dataChunk.

Future<Uint8List> _dataChunk(String sound) async {
  final bd = await rootBundle.load('assets/sfx/$sound.wav');
  final wav = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
  final view = ByteData.sublistView(wav);
  var offset = 12;
  while (offset + 8 <= wav.length) {
    final size = view.getUint32(offset + 4, Endian.little);
    final id = String.fromCharCodes(wav, offset, offset + 4);
    if (id == 'data') {
      final end = (offset + 8 + size).clamp(0, wav.length);
      return Uint8List.sublistView(wav, offset + 8, end);
    }
    offset += 8 + size + (size % 2);
  }
  throw Exception('SFX tidak valid: $sound');
}

/// One PCM bed keeps FFmpeg's graph small even when captions have hundreds of words.
Future<void> writeClipSfxBed(
  File file,
  double duration,
  List<ClipSfxEvent> events,
) async {
  const rate = 24000;
  if (!duration.isFinite || duration <= 0 || duration > 3600) {
    throw Exception('Durasi SFX tidak valid');
  }
  final samples = (duration * rate).ceil();
  final pcm = Int16List(samples);
  final sounds = <String>{for (final e in events) e.sound};
  for (final sound in sounds) {
    final data = await _soundPcm(sound);
    for (final e in events.where((e) => e.sound == sound)) {
      final start = (e.at * rate + 0.5).floor();
      for (var i = 0; i < data.length && start + i < samples; i++) {
        if (start + i < 0) continue;
        final value = pcm[start + i] + (data[i] * e.gain + 0.5).floor();
        pcm[start + i] = value > 32767 ? 32767 : (value < -32768 ? -32768 : value);
      }
    }
  }
  final pcmBytes = pcm.buffer.asUint8List();
  final h = ByteData(44);
  void tag(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      h.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + pcmBytes.length, Endian.little);
  tag(8, 'WAVEfmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, 1, Endian.little);
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  h.setUint32(40, pcmBytes.length, Endian.little);
  final out = BytesBuilder(copy: false)
    ..add(h.buffer.asUint8List())
    ..add(pcmBytes);
  await file.writeAsBytes(out.takeBytes(), flush: true);
}
