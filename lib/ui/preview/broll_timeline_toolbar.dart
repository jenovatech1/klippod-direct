import 'package:flutter/material.dart';

import '../../models/broll_models.dart';
import '../../theme/app_theme.dart';

/// Toolbar B-roll di atas timeline — keyword subtitle + tambah/ganti/hapus.
class BrollTimelineToolbar extends StatelessWidget {
  final BrollItem? selected;
  final bool busy;
  final String? keyword;
  final VoidCallback onAddLocal;
  final VoidCallback onAddPexels;
  final VoidCallback? onAddHtmlMotion;
  final String? statusLabel;
  final VoidCallback? onSearchKeyword;
  final VoidCallback? onDelete;
  final VoidCallback? onReplaceLocal;
  final VoidCallback? onReplacePexels;

  const BrollTimelineToolbar({
    super.key,
    required this.onAddLocal,
    required this.onAddPexels,
    this.onAddHtmlMotion,
    this.statusLabel,
    this.selected,
    this.busy = false,
    this.keyword,
    this.onSearchKeyword,
    this.onDelete,
    this.onReplaceLocal,
    this.onReplacePexels,
  });

  @override
  Widget build(BuildContext context) {
    final duration = selected == null
        ? null
        : (selected!.endSeconds - selected!.startSeconds).toStringAsFixed(1);
    final kw = keyword?.trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (statusLabel != null && statusLabel!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
              child: Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      statusLabel!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ],
              ),
            ),
          if (kw != null && kw.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
              child: InkWell(
                onTap: busy ? null : onSearchKeyword,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppTheme.accent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.search_rounded,
                        size: 16,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Cari B-roll: $kw',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: Colors.white54,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Row(
            children: [
              _ToolButton(
                icon: Icons.add_photo_alternate_outlined,
                label: 'Lokal',
                onPressed: busy ? null : onAddLocal,
              ),
              _ToolButton(
                icon: Icons.travel_explore_rounded,
                label: 'Pexels',
                onPressed: busy ? null : onAddPexels,
              ),
              if (onAddHtmlMotion != null)
                _ToolButton(
                  icon: Icons.auto_awesome_rounded,
                  label: 'Motion',
                  onPressed: busy ? null : onAddHtmlMotion,
                ),
              if (selected != null) ...[
                const VerticalDivider(width: 16, indent: 6, endIndent: 6),
                Expanded(
                  child: Text(
                    '${selected!.label ?? 'B-roll'} · ${duration}s',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Ganti lokal',
                  visualDensity: VisualDensity.compact,
                  onPressed: busy ? null : onReplaceLocal,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 20),
                ),
                IconButton(
                  tooltip: 'Ganti Pexels',
                  visualDensity: VisualDensity.compact,
                  onPressed: busy ? null : onReplacePexels,
                  icon: const Icon(Icons.image_search_rounded, size: 20),
                ),
                IconButton(
                  tooltip: 'Hapus',
                  visualDensity: VisualDensity.compact,
                  onPressed: busy ? null : onDelete,
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: AppTheme.danger,
                  ),
                ),
              ] else
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      'Tap block B-roll · drag geser · tepi perpanjang',
                      style: Theme.of(
                        context,
                      ).textTheme.labelSmall?.copyWith(color: Colors.white54),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const _ToolButton({required this.icon, required this.label, this.onPressed});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
    );
  }
}
