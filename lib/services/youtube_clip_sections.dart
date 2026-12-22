import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:youtube_explode_dart/youtube_explode_dart.dart'
    show VideoUnplayableException;

typedef MediaPart = ({Uri uri, Duration start, Duration end});

/// Only standalone segments from a completed VOD are safe to fetch in isolation.
List<MediaPart> parseYoutubeVod(Uri playlist, String body) {
  final lines = body.split('\n').map((l) => l.trim()).toList();
  if (lines.first != '#EXTM3U' ||
      !lines.contains('#EXT-X-ENDLIST') ||
      lines.any(
        (l) => [
          '#EXT-X-KEY:',
          '#EXT-X-MAP:',
          '#EXT-X-BYTERANGE:',
          '#EXT-X-GAP',
          '#EXT-X-DISCONTINUITY',
        ].any(l.startsWith),
      )) {
    throw const FormatException('Format potongan video ini belum didukung.');
  }
  final parts = <MediaPart>[];
  var time = Duration.zero;
  Duration? pending;
  for (final line in lines) {
    if (line.startsWith('#EXTINF:')) {
      final seconds = double.tryParse(line.substring(8).split(',').first);
      if (seconds == null ||
          !seconds.isFinite ||
          seconds <= 0 ||
          pending != null) {
        throw const FormatException('Durasi segmen YouTube tidak valid.');
      }
      pending = Duration(microseconds: (seconds * 1000000).round());
    } else if (line.isNotEmpty && !line.startsWith('#')) {
      final uri = playlist.resolve(line);
      if (pending == null || uri.scheme != 'https') {
        throw const FormatException('Segmen YouTube tidak didukung.');
      }
      final end = time + pending;
      parts.add((uri: uri, start: time, end: end));
      time = end;
      pending = null;
    }
  }
  if (parts.isEmpty || pending != null) {
    throw const FormatException('Daftar potongan kosong.');
  }
  return parts;
}

List<MediaPart> partsForRange(
  List<MediaPart> parts,
  Duration start,
  Duration end,
) {
  if (parts.isEmpty ||
      start < Duration.zero ||
      end <= start ||
      end > parts.last.end + const Duration(milliseconds: 500)) {
    throw const FormatException('Rentang di luar durasi video.');
  }
  final picked = parts
      .where((part) => part.end > start && part.start < end)
      .toList();
  if (picked.isEmpty) throw const FormatException('Rentang video kosong.');
  return picked;
}

class YoutubeDownloadInterrupted implements Exception {
  const YoutubeDownloadInterrupted([this.status]);
  final int? status;
  bool get expired => const {401, 403, 404, 410}.contains(status);
  @override
  String toString() => expired
      ? 'Tautan unduhan tidak tersedia. Coba lanjutkan untuk memperbaruinya.'
      : status == 429
      ? 'YouTube membatasi permintaan. Tunggu sebentar lalu lanjutkan.'
      : 'Koneksi ke server YouTube terputus. Periksa jaringan lalu lanjutkan.';
}

String youtubeFailureMessage(Object error) {
  if (error is YoutubeDownloadInterrupted) return error.toString();
  if (error is FileSystemException) {
    return 'Gagal menyimpan file. Periksa ruang kosong perangkat.';
  }
  if (error is http.ClientException ||
      error is IOException ||
      error is TimeoutException) {
    return 'Koneksi ke YouTube terputus. Periksa jaringan lalu coba lagi.';
  }
  if (error is VideoUnplayableException) return youtubeBlockedMessage(error);
  final message = error is FormatException
      ? error.message
      : error
            .toString()
            .replaceAll('Exception: ', '')
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .take(6)
            .join('\n');
  if (RegExp(
    r'https?://|googlevideo|videoplayback|[?&]key=|uri=',
    caseSensitive: false,
  ).hasMatch(message)) {
    return 'YouTube tidak dapat memuat video. Coba lagi sebentar.';
  }
  return message;
}

/// YouTube menolak memutar video untuk Klippod (sering cek bot per jaringan,
/// bukan link salah). Sertakan alasan asli supaya bisa dilacak.
String youtubeBlockedMessage(Object error) {
  final raw = error.toString().replaceAll('Exception: ', '');
  final reason = raw
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !RegExp(r'https?://').hasMatch(l))
      .take(3)
      .join(' · ');
  return 'YouTube belum mengizinkan Klippod memutar video ini dari jaringan kamu. '
      'Biasanya sementara: tunggu 1–2 menit lalu Coba lagi, ganti WiFi/data seluler, atau matikan VPN.'
      '${reason.isEmpty ? '' : '\nDetail: $reason'}';
}

typedef ClipTracks = ({Uri video, Uri audio});

/// One instance per video and pair of track IDs. Renewed URLs change their
/// signatures, but only segments of the same track and time span are reused.
class YoutubeClipSections {
  YoutubeClipSections(
    this.client,
    this.folder, {
    this.onRetry,
    this.isCancelled,
    this.retryDelay = const Duration(seconds: 1),
  });
  final http.Client client;
  final Directory folder;
  final void Function(int attempt)? onRetry;
  final bool Function()? isCancelled;
  final Duration retryDelay;
  final _playlists = <Uri, List<MediaPart>>{};
  final _files = <(String, Duration, Duration), File>{};
  static const _timeout = Duration(seconds: 35);
  int received = 0;
  int _sequence = 0;

  void _checkActive() {
    if (isCancelled?.call() == true) throw const HttpException('Dibatalkan.');
  }

