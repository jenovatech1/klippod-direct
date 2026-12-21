import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/services/klippod_ai.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/ui/clips/clip_segment_row.dart';
import 'package:klippod/ui/dialogs/ai_key_required_dialog.dart';

/// Dipakai hanya di panel lanjutan; alur utama = Get clips in 1 click di detail.
class AutoClipsSection extends ConsumerWidget {
  final ClipFormState state;
  final ClipFormNotifier notifier;
  final AiOrchestrator ai;
  final VideoPipeline pipeline;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onApplied;

  const AutoClipsSection({
    super.key,
    required this.state,
    required this.notifier,
    required this.ai,
    required this.pipeline,
    this.onOpenSettings,
    this.onApplied,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasResults = state.segments.any(
      (s) =>
          s.start != null || s.end != null || (s.caption?.isNotEmpty ?? false),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          KlippodAi.instance.enabled ? 'Klippod AI · saldo bersama' : 'Model: ${GroqService.defaultTranscriptionModel} · ${GroqService.defaultClipPlanningModel}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: state.autoDetecting || state.localPath == null
              ? null
              : () async {
                  if (!state.hasAnyAiKey) {
                    final go = await showAiKeyRequiredDialog(
                      context,
                      onOpenSettings: onOpenSettings,
                    );
                    if (!go) return;
                    if (!ref.read(clipFormProvider).hasAnyAiKey) return;
                  }
                  if (!context.mounted) return;
                  final messenger = ScaffoldMessenger.of(context);
                  final err = await notifier.detectAutoClips(
                    aiOrchestrator: ai,
                    pipeline: pipeline,
                    forceRefresh: true,
                    onProcessWindowAdjusted: (message) {
                      messenger.showSnackBar(SnackBar(content: Text(message)));
                    },
                  );
                  if (!context.mounted) return;
                  if (err != null) {
                    messenger.showSnackBar(SnackBar(content: Text(err)));
                  } else {
                    messenger.showSnackBar(
                      const SnackBar(content: Text('Hook ditemukan.')),
                    );
                    onApplied?.call();
                  }
                },
          icon: state.autoDetecting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome),
          label: Text(
            state.autoDetecting ? 'Menganalisis...' : 'Ulangi deteksi AI',
          ),
        ),
        if (hasResults) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: state.autoDetecting || state.localPath == null
                ? null
                : () async {
                    if (!state.hasAnyAiKey) {
                      final go = await showAiKeyRequiredDialog(
                        context,
                        onOpenSettings: onOpenSettings,
                      );
                      if (!go) return;
                      if (!ref.read(clipFormProvider).hasAnyAiKey) return;
                    }
                    if (!context.mounted) return;
                    final messenger = ScaffoldMessenger.of(context);
                    final err = await notifier.detectMoreClips(
                      aiOrchestrator: ai,
                      pipeline: pipeline,
                    );
                    if (!context.mounted) return;
                    if (err != null) {
                      messenger.showSnackBar(SnackBar(content: Text(err)));
                    } else {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('Momen baru ditambahkan.')),
                      );
                      onApplied?.call();
                    }
                  },
            icon: const Icon(Icons.find_replace_rounded),
            label: const Text('Cari klip lagi'),
          ),
          const SizedBox(height: 12),
          ...state.segments.map(
            (seg) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ClipSegmentRow(
                segment: seg,
                showCaption: false,
                showSecondaryStart:
                    layoutModeUsesSecondaryVideo(state.gamerLayout.mode) &&
                    state.secondaryLocalPath != null,
                secondaryRole: state.gamerLayout.mode == LayoutMode.columnSplit
                    ? 'kolom kanan'
                    : 'panel bawah',
                onChanged: (start, end, caption, {secondaryStart}) =>
                    notifier.updateSegment(
                      seg.index,
                      start: start,
                      end: end,
                      secondaryStart: secondaryStart,
                      caption: caption,
                    ),
                onRemove: state.segments.length > 1
                    ? () => notifier.removeSegment(seg.index)
                    : null,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
