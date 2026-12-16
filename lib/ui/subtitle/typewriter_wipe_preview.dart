import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Preview of a typewriter line: caret sits after [revealedRunes], and the
/// unread tail stays in the layout at alpha 0 so the caret does not jump
/// to the end of the full line.
class TypewriterWipePreviewText extends StatelessWidget {
  final String text;
  final int revealedRunes;
  final bool caretVisible;
  final TextStyle style;
  final TextAlign textAlign;
  final int maxLines;

  const TypewriterWipePreviewText({
    super.key,
    required this.text,
    required this.revealedRunes,
    required this.caretVisible,
    required this.style,
    this.textAlign = TextAlign.center,
    this.maxLines = 2,
  });

  @override
  Widget build(BuildContext context) {
    final runes = text.runes.toList();
    final n = revealedRunes.clamp(0, runes.length);
    final shown = String.fromCharCodes(runes.take(n));
    final hidden = String.fromCharCodes(runes.skip(n));
    final fontSize = style.fontSize ?? 14;
    final caretColor = style.color ?? Colors.white;
    final hasCap = RegExp('[A-Z]').hasMatch(text);
    final caretHeight = fontSize * (hasCap ? 0.70 : 0.55);
    return RichText(
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: style,
        children: [
          TextSpan(text: shown),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: Container(
              width: math.max(1.5, fontSize * 0.07),
              height: caretHeight,
              margin: const EdgeInsets.only(left: 1),
              color: caretVisible ? caretColor : Colors.transparent,
            ),
          ),
          if (hidden.isNotEmpty)
            TextSpan(
              text: hidden,
              style: style.copyWith(
                color: caretColor.withValues(alpha: 0),
                shadows: const [],
              ),
            ),
        ],
      ),
    );
  }
}
