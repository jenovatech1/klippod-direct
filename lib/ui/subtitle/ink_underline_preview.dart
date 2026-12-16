import 'package:flutter/material.dart';

/// Editor preview for Ink Underline: white words, teal bar grows L→R
/// under the active word, spoken words keep a faded full bar.
class InkUnderlinePreview extends StatefulWidget {
  final List<String> lines;
  final int activeWordIndex;
  final TextStyle style;
  final Color barColor;

  const InkUnderlinePreview({
    super.key,
    required this.lines,
    required this.activeWordIndex,
    required this.style,
    required this.barColor,
  });

  @override
  State<InkUnderlinePreview> createState() => _InkUnderlinePreviewState();
}

class _InkUnderlinePreviewState extends State<InkUnderlinePreview>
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
  void didUpdateWidget(InkUnderlinePreview oldWidget) {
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
        final spans = <Widget>[];
        var index = 0;
        for (var li = 0; li < widget.lines.length; li++) {
          final toks = widget.lines[li]
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty)
              .toList();
          spans.add(
            Wrap(
              alignment: WrapAlignment.center,
              spacing: ((widget.style.fontSize ?? 14) * 0.16).clamp(2.0, 8.0),
              runSpacing: 4,
              children: [
                for (final tok in toks)
                  _word(tok, index++, _grow.value.clamp(0.06, 1.0)),
              ],
            ),
          );
        }
        return Column(mainAxisSize: MainAxisSize.min, children: spans);
      },
    );
  }

  Widget _word(String word, int index, double grow) {
    final spoken = index < widget.activeWordIndex;
    final active = index == widget.activeWordIndex;
    final factor = spoken ? 1.0 : (active ? grow : 0.0);
    final fs = widget.style.fontSize ?? 14;
    final full = word.length * fs * 0.55;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(word, style: widget.style),
        const SizedBox(height: 2),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: full * factor,
            height: (fs * 0.08).clamp(2.0, 6.0),
            color: factor <= 0
                ? Colors.transparent
                : widget.barColor.withValues(alpha: spoken ? 0.38 : 1),
          ),
        ),
      ],
    );
  }
}
