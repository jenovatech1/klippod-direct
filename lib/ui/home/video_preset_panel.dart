import 'package:file_picker/file_picker.dart';
import '../../utils/file_picker_guard.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../../models/clip_models.dart';
import '../../services/bgm_library.dart';
import '../../services/bgm_segments.dart';
import '../../services/video_pipeline.dart';
import '../../state/clip_form.dart';
import '../../theme/app_theme.dart';

const _items = [
  (
    ClipLayoutTemplate.midnightStory,
    'Midnight Story',
    'midnight',
    'Nuansa gelap, judul bercincin merah dan subtitle pendek mengikuti suara.',
  ),
  (
    ClipLayoutTemplate.raymondCut,
    'Raymond Cut',
    'raymond',
    'Teks muncul di tengah lalu bergeser ke samping saat kamera mendekati wajah.',
  ),
];

class VideoPresetPanel extends StatelessWidget {
  final ClipFormState state;
  final ClipFormNotifier notifier;
  final bool preview;
  const VideoPresetPanel({
    super.key,
    required this.state,
    required this.notifier,
    required this.preview,
  });
  @override
  Widget build(BuildContext context) {
    final current = _items.firstWhere(
      (item) => item.$1 == state.layoutTemplate,
    );
    return Column(
      children: [
        SizedBox(
          height: 72,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) {
              final item = _items[i];
              final active = current == item;
              return Semantics(
                selected: active,
                button: true,
                child: InkWell(
                  onTap: () => notifier.selectVideoPreset(item.$1),
                  child: AnimatedContainer(
                    width: ((MediaQuery.sizeOf(context).width - 42) / 2).clamp(
                      155,
                      198,
                    ),
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: active ? AppTheme.accent : AppTheme.separator,
                      ),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(9),
                          child: Image.asset(
                            'assets/presets/timothy-${item.$3}.jpg',
                            width: 43,
                            height: 60,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.$2,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: active ? AppTheme.accent : Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        if (preview)
          SizedBox(
            height: MediaQuery.sizeOf(context).height.clamp(560, 940) * .34,
            child: AspectRatio(
              aspectRatio: 9 / 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: _Demo(
                  key: ValueKey(current.$3),
                  asset: 'assets/presets/timothy-${current.$3}',
                ),
              ),
            ),
          ),
        const SizedBox(height: 10),
        Text(
          current.$4,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _Demo extends StatefulWidget {
  final String asset;
  const _Demo({required super.key, required this.asset});
  @override
  State<_Demo> createState() => _DemoState();
}

class _DemoState extends State<_Demo> with WidgetsBindingObserver {
  late final player = VideoPlayerController.asset('${widget.asset}.mp4');
  bool ready = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    try {
      await player.initialize();
      if (!mounted) return;
      await player.setLooping(true);
      if (!mounted) return;
      await player.setVolume(0);
      if (!mounted) return;
      await player.play();
      if (mounted) setState(() => ready = true);
    } catch (e) {
      debugPrint('Preview preset: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && ready) player.pause();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ready) return Image.asset('${widget.asset}.jpg', fit: BoxFit.cover);
    return Stack(
      fit: StackFit.expand,
      children: [
        VideoPlayer(player),
        ValueListenableBuilder(
          valueListenable: player,
          builder: (_, v, _) => Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => v.isPlaying ? player.pause() : player.play(),
                  child: Center(
                    child: v.isPlaying
                        ? null
                        : const Icon(Icons.play_circle_fill, size: 48),
                  ),
                ),
              ),
              Positioned(
                right: 3,
                bottom: 3,
                child: IconButton.filledTonal(
                  tooltip: 'Suara contoh',
                  onPressed: () => player.setVolume(v.volume == 0 ? 1 : 0),
                  icon: Icon(
                    v.volume == 0 ? Icons.volume_off : Icons.volume_up,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class PresetMusic extends StatelessWidget {
  final ClipFormState state;
  final ClipFormNotifier notifier;
  final VideoPipeline pipeline;
  const PresetMusic({
    super.key,
    required this.state,
    required this.notifier,
    required this.pipeline,
  });
  Future<void> _choose(BuildContext context) async {
    final choice = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.audio_file_outlined),
              title: const Text('Pilih dari perangkat'),
              onTap: () => Navigator.pop(ctx, -1),
            ),
            for (final (index, track) in kBundledBgmTracks.indexed)
              ListTile(
                title: Text(track.title),
                subtitle: Text(track.artist),
                onTap: () => Navigator.pop(ctx, index),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    try {
      final picked = choice < 0
          ? await FilePickerGuard.pickFiles(
              () => FilePicker.platform.pickFiles(
                type: FileType.audio,
                allowCompression: false,
                withReadStream: true,
                withData: false,
              ),
            )
          : null;
      if (!context.mounted || (choice < 0 && picked == null)) return;
      final file = picked == null
          ? await materializeBgmAsset(kBundledBgmTracks[choice])
          : await pipeline.cachePickedFile(picked.files.single);
      final info = await pipeline.probeLocalFile(file);
      if (info.duration.inMilliseconds < 400) {
        throw const FormatException('Musik terlalu pendek.');
      }
      if (context.mounted) {
        notifier.setBgmTrack(
          BgmTrackSettings(
            path: file.path,
            name: picked?.files.single.name ?? kBundledBgmTracks[choice].title,
            durationSec: info.duration.inMilliseconds / 1000,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Musik gagal dimuat. $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = state.bgmTrack;
    return Column(
      children: [
        ListTile(
          title: const Text('Musik latar'),
          subtitle: Text(track?.name ?? 'Pilih musik'),
          onTap: () => _choose(context),
          trailing: track == null
              ? const Icon(Icons.add)
              : IconButton(
                  onPressed: notifier.clearBgmTrack,
                  icon: const Icon(Icons.close),
                ),
        ),
        if (track != null)
          Slider(
            value: track.volume.clamp(0, 1),
            onChanged: notifier.setBgmVolume,
          ),
      ],
    );
  }
}
