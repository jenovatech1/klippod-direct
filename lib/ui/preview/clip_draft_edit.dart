import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/clip_models.dart';
import '../../services/video_pipeline.dart';
import '../../state/clip_form.dart';
import 'position_preview_page.dart';

/// Buka editor fokus 1 short dari hasil render (`ClipDraft`).
Future<void> openClipDraftEditor({
  required BuildContext context,
  required WidgetRef ref,
  required RenderJob job,
  required VideoPipeline pipeline,
  required VoidCallback onPickOverlayImage,
  required VoidCallback onOpenSettings,
  required Future<void> Function() onPickVideo,
  required Future<void> Function() onPickSecondaryVideo,
  required Future<void> Function() onGenerateQueue,
  required ValueChanged<RenderJob> onPlayJob,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  // Edit memakai state clip_form yang sama dengan render queue. Membuka editor
  // saat render masih jalan akan merusak state (job lain jadi stuck). Blokir dulu.
  if (ref.read(clipFormProvider).rendering) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Tunggu semua klip selesai dirender dulu sebelum edit.'),
      ),
    );
    return;
  }
  final draftId = job.draftId;
  if (draftId == null || draftId.isEmpty) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'Draft edit belum ada. Render ulang klip ini dulu.',
        ),
      ),
    );
    return;
  }
  final notifier = ref.read(clipFormProvider.notifier);
  final draft = await notifier.loadClipDraft(draftId);
  if (draft == null) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Draft tidak ditemukan.')),
    );
    return;
  }
  final err = await notifier.applyClipDraft(draft, pipeline: pipeline);
  if (err != null) {
    messenger.showSnackBar(SnackBar(content: Text(err)));
    return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => PositionPreviewPage(
        pipeline: pipeline,
        clipScoped: true,
        onPickOverlayImage: onPickOverlayImage,
        onOpenSettings: onOpenSettings,
        onPickVideo: onPickVideo,
        onPickSecondaryVideo: onPickSecondaryVideo,
        onGenerateQueue: onGenerateQueue,
        onPlayJob: onPlayJob,
      ),
    ),
  );
  await notifier.exitClipDraftEdit();
}
