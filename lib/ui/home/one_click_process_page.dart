import '../moment_deck.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/gemini_service.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/services/share_service.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/paywall/paywall_page.dart';
import 'package:klippod/ui/queue/queue_tile.dart';
import 'package:klippod/ui/queue/tiktok_caption_dialog.dart';
import 'package:klippod/ui/preview/clip_draft_edit.dart';
import 'package:klippod/utils/device_memory.dart';
import 'package:klippod/utils/tiktok_caption.dart';
import 'package:klippod/widgets/player_page.dart';
import 'package:klippod/widgets/own_ai_clip_panel.dart';
import 'package:klippod/services/own_ai_clip.dart';

enum OneClickPhase {
  transcribing,
  generating,
  review,
  ownAi,
  rendering,
  done,
  error,
}

/// Alur penuh setelah «Buat klip dalam 1 klik»: transkrip → klip → render → selesai.
class OneClickProcessPage extends ConsumerStatefulWidget {
  final VideoPipeline pipeline;
  final Duration processFrom;
  final Duration processTo;
  final List<(Duration, Duration)> extraProcessRanges;
  final bool processRangeUserSet;
  final bool skipAutoDetect;
  final String? clipInstruction;
  final VoidCallback onOpenSettings;
  final VoidCallback onPickOverlayImage;
  final Future<void> Function() onPickVideo;
  final Future<void> Function() onPickSecondaryVideo;
  final Future<void> Function() onGenerateQueue;
  final ValueChanged<RenderJob>? onPlayJob;
  final bool resumeAtDone;

  const OneClickProcessPage({
    super.key,
    required this.pipeline,
    required this.processFrom,
    required this.processTo,
    this.extraProcessRanges = const [],
    this.processRangeUserSet = false,
    this.skipAutoDetect = false,
    this.clipInstruction,
    this.resumeAtDone = false,
    required this.onOpenSettings,
    required this.onPickOverlayImage,
    required this.onPickVideo,
    required this.onPickSecondaryVideo,
    required this.onGenerateQueue,
    this.onPlayJob,
  });

  @override
  ConsumerState<OneClickProcessPage> createState() =>
      _OneClickProcessPageState();
}

class _OneClickProcessPageState extends ConsumerState<OneClickProcessPage> {
  OneClickPhase _phase = OneClickPhase.transcribing;
  String _statusLabel = 'Menyiapkan…';
  String? _errorMessage;
  List<ClipSegment> _previewSegments = const [];
  bool _pipelineStarted = false;
  bool _aborted = false;

  double _transcribeProgress = 0;
  double _generateProgress = 0;
  bool _transcribeComplete = false;
  bool _generateComplete = false;

  bool get _canLeave =>
      _phase == OneClickPhase.done ||
      _phase == OneClickPhase.error ||
      _phase == OneClickPhase.review;

