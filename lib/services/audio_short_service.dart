import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_16kb/ffprobe_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Port desktop `audio-short-constants.ts`.
const int kAudioShortMaxSec = 180;

/// Port desktop `MIN_CLIP_SEC` (AudioShortModal + api/audio-short).
const double kAudioShortMinClipSec = 5;

/// Nama folder cache — desktop `klippod-audio-short`.
const String kAudioShortDirName = 'klippod-audio-short';

const Set<String> kAudioShortAudioExt = {
  '.mp3',
  '.wav',
  '.m4a',
  '.aac',
  '.ogg',
  '.opus',
  '.flac',
};
const Set<String> kAudioShortVideoExt = {
  '.mp4',
  '.mov',
  '.mkv',
  '.webm',
  '.avi',
  '.m4v',
};

/// Ekstensi untuk file picker (audio + video).
List<String> get kAudioShortPickerExtensions => [
  for (final e in kAudioShortAudioExt) e.substring(1),
  for (final e in kAudioShortVideoExt) e.substring(1),
];

enum AudioShortMediaKind { audio, video }

/// Port `detectMediaKind` / `detectKind`.
AudioShortMediaKind detectAudioShortMediaKind(
  String filename, {
  String? mime,
}) {
  final ext = p.extension(filename).toLowerCase();
  final m = (mime ?? '').toLowerCase();
  if (m.startsWith('video/') || kAudioShortVideoExt.contains(ext)) {
    return AudioShortMediaKind.video;
  }
  return AudioShortMediaKind.audio;
}

/// Port `formatDur` (m:ss).
String formatAudioShortDur(double sec) {
  final s = math.max(0, sec.floor());
  final m = s ~/ 60;
  final r = s % 60;
  return '$m:${r.toString().padLeft(2, '0')}';
}

/// Port `clampRange` AudioShortModal (sisi UI).
({double start, double end}) clampAudioShortRange(
  double fullDur,
  double startRaw,
  double endRaw,
) {
  final full = math.max(kAudioShortMinClipSec, fullDur);
  var start = math.max(0.0, startRaw);
  var end = math.max(start + kAudioShortMinClipSec, endRaw);
  end = math.min(full, end);
  start = math.min(start, math.max(0.0, end - kAudioShortMinClipSec));
  if (end - start > kAudioShortMaxSec) {
    end = start + kAudioShortMaxSec;
    if (end > full) {
      end = full;
      start = math.max(0.0, end - kAudioShortMaxSec);
    }
  }
  if (end - start < kAudioShortMinClipSec) {
    end = math.min(full, start + kAudioShortMinClipSec);
    start = math.max(0.0, end - kAudioShortMinClipSec);
  }
  return (start: start, end: end);
}

/// Port `clampRange` api/audio-short/route.ts (sisi prepare).
({double startSec, double endSec, double clipSec}) clampAudioShortPrepareRange(
  double fullDur,
  double? startRaw,
  double? endRaw,
) {
  final full = math.max(1.0, fullDur);
  double start = math.max(
    0.0,
    (startRaw != null && startRaw.isFinite) ? startRaw : 0.0,
  );
  double end = math.max(
    start + kAudioShortMinClipSec,
    (endRaw != null && endRaw.isFinite)
        ? endRaw
        : start + math.min(kAudioShortMaxSec.toDouble(), full),
  );
  end = math.min(full, end);
  start = math.min(start, math.max(0.0, end - kAudioShortMinClipSec));
  if (end - start > kAudioShortMaxSec) {
    end = start + kAudioShortMaxSec;
    if (end > full) {
      end = full;
      start = math.max(0.0, end - kAudioShortMaxSec);
    }
  }
  if (end - start < kAudioShortMinClipSec) {
    end = math.min(full, start + kAudioShortMinClipSec);
    start = math.max(0.0, end - kAudioShortMinClipSec);
  }
  return (
    startSec: start,
    endSec: end,
    clipSec: math.max(kAudioShortMinClipSec, end - start),
  );
}

/// Port `defaultRangeForDuration`.
({double start, double end}) defaultAudioShortRange(double fullDur) {
  final end = math.min(fullDur, kAudioShortMaxSec.toDouble());
  return (start: 0, end: math.max(kAudioShortMinClipSec, end));
}

