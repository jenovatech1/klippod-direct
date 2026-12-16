import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:klippod/services/preview_proxy_service.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:video_player/video_player.dart';

class PlayerSheet extends StatefulWidget {
  final String path;
  final String? previewPath;
  final String title;

  const PlayerSheet({
    super.key,
    required this.path,
    this.previewPath,
    required this.title,
  });

  @override
  State<PlayerSheet> createState() => _PlayerSheetState();
}

class _PlayerSheetState extends State<PlayerSheet> {
  VideoPlayerController? _controller;
  PreviewProxyFile? _preview;
  Timer? _frameTimer;
  int _frameIndex = 0;
  bool _framePlaying = false;
  bool _error = false;
  String _status = 'Menyiapkan preview ringan...';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final cachedPreview = widget.previewPath == null
          ? null
          : File(widget.previewPath!);
      if (cachedPreview != null && await cachedPreview.exists()) {
        setState(() => _status = 'Membuka preview ringan...');
        await _initVideoController(cachedPreview, lightweight: true);
        return;
      }

      final preview = await const PreviewProxyService().prepare(
        File(widget.path),
      );
      if (!mounted) return;
      setState(() => _preview = preview);

      if (preview.isFrameSequence) {
        _startFramePreview();
        return;
      }

      await _initVideoController(preview.file);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = true);
    }
  }

  Future<void> _initVideoController(
    File file, {
    bool lightweight = false,
  }) async {
    final c = VideoPlayerController.file(
      file,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    await c.initialize().timeout(
      const Duration(seconds: 20),
      onTimeout: () => throw Exception('Timeout'),
    );
    if (!mounted) {
      await c.dispose();
      return;
    }
    setState(() {
      _controller = c;
      _status = lightweight || _preview?.isProxy == true
          ? 'Memutar preview ringan'
          : 'Memutar preview';
    });
    await c.play();
    if (mounted) setState(() {});
  }

  void _startFramePreview() {
    final preview = _preview;
    if (preview == null || preview.frames.isEmpty) {
      setState(() => _error = true);
      return;
    }
    setState(() {
      _framePlaying = true;
      _status = 'Memutar preview ringan tanpa audio';
    });
    _frameTimer?.cancel();
    final frameMs = (1000 / preview.frameRate).round().clamp(33, 250);
    _frameTimer = Timer.periodic(Duration(milliseconds: frameMs), (_) {
      if (!mounted || !_framePlaying) return;
      setState(() {
        _frameIndex = (_frameIndex + 1) % preview.frames.length;
      });
    });
  }

  void _toggleFramePreview() {
    setState(() => _framePlaying = !_framePlaying);
  }

  @override
  void dispose() {
    _frameTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Preview hasil render',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.title,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_error)
            const SizedBox(
              height: 320,
              child: Center(child: Text('Gagal menyiapkan preview')),
            )
          else if (c == null)
            _preview?.isFrameSequence == true
                ? _FrameSequencePreview(
                    preview: _preview!,
                    frameIndex: _frameIndex,
                    playing: _framePlaying,
                    status: _status,
                    onToggle: _toggleFramePreview,
                  )
                : SizedBox(
                    height: 320,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 12),
                          Text(
                            _status,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  )
          else ...[
            AspectRatio(
              aspectRatio: c.value.aspectRatio,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: VideoPlayer(c),
              ),
            ),
            const SizedBox(height: 10),
            VideoProgressIndicator(c, allowScrubbing: true),
            const SizedBox(height: 6),
            Text(_status, style: Theme.of(context).textTheme.bodySmall),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: Icon(
                    c.value.isPlaying ? Icons.pause : Icons.play_arrow,
                  ),
                  onPressed: () {
                    setState(() {
                      c.value.isPlaying ? c.pause() : c.play();
                    });
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _FrameSequencePreview extends StatelessWidget {
  final PreviewProxyFile preview;
  final int frameIndex;
  final bool playing;
  final String status;
  final VoidCallback onToggle;

  const _FrameSequencePreview({
    required this.preview,
    required this.frameIndex,
    required this.playing,
    required this.status,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final frames = preview.frames;
    final safeIndex = frames.isEmpty
        ? 0
        : frameIndex.clamp(0, frames.length - 1);
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Container(
            height: 320,
            width: double.infinity,
            color: Colors.black,
            alignment: Alignment.center,
            child: frames.isEmpty
                ? const Text('Preview tidak tersedia')
                : Image.file(
                    frames[safeIndex],
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
          ),
        ),
        const SizedBox(height: 10),
        LinearProgressIndicator(
          value: frames.isEmpty ? 0 : (safeIndex + 1) / frames.length,
          minHeight: 4,
        ),
        const SizedBox(height: 6),
        Text(status, style: Theme.of(context).textTheme.bodySmall),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              icon: Icon(playing ? Icons.pause : Icons.play_arrow),
              onPressed: onToggle,
            ),
          ],
        ),
      ],
    );
  }
}
