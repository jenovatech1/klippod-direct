import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/thread_models.dart';
import '../../services/carousel_builder.dart';
import '../../services/carousel_renderer.dart';
import '../../utils/file_picker_guard.dart';
import '../paywall/require_pro.dart';

/// Cover 1 gambar untuk thread panjang (port desktop ThreadCoverView).
class ThreadCoverPanel extends ConsumerStatefulWidget {
  final ThreadClipItem thread;
  final String? coverUrl;

  const ThreadCoverPanel({
    super.key,
    required this.thread,
    this.coverUrl,
  });

  @override
  ConsumerState<ThreadCoverPanel> createState() => _ThreadCoverPanelState();
}

class _ThreadCoverPanelState extends ConsumerState<ThreadCoverPanel> {
  CarouselSlideSpec? _slide;
  Uint8List? _preview;
  bool _busy = false;
  late final TextEditingController _headlineCtrl;
  late final TextEditingController _highlightCtrl;
  late final TextEditingController _watermarkCtrl;
  Timer? _renderDebounce;
  Offset? _panStart;
  double _panX0 = 0;
  double _panY0 = 0;

  @override
  void initState() {
    super.initState();
    _headlineCtrl = TextEditingController();
    _highlightCtrl = TextEditingController();
    _watermarkCtrl = TextEditingController();
    _seed();
  }

