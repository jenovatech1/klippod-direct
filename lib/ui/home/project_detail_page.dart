import 'package:klippod/utils/manual_ranges_parser.dart';
import 'video_preset_panel.dart';
import 'package:klippod/services/klippod_ai.dart';
import '../moment_deck.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/services/openrouter_service.dart';
import 'package:klippod/services/prefs_service.dart';
import 'package:klippod/services/video_playback_gate.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/clips/manual_clips_section.dart';
import 'package:klippod/ui/clips/transcript_search_panel.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/detail/output_option_sheets.dart';
import 'package:klippod/ui/home/layout_template_picker_sheet.dart';
import 'package:klippod/ui/subtitle/opus_caption_preset_tile.dart';
import 'package:klippod/ui/home/one_click_process_page.dart';
import 'package:klippod/ui/dialogs/ai_key_required_dialog.dart';
import 'package:klippod/ui/watermark/watermark_editor_page.dart';
import 'package:klippod/utils/clip_suggest_prompt.dart';
import 'package:klippod/utils/multi_time_ranges.dart';
import 'package:klippod/utils/device_memory.dart';
import 'package:klippod/ui/widgets/groq_quota_panel.dart';

/// Halaman detail ala Opus Clip — mobile-first, satu scroll vertikal.
class ProjectDetailPage extends ConsumerStatefulWidget {
  final VideoPipeline pipeline;
  final VoidCallback onPickVideo;
  final VoidCallback? onPasteDriveLink;
  final VoidCallback onPickSecondaryVideo;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenEditor;
  final VoidCallback onPickOverlayImage;
  final Future<void> Function() onGenerateQueue;
  final VoidCallback? onOpenRenderResults;

  const ProjectDetailPage({
    super.key,
    required this.pipeline,
    required this.onPickVideo,
    this.onPasteDriveLink,
    required this.onPickSecondaryVideo,
    required this.onOpenSettings,
    required this.onOpenEditor,
    required this.onPickOverlayImage,
    required this.onGenerateQueue,
    this.onOpenRenderResults,
  });

  @override
  ConsumerState<ProjectDetailPage> createState() => _ProjectDetailPageState();
}

