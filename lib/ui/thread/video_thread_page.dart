import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/clip_models.dart';
import '../../models/thread_models.dart';
import '../../services/ai_orchestrator.dart';
import '../../services/groq_service.dart';
import '../../services/thread_service.dart';
import '../../services/video_pipeline.dart';
import '../../state/clip_form.dart';
import '../../utils/thread_text.dart';
import '../../utils/file_picker_guard.dart';
import '../design/klippod_ui.dart';
import 'thread_results_view.dart';

class VideoThreadPage extends ConsumerStatefulWidget {
  const VideoThreadPage({
    super.key,
    this.initialAudio,
    this.initialTranscript,
    this.initialResult,
    this.sourceTitle,
  });

  final File? initialAudio;
  final String? initialTranscript;
  final ThreadResult? initialResult;
  final String? sourceTitle;

  @override
  ConsumerState<VideoThreadPage> createState() => _VideoThreadPageState();
}

class _VideoThreadPageState extends ConsumerState<VideoThreadPage> {
  bool _busy = false;
  double _progress = 0;
  String _stage = '';
  String? _error;
  ThreadResult? _result;
  String? _videoName;

  @override
  void initState() {
    super.initState();
    if (widget.initialResult != null) {
      _result = widget.initialResult;
      _videoName = widget.sourceTitle;
      return;
    }
    if (widget.initialAudio != null ||
        (widget.initialTranscript != null &&
            widget.initialTranscript!.trim().isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runImported());
    }
  }

  String _fmt(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String _buildTranscript(TranscriptResult result) {
    if (result.cues.isEmpty) return result.text;
    final buf = StringBuffer();
    for (final c in result.cues) {
      final line = c.text.trim();
      if (line.isEmpty) continue;
      buf.writeln('[${_fmt(c.start)}-${_fmt(c.end)}] $line');
    }
    final s = buf.toString().trim();
    return s.isEmpty ? result.text : s;
  }

  Future<void> _runImported() async {
    final state = ref.read(clipFormProvider);
    if (state.groqApiKey.trim().isEmpty &&
        state.geminiApiKey.trim().isEmpty &&
        !state.localWhisperReady &&
        (widget.initialTranscript == null ||
            widget.initialTranscript!.trim().isEmpty)) {
      setState(() => _error = threadNoKeyMsg);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
      _progress = 0;
      _stage = 'Menyiapkan clip thread…';
      _videoName = widget.sourceTitle ?? widget.initialAudio?.path;
    });
    try {
      var transcript = widget.initialTranscript?.trim() ?? '';
      String? mediaPath = widget.initialAudio?.path;
      if (transcript.isEmpty && widget.initialAudio != null) {
        setState(() => _stage = 'Transkripsi…');
        File audio = widget.initialAudio!;
        final lower = audio.path.toLowerCase();
        if (!(lower.endsWith('.m4a') ||
            lower.endsWith('.mp3') ||
            lower.endsWith('.wav') ||
            lower.endsWith('.aac'))) {
          audio = await ref
              .read(videoPipelineProvider)
              .extractAudioSegment(audio, mono16k: true);
        }
        final transcriptResult = await ref.read(aiOrchestratorProvider).transcribeAudio(
          audioFile: audio,
          groqApiKey: state.groqApiKey,
          geminiApiKey: state.geminiApiKey,
          groqModel:
              state.selectedTranscriptionModel ??
              GroqService.defaultTranscriptionModel,
          onProgress: (p, label, provider) {
            if (mounted) {
              setState(() {
                _progress = p;
                _stage = '$label ($provider)';
              });
            }
          },
        );
        transcript = _buildTranscript(transcriptResult);
      }
      setState(() => _stage = 'Menulis thread…');
      final isVideo = mediaPath != null &&
          (mediaPath.toLowerCase().endsWith('.mp4') ||
              mediaPath.toLowerCase().endsWith('.mov'));
      final result = await ref.read(threadServiceProvider).generateFromTranscript(
        transcript: transcript,
        videoPath: isVideo ? mediaPath : null,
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

  Future<void> _run() async {
    final state = ref.read(clipFormProvider);
    if (state.groqApiKey.trim().isEmpty &&
        state.geminiApiKey.trim().isEmpty &&
        !state.localWhisperReady) {
      setState(() => _error = threadNoKeyMsg);
      return;
    }

    final picked = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['mp4', 'mov', 'm4a', 'mp3', 'wav', 'aac'],
        allowCompression: false,
        withReadStream: true,
        withData: false,
      ),
    );
    if (picked == null || picked.files.isEmpty) return;

    setState(() {
      _busy = true;
      _error = null;
      _result = null;
      _progress = 0;
      _stage = 'Menyiapkan video…';
      _videoName = picked.files.single.name;
    });

    try {
      final pipeline = ref.read(videoPipelineProvider);
      final cached = await pipeline.cachePickedFile(picked.files.single);

      setState(() => _stage = 'Ekstrak audio…');
      final lower = cached.path.toLowerCase();
      final isAudio = lower.endsWith('.m4a') ||
          lower.endsWith('.mp3') ||
          lower.endsWith('.wav') ||
          lower.endsWith('.aac');
      final audio = isAudio
          ? cached
          : await pipeline.extractAudioSegment(cached, mono16k: true);

      setState(() => _stage = 'Transkripsi…');
      final orchestrator = ref.read(aiOrchestratorProvider);
      final transcriptResult = await orchestrator.transcribeAudio(
        audioFile: audio,
        groqApiKey: state.groqApiKey,
        geminiApiKey: state.geminiApiKey,
        groqModel:
            state.selectedTranscriptionModel ??
            GroqService.defaultTranscriptionModel,
        onProgress: (p, label, provider) {
          if (mounted) {
            setState(() {
              _progress = p;
              _stage = '$label ($provider)';
            });
          }
        },
      );

      final transcript = _buildTranscript(transcriptResult);
      setState(() => _stage = 'Menulis thread…');
      final result = await ref.read(threadServiceProvider).generateFromTranscript(
        transcript: transcript,
        videoPath: isAudio ? null : cached.path,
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
      appBar: AppBar(title: const Text('Video → Thread')),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
            children: [
              Text(
                'Video atau audio → teks thread + cover + carousel. '
                'Tanpa unduh YouTube di app ini.',
                style: Theme.of(context).textTheme.bodyMedium,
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
                    : const Icon(Icons.video_library_outlined),
                label: Text(_busy ? 'Memproses…' : 'Pilih video/audio & buat thread'),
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
