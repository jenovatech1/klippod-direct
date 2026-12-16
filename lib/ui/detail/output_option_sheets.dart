import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';

Future<RatioOption?> showAspectRatioSheet(
  BuildContext context, {
  required RatioOption current,
}) {
  return showModalBottomSheet<RatioOption>(
    context: context,
    backgroundColor: AppTheme.surfaceHigh,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              Text('Rasio aspek', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Format output video. 9:16 standar untuk Shorts/Reels.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              ...RatioOption.values.map((ratio) {
                final selected = ratio == current;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _RatioIcon(ratio: ratio, selected: selected),
                  title: Text(
                    ratio.label,
                    style: TextStyle(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  trailing: selected
                      ? Icon(Icons.check_circle, color: AppTheme.accentStrong)
                      : null,
                  onTap: () => Navigator.of(ctx).pop(ratio),
                );
              }),
            ],
          ),
        ),
      );
    },
  );
}

Future<BackgroundFill?> showBackgroundFillSheet(
  BuildContext context, {
  required BackgroundFill current,
}) {
  return showModalBottomSheet<BackgroundFill>(
    context: context,
    backgroundColor: AppTheme.surfaceHigh,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              Text('Latar belakang', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Area kosong di sisi kiri/kanan (1:1, 4:5 & Rounded).',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _FillTile(
                label: 'Hitam',
                subtitle: 'Bar hitam solid',
                icon: Icons.crop_square,
                selected: current == BackgroundFill.black,
                onTap: () => Navigator.of(ctx).pop(BackgroundFill.black),
              ),
              const SizedBox(height: 8),
              _FillTile(
                label: 'Blur',
                subtitle: 'Blur dari video sumber',
                icon: Icons.blur_on,
                selected: current == BackgroundFill.blur,
                onTap: () => Navigator.of(ctx).pop(BackgroundFill.blur),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<RenderQuality?> showQualitySheet(
  BuildContext context, {
  required RenderQuality current,
}) {
  return showModalBottomSheet<RenderQuality>(
    context: context,
    backgroundColor: AppTheme.surfaceHigh,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              Text('Kualitas render', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 12),
              ...RenderQuality.values.map((q) {
                final selected = q == current;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: selected ? AppTheme.accentSoft : AppTheme.surfaceRaised,
                    borderRadius: KlippodUi.borderSm,
                    child: InkWell(
                      onTap: () => Navigator.of(ctx).pop(q),
                      borderRadius: KlippodUi.borderSm,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: KlippodUi.borderSm,
                          border: Border.all(
                            color: selected ? AppTheme.accent : AppTheme.separator,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    q.label,
                                    style: Theme.of(ctx)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  Text(
                                    q.bitrateLabel,
                                    style: Theme.of(ctx).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            if (selected)
                              Icon(
                                Icons.check,
                                color: AppTheme.accentStrong,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      );
    },
  );
}

class _RatioIcon extends StatelessWidget {
  final RatioOption ratio;
  final bool selected;

  const _RatioIcon({required this.ratio, required this.selected});

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppTheme.accentStrong : Colors.white54;
    final w = 22.0;
    final h = 22.0 / ratio.previewAspect;
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      child: Container(
        width: w.clamp(12, 22),
        height: h.clamp(12, 22),
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 2),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

class _FillTile extends StatelessWidget {
  final String label;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _FillTile({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      shape: RoundedRectangleBorder(
        borderRadius: KlippodUi.borderSm,
        side: BorderSide(
          color: selected ? AppTheme.accent : AppTheme.separator,
        ),
      ),
      tileColor: selected ? AppTheme.accentSoft : AppTheme.surfaceRaised,
      leading: Icon(icon, color: selected ? AppTheme.accentStrong : Colors.white54),
      title: Text(label),
      subtitle: Text(subtitle),
      trailing: selected ? Icon(Icons.check, color: AppTheme.accentStrong) : null,
      onTap: onTap,
    );
  }
}
