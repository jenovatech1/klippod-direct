import '../subtitle/subtitle_cue_editor_page.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
// dart:ui ImageFilter removed – blur replaced with Opacity for performance

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import 'package:klippod/models/broll_models.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/bgm_library.dart';
import 'package:klippod/services/bgm_segments.dart';
import 'package:klippod/services/broll_asset_store.dart';
import 'package:klippod/services/broll_service.dart';
import 'package:klippod/services/pexels_service.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/services/video_playback_gate.dart';
import 'package:klippod/services/stamp_slam.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/ui/paywall/paywall_page.dart';
import 'package:klippod/ui/motion/html_motion_broll.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/services/share_service.dart';
import 'package:klippod/ui/home/clip_mode_section.dart';
import 'package:klippod/ui/home/render_queue_section.dart';
import 'package:klippod/ui/preview/broll_editor_panel.dart';
import 'package:klippod/ui/preview/broll_timeline_toolbar.dart';
import 'package:klippod/ui/preview/editor_subtitle_panel.dart';
import 'package:klippod/ui/preview/editor_tool_dock.dart';
import 'package:klippod/ui/preview/editor_timeline.dart';
import 'package:klippod/ui/preview/pexels_broll_sheet.dart';
import 'package:klippod/ui/preview/preview_editor_overlay.dart';
import 'package:klippod/ui/preview/preview_safe_guides.dart';
import 'package:klippod/ui/queue/queue_tile.dart';
import 'package:klippod/ui/queue/tiktok_caption_dialog.dart';
import 'package:klippod/ui/preview/clip_draft_edit.dart';
import 'package:klippod/utils/tiktok_caption.dart';
import 'package:klippod/widgets/player_page.dart';
import 'package:klippod/utils/device_memory.dart';
import 'package:klippod/utils/file_picker_guard.dart';
import 'package:klippod/utils/clip_timeline_map.dart';

enum _Tab { frame, caption, title, music, focus, clips, export }

enum _EditorSelection { none, logo, text, titleCard }

enum _PreviewTarget { primary, secondary }

class PositionPreviewPage extends ConsumerStatefulWidget {
  final VideoPipeline pipeline;
  final VoidCallback onPickOverlayImage;
  final VoidCallback onOpenSettings;
  final Future<void> Function() onPickVideo;
  final Future<void> Function() onPickSecondaryVideo;
  final Future<void> Function() onGenerateQueue;
  final ValueChanged<RenderJob> onPlayJob;
  final VoidCallback? onOpenAdvanced;

  /// Editor fokus 1 short (play hanya rentang klip).
  final bool clipScoped;

  const PositionPreviewPage({
    super.key,
    required this.pipeline,
    required this.onPickOverlayImage,
    required this.onOpenSettings,
    required this.onPickVideo,
    required this.onPickSecondaryVideo,
    required this.onGenerateQueue,
    required this.onPlayJob,
    this.onOpenAdvanced,
    this.clipScoped = false,
  });

  @override
  ConsumerState<PositionPreviewPage> createState() =>
      _PositionPreviewPageState();
}

class _PositionPreviewPageState extends ConsumerState<PositionPreviewPage> {
  VideoPlayerController? _controller;
  VideoPlayerController? _secondaryController;
  VideoPlayerController? _brollController;
  String? _loadedPrimaryPath;
  String? _loadedSecondaryPath;
  String? _loadedBrollPath;
  String? _selectedBrollId;
  String? _armedBrollId;
  int? _armedSubtitleIndex;
  String? _selectedSceneId;
  int? _selectedSubtitleIndex;
  String? _activeSceneId;
  bool _addingBroll = false;
  String? _htmlMotionStatus;
  bool _syncingBroll = false;
  final ScrollController _timelineScrollController = ScrollController();
  double _timelineZoom = 1.0;
  double _pinchBaseTimelineZoom = 1.0;
  double _pinchBaseBrollZoom = 1.0;
  Offset _pinchBaseBrollPan = Offset.zero;
  bool _ready = false;
  bool _playing = false;
  double _playMs = 0;
  Offset _stampPreviewShake = Offset.zero;
  double _durMs = 1;
  late TextEditingController _watermarkController;
  TextEditingController? _titleCardController;
  double _pinchBaseScene = 1;
  double _pinchBaseFace = 1;
  _EditorSelection _selection = _EditorSelection.none;
  _PreviewTarget _previewTarget = _PreviewTarget.primary;
  bool _textMode = false;
  final _tickThrottle = Stopwatch()..start();
  bool _autoFocusRamBlocked = false;
  bool _clipWindowSeeking = false;

  /// Batas crop = window short saat masuk edit (bukan full sumber).
  Duration? _cropBaseStart;
  Duration? _cropBaseEnd;

  void _ensureCropBase(ClipFormState state) {
    if (!widget.clipScoped || state.segments.isEmpty) return;
    if (_cropBaseStart != null && _cropBaseEnd != null) return;
    final seg = state.segments.first;
    _cropBaseStart = seg.start ?? Duration.zero;
    _cropBaseEnd = seg.end ?? ((_cropBaseStart!) + const Duration(seconds: 60));
    if (_cropBaseEnd! <= _cropBaseStart!) {
      _cropBaseEnd = _cropBaseStart! + const Duration(seconds: 1);
    }
  }

  Duration get _clipWindowStart {
    if (!widget.clipScoped) return Duration.zero;
    final segs = ref.read(clipFormProvider).segments;
    if (segs.isEmpty) return Duration.zero;
    return segs.first.start ?? Duration.zero;
  }

  Duration get _clipWindowEnd {
    if (!widget.clipScoped) {
      return Duration(milliseconds: _durMs.round());
    }
    final segs = ref.read(clipFormProvider).segments;
    if (segs.isEmpty) return Duration(milliseconds: _durMs.round());
    final end = segs.first.end;
    if (end == null) return Duration(milliseconds: _durMs.round());
    return end;
  }

  double get _clipWindowStartMs => _clipWindowStart.inMilliseconds.toDouble();

  double get _clipWindowEndMs {
    final end = _clipWindowEnd.inMilliseconds.toDouble();
    final start = _clipWindowStartMs;
    return end > start ? end : start + 1000;
  }

  double get _clipSpanMs =>
      (_clipWindowEndMs - _clipWindowStartMs).clamp(1, double.infinity);

