import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:video_player/video_player.dart';

class CanvasPreviewCard extends StatefulWidget {
  final ClipFormState state;
  final String title;
  final String subtitle;
  final String primaryLabel;
  final IconData primaryIcon;
  final VoidCallback onPrimaryAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondaryAction;

  const CanvasPreviewCard({
    super.key,
    required this.state,
    required this.title,
    required this.subtitle,
    required this.primaryLabel,
    required this.primaryIcon,
    required this.onPrimaryAction,
    this.secondaryLabel,
    this.onSecondaryAction,
  });

  @override
  State<CanvasPreviewCard> createState() => _CanvasPreviewCardState();
}

class _CanvasPreviewCardState extends State<CanvasPreviewCard> {
  VideoPlayerController? _controller;
  String? _loadedPath;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _syncPreview();
  }

  @override
  void didUpdateWidget(covariant CanvasPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.localPath != widget.state.localPath) {
      _syncPreview();
    }
  }

  Future<void> _syncPreview() async {
    final path = widget.state.localPath;
    if (_loadedPath == path) return;
    _loadedPath = path;

    final old = _controller;
    _controller = null;
    await old?.dispose();

    if (!mounted) return;
    if (path == null) {
      setState(() => _loading = false);
      return;
    }

    setState(() => _loading = true);
    try {
      final controller = VideoPlayerController.file(File(path));
      await controller.initialize();
      await controller.seekTo(Duration.zero);
      await controller.pause();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _controller = controller;
    } catch (_) {
      await _controller?.dispose();
      _controller = null;
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final hasVideo = state.localPath != null && _controller != null;
    final aspect =
        (state.ratio == RatioOption.portrait916 ||
            state.ratio == RatioOption.rounded)
        ? 9 / 16
        : 16 / 9;
    final readyClips = state.segments
        .where((segment) => segment.start != null && segment.end != null)
        .length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppTheme.stroke),
        gradient: const LinearGradient(
          colors: [Color(0xFF102038), Color(0xFF0B1321)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      widget.subtitle,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _Pill(
                label: hasVideo ? '$readyClips clip ready' : 'Belum ada source',
              ),
            ],
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(
              aspectRatio: aspect,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final box = Size(constraints.maxWidth, constraints.maxHeight);
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: const Color(0xFF050B15)),
                      if (hasVideo)
                        _StaticCanvasLayer(
                          boxSize: box,
                          state: state,
                          controller: _controller!,
                        )
                      else
                        _EmptyCanvas(loading: _loading),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _Pill(
                label: state.ratio == RatioOption.rounded
                    ? 'Rounded'
                    : state.ratio == RatioOption.portrait916
                    ? '9:16'
                    : '16:9',
              ),
              _Pill(
                label: switch (state.gamerLayout.mode) {
                  LayoutMode.standard => 'Standard',
                  LayoutMode.gamerSplit => 'Gamer split',
                  LayoutMode.dualSplit => 'Dual split',
                  LayoutMode.columnSplit => 'Kolom Duet',
                },
              ),
              _Pill(label: state.overlay.enabled ? 'Brand on' : 'Brand off'),
              _Pill(
                label: state.gamerLayout.backgroundFill == BackgroundFill.blur
                    ? 'Bg blur'
                    : 'Bg black',
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: widget.onPrimaryAction,
                  icon: Icon(widget.primaryIcon),
                  label: Text(widget.primaryLabel),
                ),
              ),
              if (widget.secondaryLabel != null) ...[
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: widget.onSecondaryAction,
                  child: Text(widget.secondaryLabel!),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _StaticCanvasLayer extends StatelessWidget {
  final Size boxSize;
  final ClipFormState state;
  final VideoPlayerController controller;

  const _StaticCanvasLayer({
    required this.boxSize,
    required this.state,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final isColumn = state.gamerLayout.mode == LayoutMode.columnSplit;
    final isSplit = state.gamerLayout.mode != LayoutMode.standard && !isColumn;
    final showLogo = state.overlay.enabled && state.overlay.imagePath != null;
    final showText =
        state.overlay.enabled &&
        (state.overlay.text?.trim().isNotEmpty ?? false);
    final textTemplate = overlayTextTemplateSpec(state.overlay.textTemplate);

    return Stack(
      children: [
        if (isColumn)
          _buildColumnLayer()
        else if (isSplit)
          _buildGamerLayer()
        else
          _buildStandardLayer(
            boxSize,
            state.gamerLayout.gameScale,
            state.gamerLayout.gameOffsetX,
            state.gamerLayout.gameOffsetY,
          ),
        if (showLogo)
          Positioned(
            left: state.overlay.posX * boxSize.width,
            top: state.overlay.posY * boxSize.height,
            child: Opacity(
              opacity: state.overlay.imageOpacity.clamp(0.0, 1.0),
              child: SizedBox(
                width: boxSize.width * state.overlay.width,
                height: boxSize.width * state.overlay.width,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(
                    File(state.overlay.imagePath!),
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
          ),
        if (showText)
          Positioned(
            left: state.overlay.textPosX * boxSize.width,
            top: state.overlay.textPosY * boxSize.height,
            child: Container(
              width: boxSize.width * state.overlay.textWidth,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: textTemplate.useSolidBox
                    ? textTemplate.backgroundColor.withValues(
                        alpha: state.overlay.textOpacity.clamp(0.0, 1.0),
                      )
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                boxShadow: textTemplate.useGlow
                    ? [
                        BoxShadow(
                          color: textTemplate.strokeColor.withValues(
                            alpha: 0.3,
                          ),
                          blurRadius: 12,
                          spreadRadius: 2,
                        ),
                      ]
                    : null,
              ),
              child: Text(
                textTemplate.uppercase
                    ? state.overlay.text!.toUpperCase()
                    : state.overlay.text!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: textTemplate.textColor,
                  fontWeight: FontWeight.w700,
                  shadows: textTemplate.useGlow
                      ? [
                          Shadow(
                            color: textTemplate.strokeColor.withValues(
                              alpha: 0.85,
                            ),
                            blurRadius: 12,
                          ),
                        ]
                      : null,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildColumnLayer() {
    final half = Size(boxSize.width / 2, boxSize.height);
    return Stack(
      children: [
        Row(
          children: [
            Expanded(
              child: _buildStandardLayer(
                half,
                state.gamerLayout.faceScale,
                state.gamerLayout.faceX,
                state.gamerLayout.faceY,
              ),
            ),
            Expanded(
              child: _buildStandardLayer(
                half,
                state.gamerLayout.gameScale,
                state.gamerLayout.gameOffsetX,
                state.gamerLayout.gameOffsetY,
              ),
            ),
          ],
        ),
        Positioned(
          top: 0,
          bottom: 0,
          left: boxSize.width / 2 - 1,
          width: 2,
          child: const ColoredBox(color: Colors.white),
        ),
      ],
    );
  }

  Widget _buildGamerLayer() {
    final split = state.gamerLayout.splitFraction.clamp(0.2, 0.8);
    final faceHeight = boxSize.height * split;
    final gameHeight = boxSize.height - faceHeight;
    final topFlex = (split * 1000).round().clamp(1, 999);
    final bottomFlex = (1000 - topFlex).clamp(1, 999);

    return Column(
      children: [
        Expanded(
          flex: topFlex,
          child: _buildStandardLayer(
            Size(boxSize.width, faceHeight),
            state.gamerLayout.faceScale,
            state.gamerLayout.faceX,
            state.gamerLayout.faceY,
          ),
        ),
        Expanded(
          flex: bottomFlex,
          child: _buildStandardLayer(
            Size(boxSize.width, gameHeight),
            state.gamerLayout.gameScale,
            state.gamerLayout.gameOffsetX,
            state.gamerLayout.gameOffsetY,
          ),
        ),
      ],
    );
  }

  Widget _buildStandardLayer(
    Size size,
    double scale,
    double offsetX,
    double offsetY,
  ) {
    final videoSize = controller.value.size;
    final isBlur = state.gamerLayout.backgroundFill == BackgroundFill.blur;
    return ClipRect(
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Stack(
          children: [
            if (isBlur)
              Positioned.fill(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: 6,
                    sigmaY: 6,
                    tileMode: TileMode.clamp,
                  ),
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: videoSize.width,
                      height: videoSize.height,
                      child: VideoPlayer(controller),
                    ),
                  ),
                ),
              ),
            Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..translateByDouble(
                  offsetX * size.width,
                  offsetY * size.height,
                  0.0,
                  1.0,
                )
                ..scaleByDouble(scale, scale, scale, 1.0),
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: videoSize.width,
                    height: videoSize.height,
                    child: VideoPlayer(controller),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyCanvas extends StatelessWidget {
  final bool loading;

  const _EmptyCanvas({required this.loading});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF12233B), Color(0xFF0A1423)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Center(
        child: loading
            ? const CircularProgressIndicator()
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: AppTheme.accentSoft,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: const Icon(
                      Icons.smart_display_outlined,
                      color: AppTheme.accent,
                      size: 34,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Belum ada video',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
              ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;

  const _Pill({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
      ),
    );
  }
}