class AudioShortPrepared {
  final AudioShortMediaKind mediaKind;

  /// Salinan media sumber di cache.
  final String sourcePath;

  /// Audio: bed.mp4 (canvas gelap + suara). Video: sama dengan [sourcePath].
  final String bedPath;
  final double durationSec;
  final double sourceDurationSec;
  final double startSec;
  final double endSec;
  final String filename;

  const AudioShortPrepared({
    required this.mediaKind,
    required this.sourcePath,
    required this.bedPath,
    required this.durationSec,
    required this.sourceDurationSec,
    required this.startSec,
    required this.endSec,
    required this.filename,
  });
}

class AudioShortBed {
  final String bedPath;
  final double durationSec;
  final double startSec;
  const AudioShortBed({
    required this.bedPath,
    required this.durationSec,
    required this.startSec,
  });
}

/// Port `audio-short-cache.ts` + `audio-visual-bed.ts` + aksi `prepare` /
/// `cleanup` dari `api/audio-short/route.ts`.
class AudioShortService {
  AudioShortService({Future<Directory> Function()? rootProvider})
    : _rootProvider = rootProvider ?? getTemporaryDirectory;

  final Future<Directory> Function() _rootProvider;
  int _seq = 0;

  /// Folder khusus Make Short — di-wipe tiap generate supaya tidak menumpuk.
  Future<Directory> directory() async {
    final root = await _rootProvider();
    return Directory(p.join(root.path, kAudioShortDirName));
  }

