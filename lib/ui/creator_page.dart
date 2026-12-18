import 'dart:io';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:video_player/video_player.dart';
import '../services/portrait.dart';
import '../services/creator_ai.dart';

String _message(Object e) => e is FormatException
    ? e.message
    : 'Proses gagal. Periksa koneksi, ruang, dan izin galeri.';
Future<File?> askArt(
  BuildContext context, {
  String initial = '',
  bool broll = false,
}) async {
  var prompt = initial;
  File? image;
  String? error;
  bool busy = false;
  return showModalBottomSheet<File>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => PopScope(
        canPop: !busy,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                broll ? 'Gambar B-roll' : 'Foto thumbnail',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const Text('FLUX · Deskripsi dikirim ke Cloudflare'),
              const SizedBox(height: 14),
              TextFormField(
                initialValue: initial,
                maxLength: 800,
                maxLines: 3,
                enabled: !busy,
                onChanged: (s) => prompt = s,
                decoration: const InputDecoration(
                  hintText: 'Contoh, suasana bursa saham saat malam',
                ),
              ),
              if (image != null) Image.file(image!, height: 210),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
              if (busy)
                const LinearProgressIndicator()
              else
                FilledButton.tonal(
                  onPressed: () async {
                    FocusScope.of(ctx).unfocus();
                    if (prompt.trim().isEmpty) {
                      set(() => error = 'Tuliskan deskripsi gambar.');
                      return;
                    }
                    set(() {
                      busy = true;
                      error = null;
                    });
                    try {
                      image = await generateArt(prompt, broll: broll);
                    } catch (e) {
                      error = _message(e);
                    }
                    if (ctx.mounted) set(() => busy = false);
                  },
                  child: Text(image == null ? 'Buat gambar' : 'Buat ulang'),
                ),
              if (image != null && !busy)
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, image),
                  child: const Text('Gunakan gambar'),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class CreatorPage extends StatefulWidget {
  final String source, title;
  final bool startWithBackground;
  const CreatorPage({
    super.key,
    required this.source,
    required this.title,
    this.startWithBackground = false,
  });
  @override
  State<CreatorPage> createState() => _Studio();
}

class _Studio extends State<CreatorPage> {
  late final title = TextEditingController(text: widget.title);
  Directory? dir;
  File? frame, art, preview;
  Size size = Size.zero;
  double end = 0, time = 0;
  String style = 'Aurora', status = 'Membaca klip…';
  late bool scene = widget.startWithBackground;
  File next(String ext) =>
      File('${dir!.path}/${DateTime.now().microsecondsSinceEpoch}.$ext');
  void report(String label) {
    if (mounted) setState(() => status = label);
  }

  Future<void> run(Future<void> Function() work) async {
    report('Menyiapkan…');
    try {
      await work();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_message(e))));
    } finally {
      report('');
    }
  }

  @override
  void initState() {
    super.initState();
    run(() async {
      dir = await studioTemp();
      final v = VideoPlayerController.file(File(widget.source));
      try {
        await v.initialize();
        size = v.value.size;
        end = (v.value.duration.inMilliseconds - 1).clamp(1, 99999999) / 1000;
        time = end * .15;
      } finally {
        await v.dispose();
      }
      await read();
    });
  }

  @override
  void dispose() {
    title.dispose();
    dir?.delete(recursive: true);
    super.dispose();
  }

  Future<void> read() async {
    final f = next('jpg');
    await ff([
      '-ss',
      time.toStringAsFixed(3),
      '-i',
      widget.source,
      '-frames:v',
      '1',
      '-vf',
      'scale=540:-2',
      f.path,
    ]);
    if (!await f.exists())
      throw const FormatException('Geser ke frame sebelumnya.');
    frame = f;
    art = null;
    await refresh();
  }

  Future<void> refresh() async {
    final f = next(scene ? 'jpg' : 'png');
    if (scene) {
      await replaceScene(
        frame!.path,
        f,
        540,
        ((270 / size.aspectRatio).round() * 2),
        style,
        true,
        report,
      );
    } else {
      await poster(art ?? frame!, title.text, studios[style]!.first, f);
    }
    preview = f;
  }

  Future<void> save() async {
    if (scene) {
      if (end > 180) throw const FormatException('Pilih klip hingga 3 menit.');
      final file = next('mp4');
      await replaceScene(
        widget.source,
        file,
        size.width.round(),
        size.height.round(),
        style,
        false,
        report,
      );
      await Gal.putVideo(file.path, album: 'Klippod');
    } else {
      await refresh();
      await Gal.putImage(preview!.path, album: 'Klippod');
    }
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Salinan disimpan di galeri Klippod.')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final busy = status.isNotEmpty;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Studio klip'),
          automaticallyImplyLeading: !busy,
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) ...[const LinearProgressIndicator(), Text(status)],
            AbsorbPointer(
              absorbing: busy,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Thumbnail')),
                      ButtonSegment(value: true, label: Text('Hapus latar')),
                    ],
                    selected: {scene},
                    onSelectionChanged: (s) => run(() async {
                      scene = s.first;
                      preview = null;
                      await refresh();
                    }),
                  ),
                  const SizedBox(height: 14),
                  if (preview != null)
                    Center(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.file(
                          preview!,
                          height: MediaQuery.sizeOf(context).height * .37,
                        ),
                      ),
                    ),
                  if (frame != null) ...[
                    Row(
                      children: [
                        Text('${time.toStringAsFixed(1)} dtk'),
                        Expanded(
                          child: Slider(
                            max: end,
                            value: time,
                            onChanged: (v) => setState(() => time = v),
                            onChangeEnd: (_) => run(read),
                          ),
                        ),
                      ],
                    ),
                    if (!scene) ...[
                      TextField(
                        controller: title,
                        decoration: InputDecoration(
                          labelText: 'Judul',
                          suffixIcon: IconButton(
                            onPressed: () => run(refresh),
                            icon: const Icon(Icons.check),
                          ),
                        ),
                        onSubmitted: (_) => run(refresh),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.auto_awesome),
                        label: const Text('Buat foto dengan FLUX'),
                        onPressed: () async {
                          final result = await askArt(
                            context,
                            initial: title.text,
                          );
                          if (result != null && mounted)
                            run(() async {
                              art = result;
                              await refresh();
                            });
                        },
                      ),
                    ] else
                      const Text(
                        'Model sudah terpasang · Offline · Maks. 3 menit.\nTeks yang menyatu dengan video bisa ikut hilang.',
                      ),
                    Wrap(
                      alignment: WrapAlignment.spaceEvenly,
                      children: [
                        for (final e in studios.entries)
                          InkWell(
                            onTap: () => run(() async {
                              style = e.key;
                              await refresh();
                            }),
                            child: Column(
                              children: [
                                Container(
                                  width: 60,
                                  height: 55,
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    gradient: RadialGradient(
                                      colors: e.value,
                                      radius: 1,
                                    ),
                                    border: style == e.key
                                        ? Border.all(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                            width: 2,
                                          )
                                        : null,
                                  ),
                                  child: Icon(
                                    scene ? Icons.person : Icons.title,
                                    color: Colors.white,
                                  ),
                                ),
                                Text(e.key),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: () => run(save),
                      icon: const Icon(Icons.save_alt),
                      label: Text(
                        scene ? 'Simpan video baru' : 'Simpan thumbnail',
                      ),
                    ),
                  ] else if (!busy)
                    const Text(
                      'Klip belum terbaca. Periksa file hasil render.',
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
