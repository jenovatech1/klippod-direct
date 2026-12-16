import 'package:flutter/material.dart';
import 'package:klippod/theme/app_theme.dart';

class MoveResizeBox extends StatelessWidget {
  final Offset pos;
  final Size size;
  final Widget? child;
  final double minSize;
  final double? minWidth;
  final double? minHeight;
  final double maxSize;
  final String label;
  final ValueChanged<Offset> onMove;
  final ValueChanged<double> onResize;
  final bool selected;
  final bool minimalSelectionChrome;
  final bool horizontalResizeOnly;
  final VoidCallback? onTap;
  final VoidCallback? onInteractionStart;
  final VoidCallback? onInteractionEnd;

  const MoveResizeBox({
    super.key,
    required this.pos,
    required this.size,
    required this.onMove,
    required this.onResize,
    this.child,
    this.minSize = 40,
    this.minWidth,
    this.minHeight,
    this.maxSize = 800,
    this.label = '',
    this.selected = true,
    this.minimalSelectionChrome = false,
    this.horizontalResizeOnly = false,
    this.onTap,
    this.onInteractionStart,
    this.onInteractionEnd,
  });

  @override
  Widget build(BuildContext context) {
    final clampedW = size.width.clamp(minWidth ?? minSize, maxSize);
    final clampedH = size.height.clamp(minHeight ?? minSize, maxSize);
    return Positioned(
      left: pos.dx,
      top: pos.dy,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          GestureDetector(
            onTap: onTap,
            onPanStart: selected ? (_) => onInteractionStart?.call() : null,
            onPanUpdate: selected ? (d) => onMove(d.delta) : null,
            onPanEnd: selected ? (_) => onInteractionEnd?.call() : null,
            onPanCancel: selected ? onInteractionEnd : null,
            child: Container(
              width: clampedW,
              height: clampedH,
              decoration: BoxDecoration(
                color: child == null
                    ? Colors.white.withValues(alpha: 0.18)
                    : Colors.transparent,
                border: selected
                    ? Border.all(
                        color: Colors.white.withValues(
                          alpha: minimalSelectionChrome ? 0.78 : 0.88,
                        ),
                        width: minimalSelectionChrome ? 1.2 : 1.6,
                      )
                    : null,
                borderRadius: BorderRadius.circular(14),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: minimalSelectionChrome ? 0.08 : 0.14,
                          ),
                          blurRadius: minimalSelectionChrome ? 6 : 12,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              alignment: Alignment.center,
              child: Stack(
                children: [
                  Positioned.fill(child: child ?? const SizedBox.shrink()),
                  if (selected && label.isNotEmpty)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (selected)
            Positioned(
              right: -12,
              bottom: -12,
              child: GestureDetector(
                onPanStart: (_) => onInteractionStart?.call(),
                onPanUpdate: (d) =>
                    onResize(horizontalResizeOnly ? d.delta.dx : (d.delta.dx + d.delta.dy)),
                onPanEnd: (_) => onInteractionEnd?.call(),
                onPanCancel: onInteractionEnd,
                child: Container(
                  width: minimalSelectionChrome ? 24 : 28,
                  height: minimalSelectionChrome ? 24 : 28,
                  decoration: BoxDecoration(
                    color: AppTheme.accent,
                    borderRadius: BorderRadius.circular(minimalSelectionChrome ? 12 : 14),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.4)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.28),
                        blurRadius: 10,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.open_in_full,
                    size: 13,
                    color: Color(0xFF2A1A05),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
