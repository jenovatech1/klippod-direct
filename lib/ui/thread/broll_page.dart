import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';

import '../../services/broll_service.dart';
import '../../services/video_pipeline.dart';
import '../../state/clip_form.dart';
import '../design/klippod_ui.dart';
import '../../utils/file_picker_guard.dart';
import '../paywall/require_pro.dart';

class BrollPage extends ConsumerStatefulWidget {
  const BrollPage({super.key});

  @override
  ConsumerState<BrollPage> createState() => _BrollPageState();
}

class _BrollPageState extends ConsumerState<BrollPage> {
  final _topicController = TextEditingController();
  bool _busy = false;
  double _progress = 0;
  String _stage = '';
  String? _error;
  String? _outputPath;
  String? _videoName;

  @override
  void dispose() {
    _topicController.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final state = ref.read(clipFormProvider);
    if (!state.hasStockApiKey) {
      setState(() => _error =
          'Butuh Pixabay API key. Isi di Pengaturan.');
      return;
    }
    final topics = _topicController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (topics.isEmpty) {
      setState(() => _error = 'Isi topik B-Roll (pisah dengan koma).');
      return;
    }

    final picked = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.video,
        allowCompression: false,
        withReadStream: true,
        withData: false,
      ),
    );
    if (picked == null || picked.files.isEmpty) return;

    setState(() {
      _busy = true;
      _error = null;
      _outputPath = null;
      _progress = 0;
      _stage = 'Menyiapkan…';
      _videoName = picked.files.single.name;
    });

    try {
      final pipeline = ref.read(videoPipelineProvider);
      final cached = await pipeline.cachePickedFile(picked.files.single);
      final out = await ref.read(brollServiceProvider).applyBroll(
        source: cached,
        pexelsKey: state.pexelsApiKey,
        pixabayKey: state.pixabayApiKey,
        manualQueries: topics,
        onProgress: (p, label) {
          if (mounted) {
            setState(() {
              _progress = p;
              _stage = label;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() => _outputPath = out.path);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final path = _outputPath;
    if (path == null) return;
    final ok = await ensureProExport(context, ref);
    if (!ok || !mounted) return;
    try {
      await Gal.putVideo(path, album: 'Klippod');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Video B-Roll tersimpan ke galeri.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal simpan: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('B-Roll (Pexels)')),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
            children: [
              Text(
                'Sisipkan foto stok Pexels sebagai B-Roll ke video kamu '
                '(otomatis di beberapa titik, dengan fade).',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _topicController,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Topik B-Roll (pisah koma)',
                  hintText: 'stock market chart, city street, coffee shop',
                  prefixIcon: Icon(Icons.tag),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Tips: pakai kata kunci Bahasa Inggris agar hasil Pexels lebih relevan.',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Colors.white54,
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _busy ? null : _run,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.movie_filter_outlined),
                label: Text(_busy ? 'Memproses…' : 'Pilih video & tambah B-Roll'),
              ),
              if (_videoName != null) ...[
                const SizedBox(height: 8),
                Text(
                  _videoName!,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Colors.white54,
                  ),
                ),
              ],
              if (_busy) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(
                  value: _progress <= 0 ? null : _progress,
                ),
                const SizedBox(height: 6),
                Text(
                  _stage,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Colors.white54,
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0x33E53935),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(_error!),
                ),
              ],
              if (_outputPath != null) ...[
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: KlippodUi.surfaceDecoration(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Video B-Roll siap',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        File(_outputPath!).path,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Colors.white54,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _save,
                        icon: const Icon(Icons.download_rounded),
                        label: const Text('Simpan ke galeri'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