  Future<Directory> ensureDir() async {
    final dir = await directory();
    await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> wipe() async {
    final dir = await directory();
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    await dir.create(recursive: true);
    return dir;
  }

  /// Hapus semua isi folder, boleh sisakan max 1 file (path absolut).
  Future<void> prune({String? keepPath}) async {
    final dir = await ensureDir();
    final keep = (keepPath == null || keepPath.isEmpty)
        ? null
        : p.canonicalize(keepPath);
    await _removeExcept(dir, keep == null ? const {} : {keep});
  }

  /// Sisakan hanya path di [keep] (route `keepOnlyPaths`).
  Future<void> keepOnly(List<String> keep) async {
    final dir = await ensureDir();
    await _removeExcept(dir, {for (final k in keep) p.canonicalize(k)});
  }

  Future<void> _removeExcept(Directory dir, Set<String> keep) async {
    List<FileSystemEntity> entries;
    try {
      entries = await dir.list().toList();
    } catch (_) {
      return;
    }
    for (final entry in entries) {
      if (keep.contains(p.canonicalize(entry.path))) continue;
      try {
        await entry.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<bool> isInside(String candidate) async {
    final dir = await directory();
    final rel = p.relative(
      p.canonicalize(candidate),
      from: p.canonicalize(dir.path),
    );
    return rel.isNotEmpty && !rel.startsWith('..') && !p.isAbsolute(rel);
  }

  /// Best-effort (desktop `wipeAudioShortCache`).
  Future<void> cleanup({String? keepPath}) async {
    try {
      if (keepPath != null && keepPath.isNotEmpty && await isInside(keepPath)) {
        await keepOnly([keepPath]);
      } else {
        await wipe();
      }
    } catch (_) {}
  }

  String _uniqueName(String ext) {
    _seq++;
    return '${DateTime.now().microsecondsSinceEpoch}_$_seq$ext';
  }

  Future<File> copyInto(File source, String preferredName) async {
    final dir = await ensureDir();
    final ext = p.extension(source.path).isNotEmpty
        ? p.extension(source.path)
        : (p.extension(preferredName).isNotEmpty
              ? p.extension(preferredName)
              : '.m4a');
    final dest = File(p.join(dir.path, _uniqueName(ext.toLowerCase())));
    await source.copy(dest.path);
    return dest;
  }

  /// Port `ingest`: simpan overlay mp4 ke cache Make Short.
  Future<File> ingest(File source) async {
    final dir = await ensureDir();
    final ext = p.extension(source.path).isEmpty ? '.mp4' : p.extension(source.path);
    final dest = File(p.join(dir.path, _uniqueName(ext)));
    await source.copy(dest.path);
    return dest;
  }

  /// Port `probeAudioDurationSec` (ffprobe format=duration).
  Future<double?> probeDurationSec(String filePath) async {
    try {
      final session = await FFprobeKit.getMediaInformation(filePath);
      final info = session.getMediaInformation();
      final dur = double.tryParse(info?.getDuration() ?? '');
      return (dur != null && dur.isFinite && dur > 0) ? dur : null;
    } catch (_) {
      return null;
    }
  }

  /// Port aksi `prepare`: salin media ke cache, clamp rentang,
  /// audio → bed gelap, video → file asli.
  Future<AudioShortPrepared> prepare({
    required File file,
    required String filename,
    double? startSec,
    double? endSec,
  }) async {
    final kind = detectAudioShortMediaKind(filename);
    final extRaw = p.extension(filename).toLowerCase();
    final safeExt = kind == AudioShortMediaKind.video
        ? (kAudioShortVideoExt.contains(extRaw) ? extRaw : '.mp4')
        : (kAudioShortAudioExt.contains(extRaw) ? extRaw : '.m4a');

    await wipe();
    final dir = await ensureDir();
    final media = File(p.join(dir.path, _uniqueName(safeExt)));
    await file.copy(media.path);

    final duration = await probeDurationSec(media.path);
    if (duration == null || duration < 1) {
      await wipe();
      throw Exception('Durasi media tidak terbaca.');
    }

    final range = clampAudioShortPrepareRange(
      duration,
      startSec,
      endSec ?? math.min(duration, kAudioShortMaxSec.toDouble()),
    );

    if (kind == AudioShortMediaKind.video) {
      await keepOnly([media.path]);
      return AudioShortPrepared(
        mediaKind: kind,
        sourcePath: media.path,
        bedPath: media.path,
        durationSec: range.clipSec,
        sourceDurationSec: duration,
        startSec: range.startSec,
        endSec: range.endSec,
        filename: filename,
      );
    }

    final bed = await createAudioVisualBed(
      audioPath: media.path,
      startSec: range.startSec,
      durationSec: range.clipSec,
    );
    await keepOnly([media.path, bed.bedPath]);
    return AudioShortPrepared(
      mediaKind: kind,
      sourcePath: media.path,
      bedPath: bed.bedPath,
      durationSec: bed.durationSec,
      sourceDurationSec: duration,
      startSec: range.startSec,
      endSec: range.endSec,
      filename: filename,
    );
  }

  /// Port `createAudioVisualBed`: canvas 9:16 gelap + audio user
  /// (opsional slice [startSec]..[startSec]+[durationSec]).
  Future<AudioShortBed> createAudioVisualBed({
    required String audioPath,
    required double durationSec,
    double startSec = 0,
    String outName = 'bed.mp4',
  }) async {
    final double start = math.max(0.0, startSec.isFinite ? startSec : 0.0);
    final dur = math.min(
      kAudioShortMaxSec.toDouble(),
      math.max(1.0, durationSec),
    );
    final dir = await ensureDir();
    final bedPath = p.join(dir.path, outName);

    final args = <String>[
      '-y',
      '-f',
      'lavfi',
      '-i',
      'color=c=0x12121a:s=1080x1920:d=${dur.toStringAsFixed(3)}:r=30',
      if (start > 0.01) ...['-ss', start.toStringAsFixed(3)],
      '-t',
      dur.toStringAsFixed(3),
      '-i',
      audioPath,
      '-map',
      '0:v:0',
      '-map',
      '1:a:0?',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-tune',
      'stillimage',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-b:a',
      '192k',
      '-shortest',
      '-t',
      dur.toStringAsFixed(3),
      '-movflags',
      '+faststart',
      bedPath,
    ];
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess() || !await File(bedPath).exists()) {
      final logs = (await session.getLogs()).map((l) => l.getMessage()).join('\n');
      final tail = logs.length > 800 ? logs.substring(logs.length - 800) : logs;
      throw Exception(tail.isEmpty ? 'ffmpeg exit ${rc?.getValue() ?? -1}' : tail);
    }
    return AudioShortBed(bedPath: bedPath, durationSec: dur, startSec: start);
  }
}
