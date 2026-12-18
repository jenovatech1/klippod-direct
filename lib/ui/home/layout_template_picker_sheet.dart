import '../depth_preview.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/rounded_video.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/preview/preview_editor_overlay.dart';
import 'package:klippod/utils/text_utils.dart';

/// Teks sample tetap untuk preview template (bukan dari video/ASR).
const kLayoutTemplatePreviewCaption = 'Ini contoh subtitle template Klippod';

/// Sama urutan desktop Rounded Story: right → left → bottom → right.
const _kRoundedStoryPreviewSides = ['right', 'left', 'bottom', 'right'];

/// Popup pilih layout template + preview live ~10 detik dari tengah video.
Future<ClipLayoutTemplate?> showLayoutTemplatePickerSheet({
  required BuildContext context,
  required File videoFile,
  List<File> otherClips = const [],
  List<List<SubtitleCue>> examples = const [],
  required VideoSourceInfo? sourceInfo,
  required ClipLayoutTemplate selected,
}) {
  return showModalBottomSheet<ClipLayoutTemplate>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _LayoutTemplatePickerSheet(
      files: [videoFile, ...otherClips],
      sourceInfo: sourceInfo,
      initial: selected, examples:examples,
    ),
  );
}

class _LayoutTemplatePickerSheet extends StatefulWidget {
  final List<File> files;
  final VideoSourceInfo? sourceInfo;
  final ClipLayoutTemplate initial;
  final List<List<SubtitleCue>> examples;

  const _LayoutTemplatePickerSheet({
    required this.files,
    required this.sourceInfo,
    required this.initial,required this.examples,
  });

  @override
  State<_LayoutTemplatePickerSheet> createState() =>
      _LayoutTemplatePickerSheetState();
}