class _ProjectDetailPageState extends ConsumerState<ProjectDetailPage> {
  VideoPlayerController? _controller;
  String? _loadedPath;
  double _rangeStart = 0;
  double _rangeEnd = 1;
  final List<RangeValues> _extraRangeFractions = [];
  bool _processRangeCustomized = false;
  bool _clipsExpanded = false;
  bool _captionExpanded = false;
  bool _groqDefaultsApplied = false;
  bool _autoFocusRamBlocked = false;
  final _manualClipsKey = GlobalKey<ManualClipsSectionState>();
  TextEditingController? _presetInput;
  TextEditingController _presetRanges(ClipFormState state, Duration duration) {
    final saved = state.mode == ClipMode.manual ? formatSegmentsForInput(state.segments) : '';
    return _presetInput ??= TextEditingController(
      text: saved.isEmpty ? ManualClipsSectionState.sampleRangesFor(duration) : saved,
    );
  }
  final _aiInstructionController = TextEditingController();
  final _aiInstructionFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    VideoPlaybackGate.instance.register(this, _releasePlayerForRender);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initPlayer();
      _applyGroqDefaults();
      _refreshAutoFocusRamHint();
    });
  }

  Future<void> _refreshAutoFocusRamHint() async {
    final info = await DeviceMemory.query();
    if (!mounted) return;
    final blocked = info?.autoFocusNotRecommended == true;
    if (blocked != _autoFocusRamBlocked) {
      setState(() => _autoFocusRamBlocked = blocked);
    }
    // Kalau RAM ketat & AF masih nyala dari sesi lama → matikan otomatis.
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

  Future<void> _onAutoFocusToggle(bool enabled) async {
    if (enabled) {
      final ok = await confirmAutoFocusIfMemoryLow(context);
      if (!ok || !mounted) return;
    }
    ref.read(clipFormProvider.notifier).setAutoFocusEnabled(enabled);
  }

  Future<void> _releasePlayerForRender() async {
    final c = _controller;
    if (c == null) return;
    _controller = null;
    _loadedPath = null;
    if (mounted) setState(() {});
    try {
      await c.pause();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }

  void _applyGroqDefaults() {
    if (_groqDefaultsApplied) return;
    _groqDefaultsApplied = true;
    final state = ref.read(clipFormProvider);
    final notifier = ref.read(clipFormProvider.notifier);
    if (state.layoutTemplate.isVideoPreset && state.segments.isNotEmpty) return;
    if (state.hasAnyAiKey) {
      if (state.mode != ClipMode.auto) {
        notifier.setMode(ClipMode.auto);
      }
      // Jangan paksa subtitle ON hanya karena Groq key ada.
      // User bisa pakai auto clips tanpa subtitle.
      return;
    }
    if (state.mode != ClipMode.manual) {
      notifier.setMode(ClipMode.manual);
    }
    if (state.includeSubtitles && !state.layoutTemplate.isVideoPreset) {
      notifier.toggleSubtitles(false);
    }
  }

  (Duration start, Duration end) _processRange(Duration duration) {
    if (!_processRangeCustomized && duration > kGroqMaxProcessDuration) {
      return (Duration.zero, groqProcessDurationCap(duration));
    }
    var start = Duration(
      milliseconds: (duration.inMilliseconds * _rangeStart).round(),
    );
    var end = Duration(
      milliseconds: (duration.inMilliseconds * _rangeEnd).round(),
    );
    if (end <= start) {
      end = start + const Duration(seconds: 30);
    }
    final maxSpan = groqProcessDurationCap(duration);
    final maxEnd = start + maxSpan;
    if (end > maxEnd) end = maxEnd;
    if (duration > Duration.zero && end > duration) end = duration;
    return (start, end);
  }

  double _maxRangeEndFraction(Duration duration) {
    if (duration <= Duration.zero) return 1.0;
    return (groqProcessDurationCap(duration).inMilliseconds /
            duration.inMilliseconds)
        .clamp(0.0, 1.0);
  }

  void _onRangeChanged(double s, double e) {
    final duration =
        ref.read(clipFormProvider).sourceInfo?.duration ?? Duration.zero;
    var start = s.clamp(0.0, 1.0);
    var end = e.clamp(0.0, 1.0);
    if (end < start) {
      final t = start;
      start = end;
      end = t;
    }
    if (duration > Duration.zero && _extraRangeFractions.isEmpty) {
      final maxSpanFrac =
          groqProcessDurationCap(duration).inMilliseconds /
          duration.inMilliseconds;
      if (end - start > maxSpanFrac) {
        end = (start + maxSpanFrac).clamp(0.0, 1.0);
      }
    }
    setState(() {
      _rangeStart = start;
      _rangeEnd = end;
      _processRangeCustomized = true;
    });
  }

  Future<void> _persistProcessRange() async {
    final path = ref.read(clipFormProvider).localPath;
    if (path == null || path.isEmpty || !_processRangeCustomized) return;
    await ref.read(prefsServiceProvider).saveProcessRange(
          path,
          start: _rangeStart,
          end: _rangeEnd,
          extras: _extraRangeFractions
              .map((r) => (start: r.start, end: r.end))
              .toList(),
        );
  }

  Duration _fracToTime(double frac, Duration duration) => Duration(
        milliseconds: (duration.inMilliseconds * frac).round(),
      );

  (Duration, Duration) _primaryRange(Duration duration) =>
      _processRange(duration);

  List<(Duration, Duration)> _allProcessRanges(Duration duration) {
    final (start, end) = _primaryRange(duration);
    final ranges = <(Duration, Duration)>[(start, end)];
    for (final frac in _extraRangeFractions) {
      ranges.add((
        _fracToTime(frac.start, duration),
        _fracToTime(frac.end, duration),
      ));
    }
    return ranges;
  }

  List<(Duration, Duration)> _extraProcessRanges(Duration duration) {
    if (_extraRangeFractions.isEmpty) return const [];
    return _allProcessRanges(duration).skip(1).toList();
  }

  String? _validateMultiRanges(Duration duration) {
    if (_extraRangeFractions.isEmpty) return null;
    final check = validateAiRanges(_allProcessRanges(duration), duration);
    if (check is AiRangesInvalid) return check.error;
    return null;
  }

  void _onExtraRangeChanged(int index, double start, double end) {
    final duration =
        ref.read(clipFormProvider).sourceInfo?.duration ?? Duration.zero;
    setState(() {
      var s = start.clamp(0.0, 1.0);
      var e = end.clamp(0.0, 1.0);
      if (e < s) {
        final t = s;
        s = e;
        e = t;
      }
      if (duration > Duration.zero) {
        final minFrac = kMinRangeSec / duration.inSeconds;
        if (e - s < minFrac) {
          e = (s + minFrac).clamp(0.0, 1.0);
        }
      }
      _extraRangeFractions[index] = RangeValues(s, e);
      _processRangeCustomized = true;
    });
  }

  void _removeExtraRange(int index) {
    setState(() {
      _extraRangeFractions.removeAt(index);
    });
    unawaited(_persistProcessRange());
  }

  void _addExtraRange(Duration duration) {
    if (duration <= Duration.zero) return;
    if (_extraRangeFractions.length + 1 >= kMaxAiRanges) return;
    final all = _allProcessRanges(duration);
    final next = suggestNextAiRange(all, duration);
    if (next == null) return;
    setState(() {
      _extraRangeFractions.add(
        RangeValues(
          next.start.inMilliseconds / duration.inMilliseconds,
          next.end.inMilliseconds / duration.inMilliseconds,
        ),
      );
      _processRangeCustomized = true;
    });
    unawaited(_persistProcessRange());
  }

  Future<void> _restoreProcessRange(String path, Duration duration) async {
    final saved = await ref.read(prefsServiceProvider).loadProcessRange(path);
    if (!mounted || saved == null || duration <= Duration.zero) return;
    if (_loadedPath != path) return;
    var start = saved.start;
    var end = saved.end;
    final maxSpanFrac =
        groqProcessDurationCap(duration).inMilliseconds /
        duration.inMilliseconds;
    if (saved.extras.isEmpty && end - start > maxSpanFrac) {
      end = (start + maxSpanFrac).clamp(0.0, 1.0);
    }
    if (end <= start) return;
    setState(() {
      _rangeStart = start;
      _rangeEnd = end;
      _extraRangeFractions
        ..clear()
        ..addAll(
          saved.extras.map((r) => RangeValues(r.start, r.end)),
        );
      _processRangeCustomized = true;
    });
  }

  Future<void> _showAiRequiredDialog() async {
    if (!mounted) return;
    await showAiKeyRequiredDialog(
      context,
      onOpenSettings: widget.onOpenSettings,
    );
  }

  Future<bool> _ensureAiForClips() async {
    if (ref.read(clipFormProvider).hasAnyAiKey) return true;
    await _showAiRequiredDialog();
    // Setelah Settings: lanjut jika key sudah ada.
    return ref.read(clipFormProvider).hasAnyAiKey;
  }

  Future<void> _onModeChanged(ClipMode mode) async {
    if (mode == ClipMode.auto) {
      if (!await _ensureAiForClips()) return;
    }
    ref.read(clipFormProvider.notifier).setMode(mode);
  }

  Future<void> _onCaptionPreset(String id) async {
    if (!await _ensureAiForClips()) return;
    final notifier = ref.read(clipFormProvider.notifier);
    final state = ref.read(clipFormProvider);
    if (!state.includeSubtitles) notifier.toggleSubtitles(true);
    notifier.applySubtitlePreset(id);
  }

  Future<void> _onWithoutSubtitle() async {
    ref.read(clipFormProvider.notifier).toggleSubtitles(false);
  }

  Future<void> _onLayoutTemplate(ClipLayoutTemplate template) async {
    final state = ref.read(clipFormProvider);
    if (state.gamerLayout.mode == LayoutMode.dualSplit &&
        template != ClipLayoutTemplate.none) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Keluar dual-split?'),
          content: const Text(
            'Memilih template layout akan mengganti mode dual-split '
            '(2 video). Lanjutkan?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Lanjutkan'),
            ),
          ],
        ),
      );
      if (leave != true || !mounted) return;
    }
    ref.read(clipFormProvider.notifier).setLayoutTemplate(template);
    if (template == ClipLayoutTemplate.duet_column &&
        (state.secondaryLocalPath == null ||
            state.secondaryLocalPath!.isEmpty) &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Kolom Duet butuh Video 2 untuk kolom kanan.'),
        ),
      );
    }
  }

  Future<void> _openLayoutTemplatePicker() async {
    final state = ref.read(clipFormProvider);
    final path = state.localPath;
    if (path == null || path.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pilih video dulu sebelum atur template.'),
        ),
      );
      return;
    }
    final picked = await showLayoutTemplatePickerSheet(
      context: context,
      videoFile: File(path),
      examples:[state.processWindowTranscript?.cues ?? state.transcriptCache.values.expand((t)=>t.cues).toList()],
      sourceInfo: state.sourceInfo,
      selected: state.layoutTemplate,
    );
    if (picked == null || !mounted) return;
    await _onLayoutTemplate(picked);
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
    final picked = await showQualitySheet(
      context,
      current: ref.read(clipFormProvider).renderQuality,
    );
    if (picked != null) {
      ref.read(clipFormProvider.notifier).setRenderQuality(picked);
    }
  }

  Future<void> _openWatermarkEditor() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            WatermarkEditorPage(onPickLogo: widget.onPickOverlayImage),
      ),
    );
    if (!mounted) return;
    final overlay = ref.read(clipFormProvider).overlay;
    final hasContent =
        (overlay.imagePath?.isNotEmpty ?? false) ||
        (overlay.text?.trim().isNotEmpty ?? false);
    if (hasContent) {
      ref.read(clipFormProvider.notifier).setOverlayEnabled(true);
    }
  }

  Future<void> _openBackgroundFillSheet() async {
    final fill = await showBackgroundFillSheet(
      context,
      current: ref.read(clipFormProvider).gamerLayout.backgroundFill,
    );
    if (fill != null) {
      ref.read(clipFormProvider.notifier).setBackgroundFill(fill);
    }
  }

  Future<void> _showClipDurationPicker() async {
    final notifier = ref.read(clipFormProvider.notifier);
    final current = ref.read(clipFormProvider).aiClipDurationPreset;
    final picked = await showModalBottomSheet<AiClipDurationPreset>(
      context: context,
      backgroundColor: AppTheme.surfaceHigh,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: RadioGroup<AiClipDurationPreset>(
              groupValue: current,
              onChanged: (value) => Navigator.of(ctx).pop(value),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Durasi klip',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  ...AiClipDurationPreset.values.map(
                    (preset) => RadioListTile<AiClipDurationPreset>(
                      value: preset,
                      title: Text(preset.label),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (picked != null) {
      notifier.setAiClipDurationPreset(picked);
    }
  }

  Future<void> _showTranslatePicker() async {
    final notifier = ref.read(clipFormProvider.notifier);
    final current = ref.read(clipFormProvider).subtitleTranslateTarget;
    final picked = await showModalBottomSheet<SubtitleTranslateTarget>(
      context: context,
      backgroundColor: AppTheme.surfaceHigh,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: RadioGroup<SubtitleTranslateTarget>(
              groupValue: current,
              onChanged: (value) => Navigator.of(ctx).pop(value),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Terjemahkan subtitle ke',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  ...SubtitleTranslateTarget.values.map(
                    (target) => RadioListTile<SubtitleTranslateTarget>(
                      value: target,
                      title: Text(target.translateToLabel),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (picked != null) {
      notifier.setSubtitleTranslateTarget(picked);
    }
  }

  Future<void> _initPlayer() async {
    final state = ref.read(clipFormProvider);
    if (state.layoutTemplate.isVideoPreset) {
      _rangeEnd = _maxRangeEndFraction(state.sourceInfo?.duration ?? Duration.zero);
      return;
    }
    final path = ref.read(clipFormProvider).localPath;
    if (path == _loadedPath && _controller != null) return;
    if (path == null || !await File(path).exists()) return;
    final prev = _controller;
    final c = VideoPlayerController.file(File(path));
    try {
      await c.initialize();
      await c.pause();
      if (mounted) {
        final dur =
            ref.read(clipFormProvider).sourceInfo?.duration ?? Duration.zero;
        setState(() {
          _controller = c;
          _loadedPath = path;
          _rangeStart = 0;
          _rangeEnd = _maxRangeEndFraction(dur);
          _extraRangeFractions.clear();
          _processRangeCustomized = false;
        });
        await _restoreProcessRange(path, dur);
      }
    } catch (_) {
      await c.dispose();
    }
    await prev?.dispose();
  }

  @override
  void dispose() {
    VideoPlaybackGate.instance.unregister(this);
    _controller?.dispose();
    _presetInput?.dispose();
    _aiInstructionController.dispose();
    _aiInstructionFocus.dispose();
    super.dispose();
  }

  Future<void> _getClipsInOneClick() async {
    final state = ref.read(clipFormProvider);

    if (state.localPath == null) return;
    if (state.layoutTemplate.isVideoPreset && state.mode == ClipMode.manual &&
        (!await _ensureAiForClips() || !mounted)) {
      return;
    }
    final isManual = state.mode == ClipMode.manual;
    final isSearch = state.mode == ClipMode.search;
    final hasPrecutFiles = state.segments.any(
      (s) => (s.sourcePath ?? '').isNotEmpty,
    );
    if (isSearch) {
      if (!_hasClips(state)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cari kata dulu untuk dapat momen klip.'),
          ),
        );
        return;
      }
    } else if (isManual) {
      if (!hasPrecutFiles) {
        if (state.layoutTemplate.isVideoPreset) {
          final duration = state.sourceInfo?.duration;
          final parsed = parseManualRanges(
            _presetRanges(state, duration ?? Duration.zero).text,
            videoDuration: duration,
          );
          if (!parsed.isValid) {
            _manualClipsKey.currentState?.applyFromInput();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Periksa rentang waktu klip.')),
            );
            return;
          }
          ref.read(clipFormProvider.notifier).replaceSegments(parsed.segments);
          FocusScope.of(context).unfocus();
        } else {
          final ok = _manualClipsKey.currentState?.applyFromInput(showSnack: true) ?? false;
          if (!ok) return;
        }
      }
    } else {
      if (!await _ensureAiForClips()) return;
    }
    if (!mounted) return;

    final duration = state.sourceInfo?.duration ?? Duration.zero;
    if (!isManual && !isSearch) {
      final rangeErr = _validateMultiRanges(duration);
      if (rangeErr != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(rangeErr)),
        );
        return;
      }
    }
    final (processStart, processEnd) = _processRange(duration);
    final extraRanges = _extraProcessRanges(duration);
    final rawInstruction = _aiInstructionController.text.trim();
    final instruction = rawInstruction.length > kAiClipInstructionMaxChars
        ? rawInstruction.substring(0, kAiClipInstructionMaxChars)
        : rawInstruction;

    if (!isManual && !isSearch && instruction.isNotEmpty) {
      final ok = await _confirmAiInstructionUnderstanding(instruction);
      if (!ok || !mounted) return;
    }

    ref
        .read(clipFormProvider.notifier)
        .setProjectEntryRoute(ProjectEntryRoute.oneClick);

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OneClickProcessPage(
          pipeline: widget.pipeline,
          processFrom: processStart,
          processTo: processEnd,
          extraProcessRanges: extraRanges,
          processRangeUserSet: _processRangeCustomized,
          skipAutoDetect: isManual || isSearch,
          clipInstruction: instruction.isEmpty ? null : instruction,
          onOpenSettings: widget.onOpenSettings,
          onPickOverlayImage: widget.onPickOverlayImage,
          onPickVideo: () async => widget.onPickVideo(),
          onPickSecondaryVideo: () async => widget.onPickSecondaryVideo(),
          onGenerateQueue: widget.onGenerateQueue,
        ),
      ),
    );
    if (mounted) {
      setState(() => _clipsExpanded = _hasClips(ref.read(clipFormProvider)));
      // Player mungkin dilepas sebelum render — pulihkan preview.
      await _initPlayer();
    }
  }

  Future<bool> _confirmAiInstructionUnderstanding(String instruction) async {
    if (!mounted) return false;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('AI sedang memahami instruksi…')),
    );
    final form = ref.read(clipFormProvider);
    final ai = ref.read(aiOrchestratorProvider);
    String summary;
    try {
      summary = await ai.summarizeClipInstruction(
        instruction: instruction,
        groqApiKey: form.groqApiKey,
        geminiApiKey: form.geminiApiKey,
      );
    } catch (_) {
      summary = 'Mencari klip sesuai: $instruction';
    }
    messenger.hideCurrentSnackBar();
    if (!mounted) return false;
    final body = summary.trim().isEmpty
        ? 'Mencari klip sesuai: $instruction'
        : summary.trim();

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Yang AI pahami',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(body, style: Theme.of(ctx).textTheme.bodyMedium),
                const SizedBox(height: 8),
                Text(
                  'Setelah ini AI tetap mentranskrip audio dulu, baru mencari klip.',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: const Text('Ubah'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: const Text('Lanjut cari klip'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (result == true) return true;
    if (mounted) {
      _aiInstructionFocus.requestFocus();
    }
    return false;
  }

  bool _hasClips(ClipFormState state) =>
      state.segments.any((s) => s.start != null && s.end != null);

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (h > 0) return '$h:$m:$s';
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(clipFormProvider);
    final notifier = ref.read(clipFormProvider.notifier);
    final duration = state.sourceInfo?.duration ?? Duration.zero;
    final hasClips = _hasClips(state);
    final isAuto = state.mode == ClipMode.auto;
    final (processStart, processEnd) = _processRange(duration);
    final clipTitleOn = state.clipTitleCardEnabled;
    final watermarkOn =
        state.overlay.enabled &&
        ((state.overlay.imagePath?.isNotEmpty ?? false) ||
            (state.overlay.text?.trim().isNotEmpty ?? false));
    final showBgFill = state.ratio.needsBackgroundFillChoice;
    final isDualSplit = state.gamerLayout.mode == LayoutMode.dualSplit;

    final preset = state.layoutTemplate.isVideoPreset;
    final layoutSpec = clipLayoutTemplateSpec(state.layoutTemplate);
    final captionSummary = _captionSummaryLabel(
      include: state.includeSubtitles,
      style: state.subtitleStyle,
      locked: state.captionStyleLocked,
    );
    final bgLabel = state.gamerLayout.backgroundFill == BackgroundFill.blur
        ? 'Blur'
        : 'Hitam';

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: Text(preset ? 'Preset' : isDualSplit ? 'Dual split' : 'Clip'),
        centerTitle: true,
        actions: [
          if (!preset && widget.onPasteDriveLink != null)
            IconButton(
              tooltip: 'Google Drive',
              onPressed: widget.onPasteDriveLink,
              icon: const Icon(Icons.add_link_rounded),
            ),
          if (isDualSplit)
            TextButton(
              onPressed: widget.onOpenEditor,
              child: const Text('Editor'),
            )
          else if (!preset)
            TextButton(
              onPressed: widget.onPickVideo,
              child: const Text('Ganti'),
            ),
        ],
      ),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              children: [
                if (isDualSplit)
                  _DualSplitSourcesCard(
                    primaryPath: state.localPath,
                    secondaryPath: state.secondaryLocalPath,
                    onPickPrimary: widget.onPickVideo,
                    onPickSecondary: widget.onPickSecondaryVideo,
                  ),
                if (!isDualSplit &&
                    state.layoutTemplate == ClipLayoutTemplate.duet_column)
                  _DualSplitSourcesCard(
                    primaryPath: state.localPath,
                    secondaryPath: state.secondaryLocalPath,
                    onPickPrimary: widget.onPickVideo,
                    onPickSecondary: widget.onPickSecondaryVideo,
                    title: 'Kolom Duet',
                    detail:
                        'Kiri = Video 1 · Kanan = Video 2. Satu subtitle di bawah kedua kolom.',
                    primaryLabel: 'Kiri',
                    secondaryLabel: 'Kanan',
                  ),
                if (isDualSplit ||
                    state.layoutTemplate == ClipLayoutTemplate.duet_column)
                  const SizedBox(height: 12),
                if (preset)
                  VideoPresetPanel(
                    state: state, notifier: notifier,
                    preview: ModalRoute.isCurrentOf(context) ?? true,
                  )
                else
                  _VideoHero(controller: _controller, duration: duration),
                const SizedBox(height: 8),
                Text(
                  'Pastikan video milik Anda / berizin.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: Colors.white.withValues(alpha: 0.35),
                      ),
                ),
                const SizedBox(height: 14),
                if (preset) ...[
                  SizedBox(width: double.infinity, child: SegmentedButton<ClipMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: ClipMode.auto, label: Text('Klip AI')),
                      ButtonSegment(value: ClipMode.manual, label: Text('Rentang sendiri')),
                    ],
                    selected: {state.mode},
                    onSelectionChanged: (m) => _onModeChanged(m.first),
                  )),
                  const SizedBox(height: 10),
                  if (!isAuto)
                    ManualClipsSection(
                      key: _manualClipsKey, state: state, notifier: notifier,
                      input: _presetRanges(state, duration),
                    )
                  else
                    Text('AI memilih momen dari ${_fmt(processStart)} sampai ${_fmt(processEnd)}.'),
                  const SizedBox(height: 14),
                  Material(color: AppTheme.surface, borderRadius: KlippodUi.borderLg, child: Column(children: [
                    _ClipSettingRow(label: 'Watermark', value: watermarkOn ? 'Aktif' : 'Off', onTap: _openWatermarkEditor),
                    const _ClipSettingDivider(),
                    PresetMusic(state: state, notifier: notifier, pipeline: widget.pipeline),
                  ])),
                ] else ...[
                _OpusConfigCard(
                  mode: state.mode,
                  onModeChanged: (m) => _onModeChanged(m),
                  isAuto: isAuto,
                  duration: duration,
                  rangeStart: _rangeStart,
                  rangeEnd: _rangeEnd,
                  extraRangeFractions: _extraRangeFractions,
                  onRangeChanged: _onRangeChanged,
                  onRangeChangeEnd: (_) => unawaited(_persistProcessRange()),
                  onExtraRangeChanged: _onExtraRangeChanged,
                  onRemoveExtraRange: _removeExtraRange,
                  onAddExtraRange: () => _addExtraRange(duration),
                  multiRangeError: _validateMultiRanges(duration),
                  processStart: processStart,
                  processEnd: processEnd,
                  clipDurationPreset: state.aiClipDurationPreset,
                  onClipDurationTap: _showClipDurationPicker,
                  onOpenSettings: widget.onOpenSettings,
                  fmt: _fmt,
                  instructionController: _aiInstructionController,
                  instructionFocus: _aiInstructionFocus,
                  manualChild: ManualClipsSection(
                    key: _manualClipsKey,
                    state: state,
                    notifier: notifier,
                  ),
                  searchChild: TranscriptSearchPanel(
                    state: state,
                    notifier: notifier,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: KlippodUi.borderLg,
                    border: Border.all(color: AppTheme.separator),
                  ),
                  child: Column(
                    children: [
                      _ClipSettingRow(
                        label: 'Bahasa',
                        value: state.subtitleTranslateTarget.label,
                        onTap: _showTranslatePicker,
                      ),
                      const _ClipSettingDivider(),
                      _ClipSettingRow(
                        label: 'Template',
                        value: layoutSpec.label,
                        onTap: () {
                          unawaited(_openLayoutTemplatePicker());
                        },
                      ),
                      const _ClipSettingDivider(),
                      _ClipSettingRow(
                        label: 'Caption',
                        value: captionSummary,
                        onTap: () => setState(
                          () => _captionExpanded = !_captionExpanded,
                        ),
                        trailingIcon: _captionExpanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                      ),
                      SpeechSwitch(state,ref.read(clipFormProvider.notifier)),
                      if (_captionExpanded)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                          child: _CaptionSection(
                            expanded: true,
                            onExpandedChanged: (_) {},
                            include: state.includeSubtitles,
                            style: state.subtitleStyle,
                            locked: state.captionStyleLocked,
                            onWithoutSubtitle: _onWithoutSubtitle,
                            onPreset: _onCaptionPreset,
                            hideHeader: true,
                          ),
                        ),
                      const _ClipSettingDivider(),
                      _ClipSettingRow(
                        label: 'Aspect',
                        value: state.ratio.label,
                        onTap: _openAspectRatioSheet,
                      ),
                      if (showBgFill) ...[
                        const _ClipSettingDivider(),
                        _ClipSettingRow(
                          label: 'Background',
                          value: bgLabel,
                          onTap: _openBackgroundFillSheet,
                        ),
                      ],
                      const _ClipSettingDivider(),
                      _ClipSettingRow(
                        label: 'Kualitas',
                        value: state.renderQuality.label,
                        onTap: _openQualitySheet,
                      ),
                      const _ClipSettingDivider(),
                      _ClipToggleRow(
                        label: _autoFocusRamBlocked
                            ? 'Fokus wajah (RAM rendah)'
                            : 'Fokus wajah',
                        value: state.gamerLayout.autoFocusEnabled,
                        onChanged: _onAutoFocusToggle,
                      ),
                      if (isAuto) ...[
                        const _ClipSettingDivider(),
                        _ClipToggleRow(
                          label: 'Kartu judul',
                          value: clipTitleOn,
                          onChanged: notifier.setClipTitleCardEnabled,
                        ),
                      ],
                      const _ClipSettingDivider(),
                      _ClipSettingRow(
                        label: 'Watermark',
                        value: watermarkOn ? 'Aktif' : 'Off',
                        onTap: _openWatermarkEditor,
                      ),
                      const _ClipSettingDivider(),
                      _ClipToggleRow(
                        label: 'Title + TTS intro',
                        value: state.titleIntroTts,
                        onChanged: notifier.setTitleIntroTts,
                      ),
                      if (state.hasStockApiKey) ...[
                        const _ClipSettingDivider(),
                        _ClipToggleRow(
                          label: 'B-Roll stok',
                          value: state.brollInsert,
                          onChanged: notifier.setBrollInsert,
                        ),
                      ],
                      if (state.localPath != null) ...[
                        const _ClipSettingDivider(),
                        _ClipSettingRow(
                          label: 'Editor',
                          value: 'Buka',
                          onTap: widget.onOpenEditor,
                        ),
                      ],
                    ],
                  ),
                ),
                ],
                if (_autoFocusRamBlocked) ...[
                  const SizedBox(height: 8),
                  Text(
                    'RAM rendah: Auto Focus tidak disarankan.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: const Color(0xFFFFB74D),
                        ),
                  ),
                ],
                if (state.autoDetecting || state.lastGroqUsage != null) ...[
                  const SizedBox(height: 12),
                  GroqQuotaPanel(
                    usage: state.lastGroqUsage,
                    audioSecondsThisJob:
                        processEnd.inSeconds - processStart.inSeconds,
                  ),
                ],
                if (!preset && hasClips && _clipsExpanded) ...[
                  const SizedBox(height: 14),
                  _ClipsSummary(
                    count: state.segments.length,
                    onPreview: widget.onOpenEditor,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: Material(
        color: AppTheme.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.onOpenRenderResults != null &&
                    state.queue.isNotEmpty) ...[
                  TextButton(
                    onPressed: widget.onOpenRenderResults,
                    child: Text('Hasil render (${state.queue.length})'),
                  ),
                  const SizedBox(height: 4),
                ],
                KlippodOpusCta(
                  label: preset ? 'Render klip' : 'Buat klip dalam 1 klik',
                  loading: false,
                  onPressed: _getClipsInOneClick,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _captionSummaryLabel({
    required bool include,
    required SubtitleStyle style,
    required bool locked,
  }) {
    if (!include) return 'Tanpa subtitle';
    if (locked) {
      for (final preset in kSubtitlePresetSpecs) {
        final match = include &&
            style.captionStyle == preset.style.captionStyle &&
            style.fontKey == preset.style.fontKey &&
            style.positionPreset == preset.style.positionPreset;
        if (match) return '${preset.title} · terkunci';
      }
      return 'Terkunci template';
    }
    for (final preset in kSubtitlePresetSpecs) {
      if (style.captionStyle == preset.style.captionStyle &&
          style.fontKey == preset.style.fontKey &&
          style.positionPreset == preset.style.positionPreset) {
        return preset.title;
      }
    }
    return 'Subtitle aktif';
  }
}

class _ClipSettingDivider extends StatelessWidget {
  const _ClipSettingDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      color: AppTheme.separator.withValues(alpha: 0.7),
    );
  }
}

