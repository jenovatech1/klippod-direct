import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/thread_models.dart';
import '../../services/carousel_builder.dart';
import '../../services/carousel_renderer.dart';
import '../../theme/app_theme.dart';
import '../../utils/file_picker_guard.dart';
import '../paywall/require_pro.dart';

/// Panel carousel: render + edit slide 1080x1350 (mirip desktop ThreadCarouselView).
class CarouselPanel extends ConsumerStatefulWidget {
  final ThreadClipItem thread;
  final Future<Uint8List> Function(CarouselSlideSpec)? slideRenderer;

  const CarouselPanel({super.key, required this.thread, this.slideRenderer});

  @override
  ConsumerState<CarouselPanel> createState() => _CarouselPanelState();
}

class _CarouselPanelState extends ConsumerState<CarouselPanel> {
  List<CarouselSlideSpec> _slides = [];
  List<Uint8List?> _previews = [];
  final List<String> _pool = [];
  int _active = 0;
  bool _busy = false;
  int _renderGeneration = 0;
  String? _renderError;

  @override
  void initState() {
    super.initState();
    _seedAndRender();
  }

  @override
  void didUpdateWidget(covariant CarouselPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thread.id != widget.thread.id) {
      _seedAndRender();
    }
  }

  List<String> _seedImages() {
    final search = widget.thread.scenes
        .where((s) => s.source == ThreadSceneSource.search)
        .map((s) => s.displaySrc)
        .whereType<String>()
        .toList();
    if (search.isNotEmpty) return search;
    return widget.thread.scenes
        .map((s) => s.displaySrc)
        .whereType<String>()
        .toList();
  }

  List<String> _imagePool() {
    final search = widget.thread.scenes
        .where((s) => s.source == ThreadSceneSource.search)
        .map((s) => s.displaySrc);
    final article = widget.thread.scenes
        .where((s) => s.source == ThreadSceneSource.article)
        .map((s) => s.displaySrc);
    final seen = <String>{};
    final out = <String>[];
    for (final src in [...search, ...article]) {
      if (src == null || src.isEmpty) continue;
      if (!src.startsWith('http') && !File(src).existsSync()) continue;
      if (seen.add(src)) out.add(src);
    }
    return out;
  }

  Future<void> _seedAndRender() async {
    _slides = buildCarouselSlides(
      longText: widget.thread.longText,
      shortText: widget.thread.shortText,
      imageSrcs: _seedImages(),
      maxSlides: 5,
    );
    _pool
      ..clear()
      ..addAll(_imagePool());
    _active = 0;
    await _renderAll();
  }

  Future<void> _renderAll() async {
    if (_slides.isEmpty) return;
    final generation = ++_renderGeneration;
    final slides = _slides.map((s) => s.clone()).toList();
    setState(() {
      _busy = true;
      _renderError = null;
      _previews = List.filled(_slides.length, null);
    });
    try {
      for (var i = 0; i < slides.length; i++) {
        final png = await _renderSlide(slides[i]);
        if (!mounted || generation != _renderGeneration) return;
        setState(() => _previews[i] = png);
      }
    } catch (e) {
      if (mounted && generation == _renderGeneration) {
        setState(
          () => _renderError =
              'Gagal merender carousel: $e. Coba terapkan ulang.',
        );
      }
    } finally {
      if (mounted && generation == _renderGeneration) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _renderActive() async {
    if (_active >= _slides.length) return;
    final index = _active;
    final slide = _slides[index].clone();
    final generation = ++_renderGeneration;
    setState(() {
      _busy = true;
      _renderError = null;
    });
    try {
      final png = await _renderSlide(slide);
      if (!mounted || generation != _renderGeneration) return;
      setState(() => _previews[index] = png);
    } catch (e) {
      if (mounted && generation == _renderGeneration) {
        setState(
          () => _renderError =
              'Gagal merender slide ${index + 1}: $e. Coba terapkan ulang.',
        );
      }
    } finally {
      if (mounted && generation == _renderGeneration) {
        setState(() => _busy = false);
      }
    }
  }

  Future<Uint8List> _renderSlide(CarouselSlideSpec slide) async {
    if (widget.slideRenderer != null) return widget.slideRenderer!(slide);
    final img = await loadUiImage(slide.imageSrc);
    try {
      return await renderCarouselSlide(slide, image: img);
    } finally {
      img?.dispose();
    }
  }

  void _editActive(void Function(CarouselSlideSpec s) mutate) {
    setState(() {
      final s = _slides[_active];
      final prevHeadline = s.headline;
      mutate(s);
      // Auto-repick highlight kalau judul berubah & frasa tak lagi cocok.
      if (s.headline != prevHeadline &&
          (s.highlightPhrase.isEmpty ||
              !s.headline.toLowerCase().contains(
                s.highlightPhrase.toLowerCase(),
              ))) {
        s.highlightPhrase = pickHighlightPhrase(s.headline);
      }
    });
  }

  Future<void> _pickImage(String src) async {
    _editActive((s) => s.imageSrc = src);
    await _renderActive();
  }

  Future<void> _uploadImage() async {
    final res = await FilePickerGuard.pickFiles(
      () =>
          FilePicker.platform.pickFiles(type: FileType.image, withData: false),
    );
    final path = res?.files.single.path;
    if (!mounted || path == null || !File(path).existsSync()) return;
    setState(() {
      if (!_pool.contains(path)) _pool.insert(0, path);
    });
    await _pickImage(path);
  }

  Future<void> _saveAll() async {
    final entitled = await ensureProExport(context, ref);
    if (!entitled || !mounted) return;
    var ok = 0;
    final dir = await getTemporaryDirectory();
    for (var i = 0; i < _previews.length; i++) {
      final png = _previews[i];
      if (png == null) continue;
      try {
        final f = File(
          '${dir.path}/carousel_${DateTime.now().microsecondsSinceEpoch}_$i.png',
        );
        await f.writeAsBytes(png, flush: true);
        await Gal.putImage(f.path, album: 'Klippod');
        ok++;
      } catch (_) {}
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Tersimpan $ok slide ke galeri (album Klippod).')),
    );
  }

  Future<void> _saveOne(int i) async {
    final png = _previews[i];
    if (png == null) return;
    final entitled = await ensureProExport(context, ref);
    if (!entitled || !mounted) return;
    try {
      final dir = await getTemporaryDirectory();
      final f = File(
        '${dir.path}/carousel_${DateTime.now().microsecondsSinceEpoch}_$i.png',
      );
      await f.writeAsBytes(png, flush: true);
      await Gal.putImage(f.path, album: 'Klippod');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Slide ${i + 1} tersimpan ke galeri.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Gagal simpan slide: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_slides.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Text('Belum bisa buat carousel — butuh teks.'),
      );
    }
    final ready = _previews.where((e) => e != null).length;
    final activePng = _active < _previews.length ? _previews[_active] : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Carousel · ${_slides.length} slide',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            FilledButton.icon(
              onPressed: (_busy || ready == 0) ? null : _saveAll,
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text('Unduh semua ($ready)'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < _slides.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    selected: _active == i,
                    label: Text('Slide ${i + 1}'),
                    onSelected: (_) => setState(() => _active = i),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AspectRatio(
          aspectRatio: 1080 / 1350,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: activePng == null
                ? const ColoredBox(
                    color: Colors.black26,
                    child: Center(child: CircularProgressIndicator()),
                  )
                : Image.memory(activePng, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(height: 8),
        if (_renderError != null) Text(_renderError!),
        OutlinedButton.icon(
          onPressed: _busy || activePng == null
              ? null
              : () => _saveOne(_active),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: Text('Unduh slide ${_active + 1}'),
        ),
        const SizedBox(height: 14),
        _SlideEditor(
          key: ValueKey('editor_${widget.thread.id}_$_active'),
          slide: _slides[_active],
          pool: _pool,
          busy: _busy,
          onEdit: _editActive,
          onPickImage: _pickImage,
          onUpload: _uploadImage,
          onApply: _renderAll,
        ),
      ],
    );
  }
}

class _SlideEditor extends StatefulWidget {
  final CarouselSlideSpec slide;
  final List<String> pool;
  final bool busy;
  final void Function(void Function(CarouselSlideSpec s)) onEdit;
  final Future<void> Function(String src) onPickImage;
  final Future<void> Function() onUpload;
  final Future<void> Function() onApply;

  const _SlideEditor({
    super.key,
    required this.slide,
    required this.pool,
    required this.busy,
    required this.onEdit,
    required this.onPickImage,
    required this.onUpload,
    required this.onApply,
  });

  @override
  State<_SlideEditor> createState() => _SlideEditorState();
}

class _SlideEditorState extends State<_SlideEditor> {
  late final TextEditingController _badge;
  late final TextEditingController _watermark;
  late final TextEditingController _headline;
  late final TextEditingController _highlight;
  late final TextEditingController _body;
  late final TextEditingController _source;
  late final TextEditingController _swipe;
  late final TextEditingController _badgeBg;
  late final TextEditingController _badgeFg;
  late final TextEditingController _hiBg;
  late final TextEditingController _hiFg;

  @override
  void initState() {
    super.initState();
    final s = widget.slide;
    _badge = TextEditingController(text: s.badge);
    _watermark = TextEditingController(text: s.watermark);
    _headline = TextEditingController(text: s.headline);
    _highlight = TextEditingController(text: s.highlightPhrase);
    _body = TextEditingController(text: s.body);
    _source = TextEditingController(text: s.sourceDomain ?? '');
    _swipe = TextEditingController(text: s.swipeHint);
    _badgeBg = TextEditingController(text: s.badgeBg);
    _badgeFg = TextEditingController(text: s.badgeFg);
    _hiBg = TextEditingController(text: s.highlightBg);
    _hiFg = TextEditingController(text: s.highlightFg);
  }

  @override
  void dispose() {
    _badge.dispose();
    _watermark.dispose();
    _headline.dispose();
    _highlight.dispose();
    _body.dispose();
    _source.dispose();
    _swipe.dispose();
    _badgeBg.dispose();
    _badgeFg.dispose();
    _hiBg.dispose();
    _hiFg.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.slide;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Edit slide ${s.index + 1}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 10),
          _label('Ganti gambar'),
          const SizedBox(height: 6),
          if (widget.pool.isEmpty)
            Text(
              'Tidak ada gambar — upload sendiri di bawah.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            SizedBox(
              height: 64,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: widget.pool.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (context, i) {
                  final src = widget.pool[i];
                  final selected = s.imageSrc == src;
                  final isFile = !src.startsWith('http');
                  return GestureDetector(
                    key: ValueKey('carousel-image-$i'),
                    onTap: widget.busy ? null : () => widget.onPickImage(src),
                    child: Container(
                      width: 64,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: selected ? AppTheme.accent : Colors.white24,
                          width: selected ? 2 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: isFile && File(src).existsSync()
                          ? Image.file(File(src), fit: BoxFit.cover)
                          : const ColoredBox(color: Colors.black26),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: widget.busy ? null : widget.onUpload,
            icon: const Icon(Icons.upload_rounded, size: 18),
            label: const Text('Upload gambar…'),
          ),
          const SizedBox(height: 12),
          _field(
            'Teks badge',
            _badge,
            (v) => widget.onEdit((s) => s.badge = v),
          ),
          Row(
            children: [
              Expanded(
                child: _colorField(
                  'Warna badge',
                  _badgeBg,
                  (v) => widget.onEdit((s) => s.badgeBg = v),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _colorField(
                  'Teks badge',
                  _badgeFg,
                  (v) => widget.onEdit((s) => s.badgeFg = v),
                ),
              ),
            ],
          ),
          _field(
            'Watermark',
            _watermark,
            (v) => widget.onEdit((s) => s.watermark = v),
          ),
          _field(
            'Judul (teks besar)',
            _headline,
            (v) => widget.onEdit((s) => s.headline = v),
            maxLines: 2,
          ),
          _field(
            'Frasa highlight (di judul)',
            _highlight,
            (v) => widget.onEdit((s) => s.highlightPhrase = v),
          ),
          Row(
            children: [
              Expanded(
                child: _colorField(
                  'Warna highlight',
                  _hiBg,
                  (v) => widget.onEdit((s) => s.highlightBg = v),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _colorField(
                  'Teks highlight',
                  _hiFg,
                  (v) => widget.onEdit((s) => s.highlightFg = v),
                ),
              ),
            ],
          ),
          _field(
            'Isi (teks kecil)',
            _body,
            (v) => widget.onEdit((s) => s.body = v),
            maxLines: 3,
          ),
          _field(
            'Sumber (opsional)',
            _source,
            (v) => widget.onEdit((s) => s.sourceDomain = v.isEmpty ? null : v),
          ),
          Row(
            children: [
              Switch(
                value: s.showSwipeHint,
                onChanged: (v) => widget.onEdit((s) => s.showSwipeHint = v),
              ),
              const Text('Tampilkan geser'),
              const SizedBox(width: 12),
              Expanded(
                child: _field(
                  'Teks geser',
                  _swipe,
                  (v) => widget.onEdit((s) => s.swipeHint = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: widget.busy ? null : () => widget.onApply(),
            icon: widget.busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Terapkan & render ulang'),
          ),
        ],
      ),
    );
  }

  Widget _label(String text) =>
      Text(text, style: const TextStyle(fontSize: 11, color: Colors.white70));

  Widget _field(
    String label,
    TextEditingController controller,
    ValueChanged<String> onChanged, {
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(label),
          const SizedBox(height: 4),
          TextField(
            controller: controller,
            onChanged: onChanged,
            maxLines: maxLines,
            style: const TextStyle(fontSize: 13),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _colorField(
    String label,
    TextEditingController controller,
    ValueChanged<String> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(label),
          const SizedBox(height: 4),
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: _hexColor(controller.text),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.white24),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: controller,
                  onChanged: onChanged,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Color _hexColor(String h) {
    var s = h.trim().replaceAll('#', '');
    if (s.length == 3) s = s.split('').map((c) => '$c$c').join();
    if (s.length == 6) s = 'FF$s';
    final v = int.tryParse(s, radix: 16);
    return v == null ? Colors.grey : Color(v);
  }
}