class _LayoutTemplatePickerSheetState
    extends State<_LayoutTemplatePickerSheet> {
  late ClipLayoutTemplate _selected;
  VideoPlayerController? _controller;
  Duration _loopStart = Duration.zero;
  Duration _loopEnd = const Duration(seconds: 10);
  bool _ready = false;
  bool _failed = false;
  int _clip = 0;
  bool _seeking = false;
  int _sampleWordIndex = 0;
  int _sampleSideIndex = 0;
  Timer? _sampleWordTimer;

  static const _previewWindow = Duration(seconds: 10);
  static const _sampleWordTick = Duration(milliseconds: 420);

  @override
  void initState() {
    super.initState();
    _selected = widget.initial;
    unawaited(_initPlayer());
    _sampleWordTimer = Timer.periodic(_sampleWordTick, (_) {
      if (!mounted) return;
      final words = SubtitleSegmenter.normalizeCaptionText(
        kLayoutTemplatePreviewCaption,
      ).split(' ').where((w) => w.isNotEmpty).toList();
      if (words.isEmpty) return;
      setState(() {
        final next = (_sampleWordIndex + 1) % words.length;
        // Ganti sisi tiap cycle kata (mirip beat Rounded Story).
        if (next == 0) {
          _sampleSideIndex =
              (_sampleSideIndex + 1) % _kRoundedStoryPreviewSides.length;
        }
        _sampleWordIndex = next;
      });
    });
  }

  Future<void> _switchClip(int index) async {
    final old = _controller;
    old?.removeListener(_onTick);
    setState(() {
      _controller = null;
      _ready = false;
      _failed = false;
      _clip = index;
    });
    await old?.dispose();
    if (mounted) await _initPlayer();
  }

  Future<void> _initPlayer() async {
    final c = VideoPlayerController.file(widget.files[_clip]);
    _controller = c;
    try {
      await c.initialize().timeout(const Duration(seconds: 15));
      if (!mounted) return;
      final dur = c.value.duration;
      if (dur.inMilliseconds <= 0) throw StateError('Durasi tidak tersedia');
      final windowMs = dur.inMilliseconds.clamp(
        1,
        _previewWindow.inMilliseconds,
      );
      _loopStart = Duration(milliseconds: (dur.inMilliseconds - windowMs) ~/ 2);
      _loopEnd = _loopStart + Duration(milliseconds: windowMs);
      await c.seekTo(_loopStart);
      if (!mounted) return;
      await c.play();
      if (!mounted) return;
      c.addListener(_onTick);
      setState(() => _ready = true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _controller = null;
        _ready = false;
        _failed = true;
      });
      await c.dispose();
    }
  }

  void _onTick() {
    final c = _controller;
    if (!mounted || c == null || _seeking) return;
    if (c.value.hasError) {
      c.removeListener(_onTick);
      setState(() {
        _ready = false;
        _failed = true;
      });
      return;
    }
    if (c.value.position >= _loopEnd || c.value.isCompleted) {
      unawaited(_restart(c));
    }
  }

  Future<void> _restart(VideoPlayerController c) async {
    _seeking = true;
    try {
      await c.seekTo(_loopStart);
      if (mounted && _controller == c && !c.value.isPlaying) await c.play();
    } catch (_) {
      if (mounted && _controller == c) {
        c.removeListener(_onTick);
        setState(() {
          _ready = false;
          _failed = true;
        });
      }
    } finally {
      _seeking = false;
    }
  }

  @override
  void dispose() {
    _sampleWordTimer?.cancel();
    final c = _controller;
    c?.removeListener(_onTick);
    c?.dispose();
    super.dispose();
  }

  ClipLayoutTemplateSpec get _spec => clipLayoutTemplateSpec(_selected);

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      height: h * 0.92,
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Pilih template',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Batal'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, _selected),
                  child: const Text('Pakai'),
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              _spec.lockCaptionStyle
                  ? 'Preview live · ${_spec.label} · sample subtitle'
                  : 'Preview ~10 detik dari tengah video · ${_spec.label}',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: Colors.white54),
            ),
          ),
          if (widget.files.length > 1)
            SizedBox(
              height: 48,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                scrollDirection: Axis.horizontal,
                itemCount: widget.files.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => ChoiceChip(
                  label: Text('Klip ${i + 1}'),
                  selected: i == _clip,
                  onSelected: (!_ready && !_failed)
                      ? null
                      : (_) {
                          if (i != _clip) unawaited(_switchClip(i));
                        },
                ),
              ),
            )
          else
            const SizedBox(height: 10),
          Expanded(
            flex: 5,
            child: _failed
                ? Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Preview klip belum bisa diputar.'),
                          TextButton.icon(
                            onPressed: () => _switchClip(_clip),
                            icon: const Icon(Icons.refresh),
                            label: const Text('Coba lagi'),
                          ),
                        ],
                      ),
                    ),
                  )
                : Center(
                    child: AspectRatio(
                      aspectRatio: _spec.ratio.previewAspect,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          _spec.ratio == RatioOption.rounded ? 28 : 14,
                        ),
                        child: ColoredBox(
                          color: Colors.black,
                          child: _ready && _controller != null
                              ? _selected.depthAsset!=null
                              ? DepthPreview(key:ValueKey((_clip,_selected)),asset:_selected.depthAsset!,source:widget.files[_clip],position:_loopStart,cues:_clip<widget.examples.length?widget.examples[_clip]:const [])
                              : _TemplateLivePreview(
                                  controller: _controller!,
                                  layout: _spec.layout,
                                  ratio: _spec.ratio,
                                  sourceInfo: widget.sourceInfo,
                                  lockedCaptionStyleId: _spec.lockCaptionStyle
                                      ? _spec.lockedCaptionStyleId
                                      : null,
                                  sampleCaption: kLayoutTemplatePreviewCaption,
                                  sampleWordIndex: _sampleWordIndex,
                                  sampleSide:
                                      _kRoundedStoryPreviewSides[_sampleSideIndex],
                                )
                              : const Center(
                                  child: CircularProgressIndicator(),
                                ),
                        ),
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 12),
          Expanded(
            flex: 4,
            child: ListView.separated(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 16 + bottom),
              itemCount: kClipLayoutTemplateSpecs.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final spec = kClipLayoutTemplateSpecs[i];
                final selected = spec.id == _selected;
                return Material(
                  color: selected
                      ? AppTheme.accentStrong.withValues(alpha: 0.18)
                      : AppTheme.surfaceRaised,
                  borderRadius: KlippodUi.borderSm,
                  child: InkWell(
                    borderRadius: KlippodUi.borderSm,
                    onTap: () => setState(() {
                      _selected = spec.id;
                      _sampleWordIndex = 0;
                      _sampleSideIndex = 0;
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          if(spec.id.depthAsset!=null)
                            DepthBadge(asset:spec.id.depthAsset!)
                          else _MiniTemplateThumb(spec: spec, selected: selected),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  spec.label,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  spec.description,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: Colors.white54),
                                ),
                              ],
                            ),
                          ),
                          if (selected)
                            const Icon(
                              Icons.check_circle,
                              color: AppTheme.accentStrong,
                              size: 20,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniTemplateThumb extends StatelessWidget {
  final ClipLayoutTemplateSpec spec;
  final bool selected;

  const _MiniTemplateThumb({required this.spec, required this.selected});

  @override
  Widget build(BuildContext context) {
    final landscape = spec.ratio == RatioOption.letterboxLandscape;
    final w = landscape ? 44.0 : 28.0;
    final h = landscape ? 28.0 : 44.0;
    final rounded = spec.ratio == RatioOption.rounded;
    final radius = rounded ? 8.0 : 5.0;
    final isGamer = spec.layout.mode == LayoutMode.gamerSplit;
    final isColumn = spec.layout.mode == LayoutMode.columnSplit;
    final isBlur = spec.layout.backgroundFill == BackgroundFill.blur;
    return SizedBox(
      width: w,
      height: h,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: selected ? AppTheme.accentStrong : Colors.white24,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius - 1),
          child: Stack(
            children: [
              if (isBlur)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          AppTheme.info.withValues(alpha: 0.25),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              if (isGamer)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: h * spec.layout.splitFraction.clamp(0.25, 0.75),
                  child: ColoredBox(
                    color: AppTheme.accent.withValues(alpha: 0.35),
                  ),
                ),
              if (isColumn) ...[
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 10,
                  width: w / 2,
                  child: ColoredBox(
                    color: AppTheme.accent.withValues(alpha: 0.35),
                  ),
                ),
                Positioned(
                  left: w / 2 - 0.5,
                  top: 0,
                  bottom: 10,
                  width: 1,
                  child: const ColoredBox(color: Colors.white),
                ),
                const Positioned(
                  left: 2,
                  right: 2,
                  bottom: 2,
                  height: 6,
                  child: ColoredBox(color: Colors.white70),
                ),
              ],
              if (rounded)
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.all(
                      w * ((1 - kRoundedVideo.width) / 2),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(
                          w * kRoundedVideo.radius,
                        ),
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
}

/// Approximasi visual layout template di atas video (bukan burn FFmpeg).
class _TemplateLivePreview extends StatelessWidget {
  final VideoPlayerController controller;
  final GamerLayoutConfig layout;
  final RatioOption ratio;
  final VideoSourceInfo? sourceInfo;
  final String? lockedCaptionStyleId;
  final String sampleCaption;
  final int sampleWordIndex;
  final String sampleSide;

  const _TemplateLivePreview({
    required this.controller,
    required this.layout,
    required this.ratio,
    required this.sourceInfo,
    this.lockedCaptionStyleId,
    required this.sampleCaption,
    required this.sampleWordIndex,
    required this.sampleSide,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, constraints) {
        final box = Size(constraints.maxWidth, constraints.maxHeight);
        final body = layout.mode == LayoutMode.columnSplit
            ? _columns(box)
            : layout.mode == LayoutMode.gamerSplit
            ? _gamer(box)
            : ratio == RatioOption.rounded
            ? _roundedCard(box)
            : _standard(box);
        final captionId = lockedCaptionStyleId;
        if (captionId == null || captionId.isEmpty) return body;
        final style = subtitlePresetById(captionId).style;
        final isRoundedStory =
            style.captionStyle == SubtitleCaptionStyle.roundedStory;
        return Stack(
          fit: StackFit.expand,
          children: [
            body,
            if (isRoundedStory)
              _RoundedStorySampleCaption(
                boxSize: box,
                text: sampleCaption,
                activeWordIndex: sampleWordIndex,
                side: sampleSide,
                style: style,
              )
            else
              SubtitleStyleLivePreview(
                subtitleOffset: style.verticalOffset,
                boxSize: box,
                style: style,
                text: sampleCaption,
                activeWordIndex: sampleWordIndex,
                leftAnchored:
                    style.captionStyle == SubtitleCaptionStyle.serifHaloStack,
                showEditorChrome: false,
              ),
          ],
        );
      },
    );
  }

  Widget _videoFitted(
    Size area, {
    required double scale,
    required double ox,
    required double oy,
  }) {
    return ClipRect(
      child: OverflowBox(
        maxWidth: double.infinity,
        maxHeight: double.infinity,
        child: Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..translateByDouble(ox * area.width, oy * area.height, 0, 1)
            ..scaleByDouble(scale, scale, scale, 1),
          child: SizedBox(
            width: area.width,
            height: area.height,
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: controller.value.size.width,
                height: controller.value.size.height,
                child: VideoPlayer(controller),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Kartu kotak di tengah frame 9:16 (sama geometri `kRoundedVideo`).
  Widget _roundedCard(Size box) {
    final card = box.width * kRoundedVideo.width;
    final radius = box.width * kRoundedVideo.radius;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: SizedBox(
              width: card,
              height: card,
              child: _videoFitted(Size(card, card), scale: 1, ox: 0, oy: 0),
            ),
          ),
        ),
      ],
    );
  }

  Widget _standard(Size box) {
    final scale = layout.gameScale.clamp(1.0, 6.0);
    final ox = layout.gameOffsetX;
    final oy = layout.gameOffsetY;
    final blur = layout.backgroundFill == BackgroundFill.blur;
    final shade = layout.sideShade;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (blur) ...[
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
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: controller.value.size.width,
                  height: controller.value.size.height,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
          ),
        ] else
          const ColoredBox(color: Colors.black),
        Center(
          child: _videoFitted(box, scale: scale, ox: ox, oy: oy),
        ),
        if (shade != null) _sideShade(box, shade),
      ],
    );
  }

  /// Satu video di kedua kolom (picker hanya punya sumber utama) + subtitle bawah.
  Widget _columns(Size box) {
    final colW = box.width / 2;
    return Stack(
      fit: StackFit.expand,
      children: [
        Row(
          children: [
            SizedBox(
              width: colW,
              height: box.height,
              child: _videoFitted(
                Size(colW, box.height),
                scale: 1,
                ox: 0,
                oy: 0,
              ),
            ),
            SizedBox(
              width: colW,
              height: box.height,
              child: _videoFitted(
                Size(colW, box.height),
                scale: 1,
                ox: 0,
                oy: 0,
              ),
            ),
          ],
        ),
        Center(
          child: SizedBox(
            width: 2,
            height: box.height,
            child: const ColoredBox(color: Colors.white),
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          bottom: box.height * 0.08,
          child: Text(
            sampleCaption,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 16,
              height: 1.15,
              shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
            ),
          ),
        ),
      ],
    );
  }

  Widget _gamer(Size box) {
    final split = layout.splitFraction.clamp(0.2, 0.8);
    final topH = box.height * split;
    final bottomH = box.height - topH;
    return Column(
      children: [
        SizedBox(
          height: topH,
          width: box.width,
          child: _videoFitted(
            Size(box.width, topH),
            scale: layout.faceScale.clamp(1.0, 6.0),
            ox: layout.faceX,
            oy: layout.faceY,
          ),
        ),
        SizedBox(
          height: bottomH,
          width: box.width,
          child: _videoFitted(
            Size(box.width, bottomH),
            scale: layout.gameScale.clamp(1.0, 6.0),
            ox: layout.gameOffsetX,
            oy: layout.gameOffsetY,
          ),
        ),
      ],
    );
  }

  Widget _sideShade(Size box, SideShadeConfig shade) {
    final w = (box.width * shade.widthFrac.clamp(0.05, 0.8)).clamp(
      8.0,
      box.width,
    );
    final left = shade.side == SideShadeSide.left;
    final colors = left
        ? [
            Colors.black.withValues(alpha: shade.opacity.clamp(0.0, 1.0)),
            Colors.transparent,
          ]
        : [
            Colors.transparent,
            Colors.black.withValues(alpha: shade.opacity.clamp(0.0, 1.0)),
          ];
    return Align(
      alignment: left ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        width: w,
        height: box.height,
        decoration: BoxDecoration(gradient: LinearGradient(colors: colors)),
      ),
    );
  }
}

