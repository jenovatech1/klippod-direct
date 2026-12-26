import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/groq_service.dart';
import '../../services/gemini_service.dart';
import '../../services/ai_orchestrator.dart';
import '../../services/klippod_ai.dart';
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
    'Pembicara di depan B-roll sesuai topik, lalu diagram dan teks mengikuti ucapan. Tanpa stok yang cocok, latar memakai animasi grid.',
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
        if (!KlippodAi.instance.enabled &&
            state.groqApiKey.trim().isEmpty &&
            state.geminiApiKey.trim().isEmpty &&
            !state.localWhisperReady)
          const _PresetSetup()
        else
          const Text(
            '✓ Hapus latar bawaan  ·  Transkripsi tersedia',
            style: TextStyle(color: AppTheme.success, fontSize: 12),
          ),
        const SizedBox(height: 10),
        if (current.$1 == ClipLayoutTemplate.raymondCut && state.hasAnyAiKey)
          if (state.hasStockApiKey)
            const Text(
              'B-roll otomatis · API key stok tersimpan',
              style: TextStyle(fontSize: 12),
            )
          else
            ExpansionTile(
              title: const Text(
                'Pakai grid bawaan · Tambah B-roll otomatis',
                style: TextStyle(fontSize: 13),
              ),
              children: [
                const Text(
                  'Opsional. Simpan key Pixabay untuk mencari video sesuai topik.',
                ),
                _StockKeyField(save: notifier.setPixabayApiKey),
              ],
            ),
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

class _StockKeyField extends StatefulWidget {
  const _StockKeyField({required this.save});
  final ValueChanged<String> save;
  @override
  State<_StockKeyField> createState() => _StockKeyFieldState();
}

class _StockKeyFieldState extends State<_StockKeyField> {
  final controller = TextEditingController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void save() {
    final value = controller.text.trim();
    if (value.isNotEmpty) widget.save(value);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(
      hintText: 'API key Pixabay',
      suffixIcon: TextButton(onPressed: save, child: const Text('Simpan')),
    ),
    textInputAction: TextInputAction.done,
    onSubmitted: (_) => save(),
  );
}

class _PresetSetup extends ConsumerStatefulWidget {
  const _PresetSetup();
  @override
  ConsumerState<_PresetSetup> createState() => _PresetSetupState();
}

class _PresetSetupState extends ConsumerState<_PresetSetup> {
  final keyInput = TextEditingController();
  bool busy = false;
  double? progress;
  String? error;
  @override
  void dispose() {
    keyInput.dispose();
    super.dispose();
  }

  Future<void> setup(bool local) async {
    if (busy) return;
    final form = ref.read(clipFormProvider.notifier);
    setState(() {
      busy = true;
      error = null;
      if (local) progress = 0;
    });
    try {
      if (local) {
        await ref
            .read(aiOrchestratorProvider)
            .localWhisper
            .install(
              onProgress: (p, _) {
                if (mounted && (p * 100).floor() != (progress! * 100).floor())
                  setState(() => progress = p);
              },
            );
        if (mounted) await form.refreshLocalWhisperStatus();
      } else {
        final value = keyInput.text.trim();
        if (value.isEmpty) {
          setState(() => error = 'Isi API key Groq dulu.');
          return;
        }
        final groq = ref.read(groqServiceProvider);
        await groq.verifyApiKey(apiKey: value);
        if (!mounted) return;
        form.setGroqApiKey(value);
        await form.refreshAiProviders(
          groqService: groq,
          geminiService: ref.read(geminiServiceProvider),
        );
      }
    } catch (_) {
      if (mounted)
        setState(
          () => error = local
              ? 'Unduhan gagal. Periksa koneksi dan ruang kosong.'
              : 'Verifikasi gagal. Periksa API key Groq dan koneksi.',
        );
    } finally {
      if (mounted)
        setState(() {
          busy = false;
          progress = null;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Siapkan transkripsi',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const Text(
            'Hapus latar sudah bawaan. Pilih satu cara untuk membaca ucapan.',
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: keyInput,
                  enabled: !busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    hintText: 'API key Groq',
                    isDense: true,
                  ),
                ),
              ),
              TextButton(
                onPressed: busy ? null : () => setup(false),
                child: Text(busy && progress == null ? 'Memeriksa…' : 'Simpan'),
              ),
            ],
          ),
          TextButton.icon(
            onPressed: busy ? null : () => setup(true),
            icon: const Icon(Icons.download_outlined),
            label: Text(
              progress == null
                  ? 'Unduh Whisper lokal · 142 MB'
                  : 'Mengunduh ${(progress! * 100).floor()}%',
            ),
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
  );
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