  Future<T> _retry<T>(Future<T> Function() action) async {
    for (var attempt = 0; ; attempt++) {
      _checkActive();
      try {
        return await action();
      } catch (error) {
        if (error is YoutubeDownloadInterrupted) {
          final code = error.status;
          if (code != null && code != 408 && code < 500) rethrow;
        } else if (error is! http.ClientException &&
            error is! SocketException &&
            error is! HttpException &&
            error is! TimeoutException &&
            error is! TlsException) {
          rethrow;
        }
        _checkActive();
        if (attempt == 3) throw const YoutubeDownloadInterrupted();
        onRetry?.call(attempt + 1);
        await Future<void>.delayed(retryDelay * (1 << attempt));
      }
    }
  }

  Future<List<MediaPart>> _playlist(Uri uri) async {
    if (_playlists.containsKey(uri)) return _playlists[uri]!;
    return _playlists[uri] = await _retry(() async {
      final response = await client.get(uri).timeout(_timeout);
      if (response.statusCode != 200) {
        throw YoutubeDownloadInterrupted(response.statusCode);
      }
      return parseYoutubeVod(uri, response.body);
    });
  }

  Future<File> _fetch(MediaPart part, String track) async {
    final key = (track, part.start, part.end);
    final cached = _files[key];
    if (cached != null && await cached.exists()) return cached;
    return _retry(() async {
      final response = await client
          .send(http.Request('GET', part.uri))
          .timeout(_timeout);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        throw YoutubeDownloadInterrupted(response.statusCode);
      }
      final file = File(p.join(folder.path, 'part_${_sequence++}.ts'));
      try {
        // Keep network failures separate from disk writes. IOSink.addStream
        // can close on a stream error and hide the original exception.
        final sink = await file.open(mode: FileMode.write);
        try {
          await for (final chunk in response.stream.timeout(_timeout)) {
            await sink.writeFrom(chunk);
          }
        } finally {
          await sink.close();
        }
        final bytes = await file.length();
        if (bytes == 0 ||
            (response.contentLength != null &&
                bytes != response.contentLength)) {
          throw const YoutubeDownloadInterrupted();
        }
        received += bytes;
        return _files[key] = file;
      } catch (_) {
        if (await file.exists()) await file.delete();
        rethrow;
      }
    });
  }

  /// Return local-only FFmpeg arguments. No remote URL can trigger a full download in FFmpeg.
  Future<List<String>> prepare({
    required Uri video,
    required Uri audio,
    required Duration start,
    required Duration end,
    required File output,
    required void Function(int done, int total) progress,
  }) async {
    final vp = partsForRange(await _playlist(video), start, end);
    final ap = partsForRange(await _playlist(audio), start, end);
    var done = 0;
    final total = vp.length + ap.length;
    progress(0, total);
    Future<String> localList(List<MediaPart> parts, String name) async {
      final target = parts
          .map((x) => (x.end - x.start).inMicroseconds)
          .reduce(math.max);
      final buf = StringBuffer(
        '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:${(target / 1000000).ceil()}\n#EXT-X-MEDIA-SEQUENCE:0\n',
      );
      for (final part in parts) {
        final file = await _fetch(part, name);
        buf.writeln(
          '#EXTINF:${(part.end - part.start).inMicroseconds / 1000000},',
        );
        buf.writeln(p.basename(file.path));
        progress(++done, total);
      }
      buf.writeln('#EXT-X-ENDLIST');
      final playlist = File(p.join(folder.path, name));
      await playlist.writeAsString(buf.toString());
      return playlist.path;
    }

    final vl = await localList(vp, 'video.m3u8');
    final al = await localList(ap, 'audio.m3u8');
    String seconds(Duration d) =>
        (d.inMicroseconds / 1000000).toStringAsFixed(6);
    return [
      '-y',
      // Seeking inside a short HLS playlist can skip to the next keyframe.
      // Decode the selected segments and trim each track from its own origin.
      '-i',
      vl,
      '-i',
      al,
      '-vf',
      'trim=start=${seconds(start - vp.first.start)},setpts=PTS-STARTPTS',
      '-af',
      'atrim=start=${seconds(start - ap.first.start)},asetpts=PTS-STARTPTS',
      '-t',
      seconds(end - start),
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-crf',
      '18',
      '-threads',
      '2',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-movflags',
      '+faststart',
      output.path,
    ];
  }
}

/// Resume one batch without re-encoding completed clips or re-opening the picker.
class YoutubeSectionSession {
  YoutubeSectionSession(this.downloader, this.tracks, this.renew);
  final YoutubeClipSections downloader;
  ClipTracks tracks;
  final Future<ClipTracks> Function() renew;
  final completed = <File>[];
  bool _mustRenew = false;

  Future<List<String>> prepare({
    required Duration start,
    required Duration end,
    required File output,
    required void Function(int, int) progress,
  }) async {
    var renewed = false;
    while (true) {
      if (_mustRenew) {
        try {
          tracks = await renew();
        } on Exception {
          throw const YoutubeDownloadInterrupted(403);
        }
        _mustRenew = false;
        renewed = true;
      }
      try {
        return await downloader.prepare(
          video: tracks.video,
          audio: tracks.audio,
          start: start,
          end: end,
          output: output,
          progress: progress,
        );
      } on YoutubeDownloadInterrupted catch (error) {
        _mustRenew = error.expired;
        if (!_mustRenew || renewed) rethrow;
      }
    }
  }
}
