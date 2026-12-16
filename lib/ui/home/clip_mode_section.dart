import 'package:flutter/material.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/ui/clips/auto_clips_section.dart';
import 'package:klippod/ui/clips/manual_clips_section.dart';
import 'package:klippod/ui/clips/transcript_search_panel.dart';

class ClipModeSection extends StatelessWidget {
  final ClipFormState state;
  final ClipFormNotifier notifier;
  final AiOrchestrator ai;
  final VideoPipeline pipeline;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onApplied;

  const ClipModeSection({
    super.key,
    required this.state,
    required this.notifier,
    required this.ai,
    required this.pipeline,
    this.onOpenSettings,
    this.onApplied,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<ClipMode>(
          segments: const [
            ButtonSegment(
              value: ClipMode.manual,
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Text('Manual'),
                ),
              ),
            ),
            ButtonSegment(
              value: ClipMode.auto,
              label: Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text('Otomatis'),
              ),
            ),
            ButtonSegment(
              value: ClipMode.search,
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Text('Cari kata'),
                ),
              ),
            ),
          ],
          selected: {state.mode},
          onSelectionChanged: (modes) => notifier.setMode(modes.first),
        ),
        const SizedBox(height: 16),
        if (state.mode == ClipMode.manual)
          ManualClipsSection(
            state: state,
            notifier: notifier,
          )
        else if (state.mode == ClipMode.search)
          TranscriptSearchPanel(
            state: state,
            notifier: notifier,
            onApplied: onApplied,
          )
        else
          AutoClipsSection(
            state: state,
            notifier: notifier,
            ai: ai,
            pipeline: pipeline,
            onOpenSettings: onOpenSettings,
            onApplied: onApplied,
          ),
      ],
    );
  }
}
