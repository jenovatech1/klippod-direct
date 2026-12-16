import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/labeled_slider.dart';

class LayoutSettings extends StatelessWidget {
  final GamerLayoutConfig layout;
  final ValueChanged<LayoutMode> onModeChanged;
  final void Function({
    double? x,
    double? y,
    double? w,
    double? h,
    double? faceScale,
    double? gameScale,
    double? gameOffsetX,
    double? gameOffsetY,
    double? splitFraction,
  }) onFaceRectChanged;

  const LayoutSettings({
    super.key,
    required this.layout,
    required this.onModeChanged,
    required this.onFaceRectChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isGamer = layout.mode == LayoutMode.gamerSplit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Komposisi frame',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        Text(
          'Pilih susunan visual yang paling cocok dengan jenis konten Anda. Gunakan mode gamer jika webcam dan gameplay harus tampil bersamaan.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _ModeTile(
                title: 'Standard',
                description: 'Satu frame penuh, cocok untuk video biasa.',
                selected: !isGamer,
                icon: Icons.crop_free,
                onTap: () => onModeChanged(LayoutMode.standard),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ModeTile(
                title: 'Gamer Split',
                description: 'Webcam di atas, gameplay di bawah.',
                selected: isGamer,
                icon: Icons.splitscreen_rounded,
                onTap: () => onModeChanged(LayoutMode.gamerSplit),
              ),
            ),
          ],
        ),
        if (isGamer) ...[
          const SizedBox(height: 14),
          Text(
            'Fine tuning gamer split',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Text(
            'Geser webcam dan area gameplay sampai framing terasa natural. Nilai negatif berarti geser ke kiri atau ke atas.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          LabeledSlider(
            label: 'Pan webcam horizontal',
            value: layout.faceX,
            min: -2,
            max: 2,
            onChanged: (v) => onFaceRectChanged(x: v),
          ),
          const SizedBox(height: 10),
          LabeledSlider(
            label: 'Pan webcam vertikal',
            value: layout.faceY,
            min: -2,
            max: 2,
            onChanged: (v) => onFaceRectChanged(y: v),
          ),
          const SizedBox(height: 10),
          LabeledSlider(
            label: 'Proporsi tinggi area webcam',
            value: layout.splitFraction,
            min: 0.25,
            max: 0.75,
            onChanged: (v) => onFaceRectChanged(splitFraction: v),
          ),
        ],
      ],
    );
  }
}

class _ModeTile extends StatelessWidget {
  final String title;
  final String description;
  final bool selected;
  final IconData icon;
  final VoidCallback onTap;

  const _ModeTile({
    required this.title,
    required this.description,
    required this.selected,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(16),
        decoration: KlippodUi.surfaceDecoration(
          color: selected ? AppTheme.surfaceHigh : AppTheme.surface,
          highlighted: selected,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon,
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Colors.white70,
            ),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(description, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
