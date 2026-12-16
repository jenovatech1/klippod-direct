import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/clip_models.dart';
import '../../theme/app_theme.dart';

@immutable
class BrollTimelineBlock {
  final String id;
  final double startMs;
  final double endMs;
  final String label;
  final bool isVideo;
  final String? localPath;
  final String? query;

  const BrollTimelineBlock({
    required this.id,
    required this.startMs,
    required this.endMs,
    this.label = 'B-roll',
    this.isVideo = false,
    this.localPath,
    this.query,
  });
}

typedef BrollRangeChanged =
    void Function(String id, double startMs, double endMs);
typedef SubtitleRangeChanged =
    void Function(int index, double startMs, double endMs);

@immutable
class SceneTimelineBlock {
  final String id;
  final double startMs;
  final double endMs;
  final String label;

  const SceneTimelineBlock({
    required this.id,
    required this.startMs,
    required this.endMs,
    required this.label,
  });
}

class _LaneMetrics {
  static const gutter = 44.0;
  static const gap = 5.0;
  static const videoH = 38.0;
  static const brollH = 40.0;
  static const subtitleH = 34.0;
  static const bgmH = 24.0;

  final bool showBroll;
  final bool showSubtitles;
  final bool showBgm;

  const _LaneMetrics({
    required this.showBroll,
    required this.showSubtitles,
    required this.showBgm,
  });

  double get totalHeight {
    var h = videoH;
    if (showBroll) h += gap + brollH;
    if (showSubtitles) h += gap + subtitleH;
    if (showBgm) h += gap + bgmH;
    return h;
  }

  double get videoTop => 0;
  double get brollTop => videoTop + videoH + gap;
  double get subtitleTop {
    var top = videoTop + videoH + gap;
    if (showBroll) top += brollH + gap;
    return top;
  }

  double get bgmTop {
    var top = subtitleTop;
    if (showSubtitles) top += subtitleH + gap;
    return top;
  }
}

/// CapCut-style multi-lane timeline with horizontal scroll + zoom (px/sec).
class EditorTimelineStrip extends StatelessWidget {
  static const basePixelsPerSecond = 56.0;
  static const minPixelsPerSecond = 18.0;
  static const maxPixelsPerSecond = 220.0;

  final double playMs;
  final double durationMs;
  final double trimStartMs;
  final double trimEndMs;
  final double pixelsPerSecond;
  final ScrollController? scrollController;
  final bool hasBgm;
  final bool hasTitle;
  final bool hasSubtitles;
  final bool showBrollLane;
  final ValueChanged<double> onSeek;
  final ValueChanged<RangeValues>? onTrimChanged;
  final List<BrollTimelineBlock> brollBlocks;
  final List<SubtitleCue> subtitleCues;
  final String? selectedBrollId;
  final String? armedBrollId;
  final int? armedSubtitleIndex;
  final ValueChanged<String?>? onBrollSelected;
  final ValueChanged<String?>? onBrollArmed;
  final ValueChanged<int?>? onSubtitleArmed;
  final BrollRangeChanged? onBrollMoved;
  final BrollRangeChanged? onBrollResized;
  final List<SceneTimelineBlock> sceneBlocks;
  final String? selectedSceneId;
  final ValueChanged<String?>? onSceneSelected;
  final BrollRangeChanged? onSceneResized;
  final int? selectedSubtitleIndex;
  final ValueChanged<int?>? onSubtitleSelected;
  final SubtitleRangeChanged? onSubtitleMoved;
  final SubtitleRangeChanged? onSubtitleResized;

  const EditorTimelineStrip({
    super.key,
    required this.playMs,
    required this.durationMs,
    required this.trimStartMs,
    required this.trimEndMs,
    required this.onSeek,
    this.pixelsPerSecond = basePixelsPerSecond,
    this.scrollController,
    this.hasBgm = false,
    this.hasTitle = false,
    this.hasSubtitles = false,
    this.showBrollLane = false,
    this.onTrimChanged,
    this.brollBlocks = const [],
    this.subtitleCues = const [],
    this.selectedBrollId,
    this.armedBrollId,
    this.armedSubtitleIndex,
    this.onBrollSelected,
    this.onBrollArmed,
    this.onSubtitleArmed,
    this.onBrollMoved,
    this.onBrollResized,
    this.sceneBlocks = const [],
    this.selectedSceneId,
    this.onSceneSelected,
    this.onSceneResized,
    this.selectedSubtitleIndex,
    this.onSubtitleSelected,
    this.onSubtitleMoved,
    this.onSubtitleResized,
  });

