import '../ui/creator_page.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:klippod/services/preview_proxy_service.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:video_player/video_player.dart';

class PlayerPage extends StatefulWidget {
  final String path;
  final String title;

  const PlayerPage({super.key, required this.path, required this.title});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? _controller;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  Future<void> _init() async {
    try {
      final source = File(widget.path);
      VideoPlayerController create(File file) => VideoPlayerController.file(
        file,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
        viewType: Platform.isAndroid
            ? VideoViewType.platformView
            : VideoViewType.textureView,
      );
      var controller = create(source);
      try {
        await controller.initialize();
      } catch (_) {
        await controller.dispose();
        if (!mounted) return;
        final proxy = await const PreviewProxyService().prepare(source, includeAudio: true);
        if (!mounted) return;
        controller = create(proxy.file);
        try {
          await controller.initialize();
        } catch (_) {
          await controller.dispose();
          rethrow;
        }
      }
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
      await controller.play();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _error = true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: Text(widget.title),
      ),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          SafeArea(
        child: Center(
          child: _error
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Gagal memuat video',
                      style: TextStyle(color: Colors.white),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () {
                        setState(() {
                          _error = false;
                          _controller = null;
                        });
                        _init();
                      },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Coba lagi'),
                    ),
                  ],
                )
              : controller == null
              ? const CircularProgressIndicator(color: AppTheme.accent)
              : Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: controller.value.aspectRatio,
                          child: VideoPlayer(controller),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          VideoProgressIndicator(
                            controller,
                            allowScrubbing: true,
                            colors: const VideoProgressColors(
                              playedColor: AppTheme.accent,
                              bufferedColor: Colors.white24,
                              backgroundColor: Colors.white12,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(alignment:WrapAlignment.center,crossAxisAlignment:WrapCrossAlignment.center,spacing:10,children:[
                          IconButton.filled(
                            onPressed: () {
                              setState(() {
                                controller.value.isPlaying
                                    ? controller.pause()
                                    : controller.play();
                              });
                            },
                            icon: Icon(
                              controller.value.isPlaying
                                  ? Icons.pause
                                  : Icons.play_arrow,
                            ),
                          ),
                          OutlinedButton.icon(icon:const Icon(Icons.person_outline),label:const Text('Hapus latar'),
                          onPressed:()async{
                            await controller.pause();
                            if(!mounted)return;
                            setState((){});
                            await Navigator.of(this.context).push(MaterialPageRoute(builder:(_)=>CreatorPage(source:widget.path,title:widget.title,startWithBackground:true)));
                          }),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
          ),
        ),
        ],
      ),
    );
  }
}
