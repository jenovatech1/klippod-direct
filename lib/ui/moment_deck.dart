import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../models/clip_models.dart';
import '../state/clip_form.dart';

String _clock(Duration t) =>
    '${t.inMinutes}:${(t.inSeconds % 60).toString().padLeft(2, "0")}';
const _mint = Color(0xff74efd0);

class SpeechSwitch extends StatelessWidget {
  final ClipFormState state;
  final ClipFormNotifier ctrl;
  const SpeechSwitch(this.state, this.ctrl, {super.key});
  @override
  Widget build(BuildContext context) => SwitchListTile.adaptive(
    contentPadding: EdgeInsets.zero,
    title: const Text(
      'Smart Hook',
      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    ),
    subtitle: Text(
      !state.includeSubtitles
          ? 'Aktifkan subtitle untuk memilih kutipan.'
          : layoutModeUsesSecondaryVideo(state.gamerLayout.mode)
          ? 'Tidak tersedia untuk dua video.'
          : 'Ulangi kutipan kuat 1–5 detik di awal jika ditemukan. Untuk klip biasa hingga 175 detik.',
      style: const TextStyle(fontSize: 12),
    ),
    value:
        state.speechIntro &&
        state.includeSubtitles &&
        !layoutModeUsesSecondaryVideo(state.gamerLayout.mode),
    onChanged:
        !state.includeSubtitles ||
            layoutModeUsesSecondaryVideo(state.gamerLayout.mode)
        ? null
        : ctrl.setSpeechIntro,
  );
}

class LocalMoment extends StatefulWidget {
  final String path;
  final ClipSegment clip;
  const LocalMoment(this.path, this.clip, {super.key});
  @override
  State<LocalMoment> createState() => _Local();
}

class _Local extends State<LocalMoment> {
  late final v = VideoPlayerController.file(File(widget.path));
  bool ready = false, failed = false;
  @override
  void initState() {
    super.initState();
    init();
  }

  Future<void> init() async {
    try {
      await v.initialize();
      if (!mounted) return;
      await v.seekTo(widget.clip.start!);
      if (!mounted) return;
      v.addListener(stop);
      await v.play();
      if (mounted) setState(() => ready = true);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void stop() {
    if (v.value.isPlaying && v.value.position >= widget.clip.end!) {
      v.pause();
      v.seekTo(widget.clip.start!);
    }
  }

  @override
  void dispose() {
    v.removeListener(stop);
    v.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => failed
      ? const Text('Preview tidak tersedia')
      : !ready
      ? const CircularProgressIndicator()
      : AspectRatio(
          aspectRatio: v.value.aspectRatio,
          child: GestureDetector(
            onTap: () => v.value.isPlaying ? v.pause() : v.play(),
            child: Stack(
              alignment: Alignment.center,
              children: [
                VideoPlayer(v),
                ValueListenableBuilder(
                  valueListenable: v,
                  builder: (_, value, child) => value.isPlaying
                      ? const SizedBox.shrink()
                      : const Icon(Icons.play_circle, size: 46),
                ),
              ],
            ),
          ),
        );
}

Future<Set<int>?> reviewMoments(
  BuildContext context,
  List<ClipSegment> clips,
  Set<int> initial,
  Widget Function(int) video, {
  List<SubtitleCue> cues = const [],
}) => Navigator.push<Set<int>>(
  context,
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _Deck(clips, {...initial}, video, cues),
  ),
);

class _Deck extends StatefulWidget {
  final List<ClipSegment> clips;
  final Set<int> picked;
  final Widget Function(int) video;
  final List<SubtitleCue> cues;
  const _Deck(this.clips, this.picked, this.video, this.cues);
  @override
  State<_Deck> createState() => _DeckState();
}

class _DeckState extends State<_Deck> {
  final pages = PageController();
  int i = 0;
  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  void choose(bool keep) {
    setState(() {
      if (keep) {
        widget.picked.add(i);
      } else {
        widget.picked.remove(i);
      }
    });
    if (i + 1 < widget.clips.length)
      pages.nextPage(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.clips, picked = widget.picked;
    return Scaffold(
      backgroundColor: const Color(0xff090d12),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(
          'Momen ${i + 1} / ${list.length}',
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          IconButton(
            tooltip: picked.isEmpty ? 'Pilih semua' : 'Kosongkan pilihan',
            icon: Icon(picked.isEmpty ? Icons.select_all : Icons.deselect),
            onPressed: () => setState(() {
              if (picked.isEmpty) {
                picked.addAll(List.generate(list.length, (j) => j));
              } else {
                picked.clear();
              }
            }),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, picked),
            child: Text('Simpan (${picked.length})'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            LinearProgressIndicator(
              value: (i + 1) / list.length,
              minHeight: 2,
              color: _mint,
            ),
            Expanded(
              child: PageView.builder(
                controller: pages,
                scrollDirection: Axis.vertical,
                itemCount: list.length,
                onPageChanged: (j) => setState(() => i = j),
                itemBuilder: (_, j) {
                  final c = list[j], start = c.start!, end = c.end!;
                  final line = widget.cues
                      .where(
                        (v) =>
                            v.end > start &&
                            v.start < start + const Duration(seconds: 3) &&
                            v.start < end,
                      )
                      .map((v) => v.text)
                      .join(' ');
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: ColoredBox(
                              color: Colors.black,
                              child: Center(
                                child: j != i
                                    ? const SizedBox.shrink()
                                    : widget.video(j),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '${picked.contains(j) ? "✓ DIPILIH" : "DILEWATI"}    ·    ${_clock(start)} – ${_clock(end)}${c.hookScore == null ? "" : "    ·    Hook ${c.hookScore!.round()}/100"}',
                          style: const TextStyle(
                            color: _mint,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          c.caption ?? 'Klip ${j + 1}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        if (line.isNotEmpty)
                          Text(
                            '3 detik pertama · $line',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        if (c.viralityReason?.isNotEmpty == true)
                          Text(
                            c.viralityReason!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => choose(false),
                      icon: const Icon(Icons.close),
                      label: const Text('Lewati'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => choose(true),
                      icon: const Icon(Icons.check),
                      label: const Text('Pilih'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
