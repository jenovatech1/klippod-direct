import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/color_dot.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/subtitle/opus_caption_preset_tile.dart';
import 'package:klippod/utils/groq_links.dart';
import 'package:klippod/utils/text_utils.dart';

class SubtitleSettings extends StatelessWidget {
  final bool include;
  final SubtitleStyle style;
  final bool hasApiKey;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEditApiKey;
  final VoidCallback? onRequireSetup;
  final ValueChanged<SubtitleStyle> onStyleChanged;
  final bool showConnectionCard;
  final bool styleLocked;

  const SubtitleSettings({
    super.key,
    required this.include,
    required this.style,
    required this.onToggle,
    required this.onEditApiKey,
    required this.hasApiKey,
    this.onRequireSetup,
    required this.onStyleChanged,
    this.showConnectionCard = true,
    this.styleLocked = false,
  });

  @override
  Widget build(BuildContext context) {
    final textColors = [
      Colors.white,
      const Color(0xFFF5E8D7),
      const Color(0xFF9CF3FF),
      const Color(0xFFFFD166),
    ];
    final activeColors = [
      Colors.white,
      const Color(0xFFFFD84D),
      const Color(0xFF72F5FF),
      const Color(0xFF9CFF57),
      const Color(0xFFFF4FD8),
    ];
    final bgColors = [
      const Color(0xAA000000),
      const Color(0xAA111827),
      const Color(0xAA0B5F4F),
      const Color(0xAA8B1C1C),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Subtitle & AI', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          'Atur koneksi Groq untuk transkrip dan hook, lalu sesuaikan gaya subtitle agar hasil render tetap terbaca.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        if (showConnectionCard || !hasApiKey) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: KlippodUi.surfaceDecoration(),
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: hasApiKey
                            ? AppTheme.success.withValues(alpha: 0.16)
                            : Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        hasApiKey ? Icons.vpn_key : Icons.vpn_key_off,
                        color: hasApiKey ? AppTheme.success : Colors.white70,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            hasApiKey
                                ? 'Groq terkoneksi'
                                : 'Groq belum dikonfigurasi',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            hasApiKey
                                ? 'API key sudah tersimpan dan siap dipakai untuk deteksi hook dan transkrip.'
                                : 'Tambahkan API key kalau Anda ingin subtitle otomatis atau pencarian hook AI.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: onEditApiKey,
                      icon: const Icon(Icons.edit),
                      label: Text(hasApiKey ? 'Ubah' : 'Isi'),
                    ),
                  ],
                ),
                if (!hasApiKey) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => openGroqApiKeys(context),
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Get API Key Groq'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Container(
          decoration: KlippodUi.surfaceDecoration(),
          child: SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            value: include,
            onChanged: styleLocked
                ? null
                : (value) {
                    if (value && !hasApiKey) {
                      onRequireSetup?.call();
                      return;
                    }
                    onToggle(value);
                  },
            title: const Text('Aktifkan subtitle pada hasil render'),
            subtitle: Text(
              styleLocked
                  ? 'Style caption dikunci oleh template layout.'
                  : 'Subtitle hanya dipasang saat Anda memang ingin output lebih komunikatif.',
            ),
          ),
        ),
        if (include) ...[
          if (styleLocked) ...[
            const SizedBox(height: 10),
            Text(
              'Caption terkunci (Side Glow). Ganti template layout untuk mengubah style.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Colors.white54,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Text(
            'Preset subtitle',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Opacity(
            opacity: styleLocked ? 0.45 : 1,
            child: IgnorePointer(
              ignoring: styleLocked,
              child: SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: kSubtitlePresetSpecs.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final preset = kSubtitlePresetSpecs[index];
                    final selected =
                        style.captionStyle == preset.style.captionStyle &&
                        style.fontKey == preset.style.fontKey &&
                        style.caseTransform == preset.style.caseTransform &&
                        style.positionPreset == preset.style.positionPreset;
                    return OpusCaptionPresetTile(
                      title: preset.title,
                      note: preset.note,
                      selected: selected,
                      onTap: () => onStyleChanged(
                        preset.style.copyWith(
                          verticalOffset: subtitleOffsetForPreset(
                            preset.style.positionPreset,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Opacity(
            opacity: styleLocked ? 0.45 : 1,
            child: IgnorePointer(
              ignoring: styleLocked,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
          _StylePanel(
            title: 'Posisi subtitle',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: SubtitlePositionPreset.values
                  .map(
                    (preset) => _ChoicePill(
                      label: subtitlePositionLabel(preset),
                      selected: style.positionPreset == preset,
                      onTap: () => onStyleChanged(
                        style.copyWith(
                          positionPreset: preset,
                          verticalOffset: subtitleOffsetForPreset(preset),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 10),
          _StylePanel(
            title: 'Engine subtitle',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: SubtitleCaptionStyle.values
                  .map(
                    (captionStyle) => _ChoicePill(
                      label: subtitleCaptionStyleLabel(captionStyle),
                      selected: style.captionStyle == captionStyle,
                      onTap: () => onStyleChanged(
                        style.copyWith(captionStyle: captionStyle),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 10),
          _StylePanel(
            title: 'Font & huruf',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<SubtitleFontKey>(
                  initialValue: style.fontKey,
                  items: SubtitleFontKey.values
                      .map(
                        (font) => DropdownMenuItem(
                          value: font,
                          child: Text(subtitleFontLabel(font)),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      onStyleChanged(style.copyWith(fontKey: value));
                    }
                  },
                  decoration: const InputDecoration(labelText: 'Font subtitle'),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: SubtitleCaseTransform.values
                      .map(
                        (transform) => _ChoicePill(
                          label: transform.name.toUpperCase(),
                          selected: style.caseTransform == transform,
                          onTap: () => onStyleChanged(
                            style.copyWith(caseTransform: transform),
                          ),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        style.fontSizeAuto
                            ? 'Ukuran: Otomatis'
                            : 'Ukuran font: ${style.fontSize.toStringAsFixed(0)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    FilterChip(
                      label: const Text('Otomatis'),
                      selected: style.fontSizeAuto,
                      onSelected: (v) =>
                          onStyleChanged(style.copyWith(fontSizeAuto: v)),
                    ),
                  ],
                ),
                Slider(
                  value: style.fontSize.clamp(
                    SubtitleCaptionLayout.minUiFontSize,
                    SubtitleCaptionLayout.maxUiFontSize,
                  ),
                  min: SubtitleCaptionLayout.minUiFontSize,
                  max: SubtitleCaptionLayout.maxUiFontSize,
                  divisions: 18,
                  onChanged: (value) => onStyleChanged(
                    style.copyWith(fontSize: value, fontSizeAuto: false),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text('Gaya subtitle', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Text(
            'Pilih kombinasi warna yang tetap terbaca, lalu geser posisi subtitle agar tidak bentrok dengan elemen platform.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          _StylePanel(
            title: 'Warna teks',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: textColors
                  .map(
                    (c) => ColorDot(
                      color: c,
                      selected: style.textColor == c,
                      onTap: () => onStyleChanged(style.copyWith(textColor: c)),
                      label: 'Text',
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 10),
          _StylePanel(
            title: 'Warna aktif',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: activeColors
                  .map(
                    (c) => ColorDot(
                      color: c,
                      selected: style.activeTextColor == c,
                      onTap: () =>
                          onStyleChanged(style.copyWith(activeTextColor: c)),
                      label: 'Active',
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 10),
          _StylePanel(
            title: 'Background subtitle',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: bgColors
                  .map(
                    (c) => ColorDot(
                      color: c,
                      selected: style.backgroundColor == c,
                      onTap: () =>
                          onStyleChanged(style.copyWith(backgroundColor: c)),
                      label: 'BG',
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 10),
          _StylePanel(
            title: 'Background aktif',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: activeColors
                  .map(
                    (c) => ColorDot(
                      color: c,
                      selected: style.activeBackgroundColor == c,
                      onTap: () => onStyleChanged(
                        style.copyWith(activeBackgroundColor: c),
                      ),
                      label: 'Active BG',
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 10),
          _StylePanel(
            title: 'Posisi subtitle',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Semakin besar nilainya, subtitle semakin turun.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Slider(
                  value: normalizeSubtitleOffset(style.verticalOffset),
                  min: kSubtitleBoxFrac / 2,
                  max: 1 - kSubtitleBoxFrac / 2,
                  divisions: 20,
                  onChanged: (v) =>
                      onStyleChanged(style.copyWith(verticalOffset: v)),
                ),
                const SizedBox(height: 10),
                Text(
                  'Delay subtitle: ${style.subtitleOffsetMs} ms',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Slider(
                  value: style.subtitleOffsetMs.toDouble().clamp(-250, 400),
                  min: -250,
                  max: 400,
                  divisions: 26,
                  onChanged: (v) => onStyleChanged(
                    style.copyWith(subtitleOffsetMs: v.round()),
                  ),
                ),
              ],
            ),
          ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ChoicePill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ChoicePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.accentSoft
              : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? AppTheme.accent.withValues(alpha: 0.35)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: selected ? AppTheme.accentStrong : Colors.white,
          ),
        ),
      ),
    );
  }
}

class _StylePanel extends StatelessWidget {
  final String title;
  final Widget child;

  const _StylePanel({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}
