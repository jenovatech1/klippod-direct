import '../style_reference.dart';
import '../moment_deck.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/detail/output_option_sheets.dart';
import 'package:klippod/ui/home/clip_feature_controls.dart';
import 'package:klippod/ui/home/layout_template_picker_sheet.dart';
import 'package:klippod/ui/home/one_click_process_page.dart';
import 'package:klippod/ui/subtitle/opus_caption_preset_tile.dart';
import 'package:klippod/ui/watermark/watermark_editor_page.dart';
import 'package:klippod/utils/device_memory.dart';
import 'package:klippod/widgets/player_page.dart';

/// Batch render untuk klip pre-cut dari YT Downloader — bukan halaman detail manual.
class ImportedClipsBatchPage extends ConsumerStatefulWidget {
  const ImportedClipsBatchPage({
    super.key,
    required this.pipeline,
    required this.sourceTitle,
    required this.onOpenSettings,
    required this.onPickOverlayImage,
    required this.onPickVideo,
    required this.onPickSecondaryVideo,
    required this.onGenerateQueue,
  });

  final VideoPipeline pipeline;
  final String? sourceTitle;
  final VoidCallback onOpenSettings;
  final VoidCallback onPickOverlayImage;
  final Future<void> Function() onPickVideo;
  final Future<void> Function() onPickSecondaryVideo;
  final Future<void> Function() onGenerateQueue;

  @override
  ConsumerState<ImportedClipsBatchPage> createState() =>
      _ImportedClipsBatchPageState();
}