  @override
  void initState() {
    super.initState();
    VideoPlaybackGate.instance.register(this, _releasePlayersForRender);
    final form = ref.read(clipFormProvider);
    _watermarkController = TextEditingController(text: form.overlay.text ?? '');
    _titleCardController = TextEditingController(
      text: form.segments.isNotEmpty ? (form.segments.first.caption ?? '') : '',
    );
    if (!widget.clipScoped || !form.layoutTemplate.isVideoPreset) _initVideo();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _refreshAutoFocusRamHint(),
    );
  }

  Future<void> _refreshAutoFocusRamHint() async {
    final info = await DeviceMemory.query();
    if (!mounted) return;
    final blocked = info?.autoFocusNotRecommended == true;
    if (blocked != _autoFocusRamBlocked) {
      setState(() => _autoFocusRamBlocked = blocked);
    }
    if (blocked && ref.read(clipFormProvider).gamerLayout.autoFocusEnabled) {
      ref.read(clipFormProvider.notifier).setAutoFocusEnabled(false);
    }
  }

  Future<void> _onAutoFocusChanged(bool enabled) async {
    if (enabled) {
      final ok = await confirmAutoFocusIfMemoryLow(context);
      if (!ok || !mounted) return;
    }
    ref.read(clipFormProvider.notifier).setAutoFocusEnabled(enabled);
  }

  Future<void> _pickBgm() async {
    final result = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowCompression: false,
        withReadStream: true,
        withData: false,
      ),
    );
    if (result == null || result.files.isEmpty) return;
    try {
      final cached = await widget.pipeline.cachePickedFile(result.files.single);
      final info = await widget.pipeline.probeLocalFile(cached);
      if (info.duration.inMilliseconds < 400) {
        throw Exception('File musik terlalu pendek atau tidak bisa dibaca.');
      }
      ref
          .read(clipFormProvider.notifier)
          .setBgmTrack(
            BgmTrackSettings(
              path: cached.path,
              name: result.files.single.name,
              durationSec: info.duration.inMilliseconds / 1000.0,
            ),
          );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal memuat backsound: $e')));
    }
  }

  Future<void> _releasePlayersForRender() async {
    final primary = _controller;
    final secondary = _secondaryController;
    final broll = _brollController;
    _controller = null;
    _secondaryController = null;
    _brollController = null;
    _loadedBrollPath = null;
    _ready = false;
    primary?.removeListener(_onTick);
    secondary?.removeListener(_onTick);
    if (mounted) setState(() {});
    try {
      await primary?.pause();
    } catch (_) {}
    try {
      await secondary?.pause();
    } catch (_) {}
    try {
      await broll?.pause();
    } catch (_) {}
    try {
      await primary?.dispose();
    } catch (_) {}
    try {
      await secondary?.dispose();
    } catch (_) {}
    try {
      await broll?.dispose();
    } catch (_) {}
  }

  Future<void> _initVideo() async {
    final path = ref.read(clipFormProvider).localPath;
    final secondaryPath = ref.read(clipFormProvider).secondaryLocalPath;
    _loadedPrimaryPath = path;
    _loadedSecondaryPath = secondaryPath;
    if (path == null) return;
    final old = _controller;
    final oldSecondary = _secondaryController;
    _controller = null;
    _secondaryController = null;
    _ready = false;
    old?.removeListener(_onTick);
    oldSecondary?.removeListener(_onTick);
    await old?.dispose();
    await oldSecondary?.dispose();

    try {
      final controller = VideoPlayerController.file(File(path));
      controller.addListener(_onTick);
      await controller.initialize();
      if (!mounted) {
        controller.removeListener(_onTick);
        await controller.dispose();
        return;
      }
      _controller = controller;
      if (secondaryPath != null && secondaryPath.isNotEmpty) {
        try {
          final secondary = VideoPlayerController.file(File(secondaryPath));
          secondary.addListener(_onTick);
          await secondary.initialize();
          await secondary.seekTo(Duration.zero);
          await secondary.pause();
          if (mounted) {
            _secondaryController = secondary;
          } else {
            secondary.removeListener(_onTick);
            await secondary.dispose();
          }
        } catch (e) {
          debugPrint('Secondary preview init failed: $e');
        }
      }
      if (!mounted) return;
      setState(() {
        _ready = true;
        _durMs = controller.value.duration.inMilliseconds.toDouble().clamp(
          1,
          double.infinity,
        );
      });
      if (widget.clipScoped) {
        await _seekToClipStart();
      }
    } catch (e) {
      debugPrint('Preview init failed: $e');
      if (!mounted) return;
      setState(() => _ready = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Gagal memutar preview video. Coba format lain atau re-encode. ($e)',
          ),
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  void _onTick() {
    final controller = _activeControllerOrNull;
    if (controller == null || !mounted) return;
    final nextPlaying = controller.value.isPlaying;
    // Throttle posisi ke ~20fps — dual split & blur punya 2+ listener aktif,
    // tanpa throttle bisa 60+ setState/detik yang membanjiri render thread
    if (_tickThrottle.elapsedMilliseconds < 50 && nextPlaying == _playing) {
      return;
    }
    _tickThrottle.reset();
    var posMs = controller.value.position.inMilliseconds.toDouble();
    final liveState = ref.read(clipFormProvider);
    final hasMultiScene = widget.clipScoped && liveState.scenes.length > 1;
    if (hasMultiScene && !_clipWindowSeeking) {
      final scenes = liveState.scenes;
      var sceneIndex = scenes.indexWhere((scene) => scene.id == _activeSceneId);
      if (sceneIndex < 0) sceneIndex = 0;
      final scene = scenes[sceneIndex];
      final startMs = scene.sourceStart.inMilliseconds.toDouble();
      final endMs = scene.sourceEnd.inMilliseconds.toDouble();
      if (posMs < startMs - 40 || posMs >= endMs - 40) {
        final nextIndex = nextPlaying
            ? (sceneIndex + 1) % scenes.length
            : sceneIndex;
        final target = scenes[nextIndex].sourceStart;
        if (nextPlaying) {
          _clipWindowSeeking = true;
          _activeSceneId = scenes[nextIndex].id;
          controller.seekTo(target).then((_) {
            _clipWindowSeeking = false;
          });
          posMs = target.inMilliseconds.toDouble();
        } else {
          posMs = posMs.clamp(startMs, endMs);
        }
      }
    } else if (widget.clipScoped && !_clipWindowSeeking) {
      final startMs = _clipWindowStartMs;
      final endMs = _clipWindowEndMs;
      if (posMs < startMs - 40 || posMs >= endMs - 40) {
        if (nextPlaying) {
          _clipWindowSeeking = true;
          controller.seekTo(Duration(milliseconds: startMs.round())).then((_) {
            _clipWindowSeeking = false;
          });
          posMs = startMs;
        } else {
          posMs = posMs.clamp(startMs, endMs);
        }
      }
    }
    final nextPlayMs = posMs.clamp(0, _durMs).toDouble();
    final nextDurMs = controller.value.duration.inMilliseconds
        .toDouble()
        .clamp(1, double.infinity)
        .toDouble();
    if ((nextPlayMs - _playMs).abs() < 1 &&
        (nextDurMs - _durMs).abs() < 1 &&
        nextPlaying == _playing) {
      return;
    }
    setState(() {
      _playMs = nextPlayMs;
      _durMs = nextDurMs;
      _playing = nextPlaying;
    });
  }

  Future<void> _seekToClipStart() async {
    if (!widget.clipScoped) return;
    final scenes = ref.read(clipFormProvider).scenes;
    final start = scenes.isNotEmpty
        ? scenes.first.sourceStart
        : _clipWindowStart;
    _activeSceneId = scenes.isEmpty ? null : scenes.first.id;
    await _controller?.seekTo(start);
    await _secondaryController?.seekTo(Duration.zero);
    if (mounted) {
      setState(() => _playMs = start.inMilliseconds.toDouble());
    }
  }

  @override
  void dispose() {
    VideoPlaybackGate.instance.unregister(this);
    _controller?.removeListener(_onTick);
    _secondaryController?.removeListener(_onTick);
    _controller?.dispose();
    _secondaryController?.dispose();
    _brollController?.dispose();
    _watermarkController.dispose();
    _titleCardController?.dispose();
    _timelineScrollController.dispose();
    super.dispose();
  }

  double get _relativePlaySeconds {
    final state = ref.read(clipFormProvider);
    if (widget.clipScoped && state.scenes.length > 1) {
      final map = ClipTimelineMap(state.scenes);
      final sceneId = _activeSceneId ?? state.scenes.first.id;
      final output = map.outputTimeForSource(
        sceneId,
        Duration(milliseconds: _playMs.round()),
      );
      if (output != null) return output.inMilliseconds / 1000;
    }
    final absoluteMs = widget.clipScoped
        ? (_playMs - _clipWindowStartMs).clamp(0.0, _clipSpanMs)
        : _playMs.clamp(0.0, _durMs);
    return absoluteMs / 1000;
  }

  double get _timelinePixelsPerSecond =>
      EditorTimelineStrip.basePixelsPerSecond * _timelineZoom;

  String _keywordFromSubtitleText(String text) {
    final words = text
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((word) => word.trim().length > 2)
        .take(4)
        .toList();
    return words.join(' ');
  }

  String _brollKeywordHint(List<SubtitleCue> cues) {
    final selectedBroll = _selectedBrollItem(ref.read(clipFormProvider));
    if (selectedBroll?.query?.trim().isNotEmpty == true) {
      return selectedBroll!.query!.trim();
    }
    SubtitleCue? cue;
    if (_selectedSubtitleIndex != null &&
        _selectedSubtitleIndex! >= 0 &&
        _selectedSubtitleIndex! < cues.length) {
      cue = cues[_selectedSubtitleIndex!];
    } else {
      final t = Duration(milliseconds: (_relativePlaySeconds * 1000).round());
      for (final item in cues) {
        if (t >= item.start && t < item.end) {
          cue = item;
          break;
        }
      }
    }
    if (cue == null) return '';
    return _keywordFromSubtitleText(cue.text);
  }

  void _zoomTimeline(double delta) {
    setState(() {
      _timelineZoom = (_timelineZoom + delta).clamp(0.35, 4.0);
    });
  }

  void _scrollTimelineToPlayhead(double playMs, double durationMs) {
    if (!_timelineScrollController.hasClients) return;
    final px = (playMs / 1000) * _timelinePixelsPerSecond;
    final viewport = _timelineScrollController.position.viewportDimension;
    final content =
        _timelineScrollController.position.maxScrollExtent + viewport;
    final target = (px - viewport * 0.35).clamp(
      0.0,
      math.max(0.0, content - viewport),
    );
    _timelineScrollController.jumpTo(target.toDouble());
  }

  Widget _buildBrollPreviewLayer(
    BrollItem item,
    Size box, {
    required bool editable,
  }) {
    final zoom = item.zoom.clamp(0.5, 3.0);
    final panX = item.panX.clamp(-1.0, 1.0);
    final panY = item.panY.clamp(-1.0, 1.0);
    Widget media;
    if (item.mediaType == BrollMediaType.photo) {
      media = Image.file(
        File(item.localPath),
        fit: BoxFit.cover,
        width: box.width,
        height: box.height,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      );
    } else if (_brollController?.value.isInitialized == true) {
      media = FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: _brollController!.value.size.width,
          height: _brollController!.value.size.height,
          child: VideoPlayer(_brollController!),
        ),
      );
    } else {
      media = const ColoredBox(
        color: Color(0xFF050B15),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    return Positioned.fill(
      child: ClipRect(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _selectedBrollId = item.id),
          onScaleStart: editable
              ? (_) {
                  _pinchBaseBrollZoom = item.zoom;
                  _pinchBaseBrollPan = Offset(item.panX, item.panY);
                }
              : null,
          onScaleUpdate: editable
              ? (details) {
                  final nextZoom = (_pinchBaseBrollZoom * details.scale).clamp(
                    0.5,
                    3.0,
                  );
                  final nextPanX =
                      (_pinchBaseBrollPan.dx +
                              details.focalPointDelta.dx / box.width * 2)
                          .clamp(-1.0, 1.0);
                  final nextPanY =
                      (_pinchBaseBrollPan.dy +
                              details.focalPointDelta.dy / box.height * 2)
                          .clamp(-1.0, 1.0);
                  _pinchBaseBrollPan = Offset(nextPanX, nextPanY);
                  _updateBroll(
                    item.copyWith(
                      zoom: nextZoom,
                      panX: nextPanX,
                      panY: nextPanY,
                    ),
                  );
                }
              : null,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..translateByDouble(
                panX * box.width * 0.25,
                panY * box.height * 0.25,
                0,
                1.0,
              )
              ..scaleByDouble(zoom, zoom, zoom, 1.0),
            child: SizedBox(width: box.width, height: box.height, child: media),
          ),
        ),
      ),
    );
  }

  BrollItem? _activeBroll(ClipFormState state) {
    final seconds = _relativePlaySeconds;
    for (final item in state.brollItems.reversed) {
      if (seconds >= item.startSeconds && seconds < item.endSeconds) {
        return item;
      }
    }
    return null;
  }

  Future<void> _syncBrollPreview(BrollItem? item) async {
    if (_syncingBroll) return;
    _syncingBroll = true;
    try {
      if (item == null || item.mediaType != BrollMediaType.video) {
        await _brollController?.pause();
        if (item == null && mounted && _loadedBrollPath != null) {
          final old = _brollController;
          _brollController = null;
          _loadedBrollPath = null;
          await old?.dispose();
          if (mounted) setState(() {});
        }
        return;
      }
      if (_loadedBrollPath != item.localPath) {
        final old = _brollController;
        _brollController = null;
        _loadedBrollPath = item.localPath;
        await old?.dispose();
        final file = File(item.localPath);
        if (!await file.exists()) return;
        final controller = VideoPlayerController.file(file);
        await controller.initialize();
        await controller.setVolume(0);
        _brollController = controller;
        if (mounted) setState(() {});
      }
      final controller = _brollController;
      if (controller == null || !controller.value.isInitialized) return;
      final elapsed = (_relativePlaySeconds - item.startSeconds).clamp(
        0.0,
        item.durationSeconds,
      );
      final target = Duration(
        milliseconds: ((item.sourceOffsetSeconds + elapsed) * 1000).round(),
      );
      if ((controller.value.position - target).inMilliseconds.abs() > 650) {
        await controller.seekTo(target);
      }
      if (_playing && !controller.value.isPlaying) {
        await controller.play();
      } else if (!_playing && controller.value.isPlaying) {
        await controller.pause();
      }
    } finally {
      _syncingBroll = false;
    }
  }

  bool _overlapsOther(BrollItem candidate) {
    return ref
        .read(clipFormProvider)
        .brollItems
        .any(
          (item) =>
              item.id != candidate.id &&
              candidate.startSeconds < item.endSeconds - 0.01 &&
              candidate.endSeconds > item.startSeconds + 0.01,
        );
  }

  BrollItem? _placeBrollItem(BrollItem item) {
    final total = (widget.clipScoped ? _clipSpanMs : _durMs) / 1000;
    if (total <= 0.25) return null;
    var candidate = item.clampToDuration(total);
    final sorted = [...ref.read(clipFormProvider).brollItems]
      ..sort((a, b) => a.startSeconds.compareTo(b.startSeconds));
    for (final existing in sorted) {
      if (candidate.endSeconds <= existing.startSeconds ||
          candidate.startSeconds >= existing.endSeconds) {
        continue;
      }
      final span = candidate.durationSeconds;
      candidate = candidate.copyWith(
        startSeconds: existing.endSeconds,
        endSeconds: existing.endSeconds + span,
      );
    }
    candidate = candidate.clampToDuration(total);
    return _overlapsOther(candidate) ? null : candidate;
  }

  Future<void> _addLocalBroll(PlatformFile picked) async {
    final path = picked.path;
    if (path == null || path.isEmpty) {
      _showBrollError('File tidak bisa dibaca.');
      return;
    }
    final id = 'local_${DateTime.now().microsecondsSinceEpoch}';
    final extension = picked.extension?.toLowerCase() ?? '';
    final isVideo = {
      'mp4',
      'mov',
      'mkv',
      'webm',
      'avi',
      'm4v',
    }.contains(extension);
    await _addPreparedBroll(
      id: id,
      source: BrollSource.local,
      mediaType: isVideo ? BrollMediaType.video : BrollMediaType.photo,
      file: File(path),
      label: picked.name,
    );
  }

  Future<void> _addPexelsBroll(PexelsMediaResult media) async {
    if (_addingBroll) return;
    setState(() => _addingBroll = true);
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('Mengunduh B-roll Pexels…')),
    );
    try {
      final prepared = await BrollService(pipeline: widget.pipeline)
          .preparePexelsMedia(
            media: media,
            durationSec: math.min(
              media.durationSec > 0 ? media.durationSec : 3.5,
              5,
            ),
          );
      if (prepared == null) throw Exception('media tidak dapat diproses');
      await _addPreparedBroll(
        id: 'pexels_${media.id}_${DateTime.now().microsecondsSinceEpoch}',
        source: BrollSource.pexels,
        mediaType: media.isVideo ? BrollMediaType.video : BrollMediaType.photo,
        file: prepared,
        label: media.author.isEmpty ? 'Pexels' : media.author,
        query: _brollKeywordHint(
          ref.read(clipFormProvider).transcriptCache[0]?.cues ??
              const <SubtitleCue>[],
        ),
        remoteUrl: media.downloadUrl,
      );
    } catch (e) {
      _showBrollError('Gagal menambah Pexels: $e');
    } finally {
      if (mounted) setState(() => _addingBroll = false);
    }
  }

  Future<void> _addPreparedBroll({
    required String id,
    required BrollSource source,
    required BrollMediaType mediaType,
    required File file,
    required String label,
    String? query,
    String? remoteUrl,
  }) async {
    try {
      final stored = await BrollAssetStore().importFile(file, assetId: id);
      var span = mediaType == BrollMediaType.video ? 5.0 : 3.5;
      if (mediaType == BrollMediaType.video) {
        try {
          final info = await widget.pipeline.probeLocalFile(stored);
          span = math.min(span, info.duration.inMilliseconds / 1000);
        } catch (_) {}
      }
      final start = _relativePlaySeconds;
      final placed = _placeBrollItem(
        BrollItem(
          id: id,
          mediaType: mediaType,
          source: source,
          localPath: stored.path,
          startSeconds: start,
          endSeconds: start + math.max(0.25, span),
          label: label,
          query: query,
          remoteUrl: remoteUrl,
        ),
      );
      if (placed == null) {
        await BrollAssetStore().delete(stored.path);
        _showBrollError('Tidak ada ruang kosong di timeline.');
        return;
      }
      ref.read(clipFormProvider.notifier).addBrollItem(placed);
      if (mounted) setState(() => _selectedBrollId = placed.id);
    } catch (e) {
      _showBrollError('Gagal menambah B-roll: $e');
    }
  }

  void _updateBroll(BrollItem item) {
    final total = (widget.clipScoped ? _clipSpanMs : _durMs) / 1000;
    final clamped = item.clampToDuration(total);
    if (_overlapsOther(clamped)) return;
    ref.read(clipFormProvider.notifier).updateBrollItem(clamped);
  }

  Future<void> _deleteBroll(String id) async {
    final state = ref.read(clipFormProvider);
    final matches = state.brollItems.where((item) => item.id == id);
    if (matches.isEmpty) return;
    final item = matches.first;
    ref.read(clipFormProvider.notifier).removeBrollItem(id);
    await BrollAssetStore().delete(item.localPath);
    if (mounted && _selectedBrollId == id) {
      setState(() => _selectedBrollId = null);
    }
  }

  /// Port `insertHtmlMotionBroll` (desktop ClipEditor): fill empty moments with AI motion hits.
  Future<void> _insertHtmlMotionBroll() async {
    if (_addingBroll) return;
    final state = ref.read(clipFormProvider);
    if (state.gamerLayout.mode != LayoutMode.standard) {
      _showBrollError(
        'HTML Motion B-roll belum tersedia untuk layout split/gameplay.',
      );
      return;
    }
    final key = state.geminiApiKey.trim();
    if (key.isEmpty) {
      _showBrollError('Isi Gemini API key di Pengaturan.');
      return;
    }
    final multiScene = widget.clipScoped && state.scenes.length > 1;
    final totalSec = multiScene
        ? ClipTimelineMap(state.scenes).outputDuration.inMilliseconds / 1000
        : (widget.clipScoped ? _clipSpanMs : _durMs) / 1000;
    final cues = state.segments.isNotEmpty
        ? (state.transcriptCache[state.segments.first.index]?.cues ??
              state.transcriptCache[0]?.cues ??
              const <SubtitleCue>[])
        : (state.transcriptCache[0]?.cues ?? const <SubtitleCue>[]);
    setState(() {
      _addingBroll = true;
      _htmlMotionStatus = 'HTML Motion: cari moment…';
    });
    try {
      final items = await prepareHtmlMotionBrollItems(
        context: context,
        geminiKey: key,
        durationSec: totalSec,
        segments: [
          for (final cue in cues)
            (
              start: cue.start.inMilliseconds / 1000,
              end: cue.end.inMilliseconds / 1000,
              text: cue.text,
            ),
        ],
        existingBrollSlots: [
          for (final item in state.brollItems)
            (start: item.startSeconds, end: item.endSeconds),
        ],
        aspect: state.ratio == RatioOption.letterboxLandscape
            ? 'landscape'
            : 'portrait',
        onProgress: (label) {
          if (mounted) setState(() => _htmlMotionStatus = label);
        },
      );
      if (!mounted) return;
      final notifier = ref.read(clipFormProvider.notifier);
      for (final item in items) {
        notifier.addBrollItem(item.clampToDuration(totalSec));
      }
      setState(() => _selectedBrollId = items.first.id);
      await _seek(items.first.startSeconds * 1000 + 20);
    } catch (e) {
      _showBrollError(
        'HTML Motion B-roll gagal: ${e.toString().replaceFirst('Exception: ', '')}',
      );
    } finally {
      if (mounted) {
        setState(() {
          _addingBroll = false;
          _htmlMotionStatus = null;
        });
      }
    }
  }

  void _showBrollError(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickLocalBrollFile() async {
    final result = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.media,
        allowMultiple: false,
        allowCompression: false,
        withData: false,
        withReadStream: true,
      ),
    );
    if (result == null || result.files.isEmpty) return;
    await _addLocalBroll(result.files.single);
  }

  Future<void> _openPexelsPicker({
    required ValueChanged<PexelsMediaResult> onPicked,
    String? initialQuery,
  }) async {
    final state = ref.read(clipFormProvider);
    if (!state.hasStockApiKey) {
      _showBrollError('Isi Pixabay API key di Pengaturan.');
      return;
    }
    final cues =
        state.transcriptCache[0]?.cues ??
        (state.segments.isNotEmpty
            ? state.transcriptCache[state.segments.first.index]?.cues
            : null) ??
        const <SubtitleCue>[];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => PexelsBrollSheet(
        apiKey: state.pexelsApiKey,
        pixabayApiKey: state.pixabayApiKey,
        initialQuery: initialQuery ?? _brollKeywordHint(cues),
        onSelected: (result) {
          Navigator.of(sheetContext).pop();
          onPicked(result);
        },
      ),
    );
  }

  Future<void> _replaceSelectedBrollFromFile({
    required File file,
    required BrollMediaType mediaType,
    required String label,
    BrollSource source = BrollSource.local,
    String? query,
    String? remoteUrl,
  }) async {
    final id = _selectedBrollId;
    if (id == null) return;
    final state = ref.read(clipFormProvider);
    final matches = state.brollItems.where((item) => item.id == id);
    if (matches.isEmpty) return;
    final existing = matches.first;
    if (_addingBroll) return;
    setState(() => _addingBroll = true);
    try {
      final assetId = '$id-swap-${DateTime.now().microsecondsSinceEpoch}';
      final stored = await BrollAssetStore().importFile(file, assetId: assetId);
      await BrollAssetStore().delete(existing.localPath);
      _updateBroll(
        existing.copyWith(
          localPath: stored.path,
          mediaType: mediaType,
          source: source,
          label: label,
          query: query,
          remoteUrl: remoteUrl,
          sourceOffsetSeconds: 0,
        ),
      );
    } catch (e) {
      _showBrollError('Gagal ganti B-roll: $e');
    } finally {
      if (mounted) setState(() => _addingBroll = false);
    }
  }

  Future<void> _replaceSelectedBrollLocal() async {
    final id = _selectedBrollId;
    if (id == null) return;
    final result = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.media,
        allowMultiple: false,
        allowCompression: false,
        withData: false,
        withReadStream: true,
      ),
    );
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.single;
    final path = picked.path;
    if (path == null || path.isEmpty) {
      _showBrollError('File tidak bisa dibaca.');
      return;
    }
    final extension = picked.extension?.toLowerCase() ?? '';
    final isVideo = {
      'mp4',
      'mov',
      'mkv',
      'webm',
      'avi',
      'm4v',
    }.contains(extension);
    await _replaceSelectedBrollFromFile(
      file: File(path),
      mediaType: isVideo ? BrollMediaType.video : BrollMediaType.photo,
      label: picked.name,
    );
  }

  BrollItem? _selectedBrollItem(ClipFormState state) {
    if (_selectedBrollId == null) return null;
    for (final item in state.brollItems) {
      if (item.id == _selectedBrollId) return item;
    }
    return null;
  }

  Future<void> _seek(double ms) async {
    final absolute = widget.clipScoped
        ? (ms.clamp(0, _clipSpanMs) + _clipWindowStartMs)
        : ms.clamp(0, _durMs);
    final target = Duration(milliseconds: absolute.round());
    await _activeController.seekTo(target);
  }

  Future<void> _seekBy(int seconds) async {
    if (widget.clipScoped) {
      final relative = (_playMs - _clipWindowStartMs) + seconds * 1000;
      await _seek(relative.clamp(0, _clipSpanMs).toDouble());
      return;
    }
    await _seek((_playMs + seconds * 1000).clamp(0, _durMs).toDouble());
  }

  Future<void> _togglePlay() async {
    final c = _activeControllerOrNull;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (widget.clipScoped) {
        final pos = c.value.position.inMilliseconds.toDouble();
        if (pos < _clipWindowStartMs - 40 || pos >= _clipWindowEndMs - 80) {
          await c.seekTo(Duration(milliseconds: _clipWindowStartMs.round()));
        }
      }
      await c.play();
    }
  }

  Future<void> _handleShareJob(RenderJob job) async {
    final path = job.outputPath;
    if (path == null) return;
    var ok = await ref
        .read(purchaseNotifierProvider.notifier)
        .hasEntitlementForRender();
    if (!ok) {
      if (!mounted) return;
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const PaywallPage()));
      if (!mounted) return;
      ok = await ref
          .read(purchaseNotifierProvider.notifier)
          .hasEntitlementForRender();
      if (!ok) return;
    }
    await ShareService.shareGeneral(path);
  }

  Future<void> _showTikTokCaption(RenderJob job) async {
    final state = ref.read(clipFormProvider);
    ClipSegment? seg;
    for (final s in state.segments) {
      if (s.index == job.segmentIndex) {
        seg = s;
        break;
      }
    }
    final hook = (seg?.caption ?? job.label).trim();
    if (!mounted) return;
    await showTikTokCaptionDialog(
      context,
      input: TikTokCaptionInput(
        hookText: hook.isNotEmpty ? hook : 'Tonton ini',
        viralityReason: seg?.viralityReason,
        sourceChannel: state.sourceChannel,
      ),
    );
  }

  Future<void> _handleExportJob(RenderJob job) async {
    final path = job.outputPath;
    if (path == null) return;
    var ok = await ref
        .read(purchaseNotifierProvider.notifier)
        .hasEntitlementForRender();
    if (!ok) {
      if (!mounted) return;
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const PaywallPage()));
      if (!mounted) return;
      ok = await ref
          .read(purchaseNotifierProvider.notifier)
          .hasEntitlementForRender();
      if (!ok) return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Menyimpan ke galeri...'),
        duration: Duration(seconds: 30),
      ),
    );
    try {
      await widget.pipeline.exportToDownloads(path);
      messenger.clearSnackBars();
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Berhasil disimpan'),
          content: const Text(
            'Video berhasil disimpan ke Album Klippod di galeri.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } catch (e) {
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text('Gagal menyimpan: $e'),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  Future<void> _handlePlayJob(RenderJob job) async {
    final path = job.outputPath;
    if (path == null) return;
    final wasPlaying = _controller?.value.isPlaying ?? false;
    final resumeMs = _playMs;
    final primaryPath = _loadedPrimaryPath;

    // Lepas controller editor supaya preview hasil render punya decoder sendiri.
    // Tanpa ini: primary (paused) + secondary (paused) + sheet = 3 decoder → device limit → lag.
    if (_controller != null) {
      _controller!.removeListener(_onTick);
      await _controller!.dispose();
      _controller = null;
    }
    if (_secondaryController != null) {
      _secondaryController!.removeListener(_onTick);
      await _secondaryController!.dispose();
      _secondaryController = null;
    }
    if (mounted) {
      setState(() {
        _ready = false;
        _playing = false;
      });
    }

    if (!mounted) return;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(path: path, title: job.label),
      ),
    );

    // Reinit secondary setelah sheet ditutup
    if (!mounted || primaryPath == null) return;
    try {
      await _initVideo();
      await _controller?.seekTo(Duration(milliseconds: resumeMs.round()));
      await _secondaryController?.seekTo(
        Duration(milliseconds: resumeMs.round()),
      );
      if (wasPlaying) await _controller?.play();
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadedPrimaryPath = null;
          _loadedSecondaryPath = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(clipFormProvider);
    if (widget.clipScoped && state.layoutTemplate.isVideoPreset) {
      return SubtitleCueEditorPage(onRender: _reexportActiveDraft);
    }
    _ensureCropBase(state);
    if (_loadedPrimaryPath != state.localPath ||
        _loadedSecondaryPath != state.secondaryLocalPath) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _initVideo();
        }
      });
    }
    final purchase = ref.watch(purchaseNotifierProvider);
    final ratio =
        (state.ratio == RatioOption.portrait916 ||
            state.ratio == RatioOption.rounded)
        ? 9 / 16
        : 16 / 9;
    final showLogo = state.overlay.enabled && state.overlay.imagePath != null;
    final showText =
        state.overlay.enabled &&
        (state.overlay.text?.trim().isNotEmpty ?? false);
    final showTitleCard = state.clipTitleCardEnabled;
    final titleCardText = _sampleTitleCardText(state);
    final isColumn = state.gamerLayout.mode == LayoutMode.columnSplit;
    final isSplit = state.gamerLayout.mode != LayoutMode.standard && !isColumn;
    if (!layoutModeUsesSecondaryVideo(state.gamerLayout.mode) &&
        _previewTarget == _PreviewTarget.secondary) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await _secondaryController?.pause();
        if (!mounted) return;
        setState(() => _previewTarget = _PreviewTarget.primary);
      });
    }

    if (_watermarkController.text != (state.overlay.text ?? '')) {
      _watermarkController.value = TextEditingValue(
        text: state.overlay.text ?? '',
        selection: TextSelection.collapsed(
          offset: (state.overlay.text ?? '').length,
        ),
      );
    }
    final titleText = state.segments.isNotEmpty
        ? (state.segments.first.caption ?? '')
        : '';
    if (_titleCardController != null &&
        _titleCardController!.text != titleText) {
      _titleCardController!.value = TextEditingValue(
        text: titleText,
        selection: TextSelection.collapsed(offset: titleText.length),
      );
    }

    final sceneTimeline = ClipTimelineMap(state.scenes);
    final hasMultiScene = widget.clipScoped && state.scenes.length > 1;
    final sceneOutputPlay = hasMultiScene
        ? (sceneTimeline.outputTimeForSource(
                _activeSceneId ?? state.scenes.first.id,
                Duration(milliseconds: _playMs.round()),
              ) ??
              Duration.zero)
        : Duration.zero;
    final scrubLabelStart = hasMultiScene
        ? _fmt(sceneOutputPlay.inMilliseconds.toDouble())
        : widget.clipScoped
        ? _fmt((_playMs - _clipWindowStartMs).clamp(0, _clipSpanMs))
        : _fmt(_playMs);
    final scrubLabelEnd = hasMultiScene
        ? _fmt(sceneTimeline.outputDuration.inMilliseconds.toDouble())
        : widget.clipScoped
        ? _fmt(_clipSpanMs)
        : _fmt(_durMs);
    final timelineSegment = widget.clipScoped && state.segments.isNotEmpty
        ? state.segments.first
        : null;
    final timelineBaseStart = widget.clipScoped
        ? (_cropBaseStart ?? timelineSegment?.start ?? Duration.zero)
        : Duration.zero;
    final timelineBaseEnd = widget.clipScoped
        ? (_cropBaseEnd ??
              timelineSegment?.end ??
              (timelineBaseStart + const Duration(seconds: 60)))
        : Duration(milliseconds: _durMs.round());
    final timelineDurationMs =
        (hasMultiScene
                ? sceneTimeline.outputDuration
                : timelineBaseEnd - timelineBaseStart)
            .inMilliseconds
            .toDouble()
            .clamp(1.0, double.infinity)
            .toDouble();
    final timelineTrimStartMs = hasMultiScene
        ? 0.0
        : widget.clipScoped
        ? ((timelineSegment?.start ?? timelineBaseStart) - timelineBaseStart)
              .inMilliseconds
              .toDouble()
              .clamp(0.0, timelineDurationMs)
              .toDouble()
        : 0.0;
    final timelineTrimEndMs = hasMultiScene
        ? timelineDurationMs
        : widget.clipScoped
        ? ((timelineSegment?.end ?? timelineBaseEnd) - timelineBaseStart)
              .inMilliseconds
              .toDouble()
              .clamp(timelineTrimStartMs, timelineDurationMs)
              .toDouble()
        : timelineDurationMs;
    final timelinePlayMs = hasMultiScene
        ? sceneOutputPlay.inMilliseconds.toDouble().clamp(
            0.0,
            timelineDurationMs,
          )
        : widget.clipScoped
        ? (_playMs - timelineBaseStart.inMilliseconds)
              .clamp(0.0, timelineDurationMs)
              .toDouble()
        : _playMs.clamp(0.0, timelineDurationMs).toDouble();
    final timelineCues = state.segments.isNotEmpty
        ? (state.transcriptCache[state.segments.first.index]?.cues ??
              state.transcriptCache[0]?.cues ??
              const <SubtitleCue>[])
        : (state.transcriptCache[0]?.cues ?? const <SubtitleCue>[]);
    SubtitleCue? activeSubtitleCue;
    final subtitlePlayTime = Duration(milliseconds: timelinePlayMs.round());
    for (final cue in timelineCues) {
      if (subtitlePlayTime >= cue.start && subtitlePlayTime < cue.end) {
        activeSubtitleCue = cue;
        break;
      }
    }
    var activeSubtitleWord = 0;
    final activeWords = activeSubtitleCue?.wordTimings;
    if (activeWords != null && activeWords.isNotEmpty) {
      final matched = activeWords.indexWhere(
        (word) => subtitlePlayTime >= word.start && subtitlePlayTime < word.end,
      );
      if (matched >= 0) activeSubtitleWord = matched;
    } else if (activeSubtitleCue != null) {
      final count = activeSubtitleCue.text
          .trim()
          .split(RegExp(r'\s+'))
          .where((word) => word.isNotEmpty)
          .length;
      final span = math.max(
        1,
        (activeSubtitleCue.end - activeSubtitleCue.start).inMilliseconds,
      );
      final progress =
          (subtitlePlayTime - activeSubtitleCue.start).inMilliseconds / span;
      activeSubtitleWord = (progress * math.max(1, count)).floor().clamp(
        0,
        math.max(0, count - 1),
      );
    }
    final activeBroll = _activeBroll(state);
    final selectedBroll = _selectedBrollItem(state);
    final previewBroll = selectedBroll ?? activeBroll;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncBrollPreview(previewBroll);
    });

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop && widget.clipScoped) {
          await ref.read(clipFormProvider.notifier).syncActiveDraftFromState();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.clipScoped ? 'Edit short' : 'Editor'),
          actions: [
            if (widget.clipScoped)
              TextButton(
                onPressed: state.rendering ? null : _reexportActiveDraft,
                child: Text(state.rendering ? 'Render…' : 'Export ulang'),
              ),
            if (widget.clipScoped)
              IconButton(
                tooltip: 'Watermark',
                onPressed: () => _openWatermarkSheet(),
                icon: const Icon(Icons.branding_watermark_outlined),
              )
            else ...[
              if (widget.onOpenAdvanced != null)
                IconButton(
                  tooltip: 'Pengaturan lanjutan',
                  onPressed: widget.onOpenAdvanced,
                  icon: const Icon(Icons.tune_rounded),
                ),
              IconButton(
                tooltip: 'Ganti video',
                onPressed: widget.onPickVideo,
                icon: const Icon(Icons.swap_horiz_rounded),
              ),
              if (layoutModeUsesSecondaryVideo(state.gamerLayout.mode))
                IconButton(
                  tooltip: 'Video kedua',
                  onPressed: widget.onPickSecondaryVideo,
                  icon: const Icon(Icons.video_call_outlined),
                ),
            ],
            const SizedBox(width: 4),
          ],
        ),
        body: Stack(
          children: [
            const KlippodBackdrop(),
            SafeArea(
              bottom: widget.clipScoped,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  8,
                  12,
                  widget.clipScoped ? 24 : 12,
                ),
                child: Builder(
                  builder: (context) {
                    final body = Column(
                      mainAxisSize: widget.clipScoped
                          ? MainAxisSize.min
                          : MainAxisSize.max,
                      children: [
                        if (widget.clipScoped &&
                            state.gamerLayout.autoFocusEnabled) ...[
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.info.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              'Auto Focus dihitung ulang saat export (posisi muka bisa sedikit beda).',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: KlippodUi.surfaceDecoration(),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight:
                                      MediaQuery.of(context).size.height * 0.31,
                                ),
                                child: AspectRatio(
                                  aspectRatio: ratio,
                                  child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      final box = Size(
                                        constraints.maxWidth,
                                        constraints.maxHeight,
                                      );
                                      final stampOn =
                                          showTitleCard &&
                                          state.clipTitleTemplateId ==
                                              ClipTitleTemplateId.stampSlam;
                                      final clockSec =
                                          (_playMs - _clipWindowStartMs) /
                                          1000.0;
                                      final clockShake = stampOn
                                          ? () {
                                              final s = StampSlam.shakePx(
                                                clockSec,
                                                box.width,
                                              );
                                              return Offset(s.x, s.y);
                                            }()
                                          : Offset.zero;
                                      final frameShake = !stampOn
                                          ? Offset.zero
                                          : (_stampPreviewShake.distance > 0.4
                                                ? _stampPreviewShake
                                                : clockShake);
                                      return ClipRRect(
                                        borderRadius: BorderRadius.circular(20),
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () => setState(
                                            () => _selection =
                                                _EditorSelection.none,
                                          ),
                                          child: NotificationListener<
                                            StampPreviewShakeNotification
                                          >(
                                            onNotification: (note) {
                                              if (note.offset ==
                                                  _stampPreviewShake) {
                                                return true;
                                              }
                                              final next = note.offset;
                                              WidgetsBinding.instance
                                                  .addPostFrameCallback((_) {
                                                if (!mounted ||
                                                    next ==
                                                        _stampPreviewShake) {
                                                  return;
                                                }
                                                setState(
                                                  () => _stampPreviewShake =
                                                      next,
                                                );
                                              });
                                              return true;
                                            },
                                            child: Transform.translate(
                                              offset: frameShake,
                                              child: Stack(
                                            children: [
                                              Container(
                                                color: const Color(0xFF050B15),
                                              ),
                                              if (_ready && isColumn)
                                                _columnLayer(box, state),
                                              if (_ready &&
                                                  !isSplit &&
                                                  !isColumn)
                                                _standardLayer(box, state),
                                              if (_ready && isSplit)
                                                _gamerLayer(box, state),
                                              if (previewBroll != null)
                                                _buildBrollPreviewLayer(
                                                  previewBroll,
                                                  box,
                                                  editable:
                                                      _selectedBrollId ==
                                                      previewBroll.id,
                                                ),
                                              if (!_ready)
                                                Center(
                                                  child: Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      const SizedBox(
                                                        width: 28,
                                                        height: 28,
                                                        child:
                                                            CircularProgressIndicator(
                                                              strokeWidth: 2.5,
                                                            ),
                                                      ),
                                                      const SizedBox(
                                                        height: 12,
                                                      ),
                                                      Text(
                                                        state.rendering
                                                            ? 'Player dilepas saat render…'
                                                            : 'Menyiapkan preview…',
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .bodySmall
                                                            ?.copyWith(
                                                              color: Colors
                                                                  .white70,
                                                            ),
                                                        textAlign:
                                                            TextAlign.center,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              PreviewEditorOverlay(
                                                boxSize: box,
                                                safeZonePlatform: state.safeZonePlatform,
                                                showLogo: showLogo,
                                                logoWidget: showLogo
                                                    ? Image.file(
                                                        File(
                                                          state
                                                              .overlay
                                                              .imagePath!,
                                                        ),
                                                        fit: BoxFit.contain,
                                                      )
                                                    : null,
                                                logoX: state.overlay.posX,
                                                logoY: state.overlay.posY,
                                                logoWidth: state.overlay.width,
                                                onLogoMove: (delta) =>
                                                    _moveLogo(delta, box),
                                                onLogoResize: (delta) =>
                                                    _resizeLogo(delta, box),
                                                showText: showText,
                                                textX: state.overlay.textPosX,
                                                textY: state.overlay.textPosY,
                                                textWidth:
                                                    state.overlay.textWidth,
                                                overlayText:
                                                    state.overlay.text ?? '',
                                                textTemplate:
                                                    state.overlay.textTemplate,
                                                imageOpacity:
                                                    state.overlay.imageOpacity,
                                                textOpacity:
                                                    state.overlay.textOpacity,
                                                currentPositionMs: _playMs,
                                                textSelected:
                                                    _selection ==
                                                    _EditorSelection.text,
                                                onTextTap: () => setState(
                                                  () => _selection =
                                                      _EditorSelection.text,
                                                ),
                                                logoSelected:
                                                    _selection ==
                                                    _EditorSelection.logo,
                                                onLogoTap: () => setState(
                                                  () => _selection =
                                                      _EditorSelection.logo,
                                                ),
                                                textShowFullDuration: state
                                                    .overlay
                                                    .textShowFullDuration,
                                                textStart:
                                                    state.overlay.textStart,
                                                textEnd: state.overlay.textEnd,
                                                logoShowFullDuration: state
                                                    .overlay
                                                    .logoShowFullDuration,
                                                logoStart:
                                                    state.overlay.logoStart,
                                                logoEnd: state.overlay.logoEnd,
                                                onTextMove: (delta) =>
                                                    _moveText(delta, box),
                                                onTextResize: (delta) =>
                                                    _resizeText(delta, box),
                                                showTitleCard: showTitleCard,
                                                titleCardText: titleCardText,
                                                titleCardX:
                                                    state.clipTitleCardPosX,
                                                titleCardY:
                                                    state.clipTitleCardPosY,
                                                titleCardWidth:
                                                    state.clipTitleCardWidth,
                                                titleStyle:
                                                    state.clipTitleTemplateId,
                                                titleClockMs:
                                                    (_playMs -
                                                            _clipWindowStartMs)
                                                        .clamp(0.0, _clipSpanMs),
                                                titleCardSelected:
                                                    _selection ==
                                                    _EditorSelection.titleCard,
                                                onTitleCardTap: () => setState(
                                                  () => _selection =
                                                      _EditorSelection
                                                          .titleCard,
                                                ),
                                                onTitleCardMove: (delta) =>
                                                    _moveTitleCard(delta, box),
                                                onTitleCardResize: (delta) =>
                                                    _resizeTitleCard(
                                                      delta,
                                                      box,
                                                    ),
                                                includeSubtitles:
                                                    state.includeSubtitles &&
                                                    (timelineCues.isEmpty ||
                                                        activeSubtitleCue !=
                                                            null),
                                                subtitleOffset:
                                                    normalizeSubtitleOffset(
                                                      state
                                                          .subtitleStyle
                                                          .verticalOffset,
                                                    ),
                                                onSubtitleDrag: (delta) =>
                                                    _moveSubtitle(delta, box),
                                                subtitleStyle:
                                                    state.subtitleStyle,
                                                subtitleText:
                                                    activeSubtitleCue == null
                                                    ? ''
                                                    : applySubtitleCase(
                                                        activeSubtitleCue.text,
                                                        state
                                                            .subtitleStyle
                                                            .caseTransform,
                                                      ),
                                                subtitleActiveWordIndex:
                                                    activeSubtitleWord,
                                                sideShade:
                                                    state.gamerLayout.sideShade,
                                              ),
                                              if (!purchase.hasEntitlement)
                                                Positioned.fill(
                                                  child: IgnorePointer(
                                                    child: Center(
                                                      child: Transform.rotate(
                                                        angle: -0.4,
                                                        child: Text(
                                                          'Klippod',
                                                          style: TextStyle(
                                                            fontSize:
                                                                box.width *
                                                                0.16,
                                                            fontWeight:
                                                                FontWeight.w900,
                                                            color: Colors.white
                                                                .withValues(
                                                                  alpha: 0.18,
                                                                ),
                                                            letterSpacing: 4,
                                                          ),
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
                                      );
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Text(
                                    scrubLabelStart,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                  const Spacer(),
                                  IconButton(
                                    onPressed: _ready
                                        ? () => _seekBy(-5)
                                        : null,
                                    icon: const Icon(Icons.replay_5_rounded),
                                  ),
                                  FilledButton(
                                    onPressed: _ready ? _togglePlay : null,
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(50, 50),
                                      shape: const CircleBorder(),
                                      padding: EdgeInsets.zero,
                                    ),
                                    child: Icon(
                                      _playing
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: _ready ? () => _seekBy(5) : null,
                                    icon: const Icon(Icons.forward_5_rounded),
                                  ),
                                  const Spacer(),
                                  Text(
                                    scrubLabelEnd,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ],
                              ),
                              if (layoutModeUsesSecondaryVideo(
                                state.gamerLayout.mode,
                              )) ...[
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: _choice(
                                        'Kontrol Video 1',
                                        _previewTarget ==
                                            _PreviewTarget.primary,
                                        () => _selectPreviewTarget(
                                          _PreviewTarget.primary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _choice(
                                        'Kontrol Video 2',
                                        _previewTarget ==
                                            _PreviewTarget.secondary,
                                        () => _selectPreviewTarget(
                                          _PreviewTarget.secondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        BrollTimelineToolbar(
                          selected: _selectedBrollItem(state),
                          busy: _addingBroll,
                          keyword: _brollKeywordHint(timelineCues),
                          onAddLocal: _pickLocalBrollFile,
                          onAddHtmlMotion: _insertHtmlMotionBroll,
                          statusLabel: _htmlMotionStatus,
                          onAddPexels: () => _openPexelsPicker(
                            onPicked: _addPexelsBroll,
                            initialQuery: _brollKeywordHint(timelineCues),
                          ),
                          onSearchKeyword: () => _openPexelsPicker(
                            onPicked: _addPexelsBroll,
                            initialQuery: _brollKeywordHint(timelineCues),
                          ),
                          onDelete: _selectedBrollId == null
                              ? null
                              : () => _deleteBroll(_selectedBrollId!),
                          onReplaceLocal: _selectedBrollId == null
                              ? null
                              : _replaceSelectedBrollLocal,
                          onReplacePexels: _selectedBrollId == null
                              ? null
                              : () => _openPexelsPicker(
                                  onPicked: (media) async {
                                    if (_addingBroll) return;
                                    setState(() => _addingBroll = true);
                                    try {
                                      final prepared =
                                          await BrollService(
                                            pipeline: widget.pipeline,
                                          ).preparePexelsMedia(
                                            media: media,
                                            durationSec: math.min(
                                              media.durationSec > 0
                                                  ? media.durationSec
                                                  : 3.5,
                                              5,
                                            ),
                                          );
                                      if (prepared == null) {
                                        throw Exception(
                                          'media tidak dapat diproses',
                                        );
                                      }
                                      await _replaceSelectedBrollFromFile(
                                        file: prepared,
                                        mediaType: media.isVideo
                                            ? BrollMediaType.video
                                            : BrollMediaType.photo,
                                        label: media.author.isEmpty
                                            ? 'Pexels'
                                            : media.author,
                                        source: BrollSource.pexels,
                                        query: _brollKeywordHint(timelineCues),
                                        remoteUrl: media.downloadUrl,
                                      );
                                    } catch (e) {
                                      _showBrollError('Gagal ganti Pexels: $e');
                                    } finally {
                                      if (mounted) {
                                        setState(() => _addingBroll = false);
                                      }
                                    }
                                  },
                                  initialQuery: _brollKeywordHint(timelineCues),
                                ),
                        ),
                        const SizedBox(height: 8),
                        GestureDetector(
                          onScaleStart: (_) =>
                              _pinchBaseTimelineZoom = _timelineZoom,
                          onScaleUpdate: (details) {
                            if (details.scale == 1.0) return;
                            setState(() {
                              _timelineZoom =
                                  (_pinchBaseTimelineZoom * details.scale)
                                      .clamp(0.35, 4.0);
                            });
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  IconButton(
                                    tooltip: 'Zoom out',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => _zoomTimeline(-0.25),
                                    icon: const Icon(Icons.remove_rounded),
                                  ),
                                  Text(
                                    '${(_timelineZoom * 100).round()}%',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall,
                                  ),
                                  IconButton(
                                    tooltip: 'Zoom in',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => _zoomTimeline(0.25),
                                    icon: const Icon(Icons.add_rounded),
                                  ),
                                  const Spacer(),
                                  TextButton.icon(
                                    onPressed: () => _scrollTimelineToPlayhead(
                                      timelinePlayMs,
                                      timelineDurationMs,
                                    ),
                                    icon: const Icon(
                                      Icons.my_location_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Ke playhead'),
                                  ),
                                ],
                              ),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  8,
                                  10,
                                  6,
                                ),
                                decoration: KlippodUi.surfaceDecoration(),
                                child: EditorTimelineStrip(
                                  playMs: timelinePlayMs,
                                  durationMs: timelineDurationMs,
                                  trimStartMs: timelineTrimStartMs,
                                  trimEndMs: timelineTrimEndMs,
                                  pixelsPerSecond: _timelinePixelsPerSecond,
                                  scrollController: _timelineScrollController,
                                  showBrollLane: true,
                                  hasBgm: state.bgmTrack != null,
                                  hasTitle:
                                      state.clipTitleCardEnabled ||
                                      state.titleIntroTts,
                                  hasSubtitles: state.includeSubtitles,
                                  subtitleCues: timelineCues,
                                  selectedSubtitleIndex: _selectedSubtitleIndex,
                                  onSubtitleSelected: state.includeSubtitles
                                      ? (index) async {
                                          setState(() {
                                            _selectedSubtitleIndex = index;
                                            _selectedBrollId = null;
                                            if (index == null) {
                                              _armedSubtitleIndex = null;
                                            }
                                          });
                                          if (index == null ||
                                              index < 0 ||
                                              index >= timelineCues.length) {
                                            return;
                                          }
                                          final targetMs = timelineCues[index]
                                              .start
                                              .inMilliseconds
                                              .toDouble();
                                          if (hasMultiScene) {
                                            final entry = sceneTimeline
                                                .entryAtOutput(
                                                  Duration(
                                                    milliseconds: targetMs
                                                        .round(),
                                                  ),
                                                );
                                            final source = sceneTimeline
                                                .sourceTimeAt(
                                                  Duration(
                                                    milliseconds: targetMs
                                                        .round(),
                                                  ),
                                                );
                                            if (entry != null &&
                                                source != null) {
                                              _activeSceneId = entry.scene.id;
                                              await _controller?.seekTo(source);
                                            }
                                          } else {
                                            await _seek(targetMs);
                                          }
                                        }
                                      : null,
                                  onSubtitleMoved: state.includeSubtitles
                                      ? (index, startMs, endMs) {
                                          ref
                                              .read(clipFormProvider.notifier)
                                              .updateDraftSubtitleCueTiming(
                                                index,
                                                Duration(
                                                  milliseconds: startMs.round(),
                                                ),
                                                Duration(
                                                  milliseconds: endMs.round(),
                                                ),
                                              );
                                        }
                                      : null,
                                  onSubtitleResized: state.includeSubtitles
                                      ? (index, startMs, endMs) {
                                          ref
                                              .read(clipFormProvider.notifier)
                                              .updateDraftSubtitleCueTiming(
                                                index,
                                                Duration(
                                                  milliseconds: startMs.round(),
                                                ),
                                                Duration(
                                                  milliseconds: endMs.round(),
                                                ),
                                              );
                                        }
                                      : null,
                                  brollBlocks: state.brollItems
                                      .map(
                                        (item) => BrollTimelineBlock(
                                          id: item.id,
                                          startMs: item.startSeconds * 1000,
                                          endMs: item.endSeconds * 1000,
                                          label: item.label ?? 'B-roll',
                                          isVideo:
                                              item.mediaType ==
                                              BrollMediaType.video,
                                          localPath: item.localPath,
                                          query: item.query,
                                        ),
                                      )
                                      .toList(),
                                  selectedBrollId: _selectedBrollId,
                                  armedBrollId: _armedBrollId,
                                  armedSubtitleIndex: _armedSubtitleIndex,
                                  onBrollSelected: (id) async {
                                    setState(() {
                                      _selectedBrollId = id;
                                      if (id == null) _armedBrollId = null;
                                    });
                                    if (id == null) return;
                                    final matches = state.brollItems.where(
                                      (item) => item.id == id,
                                    );
                                    if (matches.isEmpty) return;
                                    final startMs =
                                        matches.first.startSeconds * 1000;
                                    if (hasMultiScene) {
                                      final entry = sceneTimeline.entryAtOutput(
                                        Duration(milliseconds: startMs.round()),
                                      );
                                      final source = sceneTimeline.sourceTimeAt(
                                        Duration(milliseconds: startMs.round()),
                                      );
                                      if (entry != null && source != null) {
                                        _activeSceneId = entry.scene.id;
                                        await _controller?.seekTo(source);
                                      }
                                    } else {
                                      await _seek(startMs);
                                    }
                                  },
                                  onBrollArmed: (id) {
                                    setState(() {
                                      _armedBrollId = id;
                                      _selectedBrollId = id;
                                      _armedSubtitleIndex = null;
                                    });
                                  },
                                  onSubtitleArmed: (index) {
                                    setState(() {
                                      _armedSubtitleIndex = index;
                                      _selectedSubtitleIndex = index;
                                      _armedBrollId = null;
                                    });
                                  },
                                  onBrollMoved: (id, startMs, endMs) {
                                    final matches = state.brollItems.where(
                                      (item) => item.id == id,
                                    );
                                    if (matches.isEmpty) return;
                                    _updateBroll(
                                      matches.first.copyWith(
                                        startSeconds: startMs / 1000,
                                        endSeconds: endMs / 1000,
                                      ),
                                    );
                                  },
                                  onBrollResized: (id, startMs, endMs) {
                                    final matches = state.brollItems.where(
                                      (item) => item.id == id,
                                    );
                                    if (matches.isEmpty) return;
                                    _updateBroll(
                                      matches.first.copyWith(
                                        startSeconds: startMs / 1000,
                                        endSeconds: endMs / 1000,
                                        sourceOffsetSeconds: math.max(
                                          0,
                                          matches.first.sourceOffsetSeconds +
                                              startMs / 1000 -
                                              matches.first.startSeconds,
                                        ),
                                      ),
                                    );
                                  },
                                  sceneBlocks: hasMultiScene
                                      ? sceneTimeline.entries
                                            .map(
                                              (entry) => SceneTimelineBlock(
                                                id: entry.scene.id,
                                                startMs: entry
                                                    .outputStart
                                                    .inMilliseconds
                                                    .toDouble(),
                                                endMs: entry
                                                    .outputEnd
                                                    .inMilliseconds
                                                    .toDouble(),
                                                label:
                                                    'Scene ${sceneTimeline.entries.indexOf(entry) + 1}',
                                              ),
                                            )
                                            .toList()
                                      : const [],
                                  selectedSceneId: _selectedSceneId,
                                  onSceneSelected: hasMultiScene
                                      ? (id) => setState(
                                          () => _selectedSceneId = id,
                                        )
                                      : null,
                                  onSceneResized: hasMultiScene
                                      ? (id, startMs, endMs) {
                                          final entryIndex = sceneTimeline
                                              .entries
                                              .indexWhere(
                                                (entry) => entry.scene.id == id,
                                              );
                                          if (entryIndex < 0) return;
                                          final entry =
                                              sceneTimeline.entries[entryIndex];
                                          final startDelta =
                                              startMs -
                                              entry.outputStart.inMilliseconds;
                                          final endDelta =
                                              endMs -
                                              entry.outputEnd.inMilliseconds;
                                          ref
                                              .read(clipFormProvider.notifier)
                                              .resizeSceneSourceRange(
                                                id,
                                                sourceStart:
                                                    entry.scene.sourceStart +
                                                    Duration(
                                                      milliseconds: startDelta
                                                          .round(),
                                                    ),
                                                sourceEnd:
                                                    entry.scene.sourceEnd +
                                                    Duration(
                                                      milliseconds: endDelta
                                                          .round(),
                                                    ),
                                              );
                                        }
                                      : null,
                                  onSeek: hasMultiScene
                                      ? (ms) async {
                                          final outputTime = Duration(
                                            milliseconds: ms.round(),
                                          );
                                          final entry = sceneTimeline
                                              .entryAtOutput(outputTime);
                                          final sourceTime = sceneTimeline
                                              .sourceTimeAt(outputTime);
                                          if (entry == null ||
                                              sourceTime == null) {
                                            return;
                                          }
                                          _activeSceneId = entry.scene.id;
                                          await _controller?.seekTo(sourceTime);
                                          if (mounted) {
                                            setState(
                                              () => _playMs = sourceTime
                                                  .inMilliseconds
                                                  .toDouble(),
                                            );
                                          }
                                        }
                                      : widget.clipScoped
                                      ? (ms) async {
                                          final controller =
                                              _activeControllerOrNull;
                                          if (controller == null) return;
                                          final relative = ms
                                              .clamp(
                                                timelineTrimStartMs,
                                                timelineTrimEndMs,
                                              )
                                              .toDouble();
                                          await controller.seekTo(
                                            timelineBaseStart +
                                                Duration(
                                                  milliseconds: relative
                                                      .round(),
                                                ),
                                          );
                                        }
                                      : _seek,
                                  onTrimChanged:
                                      widget.clipScoped && !hasMultiScene
                                      ? (values) {
                                          ref
                                              .read(clipFormProvider.notifier)
                                              .trimClipScopedWindow(
                                                timelineBaseStart +
                                                    Duration(
                                                      milliseconds: values.start
                                                          .round(),
                                                    ),
                                                timelineBaseStart +
                                                    Duration(
                                                      milliseconds: values.end
                                                          .round(),
                                                    ),
                                              );
                                        }
                                      : null,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.clipScoped) ...[
                          const SizedBox(height: 8),
                          _buildClipScopedEditPanel(state),
                        ] else if (state.queue.any(
                          (j) =>
                              j.outputPath != null ||
                              j.status == RenderStatus.done ||
                              j.status == RenderStatus.failed,
                        )) ...[
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Hasil render',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Expanded(
                            child: ListView(
                              children: state.queue
                                  .where(
                                    (j) =>
                                        j.outputPath != null ||
                                        j.status == RenderStatus.done ||
                                        j.status == RenderStatus.failed,
                                  )
                                  .map(
                                    (job) => Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: QueueTile(
                                        job: job,
                                        onRetry:
                                            job.status == RenderStatus.failed
                                            ? () => ref
                                                  .read(
                                                    clipFormProvider.notifier,
                                                  )
                                                  .retryJob(job.id)
                                            : null,
                                        onRemove: () => ref
                                            .read(clipFormProvider.notifier)
                                            .removeJob(
                                              job.id,
                                              pipeline: widget.pipeline,
                                            ),
                                        onPlay: job.outputPath != null
                                            ? () => _handlePlayJob(job)
                                            : null,
                                        onEdit:
                                            job.status == RenderStatus.done &&
                                                job.draftId != null &&
                                                !widget.clipScoped
                                            ? () => _editRenderedJob(job)
                                            : null,
                                        onExport: job.outputPath != null
                                            ? () => _handleExportJob(job)
                                            : null,
                                        onShare: job.outputPath != null
                                            ? () => _handleShareJob(job)
                                            : null,
                                        onCaption:
                                            job.status == RenderStatus.done
                                            ? () => _showTikTokCaption(job)
                                            : null,
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        ] else
                          const Spacer(),
                      ],
                    );
                    if (widget.clipScoped) {
                      return SingleChildScrollView(child: body);
                    }
                    return body;
                  },
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: EditorToolDock(
          onSelected: _onToolSelected,
          enabledTools: state.rendering
              ? const {}
              : {
                  EditorTool.trim,
                  EditorTool.broll,
                  EditorTool.subtitles,
                  EditorTool.overlay,
                  EditorTool.audio,
                  EditorTool.canvas,
                  EditorTool.export,
                },
          tools: const [
            EditorTool.trim,
            EditorTool.broll,
            EditorTool.subtitles,
            EditorTool.overlay,
            EditorTool.audio,
            EditorTool.canvas,
            EditorTool.export,
          ],
        ),
      ),
    );
  }

  void _onToolSelected(EditorTool tool) {
    switch (tool) {
      case EditorTool.trim:
        if (widget.clipScoped) {
          if (ref.read(clipFormProvider).gamerLayout.mode ==
              LayoutMode.dualSplit) {
            _showBrollError('Multi-scene belum tersedia untuk Dual Split.');
            return;
          }
          _openSceneEditorSheet();
        } else {
          _openBottomSheet(_Tab.clips);
        }
      case EditorTool.overlay:
        _openBottomSheet(_Tab.title);
      case EditorTool.subtitles:
        _openBottomSheet(_Tab.caption);
      case EditorTool.audio:
        _openBottomSheet(_Tab.music);
      case EditorTool.canvas:
        _openBottomSheet(_Tab.frame);
      case EditorTool.export:
        if (widget.clipScoped) {
          _reexportActiveDraft();
        } else {
          _openBottomSheet(_Tab.export);
        }
      case EditorTool.broll:
        unawaited(_openBrollSheet());
    }
  }

  Future<void> _openBrollSheet() async {
    final messenger = ScaffoldMessenger.of(context);
    if (!ref.read(clipFormProvider).hasStockApiKey) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Isi Pixabay API key di Pengaturan untuk cari stok. '
            'Bisa juga tambah dari lokal lewat toolbar timeline.',
          ),
        ),
      );
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return _BottomSheetModal(
          title: 'B-roll',
          child: Consumer(
            builder: (context, ref, _) {
              final live = ref.watch(clipFormProvider);
              final durationMs = widget.clipScoped ? _clipSpanMs : _durMs;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Tambah foto/video di atas klip. Slot juga bisa di-tap di timeline.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Colors.white54),
                  ),
                  const SizedBox(height: 10),
                  BrollEditorPanel(
                    items: live.brollItems,
                    durationMs: durationMs,
                    selectedId: _selectedBrollId,
                    pexelsApiKey: live.pexelsApiKey,
                    pixabayApiKey: live.pixabayApiKey,
                    onSelected: (id) => setState(() => _selectedBrollId = id),
                    onChanged: _updateBroll,
                    onDeleted: _deleteBroll,
                    onLocalPicked: (file) => unawaited(_addLocalBroll(file)),
                    onPexelsPicked: (media) =>
                        unawaited(_addPexelsBroll(media)),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _reexportActiveDraft() async {
    final notifier = ref.read(clipFormProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    final path = ref.read(clipFormProvider).localPath;
    if (path == null || path.isEmpty || !await File(path).exists()) {
      messenger.showSnackBar(
        const SnackBar(content: Text('File video sumber tidak ditemukan.')),
      );
      return;
    }

    await notifier.syncActiveDraftFromState();
    notifier.enqueueActiveDraftReexport(replace: true);
    widget.pipeline.resetCancelFlag();

    if (!mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('Export ulang'),
            content: Consumer(
              builder: (context, ref, _) {
                final state = ref.watch(clipFormProvider);
                RenderJob? job;
                for (final j in state.queue) {
                  if (j.status == RenderStatus.processing ||
                      j.status == RenderStatus.queued) {
                    job = j;
                    break;
                  }
                }
                job ??= state.queue.isNotEmpty ? state.queue.last : null;
                final progress = (job?.progress ?? 0.0).clamp(0.0, 1.0);
                final statusText = job?.errorMessage?.trim();
                final label = (statusText != null && statusText.isNotEmpty)
                    ? statusText
                    : state.rendering
                    ? 'Merender short…'
                    : 'Menyiapkan…';
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(
                      value: progress > 0.02 ? progress : null,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${(progress * 100).round()}% · $label',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );

    final addWatermark = await ref
        .read(purchaseNotifierProvider.notifier)
        .shouldAddBrandingWatermark();
    final err = await notifier.processQueue(
      pipeline: widget.pipeline,
      aiOrchestrator: ref.read(aiOrchestratorProvider),
      addWatermark: addWatermark,
    );
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // progress dialog

    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err)));
      return;
    }

    RenderJob? doneJob;
    for (final j in ref.read(clipFormProvider).queue.reversed) {
      if (j.status == RenderStatus.done &&
          j.outputPath != null &&
          j.outputPath!.isNotEmpty) {
        doneJob = j;
        break;
      }
    }

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Export selesai'),
        content: Text(
          doneJob != null
              ? 'Short berhasil di-export ulang.\n\n${doneJob.label}'
              : 'Short berhasil di-export ulang.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'close'),
            child: const Text('Tutup'),
          ),
          if (doneJob != null)
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, 'play'),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Putar'),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'play' && doneJob != null) {
      widget.onPlayJob(doneJob);
    }
  }

  Future<void> _editRenderedJob(RenderJob job) async {
    await openClipDraftEditor(
      context: context,
      ref: ref,
      job: job,
      pipeline: widget.pipeline,
      onPickOverlayImage: widget.onPickOverlayImage,
      onOpenSettings: widget.onOpenSettings,
      onPickVideo: widget.onPickVideo,
      onPickSecondaryVideo: widget.onPickSecondaryVideo,
      onGenerateQueue: widget.onGenerateQueue,
      onPlayJob: widget.onPlayJob,
    );
  }

  Widget _buildClipScopedEditPanel(ClipFormState state) {
    final seg = state.segments.isNotEmpty ? state.segments.first : null;
    final baseStart = _cropBaseStart ?? seg?.start ?? Duration.zero;
    final baseEnd =
        _cropBaseEnd ?? seg?.end ?? (baseStart + const Duration(seconds: 60));
    final baseMs = (baseEnd - baseStart).inMilliseconds
        .toDouble()
        .clamp(1000.0, double.infinity)
        .toDouble();
    final absStart = seg?.start ?? baseStart;
    final absEnd = seg?.end ?? baseEnd;
    final relStart = (absStart - baseStart).inMilliseconds
        .toDouble()
        .clamp(0.0, baseMs)
        .toDouble();
    final relEnd = (absEnd - baseStart).inMilliseconds
        .toDouble()
        .clamp(relStart + 1000.0, baseMs)
        .toDouble();
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      decoration: KlippodUi.surfaceDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Crop short', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            'Dipotong: ${_fmt(relStart)} → ${_fmt(relEnd)}'
            '  ·  durasi short ${_fmt((relEnd - relStart).clamp(0, baseMs))}'
            '  ·  batas ${_fmt(baseMs)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(
            'Di sumber: ${_fmtDuration(absStart)} → ${_fmtDuration(absEnd)}',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Colors.white60),
          ),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: state.clipTitleCardEnabled,
            onChanged: (v) =>
                ref.read(clipFormProvider.notifier).setClipTitleCardEnabled(v),
            title: Text(
              'Title card',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            subtitle: Text(
              state.clipTitleCardEnabled
                  ? 'Tampil di video. Matikan untuk menghilangkan.'
                  : 'Sembunyi. Nyalakan kalau mau pakai judul.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Colors.white54),
            ),
          ),
          if (state.clipTitleCardEnabled) ...[
            const SizedBox(height: 4),
            TextField(
              controller: _titleCardController,
              onChanged: (v) =>
                  ref.read(clipFormProvider.notifier).setTitleCardText(v),
              decoration: const InputDecoration(
                hintText: 'Edit teks judul / hook',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              maxLines: 2,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final id in ClipTitleTemplateId.values)
                  ChoiceChip(
                    label: Text(clipTitleTemplateLabel(id)),
                    selected: state.clipTitleTemplateId == id,
                    onSelected: (_) => ref
                        .read(clipFormProvider.notifier)
                        .setClipTitleTemplateId(id),
                  ),
              ],
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: state.hideSubtitlesDuringTitle,
              onChanged: (v) => ref
                  .read(clipFormProvider.notifier)
                  .setHideSubtitlesDuringTitle(v),
              title: const Text('Sembunyikan subtitle saat title'),
            ),
            const SizedBox(height: 6),
            Text(
              'Geser title di preview untuk ubah posisi.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Colors.white60),
            ),
          ],
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: state.clipCtaEnabled,
            onChanged: (v) =>
                ref.read(clipFormProvider.notifier).setClipCtaEnabled(v),
            title: Text(
              'Kartu CTA (akhir klip)',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            subtitle: Text(
              'Tampil 2–3 dtk terakhir, tidak menambah durasi.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Colors.white54),
            ),
          ),
          if (state.clipCtaEnabled) ...[
            TextFormField(
              initialValue: state.clipCtaText,
              maxLength: kClipCtaMaxChars,
              onChanged: (v) =>
                  ref.read(clipFormProvider.notifier).setClipCtaText(v),
              decoration: const InputDecoration(
                hintText: 'Teks CTA (maks 60)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final s in ClipCtaStyle.values)
                  ChoiceChip(
                    label: Text(clipCtaStyleLabel(s)),
                    selected: state.clipCtaStyle == s,
                    onSelected: (_) => ref
                        .read(clipFormProvider.notifier)
                        .setClipCtaStyle(s),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Text('Zona aman platform', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          SafeZonePlatformPicker(
            value: state.safeZonePlatform,
            onChanged: (p) =>
                ref.read(clipFormProvider.notifier).setSafeZonePlatform(p),
          ),
          if (ref.read(clipFormProvider.notifier).overlaysInUnsafeZone()) ...[
            const SizedBox(height: 6),
            Text(
              'Title/CTA/subtitle di zona UI platform.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.orangeAccent,
                  ),
            ),
            TextButton(
              onPressed: () {
                ref.read(clipFormProvider.notifier).moveOverlaysToSafeZone();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Dipindah ke zona aman.')),
                );
              },
              child: const Text('Pindahkan ke zona aman'),
            ),
          ],
          const SizedBox(height: 10),
          FilledButton.tonal(
            onPressed: () {
              ref.read(clipFormProvider.notifier).applyStyleToAllClips();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Style diterapkan ke semua klip.'),
                ),
              );
            },
            child: const Text('Terapkan style ke semua klip'),
          ),
          const SizedBox(height: 10),
          Text(
            'Subtitle: geser di preview, atau buka Caption di bawah.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Colors.white60),
          ),
          SizedBox(height: 12 + bottomInset),
        ],
      ),
    );
  }

  Future<void> _openSceneEditorSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _BottomSheetModal(
        title: 'Timeline scene',
        child: Consumer(
          builder: (context, ref, _) {
            final state = ref.watch(clipFormProvider);
            final notifier = ref.read(clipFormProvider.notifier);
            final map = ClipTimelineMap(state.scenes);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Pisahkan bagian video, ubah urutan, atau tambahkan range lain dari source.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () {
                        final ok = notifier.splitSceneAtOutputPlayhead(
                          Duration(
                            milliseconds: (_relativePlaySeconds * 1000).round(),
                          ),
                        );
                        if (!ok) {
                          _showBrollError(
                            'Geser playhead ke bagian tengah scene.',
                          );
                        }
                      },
                      icon: const Icon(Icons.call_split_rounded),
                      label: const Text('Split di playhead'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _showAddSceneDialog,
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Tambah scene'),
                    ),
                    OutlinedButton.icon(
                      onPressed: state.scenes.length <= 1
                          ? null
                          : notifier.resetToOneScene,
                      icon: const Icon(Icons.restart_alt_rounded),
                      label: const Text('Reset'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < map.entries.length; i++)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      selected: _selectedSceneId == map.entries[i].scene.id,
                      onTap: () async {
                        final entry = map.entries[i];
                        _activeSceneId = entry.scene.id;
                        setState(() => _selectedSceneId = entry.scene.id);
                        await _controller?.seekTo(entry.scene.sourceStart);
                      },
                      leading: CircleAvatar(child: Text('${i + 1}')),
                      title: Text('Scene ${i + 1}'),
                      subtitle: Text(
                        '${_fmtDuration(map.entries[i].scene.sourceStart)} → '
                        '${_fmtDuration(map.entries[i].scene.sourceEnd)}'
                        '  ·  ${_fmtDuration(map.entries[i].duration)}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Geser ke kiri',
                            onPressed: i == 0
                                ? null
                                : () => notifier.reorderScene(i, i - 1),
                            icon: const Icon(Icons.arrow_upward_rounded),
                          ),
                          IconButton(
                            tooltip: 'Geser ke kanan',
                            onPressed: i == map.entries.length - 1
                                ? null
                                : () => notifier.reorderScene(i, i + 1),
                            icon: const Icon(Icons.arrow_downward_rounded),
                          ),
                          IconButton(
                            tooltip: 'Hapus scene',
                            onPressed: map.entries.length <= 1
                                ? null
                                : () => notifier.deleteScene(
                                    map.entries[i].scene.id,
                                  ),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              color: AppTheme.danger,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _showAddSceneDialog() async {
    final durationMs = math.max(1000.0, _durMs);
    final initialStart = _playMs.clamp(0.0, durationMs - 250);
    var values = RangeValues(
      initialStart,
      math.min(durationMs, initialStart + 5000),
    );
    final selected = await showDialog<RangeValues>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Tambah scene dari source'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${_fmt(values.start)} → ${_fmt(values.end)}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              RangeSlider(
                values: values,
                min: 0,
                max: durationMs,
                onChanged: (next) {
                  if (next.end - next.start < 250) return;
                  setDialogState(() => values = next);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, values),
              child: const Text('Tambah'),
            ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    final ok = ref
        .read(clipFormProvider.notifier)
        .addSceneSourceRange(
          Duration(milliseconds: selected.start.round()),
          Duration(milliseconds: selected.end.round()),
        );
    if (!ok) _showBrollError('Range scene tidak valid.');
  }

  Future<void> _openWatermarkSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      builder: (sheetContext) {
        return _BottomSheetModal(
          title: 'Watermark',
          child: Consumer(
            builder: (context, ref, _) {
              final liveState = ref.watch(clipFormProvider);
              final liveNotifier = ref.read(clipFormProvider.notifier);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Tambah logo atau teks di short ini, lalu Export ulang.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 14),
                  _buildBrandTools(liveState, liveNotifier),
                  const SizedBox(height: 18),
                  Text(
                    'Teks watermark',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _watermarkController,
                    onChanged: (v) {
                      liveNotifier.setOverlayText(v);
                      if (v.trim().isNotEmpty && !liveState.overlay.enabled) {
                        liveNotifier.updateOverlay(
                          liveState.overlay.copyWith(enabled: true),
                        );
                      }
                    },
                    decoration: const InputDecoration(
                      hintText: 'Contoh: @channel',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.of(sheetContext).pop();
                      await Future<void>.delayed(
                        const Duration(milliseconds: 160),
                      );
                      if (!mounted) return;
                      await _openBottomSheet(_Tab.title);
                    },
                    icon: const Icon(Icons.text_fields_rounded),
                    label: const Text('Style & posisi teks'),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _openBottomSheet(_Tab tab) async {
    if (_textMode && tab != _Tab.title) {
      setState(() => _textMode = false);
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      builder: (sheetContext) {
        return _BottomSheetModal(
          title: _tabTitle(tab),
          child: Consumer(
            builder: (context, ref, _) {
              final liveState = ref.watch(clipFormProvider);
              final liveNotifier = ref.read(clipFormProvider.notifier);
              final liveAi = ref.read(aiOrchestratorProvider);
              return switch (tab) {
                _Tab.frame => _buildCanvasTools(
                  liveState,
                  liveNotifier,
                  liveState.gamerLayout.mode == LayoutMode.gamerSplit ||
                      liveState.gamerLayout.mode == LayoutMode.dualSplit,
                ),
                _Tab.caption => _buildSubtitleTools(liveState, liveNotifier),
                _Tab.title => _buildTitleTools(
                  context,
                  liveState,
                  liveNotifier,
                ),
                _Tab.music => _buildMusicTools(liveState, liveNotifier),
                _Tab.focus => _buildFocusTools(liveState, liveNotifier),
                _Tab.clips => ClipModeSection(
                  state: liveState,
                  notifier: liveNotifier,
                  ai: liveAi,
                  pipeline: widget.pipeline,
                  onOpenSettings: widget.onOpenSettings,
                  onApplied: () async {
                    Navigator.of(sheetContext).pop();
                    await Future<void>.delayed(
                      const Duration(milliseconds: 180),
                    );
                    if (!mounted) return;
                    await _openBottomSheet(_Tab.export);
                  },
                ),
                _Tab.export => RenderQueueSection(
                  state: liveState,
                  notifier: liveNotifier,
                  pipeline: widget.pipeline,
                  onGenerateQueue: () async {
                    await widget.onGenerateQueue();
                    if (mounted) await _initVideo();
                  },
                  onPlayJob: _handlePlayJob,
                  onExportJob: _handleExportJob,
                  onShareJob: _handleShareJob,
                  onEditJob: widget.clipScoped ? null : _editRenderedJob,
                  onCaptionJob: _showTikTokCaption,
                ),
              };
            },
          ),
        );
      },
    );
  }

  String _tabTitle(_Tab tab) {
    return switch (tab) {
      _Tab.frame => 'Canvas',
      _Tab.caption => 'Caption',
      _Tab.title => 'Title',
      _Tab.music => 'Audio',
      _Tab.focus => 'Focus',
      _Tab.clips => 'Klip',
      _Tab.export => 'Render',
    };
  }

  Widget _buildSubtitleTools(ClipFormState state, ClipFormNotifier notifier) {
    final cues =
        state.transcriptCache[0]?.cues ??
        (state.segments.isNotEmpty
            ? state.transcriptCache[state.segments.first.index]?.cues
            : null) ??
        const <SubtitleCue>[];
    return EditorSubtitlePanel(
      include: state.includeSubtitles,
      style: state.subtitleStyle,
      styleLocked: state.captionStyleLocked,
      cues: cues,
      selectedIndex: _selectedSubtitleIndex,
      onWithoutSubtitle: () async {
        notifier.toggleSubtitles(false);
      },
      onPresetSelected: (id) async {
        if (!state.includeSubtitles) notifier.toggleSubtitles(true);
        notifier.applySubtitlePreset(id);
      },
      onCueSelected: (index) async {
        setState(() => _selectedSubtitleIndex = index);
        if (index < 0 || index >= cues.length) return;
        final targetMs = cues[index].start.inMilliseconds.toDouble();
        if (state.scenes.length > 1) {
          final map = ClipTimelineMap(state.scenes);
          final entry = map.entryAtOutput(
            Duration(milliseconds: targetMs.round()),
          );
          final source = map.sourceTimeAt(
            Duration(milliseconds: targetMs.round()),
          );
          if (entry != null && source != null) {
            _activeSceneId = entry.scene.id;
            await _controller?.seekTo(source);
          }
        } else {
          await _seek(targetMs);
        }
      },
      onCueTextChanged: notifier.updateDraftSubtitleCueText,
    );
  }

  Widget _buildCanvasTools(
    ClipFormState state,
    ClipFormNotifier notifier,
    bool isGamer,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Format', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _choice(
                '9:16',
                state.ratio == RatioOption.portrait916,
                () => notifier.setRatio(RatioOption.portrait916),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _choice(
                '16:9',
                state.ratio == RatioOption.letterboxLandscape,
                () => notifier.setRatio(RatioOption.letterboxLandscape),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _choice(
                'Rounded',
                state.ratio == RatioOption.rounded,
                () => notifier.setRatio(RatioOption.rounded),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text('Layout', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _choice(
                'Standard',
                state.gamerLayout.mode == LayoutMode.standard,
                () => notifier.setLayoutMode(LayoutMode.standard),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _choice(
                'Gamer',
                state.gamerLayout.mode == LayoutMode.gamerSplit,
                () => notifier.setLayoutMode(LayoutMode.gamerSplit),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _choice(
                'Dual',
                state.gamerLayout.mode == LayoutMode.dualSplit,
                () => notifier.setLayoutMode(LayoutMode.dualSplit),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Background fill', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _choice(
                'Black',
                state.gamerLayout.backgroundFill == BackgroundFill.black,
                () => notifier.setBackgroundFill(BackgroundFill.black),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _choice(
                'Blur',
                state.gamerLayout.backgroundFill == BackgroundFill.blur,
                () => notifier.setBackgroundFill(BackgroundFill.blur),
              ),
            ),
          ],
        ),
        if (state.gamerLayout.mode == LayoutMode.columnSplit) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: widget.onPickSecondaryVideo,
                  icon: const Icon(Icons.video_call_outlined),
                  label: Text(
                    state.secondaryLocalPath == null
                        ? 'Pilih video kanan'
                        : 'Ganti video kanan',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              if (state.secondaryLocalPath != null)
                OutlinedButton.icon(
                  onPressed: notifier.clearSecondaryLocalFile,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Hapus'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            state.secondaryLocalPath == null
                ? 'Kolom Duet butuh Video 2 di kolom kanan. Tanpa itu render pakai layout biasa.'
                : 'Video 2 dipakai di kolom kanan. Seam di tengah, subtitle satu di bawah.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Text(
            'Volume kiri (Video 1)',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Slider(
            value: state.gamerLayout.v1Volume,
            min: 0.0,
            max: 1.5,
            divisions: 15,
            label: state.gamerLayout.v1Volume.toStringAsFixed(1),
            onChanged: (v) =>
                notifier.setAudioVolumes(v, state.gamerLayout.v2Volume),
          ),
          Text(
            'Volume kanan (Video 2)',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Slider(
            value: state.gamerLayout.v2Volume,
            min: 0.0,
            max: 1.5,
            divisions: 15,
            label: state.gamerLayout.v2Volume.toStringAsFixed(1),
            onChanged: (v) =>
                notifier.setAudioVolumes(state.gamerLayout.v1Volume, v),
          ),
        ],
        if (isGamer) ...[
          if (state.gamerLayout.mode == LayoutMode.dualSplit) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: widget.onPickSecondaryVideo,
                    icon: const Icon(Icons.video_call_outlined),
                    label: Text(
                      state.secondaryLocalPath == null
                          ? 'Pilih video bawah'
                          : 'Ganti video bawah',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                if (state.secondaryLocalPath != null)
                  OutlinedButton.icon(
                    onPressed: notifier.clearSecondaryLocalFile,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Hapus'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              state.secondaryLocalPath == null
                  ? 'Dual split membutuhkan video kedua untuk panel bawah.'
                  : 'Video kedua sudah dipakai untuk panel bawah.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 10),
          Text(
            state.gamerLayout.mode == LayoutMode.dualSplit
                ? 'Proporsi panel atas/bawah'
                : 'Posisi split',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Slider(
            value: state.gamerLayout.splitFraction,
            min: 0.25,
            max: 0.75,
            onChanged: (value) =>
                notifier.setGamerFaceRect(splitFraction: value),
          ),
          if (state.gamerLayout.mode == LayoutMode.dualSplit) ...[
            const SizedBox(height: 10),
            Text(
              'Volume V1 (atas)',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Slider(
              value: state.gamerLayout.v1Volume,
              min: 0.0,
              max: 1.5,
              divisions: 15,
              label: state.gamerLayout.v1Volume.toStringAsFixed(1),
              onChanged: (v) =>
                  notifier.setAudioVolumes(v, state.gamerLayout.v2Volume),
            ),
            Text(
              'Volume V2 (bawah)',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Slider(
              value: state.gamerLayout.v2Volume,
              min: 0.0,
              max: 1.5,
              divisions: 15,
              label: state.gamerLayout.v2Volume.toStringAsFixed(1),
              onChanged: (v) =>
                  notifier.setAudioVolumes(state.gamerLayout.v1Volume, v),
            ),
          ],
        ],
        const SizedBox(height: 20),
        Text('Focus & efek', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        _buildFocusTools(state, notifier),
      ],
    );
  }

  Widget _buildTitleTools(
    BuildContext context,
    ClipFormState state,
    ClipFormNotifier notifier,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Title card', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        SwitchListTile.adaptive(
          value: state.clipTitleCardEnabled,
          onChanged: notifier.setClipTitleCardEnabled,
          contentPadding: EdgeInsets.zero,
          title: Text(
            'Tampilkan title',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          subtitle: Text(
            state.clipTitleCardEnabled
                ? 'Matikan untuk menghilangkan dari video.'
                : 'Mati — title tidak di-render.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Colors.white54),
          ),
        ),
        if (state.clipTitleCardEnabled) ...[
          TextField(
            controller: _titleCardController,
            onChanged: notifier.setTitleCardText,
            decoration: const InputDecoration(
              hintText: 'Teks judul / hook',
              border: OutlineInputBorder(),
            ),
            maxLines: 2,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final id in ClipTitleTemplateId.values)
                ChoiceChip(
                  label: Text(clipTitleTemplateLabel(id)),
                  selected: state.clipTitleTemplateId == id,
                  onSelected: (_) => notifier.setClipTitleTemplateId(id),
                ),
            ],
          ),
        ],
        SwitchListTile.adaptive(
          value: state.titleIntroTts,
          onChanged: notifier.setTitleIntroTts,
          contentPadding: EdgeInsets.zero,
          title: Text(
            'Title + TTS intro',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Watermark & teks',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        _buildBrandTools(state, notifier),
        const SizedBox(height: 20),
        _buildTextTools(context, state, notifier),
      ],
    );
  }

  Future<void> _pickBgmFromLibrary() async {
    final chosen = await showModalBottomSheet<BgmLibraryTrack>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  'Pustaka musik',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
              for (final track in kBundledBgmTracks)
                ListTile(
                  leading: const Icon(Icons.library_music_rounded),
                  title: Text(track.title),
                  subtitle: Text(track.artist),
                  onTap: () => Navigator.pop(ctx, track),
                ),
            ],
          ),
        );
      },
    );
    if (chosen == null || !mounted) return;
    try {
      final file = await materializeBgmAsset(chosen);
      final info = await widget.pipeline.probeLocalFile(file);
      ref.read(clipFormProvider.notifier).setBgmTrack(
        BgmTrackSettings(
          path: file.path,
          name: chosen.title,
          durationSec: info.duration.inMilliseconds / 1000.0,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memuat pustaka: $e')),
      );
    }
  }

  Widget _buildMusicTools(ClipFormState state, ClipFormNotifier notifier) {
    final track = state.bgmTrack;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Background music',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _pickBgm,
                icon: const Icon(Icons.audio_file_outlined),
                label: Text(track == null ? 'Pilih audio' : 'Ganti audio'),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _pickBgmFromLibrary,
              icon: const Icon(Icons.library_music_outlined),
              label: const Text('Pustaka'),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: track == null ? null : notifier.clearBgmTrack,
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Hapus'),
            ),
          ],
        ),
        if (track != null) ...[
          const SizedBox(height: 8),
          Text(
            track.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Text('BGM volume', style: Theme.of(context).textTheme.bodySmall),
          Slider(
            value: track.volume,
            min: 0,
            max: 1.2,
            divisions: 12,
            label: track.volume.toStringAsFixed(1),
            onChanged: notifier.setBgmVolume,
          ),
        ],
        const SizedBox(height: 16),
        Text('Voice volume', style: Theme.of(context).textTheme.bodySmall),
        Slider(
          value: state.voiceVolume,
          min: 0,
          max: 2,
          divisions: 20,
          label: state.voiceVolume.toStringAsFixed(1),
          onChanged: notifier.setVoiceVolume,
        ),
      ],
    );
  }

  Widget _buildFocusTools(ClipFormState state, ClipFormNotifier notifier) {
    final focusAvailable =
        state.gamerLayout.mode == LayoutMode.standard &&
        state.ratio == RatioOption.portrait916;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile.adaptive(
          value: state.gamerLayout.autoFocusEnabled,
          onChanged: focusAvailable ? _onAutoFocusChanged : null,
          contentPadding: EdgeInsets.zero,
          title: Text(
            'Auto Face Focus',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          subtitle: Text(
            _autoFocusRamBlocked
                ? 'RAM rendah — tidak disarankan (risiko crash).'
                : 'Ikuti wajah. Mode 2 speaker mengunci kiri/kanan, tidak di tengah.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: _autoFocusRamBlocked ? const Color(0xFFFFB74D) : null,
            ),
          ),
        ),
        if (state.gamerLayout.autoFocusEnabled && focusAvailable)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<AutoFaceFocusMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: AutoFaceFocusMode.speakerAuto,
                      label: Text('Speaker'),
                    ),
                    ButtonSegment(
                      value: AutoFaceFocusMode.twoSpeakerLock,
                      label: Text('2 speaker'),
                    ),
                    ButtonSegment(
                      value: AutoFaceFocusMode.activeSpeaker,
                      label: Text('Pembicara'),
                    ),
                  ],
                  selected: {state.gamerLayout.autoFaceFocusMode},
                  onSelectionChanged: (s) {
                    if (s.isNotEmpty) notifier.setAutoFaceFocusMode(s.first);
                  },
                ),
                if (state.gamerLayout.autoFaceFocusMode ==
                    AutoFaceFocusMode.activeSpeaker)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Ikuti pembicara: kamera pindah ke orang yang sedang '
                      'bicara. Kalau wajah/suara kurang jelas, otomatis '
                      'kembali ke fokus wajah biasa.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        SwitchListTile.adaptive(
          value: state.emphasisZoom,
          onChanged: notifier.setEmphasisZoom,
          contentPadding: EdgeInsets.zero,
          title: Text(
            'Emphasis zoom',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        SwitchListTile.adaptive(
          value: state.sfxEnabled,
          onChanged: notifier.setSfxEnabled,
          contentPadding: EdgeInsets.zero,
          title: Text(
            'Pakai SFX',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
      ],
    );
  }

  Widget _buildTextTools(
    BuildContext context,
    ClipFormState state,
    ClipFormNotifier notifier,
  ) {
    final template = overlayTextTemplateSpec(state.overlay.textTemplate);
    final sourceDuration =
        state.sourceInfo?.duration ?? const Duration(seconds: 1);
    final currentStart = state.overlay.textStart ?? Duration.zero;
    final currentEnd = state.overlay.textEnd ?? sourceDuration;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      template.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      state.overlay.text?.trim().isNotEmpty == true
                          ? state.overlay.text!
                          : template.sample,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: () => _openTextTemplatePicker(context),
                child: const Text('Ganti'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Timeline text',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const Spacer(),
                  Switch(
                    value: state.overlay.textShowFullDuration,
                    onChanged: (value) =>
                        notifier.setOverlayTextTiming(showFullDuration: value),
                  ),
                ],
              ),
              Text(
                state.overlay.textShowFullDuration
                    ? 'Tampil penuh sepanjang video'
                    : 'Tampil ${_fmtDuration(currentStart)} - ${_fmtDuration(currentEnd)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (!state.overlay.textShowFullDuration) ...[
                const SizedBox(height: 12),
                RangeSlider(
                  values: RangeValues(
                    currentStart.inMilliseconds
                        .clamp(0, sourceDuration.inMilliseconds)
                        .toDouble(),
                    currentEnd.inMilliseconds
                        .clamp(0, sourceDuration.inMilliseconds)
                        .toDouble(),
                  ),
                  min: 0,
                  max: sourceDuration.inMilliseconds.toDouble().clamp(
                    1,
                    double.infinity,
                  ),
                  labels: RangeLabels(
                    _fmtDuration(currentStart),
                    _fmtDuration(currentEnd),
                  ),
                  onChanged: (values) {
                    notifier.setOverlayTextTiming(
                      showFullDuration: false,
                      start: Duration(milliseconds: values.start.round()),
                      end: Duration(milliseconds: values.end.round()),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text('Teks custom', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        TextField(
          controller: _watermarkController,
          onChanged: notifier.setOverlayText,
          decoration: const InputDecoration(
            hintText: 'Masukkan caption / hook',
          ),
        ),
        const SizedBox(height: 12),
        Text('Teks opacity', style: Theme.of(context).textTheme.bodySmall),
        Slider(
          value: state.overlay.textOpacity,
          min: 0,
          max: 1,
          onChanged: notifier.setOverlayTextOpacity,
        ),
      ],
    );
  }

  Widget _buildLogoTimingCard(ClipFormState state, ClipFormNotifier notifier) {
    final sourceDuration =
        state.sourceInfo?.duration ?? const Duration(seconds: 1);
    final maxMs = math.max(1, sourceDuration.inMilliseconds).toDouble();
    final currentStart = state.overlay.logoStart ?? Duration.zero;
    final currentEnd = state.overlay.logoEnd ?? sourceDuration;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Timeline logo',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Spacer(),
              Switch(
                value: state.overlay.logoShowFullDuration,
                onChanged: (value) =>
                    notifier.setOverlayLogoTiming(showFullDuration: value),
              ),
            ],
          ),
          Text(
            state.overlay.logoShowFullDuration
                ? 'Tampil penuh sepanjang video'
                : 'Tampil ${_fmtDuration(currentStart)} - ${_fmtDuration(currentEnd)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (!state.overlay.logoShowFullDuration) ...[
            const SizedBox(height: 12),
            RangeSlider(
              values: RangeValues(
                currentStart.inMilliseconds
                    .clamp(0, sourceDuration.inMilliseconds)
                    .toDouble(),
                currentEnd.inMilliseconds
                    .clamp(0, sourceDuration.inMilliseconds)
                    .toDouble(),
              ),
              min: 0,
              max: maxMs,
              labels: RangeLabels(
                _fmtDuration(currentStart),
                _fmtDuration(currentEnd),
              ),
              onChanged: (values) {
                notifier.setOverlayLogoTiming(
                  showFullDuration: false,
                  start: Duration(milliseconds: values.start.round()),
                  end: Duration(milliseconds: values.end.round()),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBrandTools(ClipFormState state, ClipFormNotifier notifier) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Foto', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () {
                  notifier.setOverlayEnabled(true);
                  widget.onPickOverlayImage();
                },
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(
                  state.overlay.imagePath == null
                      ? 'Tambah foto'
                      : 'Ganti foto',
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: state.overlay.imagePath == null
                    ? null
                    : notifier.clearOverlayImage,
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Hapus foto'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          state.overlay.imagePath == null
              ? 'Tambahkan foto untuk overlay.'
              : 'Foto sudah dipilih dan bisa digeser langsung di canvas.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Text('Logo opacity', style: Theme.of(context).textTheme.bodySmall),
        Slider(
          value: state.overlay.imageOpacity,
          min: 0,
          max: 1,
          onChanged: notifier.setOverlayImageOpacity,
        ),
        const SizedBox(height: 12),
        _buildLogoTimingCard(state, notifier),
        const SizedBox(height: 16),
        Text('PIP', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Gambar atau video kecil di pojok kanan bawah.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _pickPipMedia,
                icon: const Icon(Icons.picture_in_picture_alt_outlined),
                label: Text(
                  state.overlay.pipPath == null ? 'Tambah PIP' : 'Ganti PIP',
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: state.overlay.pipPath == null
                    ? null
                    : () => notifier.setPipOverlay(clear: true),
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Hapus'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _pickPipMedia() async {
    final result = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['mp4', 'mov', 'jpg', 'jpeg', 'png', 'webp'],
      ),
    );
    final path = result?.files.single.path;
    if (path == null || path.isEmpty) return;
    final cached = await widget.pipeline.cachePickedFile(result!.files.single);
    final lower = cached.path.toLowerCase();
    final isVideo = lower.endsWith('.mp4') || lower.endsWith('.mov');
    ref
        .read(clipFormProvider.notifier)
        .setPipOverlay(path: cached.path, isVideo: isVideo);
  }

  Future<void> _openTextTemplatePicker(BuildContext context) async {
    final initialText = ref.read(clipFormProvider).overlay.text ?? '';
    final controller = TextEditingController(text: initialText);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      builder: (sheetContext) {
        return _BottomSheetModal(
          title: 'Add Text',
          maxHeightFactor: 0.62,
          child: Consumer(
            builder: (context, ref, _) {
              final state = ref.watch(clipFormProvider);
              final notifier = ref.read(clipFormProvider.notifier);
              final currentText = controller.text.trim().isEmpty
                  ? null
                  : controller.text.trim();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: controller,
                    onChanged: notifier.setOverlayText,
                    decoration: const InputDecoration(
                      hintText: 'Enter text',
                      suffixIcon: Icon(Icons.open_in_full_rounded),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Templates',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: kOverlayTextTemplateSpecs.length,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 1.05,
                        ),
                    itemBuilder: (context, index) {
                      final item = kOverlayTextTemplateSpecs[index];
                      return _TextTemplateCard(
                        spec: item,
                        selected: state.overlay.textTemplate == item.id,
                        previewText: currentText ?? item.sample,
                        onTap: () {
                          notifier.setOverlayTextTemplate(item.id);
                          if (currentText == null) {
                            notifier.setOverlayText(item.sample);
                            controller.text = item.sample;
                            controller.selection = TextSelection.collapsed(
                              offset: controller.text.length,
                            );
                          }
                        },
                      );
                    },
                  ),
                ],
              );
            },
          ),
        );
      },
    );
    controller.dispose();
  }

  VideoPlayerController get _activeController {
    return _previewTarget == _PreviewTarget.secondary &&
            _secondaryController != null
        ? _secondaryController!
        : _controller!;
  }

  VideoPlayerController? get _activeControllerOrNull {
    if (_previewTarget == _PreviewTarget.secondary) {
      return _secondaryController ?? _controller;
    }
    return _controller;
  }

  Future<void> _selectPreviewTarget(_PreviewTarget target) async {
    if (target == _PreviewTarget.secondary && _secondaryController == null) {
      return;
    }
    final previous = _activeControllerOrNull;
    final wasPlaying = previous?.value.isPlaying ?? false;
    final position = previous?.value.position ?? Duration.zero;
    await previous?.pause();
    setState(() => _previewTarget = target);
    final next = _activeControllerOrNull;
    await next?.seekTo(position);
    if (wasPlaying) {
      await next?.play();
    }
    _onTick();
  }

  Widget _videoSurface(
    Size size, {
    bool useSecondary = false,
    BoxFit fit = BoxFit.cover,
  }) {
    final controller = useSecondary ? _secondaryController : _controller;
    if (controller == null) return const SizedBox.shrink();
    final videoSize = controller.value.size;
    return SizedBox(
      width: size.width,
      height: size.height,
      child: FittedBox(
        fit: fit,
        child: SizedBox(
          width: videoSize.width,
          height: videoSize.height,
          child: VideoPlayer(controller),
        ),
      ),
    );
  }

  Widget _blurBg(Size size, {bool useSecondary = false}) {
    // Warna gelap polos — tidak pakai VideoPlayer kedua atau Opacity (keduanya berat di GPU/saveLayer).
    // Preview hanya untuk atur posisi; efek blur sesungguhnya ada di hasil render FFmpeg.
    return const ColoredBox(color: Color(0xFF080E18));
  }

  Widget _standardLayer(Size box, ClipFormState state) {
    final scale = state.gamerLayout.gameScale;
    final dx = state.gamerLayout.gameOffsetX * box.width;
    final dy = state.gamerLayout.gameOffsetY * box.height;
    final isBlur = state.gamerLayout.backgroundFill == BackgroundFill.blur;
    // Podcast Side = contain×zoom (desktop), bukan cover full-bleed.
    final podcastSide = state.gamerLayout.sideShade != null;
    final videoFit = podcastSide ? BoxFit.contain : BoxFit.cover;
    return GestureDetector(
      onDoubleTap: _resetGameView,
      onScaleStart: (_) => _pinchBaseScene = scale,
      onScaleUpdate: (details) {
        if (details.scale != 1) {
          _setGameScale((_pinchBaseScene * details.scale).clamp(0.3, 6.0), box);
        }
        if (details.focalPointDelta != Offset.zero) {
          _panGame(details.focalPointDelta, box);
        }
      },
      child: ClipRect(
        child: SizedBox(
          width: box.width,
          height: box.height,
          child: Stack(
            children: [
              const Positioned.fill(child: ColoredBox(color: Colors.black)),
              if (isBlur) Positioned.fill(child: _blurBg(box)),
              Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..translateByDouble(dx, dy, 0.0, 1.0)
                  ..scaleByDouble(scale, scale, scale, 1.0),
                child: _videoSurface(box, fit: videoFit),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _columnLayer(Size box, ClipFormState state) {
    final half = Size(box.width / 2, box.height);
    final hasRight = _secondaryController != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        Row(
          children: [
            Expanded(child: ClipRect(child: _videoSurface(half))),
            Expanded(
              child: ClipRect(
                child: hasRight
                    ? _videoSurface(half, useSecondary: true)
                    : const ColoredBox(
                        color: Color(0xFF121826),
                        child: Center(
                          child: Text(
                            'Video 2',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ),
        Positioned(
          top: 0,
          bottom: 0,
          left: box.width / 2 - 1,
          width: 2,
          child: const IgnorePointer(child: ColoredBox(color: Colors.white)),
        ),
      ],
    );
  }

  Widget _gamerLayer(Size box, ClipFormState state) {
    final split = state.gamerLayout.splitFraction.clamp(0.2, 0.8);
    final faceHeight = box.height * split;
    final gameHeight = box.height - faceHeight;
    final faceSize = Size(box.width, faceHeight);
    final gameSize = Size(box.width, gameHeight);
    final faceScale = state.gamerLayout.faceScale;
    final gameScale = state.gamerLayout.gameScale;
    final faceDx = state.gamerLayout.faceX * faceSize.width;
    final faceDy = state.gamerLayout.faceY * faceSize.height;
    final gameDx = state.gamerLayout.gameOffsetX * gameSize.width;
    final gameDy = state.gamerLayout.gameOffsetY * gameSize.height;
    final topFlex = (split * 1000).round().clamp(1, 999);
    final bottomFlex = (1000 - topFlex).clamp(1, 999);
    final isBlur = state.gamerLayout.backgroundFill == BackgroundFill.blur;
    final useSecondaryBottom =
        state.gamerLayout.mode == LayoutMode.dualSplit &&
        _secondaryController != null;

    return Column(
      children: [
        Expanded(
          flex: topFlex,
          child: RepaintBoundary(
            child: GestureDetector(
              onDoubleTap: _resetFaceView,
              onScaleStart: (_) => _pinchBaseFace = faceScale,
              onScaleUpdate: (details) {
                if (details.scale != 1) {
                  _setFaceScale(
                    (_pinchBaseFace * details.scale).clamp(0.3, 6.0),
                    faceSize,
                  );
                }
                if (details.focalPointDelta != Offset.zero) {
                  _panFace(details.focalPointDelta, faceSize);
                }
              },
              child: ClipRect(
                child: SizedBox(
                  width: faceSize.width,
                  height: faceSize.height,
                  child: Stack(
                    children: [
                      if (isBlur) Positioned.fill(child: _blurBg(faceSize)),
                      Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..translateByDouble(faceDx, faceDy, 0.0, 1.0)
                          ..scaleByDouble(faceScale, faceScale, faceScale, 1.0),
                        child: _videoSurface(faceSize),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          flex: bottomFlex,
          child: RepaintBoundary(
            child: GestureDetector(
              onDoubleTap: _resetGameView,
              onScaleStart: (_) => _pinchBaseScene = gameScale,
              onScaleUpdate: (details) {
                if (details.scale != 1) {
                  _setGameScale(
                    (_pinchBaseScene * details.scale).clamp(0.3, 6.0),
                    gameSize,
                  );
                }
                if (details.focalPointDelta != Offset.zero) {
                  _panGame(details.focalPointDelta, gameSize);
                }
              },
              child: ClipRect(
                child: SizedBox(
                  width: gameSize.width,
                  height: gameSize.height,
                  child: Stack(
                    children: [
                      if (isBlur)
                        Positioned.fill(
                          child: _blurBg(
                            gameSize,
                            useSecondary: useSecondaryBottom,
                          ),
                        ),
                      Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..translateByDouble(gameDx, gameDy, 0.0, 1.0)
                          ..scaleByDouble(gameScale, gameScale, gameScale, 1.0),
                        child: _videoSurface(
                          gameSize,
                          useSecondary: useSecondaryBottom,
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

  void _panGame(Offset delta, Size size) {
    final state = ref.read(clipFormProvider);
    final nextX = state.gamerLayout.gameOffsetX + delta.dx / size.width;
    final nextY = state.gamerLayout.gameOffsetY + delta.dy / size.height;
    final clamped = _clampOffsets(
      area: size,
      scale: state.gamerLayout.gameScale,
      rawX: nextX,
      rawY: nextY,
    );
    ref
        .read(clipFormProvider.notifier)
        .setGamerFaceRect(gameOffsetX: clamped.$1, gameOffsetY: clamped.$2);
  }

  void _panFace(Offset delta, Size size) {
    final state = ref.read(clipFormProvider);
    final nextX = state.gamerLayout.faceX + delta.dx / size.width;
    final nextY = state.gamerLayout.faceY + delta.dy / size.height;
    final clamped = _clampOffsets(
      area: size,
      scale: state.gamerLayout.faceScale,
      rawX: nextX,
      rawY: nextY,
    );
    ref
        .read(clipFormProvider.notifier)
        .setGamerFaceRect(x: clamped.$1, y: clamped.$2);
  }

  void _setGameScale(double scale, Size size) {
    final state = ref.read(clipFormProvider);
    final clamped = _clampOffsets(
      area: size,
      scale: scale,
      rawX: state.gamerLayout.gameOffsetX,
      rawY: state.gamerLayout.gameOffsetY,
    );
    ref
        .read(clipFormProvider.notifier)
        .setGamerFaceRect(
          gameScale: scale,
          gameOffsetX: clamped.$1,
          gameOffsetY: clamped.$2,
        );
  }

  void _setFaceScale(double scale, Size size) {
    final state = ref.read(clipFormProvider);
    final clamped = _clampOffsets(
      area: size,
      scale: scale,
      rawX: state.gamerLayout.faceX,
      rawY: state.gamerLayout.faceY,
    );
    ref
        .read(clipFormProvider.notifier)
        .setGamerFaceRect(faceScale: scale, x: clamped.$1, y: clamped.$2);
  }

  (double, double) _clampOffsets({
    required Size area,
    required double scale,
    required double rawX,
    required double rawY,
  }) {
    final info = ref.read(clipFormProvider).sourceInfo;
    if (info == null || area.width <= 0 || area.height <= 0) {
      return (rawX.clamp(-1.0, 1.0), rawY.clamp(-1.0, 1.0));
    }
    final cover = _coverScale(
      srcW: info.width.toDouble(),
      srcH: info.height.toDouble(),
      dstW: area.width,
      dstH: area.height,
    );
    final scaledW = info.width * cover * scale;
    final scaledH = info.height * cover * scale;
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

  void _resetGameView() {
    ref
        .read(clipFormProvider.notifier)
        .setGamerFaceRect(gameScale: 1.0, gameOffsetX: 0.0, gameOffsetY: 0.0);
  }

  void _resetFaceView() {
    ref
        .read(clipFormProvider.notifier)
        .setGamerFaceRect(faceScale: 1.0, x: 0.0, y: 0.0);
  }

  void _moveLogo(Offset delta, Size size) {
    final state = ref.read(clipFormProvider);
    ref
        .read(clipFormProvider.notifier)
        .setOverlayPos(
          (state.overlay.posX + delta.dx / size.width).clamp(0.0, 1.0),
          (state.overlay.posY + delta.dy / size.height).clamp(0.0, 1.0),
        );
  }

  void _moveText(Offset delta, Size size) {
    final state = ref.read(clipFormProvider);
    ref
        .read(clipFormProvider.notifier)
        .setOverlayTextPos(
          (state.overlay.textPosX + delta.dx / size.width).clamp(0.0, 1.0),
          (state.overlay.textPosY + delta.dy / size.height).clamp(0.0, 1.0),
        );
  }

  void _moveSubtitle(Offset delta, Size size) {
    final state = ref.read(clipFormProvider);
    final style = state.subtitleStyle;
    final boxH = (size.height * kSubtitleBoxFrac).clamp(24.0, size.height / 2);
    final currentCenter =
        normalizeSubtitleOffset(style.verticalOffset) * size.height;
    final nextCenter = (currentCenter + delta.dy).clamp(
      boxH / 2,
      size.height - boxH / 2,
    );
    ref
        .read(clipFormProvider.notifier)
        .setSubtitleStyle(
          style.copyWith(
            verticalOffset: (nextCenter / size.height).clamp(
              kSubtitleBoxFrac / 2,
              1 - kSubtitleBoxFrac / 2,
            ),
          ),
        );
  }

  void _resizeLogo(double delta, Size size) {
    final state = ref.read(clipFormProvider);
    final next =
        ((state.overlay.width * size.width + delta).clamp(
          40.0,
          size.width * 0.95,
        )) /
        size.width;
    ref.read(clipFormProvider.notifier).setOverlayWidth(next);
  }

  void _resizeText(double delta, Size size) {
    final state = ref.read(clipFormProvider);
    final next =
        ((state.overlay.textWidth * size.width + (delta * 1.8)).clamp(
          28.0,
          size.width * 0.95,
        )) /
        size.width;
    ref.read(clipFormProvider.notifier).setOverlayTextWidth(next);
  }

  String _sampleTitleCardText(ClipFormState state) {
    for (final seg in state.segments) {
      final caption = seg.caption?.trim();
      if (caption != null && caption.isNotEmpty) return caption;
    }
    return 'Judul hook AI';
  }

  void _moveTitleCard(Offset delta, Size size) {
    final state = ref.read(clipFormProvider);
    ref
        .read(clipFormProvider.notifier)
        .setClipTitleCardLayout(
          posX: (state.clipTitleCardPosX + delta.dx / size.width).clamp(
            0.0,
            1.0,
          ),
          posY: (state.clipTitleCardPosY + delta.dy / size.height).clamp(
            0.0,
            1.0,
          ),
        );
  }

  void _resizeTitleCard(double delta, Size size) {
    final state = ref.read(clipFormProvider);
    final next =
        ((state.clipTitleCardWidth * size.width + (delta * 1.8)).clamp(
          28.0,
          size.width * 0.95,
        )) /
        size.width;
    ref.read(clipFormProvider.notifier).setClipTitleCardLayout(width: next);
  }

  Widget _choice(String label, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.accentSoft
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? AppTheme.accent.withValues(alpha: 0.35)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Center(
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }

  String _fmt(double ms) {
    final duration = Duration(milliseconds: ms.round());
    return _fmtDuration(duration);
  }

  String _fmtDuration(Duration value) {
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }
}

class _TextTemplateCard extends StatelessWidget {
  final OverlayTextTemplateSpec spec;
  final bool selected;
  final String previewText;
  final VoidCallback onTap;

  const _TextTemplateCard({
    required this.spec,
    required this.selected,
    required this.previewText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final display = spec.uppercase ? previewText.toUpperCase() : previewText;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: Ink(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: selected
                ? AppTheme.accent.withValues(alpha: 0.45)
                : Colors.white.withValues(alpha: 0.08),
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF202226),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: _AnimatedTemplatePreview(spec: spec, text: display),
              ),
            ),
            const SizedBox(height: 10),
            Text(spec.title, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

class _AnimatedTemplatePreview extends StatefulWidget {
  final OverlayTextTemplateSpec spec;
  final String text;

  const _AnimatedTemplatePreview({required this.spec, required this.text});

  @override
  State<_AnimatedTemplatePreview> createState() =>
      _AnimatedTemplatePreviewState();
}

class _AnimatedTemplatePreviewState extends State<_AnimatedTemplatePreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: false);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(_controller.value);
        final opacity = switch (widget.spec.animation) {
          OverlayTextAnimation.none => 1.0,
          OverlayTextAnimation.fadeIn => 0.45 + (0.55 * t),
          OverlayTextAnimation.popIn => 0.85 + (0.15 * t),
          OverlayTextAnimation.slideUp => 0.55 + (0.45 * t),
        };
        final scale = switch (widget.spec.animation) {
          OverlayTextAnimation.none => 1.0,
          OverlayTextAnimation.fadeIn => 1.0,
          OverlayTextAnimation.popIn => 0.9 + (0.1 * t),
          OverlayTextAnimation.slideUp => 1.0,
        };
        final offsetY = switch (widget.spec.animation) {
          OverlayTextAnimation.none => 0.0,
          OverlayTextAnimation.fadeIn => 0.0,
          OverlayTextAnimation.popIn => 0.0,
          OverlayTextAnimation.slideUp => (1 - t) * 10,
        };

        return Stack(
          children: [
            if (widget.spec.id == OverlayTextTemplate.glowFocus)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      colors: [
                        widget.spec.strokeColor.withValues(
                          alpha: 0.26 * opacity,
                        ),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            if (widget.spec.id == OverlayTextTemplate.lowerThird)
              Positioned(
                left: 14,
                top: 18,
                bottom: 18,
                child: Container(
                  width: 4,
                  decoration: BoxDecoration(
                    color: widget.spec.backgroundColor,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            Center(
              child: Transform.translate(
                offset: Offset(0, offsetY),
                child: Transform.scale(
                  scale: scale,
                  child: Opacity(
                    opacity: opacity,
                    child: _TemplatePreviewLabel(
                      spec: widget.spec,
                      text: widget.text,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _TemplatePreviewLabel extends StatelessWidget {
  final OverlayTextTemplateSpec spec;
  final String text;

  const _TemplatePreviewLabel({required this.spec, required this.text});

  @override
  Widget build(BuildContext context) {
    final shadow = spec.useGlow
        ? [
            Shadow(
              color: spec.strokeColor.withValues(alpha: 0.9),
              blurRadius: 14,
            ),
          ]
        : null;

    final content = Text(
      text,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: spec.textColor,
        fontWeight: FontWeight.w800,
        height: 0.98,
        shadows: shadow,
      ),
    );

    switch (spec.id) {
      case OverlayTextTemplate.defaultCaption:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: spec.backgroundColor,
            borderRadius: BorderRadius.circular(6),
          ),
          child: content,
        );
      case OverlayTextTemplate.hookBold:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: text
              .split('\n')
              .take(3)
              .map(
                (line) => Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  color: spec.backgroundColor,
                  child: Text(
                    line,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: spec.textColor,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              )
              .toList(),
        );
      case OverlayTextTemplate.cleanMinimal:
        return content;
      case OverlayTextTemplate.quoteCard:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: spec.backgroundColor,
            borderRadius: BorderRadius.circular(10),
          ),
          child: content,
        );
      case OverlayTextTemplate.glowFocus:
        return content;
      case OverlayTextTemplate.lowerThird:
        return Padding(
          padding: const EdgeInsets.only(left: 18),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF161616),
                  fontWeight: FontWeight.w900,
                  height: 0.98,
                ),
              ),
            ),
          ),
        );
    }
  }
}

class _BottomSheetModal extends StatelessWidget {
  final String title;
  final Widget child;
  final double maxHeightFactor;

  const _BottomSheetModal({
    required this.title,
    required this.child,
    this.maxHeightFactor = 1,
  });

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottomSafe = math.max(media.padding.bottom, media.viewPadding.bottom);
    final keyboardInset = media.viewInsets.bottom;
    final bottomSpacing = keyboardInset > 0 ? keyboardInset : 0.0;
    final maxHeight =
        (media.size.height - media.padding.top - 16 - bottomSafe) *
        maxHeightFactor;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: bottomSpacing),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          color: Colors.transparent,
          child: Container(
            constraints: BoxConstraints(maxHeight: maxHeight),
            decoration: BoxDecoration(
              color: AppTheme.surfaceHigh.withValues(alpha: 0.985),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              border: Border.all(color: AppTheme.stroke),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.34),
                  blurRadius: 32,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 6, 16, 24 + bottomSafe),
                    child: child,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
