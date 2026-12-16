import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/queue/placeholder_row.dart';
import 'package:klippod/ui/queue/queue_tile.dart';

class RenderQueueSection extends ConsumerWidget {
  final ClipFormState state;
  final ClipFormNotifier notifier;
  final VideoPipeline pipeline;
  final Future<void> Function() onGenerateQueue;
  final ValueChanged<RenderJob> onPlayJob;
  final Future<void> Function(RenderJob) onExportJob;
  final Future<void> Function(RenderJob) onShareJob;
  final ValueChanged<RenderJob>? onEditJob;
  final ValueChanged<RenderJob>? onCaptionJob;

  const RenderQueueSection({
    super.key,
    required this.state,
    required this.notifier,
    required this.pipeline,
    required this.onGenerateQueue,
    required this.onPlayJob,
    required this.onExportJob,
    required this.onShareJob,
    this.onEditJob,
    this.onCaptionJob,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final freeUser = !ref.watch(purchaseNotifierProvider).hasEntitlement;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _InfoPill(label: '${state.queue.length} job total'),
            _InfoPill(
              label:
                  '${state.queue.where((j) => j.status == RenderStatus.done).length} selesai',
            ),
            _InfoPill(
              label:
                  '${state.queue.where((j) => j.status == RenderStatus.failed).length} gagal',
            ),
          ],
        ),
        const SizedBox(height: 14),
        _QualitySelector(
          quality: state.renderQuality,
          onChanged: state.rendering ? null : notifier.setRenderQuality,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: state.rendering ? null : onGenerateQueue,
                icon: state.rendering
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.playlist_add),
                label: Text(
                  state.rendering ? 'Merender...' : 'Render semua klip',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (state.rendering) ...[
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              const Text(
                'Sedang memproses...',
                style: TextStyle(color: Colors.white70),
              ),
              const Spacer(),
            ] else
              const Spacer(),
            IconButton(
              tooltip: 'Kosongkan antrian',
              onPressed: state.queue.isEmpty
                  ? null
                  : () => notifier.clearQueue(pipeline: pipeline),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (state.queue.isEmpty)
          const PlaceholderRow(
            icon: Icons.queue_play_next,
            text: 'Belum ada klip di antrian. Tambahkan dulu.',
          )
        else
          Column(
            children: state.queue
                .map(
                  (job) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: QueueTile(
                      job: job,
                      onRetry: job.status == RenderStatus.failed
                          ? () => notifier.retryJob(job.id)
                          : null,
                      onRemove: () =>
                          notifier.removeJob(job.id, pipeline: pipeline),
                      onPlay: job.outputPath != null
                          ? () => onPlayJob(job)
                          : null,
                      onEdit: job.status == RenderStatus.done &&
                              job.draftId != null &&
                              onEditJob != null &&
                              !state.rendering
                          ? () => onEditJob!(job)
                          : null,
                      onExport: job.outputPath != null
                          ? () => onExportJob(job)
                          : null,
                      onShare: job.outputPath != null
                          ? () => onShareJob(job)
                          : null,
                      onCaption: job.status == RenderStatus.done && onCaptionJob != null
                          ? () => onCaptionJob!(job)
                          : null,
                      exportHint: freeUser
                          ? 'Tanpa Pro: butuh upgrade untuk simpan ke galeri.'
                          : null,
                    ),
                  ),
                )
                .toList(),
          ),
      ],
    );
  }
}

class _QualitySelector extends StatelessWidget {
  final RenderQuality quality;
  final ValueChanged<RenderQuality>? onChanged;

  const _QualitySelector({required this.quality, this.onChanged});

  @override
  Widget build(BuildContext context) {
    const options = [
      (RenderQuality.lite, 'Lite', '4 Mbps'),
      (RenderQuality.standard, 'Standard', '8 Mbps'),
      (RenderQuality.high, 'Highest', '12 Mbps'),
    ];
    return Row(
      children: options.map((opt) {
        final (q, label, bitrate) = opt;
        final selected = quality == q;
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 6),
            child: GestureDetector(
              onTap: onChanged != null ? () => onChanged!(q) : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: KlippodUi.surfaceDecoration(
                  highlighted: selected,
                ),
                child: Column(
                  children: [
                    Text(
                      label,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: selected
                            ? FontWeight.w800
                            : FontWeight.w500,
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Colors.white70,
                      ),
                    ),
                    Text(
                      bitrate,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: selected
                            ? Theme.of(
                                context,
                              ).colorScheme.primary.withValues(alpha: 0.8)
                            : Colors.white38,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _InfoPill extends StatelessWidget {
  final String label;

  const _InfoPill({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.accentSoft,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTheme.separator),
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
