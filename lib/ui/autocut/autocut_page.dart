import 'dart:async' show unawaited;
import 'package:klippod/services/klippod_ai.dart';
import '../depth_preview.dart';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/share_service.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/services/project_defaults.dart';
import 'package:klippod/services/preview_proxy_service.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/services/process_recovery.dart';
import 'package:klippod/services/video_playback_gate.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/paywall/paywall_page.dart';
import 'package:klippod/ui/dialogs/ai_key_required_dialog.dart';
import 'package:klippod/utils/device_memory.dart';
import 'package:klippod/utils/file_picker_guard.dart';
import 'package:klippod/widgets/player_page.dart';

// ── Preset (1:1 dengan Template di klip detail / kClipLayoutTemplateSpecs) ────

class _AutocutPreset {
  final String id;
  final String label;
  final String description;
  final RatioOption ratio;
  final GamerLayoutConfig gamerLayout;
  final SubtitleStyle subtitleStyle;
  final bool lockCaptionStyle;

  const _AutocutPreset({
    required this.id,
    required this.label,
    required this.description,
    required this.ratio,
    required this.gamerLayout,
    required this.subtitleStyle,
    this.lockCaptionStyle = false,
  });
}

SubtitleStyle _defaultAutocutSubtitle(ClipLayoutTemplate id) {
  const white = Color(0xFFFFFFFF);
  const clear = Color(0x00000000);
  return switch (id) {
    ClipLayoutTemplate.podcastFocus => const SubtitleStyle(
      captionStyle: SubtitleCaptionStyle.opusBeat,
      verticalOffset: 0.75,
      subtitleOffsetMs: 120,
      activeBackgroundColor: Color(0xFFFF4D9E),
      textColor: white,
      backgroundColor: clear,
    ),
    ClipLayoutTemplate.gamerLeft ||
    ClipLayoutTemplate.gamerRight ||
    ClipLayoutTemplate.cinematic => const SubtitleStyle(
      captionStyle: SubtitleCaptionStyle.borderPop,
      verticalOffset: 0.88,
      subtitleOffsetMs: 120,
      textColor: white,
      backgroundColor: clear,
    ),
    _ => const SubtitleStyle(
      captionStyle: SubtitleCaptionStyle.borderPop,
      verticalOffset: 0.85,
      subtitleOffsetMs: 120,
      textColor: white,
      backgroundColor: clear,
    ),
  };
}

SubtitleStyle _subtitleForTemplateSpec(ClipLayoutTemplateSpec spec) {
  if (spec.lockCaptionStyle && spec.lockedCaptionStyleId != null) {
    return subtitlePresetById(spec.lockedCaptionStyleId).style;
  }
  return _defaultAutocutSubtitle(spec.id);
}

/// Semua template layout (kecuali "Tanpa template") — sama daftar di klip detail.
final List<_AutocutPreset> _kPresets = [
  for (final spec in kClipLayoutTemplateSpecs)
    if (spec.id != ClipLayoutTemplate.none)
      _AutocutPreset(
        id: spec.id.name,
        label: spec.label,
        description: spec.description,
        ratio: spec.ratio,
        gamerLayout: spec.layout,
        subtitleStyle: _subtitleForTemplateSpec(spec),
        lockCaptionStyle: spec.lockCaptionStyle,
      ),
];

// ── Page ─────────────────────────────────────────────────────────────────────

class AutocutPage extends ConsumerStatefulWidget {
  final VideoPipeline pipeline;
  final String? initialVideoPath;

  const AutocutPage({super.key, required this.pipeline, this.initialVideoPath});

  @override
  ConsumerState<AutocutPage> createState() => _AutocutPageState();
}

class _AutocutPageState extends ConsumerState<AutocutPage> {
  // Video
  File? _videoFile;
  VideoSourceInfo? _sourceInfo;
  VideoPlayerController? _controller;
  bool _ready = false;
  bool _playing = false;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;

  // Trim
  Duration _trimStart = Duration.zero;
  Duration _trimEnd = Duration.zero;

  // Preset & layout
  int _selectedPreset = 0;
  GamerLayoutConfig _layoutConfig = const GamerLayoutConfig();
  double? _subtitleVerticalOffset;

  // Pinch base values
  double _pinchBaseFace = 1.0;
  double _pinchBaseGame = 1.0;

  // Render
  bool _rendering = false;
  bool _subtitles=true;
  bool _changedCaptions=false;
  Future<void> _readCaptionDefault()async{
    final defaults=await ref.read(projectDefaultsStoreProvider).loadSaved();
    if(mounted&&!_changedCaptions&&!_rendering&&defaults!=null){
      setState(()=>_subtitles=defaults.captionPresetId!=kNoSubtitlePresetId);
    }
  }
  bool _cancelRequested = false;
  String? _lastRenderedPath;

