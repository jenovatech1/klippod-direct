import 'package:klippod/services/klippod_ai.dart';
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/services/preview_proxy_service.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/services/process_recovery.dart';
import 'package:klippod/services/share_service.dart';
import 'package:klippod/services/video_playback_gate.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/dialogs/ai_key_required_dialog.dart';
import 'package:klippod/ui/paywall/paywall_page.dart';
import 'package:klippod/utils/device_memory.dart';
import 'package:klippod/utils/file_picker_guard.dart';
import 'package:klippod/utils/manual_ranges_parser.dart';
import 'package:klippod/widgets/player_page.dart';

// ── Enums ─────────────────────────────────────────────────────────────────────

enum _SplitMode { byCount, byDuration, ai, manual }

enum _OutputMode { original, portrait }

// ── Page ─────────────────────────────────────────────────────────────────────

class SplitVideoPage extends ConsumerStatefulWidget {
  final VideoPipeline pipeline;

  const SplitVideoPage({super.key, required this.pipeline});

  @override
  ConsumerState<SplitVideoPage> createState() => _SplitVideoPageState();
}

class _SplitVideoPageState extends ConsumerState<SplitVideoPage> {
  static const _manualSample =
      '0:01:00 - 0:02:00\n0:02:00 - 0:03:00\n0:03:00 - 0:04:00';

  File? _videoFile;
  VideoPlayerController? _controller;
  VideoSourceInfo? _sourceInfo;
  bool _ready = false;
  Duration _duration = Duration.zero;

  _SplitMode _mode = _SplitMode.byCount;
  _OutputMode _outputMode = _OutputMode.original;
  final _countCtrl = TextEditingController(text: '5');
  final _durCtrl = TextEditingController(text: '60');
  late final TextEditingController _manualTextCtrl;
  List<ManualRangeParseIssue> _manualIssues = const [];
  List<ClipSegment> _aiSegments = const [];
  bool _aiDetecting = false;

  bool _rendering = false;
  bool _cancelRequested = false;

