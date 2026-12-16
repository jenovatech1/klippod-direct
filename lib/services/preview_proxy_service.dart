import 'dart:io';

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class PreviewProxyFile {
  final File file;
  final bool isProxy;
  final bool isFrameSequence;
  final String codec;
  final int sourceBytes;
  final int previewBytes;
  final List<File> frames;
  final double frameRate;
  final String diagnostic;

  const PreviewProxyFile({
    required this.file,
    required this.isProxy,
    this.isFrameSequence = false,
    required this.codec,
    required this.sourceBytes,
    required this.previewBytes,
    this.frames = const [],
    this.frameRate = 12,
    this.diagnostic = '',
  });
}

class PreviewProxyService {
  const PreviewProxyService();

  Future<PreviewProxyFile> prepare(
    File source, {
    bool includeAudio = false,
  }) async {
    if (!await source.exists()) {
      throw Exception('File preview tidak ditemukan.');
    }

    final stat = await source.stat();
    final supportDir = await getApplicationSupportDirectory();
    final proxyDir = Directory(
      p.join(supportDir.path, 'preview_proxy', includeAudio ? 'audio' : null),
    );
    await proxyDir.create(recursive: true);

    final base = p
        .basenameWithoutExtension(source.path)
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    final output = File(
      p.join(
        proxyDir.path,
        '${base}_${stat.size}_${stat.modified.millisecondsSinceEpoch}_proxy3.mp4',
      ),
    );

    if (await output.exists() && await output.length() > 0) {
      return PreviewProxyFile(
        file: output,
        isProxy: true,
        codec: 'video-cache',
        sourceBytes: stat.size,
        previewBytes: await output.length(),
      );
    }

    final cachedFrames = includeAudio
        ? null
        : await _cachedFramePreview(
            proxyDir: proxyDir,
            base: base,
            sourceBytes: stat.size,
            sourceStamp: stat.modified.millisecondsSinceEpoch,
          );
    if (cachedFrames != null) return cachedFrames;

    final stale = proxyDir.listSync().whereType<File>().where(
      (file) =>
          file.path != output.path &&
          p.basename(file.path).startsWith('${base}_'),
    );
    for (final file in stale) {
      try {
        await file.delete();
      } catch (_) {}
    }

    final diagnostics = <String>[];

    final workDir = await proxyDir.createTemp('encoding-');
    final workingFile = File(p.join(workDir.path, 'preview.mp4'));
    try {
      for (final spec in _videoAttempts(
        source: source,
        output: workingFile,
        includeAudio: includeAudio,
      )) {
        final result = await _runProxyCommand(
          args: spec.args,
          output: workingFile,
          label: spec.label,
        );
        diagnostics.add(result.diagnostic);
        if (result.ok) {
          await workingFile.rename(output.path);
          return PreviewProxyFile(
            file: output,
            isProxy: true,
            codec: spec.label,
            sourceBytes: stat.size,
            previewBytes: await output.length(),
            diagnostic: diagnostics.join('\n\n'),
          );
        }
      }
    } finally {
      try {
        await workDir.delete(recursive: true);
      } on FileSystemException catch (error) {
        debugPrint('[PreviewProxy] cleanup: $error');
      }
    }

    if (includeAudio) {
      throw Exception('Preview video dengan audio gagal disiapkan.');
    }
    final framePreview = await _prepareFramePreview(
      source: source,
      proxyDir: proxyDir,
      base: base,
      sourceBytes: stat.size,
      sourceStamp: stat.modified.millisecondsSinceEpoch,
      previousDiagnostics: diagnostics.join('\n\n'),
    );
    if (framePreview != null) return framePreview;

    throw Exception(
      'Preview ringan gagal disiapkan. ${diagnostics.join('\n\n')}',
    );
  }

  List<_ProxyAttempt> _videoAttempts({
    required File source,
    required File output,
    required bool includeAudio,
  }) {
    List<String> base({
      required String encoder,
      String format = 'yuv420p',
      List<String> extra = const [],
    }) {
      return [
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-i',
        source.path,
        '-map',
        '0:v:0',
        if (includeAudio) ...['-map', '0:a?', '-c:a', 'aac'] else '-an',
        '-vf',
        'scale=320:-2:flags=fast_bilinear,format=$format',
        '-r',
        '12',
        '-c:v',
        encoder,
        '-b:v',
        '280k',
        '-g',
        '24',
        ...extra,
        '-movflags',
        '+faststart',
        output.path,
      ];
    }

    if (Platform.isAndroid) {
      return [
        _ProxyAttempt(
          label: 'libx264-preview',
          args: base(encoder: 'libx264', extra: const ['-tag:v', 'avc1']),
        ),
      ];
    }

    return [
      _ProxyAttempt(
        label: 'libx264',
        args: base(encoder: 'libx264'),
      ),
      _ProxyAttempt(
        label: 'libopenh264',
        args: base(encoder: 'libopenh264'),
      ),
      _ProxyAttempt(
        label: 'h264',
        args: base(encoder: 'h264'),
      ),
      _ProxyAttempt(
        label: 'h264_mediacodec',
        args: base(encoder: 'h264_mediacodec', format: 'nv12'),
      ),
    ];
  }