class _ClipSettingRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onTap;
  final IconData trailingIcon;

  const _ClipSettingRow({
    required this.label,
    required this.value,
    required this.onTap,
    this.trailingIcon = Icons.chevron_right_rounded,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              trailingIcon,
              size: 18,
              color: Colors.white.withValues(alpha: 0.35),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClipToggleRow extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _ClipToggleRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          Switch.adaptive(
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _VideoHero extends StatelessWidget {
  final VideoPlayerController? controller;
  final Duration duration;

  const _VideoHero({required this.controller, required this.duration});

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return ClipRRect(
      borderRadius: KlippodUi.borderMd,
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF0D1210)),
            if (c != null && c.value.isInitialized)
              FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: c.value.size.width,
                  height: c.value.size.height,
                  child: VideoPlayer(c),
                ),
              )
            else
              Center(
                child: Icon(
                  Icons.play_circle_outline,
                  size: 56,
                  color: Colors.white.withValues(alpha: 0.15),
                ),
              ),
            Positioned(
              left: 10,
              top: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'HD',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
            if (duration > Duration.zero)
              Positioned(
                right: 10,
                bottom: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _fmt(duration),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}


/// Kartu pengaturan besar — tab AI / Manual seperti Opus.
class _OpusConfigCard extends StatelessWidget {
  final ClipMode mode;
  final ValueChanged<ClipMode> onModeChanged;
  final bool isAuto;
  final Duration duration;
  final double rangeStart;
  final double rangeEnd;
  final List<RangeValues> extraRangeFractions;
  final void Function(double start, double end) onRangeChanged;
  final ValueChanged<RangeValues>? onRangeChangeEnd;
  final void Function(int index, double start, double end) onExtraRangeChanged;
  final void Function(int index) onRemoveExtraRange;
  final VoidCallback onAddExtraRange;
  final String? multiRangeError;
  final Duration processStart;
  final Duration processEnd;
  final AiClipDurationPreset clipDurationPreset;
  final VoidCallback onClipDurationTap;
  final VoidCallback onOpenSettings;
  final String Function(Duration) fmt;
  final TextEditingController instructionController;
  final FocusNode instructionFocus;
  final Widget manualChild;
  final Widget searchChild;

  const _OpusConfigCard({
    required this.mode,
    required this.onModeChanged,
    required this.isAuto,
    required this.duration,
    required this.rangeStart,
    required this.rangeEnd,
    required this.extraRangeFractions,
    required this.onRangeChanged,
    this.onRangeChangeEnd,
    required this.onExtraRangeChanged,
    required this.onRemoveExtraRange,
    required this.onAddExtraRange,
    this.multiRangeError,
    required this.processStart,
    required this.processEnd,
    required this.clipDurationPreset,
    required this.onClipDurationTap,
    required this.onOpenSettings,
    required this.fmt,
    required this.instructionController,
    required this.instructionFocus,
    required this.manualChild,
    required this.searchChild,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: KlippodUi.borderLg,
        border: Border.all(color: AppTheme.separator),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _OpusTabBar(mode: mode, onModeChanged: onModeChanged),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: isAuto
                ? _AiPanel(
                    duration: duration,
                    rangeStart: rangeStart,
                    rangeEnd: rangeEnd,
                    extraRangeFractions: extraRangeFractions,
                    onRangeChanged: onRangeChanged,
                    onRangeChangeEnd: onRangeChangeEnd,
                    onExtraRangeChanged: onExtraRangeChanged,
                    onRemoveExtraRange: onRemoveExtraRange,
                    onAddExtraRange: onAddExtraRange,
                    multiRangeError: multiRangeError,
                    processStart: processStart,
                    processEnd: processEnd,
                    clipDurationPreset: clipDurationPreset,
                    onClipDurationTap: onClipDurationTap,
                    onOpenSettings: onOpenSettings,
                    fmt: fmt,
                    instructionController: instructionController,
                    instructionFocus: instructionFocus,
                  )
                : mode == ClipMode.search
                ? searchChild
                : manualChild,
          ),
        ],
      ),
    );
  }
}

