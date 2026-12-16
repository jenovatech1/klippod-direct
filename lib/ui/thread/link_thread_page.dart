import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/thread_models.dart';
import '../../services/thread_service.dart';
import '../../state/clip_form.dart';
import '../../utils/thread_text.dart';
import '../design/klippod_ui.dart';
import 'thread_results_view.dart';

class LinkThreadPage extends ConsumerStatefulWidget {
  const LinkThreadPage({super.key});

  @override
  ConsumerState<LinkThreadPage> createState() => _LinkThreadPageState();
}

class _LinkThreadPageState extends ConsumerState<LinkThreadPage> {
  final _urlController = TextEditingController();
  bool _busy = false;
  String _stage = '';
  String? _error;
  ThreadResult? _result;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final url = _urlController.text.trim();
    if (!RegExp(r'^https?://').hasMatch(url)) {
      setState(() => _error = 'URL harus diawali http:// atau https://');
      return;
    }
    final state = ref.read(clipFormProvider);
    if (state.groqApiKey.trim().isEmpty && state.geminiApiKey.trim().isEmpty) {
      setState(() => _error = threadNoKeyMsg);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
      _stage = 'Memproses…';
    });
    try {
      final result = await ref.read(threadServiceProvider).generateFromLink(
        url: url,
        groqKey: state.groqApiKey,
        geminiKey: state.geminiApiKey,
        pexelsKey: state.pexelsApiKey,
        pixabayKey: state.pixabayApiKey,
        onStage: (s) {
          if (mounted) setState(() => _stage = s);
        },
      );
      if (!mounted) return;
      setState(() => _result = result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Link → Thread')),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
            children: [
              Text(
                'Berita / artikel → teks siap post + foto',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _urlController,
                keyboardType: TextInputType.url,
                enabled: !_busy,
                decoration: const InputDecoration(
                  hintText: 'https://news.detik.com/...',
                  prefixIcon: Icon(Icons.link),
                ),
                onSubmitted: (_) => _busy ? null : _run(),
              ),
              const SizedBox(height: 8),
              Text(
                'Groq Compound (utama) / Gemini fallback. Foto: dari berita + Pexels.',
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
                    : const Icon(Icons.auto_awesome),
                label: Text(_busy ? _stage : 'Buat thread'),
              ),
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
              if (_result != null) ...[
                const SizedBox(height: 20),
                ThreadResultsView(result: _result!),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
