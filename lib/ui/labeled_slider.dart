import 'package:flutter/material.dart';
import 'package:klippod/ui/design/klippod_ui.dart';

class LabeledSlider extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final bool enabled;
  final ValueChanged<double> onChanged;

  const LabeledSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      decoration: KlippodUi.surfaceDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: enabled ? Colors.white : Colors.white54,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatValue(value),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.white70,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: 20,
            onChanged: enabled ? onChanged : null,
          ),
        ],
      ),
    );
  }

  String _formatValue(double raw) {
    if (min >= 0 && max <= 1) {
      return '${(raw * 100).round()}%';
    }
    if (min < 0) {
      return raw >= 0 ? '+${raw.toStringAsFixed(2)}' : raw.toStringAsFixed(2);
    }
    return raw.toStringAsFixed(2);
  }
}