/// Sample caption Rounded Story: posisi right / left / bottom di atas kartu.
class _RoundedStorySampleCaption extends StatelessWidget {
  final Size boxSize;
  final String text;
  final int activeWordIndex;
  final String side;
  final SubtitleStyle style;

  const _RoundedStorySampleCaption({
    required this.boxSize,
    required this.text,
    required this.activeWordIndex,
    required this.side,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final card = boxSize.width * kRoundedVideo.width;
    final top = (boxSize.height - card) / 2;
    final left = boxSize.width * 0.05;
    final bottom = side == 'bottom';
    final cx = left + card * (bottom ? 0.5 : (side == 'left' ? 0.23 : 0.77));
    final cy = top + card * (bottom ? 0.76 : 0.42);
    final maxW = card * (bottom ? 0.7 : 0.38);

    final words = SubtitleSegmenter.normalizeCaptionText(
      text,
    ).split(' ').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const SizedBox.shrink();
    final active = activeWordIndex.clamp(0, words.length - 1);
    final shown = words.take(active + 1).toList();
    final contextWords = shown.length <= 1
        ? const <String>[]
        : shown.sublist(0, shown.length - 1);
    final mainWord = shown.last;

    final baseFs = (card * (bottom ? 0.077 : 0.071)).clamp(12.0, 36.0);
    final ctxFs = (card * 0.036).clamp(9.0, 18.0);

    final align = bottom
        ? TextAlign.center
        : (side == 'left' ? TextAlign.left : TextAlign.right);

    return Positioned(
      left: (cx - maxW / 2).clamp(0.0, boxSize.width - maxW),
      top: (cy - baseFs * 1.4).clamp(0.0, boxSize.height - 48),
      width: maxW,
      child: IgnorePointer(
        child: Column(
          crossAxisAlignment: bottom
              ? CrossAxisAlignment.center
              : (side == 'left'
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.end),
          mainAxisSize: MainAxisSize.min,
          children: [
            if (contextWords.isNotEmpty)
              Text(
                contextWords.join(' '),
                textAlign: align,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: ctxFs,
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w500,
                  height: 1.2,
                  shadows: const [Shadow(color: Colors.black87, blurRadius: 6)],
                ),
              ),
            Text(
              mainWord,
              textAlign: align,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: style.textColor,
                fontSize: baseFs,
                fontWeight: FontWeight.w700,
                fontStyle: side == 'left' ? FontStyle.italic : FontStyle.normal,
                height: 1.15,
                shadows: const [Shadow(color: Colors.black87, blurRadius: 8)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