  @override
  void initState() {
    super.initState();
    _manualTextCtrl = TextEditingController(text: _manualSample);
    VideoPlaybackGate.instance.register(this, _releasePlayerForRender);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pickVideo());
  }

  Future<void> _releasePlayerForRender() async {
    final c = _controller;
    if (c == null) return;
    _controller = null;
    if (mounted) {
      setState(() {
        _ready = false;
      });
    }
    try {
      await c.pause();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    VideoPlaybackGate.instance.unregister(this);
    _controller?.dispose();
    _countCtrl.dispose();
    _durCtrl.dispose();
    _manualTextCtrl.dispose();
    super.dispose();
  }

  // ── Pick video ─────────────────────────────────────────────────────────────

  Future<void> _pickVideo() async {
    // System picker — no READ_MEDIA_* permission (Play photo/video policy).
    try {
      final result = await FilePickerGuard.pickFiles(
        () => FilePicker.platform.pickFiles(
          type: FileType.video,
          allowCompression: false,
          withReadStream: true,
          withData: false,
        ),
      );
      if (result == null || result.files.isEmpty) {
        if (mounted && !_ready) Navigator.of(context).pop();
        return;
      }
      final file = await widget.pipeline.cachePickedFile(result.files.single);
      final ctrl = VideoPlayerController.file(file);
      VideoSourceInfo? info;
      try {
        await ctrl.initialize();
        info = await widget.pipeline.useLocalSource(file);
      } catch (e) {
        await ctrl.dispose();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Gagal memuat video: $e')));
        if (!_ready) Navigator.of(context).pop();
        return;
      }
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      final prev = _controller;
      setState(() {
        _videoFile = file;
        _controller = ctrl;
        _sourceInfo = info;
        _duration = ctrl.value.duration;
        _aiSegments = const [];
        _ready = true;
      });
      await prev?.dispose();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Gagal import video: $e')));
      if (!_ready) Navigator.of(context).pop();
    }
  }

  // ── Computed ───────────────────────────────────────────────────────────────

  List<ClipSegment> _buildEqualSegments() {
    final count = _equalClipCount;
    final clipDur = _equalClipDuration;
    if (count < 1 ||
        clipDur.inMilliseconds <= 0 ||
        _duration == Duration.zero) {
      return const [];
    }
    final out = <ClipSegment>[];
    for (var i = 0; i < count; i++) {
      final start = Duration(milliseconds: clipDur.inMilliseconds * i);
      if (start >= _duration) break;
      final remaining = _duration - start;
      final dur = i == count - 1 ? remaining : clipDur;
      if (dur.inMilliseconds <= 0) break;
      out.add(
        ClipSegment(index: i, start: start, end: start + dur, enabled: true),
      );
    }
    return out;
  }

  List<ClipSegment> _buildManualSegments() {
    final result = parseManualRanges(
      _manualTextCtrl.text,
      videoDuration: _duration == Duration.zero ? null : _duration,
    );
    if (!result.isValid) return const [];
    return [
      for (var i = 0; i < result.segments.length; i++)
        result.segments[i].copyWith(index: i, enabled: true),
    ];
  }

  void _refreshManualParse() {
    final result = parseManualRanges(
      _manualTextCtrl.text,
      videoDuration: _duration == Duration.zero ? null : _duration,
    );
    setState(() => _manualIssues = result.issues);
  }

  List<ClipSegment> get _segmentsToRender {
    switch (_mode) {
      case _SplitMode.byCount:
      case _SplitMode.byDuration:
        return _buildEqualSegments();
      case _SplitMode.ai:
        return _aiSegments;
      case _SplitMode.manual:
        return _buildManualSegments();
    }
  }

  int get _equalClipCount {
    if (_mode == _SplitMode.byCount) {
      final n = int.tryParse(_countCtrl.text) ?? 0;
      return n.clamp(1, 999);
    }
    final sec = int.tryParse(_durCtrl.text) ?? 0;
    if (sec <= 0 || _duration == Duration.zero) return 0;
    return (_duration.inSeconds / sec).ceil();
  }

  Duration get _equalClipDuration {
    if (_mode == _SplitMode.byCount) {
      final n = _equalClipCount;
      if (n <= 0 || _duration == Duration.zero) return Duration.zero;
      return Duration(milliseconds: (_duration.inMilliseconds / n).round());
    }
    final sec = int.tryParse(_durCtrl.text) ?? 0;
    return Duration(seconds: sec.clamp(1, 86400));
  }

  bool get _canRender {
    if (!_ready || _rendering || _aiDetecting) return false;
    if (_duration == Duration.zero) return false;
    final segs = _segmentsToRender;
    return segs.isNotEmpty && segs.every(_isSegmentWithinSource);
  }

  bool _isSegmentWithinSource(ClipSegment segment) {
    final start = segment.start;
    final end = segment.end;
    return start != null &&
        end != null &&
        start >= Duration.zero &&
        end <= _duration &&
        end - start >= const Duration(seconds: 1);
  }

  Future<void> _runAiDetect() async {
    final file = _videoFile;
    if (file == null || !_ready || _aiDetecting || _rendering) return;
    final form = ref.read(clipFormProvider);
    if (!form.hasAnyAiKey) {
      final ok = await showAiKeyRequiredDialog(context);
      if (!ok || !mounted) return;
      if (!ref.read(clipFormProvider).hasAnyAiKey) return;
    }
    if (!mounted) return;
    final live = ref.read(clipFormProvider);
    final ai = ref.read(aiOrchestratorProvider);
    setState(() {
      _aiDetecting = true;
      _aiSegments = const [];
    });
    final detectNotifier = ValueNotifier<(double, String)>((
      0.05,
      'Menyiapkan audio…',
    ));
    var detectCancelled = false;
    var dialogClosed = false;
    Timer? creepTimer;
    final navigator = Navigator.of(context, rootNavigator: true);
    final progressRoute = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SplitProgressDialog(
        notifier: detectNotifier,
        title: 'Deteksi klip AI',
        icon: Icons.auto_awesome_rounded,
        onCancel: () {
          if (detectCancelled) return;
          detectCancelled = true;
          creepTimer?.cancel();
          detectNotifier.value = (0, 'Membatalkan deteksi…');
          unawaited(widget.pipeline.cancelActiveRender());
        },
      ),
    );
    navigator.push(progressRoute);
    void closeDetectDialog() {
      if (dialogClosed) return;
      dialogClosed = true;
      if (navigator.mounted && progressRoute.isActive) {
        navigator.removeRoute(progressRoute);
      }
      detectNotifier.dispose();
    }

    bool stopped() =>
        detectCancelled || !mounted || _videoFile?.path != file.path;

    void updateProgress(double progress, String label) {
      if (!dialogClosed && !stopped()) {
        detectNotifier.value = (progress, label);
      }
    }

    // Creep progress supaya user tahu proses jalan (transcribe tak beri progress halus).
    var creep = 0.08;
    creepTimer = Timer.periodic(const Duration(milliseconds: 600), (_) {
      if (creep < 0.9) {
        creep += 0.015;
        final label = creep < 0.35
            ? 'Mentranskrip audio…'
            : creep < 0.7
            ? 'Menganalisis isi video…'
            : 'Memilih momen terbaik…';
        updateProgress(creep, label);
      }
    });

    final recovery = await ProcessRecovery.instance.begin(
      operation: 'Mendeteksi klip AI',
      phase: 'Menyiapkan deteksi klip',
    );
    try {
      if (stopped()) return;
      widget.pipeline.resetCancelFlag();
      await VideoPlaybackGate.instance.releaseAll();
      if (stopped()) return;
      final span = _duration > const Duration(minutes: 30)
          ? const Duration(minutes: 30)
          : _duration;
      final List<ClipSegment> segs;
      if(KlippodAi.instance.enabled){
        segs=(await KlippodAi.instance.analyze(file,Duration.zero,span,
          progress:(v,label)=>updateProgress(.08+v*.84,label),
          check:(){if(stopped())throw const FormatException('Dibatalkan.');})).clips;
      }else{
      final useLocal =
          live.localWhisperReady &&
          live.groqApiKey.trim().isEmpty &&
          live.geminiApiKey.trim().isEmpty;
      updateProgress(0.08, 'Mengekstrak audio…');
      await recovery.phase('Mengekstrak audio untuk deteksi klip');
      final audio = await widget.pipeline.extractAudioSegment(
        file,
        start: Duration.zero,
        duration: span,
        mono16k: true,
        asWavPcm: useLocal,
        isCancelled: stopped,
      );
      TranscriptResult transcript;
      try {
        if (stopped()) return;
        updateProgress(creep, 'Mentranskrip audio…');
        await recovery.phase('Mentranskrip audio');
        transcript = await ai.transcribeAudio(
          audioFile: audio,
          groqApiKey: live.groqApiKey,
          geminiApiKey: live.geminiApiKey,
          groqModel: GroqService.defaultTranscriptionModel,
        );
      } finally {
        try {
          if (await audio.exists()) await audio.delete();
        } catch (_) {}
      }
      if (stopped()) return;
      updateProgress(
        creep.clamp(0.6, 0.92).toDouble(),
        'Memilih momen terbaik…',
      );
      await recovery.phase('Memilih momen klip dengan AI');
      segs = await ai.suggestHooks(
        transcript: transcript.toTimestampedTranscript(),
        transcriptResult: transcript,
        videoDuration: _duration,
        groqApiKey: live.groqApiKey,
        geminiApiKey: live.geminiApiKey,
        openrouterApiKey: live.openrouterApiKey,
        groqModel: GroqService.normalizeClipModelId(live.selectedClipModel),
        promptMode: live.groqPromptMode,
        engine: live.autoClipEngine,
        clipDurationHint: live.aiClipDurationPreset.aiPromptHint,
        youtubeUrl: live.sourceYoutubeUrl,
      );
      }
      creepTimer.cancel();
      if (stopped()) return;
      updateProgress(1.0, 'Selesai');
      closeDetectDialog();
      setState(() {
        _aiSegments = [
          for (var i = 0; i < segs.length; i++)
            segs[i].copyWith(index: i, enabled: true),
        ];
        _aiDetecting = false;
      });
      if (_aiSegments.isEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('AI tidak menemukan klip.')),
        );
      }
    } catch (e) {
      creepTimer.cancel();
      closeDetectDialog();
      if (!mounted || stopped()) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Deteksi AI gagal: $e')));
    } finally {
      creepTimer.cancel();
      closeDetectDialog();
      try {
        if (mounted) {
          await recovery.phase('Memulihkan preview video');
          await _restoreSourcePlayer();
          if (mounted) setState(() => _aiDetecting = false);
        }
      } finally {
        await recovery.finish();
      }
    }
  }

  // ── Render ─────────────────────────────────────────────────────────────────

  Future<void> _render() async {
    final file = _videoFile;
    final segments = _segmentsToRender;
    if (file == null || !_canRender || segments.isEmpty) return;

    final usePortrait = _outputMode == _OutputMode.portrait;
    final hasAccess = await ref
        .read(purchaseNotifierProvider.notifier)
        .hasEntitlementForRender();

    if (!mounted) return;
    if (!await confirmRenderIfMemoryLow(context)) return;
    if (!mounted) return;

    _cancelRequested = false;
    widget.pipeline.resetCancelFlag();
    setState(() => _rendering = true);

    final notifier = ValueNotifier<(double, String)>((0.0, 'Memulai...'));
    final navigator = Navigator.of(context, rootNavigator: true);
    final progressRoute = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SplitProgressDialog(
        notifier: notifier,
        onCancel: () {
          _cancelRequested = true;
          widget.pipeline.cancelActiveRender();
        },
      ),
    );
    navigator.push(progressRoute);
    var progressClosed = false;

    void closeDialog() {
      if (progressClosed) return;
      progressClosed = true;
      if (navigator.mounted && progressRoute.isActive) {
        navigator.removeRoute(progressRoute);
      }
      notifier.dispose();
    }

    void updateProgress(double progress, String label) {
      if (!progressClosed && mounted) notifier.value = (progress, label);
    }

    final results = <File>[];
    final count = segments.length;
    final recovery = await ProcessRecovery.instance.begin(
      operation: 'Membagi video',
      phase: 'Menyiapkan pembagian video',
    );
    try {
      if (!mounted || _cancelRequested) return;
      await VideoPlaybackGate.instance.releaseAll();
      if (!mounted) return;
      for (var i = 0; i < count; i++) {
        if (_cancelRequested || !mounted) break;
        final seg = segments[i];
        final start = seg.start ?? Duration.zero;
        final end = seg.end ?? (start + const Duration(seconds: 1));
        final dur = end - start;
        if (dur.inMilliseconds <= 0) continue;

        updateProgress(i / count, 'Klip ${i + 1} dari $count...');

        if (usePortrait) {
          await recovery.phase('Merender klip portrait');
          final (out, _) = await widget.pipeline.renderClip(
            source: file,
            sourceInfo: _sourceInfo,
            segment: ClipSegment(index: i, start: start, end: end),
            ratio: RatioOption.portrait916,
            subtitles: false,
            addWatermark: !hasAccess,
            onProgress: (p, phase) {
              updateProgress((i + p) / count, phase);
            },
          );
          results.add(out);
          updateProgress(
            ((i + 0.9) / count).clamp(0.0, 1.0).toDouble(),
            'Menyiapkan preview...',
          );
          await recovery.phase('Menyiapkan preview hasil');
          try {
            await const PreviewProxyService().prepare(out);
          } catch (_) {}
        } else {
          // Stream copy — cepat, tanpa re-encode (render path yang dioptimasi).
          await recovery.phase('Memotong video');
          final out = await widget.pipeline.splitClip(
            source: file,
            start: start,
            clipDuration: dur,
            index: i,
          );
          results.add(out);
          updateProgress(
            ((i + 1.0) / count).clamp(0.0, 1.0).toDouble(),
            'Klip ${i + 1} selesai',
          );
        }
      }
    } catch (e) {
      if (mounted && !_cancelRequested) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Gagal: $e')));
      }
    } finally {
      closeDialog();
      try {
        if (mounted && results.isEmpty) {
          await recovery.phase('Memulihkan preview video');
          await _restoreSourcePlayer();
        }
        if (mounted) setState(() => _rendering = false);
      } finally {
        await recovery.finish();
      }
    }

    if (!mounted) return;

    if (results.isEmpty) return;
    await _showResults(results);
  }

  Future<void> _releaseSourcePlayer() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    _controller = null;
    if (mounted) setState(() => _ready = false);
    await ctrl.dispose();
  }

  Future<void> _restoreSourcePlayer() async {
    final file = _videoFile;
    if (!mounted || file == null || _controller != null) return;
    final ctrl = VideoPlayerController.file(file);
    try {
      await ctrl.initialize();
      if (!mounted || _videoFile?.path != file.path) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _controller = ctrl;
        _duration = ctrl.value.duration;
        _ready = true;
      });
    } catch (e) {
      try {
        await ctrl.dispose();
      } catch (_) {}
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Preview tidak bisa dipulihkan. Pilih video lagi. ($e)',
          ),
        ),
      );
    }
  }

  Future<void> _showResults(List<File> clips) async {
    await _releaseSourcePlayer();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppTheme.surfaceHigh,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        isScrollControlled: true,
        builder: (_) => _SplitResultSheet(
          clips: clips,
          pipeline: widget.pipeline,
          messenger: messenger,
          onPaywall: () async {
            if (!mounted) return false;
            await Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const PaywallPage()));
            if (!mounted) return false;
            return ref
                .read(purchaseNotifierProvider.notifier)
                .hasEntitlementForRender();
          },
        ),
      );
    } finally {
      if (mounted) await _restoreSourcePlayer();
    }
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  String _fmtDur(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (h > 0) return '${h}j ${m}m ${s}d';
    if (d.inMinutes > 0) return '${m}m ${s}d';
    return '${s}d';
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bagi Video'),
        actions: [
          if (_videoFile != null && !_rendering && !_aiDetecting)
            IconButton(
              tooltip: 'Ganti video',
              onPressed: _rendering ? null : _pickVideo,
              icon: const Icon(Icons.video_library_outlined),
            ),
          if (_ready && !_rendering)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton.icon(
                onPressed: _canRender ? _render : null,
                icon: const Icon(Icons.content_cut_rounded, size: 18),
                label: const Text('Bagi'),
              ),
            ),
        ],
      ),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          Column(
            children: [
              if (_ready && !_canRender && !_aiDetecting)
                Material(
                  color: Colors.black.withValues(alpha: 0.35),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Text(
                      _mode == _SplitMode.ai
                          ? 'Jalankan Deteksi AI dulu, atau pastikan klip valid.'
                          : _mode == _SplitMode.manual
                          ? 'Periksa format range manual (contoh: 0:01:00 - 0:02:00).'
                          : 'Atur jumlah/durasi bagian supaya valid.',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              Expanded(child: _ready ? _buildEditor(bottomPad) : _buildEmpty()),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    if (_videoFile != null && !_rendering && !_aiDetecting) {
      return Center(
        child: FilledButton.icon(
          onPressed: _pickVideo,
          icon: const Icon(Icons.video_library_outlined),
          label: const Text('Pilih video lagi'),
        ),
      );
    }
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('Memilih video…', style: TextStyle(color: Colors.white70)),
        ],
      ),
    );
  }

  Widget _buildEditor(double bottomPad) {
    final segs = _segmentsToRender;
    final equalCount = _equalClipCount;
    final equalDur = _equalClipDuration;
    final equalOk = equalCount >= 2 && equalDur.inSeconds >= 1;

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + bottomPad),
      children: [
        // Video info
        _VideoInfoCard(
          file: _videoFile!,
          controller: _controller,
          duration: _duration,
        ),

        const SizedBox(height: 20),
        Text('Format output', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),

        SegmentedButton<_OutputMode>(
          segments: const [
            ButtonSegment(
              value: _OutputMode.original,
              label: Text('Asli'),
              icon: Icon(Icons.aspect_ratio_rounded),
            ),
            ButtonSegment(
              value: _OutputMode.portrait,
              label: Text('Portrait 9:16'),
              icon: Icon(Icons.crop_portrait_rounded),
            ),
          ],
          selected: {_outputMode},
          onSelectionChanged: (s) => setState(() => _outputMode = s.first),
        ),
        if (_outputMode == _OutputMode.original) ...[
          const SizedBox(height: 8),
          Text(
            'Mode Asli pakai potong cepat (stream copy, tanpa re-encode).',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],

        const SizedBox(height: 20),
        Text('Mode pembagian', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),

        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in const [
              (_SplitMode.byCount, 'Jumlah bagian', Icons.numbers_rounded),
              (_SplitMode.byDuration, 'Durasi rata', Icons.timer_outlined),
              (_SplitMode.ai, 'AI klip', Icons.auto_awesome_rounded),
              (_SplitMode.manual, 'Manual clip', Icons.edit_calendar_outlined),
            ])
              ChoiceChip(
                avatar: Icon(item.$3, size: 18),
                label: Text(item.$2),
                selected: _mode == item.$1,
                onSelected: _rendering || _aiDetecting
                    ? null
                    : (v) {
                        if (!v) return;
                        setState(() => _mode = item.$1);
                      },
              ),
          ],
        ),

        const SizedBox(height: 20),

        if (_mode == _SplitMode.byCount) ...[
          Text(
            'Bagi jadi berapa bagian?',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          _NumberField(
            controller: _countCtrl,
            hint: 'Contoh: 5',
            min: 2,
            max: 99,
            onChanged: (_) => setState(() {}),
          ),
        ] else if (_mode == _SplitMode.byDuration) ...[
          Text(
            'Durasi per bagian (detik)',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          _NumberField(
            controller: _durCtrl,
            hint: 'Contoh: 60',
            min: 1,
            max: 3600,
            onChanged: (_) => setState(() {}),
          ),
        ] else if (_mode == _SplitMode.ai) ...[
          Text(
            'AI pilih momen hook (mirip deteksi klip). Tanpa filter aneh — potong sesuai rentang AI.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: _aiDetecting || _rendering ? null : _runAiDetect,
            icon: _aiDetecting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome_rounded),
            label: Text(_aiDetecting ? 'Mendeteksi…' : 'Deteksi AI'),
          ),
          if (_aiSegments.isNotEmpty) ...[
            const SizedBox(height: 12),
            ..._aiSegments.map(
              (s) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'Klip ${s.index + 1}: ${_fmtDur(s.start ?? Duration.zero)}'
                  ' → ${_fmtDur(s.end ?? Duration.zero)}'
                  '${s.caption == null || s.caption!.isEmpty ? '' : ' · ${s.caption}'}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          ],
        ] else ...[
          Text(
            'Satu baris untuk satu clip. Format: `0:01:00 - 0:02:00`. '
            'Sample sudah terisi — ubah atau copy baris kalau mau lebih banyak.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (_duration > Duration.zero) ...[
            const SizedBox(height: 6),
            Text(
              'Durasi video: ${_fmtDur(_duration)}',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: Colors.white70),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _manualTextCtrl,
            keyboardType: TextInputType.multiline,
            maxLines: 8,
            minLines: 5,
            decoration: InputDecoration(
              hintText: _manualSample,
              alignLabelWithHint: true,
              filled: true,
              fillColor: Colors.black.withValues(alpha: 0.18),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            onChanged: (_) => _refreshManualParse(),
          ),
          if (_manualIssues.isNotEmpty) ...[
            const SizedBox(height: 10),
            ..._manualIssues.map(
              (issue) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  'Baris ${issue.lineNumber}: ${issue.message}',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: AppTheme.danger),
                ),
              ),
            ),
          ],
        ],

        const SizedBox(height: 20),

        // Preview info
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: _mode == _SplitMode.ai
              ? _InfoCard(
                  key: ValueKey('ai-${segs.length}'),
                  icon: Icons.info_outline_rounded,
                  child: Text(
                    segs.isEmpty
                        ? 'Jalankan Deteksi AI dulu.'
                        : 'Siap potong ${segs.length} klip hasil AI.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              : _mode == _SplitMode.manual
              ? _InfoCard(
                  key: ValueKey('manual-${segs.length}'),
                  icon: segs.isEmpty
                      ? Icons.warning_amber_rounded
                      : Icons.info_outline_rounded,
                  color: segs.isEmpty ? AppTheme.danger : AppTheme.accent,
                  child: Text(
                    segs.isEmpty
                        ? 'Isi minimal 1 rentang valid (end > start, ≥1 dtk).'
                        : 'Siap potong ${segs.length} clip manual.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              : equalOk
              ? _InfoCard(
                  key: ValueKey('$equalCount-${equalDur.inSeconds}'),
                  icon: Icons.info_outline_rounded,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Akan menghasilkan $equalCount klip',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Masing-masing ~${_fmtDur(equalDur)} per klip'
                        '${_mode == _SplitMode.byDuration ? ' (klip terakhir bisa lebih pendek)' : ''}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                )
              : _InfoCard(
                  key: const ValueKey('invalid'),
                  icon: Icons.warning_amber_rounded,
                  color: AppTheme.danger,
                  child: Text(
                    _mode == _SplitMode.byCount
                        ? 'Masukkan jumlah bagian minimal 2.'
                        : 'Durasi terlalu panjang atau terlalu pendek.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
        ),
      ],
    );
  }
}

// ── Sub-widgets ───────────────────────────────────────────────────────────────

class _VideoInfoCard extends StatelessWidget {
  final File file;
  final VideoPlayerController? controller;
  final Duration duration;

  const _VideoInfoCard({
    required this.file,
    required this.controller,
    required this.duration,
  });

  String _fmtDur(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = controller;
    final size = ctrl?.value.size ?? Size.zero;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: KlippodUi.surfaceDecoration(),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 64,
              height: 64,
              child: ctrl != null && ctrl.value.isInitialized
                  ? FittedBox(
                      fit: BoxFit.cover,
                      child: SizedBox(
                        width: size.width,
                        height: size.height,
                        child: VideoPlayer(ctrl),
                      ),
                    )
                  : Container(
                      color: const Color(0xFF0B1524),
                      child: const Icon(
                        Icons.video_file_outlined,
                        color: Colors.white38,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.uri.pathSegments.last,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Durasi: ${_fmtDur(duration)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final int min;
  final int max;
  final ValueChanged<String> onChanged;

  const _NumberField({
    required this.controller,
    required this.hint,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      onChanged: onChanged,
      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
      decoration: InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.05),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: AppTheme.stroke),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: AppTheme.stroke),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppTheme.accent),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        suffixText: 'min $min – max $max',
        suffixStyle: const TextStyle(color: Colors.white30, fontSize: 11),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final Widget child;
  final IconData icon;
  final Color color;

  const _InfoCard({
    super.key,
    required this.child,
    required this.icon,
    this.color = AppTheme.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 12),
          Expanded(child: child),
        ],
      ),
    );
  }
}

// ── Progress dialog ───────────────────────────────────────────────────────────

class _SplitProgressDialog extends StatelessWidget {
  final ValueNotifier<(double, String)> notifier;
  final VoidCallback onCancel;
  final String title;
  final IconData icon;

  const _SplitProgressDialog({
    required this.notifier,
    required this.onCancel,
    this.title = 'Memotong video',
    this.icon = Icons.content_cut_rounded,
  });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: Colors.transparent,
        child: ValueListenableBuilder<(double, String)>(
          valueListenable: notifier,
          builder: (_, value, __) {
            final progress = value.$1;
            final status = value.$2;
            return Container(
              padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
              decoration: BoxDecoration(
                color: AppTheme.surfaceHigh,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppTheme.stroke),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.4),
                    blurRadius: 32,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 72,
                    height: 72,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CircularProgressIndicator(
                          value: progress > 0 ? progress : null,
                          strokeWidth: 4,
                          color: AppTheme.accent,
                          backgroundColor: AppTheme.accent.withValues(
                            alpha: 0.15,
                          ),
                        ),
                        Icon(icon, color: AppTheme.accentStrong, size: 28),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    status,
                    style: const TextStyle(color: Colors.white54, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                  if (progress > 0) ...[
                    const SizedBox(height: 10),
                    Text(
                      '${(progress * 100).round()}%',
                      style: const TextStyle(
                        color: AppTheme.accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: onCancel,
                    child: const Text(
                      'Batal',
                      style: TextStyle(color: Colors.white54),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// ── Result sheet ──────────────────────────────────────────────────────────────

class _SplitResultSheet extends ConsumerWidget {
  final List<File> clips;
  final VideoPipeline pipeline;
  final ScaffoldMessengerState messenger;
  final Future<bool> Function() onPaywall;

  const _SplitResultSheet({
    required this.clips,
    required this.pipeline,
    required this.messenger,
    required this.onPaywall,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final purchase = ref.watch(purchaseNotifierProvider);
    final bottomPad = MediaQuery.of(context).padding.bottom;
    final hasAccess = purchase.hasEntitlement;

    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (_, scrollCtrl) {
        return Container(
          decoration: const BoxDecoration(
            color: AppTheme.surfaceHigh,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_outline,
                      color: AppTheme.accent,
                      size: 28,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${clips.length} klip siap',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const Text(
                            'Simpan atau bagikan tiap klip di bawah.',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasAccess)
                      TextButton.icon(
                        onPressed: () => _saveAll(clips, pipeline),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Simpan semua'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.accent,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              const Divider(color: AppTheme.stroke),
              Expanded(
                child: ListView.separated(
                  controller: scrollCtrl,
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + bottomPad),
                  itemCount: clips.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => _ClipRow(
                    index: i,
                    file: clips[i],
                    hasAccess: hasAccess,
                    pipeline: pipeline,
                    messenger: messenger,
                    onPaywall: onPaywall,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _saveAll(List<File> clips, VideoPipeline pipeline) async {
    messenger.showSnackBar(
      SnackBar(content: Text('Menyimpan ${clips.length} klip...')),
    );
    int saved = 0;
    final failed = <int>[];
    for (var i = 0; i < clips.length; i++) {
      try {
        await pipeline.exportToDownloads(clips[i].path);
        saved++;
      } catch (_) {
        failed.add(i + 1);
      }
    }
    messenger.clearSnackBars();
    final failedNote = failed.isEmpty
        ? ''
        : ' Gagal: klip ${failed.join(', ')}.';
    messenger.showSnackBar(
      SnackBar(
        content: Text('$saved dari ${clips.length} klip tersimpan.$failedNote'),
      ),
    );
  }
}

class _ClipRow extends StatelessWidget {
  final int index;
  final File file;
  final bool hasAccess;
  final VideoPipeline pipeline;
  final ScaffoldMessengerState messenger;
  final Future<bool> Function() onPaywall;

  const _ClipRow({
    required this.index,
    required this.file,
    required this.hasAccess,
    required this.pipeline,
    required this.messenger,
    required this.onPaywall,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: KlippodUi.surfaceDecoration(),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppTheme.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Center(
              child: Text(
                '${index + 1}',
                style: const TextStyle(
                  color: AppTheme.accent,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Klip ${index + 1}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          IconButton(
            tooltip: 'Preview',
            icon: const Icon(Icons.play_circle_outline, size: 20),
            color: Colors.white54,
            onPressed: () async {
              await Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute(
                  builder: (_) =>
                      PlayerPage(path: file.path, title: 'Klip ${index + 1}'),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Bagikan',
            icon: const Icon(Icons.share_rounded, size: 20),
            color: hasAccess ? AppTheme.accentStrong : Colors.white24,
            onPressed: () async {
              var ok = hasAccess;
              if (!ok) {
                ok = await onPaywall();
                if (!ok) return;
              }
              await ShareService.shareGeneral(file.path);
            },
          ),
          IconButton(
            tooltip: 'Simpan ke galeri',
            icon: const Icon(Icons.download_rounded, size: 20),
            color: hasAccess ? AppTheme.accent : Colors.white24,
            onPressed: () async {
              var ok = hasAccess;
              if (!ok) {
                ok = await onPaywall();
                if (!ok) return;
              }
              try {
                await pipeline.exportToDownloads(file.path);
                messenger.showSnackBar(
                  const SnackBar(content: Text('Klip tersimpan.')),
                );
              } catch (e) {
                messenger.showSnackBar(SnackBar(content: Text('Gagal: $e')));
              }
            },
          ),
        ],
      ),
    );
  }
}