  @override
  void initState() {
    super.initState();
    unawaited(_readCaptionDefault());
    VideoPlaybackGate.instance.register(this, _releasePlayerForRender);
    _subtitleVerticalOffset =
        _kPresets[_selectedPreset].subtitleStyle.verticalOffset;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final p = widget.initialVideoPath;
      if (p != null && p.isNotEmpty) {
        final file = File(p);
        if (await file.exists()) {
          await _loadVideoFromFile(file);
          return;
        }
      }
      await _pickVideo();
    });
  }

  Future<void> _releasePlayerForRender() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    ctrl.removeListener(_onTick);
    _controller = null;
    if (mounted) {
      setState(() {
        _ready = false;
        _playing = false;
      });
    }
    try {
      await ctrl.pause();
    } catch (_) {}
    try {
      await ctrl.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    VideoPlaybackGate.instance.unregister(this);
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  // ── Tick ────────────────────────────────────────────────────────────────────

  void _onTick() {
    if (!mounted) return;
    final ctrl = _controller;
    if (ctrl == null) return;
    final pos = ctrl.value.position;
    if (_trimEnd > Duration.zero && pos >= _trimEnd) {
      ctrl.seekTo(_trimStart);
    }
    setState(() {
      _position = pos;
      _playing = ctrl.value.isPlaying;
    });
  }

  // ── Video ─────────────────────────────────────────────────────────────────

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
      final cached = await widget.pipeline.cachePickedFile(result.files.single);
      await _loadVideoFromFile(cached);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Gagal import video: $e')));
      if (!_ready) Navigator.of(context).pop();
    }
  }

  Future<void> _loadVideoFromFile(File file) async {
    VideoSourceInfo? info;
    try {
      info = await widget.pipeline.useLocalSource(file);
    } catch (e) {
      debugPrint('Probe video gagal: $e');
    }

    final ctrl = VideoPlayerController.file(file);
    try {
      await ctrl.initialize();
    } catch (e) {
      await ctrl.dispose();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Video tidak bisa diputar di perangkat ini. Coba file lain. ($e)',
          ),
        ),
      );
      if (!_ready) Navigator.of(context).pop();
      return;
    }
    ctrl.addListener(_onTick);
    ctrl.setLooping(false);

    if (!mounted) {
      ctrl.dispose();
      return;
    }

    if (info != null) {
      ref.read(clipFormProvider.notifier).markTemplateProject();
      ref.read(clipFormProvider.notifier).setLocalFile(file, info);
    }

    final dur = (info?.duration ?? Duration.zero) > Duration.zero
        ? info!.duration
        : ctrl.value.duration;

    final prevCtrl = _controller;
    prevCtrl?.removeListener(_onTick);

    setState(() {
      _videoFile = file;
      _sourceInfo = info;
      _controller = ctrl;
      _ready = true;
      _duration = dur;
      _trimStart = Duration.zero;
      _trimEnd = dur;
      _position = Duration.zero;
    });

    await prevCtrl?.dispose();
    await ctrl.seekTo(Duration.zero);
  }

  Future<void> _togglePlay() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    if (ctrl.value.isPlaying) {
      await ctrl.pause();
    } else {
      if (_position >= _trimEnd) await ctrl.seekTo(_trimStart);
      await ctrl.play();
    }
  }

  // ── Preset ──────────────────────────────────────────────────────────────────

  void _onPresetSelected(int i) {
    final preset = _kPresets[i];
    setState(() {
      _selectedPreset = i;
      _layoutConfig = preset.gamerLayout;
      _subtitleVerticalOffset = preset.subtitleStyle.verticalOffset;
    });
  }

  double _effectiveSubtitleOffset() {
    return _subtitleVerticalOffset ??
        _kPresets[_selectedPreset].subtitleStyle.verticalOffset;
  }

  // ── Clamp helpers (matches position_preview_page logic) ──────────────────

  (double, double) _clampOffsets({
    required Size area,
    required double scale,
    required double rawX,
    required double rawY,
  }) {
    final info = _sourceInfo;
    if (info == null || area.width <= 0 || area.height <= 0) {
      return (rawX.clamp(-1.0, 1.0), rawY.clamp(-1.0, 1.0));
    }
    final srcW = info.width.toDouble();
    final srcH = info.height.toDouble();
    final cover = _coverScale(
      srcW: srcW,
      srcH: srcH,
      dstW: area.width,
      dstH: area.height,
    );
    final scaledW = srcW * cover * scale;
    final scaledH = srcH * cover * scale;
    final maxX = ((scaledW - area.width).abs() / 2) / area.width;
    final maxY = ((scaledH - area.height).abs() / 2) / area.height;
    return (rawX.clamp(-maxX, maxX), rawY.clamp(-maxY, maxY));
  }

  double _coverScale({
    required double srcW,
    required double srcH,
    required double dstW,
    required double dstH,
  }) {
    return (dstW / srcW) > (dstH / srcH) ? (dstW / srcW) : (dstH / srcH);
  }

  // ── Layout adjustments ──────────────────────────────────────────────────────

  void _panFace(Offset delta, Size faceSize) {
    if (faceSize.isEmpty) return;
    final nextX = _layoutConfig.faceX + delta.dx / faceSize.width;
    final nextY = _layoutConfig.faceY + delta.dy / faceSize.height;
    final clamped = _clampOffsets(
      area: faceSize,
      scale: _layoutConfig.faceScale,
      rawX: nextX,
      rawY: nextY,
    );
    setState(() {
      _layoutConfig = _layoutConfig.copyWith(
        faceX: clamped.$1,
        faceY: clamped.$2,
      );
    });
  }

  void _setFaceScale(double scale, Size faceSize) {
    final clamped = _clampOffsets(
      area: faceSize,
      scale: scale,
      rawX: _layoutConfig.faceX,
      rawY: _layoutConfig.faceY,
    );
    setState(() {
      _layoutConfig = _layoutConfig.copyWith(
        faceScale: scale.clamp(0.3, 6.0),
        faceX: clamped.$1,
        faceY: clamped.$2,
      );
    });
  }

  void _resetFaceView() {
    setState(() {
      _layoutConfig = _layoutConfig.copyWith(
        faceX: _kPresets[_selectedPreset].gamerLayout.faceX,
        faceY: _kPresets[_selectedPreset].gamerLayout.faceY,
        faceScale: _kPresets[_selectedPreset].gamerLayout.faceScale,
      );
    });
  }

  void _panGame(Offset delta, Size gameSize) {
    if (gameSize.isEmpty) return;
    final nextX = _layoutConfig.gameOffsetX + delta.dx / gameSize.width;
    final nextY = _layoutConfig.gameOffsetY + delta.dy / gameSize.height;
    final clamped = _clampOffsets(
      area: gameSize,
      scale: _layoutConfig.gameScale,
      rawX: nextX,
      rawY: nextY,
    );
    setState(() {
      _layoutConfig = _layoutConfig.copyWith(
        gameOffsetX: clamped.$1,
        gameOffsetY: clamped.$2,
      );
    });
  }

  void _setGameScale(double scale, Size gameSize) {
    final clamped = _clampOffsets(
      area: gameSize,
      scale: scale,
      rawX: _layoutConfig.gameOffsetX,
      rawY: _layoutConfig.gameOffsetY,
    );
    setState(() {
      _layoutConfig = _layoutConfig.copyWith(
        gameScale: scale.clamp(0.3, 6.0),
        gameOffsetX: clamped.$1,
        gameOffsetY: clamped.$2,
      );
    });
  }

  void _resetGameView() {
    setState(() {
      _layoutConfig = _layoutConfig.copyWith(
        gameOffsetX: _kPresets[_selectedPreset].gamerLayout.gameOffsetX,
        gameOffsetY: _kPresets[_selectedPreset].gamerLayout.gameOffsetY,
        gameScale: _kPresets[_selectedPreset].gamerLayout.gameScale,
      );
    });
  }

  // ── Trim ────────────────────────────────────────────────────────────────────

  Duration _clampDur(Duration d, Duration lo, Duration hi) {
    if (d < lo) return lo;
    if (d > hi) return hi;
    return d;
  }

  void _onTrimStartChanged(Duration d) {
    final c = _clampDur(
      d,
      Duration.zero,
      _trimEnd - const Duration(milliseconds: 500),
    );
    setState(() => _trimStart = c);
    _controller?.seekTo(c);
  }

  void _onTrimEndChanged(Duration d) {
    final c = _clampDur(
      d,
      _trimStart + const Duration(milliseconds: 500),
      _duration,
    );
    setState(() => _trimEnd = c);
    _controller?.seekTo(c);
  }

  // ── Render ──────────────────────────────────────────────────────────────────

  Future<void> _render() async {
    final file = _videoFile;
    if (file == null || _rendering) return;

    final ai = ref.read(aiOrchestratorProvider);
    if (_subtitles && !ref.read(clipFormProvider).hasAnyAiKey) {
      final go = await showAiKeyRequiredDialog(context);
      if (!go || !mounted) return;
      if (!ref.read(clipFormProvider).hasAnyAiKey) return;
    }
    if (!mounted) return;
    if (!await confirmRenderIfMemoryLow(context)) return;
    if (!mounted) return;
    // Settings may have changed the keys or installed the local model.
    final formState = ref.read(clipFormProvider);
    final model = GroqService.defaultTranscriptionModel;
    final preset = _kPresets[_selectedPreset];
    final subtitleStyle = preset.subtitleStyle.copyWith(
      verticalOffset: _effectiveSubtitleOffset(),
    );

    _cancelRequested = false;
    widget.pipeline.resetCancelFlag();
    setState(() => _rendering = true);

    // Dialog popup progress (CapCut-style)
    final notifier = ValueNotifier<(double, String)>((
      0.0,
      'Mengekstrak audio...',
    ));
    final navigator = Navigator.of(context, rootNavigator: true);
    final progressRoute = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RenderProgressDialog(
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

    File? audioFile;
    List<SubtitleCue>? subtitleCues;
    var phase = 'transkripsi';
    final recovery = await ProcessRecovery.instance.begin(
      operation: 'Membuat klip Template',
      phase: 'Menyiapkan pemrosesan video',
      autofocus: _layoutConfig.autoFocusEnabled,
      subtitles: _subtitles,
    );

    try {
      if (!mounted || _cancelRequested) return;
      await VideoPlaybackGate.instance.releaseAll();
      if (!mounted || _cancelRequested) return;
      if (_subtitles){
      final TranscriptResult transcript;
      if(KlippodAi.instance.enabled){
        transcript=(await KlippodAi.instance.analyze(file,_trimStart,_trimEnd-_trimStart,count:0,
          progress:(v,label)=>updateProgress(.25+v*.2,label),
          check:(){if(!mounted||_cancelRequested)throw const FormatException('Dibatalkan.');})).transcript;
      }else{
      final useLocalAsr =
          formState.localWhisperReady &&
          formState.groqApiKey.trim().isEmpty &&
          formState.geminiApiKey.trim().isEmpty;
      await recovery.phase('Mengekstrak audio');
      audioFile = await widget.pipeline.extractAudioSegment(
        file,
        start: _trimStart,
        duration: _trimEnd - _trimStart,
        mono16k: true,
        asWavPcm: useLocalAsr,
        isCancelled: () => _cancelRequested || !mounted,
      );
      if (!mounted || _cancelRequested) return;

      updateProgress(
        0.25,
        useLocalAsr
            ? 'Mentranskrip · Lokal…'
            : formState.groqApiKey.trim().isNotEmpty
            ? 'Mentranskrip · Groq…'
            : formState.geminiApiKey.trim().isNotEmpty
            ? 'Mentranskrip · Gemini…'
            : 'Mentranskrip audio dengan AI…',
      );

      await recovery.phase('Mentranskrip audio untuk subtitle');
      transcript = await ai.transcribeAudio(
        audioFile: audioFile,
        groqApiKey: formState.groqApiKey,
        geminiApiKey: formState.geminiApiKey,
        groqModel: model,
        onProgress: (p, label, provider) {
          updateProgress(
            0.25 + p * 0.2,
            provider.trim().isEmpty ? label : '$label · $provider',
          );
        },
      );
      if (!mounted || _cancelRequested) return;

      }
      if (!mounted || _cancelRequested) return;
      final offset = Duration(milliseconds: subtitleStyle.subtitleOffsetMs);
      subtitleCues = transcript.cues.map((c) {
        final shifted = c.withOffset(offset);
        final end = shifted.end <= shifted.start
            ? shifted.start + const Duration(milliseconds: 50)
            : shifted.end;
        return SubtitleCue(
          start: shifted.start,
          end: end,
          text: shifted.text,
          wordTimings: SubtitleCue.wordTimingsInWindow(
            shifted.wordTimings,
            shifted.start,
            end,
          ),
        );
      }).toList();
      if (subtitleCues.isEmpty) {
        throw Exception('Transkripsi kosong — tidak ada teks subtitle.');
      }
      }
      phase = 'render';
      updateProgress(0.48, 'Merender video…');
      final addWatermark = await ref
          .read(purchaseNotifierProvider.notifier)
          .shouldAddBrandingWatermark();
      if (!mounted || _cancelRequested) return;
      final segment = ClipSegment(index: 0, start: _trimStart, end: _trimEnd);
      await recovery.phase(_subtitles?'Merender video dengan subtitle':'Merender video tanpa subtitle');
      final (outputFile, _) = await widget.pipeline.renderClip(
        depthAsset: ClipLayoutTemplate.values.byName(preset.id).depthAsset,
        source: file,
        sourceInfo: _sourceInfo,
        segment: segment,
        ratio: preset.ratio,
        subtitles: _subtitles,
        subtitleStyle: subtitleStyle,
        subtitleCues: subtitleCues,
        gamerLayout: _layoutConfig,
        addWatermark: addWatermark,
        onProgress: (p, phase) {
          updateProgress(0.48 + p * 0.5, phase);
        },
      );
      // Keep a completed output even if cancellation arrives during preview.
      if (mounted) setState(() => _lastRenderedPath = outputFile.path);
      updateProgress(0.98, 'Menyiapkan preview ringan...');
      await recovery.phase('Menyiapkan preview hasil');
      try {
        await const PreviewProxyService().prepare(outputFile);
      } catch (_) {}

      closeDialog();
      if (!mounted) return;
      setState(() {
        _rendering = false;
      });
      await recovery.finish();
      await _showResult(outputFile.path);
    } catch (e) {
      if (mounted && !_cancelRequested) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Gagal $phase: $e')));
      }
    } finally {
      try {
        if (audioFile != null && await audioFile.exists()) {
          await audioFile.delete();
        }
      } catch (_) {}
      closeDialog();
      try {
        if (mounted) {
          await recovery.phase('Memulihkan preview video');
          await _restoreSourcePlayer();
          if (mounted) setState(() => _rendering = false);
        }
      } finally {
        await recovery.finish();
      }
    }
  }

  Future<void> _releaseSourcePlayer() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    ctrl.removeListener(_onTick);
    _controller = null;
    if (mounted) {
      setState(() {
        _ready = false;
        _playing = false;
      });
    }
    await ctrl.dispose();
  }

  Future<void> _restoreSourcePlayer() async {
    final file = _videoFile;
    if (!mounted || file == null || _controller != null) return;
    final ctrl = VideoPlayerController.file(file);
    try {
      await ctrl.initialize();
      await ctrl.setLooping(false);
      await ctrl.seekTo(_position);
      await ctrl.pause();
      if (!mounted || _videoFile?.path != file.path) {
        await ctrl.dispose();
        return;
      }
      ctrl.addListener(_onTick);
      setState(() {
        _controller = ctrl;
        _ready = true;
        _playing = false;
      });
    } catch (e) {
      ctrl.removeListener(_onTick);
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

  Future<void> _showResult(String path) async {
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
        builder: (_) => _ResultSheet(
          path: path,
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

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Template'),
        actions: [
          if(_ready&&!_rendering) IconButton(
            tooltip:_subtitles?'Matikan subtitle':'Aktifkan subtitle',
            icon:Icon(_subtitles?Icons.closed_caption:Icons.closed_caption_disabled_outlined),
            onPressed:()=>setState((){_changedCaptions=true;_subtitles=!_subtitles;}),
          ),
          if (_lastRenderedPath != null && !_rendering)
            IconButton(
              tooltip: 'Lihat hasil terakhir',
              onPressed: () async => _showResult(_lastRenderedPath!),
              icon: const Icon(Icons.play_circle_outline),
            ),
          if (_videoFile != null && !_rendering)
            IconButton(
              tooltip: 'Ganti video',
              onPressed: _rendering ? null : _pickVideo,
              icon: const Icon(Icons.video_library_outlined),
            ),
          if (_ready && !_rendering)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton.icon(
                onPressed: _render,
                icon: const Icon(Icons.movie_creation_outlined, size: 18),
                label: const Text('Render'),
              ),
            ),
        ],
      ),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          _ready ? _buildEditor(bottomPad) : _buildEmpty(),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    if (_rendering || _videoFile == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: FilledButton.icon(
        onPressed: _pickVideo,
        icon: const Icon(Icons.video_library_outlined),
        label: const Text('Pilih video lagi'),
      ),
    );
  }

  Widget _buildEditor(double bottomPad) {
    final preset = _kPresets[_selectedPreset];
    final aspectRatio = preset.ratio.previewAspect;

    return Column(
      children: [
        // ── Preview ──────────────────────────────────────────────────────────
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: aspectRatio,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  preset.ratio == RatioOption.rounded ? 28 : 12,
                ),
                child: LayoutBuilder(
                  builder: (_, constraints) {
                    final box = Size(
                      constraints.maxWidth,
                      constraints.maxHeight,
                    );
                    // GestureDetector WRAPS Stack sehingga inner pan/pinch
                    // gesture dari _buildPreview tidak terblokir.
                    return GestureDetector(
                      onTap: _togglePlay,
                      behavior: HitTestBehavior.opaque,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(color: Colors.black),
                          if (_controller != null) _buildPreview(box),
                          if (_layoutConfig.sideShade != null)
                            _buildSideShade(box, _layoutConfig.sideShade!),
                          if (_ready && _subtitles) _buildSubtitleOverlay(box),
                          // Play icon — visual only, IgnorePointer agar
                          // tidak memblokir gesture di bawahnya.
                          IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: _playing ? 0.0 : 1.0,
                              duration: const Duration(milliseconds: 180),
                              child: Container(
                                color: Colors.black26,
                                child: const Center(
                                  child: Icon(
                                    Icons.play_circle_outline,
                                    size: 52,
                                    color: Colors.white70,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),

        const SizedBox(height: 8),

        // ── Trim bar ─────────────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _TrimBar(
            duration: _duration,
            trimStart: _trimStart,
            trimEnd: _trimEnd,
            position: _position,
            onStartChanged: _onTrimStartChanged,
            onEndChanged: _onTrimEndChanged,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _fmt(_trimStart),
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
              Text(
                _fmt(_trimEnd - _trimStart),
                style: const TextStyle(
                  color: AppTheme.accent,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                _fmt(_trimEnd),
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ),
        ),

        const SizedBox(height: 4),

        // ── Preset cards ─────────────────────────────────────────────────────
        SizedBox(
          height: 112,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: _kPresets.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) => _PresetCard(
              preset: _kPresets[i],
              selected: i == _selectedPreset,
              onTap: () => _onPresetSelected(i),
            ),
          ),
        ),

        SizedBox(height: 12 + bottomPad),
      ],
    );
  }

  // ── Preview layers ───────────────────────────────────────────────────────────

  Widget _buildPreview(Size box) {
    final depth=ClipLayoutTemplate.values.byName(_kPresets[_selectedPreset].id).depthAsset;
    if(depth!=null && _videoFile!=null && !_playing){
      return SizedBox.fromSize(size:box,child:DepthPreview(key:ValueKey((_videoFile!.path,depth,_trimStart)),asset:depth,source:_videoFile!,position:_trimStart));
    }
    if (_layoutConfig.mode == LayoutMode.columnSplit) {
      return _buildColumnPreview(box);
    }
    final isGamer = _layoutConfig.mode == LayoutMode.gamerSplit;
    if (isGamer) return _buildGamerPreview(box);
    return _buildStandardPreview(box);
  }

  /// Auto Cut hanya punya satu video — pratinjau bentuk kolom, render dua kolom butuh Video 2.
  Widget _buildColumnPreview(Size box) {
    final col = Size(box.width / 2, box.height);
    return Stack(
      fit: StackFit.expand,
      children: [
        Row(
          children: [
            Expanded(child: ClipRect(child: _videoSurface(col))),
            Expanded(child: ClipRect(child: _videoSurface(col))),
          ],
        ),
        Positioned(
          top: 0,
          bottom: 0,
          left: box.width / 2 - 1,
          width: 2,
          child: const ColoredBox(color: Colors.white),
        ),
        Positioned(
          left: 8,
          right: 8,
          bottom: 8,
          child: Text(
            'Kolom Duet butuh Video 2',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              shadows: const [Shadow(color: Colors.black87, blurRadius: 6)],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStandardPreview(Size box) {
    final isBlur = _layoutConfig.backgroundFill == BackgroundFill.blur;

    if (isBlur) {
      final scale = _layoutConfig.gameScale;
      final dx = _layoutConfig.gameOffsetX * box.width;
      final dy = _layoutConfig.gameOffsetY * box.height;
      return GestureDetector(
        onDoubleTap: _resetGameView,
        onScaleStart: (_) => _pinchBaseGame = scale,
        onScaleUpdate: (d) {
          if (d.scale != 1) _setGameScale(_pinchBaseGame * d.scale, box);
          if (d.focalPointDelta != Offset.zero) {
            _panGame(d.focalPointDelta, box);
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: 18,
                sigmaY: 18,
                tileMode: TileMode.mirror,
              ),
              child: ColorFiltered(
                colorFilter: const ColorFilter.mode(
                  Color(0x66000000),
                  BlendMode.darken,
                ),
                child: _videoSurface(box),
              ),
            ),
            Center(
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..translateByDouble(dx, dy, 0.0, 1.0)
                  ..scaleByDouble(scale, scale, scale, 1.0),
                child: _videoSurface(box, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              bottom: 4,
              right: 6,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'geser / pinch · double tap reset',
                    style: TextStyle(color: Colors.white60, fontSize: 9),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final scale = _layoutConfig.gameScale;
    final dx = _layoutConfig.gameOffsetX * box.width;
    final dy = _layoutConfig.gameOffsetY * box.height;

    return GestureDetector(
      onDoubleTap: _resetGameView,
      onScaleStart: (_) => _pinchBaseGame = scale,
      onScaleUpdate: (d) {
        if (d.scale != 1) _setGameScale(_pinchBaseGame * d.scale, box);
        if (d.focalPointDelta != Offset.zero) _panGame(d.focalPointDelta, box);
      },
      child: ClipRect(
        child: SizedBox(
          width: box.width,
          height: box.height,
          child: Stack(
            children: [
              Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..translateByDouble(dx, dy, 0.0, 1.0)
                  ..scaleByDouble(scale, scale, scale, 1.0),
                child: _videoSurface(box),
              ),
              Positioned(
                bottom: 4,
                right: 6,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'geser / pinch · double tap reset',
                      style: TextStyle(color: Colors.white60, fontSize: 9),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGamerPreview(Size box) {
    final split = _layoutConfig.splitFraction.clamp(0.2, 0.8);
    final faceH = box.height * split;
    final gameH = box.height - faceH;
    final faceSize = Size(box.width, faceH);
    final gameSize = Size(box.width, gameH);

    final faceDx = _layoutConfig.faceX * faceSize.width;
    final faceDy = _layoutConfig.faceY * faceSize.height;
    final gameDx = _layoutConfig.gameOffsetX * gameSize.width;
    final gameDy = _layoutConfig.gameOffsetY * gameSize.height;
    final topFlex = (split * 1000).round().clamp(1, 999);
    final botFlex = (1000 - topFlex).clamp(1, 999);
    final isBlur = _layoutConfig.backgroundFill == BackgroundFill.blur;

    return Column(
      children: [
        // Face section (top)
        Expanded(
          flex: topFlex,
          child: GestureDetector(
            onDoubleTap: _resetFaceView,
            onScaleStart: (_) => _pinchBaseFace = _layoutConfig.faceScale,
            onScaleUpdate: (d) {
              if (d.scale != 1) {
                _setFaceScale(_pinchBaseFace * d.scale, faceSize);
              }
              if (d.focalPointDelta != Offset.zero) {
                _panFace(d.focalPointDelta, faceSize);
              }
            },
            child: ClipRect(
              child: RepaintBoundary(
                child: SizedBox(
                  width: faceSize.width,
                  height: faceSize.height,
                  child: Stack(
                    children: [
                      if (isBlur) Positioned.fill(child: _blurBg()),
                      Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..translateByDouble(faceDx, faceDy, 0.0, 1.0)
                          ..scaleByDouble(
                            _layoutConfig.faceScale,
                            _layoutConfig.faceScale,
                            _layoutConfig.faceScale,
                            1.0,
                          ),
                        child: _videoSurface(faceSize),
                      ),
                      Positioned(
                        top: 4,
                        left: 6,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'Facecam · geser/pinch · double tap reset',
                              style: TextStyle(
                                color: Colors.white60,
                                fontSize: 9,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        // Divider
        Container(height: 1, color: Colors.white12),
        // Game section (bottom)
        Expanded(
          flex: botFlex,
          child: GestureDetector(
            onDoubleTap: _resetGameView,
            onScaleStart: (_) => _pinchBaseGame = _layoutConfig.gameScale,
            onScaleUpdate: (d) {
              if (d.scale != 1) {
                _setGameScale(_pinchBaseGame * d.scale, gameSize);
              }
              if (d.focalPointDelta != Offset.zero) {
                _panGame(d.focalPointDelta, gameSize);
              }
            },
            child: ClipRect(
              child: RepaintBoundary(
                child: SizedBox(
                  width: gameSize.width,
                  height: gameSize.height,
                  child: Stack(
                    children: [
                      if (isBlur) Positioned.fill(child: _blurBg()),
                      Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..translateByDouble(gameDx, gameDy, 0.0, 1.0)
                          ..scaleByDouble(
                            _layoutConfig.gameScale,
                            _layoutConfig.gameScale,
                            _layoutConfig.gameScale,
                            1.0,
                          ),
                        child: _videoSurface(gameSize),
                      ),
                      Positioned(
                        top: 4,
                        left: 6,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'Gameplay · geser/pinch · double tap reset',
                              style: TextStyle(
                                color: Colors.white60,
                                fontSize: 9,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // Subtitle position indicator overlay — posisi ikut normalizeSubtitleOffset
  // agar sesuai dengan hasil render sesungguhnya.
  Widget _buildSubtitleOverlay(Size box) {
    final style = _kPresets[_selectedPreset].subtitleStyle;
    final offset = normalizeSubtitleOffset(_effectiveSubtitleOffset());
    final y = (offset * box.height).clamp(12.0, box.height - 24.0);
    return Positioned(
      left: 8,
      right: 8,
      top: y - 14,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (d) {
          setState(() {
            final next = (offset * box.height + d.delta.dy).clamp(
              12.0,
              box.height - 24.0,
            );
            _subtitleVerticalOffset = (next / box.height).clamp(0.05, 0.95);
          });
        },
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: style.backgroundColor.a > 0
                  ? style.backgroundColor
                  : Colors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: AppTheme.accent.withValues(alpha: 0.6),
                width: 1,
              ),
            ),
            child: Text(
              'Geser ↑↓ posisi subtitle',
              style: TextStyle(
                color: style.textColor,
                fontSize: math.max(9.0, box.width * 0.034),
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }

  Widget _blurBg() => Container(color: const Color(0xFF080E18));

  Widget _buildSideShade(Size box, SideShadeConfig shade) {
    final w = (box.width * shade.widthFrac.clamp(0.05, 0.8)).clamp(
      8.0,
      box.width,
    );
    final align = shade.side == SideShadeSide.left
        ? Alignment.centerLeft
        : Alignment.centerRight;
    final colors = shade.side == SideShadeSide.left
        ? [
            Colors.black.withValues(alpha: shade.opacity.clamp(0.0, 1.0)),
            Colors.transparent,
          ]
        : [
            Colors.transparent,
            Colors.black.withValues(alpha: shade.opacity.clamp(0.0, 1.0)),
          ];
    return IgnorePointer(
      child: Align(
        alignment: align,
        child: Container(
          width: w,
          height: box.height,
          decoration: BoxDecoration(gradient: LinearGradient(colors: colors)),
        ),
      ),
    );
  }

  Widget _videoSurface(Size size, {BoxFit fit = BoxFit.cover}) {
    final ctrl = _controller;
    if (ctrl == null) return const SizedBox.shrink();
    final videoSize = ctrl.value.size;
    return SizedBox(
      width: size.width,
      height: size.height,
      child: FittedBox(
        fit: fit,
        child: SizedBox(
          width: videoSize.width,
          height: videoSize.height,
          child: VideoPlayer(ctrl),
        ),
      ),
    );
  }
}

// ── Trim bar ──────────────────────────────────────────────────────────────────

class _TrimBar extends StatelessWidget {
  final Duration duration;
  final Duration trimStart;
  final Duration trimEnd;
  final Duration position;
  final ValueChanged<Duration> onStartChanged;
  final ValueChanged<Duration> onEndChanged;

  const _TrimBar({
    required this.duration,
    required this.trimStart,
    required this.trimEnd,
    required this.position,
    required this.onStartChanged,
    required this.onEndChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (duration.inMilliseconds == 0) return const SizedBox(height: 48);

    final startFrac = (trimStart.inMilliseconds / duration.inMilliseconds)
        .clamp(0.0, 1.0);
    final endFrac = (trimEnd.inMilliseconds / duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );
    final posFrac = (position.inMilliseconds / duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );

    return LayoutBuilder(
      builder: (_, c) {
        final w = c.maxWidth;
        const handleW = 18.0;
        const barH = 48.0;
        const trackH = 5.0;

        return SizedBox(
          height: barH,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: Center(
                  child: Container(
                    height: trackH,
                    decoration: BoxDecoration(
                      color: Colors.white12,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: startFrac * w,
                width: ((endFrac - startFrac) * w).clamp(0.0, w),
                child: Center(
                  child: Container(
                    height: trackH,
                    color: AppTheme.accent.withValues(alpha: 0.55),
                  ),
                ),
              ),
              Positioned(
                left: (posFrac * w - 1).clamp(0.0, w - 2),
                child: Container(width: 2, height: barH, color: Colors.white70),
              ),
              Positioned(
                left: (startFrac * w - handleW / 2).clamp(0.0, w - handleW),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (d) {
                    final nf = (startFrac + d.delta.dx / w).clamp(
                      0.0,
                      endFrac - 0.01,
                    );
                    onStartChanged(
                      Duration(
                        milliseconds: (nf * duration.inMilliseconds).round(),
                      ),
                    );
                  },
                  child: const _Handle(left: true),
                ),
              ),
              Positioned(
                left: (endFrac * w - handleW / 2).clamp(0.0, w - handleW),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (d) {
                    final nf = (endFrac + d.delta.dx / w).clamp(
                      startFrac + 0.01,
                      1.0,
                    );
                    onEndChanged(
                      Duration(
                        milliseconds: (nf * duration.inMilliseconds).round(),
                      ),
                    );
                  },
                  child: const _Handle(left: false),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Handle extends StatelessWidget {
  final bool left;
  const _Handle({required this.left});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 48,
      decoration: BoxDecoration(
        color: AppTheme.accentStrong,
        borderRadius: BorderRadius.horizontal(
          left: left ? const Radius.circular(4) : Radius.zero,
          right: left ? Radius.zero : const Radius.circular(4),
        ),
      ),
      child: Center(
        child: Icon(
          left ? Icons.chevron_left : Icons.chevron_right,
          size: 16,
          color: const Color(0xFF1E1304),
        ),
      ),
    );
  }
}

// ── Preset card ───────────────────────────────────────────────────────────────

class _PresetCard extends StatelessWidget {
  final _AutocutPreset preset;
  final bool selected;
  final VoidCallback onTap;

  const _PresetCard({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 110,
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.accent.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppTheme.accent : AppTheme.stroke,
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _PresetThumbnail(preset: preset, selected: selected),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                preset.label,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: selected ? AppTheme.accent : Colors.white60,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PresetThumbnail extends StatelessWidget {
  final _AutocutPreset preset;
  final bool selected;

  const _PresetThumbnail({required this.preset, required this.selected});

  @override
  Widget build(BuildContext context) {
    final asset=ClipLayoutTemplate.values.byName(preset.id).depthAsset;
    if(asset!=null)return DepthBadge(asset:asset);
    final landscape = preset.ratio == RatioOption.letterboxLandscape;
    final w = landscape ? 50.0 : 30.0;
    final h = landscape ? 30.0 : 50.0;
    final isGamer = preset.gamerLayout.mode == LayoutMode.gamerSplit;
    final isColumn = preset.gamerLayout.mode == LayoutMode.columnSplit;
    final split = preset.gamerLayout.splitFraction.clamp(0.2, 0.8);
    final isBlur = preset.gamerLayout.backgroundFill == BackgroundFill.blur;
    final isRounded = preset.ratio == RatioOption.rounded;
    final radius = isRounded ? 10.0 : 4.0;

    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Container(
            width: w,
            height: h,
            decoration: BoxDecoration(
              color: Colors.white10,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: selected ? AppTheme.accent : Colors.white24,
              ),
            ),
          ),
          if (isBlur)
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius - 1),
                  gradient: LinearGradient(
                    colors: [
                      AppTheme.info.withValues(alpha: 0.2),
                      Colors.transparent,
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
            ),
          if (isColumn) ...[
            Positioned(
              left: 0,
              top: 0,
              bottom: 8,
              width: w / 2,
              child: ColoredBox(color: AppTheme.accent.withValues(alpha: 0.35)),
            ),
            Positioned(
              left: w / 2 - 0.5,
              top: 0,
              bottom: 8,
              width: 1,
              child: const ColoredBox(color: Colors.white),
            ),
          ],
          if (isGamer)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: h * split,
              child: Container(
                decoration: BoxDecoration(
                  color: AppTheme.accent.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(radius - 1),
                  ),
                ),
              ),
            ),
          if (isRounded)
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.35),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Render progress dialog ────────────────────────────────────────────────────

class _RenderProgressDialog extends StatelessWidget {
  final ValueNotifier<(double, String)> notifier;
  final VoidCallback onCancel;
  const _RenderProgressDialog({required this.notifier, required this.onCancel});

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
              padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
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
                        const Icon(
                          Icons.movie_creation_outlined,
                          color: AppTheme.accentStrong,
                          size: 28,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Memproses video',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    status,
                    style: const TextStyle(color: Colors.white54, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                  if (progress > 0) ...[
                    const SizedBox(height: 12),
                    Text(
                      '${(progress * 100).round()}%',
                      style: TextStyle(
                        color: AppTheme.accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppTheme.accent.withValues(alpha: 0.2),
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 14,
                          color: AppTheme.accent,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Jangan tutup atau minimize aplikasi',
                          style: TextStyle(
                            color: AppTheme.accent,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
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

class _ResultSheet extends ConsumerWidget {
  final String path;
  final VideoPipeline pipeline;
  final ScaffoldMessengerState messenger;
  final Future<bool> Function() onPaywall;

  const _ResultSheet({
    required this.path,
    required this.pipeline,
    required this.messenger,
    required this.onPaywall,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final purchase = ref.watch(purchaseNotifierProvider);
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, math.max(20, bottomPad)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 20),
            const Icon(
              Icons.check_circle_outline,
              color: AppTheme.accent,
              size: 44,
            ),
            const SizedBox(height: 8),
            const Text(
              'Render selesai!',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'Video siap di-preview atau disimpan ke galeri.',
              style: TextStyle(color: Colors.white54, fontSize: 13),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  await Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          PlayerPage(path: path, title: 'Hasil Template'),
                    ),
                  );
                },
                icon: const Icon(Icons.play_circle_outline),
                label: const Text('Preview hasil'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () async {
                  var entitled = purchase.hasEntitlement;
                  if (!entitled) {
                    entitled = await onPaywall();
                    if (!entitled) return;
                  }
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Menyimpan ke galeri...')),
                  );
                  try {
                    await pipeline.exportToDownloads(path);
                    messenger.clearSnackBars();
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text('Tersimpan di Album Klippod!'),
                      ),
                    );
                  } catch (e) {
                    messenger.clearSnackBars();
                    messenger.showSnackBar(
                      SnackBar(content: Text('Gagal: $e')),
                    );
                  }
                },
                icon: const Icon(Icons.download_rounded),
                label: Text(
                  purchase.hasEntitlement
                      ? 'Simpan ke Galeri'
                      : 'Simpan (Perlu Langganan)',
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  var entitled = purchase.hasEntitlement;
                  if (!entitled) {
                    entitled = await onPaywall();
                    if (!entitled) return;
                  }
                  await ShareService.shareGeneral(path);
                },
                icon: const Icon(Icons.share_rounded),
                label: const Text('Bagikan'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
