import 'package:flutter/material.dart';
import 'package:klippod/services/subtitle_marker_paint.dart';

/// Editor preview: white glyphs, butter-yellow skewed band on the lower
/// part of the active word, faded trail on spoken words.
class MarkerPaintPreview extends StatefulWidget {
  final List<String> lines;
  final int activeWordIndex;
  final TextStyle style;
  final Color bandColor;

  const MarkerPaintPreview({
    super.key,
    required this.lines,
    required this.activeWordIndex,
    required this.style,
    required this.bandColor,
  });

  @override
  State<MarkerPaintPreview> createState() => _MarkerPaintPreviewState();
}

class _MarkerPaintPreviewState extends State<MarkerPaintPreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _grow;

  @override
  void initState() {
    super.initState();
    _grow = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    )..repeat();
  }

  @override
  void didUpdateWidget(MarkerPaintPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeWordIndex != widget.activeWordIndex) {
      _grow.value = 0;
      _grow.repeat();
    }
  }

  @override
  void dispose() {
    _grow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _grow,
      builder: (context, _) {
        final rows = <Widget>[];
        var index = 0;
        for (final line in widget.lines) {
          final toks = line
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty)
              .toList();
          rows.add(
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 2,
              children: [
                for (final tok in toks)
                  _word(tok, index++, _grow.value.clamp(0.04, 1.0)),
              ],
            ),
          );
        }
        return Column(mainAxisSize: MainAxisSize.min, children: rows);
      },
    );
  }

  Widget _word(String word, int index, double grow) {
    final spoken = index < widget.activeWordIndex;
    final active = index == widget.activeWordIndex;
    final factor = spoken ? 1.0 : (active ? grow : 0.0);
    final fs = widget.style.fontSize ?? 16;
    return Stack(
      alignment: Alignment.bottomLeft,
      clipBehavior: Clip.none,
      children: [
        if (factor > 0)
          Padding(
            padding: EdgeInsets.only(bottom: fs * 0.08),
            child: Transform(
              alignment: Alignment.centerLeft,
              transform: Matrix4.skewX(kMarkerPaintFax),
              child: Container(
                width: word.length * fs * 0.52 * factor,
                height: fs * 0.32,
                color: widget.bandColor.withValues(alpha: spoken ? 0.30 : 0.55),
              ),
            ),
          ),
        Text(word, style: widget.style.copyWith(fontSize: fs)),
      ],
    );
  }
}
