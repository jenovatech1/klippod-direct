import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class ExternalImportPayload {
  const ExternalImportPayload({
    required this.kind,
    this.file,
    this.files = const [],
    this.title,
    this.source,
    this.hooksJson,
    this.youtubeUrl,
    this.transcript,
    this.sourceChannel,
  });

  /// `video`, `clips`, atau `thread` (audio clip-thread dari YT Downloader).
  final String kind;
  final File? file;
  final List<File> files;
  final String? title;
  final String? source;
  final String? hooksJson;
  final String? youtubeUrl;
  final String? transcript;

  /// YouTube channel / author for caption credit (`Sumber: <channel>`).
  /// Prefer this over [hooksJson] `sourceChannel` / `channelName`.
  final String? sourceChannel;
}

/// Import video dari app lain (share / deep link / Open with).
class ExternalVideoImport {
  static const _method = MethodChannel('com.jenovatech.klippod/import');
  static const _events = EventChannel('com.jenovatech.klippod/import_events');

  static StreamSubscription<dynamic>? _sub;
  static bool _started = false;

  static Future<void> start({
    required Future<void> Function(ExternalImportPayload payload) onImport,
    void Function(String message)? onError,
  }) async {
    if (_started) return;
    _started = true;

    Future<void> handle(dynamic raw) async {
      if (raw is! Map) return;
      final map = Map<Object?, Object?>.from(raw);
      final err = map['error']?.toString();
      if (err != null && err.isNotEmpty) {
        onError?.call(err);
        return;
      }
      final kind = (map['kind']?.toString() ?? 'video').toLowerCase();
      if (kind == 'thread') {
        final path = map['path']?.toString();
        File? file;
        if (path != null && path.isNotEmpty) {
          file = File(path);
          if (!await file.exists()) file = null;
        }
        String? transcript = map['transcript']?.toString();
        final rawJson = map['hooksJson']?.toString();
        if ((transcript == null || transcript.isEmpty) &&
            rawJson != null &&
            rawJson.isNotEmpty) {
          try {
            final decoded = jsonDecode(rawJson);
            if (decoded is Map && decoded['transcript'] != null) {
              final t = decoded['transcript'];
              if (t is String) {
                transcript = t;
              } else if (t is Map && t['text'] is String) {
                transcript = t['text'] as String;
              }
            }
          } catch (_) {}
        }
        if (file == null &&
            (transcript == null || transcript.isEmpty) &&
            !_hooksHasThreads(rawJson)) {
          onError?.call('Hasil clip thread tidak ditemukan.');
          return;
        }
        await onImport(
          ExternalImportPayload(
            kind: 'thread',
            file: file,
            files: file == null ? const [] : [file],
            title: map['title']?.toString(),
            source: map['source']?.toString(),
            hooksJson: rawJson,
            youtubeUrl: map['youtubeUrl']?.toString(),
            transcript: transcript,
            sourceChannel: _pickSourceChannel(map, rawJson),
          ),
        );
        return;
      }
      if (kind == 'clips') {
        final rawPaths = map['paths'];
        final paths = <String>[];
        if (rawPaths is List) {
          for (final p in rawPaths) {
            final s = p?.toString();
            if (s != null && s.isNotEmpty) paths.add(s);
          }
        }
        final files = <File>[];
        for (final p in paths) {
          final f = File(p);
          if (await f.exists()) files.add(f);
        }
        if (files.isEmpty) {
          onError?.call('File klip tidak ditemukan.');
          return;
        }
        final hooksJson = map['hooksJson']?.toString();
        await onImport(
          ExternalImportPayload(
            kind: 'clips',
            files: files,
            file: files.first,
            title: map['title']?.toString(),
            source: map['source']?.toString(),
            hooksJson: hooksJson,
            youtubeUrl: map['youtubeUrl']?.toString(),
            sourceChannel: _pickSourceChannel(map, hooksJson),
          ),
        );
        return;
      }

      final path = map['path']?.toString();
      if (path == null || path.isEmpty) return;
      final file = File(path);
      if (!await file.exists()) {
        onError?.call('File import tidak ditemukan.');
        return;
      }
      await onImport(
        ExternalImportPayload(
          kind: 'video',
          file: file,
          files: [file],
          title: map['title']?.toString(),
          source: map['source']?.toString(),
        ),
      );
    }

    try {
      final initial = await _method.invokeMethod<dynamic>('getInitialImport');
      await handle(initial);
    } catch (_) {}

    _sub = _events.receiveBroadcastStream().listen(
      (event) {
        unawaited(handle(event));
      },
      onError: (e) => onError?.call(e.toString()),
    );
  }

  static void dispose() {
    _sub?.cancel();
    _sub = null;
    _started = false;
  }

  static bool _hooksHasThreads(String? raw) {
    if (raw == null || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map &&
          decoded['threads'] is List &&
          (decoded['threads'] as List).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Intent extras first, then hooksJson `sourceChannel` / `channelName`.
  static String? _pickSourceChannel(Map<Object?, Object?> map, String? hooksJson) {
    for (final key in const ['sourceChannel', 'channelName']) {
      final direct = map[key]?.toString().trim();
      if (direct != null &&
          direct.isNotEmpty &&
          direct.toLowerCase() != 'youtube') {
        return direct;
      }
    }
    if (hooksJson == null || hooksJson.isEmpty) return null;
    try {
      final decoded = jsonDecode(hooksJson);
      if (decoded is! Map) return null;
      for (final key in const ['sourceChannel', 'channelName']) {
        final v = decoded[key]?.toString().trim();
        if (v != null && v.isNotEmpty && v.toLowerCase() != 'youtube') {
          return v;
        }
      }
    } catch (_) {}
    return null;
  }
}
