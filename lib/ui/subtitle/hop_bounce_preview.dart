import 'package:flutter/material.dart';
import 'package:klippod/services/subtitle_hop_bounce.dart';

/// On-screen stand-in for hop-bounce. The burn path is ASS (`\move` + `\fscx`).
class HopBouncePreview extends StatefulWidget {
  final List<String> lines;
  final int activeWordIndex;
  final TextStyle style;

  const HopBouncePreview({
    super.key,
    required this.lines,
    required this.activeWordIndex,
    required this.style,
  });

  @override
  State<HopBouncePreview> createState() => _HopBouncePreviewState();
}

class _HopBouncePreviewState extends State<HopBouncePreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: kHopBounceAnimMs),
    )..forward();
  }

  @override
  void didUpdateWidget(HopBouncePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeWordIndex != widget.activeWordIndex) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fontSize = widget.style.fontSize ?? 14;
    final baseColor = widget.style.color ?? Colors.white;
    final rows = <List<Widget>>[];
    var index = 0;
    for (final line in widget.lines) {
      final words = line
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();
      if (words.isEmpty) continue;
      final row = <Widget>[];
      for (final word in words) {
        final i = index;
        final upcoming = i > widget.activeWordIndex;
        final active = i == widget.activeWordIndex;
        row.add(
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final pose = active
                  ? hopBouncePose(_controller.value)
                  : const HopBouncePose(dyEm: 0, scaleX: 1, scaleY: 1);
              return Transform.translate(
                offset: Offset(0, pose.dyEm * fontSize),
                child: Transform.scale(
                  alignment: Alignment.bottomCenter,
                  scaleX: pose.scaleX,
                  scaleY: pose.scaleY,
                  child: Text(
                    word,
                    style: widget.style.copyWith(
                      color: upcoming
                          ? baseColor.withValues(alpha: 0.55)
                          : baseColor,
                    ),
                  ),
                ),
              );
            },
          ),
        );
        index++;
      }
      rows.add(row);
    }

    if (rows.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in rows)
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: fontSize * 0.28,
            runSpacing: fontSize * 0.12,
            children: row,
          ),
      ],
    );
  }
}