  double _msToPx(double ms) => (ms / 1000) * pixelsPerSecond;

  @override
  Widget build(BuildContext context) {
    final dur = durationMs <= 0 ? 1.0 : durationMs;
    final showBroll = showBrollLane || brollBlocks.isNotEmpty;
    final showSubs =
        hasSubtitles ||
        subtitleCues.isNotEmpty ||
        onSubtitleSelected != null ||
        onSubtitleMoved != null ||
        onSubtitleResized != null;
    final lanes = _LaneMetrics(
      showBroll: showBroll,
      showSubtitles: showSubs,
      showBgm: hasBgm,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: lanes.totalHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: _LaneMetrics.gutter,
                height: lanes.totalHeight,
                child: Stack(
                  children: [
                    _LaneLabel(
                      'Video',
                      top: lanes.videoTop,
                      height: _LaneMetrics.videoH,
                    ),
                    if (showBroll)
                      _LaneLabel(
                        'B-roll',
                        top: lanes.brollTop,
                        height: _LaneMetrics.brollH,
                      ),
                    if (showSubs)
                      _LaneLabel(
                        'Subs',
                        top: lanes.subtitleTop,
                        height: _LaneMetrics.subtitleH,
                      ),
                    if (hasBgm)
                      _LaneLabel(
                        'BGM',
                        top: lanes.bgmTop,
                        height: _LaneMetrics.bgmH,
                      ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final viewport = constraints.maxWidth;
                    final contentWidth = math.max(viewport, _msToPx(dur));
                    return SingleChildScrollView(
                      controller: scrollController,
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                      child: SizedBox(
                        width: contentWidth,
                        height: lanes.totalHeight,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTapDown: (d) {
                                  onBrollSelected?.call(null);
                                  onBrollArmed?.call(null);
                                  onSceneSelected?.call(null);
                                  onSubtitleSelected?.call(null);
                                  onSubtitleArmed?.call(null);
                                  onSeek(
                                    _pxToMs(
                                      d.localPosition.dx,
                                      contentWidth,
                                      dur,
                                    ),
                                  );
                                },
                                child: CustomPaint(
                                  size: Size(contentWidth, lanes.totalHeight),
                                  painter: _LaneBackgroundPainter(
                                    lanes: lanes,
                                    playX: _msToPx(playMs),
                                    trimStartX: _msToPx(trimStartMs),
                                    trimEndX: _msToPx(trimEndMs),
                                    contentWidth: contentWidth,
                                    hasTitle: hasTitle,
                                  ),
                                ),
                              ),
                            ),
                            for (final block in sceneBlocks)
                              _SceneBlock(
                                block: block,
                                pixelsPerSecond: pixelsPerSecond,
                                durationMs: dur,
                                laneTop: lanes.videoTop,
                                laneHeight: _LaneMetrics.videoH,
                                selected: selectedSceneId == block.id,
                                onSelected: onSceneSelected,
                                onResized: onSceneResized,
                              ),
                            if (showBroll)
                              for (final block in brollBlocks)
                                _BrollBlock(
                                  block: block,
                                  pixelsPerSecond: pixelsPerSecond,
                                  durationMs: dur,
                                  laneTop: lanes.brollTop,
                                  laneHeight: _LaneMetrics.brollH,
                                  selected: selectedBrollId == block.id,
                                  armed: armedBrollId == block.id,
                                  onSelected: onBrollSelected,
                                  onArmed: onBrollArmed,
                                  onMoved: onBrollMoved,
                                  onResized: onBrollResized,
                                ),
                            if (showSubs)
                              for (var i = 0; i < subtitleCues.length; i++)
                                _SubtitleBlock(
                                  index: i,
                                  cue: subtitleCues[i],
                                  pixelsPerSecond: pixelsPerSecond,
                                  durationMs: dur,
                                  laneTop: lanes.subtitleTop,
                                  laneHeight: _LaneMetrics.subtitleH,
                                  selected: selectedSubtitleIndex == i,
                                  armed: armedSubtitleIndex == i,
                                  onSelected: onSubtitleSelected,
                                  onArmed: onSubtitleArmed,
                                  onMoved: onSubtitleMoved,
                                  onResized: onSubtitleResized,
                                ),
                            _PlayheadScrubber(
                              playMs: playMs,
                              durationMs: dur,
                              laneHeight: lanes.totalHeight,
                              pixelsPerSecond: pixelsPerSecond,
                              onSeek: onSeek,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        if (onTrimChanged != null) ...[
          const SizedBox(height: 4),
          RangeSlider(
            values: RangeValues(
              trimStartMs.clamp(0, dur),
              trimEndMs.clamp(0, dur),
            ),
            min: 0,
            max: dur,
            labels: RangeLabels(_fmt(trimStartMs), _fmt(trimEndMs)),
            onChanged: onTrimChanged,
          ),
        ],
        Row(
          children: [
            Text(_fmt(playMs), style: Theme.of(context).textTheme.labelSmall),
            const Spacer(),
            if (showBroll)
              const _LaneChip(label: 'B-roll', color: Color(0xFF8B5CF6)),
            if (hasBgm) const _LaneChip(label: 'BGM', color: Color(0xFF72F5FF)),
            if (hasTitle)
              const _LaneChip(label: 'Title', color: Color(0xFFFFD84D)),
            if (showSubs)
              const _LaneChip(label: 'Subs', color: Color(0xFFFF4FD8)),
            const SizedBox(width: 8),
            Text(_fmt(dur), style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ],
    );
  }

  static double _pxToMs(double px, double contentWidth, double durationMs) {
    if (contentWidth <= 0) return 0;
    return (px / contentWidth * durationMs).clamp(0, durationMs);
  }

  static String _fmt(double ms) {
    final total = (ms / 1000).floor();
    final m = total ~/ 60;
    final s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

class _PlayheadScrubber extends StatelessWidget {
  final double playMs;
  final double durationMs;
  final double laneHeight;
  final double pixelsPerSecond;
  final ValueChanged<double> onSeek;

  const _PlayheadScrubber({
    required this.playMs,
    required this.durationMs,
    required this.laneHeight,
    required this.pixelsPerSecond,
    required this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    final x = (playMs / 1000) * pixelsPerSecond;
    return Positioned(
      left: math.max(0, x - 14),
      top: 0,
      width: 28,
      height: laneHeight,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: (details) {
          final deltaMs = details.delta.dx / pixelsPerSecond * 1000;
          onSeek((playMs + deltaMs).clamp(0, durationMs));
        },
        child: Center(
          child: Container(
            width: 2,
            height: laneHeight,
            color: Colors.white.withValues(alpha: 0.95),
          ),
        ),
      ),
    );
  }
}

class _LaneLabel extends StatelessWidget {
  final String text;
  final double top;
  final double height;

  const _LaneLabel(this.text, {required this.top, required this.height});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: top,
      left: 0,
      right: 0,
      height: height,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 9,
            color: Colors.white54,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _LaneBackgroundPainter extends CustomPainter {
  final _LaneMetrics lanes;
  final double playX;
  final double trimStartX;
  final double trimEndX;
  final double contentWidth;
  final bool hasTitle;

  _LaneBackgroundPainter({
    required this.lanes,
    required this.playX,
    required this.trimStartX,
    required this.trimEndX,
    required this.contentWidth,
    required this.hasTitle,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _drawLane(
      canvas,
      size.width,
      lanes.videoTop,
      _LaneMetrics.videoH,
      const Color(0xFF2A2D3A),
    );
    final sel = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        trimStartX,
        lanes.videoTop,
        (trimEndX - trimStartX).clamp(4, contentWidth - trimStartX),
        _LaneMetrics.videoH,
      ),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      sel,
      Paint()..color = AppTheme.accent.withValues(alpha: 0.45),
    );

    if (lanes.showBroll) {
      _drawLane(
        canvas,
        size.width,
        lanes.brollTop,
        _LaneMetrics.brollH,
        const Color(0xFF8B5CF6).withValues(alpha: 0.14),
      );
    }
    if (lanes.showSubtitles) {
      _drawLane(
        canvas,
        size.width,
        lanes.subtitleTop,
        _LaneMetrics.subtitleH,
        const Color(0xFFFF4FD8).withValues(alpha: 0.14),
      );
    }
    if (lanes.showBgm) {
      _drawLane(
        canvas,
        size.width,
        lanes.bgmTop,
        _LaneMetrics.bgmH,
        const Color(0xFF72F5FF).withValues(alpha: 0.14),
      );
    }
    if (hasTitle) {
      canvas.drawCircle(
        Offset(trimStartX + 8, lanes.videoTop - 3),
        4,
        Paint()..color = const Color(0xFFFFD84D),
      );
    }
    canvas.drawLine(
      Offset(playX.clamp(0, size.width), 0),
      Offset(playX.clamp(0, size.width), size.height),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2,
    );
  }

  void _drawLane(
    Canvas canvas,
    double width,
    double top,
    double height,
    Color color,
  ) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, top, width, height),
        const Radius.circular(6),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _LaneBackgroundPainter oldDelegate) {
    return playX != oldDelegate.playX ||
        trimStartX != oldDelegate.trimStartX ||
        trimEndX != oldDelegate.trimEndX ||
        contentWidth != oldDelegate.contentWidth ||
        hasTitle != oldDelegate.hasTitle ||
        lanes.showBroll != oldDelegate.lanes.showBroll ||
        lanes.showSubtitles != oldDelegate.lanes.showSubtitles ||
        lanes.showBgm != oldDelegate.lanes.showBgm;
  }
}

class _SceneBlock extends StatelessWidget {
  final SceneTimelineBlock block;
  final double pixelsPerSecond;
  final double durationMs;
  final double laneTop;
  final double laneHeight;
  final bool selected;
  final ValueChanged<String?>? onSelected;
  final BrollRangeChanged? onResized;

  const _SceneBlock({
    required this.block,
    required this.pixelsPerSecond,
    required this.durationMs,
    required this.laneTop,
    required this.laneHeight,
    required this.selected,
    this.onSelected,
    this.onResized,
  });

  @override
  Widget build(BuildContext context) {
    final geom = _blockGeometry(
      block.startMs,
      block.endMs,
      pixelsPerSecond,
      durationMs,
    );
    return Positioned(
      left: geom.left,
      top: laneTop,
      width: geom.width,
      height: laneHeight,
      child: _TrackBlockShell(
        key: ValueKey('scene-block-${block.id}'),
        selected: selected,
        armed: selected && onResized != null,
        color: AppTheme.accent.withValues(alpha: selected ? 0.92 : 0.55),
        onTap: () => onSelected?.call(block.id),
        onMoved: null,
        onResizedStart: selected && onResized != null
            ? (dx) => onResized?.call(
                block.id,
                (geom.start + dx / pixelsPerSecond * 1000).clamp(
                  0.0,
                  geom.end - 250,
                ),
                geom.end,
              )
            : null,
        onResizedEnd: selected && onResized != null
            ? (dx) => onResized?.call(
                block.id,
                geom.start,
                (geom.end + dx / pixelsPerSecond * 1000).clamp(
                  geom.start + 250,
                  durationMs,
                ),
              )
            : null,
        child: Center(
          child: Text(
            block.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}

class _SubtitleBlock extends StatelessWidget {
  final int index;
  final SubtitleCue cue;
  final double pixelsPerSecond;
  final double durationMs;
  final double laneTop;
  final double laneHeight;
  final bool selected;
  final bool armed;
  final ValueChanged<int?>? onSelected;
  final ValueChanged<int?>? onArmed;
  final SubtitleRangeChanged? onMoved;
  final SubtitleRangeChanged? onResized;

  const _SubtitleBlock({
    required this.index,
    required this.cue,
    required this.pixelsPerSecond,
    required this.durationMs,
    required this.laneTop,
    required this.laneHeight,
    required this.selected,
    this.armed = false,
    this.onSelected,
    this.onArmed,
    this.onMoved,
    this.onResized,
  });

  @override
  Widget build(BuildContext context) {
    final start = cue.start.inMilliseconds.clamp(0, durationMs).toDouble();
    final end = cue.end.inMilliseconds.clamp(start + 1, durationMs).toDouble();
    final geom = _blockGeometry(start, end, pixelsPerSecond, durationMs);
    final preview = cue.text.trim().isEmpty ? '…' : cue.text.trim();
    return Positioned(
      left: geom.left,
      top: laneTop,
      width: geom.width,
      height: laneHeight,
      child: _TrackBlockShell(
        key: ValueKey('subtitle-block-$index'),
        selected: selected,
        armed: armed,
        color: const Color(
          0xFFFF4FD8,
        ).withValues(alpha: selected ? 0.95 : 0.75),
        onTap: () => onSelected?.call(index),
        onDoubleTap: onArmed == null ? null : () => onArmed?.call(index),
        onMoved: armed && onMoved != null
            ? (dx) {
                final span = geom.end - geom.start;
                final deltaMs = dx / pixelsPerSecond * 1000;
                final nextStart = (geom.start + deltaMs).clamp(
                  0.0,
                  durationMs - span,
                );
                onMoved?.call(index, nextStart, nextStart + span);
              }
            : null,
        onResizedStart: armed && onResized != null
            ? (dx) {
                final deltaMs = dx / pixelsPerSecond * 1000;
                onResized?.call(
                  index,
                  (geom.start + deltaMs).clamp(0.0, geom.end - 120),
                  geom.end,
                );
              }
            : null,
        onResizedEnd: armed && onResized != null
            ? (dx) {
                final deltaMs = dx / pixelsPerSecond * 1000;
                onResized?.call(
                  index,
                  geom.start,
                  (geom.end + deltaMs).clamp(geom.start + 120, durationMs),
                );
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : Colors.white70,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BrollBlock extends StatelessWidget {
  static const _minDurationMs = 200.0;

  final BrollTimelineBlock block;
  final double pixelsPerSecond;
  final double durationMs;
  final double laneTop;
  final double laneHeight;
  final bool selected;
  final bool armed;
  final ValueChanged<String?>? onSelected;
  final ValueChanged<String?>? onArmed;
  final BrollRangeChanged? onMoved;
  final BrollRangeChanged? onResized;

  const _BrollBlock({
    required this.block,
    required this.pixelsPerSecond,
    required this.durationMs,
    required this.laneTop,
    required this.laneHeight,
    required this.selected,
    this.armed = false,
    this.onSelected,
    this.onArmed,
    this.onMoved,
    this.onResized,
  });

  @override
  Widget build(BuildContext context) {
    final geom = _blockGeometry(
      block.startMs,
      block.endMs,
      pixelsPerSecond,
      durationMs,
    );
    final path = block.localPath;
    final hasThumb =
        path != null &&
        path.isNotEmpty &&
        !block.isVideo &&
        File(path).existsSync();

    return Positioned(
      left: geom.left,
      top: laneTop,
      width: geom.width,
      height: laneHeight,
      child: _TrackBlockShell(
        key: ValueKey('broll-block-${block.id}'),
        selected: selected,
        armed: armed,
        color: const Color(
          0xFF8B5CF6,
        ).withValues(alpha: selected ? 0.96 : 0.78),
        onTap: () => onSelected?.call(block.id),
        onDoubleTap: onArmed == null ? null : () => onArmed?.call(block.id),
        onMoved: armed && onMoved != null
            ? (dx) {
                final span = geom.end - geom.start;
                final deltaMs = dx / pixelsPerSecond * 1000;
                final nextStart = (geom.start + deltaMs).clamp(
                  0.0,
                  durationMs - span,
                );
                onMoved?.call(block.id, nextStart, nextStart + span);
              }
            : null,
        onResizedStart: armed && onResized != null
            ? (dx) {
                final deltaMs = dx / pixelsPerSecond * 1000;
                final next = (geom.start + deltaMs).clamp(
                  0.0,
                  geom.end - _minDurationMs,
                );
                onResized?.call(block.id, next, geom.end);
              }
            : null,
        onResizedEnd: armed && onResized != null
            ? (dx) {
                final deltaMs = dx / pixelsPerSecond * 1000;
                final next = (geom.end + deltaMs).clamp(
                  geom.start + _minDurationMs,
                  durationMs,
                );
                onResized?.call(block.id, geom.start, next);
              }
            : null,
        resizeLeftKey: ValueKey('broll-left-${block.id}'),
        resizeRightKey: ValueKey('broll-right-${block.id}'),
        child: Row(
          children: [
            if (hasThumb)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.file(
                  File(path),
                  width: laneHeight - 6,
                  height: laneHeight - 6,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => _icon(),
                ),
              )
            else
              _icon(),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    block.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (block.query != null && block.query!.isNotEmpty)
                    Text(
                      block.query!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 8,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _icon() {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Icon(
        block.isVideo ? Icons.videocam_rounded : Icons.image_rounded,
        size: 16,
        color: Colors.white70,
      ),
    );
  }
}

class _TrackBlockShell extends StatelessWidget {
  final bool selected;
  final bool armed;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final ValueChanged<double>? onMoved;
  final ValueChanged<double>? onResizedStart;
  final ValueChanged<double>? onResizedEnd;
  final Widget child;
  final Key? resizeLeftKey;
  final Key? resizeRightKey;

  const _TrackBlockShell({
    super.key,
    required this.selected,
    this.armed = false,
    required this.color,
    required this.onTap,
    required this.child,
    this.onDoubleTap,
    this.onMoved,
    this.onResizedStart,
    this.onResizedEnd,
    this.resizeLeftKey,
    this.resizeRightKey,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onHorizontalDragUpdate:
          onMoved == null ? null : (details) => onMoved?.call(details.delta.dx),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: armed
                ? const Color(0xFFFFD54F)
                : (selected ? Colors.white : Colors.white24),
            width: armed ? 2.5 : (selected ? 2 : 1),
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: child,
            ),
            if (armed && onResizedStart != null)
              Align(
                alignment: Alignment.centerLeft,
                child: _ResizeHandle(
                  key: resizeLeftKey,
                  onDrag: (dx) => onResizedStart?.call(dx),
                ),
              ),
            if (armed && onResizedEnd != null)
              Align(
                alignment: Alignment.centerRight,
                child: _ResizeHandle(
                  key: resizeRightKey,
                  onDrag: (dx) => onResizedEnd?.call(dx),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BlockGeometry {
  final double start;
  final double end;
  final double left;
  final double width;

  const _BlockGeometry({
    required this.start,
    required this.end,
    required this.left,
    required this.width,
  });
}

_BlockGeometry _blockGeometry(
  double startMs,
  double endMs,
  double pixelsPerSecond,
  double durationMs,
) {
  final start = startMs.clamp(0.0, durationMs);
  final end = endMs.clamp(start + 1, durationMs);
  final left = (start / 1000) * pixelsPerSecond;
  final width = math.max(24.0, ((end - start) / 1000) * pixelsPerSecond);
  return _BlockGeometry(start: start, end: end, left: left, width: width);
}

class _LaneChip extends StatelessWidget {
  final String label;
  final Color color;
  const _LaneChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _ResizeHandle extends StatelessWidget {
  final ValueChanged<double> onDrag;

  const _ResizeHandle({super.key, required this.onDrag});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (details) => onDrag(details.delta.dx),
      child: Container(
        width: 16,
        alignment: Alignment.center,
        child: Container(
          width: 4,
          height: 22,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}
