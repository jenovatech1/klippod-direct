import '../clip_inspect.dart';
import '../creator_page.dart';
import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';

class QueueTile extends StatelessWidget {
  final RenderJob job;
  final VoidCallback? onPlay;
  final VoidCallback? onExport;
  final VoidCallback? onShare;
  final VoidCallback? onCaption;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;
  final VoidCallback? onRetry;
  final String? exportHint;

  const QueueTile({
    super.key,
    required this.job,
    this.onPlay,
    this.onExport,
    this.onShare,
    this.onCaption,
    this.onEdit,
    this.onRemove,
    this.onRetry,
    this.exportHint,
  });

  @override
  Widget build(BuildContext context) {
    final status = job.status;
    final progress = job.progress;
    final hasError = status == RenderStatus.failed;
    final isDone = status == RenderStatus.done;
    final isProcessing = status == RenderStatus.processing;
    final tone = hasError
        ? AppTheme.danger
        : isDone
        ? AppTheme.success
        : AppTheme.info;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceRaised,
        borderRadius: KlippodUi.borderMd,
        border: Border.all(color: tone.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  isDone
                      ? Icons.task_alt
                      : hasError
                      ? Icons.error_outline
                      : Icons.motion_photos_on_outlined,
                  color: tone,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      job.label,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    _StatusPill(label: _statusLabel(status), color: tone),
                  ],
                ),
              ),
              if (onRemove != null)
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: onRemove,
                  tooltip: 'Hapus dari antrian',
                ),
            ],
          ),
          if (isProcessing) ...[
            const SizedBox(height: 14),
            LinearProgressIndicator(value: progress.clamp(0, 1), minHeight: 7),
            const SizedBox(height: 8),
            Text(
              job.errorMessage != null && job.errorMessage!.isNotEmpty
                  ? job.errorMessage!
                  : '${(progress * 100).toStringAsFixed(0)}% selesai',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (!isProcessing &&
              !isDone &&
              job.errorMessage != null &&
              job.errorMessage!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (hasError ? AppTheme.danger : AppTheme.accent)
                    .withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                job.errorMessage!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: hasError ? AppTheme.danger : AppTheme.accentStrong,
                ),
              ),
            ),
          ],
          if (isDone || hasError) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (hasError && onRetry != null)
                  OutlinedButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Ulangi render'),
                  ),
                if (isDone && onPlay != null)
                  FilledButton.icon(
                    onPressed: onPlay,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Preview hasil'),
                  ),
                if (isDone && (job.outputPath ?? '').isNotEmpty)
                  for (final background in [true, false])
                    OutlinedButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => CreatorPage(
                            startWithBackground: background,
                            source: job.outputPath!,
                            title: job.label,
                          ),
                        ),
                      ),
                      icon: Icon(
                        background
                            ? Icons.person_outline
                            : Icons.photo_outlined,
                      ),
                      label: Text(background ? 'Hapus latar' : 'Thumbnail'),
                    ),
                if (isDone && (job.outputPath??'').isNotEmpty)
                  OutlinedButton.icon(onPressed:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>ClipInspect(job))),icon:const Icon(Icons.fact_check_outlined),label:const Text('Cek sebelum posting')),
                if (isDone && onEdit != null)
                  OutlinedButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
                if (isDone && onExport != null)
                  OutlinedButton.icon(
                    onPressed: onExport,
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Simpan ke galeri'),
                  ),
                if (isDone &&
                    onExport != null &&
                    exportHint != null &&
                    exportHint!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      exportHint!,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white54,
                      ),
                    ),
                  ),
                if (isDone && onShare != null)
                  OutlinedButton.icon(
                    onPressed: onShare,
                    icon: const Icon(Icons.share_rounded),
                    label: const Text('Bagikan'),
                  ),
                if (isDone && onCaption != null)
                  OutlinedButton.icon(
                    onPressed: onCaption,
                    icon: const Icon(Icons.tag_rounded),
                    label: const Text('Caption TikTok'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _statusLabel(RenderStatus status) {
    switch (status) {
      case RenderStatus.queued:
        return 'Menunggu giliran';
      case RenderStatus.processing:
        return 'Sedang dirender';
      case RenderStatus.done:
        return 'Selesai';
      case RenderStatus.failed:
        return 'Perlu perhatian';
    }
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
