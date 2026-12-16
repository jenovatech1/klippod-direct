import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class BgmLibraryTrack {
  final String id;
  final String title;
  final String assetPath;
  final String artist;

  const BgmLibraryTrack({
    required this.id,
    required this.title,
    required this.assetPath,
    required this.artist,
  });
}

/// Pustaka BGM bawaan (lihat assets/bgm/SOURCE.txt).
const kBundledBgmTracks = <BgmLibraryTrack>[
  BgmLibraryTrack(
    id: 'soft_pulse',
    title: 'Soft Pulse',
    assetPath: 'assets/bgm/soft_pulse.wav',
    artist: 'Klippod library',
  ),
  BgmLibraryTrack(
    id: 'warm_loop',
    title: 'Warm Loop',
    assetPath: 'assets/bgm/warm_loop.wav',
    artist: 'Klippod library',
  ),
  BgmLibraryTrack(
    id: 'focus_bed',
    title: 'Focus Bed',
    assetPath: 'assets/bgm/focus_bed.wav',
    artist: 'Klippod library',
  ),
  BgmLibraryTrack(
    id: 'bright_hook',
    title: 'Bright Hook',
    assetPath: 'assets/bgm/bright_hook.wav',
    artist: 'Klippod library',
  ),
  BgmLibraryTrack(
    id: 'calm_space',
    title: 'Calm Space',
    assetPath: 'assets/bgm/calm_space.wav',
    artist: 'Klippod library',
  ),
];

Future<File> materializeBgmAsset(BgmLibraryTrack track) async {
  final dir = await getTemporaryDirectory();
  final out = File(p.join(dir.path, 'klippod_bgm_${track.id}.wav'));
  if (await out.exists() && await out.length() > 64) return out;
  final data = await rootBundle.load(track.assetPath);
  await out.writeAsBytes(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    flush: true,
  );
  return out;
}
