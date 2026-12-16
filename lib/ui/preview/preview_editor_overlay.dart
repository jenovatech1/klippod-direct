import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/rounded_video.dart';
import 'package:klippod/services/rounded_story.dart';
import 'package:klippod/services/subtitle_typewriter_wipe.dart';
import 'package:klippod/ui/preview/move_resize_box.dart';
import 'package:klippod/ui/preview/preview_safe_guides.dart';
import 'package:klippod/utils/safe_zone.dart';
import 'package:klippod/ui/subtitle/hop_bounce_preview.dart';
import 'package:klippod/ui/subtitle/ink_underline_preview.dart';
import 'package:klippod/ui/subtitle/marker_paint_preview.dart';
import 'package:klippod/ui/subtitle/typewriter_wipe_preview.dart';
import 'package:klippod/utils/text_utils.dart';
import 'package:klippod/services/stamp_slam.dart';
import 'package:klippod/services/title_hook_motion.dart';
import 'package:klippod/utils/title_card_layout.dart';
import 'package:klippod/utils/overlay_text_layout.dart';

/// Urutan sisi Rounded Story (sama desktop / roundedStoryPlan).
const _kRoundedStorySides = ['right', 'left', 'bottom', 'right'];

const String _kRenderOverlayFontFamily = 'RobotoRender';

class PreviewEditorOverlay extends StatelessWidget {
  final Size boxSize;
  final bool showLogo;
  final Widget? logoWidget;
  final double logoX;
  final double logoY;
  final double logoWidth;
  final ValueChanged<Offset> onLogoMove;
  final ValueChanged<double> onLogoResize;
  final bool showText;
  final double textX;
  final double textY;
  final double textWidth;
  final String overlayText;
  final OverlayTextTemplate textTemplate;
  final double imageOpacity;
  final double textOpacity;
  final double currentPositionMs;
  final bool textSelected;
  final VoidCallback onTextTap;
  final bool logoSelected;
  final VoidCallback onLogoTap;
  final bool textShowFullDuration;
  final Duration? textStart;
  final Duration? textEnd;
  final bool logoShowFullDuration;
  final Duration? logoStart;
  final Duration? logoEnd;
  final VoidCallback? onLogoInteractionStart;
  final VoidCallback? onLogoInteractionEnd;
  final ValueChanged<Offset> onTextMove;
  final ValueChanged<double> onTextResize;
  final VoidCallback? onTextInteractionStart;
  final VoidCallback? onTextInteractionEnd;
  final bool includeSubtitles;
  final double subtitleOffset;
  final ValueChanged<Offset> onSubtitleDrag;
  final SubtitleStyle? subtitleStyle;
  final String subtitleText;
  final int subtitleActiveWordIndex;
  final bool renderTextFromPipeline;
  final bool renderLogoFromPipeline;
  final bool showTitleCard;
  final String titleCardText;
  final double titleCardX;
  final double titleCardY;
  final double titleCardWidth;
  final double titleCardOpacity;
  final bool titleCardSelected;
  final ClipTitleTemplateId titleStyle;

  /// Detik relatif awal klip. Dipakai Stamp Slam untuk mengulang animasi
  /// saat playhead kembali ke awal.
  final double titleClockMs;
  final VoidCallback? onTitleCardTap;
  final ValueChanged<Offset>? onTitleCardMove;
  final ValueChanged<double>? onTitleCardResize;
  final SideShadeConfig? sideShade;
  final SafeZonePlatform safeZonePlatform;

  const PreviewEditorOverlay({
    super.key,
    required this.boxSize,
    required this.showLogo,
    required this.logoWidget,
    required this.logoX,
    required this.logoY,
    required this.logoWidth,
    required this.onLogoMove,
    required this.onLogoResize,
    required this.showText,
    required this.textX,
    required this.textY,
    required this.textWidth,
    required this.overlayText,
    required this.textTemplate,
    required this.imageOpacity,
    required this.textOpacity,
    required this.currentPositionMs,
    required this.textSelected,
    required this.onTextTap,
    required this.logoSelected,
    required this.onLogoTap,
    required this.textShowFullDuration,
    required this.textStart,
    required this.textEnd,
    this.logoShowFullDuration = true,
    this.logoStart,
    this.logoEnd,
    this.onLogoInteractionStart,
    this.onLogoInteractionEnd,
    required this.onTextMove,
    required this.onTextResize,
    this.onTextInteractionStart,
    this.onTextInteractionEnd,
    required this.includeSubtitles,
    required this.subtitleOffset,
    required this.onSubtitleDrag,
    this.subtitleStyle,
    this.subtitleText = '',
    this.subtitleActiveWordIndex = 0,
    this.renderTextFromPipeline = false,
    this.renderLogoFromPipeline = false,
    this.showTitleCard = false,
    this.titleCardText = '',
    this.titleCardX = 0.50,
    this.titleCardY = 0.50,
    this.titleCardWidth = 0.86,
    this.titleCardOpacity = 0.95,
    this.titleCardSelected = false,
    this.titleStyle = ClipTitleTemplateId.whiteCard,
    this.titleClockMs = 0,
    this.onTitleCardTap,
    this.onTitleCardMove,
    this.onTitleCardResize,
    this.sideShade,
    this.safeZonePlatform = SafeZonePlatform.tiktok,
  });

