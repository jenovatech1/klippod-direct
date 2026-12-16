import 'package:flutter/material.dart';

class DraggableBox extends StatelessWidget {
  final String label;
  final Color color;
  final Offset pos;
  final Size size;
  final bool center;
  final ValueChanged<Offset> onDrag;

  const DraggableBox({
    super.key,
    required this.label,
    required this.color,
    required this.pos,
    required this.size,
    required this.onDrag,
    this.center = false,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: center ? pos.dx - size.width / 2 : pos.dx,
      top: center ? pos.dy - size.height / 2 : pos.dy,
      child: GestureDetector(
        onPanUpdate: (d) => onDrag(d.delta),
        child: Container(
          width: size.width,
          height: size.height,
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: Colors.white.withValues(alpha: 0.85)),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 12,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
