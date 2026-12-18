import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:klippod/utils/api_key_link.dart';

class YoutubePreview extends StatefulWidget {
  const YoutubePreview({
    super.key,
    required this.video,
    required this.sources,
    this.start,
    this.end,
  });
  final Duration? start, end;
  final Video video;
  final Future<StreamManifest> Function() sources;
  @override
  State<YoutubePreview> createState() => YoutubePreviewState();
}

class YoutubePreviewState extends State<YoutubePreview> {
  @override
  void initState() {
    super.initState();
    if (widget.start != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _play();
      });
    }
  }

  Future<void> pause() async {
    await _player?.pause();
  }

  void _limit() {
    final player = _player;
    if (player == null || widget.end == null) return;
    if (player.value.isPlaying && player.value.position >= widget.end!) {
      player.pause().ignore();
    }
  }

  Future<void> _resume() async {
    final player = _player!;
    if (widget.start != null &&
        (player.value.position >= widget.end! ||
            player.value.position < widget.start!)) {
      await player.seekTo(widget.start!);
    }
    if (mounted) await player.play();
  }

  VideoPlayerController? _player;
  Directory? _folder;
  bool _loading = false;
  bool _failed = false;

  @override
  void dispose() {
    final folder = _folder;
    final player = _player;
    player?.removeListener(_limit);
    Future<void> close() async {
      await player?.dispose();
      if (folder != null && await folder.exists()) {
        await folder.delete(recursive: true);
      }
    }

    close().ignore();
    super.dispose();
  }

  Future<void> _play() async {
    setState(() => _loading = true);
    try {
      final manifest = await widget.sources();
      if (!mounted) return;
      final streams = manifest.hls.whereType<HlsVideoStreamInfo>().toList();
      final video =
          streams.where((s) => s.videoResolution.height == 360).firstOrNull ??
          streams.firstOrNull;
      final audio = manifest.hls
          .whereType<HlsAudioStreamInfo>()
          .where((s) => s.tag == video?.audioItag)
          .firstOrNull;
      late VideoPlayerController player;
      if (video != null && audio != null) {
        final folder = await (await getTemporaryDirectory()).createTemp(
          'yt_preview_',
        );
        if (!mounted) {
          await folder.delete();
          return;
        }
        _folder = folder;
        final master = File('${folder.path}/preview.m3u8');
        await master.writeAsString(
          '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="sound",NAME="Audio",DEFAULT=YES,AUTOSELECT=YES,URI="${audio.url}"\n#EXT-X-STREAM-INF:BANDWIDTH=${video.bitrate.bitsPerSecond + audio.bitrate.bitsPerSecond},AUDIO="sound"\n${video.url}\n',
        );
        if (!mounted) return;
        player = VideoPlayerController.file(master);
      } else {
        final muxed = manifest.muxed.firstOrNull;
        if (muxed == null) throw StateError('Preview tidak tersedia');
        player = VideoPlayerController.networkUrl(muxed.url);
      }
      _player = player;
      await player.initialize().timeout(const Duration(seconds: 18));
      if (!mounted) return;
      if (widget.start != null) {
        await player.seekTo(widget.start!);
        if (!mounted) return;
        player.addListener(_limit);
      }
      if (mounted) await player.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    if (_failed) {
      return OutlinedButton.icon(
        onPressed: () => openApiKeyLink(context, widget.video.url),
        icon: const Icon(Icons.open_in_new),
        label: const Text('Tonton preview di YouTube'),
      );
    }
    if (player != null && player.value.isInitialized && !_loading) {
      return ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: player,
        builder: (_, value, child) {
          if (value.hasError) {
            return TextButton(
              onPressed: () => openApiKeyLink(context, widget.video.url),
              child: const Text('Tonton di YouTube'),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: AspectRatio(aspectRatio: value.aspectRatio, child: child)),
              Row(
                children: [
                  IconButton(
                    tooltip: value.isPlaying ? 'Jeda' : 'Putar',
                    onPressed: value.isPlaying ? player.pause : _resume,
                    icon: Icon(
                      value.isPlaying ? Icons.pause : Icons.play_arrow,
                    ),
                  ),
                  Expanded(
                    child: widget.start == null
                        ? VideoProgressIndicator(player, allowScrubbing: true)
                        : Slider(
                            value:
                                ((value.position - widget.start!)
                                            .inMilliseconds /
                                        (widget.end! - widget.start!)
                                            .inMilliseconds)
                                    .clamp(0.0, 1.0),
                            onChanged: (v) => player.seekTo(
                              widget.start! + (widget.end! - widget.start!) * v,
                            ),
                          ),
                  ),
                ],
              ),
            ],
          );
        },
        child: VideoPlayer(player),
      );
    }
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.network(
            widget.video.thumbnails.highResUrl,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black),
          ),
          Center(
            child: _loading
                ? const CircularProgressIndicator()
                : IconButton.filled(
                    tooltip: 'Putar preview',
                    iconSize: 32,
                    onPressed: _play,
                    icon: const Icon(Icons.play_arrow_rounded),
                  ),
          ),
        ],
      ),
    );
  }
}