class _ImportedClipsBatchPageState
    extends ConsumerState<ImportedClipsBatchPage> {
  bool _captionExpanded = false;
  bool _autoFocusRamBlocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _refreshAutoFocusRamHint(),
    );
  }

  Future<void> _refreshAutoFocusRamHint() async {
    final info = await DeviceMemory.query();
    if (!mounted) return;
    final blocked = info?.autoFocusNotRecommended == true;
    if (blocked != _autoFocusRamBlocked) {
      setState(() => _autoFocusRamBlocked = blocked);
    }
    if (blocked && ref.read(clipFormProvider).gamerLayout.autoFocusEnabled) {
      ref.read(clipFormProvider.notifier).setAutoFocusEnabled(false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Auto Focus dimatikan: RAM perangkat rendah (tidak disarankan).',
            ),
          ),
        );
      }
    }
  }

  Future<void> _onAutoFocusToggle() async {
    final state = ref.read(clipFormProvider);
    final next = !state.gamerLayout.autoFocusEnabled;
    if (next) {
      final ok = await confirmAutoFocusIfMemoryLow(context);
      if (!ok || !mounted) return;
    }
    ref.read(clipFormProvider.notifier).setAutoFocusEnabled(next);
    setState(() {});
  }

  List<ClipSegment> get _precutSegments {
    final segs =
        ref
            .read(clipFormProvider)
            .segments
            .where((s) => (s.sourcePath ?? '').isNotEmpty)
            .toList()
          ..sort((a, b) => a.index.compareTo(b.index));
    return segs;
  }

  String _fmtDur(Duration? d) {
    if (d == null || d <= Duration.zero) return '—';
    final m = d.inMinutes;
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (m > 0) return '$m:$s';
    return '0:$s';
  }

  Future<void> _playClip(ClipSegment seg) async {
    final path = seg.sourcePath;
    if (path == null || path.isEmpty) return;
    if (!await File(path).exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('File klip tidak ditemukan')),
      );
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          path: path,
          title: seg.caption ?? 'Klip ${seg.index + 1}',
        ),
      ),
    );
  }

  Future<void> _openTemplate() async {
    final clips = _precutSegments;
    if (clips.isEmpty) return;
    final state = ref.read(clipFormProvider);
    final picked = await showLayoutTemplatePickerSheet(
      context: context,
      videoFile: File(clips.first.sourcePath!),
      otherClips: [for (final c in clips.skip(1)) File(c.sourcePath!)],
      examples:[for(final c in clips)state.transcriptCache[c.index]?.cues??const []],
      sourceInfo: state.sourceInfo,
      selected: state.layoutTemplate,
    );
    if (!mounted || picked == null) return;
    final notifier = ref.read(clipFormProvider.notifier);
    notifier.setLayoutTemplate(picked);
    if (_autoFocusRamBlocked && !state.gamerLayout.autoFocusEnabled) {
      notifier.setAutoFocusEnabled(false);
    }
  }

  Future<void> _openAspectRatioSheet() async {
    final state = ref.read(clipFormProvider);
    final picked = await showAspectRatioSheet(context, current: state.ratio);
    if (picked == null || !mounted) return;
    ref.read(clipFormProvider.notifier).setRatio(picked);
    if (picked.needsBackgroundFillChoice) {
      final fill = await showBackgroundFillSheet(
        context,
        current: ref.read(clipFormProvider).gamerLayout.backgroundFill,
      );
      if (fill != null && mounted) {
        ref.read(clipFormProvider.notifier).setBackgroundFill(fill);
      }
    }
  }

  Future<void> _openQualitySheet() async {
    final state = ref.read(clipFormProvider);
    final picked = await showQualitySheet(
      context,
      current: state.renderQuality,
    );
    if (picked != null && mounted) {
      ref.read(clipFormProvider.notifier).setRenderQuality(picked);
    }
  }

  Future<void> _openWatermarkEditor() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            WatermarkEditorPage(onPickLogo: widget.onPickOverlayImage),
      ),
    );
  }

  Future<void> _onCaptionPreset(String id) async {
    final notifier = ref.read(clipFormProvider.notifier);
    final state = ref.read(clipFormProvider);
    if (!state.includeSubtitles) notifier.toggleSubtitles(true);
    notifier.applySubtitlePreset(id);
  }

  Future<void> _generateAll() async {
    final segs = _precutSegments;
    if (segs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak ada klip untuk dirender')),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OneClickProcessPage(
          pipeline: widget.pipeline,
          processFrom: Duration.zero,
          processTo: segs.first.end ?? const Duration(minutes: 2),
          skipAutoDetect: true,
          onOpenSettings: widget.onOpenSettings,
          onPickOverlayImage: widget.onPickOverlayImage,
          onPickVideo: widget.onPickVideo,
          onPickSecondaryVideo: widget.onPickSecondaryVideo,
          onGenerateQueue: widget.onGenerateQueue,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(clipFormProvider);
    final segs = _precutSegments;
    final watermarkOn =
        state.overlay.enabled &&
        ((state.overlay.imagePath?.isNotEmpty ?? false) ||
            (state.overlay.text?.trim().isNotEmpty ?? false));
    final autoFocusOn = state.gamerLayout.autoFocusEnabled;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(title: const Text('Klip siap render'), centerTitle: true),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                if ((widget.sourceTitle ?? '').isNotEmpty)
                  Text(
                    widget.sourceTitle!,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                const SizedBox(height: 6),
                Text(
                  '${segs.length} klip · Satu template untuk semua klip.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 16),
                ...segs.map(
                  (seg) => Card(
                    color: AppTheme.surfaceRaised,
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppTheme.accentSoft,
                        child: Text('${seg.index + 1}'),
                      ),
                      title: Text(
                        seg.caption ?? 'Klip ${seg.index + 1}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        'Durasi ${_fmtDur(seg.end)}'
                        '${seg.hookScore != null ? ' · skor ${seg.hookScore!.round()}' : ''}',
                      ),
                      trailing: const Icon(Icons.play_circle_outline_rounded),
                      onTap: () => _playClip(seg),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Material(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(
                          Icons.view_carousel_outlined,
                          color: AppTheme.accentStrong,
                        ),
                        title: const Text('Template'),
                        subtitle: Text(
                          clipLayoutTemplateSpec(state.layoutTemplate).label,
                        ),
                        trailing: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Preview',
                              style: TextStyle(
                                color: AppTheme.success,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.success,
                            ),
                          ],
                        ),
                        onTap: segs.isEmpty ? null : _openTemplate,
                      ),
                      if (state.layoutTemplate ==
                          ClipLayoutTemplate.duet_column)
                        TextButton.icon(
                          onPressed: widget.onPickSecondaryVideo,
                          icon: const Icon(Icons.video_call_outlined),
                          label: Text(
                            (state.secondaryLocalPath ?? '').isEmpty
                                ? 'Pilih Video 2 (kolom kanan)'
                                : 'Ganti Video 2 (kolom kanan)',
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                KlippodOpusCta(
                  label: 'Generate semua klip',
                  loading: false,
                  onPressed: _generateAll,
                ),
                const SizedBox(height: 20),
                SpeechSwitch(state,ref.read(clipFormProvider.notifier)),
                      if (!state.captionStyleLocked) ReferenceButton(ref.read(clipFormProvider.notifier)),
                _SettingsExpansion(
                  title: 'Caption / subtitle',
                  expanded: _captionExpanded,
                  onExpandedChanged: (v) =>
                      setState(() => _captionExpanded = v),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: 8,
                              crossAxisSpacing: 8,
                              childAspectRatio: 1.35,
                            ),
                        itemCount: kSubtitlePresetSpecs.length + 1,
                        itemBuilder: (context, index) {
                          if (index == kSubtitlePresetSpecs.length) {
                            return OpusCaptionPresetTile(
                              compact: true,
                              title: 'Tanpa subtitle',
                              selected: !state.includeSubtitles,
                              onTap: () => ref
                                  .read(clipFormProvider.notifier)
                                  .toggleSubtitles(false),
                            );
                          }
                          final preset = kSubtitlePresetSpecs[index];
                          final selected =
                              state.includeSubtitles &&
                              state.subtitleStyle.captionStyle ==
                                  preset.style.captionStyle;
                          return OpusCaptionPresetTile(
                            compact: true,
                            title: preset.title,
                            selected: selected,
                            onTap: () => _onCaptionPreset(preset.id),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                ClipFeatureControls(
                  state: state,
                  notifier: ref.read(clipFormProvider.notifier),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _ToolChip(
                      icon: Icons.aspect_ratio_rounded,
                      label: state.ratio.label,
                      onTap: _openAspectRatioSheet,
                    ),
                    _ToolChip(
                      icon: Icons.branding_watermark_outlined,
                      label: watermarkOn ? 'Watermark on' : 'Watermark',
                      active: watermarkOn,
                      onTap: _openWatermarkEditor,
                    ),
                    _ToolChip(
                      icon: Icons.high_quality_outlined,
                      label: state.renderQuality.label,
                      onTap: _openQualitySheet,
                    ),
                    _ToolChip(
                      icon: _autoFocusRamBlocked
                          ? Icons.memory_outlined
                          : Icons.face_retouching_natural_rounded,
                      label: _autoFocusRamBlocked
                          ? 'Fokus (RAM rendah)'
                          : (autoFocusOn ? 'Fokus wajah on' : 'Fokus wajah'),
                      active: autoFocusOn,
                      onTap: _onAutoFocusToggle,
                    ),
                  ],
                ),
                if (_autoFocusRamBlocked) ...[
                  const SizedBox(height: 8),
                  Text(
                    'RAM rendah: Auto Focus tidak disarankan (risiko crash).',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: const Color(0xFFFFB74D),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsExpansion extends StatelessWidget {
  const _SettingsExpansion({
    required this.title,
    required this.expanded,
    required this.onExpandedChanged,
    required this.child,
  });

  final String title;
  final bool expanded;
  final ValueChanged<bool> onExpandedChanged;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surfaceRaised,
      borderRadius: KlippodUi.borderMd,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: expanded,
          onExpansionChanged: onExpandedChanged,
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: child,
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolChip extends StatelessWidget {
  const _ToolChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? AppTheme.accentSoft : AppTheme.surfaceRaised,
      borderRadius: KlippodUi.borderSm,
      child: InkWell(
        onTap: onTap,
        borderRadius: KlippodUi.borderSm,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: KlippodUi.borderSm,
            border: Border.all(
              color: active ? AppTheme.accent : AppTheme.separator,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: Colors.white70),
              const SizedBox(width: 6),
              Text(label, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }
}
