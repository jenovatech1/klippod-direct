import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/clip_models.dart';

typedef Moment = (int, int);
bool alreadyClipped(Iterable<Moment> old, ClipSegment clip) {
  final start = clip.start!.inMilliseconds, end = clip.end!.inMilliseconds;
  return old.any(
    (r) => min(r.$2, end) - max(r.$1, start) >= (end - start) * .8,
  );
}

class DirectActivity {
  static Future<void>? _pending;
  static Future<File> _file() async => File(
    p.join(
      (await getApplicationSupportDirectory()).path,
      'direct-activity-v1.json',
    ),
  );
  static Future<List<Map<String, dynamic>>> _read() async {
    final f = await _file();
    if (!await f.exists()) return [];
    return (jsonDecode(await f.readAsString()) as List)
        .cast<Map<String, dynamic>>();
  }

  static Future<List<Map<String, dynamic>>> read() async {
    await _pending;
    try {
      return await _read();
    } catch (_) {
      return [];
    }
  }

  static Future<void> record(
    String type, {
    String title = '',
    String id = '',
    List<ClipSegment> ranges = const [],
  }) {
    final row = {
      'type': type,
      'at': DateTime.now().millisecondsSinceEpoch,
      'title': title,
      'id': id,
      'ranges': [
        for (final c in ranges)
          [c.start!.inMilliseconds, c.end!.inMilliseconds],
      ],
    };
    final write = (_pending ?? Future<void>.value())
        .then((_) async {
          final items = await _read();
          final file = await _file();
          final tmp = File('${file.path}.tmp');
          await tmp.writeAsString(jsonEncode([row, ...items.take(999)]));
          await tmp.rename(file.path);
        })
        .catchError((Object _) {});
    _pending = write;
    return write.whenComplete(() {
      if (identical(write, _pending)) _pending = null;
    });
  }

  static Future<List<Moment>> history(String id) async => [
    for (final item in await read())
      if (item['id'] == id)
        for (final r in item['ranges'] as List) (r[0] as int, r[1] as int),
  ];
}

class YoutubeAnalysis {
  static String key(List<Object?> values) =>
      sha256.convert(utf8.encode(jsonEncode(values))).toString();
  static Future<File> _file(String id) async => File(
    p.join(
      (await getTemporaryDirectory()).path,
      'yt_analysis_v1',
      '${key([id])}.json',
    ),
  );
  static Future<(TranscriptResult?, List<ClipSegment>)> read(
    String id,
    String signature,
  ) async {
    try {
      final f = await _file(id);
      if (!await f.exists() ||
          DateTime.now().difference(await f.lastModified()).inDays >= 7) {
        return (null, <ClipSegment>[]);
      }
      final m = jsonDecode(await f.readAsString());
      final cues = [for (final c in m['cues']) SubtitleCue.fromJson(c)];
      final clips = <ClipSegment>[];
      if (m['signature'] == signature) {
        for (final c in m['clips']) {
          clips.add(
            ClipSegment(
              index: clips.length,
              start: Duration(milliseconds: c[0]),
              end: Duration(milliseconds: c[1]),
              caption: c[2],
              hookScore: (c[3] as num?)?.toDouble(),
            ),
          );
        }
      }
      return (
        cues.isEmpty
            ? null
            : TranscriptResult(
                text: cues.map((c) => c.text).join(' '),
                cues: cues,
              ),
        clips,
      );
    } catch (_) {
      return (null, <ClipSegment>[]);
    }
  }

  static Future<void> write(
    String id,
    String signature,
    TranscriptResult? tr,
    List<ClipSegment> clips,
  ) async {
    try {
      final f = await _file(id);
      await f.parent.create(recursive: true);
      final body = jsonEncode({
        'signature': signature,
        'cues': [for (final c in tr?.cues ?? <SubtitleCue>[]) c.toJson()],
        'clips': [
          for (final c in clips)
            [
              c.start!.inMilliseconds,
              c.end!.inMilliseconds,
              c.caption,
              c.hookScore,
            ],
        ],
      });
      if (body.length > 4000000) return;
      await f.writeAsString(body);
    } catch (_) {}
  }
}

// Only touch known temporary artifacts, never project sources or exported media.
Future<void> cleanYoutubeTemp(Directory dir, DateTime now) async {
  final caches = <File>[];
  await for (final entry in dir.list(followLinks: false)) {
    if (entry is! Directory) continue;
    final name = p.basename(entry.path);
    try {
      if (name == 'yt_analysis_v1') {
        await for (final f in entry.list(followLinks: false)) {
          if (f is File &&
              RegExp(r'^[a-f0-9]{64}\.json$').hasMatch(p.basename(f.path))) {
            caches.add(f);
          }
        }
        continue;
      }
      if (!RegExp(r'^yt_(preview|speech|import)_[\w-]+$').hasMatch(name)) {
        continue;
      }
      if (now.difference((await entry.stat()).modified).inHours < 24) continue;
      await for (final f in entry.list(followLinks: false)) {
        if (f is File &&
            RegExp(
              r'^(preview\.m3u8|source\.audio|speech\.m4a|part_\d+\.ts|(video|audio)\.(track|m3u8))$',
            ).hasMatch(p.basename(f.path)) &&
            now.difference(await f.lastModified()).inHours >= 24) {
          await f.delete();
        }
      }
      if (await entry.list().isEmpty) await entry.delete();
    } on FileSystemException {
      continue;
    }
  }
  final dates = <File, DateTime>{};
  for (final f in caches) {
    dates[f] = await f.lastModified();
  }
  caches.sort((a, b) => dates[b]!.compareTo(dates[a]!));
  for (final (i, f) in caches.indexed) {
    if (i >= 12 || now.difference(dates[f]!).inDays >= 7) await f.delete();
  }
}