class _OpusTabBar extends StatelessWidget {
  final ClipMode mode;
  final ValueChanged<ClipMode> onModeChanged;

  const _OpusTabBar({required this.mode, required this.onModeChanged});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          _TabChip(
            label: 'Klip AI',
            active: mode == ClipMode.auto,
            onTap: () => onModeChanged(ClipMode.auto),
          ),
          _TabChip(
            label: 'Klip manual',
            active: mode == ClipMode.manual,
            onTap: () => onModeChanged(ClipMode.manual),
          ),
          _TabChip(
            label: 'Cari kata',
            active: mode == ClipMode.search,
            onTap: () => onModeChanged(ClipMode.search),
          ),
        ],
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _TabChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: active ? AppTheme.accentStrong : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: active ? Colors.white : Colors.white54,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AiPanel extends ConsumerStatefulWidget {
  final Duration duration;
  final double rangeStart;
  final double rangeEnd;
  final List<RangeValues> extraRangeFractions;
  final void Function(double start, double end) onRangeChanged;
  final ValueChanged<RangeValues>? onRangeChangeEnd;
  final void Function(int index, double start, double end) onExtraRangeChanged;
  final void Function(int index) onRemoveExtraRange;
  final VoidCallback onAddExtraRange;
  final String? multiRangeError;
  final Duration processStart;
  final Duration processEnd;
  final AiClipDurationPreset clipDurationPreset;
  final VoidCallback onClipDurationTap;
  final VoidCallback onOpenSettings;
  final String Function(Duration) fmt;
  final TextEditingController instructionController;
  final FocusNode instructionFocus;

  const _AiPanel({
    required this.duration,
    required this.rangeStart,
    required this.rangeEnd,
    required this.extraRangeFractions,
    required this.onRangeChanged,
    this.onRangeChangeEnd,
    required this.onExtraRangeChanged,
    required this.onRemoveExtraRange,
    required this.onAddExtraRange,
    this.multiRangeError,
    required this.processStart,
    required this.processEnd,
    required this.clipDurationPreset,
    required this.onClipDurationTap,
    required this.onOpenSettings,
    required this.fmt,
    required this.instructionController,
    required this.instructionFocus,
  });

  @override
  ConsumerState<_AiPanel> createState() => _AiPanelState();
}

