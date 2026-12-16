import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:path_provider/path_provider.dart';

/// Thumbnail proyek via 1 frame FFmpeg (tanpa ExoPlayer) — mencegah OOM di home.
class ProjectThumbnailService {
  ProjectThumbnailService._();
  static final ProjectThumbnailService instance = ProjectThumbnailService._();

  static const _thumbWidth = 208;
  Directory? _cacheDir;
  Future<void> _queue = Future.value();

  Future<Directory> _dir() async {
    final cached = _cacheDir;
    if (cached != null) return cached;
    final root = await getApplicationSupportDirectory();
    final dir = Directory('${root.path}/project_thumbs');
    if (!await dir.exists()) await dir.create(recursive: true);
    _cacheDir = dir;
    return dir;
  }

  String _cacheKey(String videoPath, int mtimeMs) {
    // Cukup unik per path+mtime, aman untuk nama file.
    final safe = videoPath
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .hashCode
        .toRadixString(16);
    return '${safe}_$mtimeMs';
  }

  /// Ambil path JPEG thumbnail (cache). Null kalau gagal.
  Future<String?> getThumbnailPath(String videoPath) {
    final completer = Completer<String?>();
    _queue = _queue.then((_) async {
      try {
        final path = await _extractLocked(videoPath);
        if (!completer.isCompleted) completer.complete(path);
      } catch (_) {
        if (!completer.isCompleted) completer.complete(null);
      }
    });
    return completer.future;
  }

  Future<String?> _extractLocked(String videoPath) async {
    final source = File(videoPath);
    if (!await source.exists()) return null;
    final stat = await source.stat();
    final key = _cacheKey(videoPath, stat.modified.millisecondsSinceEpoch);
    final dir = await _dir();
    final out = File('${dir.path}/$key.jpg');
    if (await out.exists() && await out.length() > 0) return out.path;

    // Seek ringan (~0.5s) supaya bukan frame hitam; 1 frame kecil.
    final args = <String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-ss',
      '0.5',
      '-i',
      videoPath,
      '-frames:v',
      '1',
      '-vf',
      'scale=$_thumbWidth:-2',
      '-q:v',
      '5',
      out.path,
    ];
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess() || !await out.exists()) {
      if (await out.exists()) {
        try {
          await out.delete();
        } catch (_) {}
      }
      return null;
    }
    return out.path;
  }
}
