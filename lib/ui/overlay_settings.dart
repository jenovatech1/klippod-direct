import 'package:flutter/material.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/labeled_slider.dart';
import 'package:path/path.dart' as p;

class OverlaySettings extends StatelessWidget {
  final ClipFormState state;
  final ClipFormNotifier notifier;
  final VideoPipeline pipeline;
  final VoidCallback onPickImage;
  final ValueChanged<double> onSubtitleOffsetChanged;
  final VoidCallback onOpenPreview;
  final bool showPreviewButton;

  const OverlaySettings({
    super.key,
    required this.state,
    required this.notifier,
    required this.pipeline,
    required this.onPickImage,
    required this.onSubtitleOffsetChanged,
    required this.onOpenPreview,
    this.showPreviewButton = true,
  });

  @override
  Widget build(BuildContext context) {
    final overlay = state.overlay;
    final disabled = !overlay.enabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Overlay & watermark', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          'Tambahkan logo atau teks statis untuk branding. Semua posisi dan ukuran bisa ditata ulang dari halaman preview.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Container(
          decoration: KlippodUi.surfaceDecoration(),
          child: SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            value: overlay.enabled,
            onChanged: notifier.setOverlayEnabled,
            title: const Text('Aktifkan watermark'),
            subtitle: const Text('Bisa berupa logo, teks brand, atau keduanya.'),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: disabled ? null : onPickImage,
                icon: const Icon(Icons.image_outlined),
                label: Text(
                  overlay.imagePath == null ? 'Pilih logo' : 'Ganti logo',
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Hapus logo',
              onPressed: disabled || overlay.imagePath == null
                  ? null
                  : notifier.clearOverlayImage,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        if (overlay.imagePath != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                const Icon(Icons.image, size: 18, color: AppTheme.accentStrong),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    p.basename(overlay.imagePath!),
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        TextFormField(
          key: ValueKey(overlay.text ?? ''),
          enabled: !disabled,
          initialValue: overlay.text ?? '',
          decoration: const InputDecoration(
            labelText: 'Watermark teks',
            hintText: 'Contoh: @brandanda',
            prefixIcon: Icon(Icons.alternate_email_rounded),
          ),
          onChanged: notifier.setOverlayText,
        ),
        const SizedBox(height: 10),
        LabeledSlider(
          label: 'Opacity logo',
          value: overlay.imageOpacity,
          enabled: !disabled,
          min: 0,
          max: 1,
          onChanged: notifier.setOverlayImageOpacity,
        ),
        const SizedBox(height: 10),
        LabeledSlider(
          label: 'Opacity teks',
          value: overlay.textOpacity,
          enabled: !disabled,
          min: 0,
          max: 1,
          onChanged: notifier.setOverlayTextOpacity,
        ),
        if (showPreviewButton) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onOpenPreview,
              icon: const Icon(Icons.open_in_full),
              label: const Text('Buka preview positioning'),
            ),
          ),
        ],
      ],
    );
  }
}