  @override
  void dispose() {
    _renderDebounce?.cancel();
    _headlineCtrl.dispose();
    _highlightCtrl.dispose();
    _watermarkCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ThreadCoverPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thread.id != widget.thread.id ||
        oldWidget.coverUrl != widget.coverUrl) {
      _seed();
    }
  }

  List<String> _imagePool() {
    final seen = <String>{};
    final out = <String>[];
    void add(String? src) {
      if (src == null || src.isEmpty) return;
      if (!src.startsWith('http') && !File(src).existsSync()) return;
      if (seen.add(src)) out.add(src);
    }

    add(widget.coverUrl?.trim());
    for (final s in widget.thread.scenes) {
      if (s.source == ThreadSceneSource.search) add(s.displaySrc);
    }
    for (final s in widget.thread.scenes) {
      if (s.source == ThreadSceneSource.article) add(s.displaySrc);
    }
    for (final s in widget.thread.scenes) {
      add(s.displaySrc);
    }
    return out;
  }

  String? _firstImage() {
    final pool = _imagePool();
    return pool.isEmpty ? null : pool.first;
  }

  Future<void> _seed() async {
    final spec = buildThreadCoverSlide(
      longText: widget.thread.longText,
      shortText: widget.thread.shortText,
      title: widget.thread.title,
      imageSrc: _firstImage(),
    );
    _headlineCtrl.text = spec.headline;
    _highlightCtrl.text = spec.highlightPhrase;
    _watermarkCtrl.text = spec.watermark;
    setState(() {
      _slide = spec;
      _preview = null;
    });
    await _render(spec);
  }

  Future<void> _render(CarouselSlideSpec spec) async {
    setState(() => _busy = true);
    try {
      final img = await loadUiImage(spec.imageSrc);
      final png = await renderCarouselSlide(spec, image: img);
      img?.dispose();
      if (!mounted) return;
      setState(() {
        _slide = spec;
        _preview = png;
        _busy = false;
      });
    } catch (_) {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _scheduleRender() {
    _renderDebounce?.cancel();
    _renderDebounce = Timer(const Duration(milliseconds: 80), () {
      final s = _slide;
      if (s != null) _render(s.clone());
    });
  }

  Future<void> _save() async {
    final png = _preview;
    if (png == null) return;
    final ok = await ensureProExport(context, ref);
    if (!ok || !mounted) return;
    try {
      final dir = await getTemporaryDirectory();
      final f = File(
        '${dir.path}/thread_cover_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await f.writeAsBytes(png, flush: true);
      await Gal.putImage(f.path, album: 'Klippod');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cover tersimpan ke galeri.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal simpan cover: $e')),
      );
    }
  }

  Future<void> _uploadImage() async {
    final picked = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(type: FileType.image),
    );
    final path = picked?.files.single.path;
    if (path == null || _slide == null) return;
    final next = _slide!.clone()
      ..imageSrc = path
      ..imageScale = 1
      ..imagePanX = 0
      ..imagePanY = 0;
    await _render(next);
  }

  void _patchImage(String src) {
    final s = _slide;
    if (s == null) return;
    s.imageSrc = src;
    s.imageScale = 1;
    s.imagePanX = 0;
    s.imagePanY = 0;
    _render(s.clone());
  }

  void _setFit(String fit) {
    final s = _slide;
    if (s == null) return;
    s.imageFit = fit;
    s.imageScale = 1;
    s.imagePanX = 0;
    s.imagePanY = 0;
    if (fit == 'containTop') s.headlineAlign = 'center';
    _render(s.clone());
  }

  @override
  Widget build(BuildContext context) {
    final slide = _slide;
    final pool = _imagePool();
    final zoom = slide?.imageScale ?? 1;
    final isSquare = slide == null || isSquareCoverFit(slide.imageFit);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Cover thread · ${isSquare ? '1080×1080' : '1080×1350'}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final aspect = slide == null ? 1.0 : slideAspectRatio(slide);
            return AspectRatio(
              aspectRatio: aspect,
              child: GestureDetector(
                onPanStart: slide?.imageSrc == null
                    ? null
                    : (d) {
                        _panStart = d.localPosition;
                        _panX0 = slide!.imagePanX;
                        _panY0 = slide.imagePanY;
                      },
                onPanUpdate: slide?.imageSrc == null
                    ? null
                    : (d) {
                        final start = _panStart;
                        if (start == null) return;
                        final w = math.max(1.0, constraints.maxWidth);
                        final h = math.max(1.0, w / aspect);
                        final z = math.max(slide!.imageScale, 0.5);
                        final sens = 2.4 / z;
                        slide.imagePanX = (_panX0 +
                                ((d.localPosition.dx - start.dx) / w) * sens)
                            .clamp(-1.0, 1.0);
                        slide.imagePanY = (_panY0 +
                                ((d.localPosition.dy - start.dy) / h) * sens)
                            .clamp(-1.0, 1.0);
                        _scheduleRender();
                      },
                onPanEnd: (_) => _panStart = null,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: ColoredBox(
                    color: const Color(0xFF0A0A0C),
                    child: _preview == null
                        ? const Center(child: CircularProgressIndicator())
                        : Image.memory(_preview!, fit: BoxFit.contain),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        if (slide != null) ...[
          Row(
            children: [
              IconButton(
                onPressed: zoom <= 0.4
                    ? null
                    : () {
                        slide.imageScale =
                            (slide.imageScale - 0.1).clamp(0.4, 3.0);
                        _scheduleRender();
                      },
                icon: const Icon(Icons.remove, size: 18),
              ),
              Expanded(
                child: Slider(
                  value: zoom.clamp(0.4, 3.0),
                  min: 0.4,
                  max: 3,
                  onChanged: slide.imageSrc == null
                      ? null
                      : (v) {
                          slide.imageScale = v;
                          _scheduleRender();
                        },
                ),
              ),
              IconButton(
                onPressed: zoom >= 3
                    ? null
                    : () {
                        slide.imageScale =
                            (slide.imageScale + 0.1).clamp(0.4, 3.0);
                        _scheduleRender();
                      },
                icon: const Icon(Icons.add, size: 18),
              ),
              Text(
                '${zoom.toStringAsFixed(1)}×',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              TextButton(
                onPressed: (zoom == 1 &&
                        slide.imagePanX == 0 &&
                        slide.imagePanY == 0)
                    ? null
                    : () {
                        slide.imageScale = 1;
                        slide.imagePanX = 0;
                        slide.imagePanY = 0;
                        _render(slide.clone());
                      },
                child: const Text('Reset'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: _FitChip(
                  label: 'Utuh',
                  hint: '1080×1080',
                  selected: isSquare,
                  onTap: () => _setFit('containTop'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _FitChip(
                  label: 'Isi penuh',
                  hint: '1080×1350',
                  selected: !isSquare,
                  onTap: () => _setFit('cover'),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _uploadImage,
                icon: const Icon(Icons.image_outlined, size: 18),
                label: const Text('Ganti foto'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: _preview == null || _busy ? null : _save,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Unduh cover'),
              ),
            ),
          ],
        ),
        if (pool.isNotEmpty) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 64,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: pool.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final src = pool[i];
                final selected = slide?.imageSrc == src;
                return GestureDetector(
                  onTap: () => _patchImage(src),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Colors.white24,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: SizedBox(
                        width: 64,
                        height: 64,
                        child: src.startsWith('http')
                            ? Image.network(src, fit: BoxFit.cover)
                            : Image.file(File(src), fit: BoxFit.cover),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        if (slide != null) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _headlineCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Judul cover',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (v) {
              slide.headline = v;
              slide.headlineAlign = 'center';
              final stillFits = slide.highlightPhrase.isNotEmpty &&
                  v.toLowerCase().contains(slide.highlightPhrase.toLowerCase());
              if (!stillFits) {
                slide.highlightPhrase = pickHighlightPhrase(v);
                _highlightCtrl.text = slide.highlightPhrase;
              }
            },
            onEditingComplete: () => _render(slide.clone()),
            onTapOutside: (_) => _render(slide.clone()),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _highlightCtrl,
            decoration: const InputDecoration(
              labelText: 'Frasa highlight',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => slide.highlightPhrase = v,
            onEditingComplete: () => _render(slide.clone()),
            onTapOutside: (_) => _render(slide.clone()),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _watermarkCtrl,
            decoration: const InputDecoration(
              labelText: 'Tag sosmed / watermark',
              hintText: '@handle',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => slide.watermark = v,
            onEditingComplete: () => _render(slide.clone()),
            onTapOutside: (_) => _render(slide.clone()),
          ),
        ],
      ],
    );
  }
}

class _FitChip extends StatelessWidget {
  final String label;
  final String hint;
  final bool selected;
  final VoidCallback onTap;

  const _FitChip({
    required this.label,
    required this.hint,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.14)
          : Colors.white10,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: selected
                      ? Theme.of(context).colorScheme.primary
                      : Colors.white,
                ),
              ),
              Text(hint, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ),
      ),
    );
  }
}
