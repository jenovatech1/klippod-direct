import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/theme/app_theme.dart';

class RatioPicker extends StatefulWidget {
  final RatioOption value;
  final ValueChanged<RatioOption> onChanged;

  const RatioPicker({super.key, required this.value, required this.onChanged});

  @override
  State<RatioPicker> createState() => _RatioPickerState();
}

class _RatioPickerState extends State<RatioPicker> {
  OverlayEntry? _overlayEntry;
  final LayerLink _layerLink = LayerLink();

  void _showTooltip() {
    _overlayEntry = _createOverlayEntry();
    Overlay.of(context).insert(_overlayEntry!);
  }

  void _hideTooltip() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  @override
  void dispose() {
    _hideTooltip();
    super.dispose();
  }

  OverlayEntry _createOverlayEntry() {
    return OverlayEntry(
      builder: (context) => Stack(
        children: [
          GestureDetector(
            onTap: _hideTooltip,
            child: Container(
              color: Colors.transparent,
              width: MediaQuery.of(context).size.width,
              height: MediaQuery.of(context).size.height,
            ),
          ),
          CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            offset: const Offset(-12, 40),
            child: Material(
              elevation: 0,
              color: Colors.transparent,
              child: Container(
                width: 300,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceRaised,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppTheme.stroke),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.26),
                      blurRadius: 20,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: const Text(
                  'Crop 9:16 cocok untuk Shorts, Reels, dan TikTok karena bidang visual langsung dioptimalkan ke format vertikal.\n\nLetterbox menjaga komposisi asli video dengan bar hitam sehingga lebih aman, lebih cepat, dan lebih kompatibel untuk sumber yang tidak ingin dicrop.',
                  style: TextStyle(color: Colors.white, height: 1.5, fontSize: 13),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Rasio output', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(width: 8),
            CompositedTransformTarget(
              link: _layerLink,
              child: IconButton(
                onPressed: () {
                  if (_overlayEntry == null) {
                    _showTooltip();
                  } else {
                    _hideTooltip();
                  }
                },
                icon: const Icon(Icons.info_outline, size: 18),
                tooltip: 'Penjelasan rasio',
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Tentukan format akhir video sebelum render supaya framing dan subtitle terasa tepat.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _RatioTile(
                title: 'Crop 9:16',
                subtitle: 'Vertikal penuh untuk platform short-form.',
                icon: Icons.stay_current_portrait_rounded,
                selected: widget.value == RatioOption.portrait916,
                onTap: () => widget.onChanged(RatioOption.portrait916),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _RatioTile(
                title: 'Letterbox',
                subtitle: 'Rasio asli tetap aman dengan bar hitam.',
                icon: Icons.crop_16_9,
                selected: widget.value == RatioOption.letterboxLandscape,
                onTap: () => widget.onChanged(RatioOption.letterboxLandscape),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _RatioTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _RatioTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.accentSoft
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? AppTheme.accent.withValues(alpha: 0.42)
                : AppTheme.stroke,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon,
              color: selected ? AppTheme.accentStrong : Colors.white70,
            ),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