class _AiPanelState extends ConsumerState<_AiPanel> {
  @override
  Widget build(BuildContext context) {
    final duration = widget.duration;
    final rangeStart = widget.rangeStart;
    final rangeEnd = widget.rangeEnd;
    final processStart = widget.processStart;
    final processEnd = widget.processEnd;
    final clipDurationPreset = widget.clipDurationPreset;
    final fmt = widget.fmt;
    final extraRangeFractions = widget.extraRangeFractions;
    final allRangeCount = 1 + extraRangeFractions.length;
    final totalSpan = duration > Duration.zero
        ? totalAiRangeSpan([
            (widget.processStart, widget.processEnd),
            for (final r in extraRangeFractions)
              (
                Duration(
                  milliseconds:
                      (duration.inMilliseconds * r.start).round(),
                ),
                Duration(
                  milliseconds: (duration.inMilliseconds * r.end).round(),
                ),
              ),
          ])
        : Duration.zero;
    final state = ref.watch(clipFormProvider);
    final allRanges = duration > Duration.zero
        ? <(Duration, Duration)>[
            (widget.processStart, widget.processEnd),
            for (final r in extraRangeFractions)
              (
                Duration(
                  milliseconds: (duration.inMilliseconds * r.start).round(),
                ),
                Duration(
                  milliseconds: (duration.inMilliseconds * r.end).round(),
                ),
              ),
          ]
        : const <(Duration, Duration)>[];
    final canAddExtra = duration > Duration.zero &&
        allRangeCount < kMaxAiRanges &&
        suggestNextAiRange(allRanges, duration) != null &&
        state.aiOutputMode != AiOutputMode.recap;
    final hasGroq = state.groqApiKey.isNotEmpty;
    final hasGemini = state.geminiApiKey.isNotEmpty;
    final hasOpenRouter = state.openrouterApiKey.isNotEmpty;
    final hasLocal = state.localWhisperReady;
    final String modelLabel;
    final clipModel = GroqService.normalizeClipModelId(state.selectedClipModel);
    if(KlippodAi.instance.enabled){
      modelLabel='Klippod AI · saldo bersama';
    } else if (clipModel == 'cf-gemma') {
      modelLabel = 'Gemma 4 · Cloudflare';
    } else if (OpenRouterService.isOpenRouterClipModel(clipModel) && hasOpenRouter) {
      modelLabel = 'OpenRouter (hook) + Whisper cloud';
    } else if (GroqService.isOwnAiClipModel(clipModel)) {
      modelLabel = 'AI sendiri · Gemini YouTube';
    } else if (hasGroq && hasGemini) {
      modelLabel = 'Groq + Gemini';
    } else if (hasGemini) {
      modelLabel = 'Gemini Flash';
    } else if (hasGroq) {
      modelLabel = 'Groq Whisper + GPT-OSS';
    } else if (hasOpenRouter) {
      modelLabel = 'OpenRouter (isi Groq/Gemini utk Whisper)';
    } else if (hasLocal) {
      modelLabel = 'Model lokal (Whisper Base)';
    } else {
      modelLabel = 'Belum dikonfigurasi';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _TappableField(
                label: 'Model AI',
                value: modelLabel,
                onTap: widget.onOpenSettings,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _TappableField(
                label: state.aiOutputMode == AiOutputMode.recap
                    ? 'Durasi recap'
                    : 'Durasi klip',
                value: clipDurationPreset.label,
                onTap: widget.onClipDurationTap,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SegmentedButton<AiOutputMode>(
          segments: const [
            ButtonSegment(value: AiOutputMode.shorts, label: Text('Shorts')),
            ButtonSegment(value: AiOutputMode.recap, label: Text('Recap')),
          ],
          selected: {state.aiOutputMode},
          onSelectionChanged: (s) {
            if (s.isNotEmpty) {
              ref.read(clipFormProvider.notifier).setAiOutputMode(s.first);
            }
          },
        ),
        if (state.aiOutputMode == AiOutputMode.recap)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Clip Remix · Gabungkan beberapa momen terbaik menjadi satu video.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 12),
        DropdownButtonFormField<TranscriptSourceLanguage>(
          initialValue: state.sourceLanguage,
          decoration: const InputDecoration(
            labelText: 'Bahasa audio',
            isDense: true,
          ),
          items: [
            for (final lang in TranscriptSourceLanguage.values)
              DropdownMenuItem(
                value: lang,
                child: Text(transcriptSourceLanguageLabel(lang)),
              ),
          ],
          onChanged: (value) {
            if (value != null) {
              ref.read(clipFormProvider.notifier).setSourceLanguage(value);
            }
          },
        ),
        if (state.aiOutputMode != AiOutputMode.recap) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<AiClipCountPreset>(
            initialValue: state.aiClipCountPreset,
            decoration: const InputDecoration(
              labelText: 'Jumlah klip AI',
              isDense: true,
            ),
            items: [
              for (final preset in AiClipCountPreset.values)
                DropdownMenuItem(value: preset, child: Text(preset.rangeLabel)),
            ],
            onChanged: (value) {
              if (value != null) {
                ref.read(clipFormProvider.notifier).setAiClipCountPreset(value);
              }
            },
          ),
        ],
        const SizedBox(height: 18),
        Text('Rentang proses', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 14),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            rangeThumbShape: const RoundRangeSliderThumbShape(
              enabledThumbRadius: 8,
            ),
            overlayShape: SliderComponentShape.noOverlay,
          ),
          child: RangeSlider(
            values: RangeValues(rangeStart, rangeEnd),
            onChanged: duration == Duration.zero
                ? null
                : (v) => widget.onRangeChanged(v.start, v.end),
            onChangeEnd: duration == Duration.zero
                ? null
                : widget.onRangeChangeEnd,
            activeColor: AppTheme.accentStrong,
            inactiveColor: AppTheme.separator,
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _TimeBox(label: fmt(processStart)),
            _TimeBox(label: fmt(processEnd)),
          ],
        ),
        if (duration > kGroqMaxProcessDuration &&
            extraRangeFractions.isEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Rentang aplikasi maks. 52 menit. Groq Free standar 30 menit audio per jam per model.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        for (var i = 0; i < extraRangeFractions.length; i++) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            decoration: BoxDecoration(
              color: AppTheme.background,
              borderRadius: KlippodUi.borderMd,
              border: Border.all(color: AppTheme.separator),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      'Rentang ${i + 2}',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => widget.onRemoveExtraRange(i),
                      child: const Text('Hapus'),
                    ),
                  ],
                ),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    rangeThumbShape: const RoundRangeSliderThumbShape(
                      enabledThumbRadius: 8,
                    ),
                    overlayShape: SliderComponentShape.noOverlay,
                  ),
                  child: RangeSlider(
                    values: extraRangeFractions[i],
                    onChanged: duration == Duration.zero
                        ? null
                        : (v) => widget.onExtraRangeChanged(
                              i,
                              v.start,
                              v.end,
                            ),
                    onChangeEnd: duration == Duration.zero
                        ? null
                        : (_) => widget.onRangeChangeEnd?.call(
                              extraRangeFractions[i],
                            ),
                    activeColor: AppTheme.accentStrong,
                    inactiveColor: AppTheme.separator,
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _TimeBox(
                      label: fmt(
                        Duration(
                          milliseconds: (duration.inMilliseconds *
                                  extraRangeFractions[i].start)
                              .round(),
                        ),
                      ),
                    ),
                    _TimeBox(
                      label: fmt(
                        Duration(
                          milliseconds: (duration.inMilliseconds *
                                  extraRangeFractions[i].end)
                              .round(),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (state.aiOutputMode != AiOutputMode.recap) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                onPressed: canAddExtra ? widget.onAddExtraRange : null,
                child: const Text('+ Tambah rentang'),
              ),
              Text(
                'Maks $kMaxAiRanges · min $kMinRangeSec dtk · '
                'total ${formatTotalSpanLabel(totalSpan)} / '
                '${formatTotalSpanLabel(kMaxMultiRangeTranscribeDuration)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          if (extraRangeFractions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Mode multi-rentang: AI mengambil tepat 1 klip terbaik dari tiap rentang.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (widget.multiRangeError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                widget.multiRangeError!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Colors.amber.shade300,
                    ),
              ),
            ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: widget.instructionController,
          focusNode: widget.instructionFocus,
          maxLength: kAiClipInstructionMaxChars,
          maxLines: 2,
          minLines: 1,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: 'Instruksi AI (opsional)',
            hintText: 'bagian lucu soal kuliah',
            helperText:
                'Boleh dikosongkan. Kalau diisi, AI ringkas dulu apa yang ia pahami sebelum mencari klip.',
            isDense: true,
            alignLabelWithHint: true,
          ),
        ),
      ],
    );
  }
}

