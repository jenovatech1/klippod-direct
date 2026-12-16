import 'package:flutter/material.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:path/path.dart' as p;

class FilePickerRow extends StatelessWidget {
  final ClipFormState state;
  final VoidCallback onPick;

  const FilePickerRow({super.key, required this.state, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final path = state.localPath;
    final info = state.sourceInfo;
    final name = path != null ? p.basename(path) : 'Belum ada video dipilih';
    final duration = info?.duration;
    final sizeLabel =
        info?.sizeBytes != null ? _formatSize(info!.sizeBytes) : null;
    final durationLabel = duration == null
        ? null
        : '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';
    final meta = [
      if (durationLabel != null) 'Durasi $durationLabel',
      if (info?.resolution != null && info!.width > 0) info.resolution,
      if (sizeLabel != null) sizeLabel,
    ];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: path == null
              ? AppTheme.stroke
              : AppTheme.accent.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: path == null ? Colors.white.withValues(alpha: 0.06) : AppTheme.accentSoft,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(
                  path == null ? Icons.video_library_outlined : Icons.check_circle,
                  color: path == null ? Colors.white70 : AppTheme.accent,
                  size: 28,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      path == null ? 'Sumber video' : 'Video siap diproses',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(name, style: Theme.of(context).textTheme.bodyMedium),
                    if (path == null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Gunakan file lokal agar preview, subtitle, dan render berjalan konsisten.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: meta.map((item) => _MetaPill(label: item)).toList(),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onPick,
                  icon: Icon(path == null ? Icons.add : Icons.sync),
                  label: Text(path == null ? 'Pilih video utama' : 'Ganti video'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb > 1024) {
      final gb = mb / 1024;
      return '${gb.toStringAsFixed(1)} GB';
    }
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class _MetaPill extends StatelessWidget {
  final String label;

  const _MetaPill({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
