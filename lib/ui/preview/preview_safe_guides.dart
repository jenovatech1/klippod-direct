import 'package:flutter/material.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/utils/safe_zone.dart';

class PreviewSafeGuides extends StatelessWidget {
  final Size boxSize;
  final SafeZonePlatform platform;

  const PreviewSafeGuides({
    super.key,
    required this.boxSize,
    this.platform = SafeZonePlatform.tiktok,
  });

  @override
  Widget build(BuildContext context) {
    final z = safeZoneInsetsFor(platform);
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: boxSize.height * z.top,
          child: _GuideBand(
            alignment: Alignment.centerLeft,
            label: 'Zona ${safeZonePlatformLabel(platform)} atas',
            subtitle: 'Hindari area ikon platform',
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: boxSize.height * z.bottom,
          child: _GuideBand(
            alignment: Alignment.centerLeft,
            label: 'Zona ${safeZonePlatformLabel(platform)} bawah',
            subtitle: 'Simpan ruang untuk caption dan reaction',
          ),
        ),
        Positioned(
          top: boxSize.height * 0.2,
          right: 0,
          width: boxSize.width * z.right,
          height: boxSize.height * 0.6,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
            ),
            alignment: Alignment.topCenter,
            padding: const EdgeInsets.all(6),
            child: const Text(
              'Kolom ikon kanan',
              style: TextStyle(color: Colors.white60, fontSize: 10),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }
}

class SafeZonePlatformPicker extends StatelessWidget {
  final SafeZonePlatform value;
  final ValueChanged<SafeZonePlatform> onChanged;

  const SafeZonePlatformPicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final p in SafeZonePlatform.values)
          ChoiceChip(
            label: Text(safeZonePlatformLabel(p)),
            selected: value == p,
            onSelected: (_) => onChanged(p),
          ),
      ],
    );
  }
}

class _GuideBand extends StatelessWidget {
  final Alignment alignment;
  final String label;
  final String subtitle;

  const _GuideBand({
    required this.alignment,
    required this.label,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      alignment: alignment,
      child: RichText(
        text: TextSpan(
          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10),
          children: [
            TextSpan(
              text: '$label\n',
              style: const TextStyle(
                color: AppTheme.accentStrong,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(text: subtitle),
          ],
        ),
      ),
    );
  }
}
