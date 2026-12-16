import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/subtitle/hop_bounce_preview.dart';
import 'package:klippod/ui/subtitle/typewriter_wipe_preview.dart';

/// Kartu preset caption ala Opus — preview animasi + judul.
class OpusCaptionPresetTile extends StatelessWidget {
  final String title;
  final String? note;
  final bool selected;
  final VoidCallback onTap;
  final Widget? previewChild;
  final bool compact;

  const OpusCaptionPresetTile({
    super.key,
    required this.title,
    this.note,
    required this.selected,
    required this.onTap,
    this.previewChild,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? AppTheme.accent.withValues(alpha: 0.45)
                : Colors.white.withValues(alpha: 0.08),
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: compact ? 56 : null,
              child: compact
                  ? Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF181B20),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child:
                          previewChild ??
                          OpusCaptionPresetPreview(title: title),
                    )
                  : Expanded(
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF181B20),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child:
                            previewChild ??
                            OpusCaptionPresetPreview(title: title),
                      ),
                    ),
            ),
            SizedBox(height: compact ? 6 : 8),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: compact ? 12 : null,
              ),
            ),
            if (!compact && note != null && note!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                note!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 11,
                  color: Colors.white54,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class OpusCaptionPresetPreview extends StatefulWidget {
  final String title;
  final SubtitleStyle? style;

  const OpusCaptionPresetPreview({super.key, required this.title, this.style});

  @override
  State<OpusCaptionPresetPreview> createState() =>
      _OpusCaptionPresetPreviewState();
}

class _OpusCaptionPresetPreviewState extends State<OpusCaptionPresetPreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final presetStyle = widget.style;
    final preset = presetStyle != null
        ? SubtitlePresetSpec(
            id: '',
            title: widget.title,
            note: '',
            style: presetStyle,
          )
        : kSubtitlePresetSpecs.firstWhere(
            (item) => item.title == widget.title,
            orElse: () => kSubtitlePresetSpecs.first,
          );
    final style = preset.style;
    final words = applySubtitleCase(
      'ayo mulai viral',
      style.caseTransform,
    ).split(' ');

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        final cursor = t * words.length;
        final activeIndex = cursor.floor().clamp(0, words.length - 1).toInt();
        if (style.captionStyle == SubtitleCaptionStyle.typewriterWipe) {
          final sample = words.join(' ');
          final runeCount = sample.runes.length;
          final revealed = (t * (runeCount + 1)).floor().clamp(0, runeCount);
          final caretOn = ((t * 1600) % 740) < 460;
          return Align(
            alignment: Alignment.bottomCenter,
            child: TypewriterWipePreviewText(
              text: sample,
              revealedRunes: revealed,
              caretVisible: caretOn,
              maxLines: 2,
              style:
                  (Theme.of(context).textTheme.bodySmall ?? const TextStyle())
                      .copyWith(
                        color: style.textColor,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
            ),
          );
        }
        if (style.captionStyle == SubtitleCaptionStyle.hopBounce) {
          return Align(
            alignment: Alignment.bottomCenter,
            child: HopBouncePreview(
              lines: [words.join(' ')],
              activeWordIndex: activeIndex,
              style:
                  Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: style.textColor,
                    fontWeight: FontWeight.w400,
                    fontSize: 13,
                    fontFamily: 'Anton',
                  ) ??
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontFamily: 'Anton',
                  ),
            ),
          );
        }
        final wordFrac = (cursor - activeIndex).clamp(0.06, 1.0);
        final ink = style.captionStyle == SubtitleCaptionStyle.inkUnderline;
        final marker = style.captionStyle == SubtitleCaptionStyle.markerPaint;
        return Align(
          alignment: Alignment.bottomCenter,
          child: ClipRect(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150, maxHeight: 54),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 4,
                  runSpacing: 6,
                  children: List.generate(words.length, (index) {
                    final active = index == activeIndex;
                    final scale = switch (style.captionStyle) {
                      SubtitleCaptionStyle.punchWord => active ? 1.12 : 1.0,
                      SubtitleCaptionStyle.punchReveal => active ? 1.12 : 1.0,
                      SubtitleCaptionStyle.borderPop => active ? 1.06 : 1.0,
                      SubtitleCaptionStyle.borderReveal => active ? 1.06 : 1.0,
                      SubtitleCaptionStyle.opusBeat => active ? 1.16 : 1.0,
                      _ => 1.0,
                    };
                    final bg = switch (style.captionStyle) {
                      SubtitleCaptionStyle.borderPop ||
                      SubtitleCaptionStyle.borderReveal ||
                      SubtitleCaptionStyle.opusBeat =>
                        active
                            ? style.activeBackgroundColor
                            : style.backgroundColor,
                      SubtitleCaptionStyle.inkUnderline => Colors.transparent,
                      _ => style.backgroundColor,
                    };
                    final fg = switch (style.captionStyle) {
                      SubtitleCaptionStyle.karaokeSweep =>
                        index <= activeIndex
                            ? style.activeTextColor
                            : style.textColor,
                      SubtitleCaptionStyle.punchWord ||
                      SubtitleCaptionStyle.punchReveal ||
                      SubtitleCaptionStyle.borderPop ||
                      SubtitleCaptionStyle.borderReveal ||
                      SubtitleCaptionStyle.opusBeat ||
                      SubtitleCaptionStyle.wordTilt ||
                      SubtitleCaptionStyle.fillFlash ||
                      SubtitleCaptionStyle.dualTone ||
                      SubtitleCaptionStyle.serifHaloStack ||
                      SubtitleCaptionStyle.appleMix ||
                      SubtitleCaptionStyle.roundedStory ||
                      SubtitleCaptionStyle.typewriterWipe =>
                        active ? style.activeTextColor : style.textColor,
                      SubtitleCaptionStyle.basic ||
                      SubtitleCaptionStyle.inkUnderline ||
                      SubtitleCaptionStyle.markerPaint ||
                      SubtitleCaptionStyle.hopBounce => style.textColor,
                    };
                    final barFactor = !ink
                        ? 0.0
                        : index < activeIndex
                        ? 1.0
                        : index == activeIndex
                        ? wordFrac
                        : 0.0;
                    final bandFactor = !marker
                        ? 0.0
                        : index < activeIndex
                        ? 1.0
                        : index == activeIndex
                        ? wordFrac
                        : 0.0;
                    return Transform.scale(
                      scale: scale,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(6),
                          boxShadow:
                              active &&
                                  style.captionStyle ==
                                      SubtitleCaptionStyle.borderPop
                              ? [
                                  BoxShadow(
                                    color: style.activeBackgroundColor
                                        .withValues(alpha: 0.45),
                                    blurRadius: 10,
                                    spreadRadius: 1,
                                  ),
                                ]
                              : null,
                        ),
                        child: marker
                            ? Stack(
                                alignment: Alignment.bottomLeft,
                                clipBehavior: Clip.none,
                                children: [
                                  if (bandFactor > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 1),
                                      child: Transform(
                                        alignment: Alignment.centerLeft,
                                        transform: Matrix4.skewX(-0.14),
                                        child: Container(
                                          width:
                                              words[index].length *
                                              6.2 *
                                              bandFactor,
                                          height: 3.5,
                                          color: style.activeBackgroundColor
                                              .withValues(
                                                alpha: index < activeIndex
                                                    ? 0.30
                                                    : 0.55,
                                              ),
                                        ),
                                      ),
                                    ),
                                  Text(
                                    words[index],
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: fg,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 11,
                                        ),
                                  ),
                                ],
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    words[index],
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: fg,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 11,
                                        ),
                                  ),
                                  if (ink)
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: Container(
                                        margin: const EdgeInsets.only(top: 2),
                                        height: 2,
                                        width:
                                            words[index].length * 6.2 * barFactor,
                                        color: barFactor <= 0
                                            ? Colors.transparent
                                            : style.activeBackgroundColor
                                                  .withValues(
                                                    alpha: index < activeIndex
                                                        ? 0.38
                                                        : 1,
                                                  ),
                                      ),
                                    ),
                                ],
                              ),
                      ),
                    );
                  }),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