  @override
  Widget build(BuildContext context) {
    final template = overlayTextTemplateSpec(textTemplate);
    final displayText = overlayText.isEmpty ? template.sample : overlayText;
    final textMetrics = OverlayTextLayout.fit(
      text: template.uppercase ? displayText.toUpperCase() : displayText,
      frameWidth: boxSize.width,
      widthFraction: textWidth,
    );
    final renderedText = textMetrics.text;
    final visible = _isTextVisible();
    final animated = _animationValues(template);
    final horizontalPadding = template.useSolidBox ? 8.0 : 0.0;
    final verticalPadding = template.useSolidBox ? 5.0 : 0.0;
    const textRadius = 0.0;
    final previewFontSize = textMetrics.fontSize;
    final strokeWidth = template.useGlow ? 3.0 : 1.4;
    final fillStyle = TextStyle(
      fontSize: previewFontSize,
      fontFamily: _kRenderOverlayFontFamily,
      fontWeight: FontWeight.w700,
      color: template.textColor.withValues(alpha: animated.opacity),
      shadows: [
        Shadow(
          color: template.strokeColor.withValues(
            alpha: template.useGlow ? 0.8 : animated.opacity,
          ),
          blurRadius: template.useGlow ? 12 : 0,
          offset: Offset(
            template.useGlow ? 1.8 : 0.7,
            template.useGlow ? 1.8 : 0.7,
          ),
        ),
      ],
    );
    final strokeStyle = fillStyle.copyWith(
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..color = template.strokeColor.withValues(alpha: animated.opacity),
      color: null,
      shadows: null,
    );
    final contentWidth = textMetrics.width + (horizontalPadding * 2);
    final contentHeight = textMetrics.height + (verticalPadding * 2);
    final actualTextBoxWidth = contentWidth.clamp(1.0, boxSize.width * 0.95);
    final actualTextBoxHeight = math.max(
      contentHeight,
      previewFontSize + (verticalPadding * 2),
    );
    return Stack(
      children: [
        PreviewSafeGuides(boxSize: boxSize, platform: safeZonePlatform),
        if (showLogo && _isLogoVisible())
          MoveResizeBox(
            pos: Offset(logoX * boxSize.width, logoY * boxSize.height),
            size: Size(boxSize.width * logoWidth, boxSize.width * logoWidth),
            minSize: 40,
            maxSize: boxSize.width * 0.95,
            onMove: onLogoMove,
            onResize: onLogoResize,
            selected: logoSelected,
            minimalSelectionChrome: renderLogoFromPipeline,
            onTap: onLogoTap,
            onInteractionStart: onLogoInteractionStart,
            onInteractionEnd: onLogoInteractionEnd,
            child: renderLogoFromPipeline
                ? const SizedBox.expand()
                : logoWidget == null
                ? null
                : ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Opacity(
                      opacity: imageOpacity.clamp(0.0, 1.0),
                      child: logoWidget,
                    ),
                  ),
          ),
        if (showText && visible)
          MoveResizeBox(
            pos: Offset(
              (textX * boxSize.width) - horizontalPadding,
              (textY * boxSize.height) - verticalPadding + animated.offsetY,
            ),
            size: Size(actualTextBoxWidth, actualTextBoxHeight),
            minWidth: 40,
            minHeight: 24,
            maxSize: boxSize.width * 0.95,
            onMove: onTextMove,
            onResize: onTextResize,
            selected: textSelected,
            minimalSelectionChrome: renderTextFromPipeline,
            horizontalResizeOnly: true,
            onTap: onTextTap,
            onInteractionStart: onTextInteractionStart,
            onInteractionEnd: onTextInteractionEnd,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: verticalPadding,
              ),
              decoration: BoxDecoration(
                color: renderTextFromPipeline
                    ? Colors.transparent
                    : template.useSolidBox
                    ? template.backgroundColor.withValues(
                        alpha: textOpacity.clamp(0.0, 1.0) * animated.opacity,
                      )
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(textRadius),
                boxShadow: renderTextFromPipeline
                    ? null
                    : template.useGlow
                    ? [
                        BoxShadow(
                          color: template.strokeColor.withValues(alpha: 0.35),
                          blurRadius: 14,
                          spreadRadius: 2,
                        ),
                      ]
                    : null,
              ),
              child: Align(
                alignment: Alignment.center,
                child: renderTextFromPipeline
                    ? const SizedBox.expand()
                    : _RenderMatchedText(
                        text: renderedText,
                        fillStyle: fillStyle,
                        strokeStyle: strokeStyle,
                      ),
              ),
            ),
          ),
        if (showTitleCard) _buildTitleCardLayer(),
        if (sideShade != null) _buildSideShadeLayer(),
        if (includeSubtitles)
          SubtitleStyleLivePreview(
            subtitleOffset: subtitleOffset,
            boxSize: boxSize,
            style: subtitleStyle,
            text: subtitleText,
            activeWordIndex: subtitleActiveWordIndex,
            onDrag: onSubtitleDrag,
            leftAnchored:
                subtitleStyle?.captionStyle ==
                SubtitleCaptionStyle.serifHaloStack,
          ),
      ],
    );
  }

  Widget _buildSideShadeLayer() {
    final shade = sideShade!;
    final width = boxSize.width * shade.widthFrac.clamp(0.12, 0.7);
    final opacity = shade.opacity.clamp(0.05, 0.95);
    final isLeft = shade.side == SideShadeSide.left;
    return Positioned(
      left: isLeft ? 0 : null,
      right: isLeft ? null : 0,
      top: 0,
      bottom: 0,
      width: width,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: isLeft ? Alignment.centerLeft : Alignment.centerRight,
              end: isLeft ? Alignment.centerRight : Alignment.centerLeft,
              colors: [
                Colors.black.withValues(alpha: opacity),
                Colors.transparent,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTitleCardLayer() {
    final template = overlayTextTemplateSpec(OverlayTextTemplate.hookBold);
    final raw = titleCardText.isEmpty ? template.sample : titleCardText;
    final metrics = TitleCardLayout.fitForDisplay(
      rawText: raw,
      displayFrameWidth: boxSize.width,
      titleWidthFrac: titleCardWidth,
      uppercase: template.uppercase,
    );
    final displayText = metrics.displayText.isEmpty
        ? (template.uppercase ? raw.toUpperCase() : raw)
        : metrics.displayText;
    if (titleStyle == ClipTitleTemplateId.stampSlam) {
      return _StampSlamLive(
        clockMs: titleClockMs,
        selected: titleCardSelected,
        frameWidth: boxSize.width,
        boxW: metrics.boxWidth.clamp(1.0, boxSize.width * 0.95),
        boxH: metrics.boxHeight,
        anchor: Offset(
          (titleCardX * boxSize.width) -
              (metrics.boxWidth.clamp(1.0, boxSize.width * 0.95) / 2),
          (titleCardY * boxSize.height) - (metrics.boxHeight / 2),
        ),
        maxSize: boxSize.width * 0.95,
        opacity: titleCardOpacity.clamp(0.0, 1.0),
        text: displayText,
        fontSize: metrics.fontSize,
        padH: metrics.padH,
        padV: metrics.padV,
        radius: metrics.boxRadius * 0.7,
        onMove: onTitleCardMove ?? (_) {},
        onResize: onTitleCardResize ?? (_) {},
        onTap: onTitleCardTap ?? () {},
      );
    }
    if (titleStyle == ClipTitleTemplateId.ketik ||
        titleStyle == ClipTitleTemplateId.glitch) {
      return _TitleMotionLive(
        style: titleStyle,
        clockMs: titleClockMs,
        selected: titleCardSelected,
        boxW: metrics.boxWidth.clamp(1.0, boxSize.width * 0.95),
        boxH: metrics.boxHeight,
        anchor: Offset(
          (titleCardX * boxSize.width) -
              (metrics.boxWidth.clamp(1.0, boxSize.width * 0.95) / 2),
          (titleCardY * boxSize.height) - (metrics.boxHeight / 2),
        ),
        maxSize: boxSize.width * 0.95,
        opacity: titleCardOpacity.clamp(0.0, 1.0),
        text: displayText,
        fontSize: metrics.fontSize,
        padH: metrics.padH,
        padV: metrics.padV,
        onMove: onTitleCardMove ?? (_) {},
        onResize: onTitleCardResize ?? (_) {},
        onTap: onTitleCardTap ?? () {},
      );
    }
    final textColor = switch (titleStyle) {
      ClipTitleTemplateId.whiteCard ||
      ClipTitleTemplateId.keywordPop => const Color(0xFF111111),
      ClipTitleTemplateId.stampSlam => const Color(StampSlam.ink),
      ClipTitleTemplateId.glitch => const Color(0xFFE8FFF8),
      _ => const Color(0xFFFFFFFF),
    };
    final strokeWidth = switch (titleStyle) {
      ClipTitleTemplateId.stroke ||
      ClipTitleTemplateId.ketik ||
      ClipTitleTemplateId.glitch => 4.0,
      _ => 0.0,
    };
    final boxColor = switch (titleStyle) {
      ClipTitleTemplateId.whiteCard ||
      ClipTitleTemplateId.keywordPop => const Color(0xFFFFFFFF),
      ClipTitleTemplateId.blackCard => const Color(0xFF111111),
      ClipTitleTemplateId.stampSlam => const Color(StampSlam.paper),
      ClipTitleTemplateId.highlighter ||
      ClipTitleTemplateId.stroke ||
      ClipTitleTemplateId.ketik ||
      ClipTitleTemplateId.glitch => Colors.transparent,
    };
    final fillStyle = TextStyle(
      fontSize: metrics.fontSize,
      fontFamily: TitleCardLayout.fontFamily,
      fontWeight: FontWeight.w900,
      letterSpacing: TitleCardLayout.letterSpacing,
      height: TitleCardLayout.lineHeight,
      color: textColor.withValues(alpha: titleCardOpacity.clamp(0.0, 1.0)),
    );
    final strokeStyle = fillStyle.copyWith(
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..color = const Color(
          0xFF111111,
        ).withValues(alpha: titleCardOpacity.clamp(0.0, 1.0)),
      color: null,
      shadows: null,
    );
    final actualTextBoxWidth = metrics.boxWidth.clamp(
      1.0,
      boxSize.width * 0.95,
    );
    final actualTextBoxHeight = metrics.boxHeight;
    // textPos = pusat title card (match burn path).
    return MoveResizeBox(
      pos: Offset(
        (titleCardX * boxSize.width) - (actualTextBoxWidth / 2),
        (titleCardY * boxSize.height) - (actualTextBoxHeight / 2),
      ),
      size: Size(actualTextBoxWidth, actualTextBoxHeight),
      minWidth: 56,
      minHeight: 32,
      maxSize: boxSize.width * 0.95,
      onMove: onTitleCardMove ?? (_) {},
      onResize: onTitleCardResize ?? (_) {},
      selected: titleCardSelected,
      horizontalResizeOnly: true,
      onTap: onTitleCardTap ?? () {},
      child: Container(
        width: actualTextBoxWidth,
        height: actualTextBoxHeight,
        padding: EdgeInsets.symmetric(
          horizontal: metrics.padH,
          vertical: metrics.padV,
        ),
        decoration: BoxDecoration(
          color: boxColor.withValues(alpha: titleCardOpacity.clamp(0.0, 1.0)),
          borderRadius: BorderRadius.circular(
            boxColor == Colors.transparent ? 0 : metrics.boxRadius,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (titleStyle == ClipTitleTemplateId.highlighter)
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  height: 10,
                  margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                    color: const Color(
                      0xFFFFF176,
                    ).withValues(alpha: titleCardOpacity.clamp(0.0, 1.0)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            _RenderMatchedText(
              text: displayText,
              fillStyle: fillStyle,
              strokeStyle: strokeStyle,
            ),
          ],
        ),
      ),
    );
  }

  bool _isLogoVisible() {
    if (logoShowFullDuration) return true;
    final now = Duration(milliseconds: currentPositionMs.round());
    final start = logoStart ?? Duration.zero;
    final end = logoEnd ?? const Duration(days: 1);
    return now >= start && now <= end;
  }

  bool _isTextVisible() {
    if (textShowFullDuration) return true;
    final now = Duration(milliseconds: currentPositionMs.round());
    final start = textStart ?? Duration.zero;
    final end = textEnd ?? const Duration(days: 1);
    return now >= start && now <= end;
  }

  _OverlayAnimationState _animationValues(OverlayTextTemplateSpec template) {
    if (textShowFullDuration) {
      return const _OverlayAnimationState(opacity: 1, scale: 1, offsetY: 0);
    }
    final start = textShowFullDuration
        ? Duration.zero
        : (textStart ?? Duration.zero);
    final elapsedMs = (currentPositionMs - start.inMilliseconds)
        .clamp(0, 350)
        .toDouble();
    final t = (elapsedMs / 350).clamp(0.0, 1.0);
    return switch (template.animation) {
      OverlayTextAnimation.none => const _OverlayAnimationState(
        opacity: 1,
        scale: 1,
        offsetY: 0,
      ),
      OverlayTextAnimation.fadeIn => _OverlayAnimationState(
        opacity: t,
        scale: 1,
        offsetY: 0,
      ),
      OverlayTextAnimation.popIn => _OverlayAnimationState(
        opacity: t,
        scale: 1,
        offsetY: 0,
      ),
      OverlayTextAnimation.slideUp => _OverlayAnimationState(
        opacity: t,
        scale: 1,
        offsetY: (1 - t) * 18,
      ),
    };
  }
}

class _OverlayAnimationState {
  final double opacity;
  final double scale;
  final double offsetY;

  const _OverlayAnimationState({
    required this.opacity,
    required this.scale,
    required this.offsetY,
  });
}

class StampPreviewShakeNotification extends Notification {
  final Offset offset;
  const StampPreviewShakeNotification(this.offset);
}

class _TitleMotionLive extends StatefulWidget {
  final ClipTitleTemplateId style;
  final double clockMs;
  final bool selected;
  final double boxW;
  final double boxH;
  final Offset anchor;
  final double maxSize;
  final double opacity;
  final String text;
  final double fontSize;
  final double padH;
  final double padV;
  final ValueChanged<Offset> onMove;
  final ValueChanged<double> onResize;
  final VoidCallback onTap;

  const _TitleMotionLive({
    required this.style,
    required this.clockMs,
    required this.selected,
    required this.boxW,
    required this.boxH,
    required this.anchor,
    required this.maxSize,
    required this.opacity,
    required this.text,
    required this.fontSize,
    required this.padH,
    required this.padV,
    required this.onMove,
    required this.onResize,
    required this.onTap,
  });

  @override
  State<_TitleMotionLive> createState() => _TitleMotionLiveState();
}

class _TitleMotionLiveState extends State<_TitleMotionLive>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  double get _animEnd => widget.style == ClipTitleTemplateId.ketik
      ? TitleKetik.typeDur
      : TitleGlitch.settle;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (_animEnd * 1000).round()),
    )..forward();
  }

  @override
  void didUpdateWidget(covariant _TitleMotionLive old) {
    super.didUpdateWidget(old);
    if (widget.selected && !_ctrl.isCompleted) {
      _ctrl.value = 1;
      _ctrl.stop();
    } else if (!widget.selected && widget.clockMs < 80 && old.clockMs > 500) {
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.isCompleted ? _animEnd : _ctrl.value * _animEnd;
        final visible = 4.0;
        Widget child;
        if (widget.style == ClipTitleTemplateId.ketik) {
          final pose = ketikPoseAt(t, visibleSec: visible);
          final count = (widget.text.length * pose.reveal)
              .floor()
              .clamp(0, widget.text.length);
          final shown =
              widget.text.substring(0, count) + (pose.caretOn ? '▌' : '');
          child = Opacity(
            opacity: (pose.opacity * widget.opacity).clamp(0.0, 1.0),
            child: Text(
              shown,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: widget.fontSize,
                fontFamily: TitleCardLayout.fontFamily,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                shadows: const [
                  Shadow(color: Colors.black, blurRadius: 2, offset: Offset(1, 1)),
                ],
              ),
            ),
          );
        } else {
          final pose = glitchPoseAt(t, visibleSec: visible);
          child = Opacity(
            opacity: (pose.opacity * widget.opacity).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(pose.shiftX, pose.shiftY),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (pose.rgbSplit > 0.4) ...[
                    Transform.translate(
                      offset: Offset(pose.rgbSplit, 0),
                      child: Text(
                        widget.text,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: widget.fontSize,
                          fontFamily: TitleCardLayout.fontFamily,
                          fontWeight: FontWeight.w900,
                          color: const Color(0xFFFF3B5C).withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    Transform.translate(
                      offset: Offset(-pose.rgbSplit, 1),
                      child: Text(
                        widget.text,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: widget.fontSize,
                          fontFamily: TitleCardLayout.fontFamily,
                          fontWeight: FontWeight.w900,
                          color: const Color(0xFF3BFFF0).withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                  ],
                  Text(
                    widget.text,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: widget.fontSize,
                      fontFamily: TitleCardLayout.fontFamily,
                      fontWeight: FontWeight.w900,
                      color: const Color(0xFFE8FFF8),
                      shadows: const [
                        Shadow(
                          color: Colors.black,
                          blurRadius: 2,
                          offset: Offset(1, 1),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return MoveResizeBox(
          pos: widget.anchor,
          size: Size(widget.boxW, widget.boxH),
          minWidth: 56,
          minHeight: 32,
          maxSize: widget.maxSize,
          onMove: widget.onMove,
          onResize: widget.onResize,
          selected: widget.selected,
          horizontalResizeOnly: true,
          onTap: widget.onTap,
          child: Container(
            width: widget.boxW,
            height: widget.boxH,
            padding: EdgeInsets.symmetric(
              horizontal: widget.padH,
              vertical: widget.padV,
            ),
            alignment: Alignment.center,
            child: child,
          ),
        );
      },
    );
  }
}

class _StampSlamLive extends StatefulWidget {
  final double clockMs;
  final bool selected;
  final double frameWidth;
  final double boxW;
  final double boxH;
  final Offset anchor;
  final double maxSize;
  final double opacity;
  final String text;
  final double fontSize;
  final double padH;
  final double padV;
  final double radius;
  final ValueChanged<Offset> onMove;
  final ValueChanged<double> onResize;
  final VoidCallback onTap;

  const _StampSlamLive({
    required this.clockMs,
    required this.selected,
    required this.frameWidth,
    required this.boxW,
    required this.boxH,
    required this.anchor,
    required this.maxSize,
    required this.opacity,
    required this.text,
    required this.fontSize,
    required this.padH,
    required this.padV,
    required this.radius,
    required this.onMove,
    required this.onResize,
    required this.onTap,
  });

  @override
  State<_StampSlamLive> createState() => _StampSlamLiveState();
}

class _StampSlamLiveState extends State<_StampSlamLive>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (StampSlam.animEnd * 1000).round()),
    )..forward();
    _ctrl.addListener(_emitShake);
    _ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        const StampPreviewShakeNotification(Offset.zero).dispatch(context);
      }
    });
  }

  void _emitShake() {
    if (!mounted) return;
    final t = _ctrl.value * StampSlam.animEnd;
    final s = StampSlam.shakePx(t, widget.frameWidth);
    StampPreviewShakeNotification(Offset(s.x, s.y)).dispatch(context);
  }

  @override
  void didUpdateWidget(covariant _StampSlamLive old) {
    super.didUpdateWidget(old);
    if (widget.selected && !_ctrl.isCompleted) {
      _ctrl.value = 1;
      _ctrl.stop();
      const StampPreviewShakeNotification(Offset.zero).dispatch(context);
    } else if (!widget.selected && widget.clockMs < 80 && old.clockMs > 500) {
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final pose = _ctrl.isCompleted
            ? StampSlam.settled
            : StampSlam.poseAt(
                _ctrl.value * StampSlam.animEnd,
                visibleSec: StampSlam.introWindow,
              );
        final outer = (widget.fontSize * 0.16).clamp(1.5, 8.0);
        final inner = (widget.fontSize * 0.05).clamp(0.8, 3.0);
        return MoveResizeBox(
          pos: widget.anchor,
          size: Size(widget.boxW, widget.boxH),
          minWidth: 56,
          minHeight: 32,
          maxSize: widget.maxSize,
          onMove: widget.onMove,
          onResize: widget.onResize,
          selected: widget.selected,
          horizontalResizeOnly: true,
          onTap: widget.onTap,
          child: SizedBox(
            width: widget.boxW,
            height: widget.boxH,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                if (pose.ringOpacity > 0.02)
                  Positioned(
                    left: -widget.boxW * 0.45,
                    right: -widget.boxW * 0.45,
                    top: -widget.boxH * 0.35,
                    bottom: -widget.boxH * 0.35,
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _StampRingPainter(
                          scale: pose.ringScale,
                          opacity: pose.ringOpacity,
                          stroke: outer,
                        ),
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: Opacity(
                    opacity: (pose.opacity * widget.opacity).clamp(0.0, 1.0),
                    child: Transform(
                      alignment: const Alignment(0, 0.2),
                      transform: Matrix4.identity()
                        ..rotateZ(pose.rotationDeg * math.pi / 180)
                        ..scaleByDouble(pose.scaleX, pose.scaleY, 1, 1),
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: widget.padH,
                          vertical: widget.padV,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(StampSlam.paper),
                          borderRadius: BorderRadius.circular(widget.radius),
                          border: Border.all(
                            color: const Color(StampSlam.ink),
                            width: outer,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x59000000),
                              blurRadius: 10,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              widget.radius * 0.65,
                            ),
                            border: Border.all(
                              color: const Color(StampSlam.ink),
                              width: inner,
                            ),
                          ),
                          child: Padding(
                            padding: EdgeInsets.all(inner + 1),
                            child: Text(
                              widget.text,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: widget.fontSize,
                                fontFamily: TitleCardLayout.fontFamily,
                                fontWeight: FontWeight.w900,
                                letterSpacing: TitleCardLayout.letterSpacing,
                                height: TitleCardLayout.lineHeight,
                                color: const Color(StampSlam.ink),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StampRingPainter extends CustomPainter {
  final double scale;
  final double opacity;
  final double stroke;

  const _StampRingPainter({
    required this.scale,
    required this.opacity,
    required this.stroke,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final rx = size.width * 0.42 * scale;
    final ry = rx / 2.1;
    final path = Path();
    const steps = 48;
    for (var i = 0; i <= steps; i++) {
      final a = i / steps * math.pi * 2;
      final w = stampRingWobble(a);
      final p = Offset(
        c.dx + math.cos(a) * rx * w,
        c.dy + math.sin(a) * ry * w,
      );
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = const Color(StampSlam.ink).withValues(alpha: 0.55 * opacity),
    );
  }

  @override
  bool shouldRepaint(covariant _StampRingPainter old) =>
      old.scale != scale || old.opacity != opacity || old.stroke != stroke;
}

class _RenderMatchedText extends StatelessWidget {
  final String text;
  final TextStyle fillStyle;
  final TextStyle strokeStyle;

  const _RenderMatchedText({
    required this.text,
    required this.fillStyle,
    required this.strokeStyle,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Text(
          text,
          overflow: TextOverflow.visible,
          textAlign: TextAlign.center,
          softWrap: true,
          style: strokeStyle,
        ),
        Text(
          text,
          overflow: TextOverflow.visible,
          textAlign: TextAlign.center,
          softWrap: true,
          style: fillStyle,
        ),
      ],
    );
  }
}

TextStyle _subtitlePreviewTextStyle(
  SubtitleFontKey fontKey,
  double fontSize,
  Color color,
  FontWeight weight,
) {
  final base = TextStyle(
    fontSize: fontSize,
    color: color,
    fontWeight: weight,
    shadows: const [
      Shadow(color: Colors.black54, blurRadius: 3, offset: Offset(1, 1)),
    ],
  );
  return switch (fontKey) {
    SubtitleFontKey.leagueSpartan => GoogleFonts.leagueSpartan(textStyle: base),
    SubtitleFontKey.anton => GoogleFonts.anton(textStyle: base),
    SubtitleFontKey.archivoBlack => GoogleFonts.archivoBlack(textStyle: base),
    SubtitleFontKey.montserrat => GoogleFonts.montserrat(textStyle: base),
    SubtitleFontKey.montserratItalic => GoogleFonts.montserrat(
      textStyle: base.copyWith(fontStyle: FontStyle.italic),
    ),
    SubtitleFontKey.arial => base.copyWith(fontFamily: 'Arial'),
  };
}

/// Live subtitle style preview (editor + template picker).
class SubtitleStyleLivePreview extends StatelessWidget {
  final double subtitleOffset;
  final Size boxSize;
  final SubtitleStyle? style;
  final String text;
  final int activeWordIndex;
  final ValueChanged<Offset>? onDrag;
  final bool leftAnchored;

  /// Border/hit chrome for editor drag affordance. Off for template picker.
  final bool showEditorChrome;

  const SubtitleStyleLivePreview({
    super.key,
    required this.subtitleOffset,
    required this.boxSize,
    required this.style,
    required this.text,
    required this.activeWordIndex,
    this.onDrag,
    this.leftAnchored = false,
    this.showEditorChrome = true,
  });

  @override
  Widget build(BuildContext context) {
    final st = style;
    final refH = 1920.0;
    final previewScale = boxSize.height / refH;
    final fontSize = st != null
        ? (st.fontSize * previewScale * 0.92).clamp(12.0, boxSize.height * 0.10)
        : 14.0;
    final fontKey = st?.fontKey ?? SubtitleFontKey.leagueSpartan;
    final textColor = st?.textColor ?? Colors.white;
    final bgColor = st?.backgroundColor ?? Colors.transparent;
    final activeColor = st?.activeTextColor ?? const Color(0xFF72F5FF);
    final captionStyle = st?.captionStyle ?? SubtitleCaptionStyle.basic;

    final normalized = SubtitleSegmenter.normalizeCaptionText(text);
    final maxLines = captionStyle == SubtitleCaptionStyle.wordTilt ? 1 : 2;
    final frame = SubtitleSegmenter.visibleFrame(
      text: normalized,
      wordIndex: activeWordIndex,
      maxLinesPerFrame: maxLines,
      uiFontSize: st?.fontSize,
    );
    final previewLines = frame.lines.isEmpty
        ? (normalized.isEmpty ? const ['Subtitle', 'preview'] : [normalized])
        : frame.lines;
    final previewText = previewLines.join('\n');
    final activeIdx = frame.localWordIndex;
    final activeBgColor = st?.activeBackgroundColor ?? const Color(0xFFFF4FD8);

    Widget textWidget;
    switch (captionStyle) {
      case SubtitleCaptionStyle.basic:
        textWidget = Text(
          previewText,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          strutStyle: StrutStyle(
            fontSize: fontSize,
            height: 1.22,
            forceStrutHeight: true,
          ),
          style: _subtitlePreviewTextStyle(
            fontKey,
            fontSize,
            textColor,
            FontWeight.w700,
          ).copyWith(height: 1.22),
        );
      case SubtitleCaptionStyle.karaokeSweep:
        textWidget = _subtitleWordRichText(
          lines: previewLines,
          activeIdx: activeIdx,
          hideAfterActive: false,
          styleOf: (isActive) => _subtitlePreviewTextStyle(
            fontKey,
            fontSize,
            isActive ? activeColor : textColor,
            FontWeight.w700,
          ),
          spokenAsActive: true,
        );
      case SubtitleCaptionStyle.punchWord:
        textWidget = _subtitleWordRichText(
          lines: previewLines,
          activeIdx: activeIdx,
          styleOf: (isActive) => _subtitlePreviewTextStyle(
            fontKey,
            isActive ? fontSize * 1.15 : fontSize,
            isActive ? activeColor : textColor,
            FontWeight.w700,
          ),
        );
      case SubtitleCaptionStyle.punchReveal:
        textWidget = _subtitleWordRichText(
          lines: previewLines,
          activeIdx: activeIdx,
          hideAfterActive: true,
          styleOf: (isActive) => _subtitlePreviewTextStyle(
            fontKey,
            isActive ? fontSize * 1.12 : fontSize,
            isActive ? activeColor : textColor,
            FontWeight.w700,
          ),
        );
      case SubtitleCaptionStyle.borderPop:
        textWidget = _subtitleWordRichText(
          lines: previewLines,
          activeIdx: activeIdx,
          styleOf: (isActive) => _subtitlePreviewTextStyle(
            fontKey,
            fontSize,
            isActive ? activeColor : textColor,
            FontWeight.w700,
          ).copyWith(backgroundColor: isActive ? activeBgColor : null),
        );
      case SubtitleCaptionStyle.borderReveal:
        textWidget = _subtitleWordRichText(
          lines: previewLines,
          activeIdx: activeIdx,
          hideAfterActive: true,
          styleOf: (isActive) => _subtitlePreviewTextStyle(
            fontKey,
            fontSize,
            isActive ? activeColor : textColor,
            FontWeight.w700,
          ).copyWith(backgroundColor: isActive ? activeBgColor : null),
        );
      case SubtitleCaptionStyle.wordTilt:
        final tiltWords = previewLines
            .join(' ')
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .toList();
        final tiltWord = tiltWords.isEmpty
            ? previewText
            : tiltWords[activeIdx.clamp(0, tiltWords.length - 1)];
        textWidget = Text(
          tiltWord,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _subtitlePreviewTextStyle(
            fontKey,
            fontSize * 1.08,
            activeColor,
            FontWeight.w700,
          ),
        );
      case SubtitleCaptionStyle.fillFlash:
        textWidget = _subtitleWordRichText(
          lines: previewLines,
          activeIdx: activeIdx,
          styleOf: (isActive) => _subtitlePreviewTextStyle(
            fontKey,
            fontSize,
            isActive ? activeColor : textColor,
            FontWeight.w700,
          ),
        );
      case SubtitleCaptionStyle.dualTone:
        textWidget = Text(
          previewText,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          strutStyle: StrutStyle(
            fontSize: fontSize,
            height: 1.22,
            forceStrutHeight: true,
          ),
          style:
              _subtitlePreviewTextStyle(
                fontKey,
                fontSize,
                Colors.white,
                FontWeight.w900,
              ).copyWith(
                height: 1.22,
                shadows: [
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.7),
                    offset: const Offset(1.5, 1.5),
                    blurRadius: 2.5,
                  ),
                  Shadow(
                    color: Colors.white.withValues(alpha: 0.42),
                    blurRadius: 10,
                  ),
                  Shadow(
                    color: Colors.white.withValues(alpha: 0.58),
                    blurRadius: 4,
                  ),
                ],
              ),
        );
      case SubtitleCaptionStyle.opusBeat:
        textWidget = _subtitleWordRichText(
          lines: previewLines,
          activeIdx: activeIdx,
          styleOf: (isActive) =>
              _subtitlePreviewTextStyle(
                fontKey,
                isActive ? fontSize * 1.16 : fontSize,
                isActive ? activeColor : textColor,
                FontWeight.w700,
              ).copyWith(
                backgroundColor: isActive
                    ? activeBgColor.withValues(alpha: 0.85)
                    : null,
                shadows: isActive
                    ? [
                        Shadow(
                          color: activeBgColor.withValues(alpha: 0.5),
                          blurRadius: 8,
                        ),
                      ]
                    : null,
              ),
        );
      case SubtitleCaptionStyle.typewriterWipe:
        final typeText = previewLines.join('\n');
        textWidget = TypewriterWipePreviewText(
          text: typeText,
          revealedRunes: typewriterRevealedRunesThroughWord(
            typeText,
            activeIdx,
          ),
          caretVisible: true,
          textAlign: TextAlign.center,
          maxLines: 2,
          style: _subtitlePreviewTextStyle(
            fontKey,
            fontSize,
            textColor,
            FontWeight.w700,
          ),
        );
      case SubtitleCaptionStyle.inkUnderline:
        textWidget = InkUnderlinePreview(
          lines: previewLines,
          activeWordIndex: activeIdx,
          style: _subtitlePreviewTextStyle(
            fontKey,
            fontSize,
            textColor,
            FontWeight.w700,
          ),
          barColor: activeBgColor,
        );
      case SubtitleCaptionStyle.markerPaint:
        textWidget = MarkerPaintPreview(
          lines: previewLines,
          activeWordIndex: activeIdx,
          style: _subtitlePreviewTextStyle(
            fontKey,
            fontSize,
            textColor,
            FontWeight.w700,
          ),
          bandColor: activeBgColor,
        );
      case SubtitleCaptionStyle.hopBounce:
        final casedLines = [
          for (final line in previewLines)
            applySubtitleCase(
              line,
              st?.caseTransform ?? SubtitleCaseTransform.none,
            ),
        ];
        textWidget = HopBouncePreview(
          lines: casedLines,
          activeWordIndex: activeIdx,
          style: _subtitlePreviewTextStyle(
            fontKey,
            fontSize,
            textColor,
            FontWeight.w400,
          ),
        );
      case SubtitleCaptionStyle.serifHaloStack:
        final revealed = <String>[];
        var wi = 0;
        for (final line in previewLines) {
          final toks = line
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty)
              .toList();
          final keep = <String>[];
          for (final tok in toks) {
            if (wi > activeIdx) break;
            keep.add(tok);
            wi++;
          }
          if (keep.isNotEmpty) revealed.add(keep.join(' '));
          if (wi > activeIdx) break;
        }
        textWidget = Text(
          revealed.join('\n').toLowerCase(),
          textAlign: TextAlign.left,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style:
              _subtitlePreviewTextStyle(
                fontKey,
                fontSize,
                textColor,
                FontWeight.w600,
              ).copyWith(
                fontStyle: FontStyle.italic,
                shadows: [
                  Shadow(
                    color: Colors.white.withValues(alpha: 0.35),
                    blurRadius: 10,
                  ),
                  Shadow(
                    color: Colors.white.withValues(alpha: 0.2),
                    blurRadius: 18,
                  ),
                ],
              ),
        );
      case SubtitleCaptionStyle.appleMix:
        // Pendekatan Kinetic Mix: kata yang sudah muncul, kata aktif lebih besar.
        textWidget = _subtitleWordRichText(
          lines: previewLines,
          activeIdx: activeIdx,
          styleOf: (isActive) =>
              _subtitlePreviewTextStyle(
                fontKey,
                isActive ? fontSize * 1.25 : fontSize * 0.82,
                Colors.white,
                isActive ? FontWeight.w900 : FontWeight.w500,
              ).copyWith(
                letterSpacing: -fontSize * 0.04,
                shadows: [
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
        );
      case SubtitleCaptionStyle.roundedStory:
        // Pendekatan Rounded Story: konteks kecil, kata utama serif tebal.
        textWidget = _subtitleWordRichText(
          lines: previewLines,
          activeIdx: activeIdx,
          styleOf: (isActive) =>
              _subtitlePreviewTextStyle(
                fontKey,
                isActive ? fontSize * 1.18 : fontSize * 0.7,
                Colors.white,
                isActive ? FontWeight.w700 : FontWeight.w500,
              ).copyWith(
                fontStyle: isActive ? FontStyle.normal : FontStyle.italic,
                shadows: [
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.6),
                    blurRadius: 6,
                  ),
                ],
              ),
        );
    }

    final hasBg = bgColor != Colors.transparent && bgColor.a > 0.01;
    final isRoundedStory = captionStyle == SubtitleCaptionStyle.roundedStory;

    // Rounded Story: posisi editorial di kartu (kiri/kanan/bawah), bukan
    // margin bawah dari verticalOffset.
    if (isRoundedStory) {
      final side =
          _kRoundedStorySides[activeWordIndex.abs() %
              _kRoundedStorySides.length];
      final card = boxSize.width * kRoundedVideo.width;
      final cardTop = (boxSize.height - card) / 2;
      final cardLeft = boxSize.width * 0.05;
      final bottom = side == 'bottom';
      final cx =
          cardLeft + card * (bottom ? 0.5 : (side == 'left' ? 0.23 : 0.77));
      final cy =
          cardTop +
          card * (bottom ? 0.76 : 0.42) +
          (normalizeSubtitleOffset(subtitleOffset) -
                  kRoundedStoryDefaultOffset) *
              boxSize.height;
      final maxW = card * (bottom ? 0.7 : 0.38);
      final content = SizedBox(
        width: maxW,
        child: Align(
          alignment: bottom
              ? Alignment.topCenter
              : (side == 'left' ? Alignment.topLeft : Alignment.topRight),
          child: textWidget,
        ),
      );
      return Positioned(
        left: (cx - maxW / 2).clamp(0.0, boxSize.width - maxW),
        top: (cy - fontSize * 1.2).clamp(0.0, boxSize.height - 40),
        width: maxW,
        child: IgnorePointer(child: content),
      );
    }

    final centerY = normalizeSubtitleOffset(subtitleOffset) * boxSize.height;
    // Pusat blok = verticalOffset (preset / geser user). Pin baris pertama
    // di tepi atas blok 2-baris supaya 1 vs 2 baris tidak loncat.
    final boxH = (boxSize.height * kSubtitleBoxFrac).clamp(
      24.0,
      boxSize.height / 2,
    );
    final top = (centerY - boxH / 2).clamp(0.0, boxSize.height - boxH);
    final horizontalPad = boxSize.width * 0.04;

    final content = Container(
      alignment: leftAnchored ? Alignment.topLeft : Alignment.topCenter,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: hasBg ? bgColor.withValues(alpha: 0.82) : Colors.transparent,
        borderRadius: BorderRadius.circular(5),
        border: (showEditorChrome && !leftAnchored)
            ? Border.all(color: Colors.white.withValues(alpha: 0.35), width: 1)
            : null,
      ),
      child: textWidget,
    );
    return Positioned(
      left: leftAnchored ? boxSize.width * 0.075 : horizontalPad,
      right: leftAnchored ? null : horizontalPad,
      width: leftAnchored ? boxSize.width * 0.52 : null,
      top: top,
      child: onDrag == null
          ? IgnorePointer(child: content)
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (d) => onDrag!(d.delta),
              child: content,
            ),
    );
  }
}

Widget _subtitleWordRichText({
  required List<String> lines,
  required int activeIdx,
  required TextStyle Function(bool isActive) styleOf,
  bool hideAfterActive = false,
  bool spokenAsActive = false,
}) {
  final spans = <InlineSpan>[];
  var index = 0;
  for (var li = 0; li < lines.length; li++) {
    if (li > 0) {
      spans.add(TextSpan(text: '\n', style: styleOf(false)));
    }
    final toks = lines[li]
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    for (var ti = 0; ti < toks.length; ti++) {
      if (hideAfterActive && index > activeIdx) {
        index++;
        continue;
      }
      final isActive = spokenAsActive ? index <= activeIdx : index == activeIdx;
      if (ti > 0) {
        spans.add(TextSpan(text: ' ', style: styleOf(false)));
      }
      spans.add(TextSpan(text: toks[ti], style: styleOf(isActive)));
      index++;
    }
  }
  return RichText(
    textAlign: TextAlign.center,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    text: TextSpan(children: spans),
  );
}