  Future<void> _confirmCancel() async {
    if (_aborted || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Batalkan proses?'),
        content: const Text(
          'Transkripsi atau render yang sedang berjalan akan dihentikan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Tetap proses'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Batalkan proses'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _aborted = true;
    ref.read(clipFormProvider.notifier).cancelOneClickFlow(widget.pipeline);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    if (widget.resumeAtDone) {
      _phase = OneClickPhase.done;
      _pipelineStarted = true;
      _transcribeComplete = true;
      _generateComplete = true;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _runPipeline());
  }

  Future<void> _runPipeline() async {
    if (_pipelineStarted) return;
    _pipelineStarted = true;

    final notifier = ref.read(clipFormProvider.notifier);
    final ai = ref.read(aiOrchestratorProvider);

    // One-click = workflow "klip" (standard). Jangan sampai layout gamer/dual kebawa dari project lama
    // dan bikin FFmpeg ngakses input [1:v]/[1:a] padahal user tidak pilih mode gamer.
    final st0 = ref.read(clipFormProvider);
    final hasSecondary =
        st0.secondaryLocalPath != null &&
        st0.secondaryLocalPath!.isNotEmpty &&
        st0.secondarySourceInfo != null;
    if (!hasSecondary && st0.gamerLayout.mode == LayoutMode.dualSplit) {
      notifier.setLayoutMode(LayoutMode.standard);
    }
    if (st0.projectKind == ProjectKind.dualSplit && !hasSecondary) {
      notifier.setProjectKind(ProjectKind.clip);
    }

    notifier.clearQueue(pipeline: widget.pipeline);

    if (widget.skipAutoDetect) {
      final manual = ref.read(clipFormProvider);
      if (manual.segments.isEmpty) {
        setState(() {
          _phase = OneClickPhase.error;
          _errorMessage = 'Isi range clip manual dulu.';
        });
        return;
      }
      setState(() {
        _phase = OneClickPhase.generating;
        _transcribeComplete = true;
        _transcribeProgress = 1;
        _generateComplete = true;
        _generateProgress = 1;
        _statusLabel = '${manual.segments.length} klip siap dirender';
        _previewSegments = manual.segments;
      });
    } else {
      notifier.setMode(ClipMode.auto);

      await notifier.refreshAiProviders(
        groqService: ref.read(groqServiceProvider),
        geminiService: ref.read(geminiServiceProvider),
      );
      if (!mounted) return;

      final detectErr = await notifier.detectAutoClips(
        aiOrchestrator: ai,
        pipeline: widget.pipeline,
        processFrom: widget.processFrom,
        processTo: widget.processTo,
        extraProcessRanges: widget.extraProcessRanges,
        userSetProcessRange: widget.processRangeUserSet,
        forceRefresh: true, // jangan pakai cache/klip manual lama
        clipInstruction: widget.clipInstruction,
        onProcessWindowAdjusted: (message) {
          if (!mounted) return;
          setState(() => _statusLabel = message);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        },
        onProgress: (u) {
          if (!mounted) return;
          setState(() {
            _statusLabel = u.label;
            switch (u.stage) {
              case DetectProgressStage.transcribe:
                _phase = OneClickPhase.transcribing;
                _transcribeProgress = u.progress;
                _transcribeComplete = u.progress >= 1;
              case DetectProgressStage.generateClips:
                _phase = OneClickPhase.generating;
                _transcribeComplete = true;
                _transcribeProgress = 1;
                _generateProgress = u.progress;
                _generateComplete = u.progress >= 1;
            }
          });
        },
        onSegments: (segments) {
          if (!mounted) return;
          setState(() {
            _phase = OneClickPhase.generating;
            _previewSegments = segments;
            _transcribeComplete = true;
            _transcribeProgress = 1;
            _generateProgress = segments.isEmpty
                ? _generateProgress
                : (segments.length / 10).clamp(0.0, 0.98);
            _statusLabel = 'Klip ${segments.length} siap…';
          });
        },
      );

      if (!mounted || _aborted) return;
      if (detectErr != null) {
        setState(() {
          _phase = OneClickPhase.error;
          _errorMessage = detectErr;
        });
        return;
      }

      final afterDetect = ref.read(clipFormProvider);
      if (afterDetect.ownAiWaiting) {
        setState(() {
          _phase = OneClickPhase.ownAi;
          _transcribeComplete = true;
          _transcribeProgress = 1;
          _statusLabel = 'Paste hasil AI kamu di bawah';
        });
        return;
      }

      if (afterDetect.segments.isEmpty) {
        setState(() {
          _phase = OneClickPhase.error;
          _errorMessage = 'Tidak ada klip yang bisa dibuat.';
        });
        return;
      }

      setState(() {
        _phase = OneClickPhase.review;
        _transcribeComplete = true;
        _transcribeProgress = 1;
        _generateComplete = true;
        _generateProgress = 1;
        _statusLabel = '${afterDetect.segments.length} klip ditemukan';
        _previewSegments = afterDetect.segments;
      });
      return;
    }

    if (_aborted || !mounted) return;
    await _continuePipeline();
  }

  Future<void> _continuePipeline() async {
    final notifier = ref.read(clipFormProvider.notifier);
    final ai = ref.read(aiOrchestratorProvider);
    final purchaseNotifier = ref.read(purchaseNotifierProvider.notifier);

    await notifier.refreshAiProviders(
      groqService: ref.read(groqServiceProvider),
      geminiService: ref.read(geminiServiceProvider),
    );
    if (!mounted || _aborted) return;

    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted || _aborted) return;

    notifier.enqueueJobs(replace: true, selectedOnly: _phase==OneClickPhase.review);
    if (!mounted || _aborted) return;
    if (!await confirmRenderIfMemoryLow(context)) {
      if (!mounted) return;
      setState(() {
        _phase = OneClickPhase.error;
        _statusLabel = 'Render dibatalkan (RAM rendah).';
      });
      return;
    }
    if (!mounted || _aborted) return;
    final liveForm = ref.read(clipFormProvider);
    if (!await confirmAv1SubtitleIfNeeded(
      context,
      codecName: liveForm.sourceInfo?.codecName,
      includeSubtitles: liveForm.includeSubtitles,
    )) {
      if (!mounted) return;
      setState(() {
        _phase = OneClickPhase.error;
        _statusLabel = 'Render dibatalkan (AV1 + subtitle).';
      });
      return;
    }
    setState(() {
      _phase = OneClickPhase.rendering;
      _transcribeComplete = true;
      _transcribeProgress = 1;
      _generateComplete = true;
      _generateProgress = 1;
      _statusLabel = 'Merender klip 1…';
    });

    final addWatermark = await purchaseNotifier.shouldAddBrandingWatermark();
    await notifier.processQueue(
      pipeline: widget.pipeline,
      aiOrchestrator: ai,
      addWatermark: addWatermark,
    );

    if (!mounted) return;
    final queue = ref.read(clipFormProvider).queue;
    final doneCount = queue.where((j) => j.status == RenderStatus.done).length;
    final failCount = queue
        .where((j) => j.status == RenderStatus.failed)
        .length;
    final String statusLabel;
    if (doneCount == 0 && failCount > 0) {
      statusLabel = 'Render gagal ($failCount klip)';
    } else if (failCount > 0 && doneCount > 0) {
      statusLabel = 'Selesai sebagian · $doneCount ok, $failCount gagal';
    } else if (doneCount > 0) {
      statusLabel = 'Semua klip selesai ($doneCount)';
    } else {
      statusLabel = 'Tidak ada klip yang berhasil';
    }
    setState(() {
      _phase = OneClickPhase.done;
      _transcribeComplete = true;
      _transcribeProgress = 1;
      _generateComplete = true;
      _generateProgress = 1;
      _statusLabel = statusLabel;
    });
    ref
        .read(clipFormProvider.notifier)
        .setProjectEntryRoute(ProjectEntryRoute.oneClick);
  }

  void _openPlayer(RenderJob job) {
    final path = job.outputPath;
    if (path == null) return;
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(path: path, title: job.label),
      ),
    );
  }

  Future<void> _exportJob(RenderJob job) async {
    final path = job.outputPath;
    if (path == null) return;
    var hasEntitlement = await ref
        .read(purchaseNotifierProvider.notifier)
        .hasEntitlementForRender();
    if (!hasEntitlement) {
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const PaywallPage()));
      if (!mounted) return;
      hasEntitlement = await ref
          .read(purchaseNotifierProvider.notifier)
          .hasEntitlementForRender();
      if (!hasEntitlement) return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('Menyimpan ke galeri…')),
    );
    try {
      await widget.pipeline.exportToDownloads(path);
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Tersimpan di album Klippod.')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Gagal simpan: $e')));
    }
  }

  Future<void> _shareJob(RenderJob job) async {
    final path = job.outputPath;
    if (path == null) return;
    var hasEntitlement = await ref
        .read(purchaseNotifierProvider.notifier)
        .hasEntitlementForRender();
    if (!hasEntitlement) {
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const PaywallPage()));
      if (!mounted) return;
      hasEntitlement = await ref
          .read(purchaseNotifierProvider.notifier)
          .hasEntitlementForRender();
      if (!hasEntitlement) return;
    }
    await ShareService.shareGeneral(path);
  }

  Future<void> _showTikTokCaption(RenderJob job) async {
    final state = ref.read(clipFormProvider);
    ClipSegment? seg;
    for (final s in state.segments) {
      if (s.index == job.segmentIndex) {
        seg = s;
        break;
      }
    }
    final hook = (seg?.caption ?? job.label).trim();
    if (!mounted) return;
    await showTikTokCaptionDialog(
      context,
      input: TikTokCaptionInput(
        hookText: hook.isNotEmpty ? hook : 'Tonton ini',
        viralityReason: seg?.viralityReason,
        sourceChannel: state.sourceChannel,
      ),
    );
  }

  Future<void> _editJob(RenderJob job) async {
    await openClipDraftEditor(
      context: context,
      ref: ref,
      job: job,
      pipeline: widget.pipeline,
      onPickOverlayImage: widget.onPickOverlayImage,
      onOpenSettings: widget.onOpenSettings,
      onPickVideo: widget.onPickVideo,
      onPickSecondaryVideo: widget.onPickSecondaryVideo,
      onGenerateQueue: widget.onGenerateQueue,
      onPlayJob: _openPlayer,
    );
  }

  double _renderOverallProgress(List<RenderJob> queue) {
    if (queue.isEmpty) return 0;
    var sum = 0.0;
    for (final job in queue) {
      switch (job.status) {
        case RenderStatus.done:
          sum += 1;
        case RenderStatus.failed:
          sum += 1;
        case RenderStatus.processing:
          sum += job.progress.clamp(0, 1);
        case RenderStatus.queued:
          break;
      }
    }
    return (sum / queue.length).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(clipFormProvider);
    final notifier = ref.read(clipFormProvider.notifier);
    final queue = state.queue;
    final rendering = state.rendering;
    final overallRender = _renderOverallProgress(queue);

    return PopScope(
      canPop: _canLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _canLeave) return;
        _confirmCancel();
      },
      child: Scaffold(
        backgroundColor: AppTheme.background,
        appBar: AppBar(
          title: Text(_phaseTitle(_phase)),
          automaticallyImplyLeading: _canLeave,
          leading: _canLeave
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Batal',
                  onPressed: _confirmCancel,
                ),
        ),
        body: Stack(
          children: [
            const KlippodBackdrop(),
            SafeArea(
              child: _phase == OneClickPhase.done
                  ? _DoneBody(
                      queue: queue,
                      onPlay: _openPlayer,
                      onExport: _exportJob,
                      onShare: _shareJob,
                      onCaption: _showTikTokCaption,
                      onEdit: _editJob,
                      onClose: () => Navigator.of(context).pop(),
                      onFindMore: state.autoDetecting ? null : _findMoreClips,
                    )
                  : _phase == OneClickPhase.error
                  ? _ErrorBody(
                      message: _errorMessage ?? 'Terjadi kesalahan.',
                      onBack: () => Navigator.of(context).pop(),
                      onSettings: widget.onOpenSettings,
                    )
                  : ListView(
                      padding: const EdgeInsets.all(20),
                      children: [
                        _PhaseHeader(phase: _phase),
                        const SizedBox(height: 20),
                        _StepProgressCard(
                          title: '1. Transkripsi',
                          progress: _transcribeProgress,
                          isActive: _phase == OneClickPhase.transcribing,
                          isComplete: _transcribeComplete,
                        ),
                        const SizedBox(height: 10),
                        _StepProgressCard(
                          title: '2. Membuat klip',
                          progress: _generateProgress,
                          isActive: _phase == OneClickPhase.generating,
                          isComplete: _generateComplete,
                        ),
                        const SizedBox(height: 10),
                        _StepProgressCard(
                          title: '3. Rendering',
                          progress: overallRender,
                          isActive: _phase == OneClickPhase.rendering,
                          isComplete: _phase == OneClickPhase.done,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          _phase == OneClickPhase.rendering
                              ? _renderStatusLabel(queue)
                              : _statusLabel,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (!_canLeave) ...[
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: _confirmCancel,
                              child: const Text('Batal'),
                            ),
                          ),
                        ],
                        if (_phase == OneClickPhase.ownAi) ...[
                          const SizedBox(height: 16),
                          OwnAiClipPanel(
                            exportText: ref
                                .watch(clipFormProvider)
                                .ownAiExportText,
                            exportFileName: ownAiExportFileName(
                              ref
                                  .watch(clipFormProvider)
                                  .localPath
                                  ?.split(RegExp(r'[\\/]'))
                                  .last,
                            ),
                            videoDuration:
                                ref
                                    .watch(clipFormProvider)
                                    .sourceInfo
                                    ?.duration ??
                                const Duration(hours: 2),
                            onApply: (paste) async {
                              final err = await ref
                                  .read(clipFormProvider.notifier)
                                  .applyOwnAiPaste(paste);
                              if (!context.mounted) return;
                              if (err != null) {
                                ScaffoldMessenger.of(
                                  context,
                                ).showSnackBar(SnackBar(content: Text(err)));
                                return;
                              }
                              final segs = ref.read(clipFormProvider).segments;
                              setState(() {
                                _phase = OneClickPhase.generating;
                                _generateComplete = true;
                                _generateProgress = 1;
                                _previewSegments = segs;
                                _statusLabel =
                                    '${segs.length} klip dari AI kamu';
                              });
                              await _continuePipeline();
                            },
                          ),
                        ],
                        if ((_phase == OneClickPhase.generating ||
                                _phase == OneClickPhase.review) &&
                            _previewSegments.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          Text(
                            'Klip ditemukan',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 8),
                          ...(_phase==OneClickPhase.review ? state.segments : _previewSegments).map(
                            (s) => Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Opacity(opacity: s.enabled ? 1 : .4, child: _SegmentChip(segment: s)),
                            ),
                          ),
                        ],
                        if (_phase == OneClickPhase.review) ...[
                          const SizedBox(height: 16),
                          if(state.localPath!=null&&state.segments.isNotEmpty&&state.segments.every((c)=>c.start!=null&&c.end!=null&&c.sceneRanges.isEmpty))
                            OutlinedButton.icon(icon:const Icon(Icons.swipe_vertical_rounded), label:Text('Tinjau momen · ${state.segments.where((c)=>c.enabled).length} dipilih'), onPressed:state.autoDetecting?null:()async{
                             final clips=state.segments;
                             final result=await reviewMoments(context,clips,{for(int i=0;i<clips.length;i++)if(clips[i].enabled)i},(i)=>LocalMoment(clips[i].sourcePath??state.localPath!,clips[i]));
                             if(!mounted||result==null)return;
                             for(int i=0;i<clips.length;i++){if(clips[i].enabled!=result.contains(i))notifier.updateSegment(i,enabled:result.contains(i));}
                            }),
                          OutlinedButton.icon(
                            onPressed: state.autoDetecting
                                ? null
                                : _findMoreClips,
                            icon: const Icon(Icons.find_replace_rounded),
                            label: const Text('Cari klip lagi'),
                          ),
                          const SizedBox(height: 10),
                          FilledButton.icon(
                            onPressed: state.autoDetecting||!state.segments.any((c)=>c.enabled)
                                ? null
                                : () => _continuePipeline(),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text('Lanjut render (${state.segments.where((c)=>c.enabled).length})'),
                          ),
                        ],
                        if (_phase == OneClickPhase.rendering) ...[
                          const SizedBox(height: 20),
                          if (rendering)
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () => notifier.skipToNextRenderClip(
                                  widget.pipeline,
                                ),
                                icon: const Icon(Icons.skip_next_rounded),
                                label: const Text('Lewati klip ini'),
                              ),
                            ),
                          const SizedBox(height: 12),
                          ...queue.map(
                            (job) => Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: QueueTile(
                                job: job,
                                onRemove:
                                    job.status == RenderStatus.queued ||
                                        job.status == RenderStatus.processing
                                    ? () => notifier.removeJob(
                                        job.id,
                                        pipeline: widget.pipeline,
                                      )
                                    : null,
                                onPlay: job.status == RenderStatus.done
                                    ? () => _openPlayer(job)
                                    : null,
                                onEdit:
                                    job.status == RenderStatus.done &&
                                        job.draftId != null &&
                                        !rendering
                                    ? () => _editJob(job)
                                    : null,
                                onExport: job.status == RenderStatus.done
                                    ? () => _exportJob(job)
                                    : null,
                                onShare: job.status == RenderStatus.done
                                    ? () => _shareJob(job)
                                    : null,
                                onCaption: job.status == RenderStatus.done
                                    ? () => _showTikTokCaption(job)
                                    : null,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _findMoreClips() async {
    final notifier = ref.read(clipFormProvider.notifier);
    final ai = ref.read(aiOrchestratorProvider);
    setState(() {
      _statusLabel = 'Mencari momen baru…';
      _phase = OneClickPhase.generating;
      _generateComplete = false;
      _generateProgress = 0.15;
    });
    final err = await notifier.detectMoreClips(
      aiOrchestrator: ai,
      pipeline: widget.pipeline,
      clipInstruction: widget.clipInstruction,
      onProgress: (u) {
        if (!mounted) return;
        setState(() {
          _statusLabel = u.label;
          _generateProgress = u.progress;
          _generateComplete = u.progress >= 1;
        });
      },
      onSegments: (segments) {
        if (!mounted) return;
        setState(() => _previewSegments = segments);
      },
    );
    if (!mounted) return;
    final segs = ref.read(clipFormProvider).segments;
    setState(() {
      _phase = OneClickPhase.review;
      _generateComplete = true;
      _generateProgress = 1;
      _previewSegments = segs;
      _statusLabel = err ?? '${segs.length} klip siap';
    });
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  String _phaseTitle(OneClickPhase phase) => switch (phase) {
    OneClickPhase.transcribing => 'Transkripsi',
    OneClickPhase.generating => 'Membuat klip',
    OneClickPhase.review => 'Review klip',
    OneClickPhase.ownAi => 'AI sendiri',
    OneClickPhase.rendering => 'Rendering',
    OneClickPhase.done => 'Selesai',
    OneClickPhase.error => 'Gagal',
  };

  String _renderStatusLabel(List<RenderJob> queue) {
    final processing = queue.where((j) => j.status == RenderStatus.processing);
    if (processing.isNotEmpty) {
      final idx = queue.indexOf(processing.first) + 1;
      return 'Merender klip $idx dari ${queue.length}…';
    }
    final done = queue.where((j) => j.status == RenderStatus.done).length;
    return 'Selesai $done / ${queue.length} klip';
  }
}

class _StepProgressCard extends StatelessWidget {
  final String title;
  final double progress;
  final bool isActive;
  final bool isComplete;

  const _StepProgressCard({
    required this.title,
    required this.progress,
    required this.isActive,
    required this.isComplete,
  });

  @override
  Widget build(BuildContext context) {
    final pct = (progress.clamp(0.0, 1.0) * 100).round();
    final barColor = isComplete
        ? AppTheme.accentStrong
        : isActive
        ? AppTheme.accentStrong
        : Colors.white.withValues(alpha: 0.2);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: isActive
            ? AppTheme.accentSoft.withValues(alpha: 0.35)
            : AppTheme.surface,
        borderRadius: KlippodUi.borderMd,
        border: Border.all(
          color: isActive
              ? AppTheme.accent.withValues(alpha: 0.45)
              : AppTheme.separator,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isComplete
                    ? Icons.check_circle_rounded
                    : isActive
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 18,
                color: isComplete || isActive
                    ? AppTheme.accentStrong
                    : Colors.white38,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              Text(
                isActive || isComplete ? '$pct%' : '—',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: isActive || isComplete
                      ? AppTheme.accentStrong
                      : Colors.white38,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: (isActive || isComplete) ? progress.clamp(0.0, 1.0) : 0,
              minHeight: 7,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              color: barColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _PhaseHeader extends StatelessWidget {
  final OneClickPhase phase;

  const _PhaseHeader({required this.phase});

  @override
  Widget build(BuildContext context) {
    final (icon, title, subtitle) = switch (phase) {
      OneClickPhase.transcribing => (
        Icons.graphic_eq_rounded,
        'Transcribing',
        'Audio ditranskrip, subtitle & hook AI diproses.',
      ),
      OneClickPhase.generating => (
        Icons.auto_awesome_rounded,
        'Generating clips',
        'Klip muncul sesuai hasil AI.',
      ),
      OneClickPhase.review => (
        Icons.playlist_add_check_rounded,
        'Review klip',
        'Cari momen baru atau lanjut render.',
      ),
      OneClickPhase.rendering => (
        Icons.movie_creation_outlined,
        'Rendering',
        'Satu per satu sampai semua klip jadi.',
      ),
      _ => (Icons.hourglass_empty, '', ''),
    };
    return Row(
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: AppTheme.accentSoft,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(icon, color: AppTheme.accentStrong, size: 28),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}

class _SegmentChip extends StatelessWidget {
  final ClipSegment segment;

  const _SegmentChip({required this.segment});

  String _fmt(Duration? d) {
    if (d == null) return '--:--';
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final cap = segment.caption?.trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: KlippodUi.surfaceDecoration(),
      child: Row(
        children: [
          Icon(Icons.content_cut, size: 18, color: AppTheme.accentStrong),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              cap?.isNotEmpty == true
                  ? cap!
                  : 'Klip ${segment.index + 1} · ${_fmt(segment.start)}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _DoneBody extends StatelessWidget {
  final List<RenderJob> queue;
  final void Function(RenderJob) onPlay;
  final void Function(RenderJob) onExport;
  final void Function(RenderJob) onShare;
  final void Function(RenderJob) onCaption;
  final void Function(RenderJob) onEdit;
  final VoidCallback onClose;
  final VoidCallback? onFindMore;

  const _DoneBody({
    required this.queue,
    required this.onPlay,
    required this.onExport,
    required this.onShare,
    required this.onCaption,
    required this.onEdit,
    required this.onClose,
    this.onFindMore,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Icon(Icons.check_circle, color: AppTheme.accentStrong, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Done — ${queue.where((j) => j.status == RenderStatus.done).length} klip siap',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
        ),
        if (onFindMore != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onFindMore,
                icon: const Icon(Icons.find_replace_rounded),
                label: const Text('Cari klip lagi'),
              ),
            ),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            itemCount: queue.length,
            itemBuilder: (context, i) {
              final job = queue[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: QueueTile(
                  job: job,
                  onPlay: job.status == RenderStatus.done
                      ? () => onPlay(job)
                      : null,
                  onEdit: job.status == RenderStatus.done && job.draftId != null
                      ? () => onEdit(job)
                      : null,
                  onExport: job.status == RenderStatus.done
                      ? () => onExport(job)
                      : null,
                  onShare: job.status == RenderStatus.done
                      ? () => onShare(job)
                      : null,
                  onCaption: job.status == RenderStatus.done
                      ? () => onCaption(job)
                      : null,
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onClose,
              child: const Text('Kembali'),
            ),
          ),
        ),
      ],
    );
  }
}

class _ErrorBody extends StatelessWidget {
  final String message;
  final VoidCallback onBack;
  final VoidCallback onSettings;

  const _ErrorBody({
    required this.message,
    required this.onBack,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline, size: 48, color: AppTheme.danger),
          const SizedBox(height: 16),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 24),
          FilledButton(onPressed: onBack, child: const Text('Kembali')),
          const SizedBox(height: 8),
          TextButton(
            onPressed: onSettings,
            child: const Text('Pengaturan API'),
          ),
        ],
      ),
    );
  }
}
