import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';

import '../../models/thread_models.dart';
import '../../services/social_post_service.dart';
import '../../services/social_prefs.dart';
import '../../theme/app_theme.dart';
import '../design/klippod_ui.dart';
import '../paywall/require_pro.dart';
import 'carousel_panel.dart';
import 'thread_cover_panel.dart';

enum _ThreadView { long, simple, cover, carousel }

class ThreadResultsView extends ConsumerStatefulWidget {
  final ThreadResult result;

  const ThreadResultsView({super.key, required this.result});

  @override
  ConsumerState<ThreadResultsView> createState() => _ThreadResultsViewState();
}

class _ThreadResultsViewState extends ConsumerState<ThreadResultsView> {
  int _selected = 0;
  _ThreadView _view = _ThreadView.long;
  bool _copied = false;
  bool _posting = false;

  ThreadClipItem get _thread => widget.result.threads[_selected];

  Future<void> _copy() async {
    final text = _view == _ThreadView.simple
        ? _thread.shortText
        : _thread.longText;
    await Clipboard.setData(ClipboardData(text: text));
    setState(() => _copied = true);
    Future.delayed(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _saveImage(String path) async {
    final ok = await ensureProExport(context, ref);
    if (!ok || !mounted) return;
    try {
      await Gal.putImage(path, album: 'Klippod');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gambar tersimpan ke galeri.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal simpan gambar: $e')),
      );
    }
  }

  Future<void> _autoPost() async {
    final ok = await ensureProExport(context, ref);
    if (!ok || !mounted) return;
    setState(() => _posting = true);
    try {
      final settings = await SocialPrefs().load();
      final images = [
        for (final s in _thread.scenes)
          if (s.path != null && File(s.path!).existsSync()) File(s.path!),
      ];
      final result = await SocialPostService().postText(
        settings: settings,
        title: _thread.title,
        text: _thread.longText,
        images: images,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Auto-post gagal: $e')),
      );
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final threads = widget.result.threads;
    if (threads.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Text('Tidak ada thread yang dihasilkan.'),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.result.notice != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0x33E8A838),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              widget.result.notice!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 12),
        ],
        Text(
          '${threads.length} hasil · via ${widget.result.provider}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        if (threads.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < threads.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      selected: _selected == i,
                      label: Text(
                        threads[i].title.isEmpty
                            ? 'Thread ${i + 1}'
                            : (threads[i].title.length > 42
                                  ? '${threads[i].title.substring(0, 42)}…'
                                  : threads[i].title),
                      ),
                      onSelected: (_) => setState(() => _selected = i),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        SegmentedButton<_ThreadView>(
          segments: const [
            ButtonSegment(value: _ThreadView.long, label: Text('Panjang')),
            ButtonSegment(value: _ThreadView.simple, label: Text('Simple')),
            ButtonSegment(value: _ThreadView.cover, label: Text('Cover')),
            ButtonSegment(value: _ThreadView.carousel, label: Text('Carousel')),
          ],
          selected: {_view},
          onSelectionChanged: (s) => setState(() => _view = s.first),
        ),
        const SizedBox(height: 12),
        if (_view == _ThreadView.carousel)
          CarouselPanel(key: ValueKey(_thread.id), thread: _thread)
        else if (_view == _ThreadView.cover)
          ThreadCoverPanel(
            key: ValueKey('cover_${_thread.id}'),
            thread: _thread,
            coverUrl: widget.result.coverUrl,
          )
        else ...[
          Row(
            children: [
              TextButton.icon(
                onPressed: _posting ? null : _autoPost,
                icon: _posting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.ios_share_rounded, size: 18),
                label: Text(_posting ? 'Mengirim…' : 'Auto-post'),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _copy,
                icon: Icon(_copied ? Icons.check : Icons.copy, size: 18),
                label: Text(_copied ? 'Tersalin' : 'Copy semua'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: KlippodUi.surfaceDecoration(),
            child: SelectableText(
              _view == _ThreadView.simple
                  ? _thread.shortText
                  : _thread.longText,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_thread.scenes.isNotEmpty) ...[
            Text(
              'Gambar terkait · ketuk untuk simpan',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              ),
              itemCount: _thread.scenes.length,
              itemBuilder: (context, i) {
                final scene = _thread.scenes[i];
                final path = scene.path;
                if (path == null || !File(path).existsSync()) {
                  return const ColoredBox(color: Colors.black26);
                }
                return GestureDetector(
                  onTap: () => _saveImage(path),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.file(File(path), fit: BoxFit.cover),
                        const Align(
                          alignment: Alignment.bottomRight,
                          child: Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(
                              Icons.download_rounded,
                              size: 18,
                              color: AppTheme.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ],
    );
  }
}