  Future<PreviewProxyFile?> _prepareFramePreview({
    required File source,
    required Directory proxyDir,
    required String base,
    required int sourceBytes,
    required int sourceStamp,
    required String previousDiagnostics,
  }) async {
    const fps = 12.0;
    final frameDir = Directory(
      p.join(proxyDir.path, '${base}_${sourceBytes}_${sourceStamp}_frames24'),
    );
    final manifest = File(p.join(frameDir.path, '.complete'));
    final cached = await _cachedFramePreview(
      proxyDir: proxyDir,
      base: base,
      sourceBytes: sourceBytes,
      sourceStamp: sourceStamp,
    );
    if (cached != null) return cached;

    if (await frameDir.exists()) {
      await frameDir.delete(recursive: true);
    }
    await frameDir.create(recursive: true);
    final pattern = p.join(frameDir.path, 'frame_%05d.jpg');
    final result = await _runProxyCommand(
      args: [
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-i',
        source.path,
        '-vf',
        'fps=${fps.toStringAsFixed(0)},scale=320:-2:flags=fast_bilinear',
        '-q:v',
        '8',
        pattern,
      ],
      output: frameDir,
      label: 'frames24',
    );
    final frames = _listFrames(frameDir);
    if (!result.ok || frames.isEmpty) {
      try {
        if (await frameDir.exists()) await frameDir.delete(recursive: true);
      } catch (_) {}
      return null;
    }
    await manifest.writeAsString('${frames.length}');
    return PreviewProxyFile(
      file: frames.first,
      isProxy: true,
      isFrameSequence: true,
      codec: 'frames24',
      sourceBytes: sourceBytes,
      previewBytes: await _totalBytes(frames),
      frames: frames,
      frameRate: fps,
      diagnostic: '$previousDiagnostics\n\n${result.diagnostic}',
    );
  }

  Future<PreviewProxyFile?> _cachedFramePreview({
    required Directory proxyDir,
    required String base,
    required int sourceBytes,
    required int sourceStamp,
  }) async {
    const fps = 12.0;
    final frameDir = Directory(
      p.join(proxyDir.path, '${base}_${sourceBytes}_${sourceStamp}_frames24'),
    );
    final manifest = File(p.join(frameDir.path, '.complete'));
    if (!await manifest.exists()) return null;
    final frames = _listFrames(frameDir);
    if (frames.isEmpty) return null;
    return PreviewProxyFile(
      file: frames.first,
      isProxy: true,
      isFrameSequence: true,
      codec: 'frames24-cache',
      sourceBytes: sourceBytes,
      previewBytes: await _totalBytes(frames),
      frames: frames,
      frameRate: fps,
    );
  }

  List<File> _listFrames(Directory dir) {
    if (!dir.existsSync()) return const [];
    final frames =
        dir
            .listSync()
            .whereType<File>()
            .where((file) => p.extension(file.path).toLowerCase() == '.jpg')
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    return frames;
  }

  Future<int> _totalBytes(List<File> files) async {
    var total = 0;
    for (final file in files) {
      try {
        total += await file.length();
      } catch (_) {}
    }
    return total;
  }

  Future<_ProxyCommandResult> _runProxyCommand({
    required List<String> args,
    required FileSystemEntity output,
    required String label,
  }) async {
    try {
      debugPrint('[PreviewProxy] start $label -> ${output.path}');
      final session = await FFmpegKit.executeWithArguments(args);
      final rc = await session.getReturnCode();
      final logs = (await session.getLogs())
          .map((log) => log.getMessage())
          .join('\n')
          .trim();
      final hasOutput = output is Directory
          ? _listFrames(output).isNotEmpty
          : await output.exists() && await (output as File).length() > 0;
      final ok = rc != null && rc.isValueSuccess() && hasOutput;
      if (!ok) {
        debugPrint('[PreviewProxy] failed $label rc=${rc?.getValue()} $logs');
      } else {
        final bytes = output is File ? await output.length() : 0;
        debugPrint('[PreviewProxy] ok $label bytes=$bytes');
      }
      return _ProxyCommandResult(
        ok: ok,
        diagnostic:
            '[$label]\nrc=${rc?.getValue() ?? 'null'}\ncmd=${args.join(' ')}\nlogs=${logs.isEmpty ? '-' : logs}',
      );
    } catch (e) {
      debugPrint('[PreviewProxy] exception $label $e');
      try {
        if (await output.exists()) await output.delete();
      } catch (_) {}
      return _ProxyCommandResult(
        ok: false,
        diagnostic: '[$label]\nexception=$e\ncmd=${args.join(' ')}',
      );
    }
  }
}

class _ProxyCommandResult {
  final bool ok;
  final String diagnostic;

  const _ProxyCommandResult({required this.ok, required this.diagnostic});
}

class _ProxyAttempt {
  final String label;
  final List<String> args;

  const _ProxyAttempt({required this.label, required this.args});
}