class _TappableField extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onTap;

  const _TappableField({
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 6),
        Material(
          color: AppTheme.surfaceRaised,
          borderRadius: KlippodUi.borderSm,
          child: InkWell(
            onTap: onTap,
            borderRadius: KlippodUi.borderSm,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: KlippodUi.borderSm,
                border: Border.all(color: AppTheme.separator),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      value,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Icon(
                    Icons.expand_more,
                    size: 18,
                    color: Colors.white.withValues(alpha: 0.45),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TimeBox extends StatelessWidget {
  final String label;

  const _TimeBox({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.surfaceRaised,
        borderRadius: KlippodUi.borderSm,
        border: Border.all(color: AppTheme.separator),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}


class _CaptionSection extends StatelessWidget {
  final bool expanded;
  final ValueChanged<bool> onExpandedChanged;
  final bool include;
  final SubtitleStyle style;
  final bool locked;
  final Future<void> Function() onWithoutSubtitle;
  final Future<void> Function(String id) onPreset;
  final bool hideHeader;

  const _CaptionSection({
    required this.expanded,
    required this.onExpandedChanged,
    required this.include,
    required this.style,
    this.locked = false,
    required this.onWithoutSubtitle,
    required this.onPreset,
    this.hideHeader = false,
  });

  bool _presetSelected(SubtitlePresetSpec preset) {
    if (!include) return false;
    return style.captionStyle == preset.style.captionStyle &&
        style.fontKey == preset.style.fontKey &&
        style.positionPreset == preset.style.positionPreset;
  }

  String _summary() {
    if (!include) return 'Tanpa subtitle';
    if (locked) {
      for (final preset in kSubtitlePresetSpecs) {
        if (_presetSelected(preset)) return '${preset.title} (terkunci)';
      }
      return 'Caption terkunci template';
    }
    for (final preset in kSubtitlePresetSpecs) {
      if (_presetSelected(preset)) return preset.title;
    }
    return 'Subtitle aktif';
  }

  Widget _presetGrid(BuildContext context) {
    final itemCount = kSubtitlePresetSpecs.length + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (locked)
          SwitchListTile(title:const Text('Tampilkan subtitle'),value:include,onChanged:(v)=>v ? onPreset('side-glow') : onWithoutSubtitle()),
        if (locked)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Text(
              'Template ini mengunci style caption (Side Glow). '
              'Ganti layout dulu kalau mau pilih subtitle lain.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Colors.white54),
            ),
          ),
        Opacity(
          opacity: locked ? 0.45 : 1,
          child: IgnorePointer(
            ignoring: locked,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.35,
                ),
                itemCount: itemCount,
                itemBuilder: (context, index) {
                  if (index == kSubtitlePresetSpecs.length) {
                    return OpusCaptionPresetTile(
                      compact: true,
                      title: 'Tanpa subtitle',
                      selected: !include,
                      onTap: () => onWithoutSubtitle(),
                      previewChild: Center(
                        child: Text(
                          '—',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: Colors.white38,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                      ),
                    );
                  }
                  final preset = kSubtitlePresetSpecs[index];
                  return OpusCaptionPresetTile(
                    compact: true,
                    title: preset.title,
                    selected: _presetSelected(preset),
                    onTap: () => onPreset(preset.id),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (hideHeader) {
      if (!expanded) return const SizedBox.shrink();
      return _presetGrid(context);
    }

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: KlippodUi.borderMd,
        border: Border.all(color: AppTheme.separator),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () => onExpandedChanged(!expanded),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Text(
                    'Caption',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  if (locked) ...[
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.lock_outline,
                      size: 14,
                      color: Colors.white54,
                    ),
                  ],
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _summary(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    color: Colors.white54,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            _presetGrid(context),
          ],
        ],
      ),
    );
  }
}


class _ClipsSummary extends StatelessWidget {
  final int count;
  final VoidCallback onPreview;

  const _ClipsSummary({required this.count, required this.onPreview});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: KlippodUi.surfaceDecoration(highlighted: true),
      child: Row(
        children: [
          Icon(Icons.check_circle, color: AppTheme.accentStrong, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$count klip siap dirender',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          TextButton(onPressed: onPreview, child: const Text('Editor')),
        ],
      ),
    );
  }
}

class _DualSplitSourcesCard extends StatelessWidget {
  final String? primaryPath;
  final String? secondaryPath;
  final VoidCallback onPickPrimary;
  final VoidCallback onPickSecondary;
  final String title;
  final String detail;
  final String primaryLabel;
  final String secondaryLabel;

  const _DualSplitSourcesCard({
    required this.primaryPath,
    required this.secondaryPath,
    required this.onPickPrimary,
    required this.onPickSecondary,
    this.title = '2 video untuk layout atas–bawah',
    this.detail = 'Atas = konten utama · Bawah = facecam/reaksi',
    this.primaryLabel = 'Atas',
    this.secondaryLabel = 'Bawah',
  });

  String _name(String? path) {
    if (path == null || path.isEmpty) return 'Belum dipilih';
    return File(path).uri.pathSegments.last;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: KlippodUi.surfaceDecoration(highlighted: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            'Rasio panel & volume bisa diatur di Editor setelah generate.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Colors.white54),
          ),
          const SizedBox(height: 8),
          Text(detail, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          _DualSourceRow(
            label: primaryLabel,
            fileName: _name(primaryPath),
            ready: primaryPath != null,
            onTap: onPickPrimary,
          ),
          const SizedBox(height: 8),
          _DualSourceRow(
            label: secondaryLabel,
            fileName: _name(secondaryPath),
            ready: secondaryPath != null,
            onTap: onPickSecondary,
            accent: const Color(0xFF78A6FF),
          ),
        ],
      ),
    );
  }
}

class _DualSourceRow extends StatelessWidget {
  final String label;
  final String fileName;
  final bool ready;
  final VoidCallback onTap;
  final Color accent;

  const _DualSourceRow({
    required this.label,
    required this.fileName,
    required this.ready,
    required this.onTap,
    this.accent = AppTheme.accentStrong,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.04),
      borderRadius: KlippodUi.borderSm,
      child: InkWell(
        onTap: onTap,
        borderRadius: KlippodUi.borderSm,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: ready ? Colors.white : Colors.white54,
                  ),
                ),
              ),
              Icon(
                ready ? Icons.swap_horiz : Icons.add,
                size: 18,
                color: Colors.white54,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
