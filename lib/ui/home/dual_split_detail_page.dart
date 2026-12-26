import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/video_playback_gate.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/detail/output_option_sheets.dart';
import 'package:klippod/ui/home/one_click_process_page.dart';
import 'package:klippod/ui/watermark/watermark_editor_page.dart';

/// Detail Cam: preview atas–bawah, rentang manual, opsi ringkas.
class DualSplitDetailPage extends ConsumerStatefulWidget {
  final VideoPipeline pipeline;
  final VoidCallback onPickVideo;
  final VoidCallback onPickSecondaryVideo;
  final VoidCallback onOpenSettings;
  final VoidCallback onPickOverlayImage;
  final Future<void> Function() onGenerateQueue;
  final VoidCallback? onOpenRenderResults;

  const DualSplitDetailPage({
    super.key,
    required this.pipeline,
    required this.onPickVideo,
    required this.onPickSecondaryVideo,
    required this.onOpenSettings,
    required this.onPickOverlayImage,
    required this.onGenerateQueue,
    this.onOpenRenderResults,
  });

  @override
  ConsumerState<DualSplitDetailPage> createState() => _DualSplitDetailPageState();
}

class _DualSplitDetailPageState extends ConsumerState<DualSplitDetailPage> {
  VideoPlayerController? _top;
  VideoPlayerController? _bottom;
  String? _topPath;
  String? _bottomPath;
  int _active = 0;
  bool _playing = false;
  double _pinchTop = 1;
  double _pinchBottom = 1;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    VideoPlaybackGate.instance.register(this, _releasePlayers);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final notifier = ref.read(clipFormProvider.notifier);
      final state = ref.read(clipFormProvider);
      if (state.mode != ClipMode.manual) notifier.setMode(ClipMode.manual);
      if (state.layoutTemplate != ClipLayoutTemplate.none) {
        notifier.setLayoutTemplate(ClipLayoutTemplate.none);
      }
      notifier.setLayoutMode(LayoutMode.dualSplit);
      if (state.gamerLayout.autoFocusEnabled) {
        notifier.setAutoFocusEnabled(false);
      }
      unawaited(_ensurePlayers());
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    VideoPlaybackGate.instance.unregister(this);
    _top?.dispose();
    _bottom?.dispose();
    super.dispose();
  }

  Future<void> _releasePlayers() async {
    _tick?.cancel();
    _playing = false;
    final top = _top;
    final bottom = _bottom;
    _top = null;
    _bottom = null;
    _topPath = null;
    _bottomPath = null;
    await top?.dispose();
    await bottom?.dispose();
  }

  Future<void> _ensurePlayers() async {
    final state = ref.read(clipFormProvider);
    final topPath = state.localPath;
    final bottomPath = state.secondaryLocalPath;
    if (topPath == _topPath && bottomPath == _bottomPath && _top != null) {
      await _seekActive();
      return;
    }
    await _releasePlayers();
    if (topPath == null || !await File(topPath).exists()) return;
    final top = VideoPlayerController.file(File(topPath));
    await top.initialize();
    await top.pause();
    VideoPlayerController? bottom;
    if (bottomPath != null && await File(bottomPath).exists()) {
      bottom = VideoPlayerController.file(File(bottomPath));
      await bottom.initialize();
      await bottom.pause();
    }
    if (!mounted) {
      await top.dispose();
      await bottom?.dispose();
      return;
    }
    setState(() {
      _top = top;
      _bottom = bottom;
      _topPath = topPath;
      _bottomPath = bottomPath;
    });
    await _seekActive();
  }

  List<ClipSegment> _clips(ClipFormState state) => state.segments
      .where((s) => s.enabled && s.start != null && s.end != null)
      .toList();

  ClipSegment? _activeClip(ClipFormState state) {
    final clips = _clips(state);
    if (clips.isEmpty) return null;
    final index = _active.clamp(0, clips.length - 1);
    return clips[index];
  }

  Duration _clipLen(ClipSegment clip) {
    final start = clip.start ?? Duration.zero;
    final end = clip.end ?? start;
    return end > start ? end - start : Duration.zero;
  }

  Future<void> _seekActive() async {
    final clip = _activeClip(ref.read(clipFormProvider));
    if (clip == null) return;
    await _top?.seekTo(clip.start ?? Duration.zero);
    await _bottom?.seekTo(clip.secondaryStart ?? Duration.zero);
  }

  Future<void> _togglePlay() async {
    final top = _top;
    if (top == null) return;
    if (_playing) {
      _tick?.cancel();
      await top.pause();
      await _bottom?.pause();
      if (mounted) setState(() => _playing = false);
      return;
    }
    final clip = _activeClip(ref.read(clipFormProvider));
    if (clip == null) return;
    final pos = top.value.position;
    final start = clip.start ?? Duration.zero;
    final end = clip.end ?? start;
    if (pos < start || pos >= end) await _seekActive();
    await top.play();
    await _bottom?.play();
    if (!mounted) return;
    setState(() => _playing = true);
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final live = _activeClip(ref.read(clipFormProvider));
      final player = _top;
      if (live == null || player == null || !player.value.isPlaying) return;
      if (player.value.position >= (live.end ?? Duration.zero)) {
        unawaited(_togglePlay());
      }
    });
  }

  String _clock(Duration d) {
    final s = d.inSeconds.clamp(0, 24 * 3600);
    final m = s ~/ 60;
    final r = s % 60;
    return '$m:${r.toString().padLeft(2, '0')}';
  }

  void _setClipCount(int count) {
    final state = ref.read(clipFormProvider);
    final primary = state.sourceInfo?.duration ?? Duration.zero;
    final secondary = state.secondarySourceInfo?.duration ?? Duration.zero;
    final existing = _clips(state);
    final clips = <ClipSegment>[];
    for (var i = 0; i < count; i++) {
      if (i < existing.length) {
        clips.add(existing[i].copyWith(index: i));
        continue;
      }
      final span = Duration(
        seconds: math.min(30, math.max(1, primary.inSeconds)),
      );
      final start = Duration(seconds: math.min(i * span.inSeconds, math.max(0, primary.inSeconds - span.inSeconds)));
      final end = start + span > primary ? primary : start + span;
      final secStart = secondary > end - start
          ? start
          : Duration.zero;
      clips.add(
        ClipSegment(
          index: i,
          start: start,
          end: end,
          secondaryStart: secStart > secondary - (end - start)
              ? Duration.zero
              : secStart,
        ),
      );
    }
    ref.read(clipFormProvider.notifier).replaceSegments(clips);
    setState(() => _active = 0);
    unawaited(_seekActive());
  }

  void _updateClip(int index, {Duration? start, Duration? end, Duration? secondaryStart}) {
    final state = ref.read(clipFormProvider);
    final clips = [..._clips(state)];
    if (index < 0 || index >= clips.length) return;
    final next = clips[index].copyWith(
      start: start,
      end: end,
      secondaryStart: secondaryStart,
    );
    clips[index] = next;
    ref.read(clipFormProvider.notifier).replaceSegments(clips);
    if (index == _active) unawaited(_seekActive());
  }

  (double, double) _clampPan({
    required Size area,
    required double scale,
    required double rawX,
    required double rawY,
    required int srcW,
    required int srcH,
  }) {
    if (srcW <= 0 || srcH <= 0 || area.width <= 0 || area.height <= 0) {
      return (rawX.clamp(-1.0, 1.0), rawY.clamp(-1.0, 1.0));
    }
    final cover = (area.width / srcW) > (area.height / srcH)
        ? area.width / srcW
        : area.height / srcH;
    final maxX = ((srcW * cover * scale - area.width).abs() / 2) / area.width;
    final maxY = ((srcH * cover * scale - area.height).abs() / 2) / area.height;
    return (rawX.clamp(-maxX, maxX), rawY.clamp(-maxY, maxY));
  }

  Future<void> _openWatermark() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WatermarkEditorPage(onPickLogo: widget.onPickOverlayImage),
      ),
    );
    if (!mounted) return;
    final overlay = ref.read(clipFormProvider).overlay;
    final hasContent =
        (overlay.imagePath?.isNotEmpty ?? false) ||
        (overlay.text?.trim().isNotEmpty ?? false);
    ref.read(clipFormProvider.notifier).setOverlayEnabled(hasContent);
  }

  Future<void> _render() async {
    final state = ref.read(clipFormProvider);
    final clips = _clips(state);
    if (clips.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih jumlah klip dulu.')),
      );
      return;
    }
    if (state.secondaryLocalPath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih video bawah dulu.')),
      );
      return;
    }
    final notifier = ref.read(clipFormProvider.notifier);
    notifier.setMode(ClipMode.manual);
    notifier.replaceSegments(clips);
    notifier.setProjectEntryRoute(ProjectEntryRoute.oneClick);
    final from = clips.map((c) => c.start!).reduce((a, b) => a < b ? a : b);
    final to = clips.map((c) => c.end!).reduce((a, b) => a > b ? a : b);
    await _releasePlayers();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OneClickProcessPage(
          pipeline: widget.pipeline,
          processFrom: from,
          processTo: to,
          processRangeUserSet: true,
          skipAutoDetect: true,
          onOpenSettings: widget.onOpenSettings,
          onPickOverlayImage: widget.onPickOverlayImage,
          onPickVideo: () async => widget.onPickVideo(),
          onPickSecondaryVideo: () async => widget.onPickSecondaryVideo(),
          onGenerateQueue: widget.onGenerateQueue,
        ),
      ),
    );
    if (mounted) await _ensurePlayers();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(clipFormProvider);
    final clips = _clips(state);
    final primaryDur = state.sourceInfo?.duration ?? Duration.zero;
    final secondaryDur = state.secondarySourceInfo?.duration ?? Duration.zero;
    if (state.localPath != _topPath || state.secondaryLocalPath != _bottomPath) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_ensurePlayers());
      });
    }
    final watermarkOn = state.overlay.enabled &&
        ((state.overlay.imagePath?.isNotEmpty ?? false) ||
            (state.overlay.text?.trim().isNotEmpty ?? false));
    final split = state.gamerLayout.splitFraction.clamp(0.25, 0.75);
    final previewH = (MediaQuery.sizeOf(context).height * 0.42).clamp(240.0, 420.0);

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Cam'),
        centerTitle: true,
        actions: [
          TextButton(
            onPressed: widget.onPickVideo,
            child: const Text('Atas'),
          ),
          TextButton(
            onPressed: widget.onPickSecondaryVideo,
            child: const Text('Bawah'),
          ),
        ],
      ),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          SafeArea(
            child: Column(
              children: [
                SizedBox(
                  height: previewH,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 9 / 16,
                      child: _DualPreview(
                        top: _top,
                        bottom: _bottom,
                        state: state,
                        split: split,
                        playing: _playing,
                        onPlay: _togglePlay,
                        onSplit: (value) => ref
                            .read(clipFormProvider.notifier)
                            .setGamerFaceRect(splitFraction: value),
                        onPanTop: (delta, size) {
                          final layout = ref.read(clipFormProvider).gamerLayout;
                          final info = state.sourceInfo;
                          final next = _clampPan(
                            area: size,
                            scale: layout.faceScale,
                            rawX: layout.faceX + delta.dx / size.width,
                            rawY: layout.faceY + delta.dy / size.height,
                            srcW: info?.width ?? 0,
                            srcH: info?.height ?? 0,
                          );
                          ref.read(clipFormProvider.notifier).setGamerFaceRect(
                                x: next.$1,
                                y: next.$2,
                              );
                        },
                        onPanBottom: (delta, size) {
                          final layout = ref.read(clipFormProvider).gamerLayout;
                          final info = state.secondarySourceInfo;
                          final next = _clampPan(
                            area: size,
                            scale: layout.gameScale,
                            rawX: layout.gameOffsetX + delta.dx / size.width,
                            rawY: layout.gameOffsetY + delta.dy / size.height,
                            srcW: info?.width ?? 0,
                            srcH: info?.height ?? 0,
                          );
                          ref.read(clipFormProvider.notifier).setGamerFaceRect(
                                gameOffsetX: next.$1,
                                gameOffsetY: next.$2,
                              );
                        },
                        onScaleTopStart: () =>
                            _pinchTop = ref.read(clipFormProvider).gamerLayout.faceScale,
                        onScaleBottomStart: () => _pinchBottom =
                            ref.read(clipFormProvider).gamerLayout.gameScale,
                        onScaleTop: (scale, size) {
                          final layout = ref.read(clipFormProvider).gamerLayout;
                          final info = state.sourceInfo;
                          final nextScale = (_pinchTop * scale).clamp(0.5, 4.0);
                          final next = _clampPan(
                            area: size,
                            scale: nextScale,
                            rawX: layout.faceX,
                            rawY: layout.faceY,
                            srcW: info?.width ?? 0,
                            srcH: info?.height ?? 0,
                          );
                          ref.read(clipFormProvider.notifier).setGamerFaceRect(
                                faceScale: nextScale,
                                x: next.$1,
                                y: next.$2,
                              );
                        },
                        onScaleBottom: (scale, size) {
                          final layout = ref.read(clipFormProvider).gamerLayout;
                          final info = state.secondarySourceInfo;
                          final nextScale = (_pinchBottom * scale).clamp(0.5, 4.0);
                          final next = _clampPan(
                            area: size,
                            scale: nextScale,
                            rawX: layout.gameOffsetX,
                            rawY: layout.gameOffsetY,
                            srcW: info?.width ?? 0,
                            srcH: info?.height ?? 0,
                          );
                          ref.read(clipFormProvider.notifier).setGamerFaceRect(
                                gameScale: nextScale,
                                gameOffsetX: next.$1,
                                gameOffsetY: next.$2,
                              );
                        },
                        onSubtitleDrag: (dy, height) {
                          if (!state.includeSubtitles || height <= 0) return;
                          final next = normalizeSubtitleOffset(
                            state.subtitleStyle.verticalOffset + dy / height,
                          );
                          ref.read(clipFormProvider.notifier).setSubtitleStyle(
                                state.subtitleStyle.copyWith(verticalOffset: next),
                              );
                        },
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                    children: [
                      Text(
                        'Geser tiap panel untuk posisi. Seret garis untuk rasio atas–bawah. Geser subtitle kalau aktif.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Atas ${(split * 100).round()}% · Bawah ${((1 - split) * 100).round()}%',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 12),
                      if (clips.isEmpty) ...[
                        Text(
                          'Mau buat berapa klip?',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final n in const [1, 2, 3, 4, 5])
                              ChoiceChip(
                                label: Text('$n'),
                                selected: false,
                                onSelected: (_) => _setClipCount(n),
                              ),
                          ],
                        ),
                      ] else ...[
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${clips.length} klip',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                            TextButton(
                              onPressed: () => _setClipCount(0),
                              child: const Text('Ganti jumlah'),
                            ),
                          ],
                        ),
                        for (var i = 0; i < clips.length; i++) ...[
                          const SizedBox(height: 8),
                          _ClipRangeCard(
                            index: i,
                            selected: i == _active,
                            clip: clips[i],
                            primary: primaryDur,
                            secondary: secondaryDur,
                            clock: _clock,
                            onSelect: () {
                              setState(() => _active = i);
                              unawaited(_seekActive());
                            },
                            onPrimary: (start, end) =>
                                _updateClip(i, start: start, end: end),
                            onSecondary: (start) =>
                                _updateClip(i, secondaryStart: start),
                            clipLen: _clipLen,
                          ),
                        ],
                      ],
                      const SizedBox(height: 14),
                      Material(
                        color: AppTheme.surface,
                        borderRadius: KlippodUi.borderLg,
                        child: Column(
                          children: [
                            SwitchListTile(
                              title: const Text('Subtitle'),
                              value: state.includeSubtitles,
                              onChanged: (v) => ref
                                  .read(clipFormProvider.notifier)
                                  .toggleSubtitles(v),
                            ),
                            if (state.includeSubtitles)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (final preset in kSubtitlePresetSpecs.take(4))
                                      ChoiceChip(
                                        label: Text(preset.title),
                                        selected:
                                            state.subtitleStyle.captionStyle ==
                                            preset.style.captionStyle,
                                        onSelected: (_) {
                                          final offset =
                                              state.subtitleStyle.verticalOffset;
                                          ref
                                              .read(clipFormProvider.notifier)
                                              .applySubtitlePreset(preset.id);
                                          final styled = ref
                                              .read(clipFormProvider)
                                              .subtitleStyle;
                                          ref
                                              .read(clipFormProvider.notifier)
                                              .setSubtitleStyle(
                                                styled.copyWith(
                                                  verticalOffset: offset,
                                                ),
                                              );
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            const Divider(height: 1),
                            SwitchListTile(
                              title: const Text('Kartu judul'),
                              value: state.clipTitleCardEnabled,
                              onChanged: ref
                                  .read(clipFormProvider.notifier)
                                  .setClipTitleCardEnabled,
                            ),
                            const Divider(height: 1),
                            SwitchListTile(
                              title: const Text('Watermark'),
                              value: watermarkOn,
                              onChanged: (v) {
                                if (v) {
                                  unawaited(_openWatermark());
                                } else {
                                  ref
                                      .read(clipFormProvider.notifier)
                                      .setOverlayEnabled(false);
                                }
                              },
                            ),
                            const Divider(height: 1),
                            ListTile(
                              title: const Text('Kualitas'),
                              trailing: Text(state.renderQuality.label),
                              onTap: () async {
                                final picked = await showQualitySheet(
                                  context,
                                  current: state.renderQuality,
                                );
                                if (picked == null || !mounted) return;
                                ref
                                    .read(clipFormProvider.notifier)
                                    .setRenderQuality(picked);
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: Material(
        color: AppTheme.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.onOpenRenderResults != null && state.queue.isNotEmpty)
                  TextButton(
                    onPressed: widget.onOpenRenderResults,
                    child: Text('Hasil render (${state.queue.length})'),
                  ),
                KlippodOpusCta(
                  label: 'Buat klip',
                  loading: false,
                  onPressed: clips.isEmpty ? null : _render,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DualPreview extends StatelessWidget {
  final VideoPlayerController? top;
  final VideoPlayerController? bottom;
  final ClipFormState state;
  final double split;
  final bool playing;
  final VoidCallback onPlay;
  final ValueChanged<double> onSplit;
  final void Function(Offset delta, Size size) onPanTop;
  final void Function(Offset delta, Size size) onPanBottom;
  final VoidCallback onScaleTopStart;
  final VoidCallback onScaleBottomStart;
  final void Function(double scale, Size size) onScaleTop;
  final void Function(double scale, Size size) onScaleBottom;
  final void Function(double dy, double height) onSubtitleDrag;

  const _DualPreview({
    required this.top,
    required this.bottom,
    required this.state,
    required this.split,
    required this.playing,
    required this.onPlay,
    required this.onSplit,
    required this.onPanTop,
    required this.onPanBottom,
    required this.onScaleTopStart,
    required this.onScaleBottomStart,
    required this.onScaleTop,
    required this.onScaleBottom,
    required this.onSubtitleDrag,
  });

  Widget _surface(VideoPlayerController? controller, Size size) {
    if (controller == null || !controller.value.isInitialized) {
      return const ColoredBox(color: Color(0xFF0A1218));
    }
    final video = controller.value.size;
    return SizedBox(
      width: size.width,
      height: size.height,
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: video.width,
          height: video.height,
          child: VideoPlayer(controller),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final box = Size(constraints.maxWidth, constraints.maxHeight);
        final topH = box.height * split;
        final bottomH = box.height - topH;
        final layout = state.gamerLayout;
        final subY = state.subtitleStyle.verticalOffset;
        return ClipRRect(
          borderRadius: KlippodUi.borderMd,
          child: ColoredBox(
            color: Colors.black,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: topH,
                  child: _panel(
                    size: Size(box.width, topH),
                    controller: top,
                    scale: layout.faceScale,
                    dx: layout.faceX,
                    dy: layout.faceY,
                    onScaleStart: onScaleTopStart,
                    onScale: onScaleTop,
                    onPan: onPanTop,
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: topH,
                  height: bottomH,
                  child: _panel(
                    size: Size(box.width, bottomH),
                    controller: bottom,
                    scale: layout.gameScale,
                    dx: layout.gameOffsetX,
                    dy: layout.gameOffsetY,
                    onScaleStart: onScaleBottomStart,
                    onScale: onScaleBottom,
                    onPan: onPanBottom,
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: topH - 12,
                  height: 24,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: (d) {
                      onSplit(((topH + d.delta.dy) / box.height).clamp(0.25, 0.75));
                    },
                    child: Center(
                      child: Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                ),
                if (state.includeSubtitles)
                  Positioned(
                    left: 12,
                    right: 12,
                    top: (box.height * subY) - 16,
                    child: GestureDetector(
                      onVerticalDragUpdate: (d) =>
                          onSubtitleDrag(d.delta.dy, box.height),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'Subtitle',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: IconButton.filled(
                    onPressed: onPlay,
                    icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _panel({
    required Size size,
    required VideoPlayerController? controller,
    required double scale,
    required double dx,
    required double dy,
    required VoidCallback onScaleStart,
    required void Function(double scale, Size size) onScale,
    required void Function(Offset delta, Size size) onPan,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleStart: (_) => onScaleStart(),
      onScaleUpdate: (details) {
        if (details.pointerCount >= 2 || details.scale != 1) {
          onScale(details.scale, size);
        } else if (details.focalPointDelta != Offset.zero) {
          onPan(details.focalPointDelta, size);
        }
      },
      child: ClipRect(
        child: Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..translateByDouble(dx * size.width, dy * size.height, 0, 1)
            ..scaleByDouble(scale, scale, scale, 1),
          child: _surface(controller, size),
        ),
      ),
    );
  }
}

class _ClipRangeCard extends StatelessWidget {
  final int index;
  final bool selected;
  final ClipSegment clip;
  final Duration primary;
  final Duration secondary;
  final String Function(Duration) clock;
  final VoidCallback onSelect;
  final void Function(Duration start, Duration end) onPrimary;
  final ValueChanged<Duration> onSecondary;
  final Duration Function(ClipSegment) clipLen;

  const _ClipRangeCard({
    required this.index,
    required this.selected,
    required this.clip,
    required this.primary,
    required this.secondary,
    required this.clock,
    required this.onSelect,
    required this.onPrimary,
    required this.onSecondary,
    required this.clipLen,
  });

  @override
  Widget build(BuildContext context) {
    final start = clip.start ?? Duration.zero;
    final end = clip.end ?? start;
    final maxP = math.max(1, primary.inMilliseconds).toDouble();
    final len = clipLen(clip);
    final maxSecStart = math.max(
      0,
      secondary.inMilliseconds - len.inMilliseconds,
    );
    final secStart = (clip.secondaryStart ?? Duration.zero).inMilliseconds
        .clamp(0, maxSecStart);
    return Material(
      color: selected ? AppTheme.surfaceRaised : AppTheme.surface,
      borderRadius: KlippodUi.borderMd,
      child: InkWell(
        onTap: onSelect,
        borderRadius: KlippodUi.borderMd,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Klip ${index + 1} · ${clock(start)}–${clock(end)}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Text(
                'Video atas',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              RangeSlider(
                min: 0,
                max: maxP,
                values: RangeValues(
                  start.inMilliseconds.clamp(0, maxP).toDouble(),
                  end.inMilliseconds.clamp(0, maxP).toDouble(),
                ),
                onChanged: (v) {
                  if (v.end - v.start < 1000) return;
                  onPrimary(
                    Duration(milliseconds: v.start.round()),
                    Duration(milliseconds: v.end.round()),
                  );
                },
              ),
              Text(
                'Video bawah mulai ${clock(Duration(milliseconds: secStart))}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Slider(
                min: 0,
                max: math.max(1, maxSecStart).toDouble(),
                value: secStart.toDouble(),
                onChanged: secondary <= Duration.zero
                    ? null
                    : (v) => onSecondary(Duration(milliseconds: v.round())),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
