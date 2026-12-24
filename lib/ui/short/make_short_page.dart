import 'package:klippod/services/klippod_ai.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';

import '../../models/broll_models.dart';
import '../../models/clip_models.dart';
import '../../services/ai_orchestrator.dart';
import '../../services/audio_short_service.dart';
import '../../services/broll_asset_store.dart';
import '../../services/groq_service.dart';
import '../../services/pack_visual_service.dart';
import '../../services/project_defaults.dart';
import '../../services/purchase_service.dart';
import '../../services/share_service.dart';
import '../../services/video_pipeline.dart';
import '../../services/video_playback_gate.dart';
import '../../state/clip_form.dart';
import '../../theme/app_theme.dart';
import '../../utils/device_memory.dart';
import '../../utils/file_picker_guard.dart';
import '../../widgets/player_page.dart';
import '../design/klippod_ui.dart';
import '../motion/html_motion_broll.dart';
import '../paywall/require_pro.dart';

/// Port desktop `AudioShortModal` Phase.
enum MakeShortPhase {
  idle,
  preparing,
  transcribing,
  packs,
  htmlMotion,
  rendering,
  done,
  error,
}

String makeShortPhaseLabel(MakeShortPhase phase) => switch (phase) {
  MakeShortPhase.preparing => 'Menyiapkan media…',
  MakeShortPhase.transcribing => 'Transkripsi…',
  MakeShortPhase.packs => 'Pack visual…',
  MakeShortPhase.htmlMotion => 'HTML Motion…',
  MakeShortPhase.rendering => 'Render video…',
  MakeShortPhase.done => 'Selesai',
  MakeShortPhase.error => 'Gagal',
  MakeShortPhase.idle => 'Siap',
};

class _MakeShortAborted implements Exception {
  const _MakeShortAborted();
}

enum _DragMode { start, end }

/// Port desktop "Make Short" (Audio Short): audio/video → rentang (maks 3 mnt)
/// → transkrip → HTML Motion / Pack Visual → render via `processQueue`.
class MakeShortPage extends ConsumerStatefulWidget {
  final VoidCallback? onNeedSettings;

  const MakeShortPage({super.key, this.onNeedSettings});

  @override
  ConsumerState<MakeShortPage> createState() => _MakeShortPageState();
}

class _MakeShortPageState extends ConsumerState<MakeShortPage> {
  final _service = AudioShortService();
  final _gateToken = Object();

  String? _pickedPath;
  String? _pickedName;
  AudioShortMediaKind _mediaKind = AudioShortMediaKind.audio;
  double? _sourceDuration;
  double _rangeStart = 0;
  double _rangeEnd = kAudioShortMaxSec.toDouble();
  bool _trimSilence = false;
  String _captionPresetId = 'karaoke-flare';

  MakeShortPhase _phase = MakeShortPhase.idle;
  String _progressLabel = '';
  String? _error;
  String? _resultPath;

  VideoPlayerController? _player;
  bool _playing = false;
  _DragMode? _dragMode;
  bool _cancelled = false;

  bool get _busy =>
      _phase != MakeShortPhase.idle &&
      _phase != MakeShortPhase.done &&
      _phase != MakeShortPhase.error;
  bool get _isAudioOnly => _mediaKind == AudioShortMediaKind.audio;
  double get _clipSec => math.max(0, _rangeEnd - _rangeStart);

  static const _captionExcluded = {'rounded-story'};

  List<String> get _captionPresets => kDesktopCaptionPresetIds
      .where((id) => !_captionExcluded.contains(id))
      .take(10)
      .toList();

  @override
  void initState() {
    super.initState();
    VideoPlaybackGate.instance.register(_gateToken, _releasePlayer);
    unawaited(_loadDefaults());
  }

  @override
  void dispose() {
    _cancelled = true;
    VideoPlaybackGate.instance.unregister(_gateToken);
    final c = _player;
    _player = null;
    c?.removeListener(_onPlayerTick);
    unawaited(c?.dispose() ?? Future<void>.value());
    if (!_busy) {
      unawaited(_service.cleanup());
    }
    unawaited(_clearPickerTemp());
    super.dispose();
  }

  Future<void> _clearPickerTemp() async {
    try {
      await FilePicker.platform.clearTemporaryFiles();
    } catch (_) {}
  }

  /// Terapkan Project Defaults saat halaman dibuka (caption awal).
  Future<void> _loadDefaults() async {
    try {
      final d = await ref.read(projectDefaultsStoreProvider).load();
      if (!mounted) return;
      setState(() {
        _captionPresetId = d.captionPresetId.isNotEmpty
            ? d.captionPresetId
            : 'karaoke-flare';
      });
    } catch (_) {}
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // ── Player (preview rentang) ────────────────────────────────────────────

  Future<void> _releasePlayer() async {
    final c = _player;
    if (c == null) return;
    _player = null;
    c.removeListener(_onPlayerTick);
    try {
      await c.pause();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
    if (mounted) setState(() => _playing = false);
  }

  Future<void> _initPlayer() async {
    final path = _pickedPath;
    if (path == null) return;
    await _releasePlayer();
    try {
      final c = VideoPlayerController.file(
        File(path),
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
      );
      await c.initialize();
      if (!mounted || _pickedPath != path || _busy) {
        await c.dispose();
        return;
      }
      c.addListener(_onPlayerTick);
      setState(() => _player = c);
    } catch (_) {
      // Preview opsional — generate tetap jalan.
    }
  }

  void _onPlayerTick() {
    final c = _player;
    if (c == null) return;
    final v = c.value;
    final posSec = v.position.inMilliseconds / 1000.0;
    if (v.isPlaying && posSec >= _rangeEnd - 0.05) {
      unawaited(c.pause());
      unawaited(c.seekTo(_secToDuration(_rangeStart)));
      if (_playing && mounted) setState(() => _playing = false);
      return;
    }
    if (_playing && !v.isPlaying && v.isCompleted && mounted) {
      setState(() => _playing = false);
    }
  }

  Future<void> _togglePreview() async {
    final c = _player;
    if (c == null) return;
    if (_playing) {
      await c.pause();
      if (mounted) setState(() => _playing = false);
      return;
    }
    await c.seekTo(_secToDuration(_rangeStart));
    try {
      await c.play();
      if (mounted) setState(() => _playing = true);
    } catch (_) {
      if (mounted) setState(() => _playing = false);
    }
  }

  Duration _secToDuration(double sec) =>
      Duration(milliseconds: (sec * 1000).round());

  // ── Pick & range ────────────────────────────────────────────────────────

  void _resetResult() {
    _resultPath = null;
    _error = null;
    _phase = MakeShortPhase.idle;
    _progressLabel = '';
  }

  Future<void> _pickMedia() async {
    if (_busy) return;
    final result = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: kAudioShortPickerExtensions,
        allowMultiple: false,
        allowCompression: false,
        withData: false,
        withReadStream: false,
      ),
    );
    if (result == null || result.files.isEmpty || !mounted) return;
    final file = result.files.single;
    final path = file.path;
    if (path == null) {
      _snack('File tidak bisa dibaca.');
      return;
    }
    await _releasePlayer();
    if (!mounted) return;
    setState(() {
      _resetResult();
      _pickedPath = path;
      _pickedName = file.name;
      _mediaKind = detectAudioShortMediaKind(file.name);
      _sourceDuration = null;
    });
    final dur = await _service.probeDurationSec(path);
    if (!mounted || _pickedPath != path) return;
    if (dur == null) {
      setState(() => _error = 'Durasi media tidak terbaca');
      return;
    }
    final def = defaultAudioShortRange(dur);
    setState(() {
      _sourceDuration = dur;
      _rangeStart = def.start;
      _rangeEnd = def.end;
    });
    unawaited(_initPlayer());
  }

  void _applyRange(double start, double end) {
    final full = _sourceDuration;
    if (full == null) return;
    final next = clampAudioShortRange(full, start, end);
    setState(() {
      _rangeStart = next.start;
      _rangeEnd = next.end;
    });
  }

  // ── Generate ────────────────────────────────────────────────────────────

  void _setPhase(MakeShortPhase phase, String label) {
    if (!mounted) return;
    setState(() {
      _phase = phase;
      _progressLabel = label;
    });
  }

  void _setLabel(String label) {
    if (!mounted || !_busy) return;
    setState(() => _progressLabel = label);
  }

  void _checkAborted() {
    if (_cancelled || !mounted) throw const _MakeShortAborted();
  }

  Future<void> _generate() async {
    final pickedPath = _pickedPath;
    final fullDur = _sourceDuration;
    if (pickedPath == null || fullDur == null || _busy) return;
    if (ref.read(clipFormProvider).rendering) {
      _snack('Render sedang berjalan.');
      return;
    }

    final range = clampAudioShortRange(fullDur, _rangeStart, _rangeEnd);
    setState(() {
      _rangeStart = range.start;
      _rangeEnd = range.end;
      _resetResult();
      _phase = MakeShortPhase.preparing;
      _progressLabel = _isAudioOnly
          ? 'Upload & buat visual bed…'
          : 'Upload video…';
    });
    _cancelled = false;

    final notifier = ref.read(clipFormProvider.notifier);
    final pipeline = ref.read(videoPipelineProvider);
    final ai = ref.read(aiOrchestratorProvider);
    final htmlAssets = <BrollItem>[];
    String? bedPath;

    try {
      await _releasePlayer();
      final form = ref.read(clipFormProvider);
      if (!form.hasAnyAiKey) {
        widget.onNeedSettings?.call();
        throw Exception(
          'Isi minimal 1 API key (Groq / Gemini / OpenRouter) di Pengaturan.',
        );
      }

      final prep = await _service.prepare(
        file: File(pickedPath),
        filename: _pickedName ?? p.basename(pickedPath),
        startSec: range.start,
        endSec: range.end,
      );
      _checkAborted();
      bedPath = prep.bedPath;
      final fillMode = prep.mediaKind == AudioShortMediaKind.audio;
      final dur = prep.durationSec;
      final absStart = prep.startSec;
      final absEnd = prep.endSec;
      // Audio bed sudah di-slice → 0..dur. Video asli → start/end absolut.
      final cutStart = fillMode ? 0.0 : absStart;
      final cutEnd = fillMode ? dur : absEnd;

      // ── Transkripsi ──
      _setPhase(MakeShortPhase.transcribing, 'Transkripsi suara…');
      final transcript = await _transcribe(
        pipeline: pipeline,
        ai: ai,
        sourcePath: prep.sourcePath,
        startSec: absStart,
        endSec: absEnd,
      );
      _checkAborted();
      final shiftSegments = <({double start, double end, String text})>[
        for (final c in transcript.cues)
          if (c.text.trim().isNotEmpty)
            (
              start: c.start.inMilliseconds / 1000.0,
              end: c.end.inMilliseconds / 1000.0,
              text: c.text.trim(),
            ),
      ];
      if (shiftSegments.isEmpty) {
        throw Exception('Transkrip kosong — coba media yang lebih jelas.');
      }

      // ── Pack visual + HTML Motion ──
      var htmlItems = <BrollItem>[];
      var packItems = <BrollItem>[];
      if (fillMode) {
        // Audio-only: full scene — HTML dulu, lalu pack.
        _setPhase(MakeShortPhase.htmlMotion, 'HTML Motion…');
        htmlItems = await _prepareHtmlMotion(
          durationSec: dur,
          segments: shiftSegments,
          existing: const [],
          maxSlots: math.min(4, math.max(2, (dur / 12).floor())),
        );
        htmlAssets.addAll(htmlItems);
        _checkAborted();

        _setPhase(MakeShortPhase.packs, 'Pack visual…');
        packItems = await _preparePacks(
          durationSec: dur,
          segments: shiftSegments,
          maxSlots: 4,
        );
        if (htmlItems.isNotEmpty && packItems.isNotEmpty) {
          packItems = _shiftPacksAwayFromHtml(packItems, htmlItems, dur);
        }
      } else {
        // Ada video: seperti clip — sisip sparsely, footage tetap utama.
        _setPhase(MakeShortPhase.packs, 'Pack visual…');
        packItems = await _preparePacks(
          durationSec: dur,
          segments: shiftSegments,
          maxSlots: 3,
        );
        _checkAborted();

        _setPhase(MakeShortPhase.htmlMotion, 'HTML Motion…');
        htmlItems = await _prepareHtmlMotion(
          durationSec: dur,
          segments: shiftSegments,
          existing: [
            for (final pk in packItems)
              (start: pk.startSeconds, end: pk.endSeconds),
          ],
          maxSlots: 2,
        );
        htmlAssets.addAll(htmlItems);
      }
      _checkAborted();

      final hookRaw = shiftSegments.first.text;
      final hookText = hookRaw.isEmpty
          ? 'Make Short'
          : hookRaw.substring(0, math.min(80, hookRaw.length));

      // ── Render (processQueue) ──
      _setPhase(MakeShortPhase.rendering, 'Render final…');
      final defaults = await notifier.beginMakeShortSession();
      final bedFile = File(prep.bedPath);
      final info = await pipeline.useLocalSource(bedFile);
      _checkAborted();
      notifier.setLocalFile(bedFile, info);
      final captionId = _effectiveCaptionId();
      notifier.configureMakeShort(
        defaults: defaults,
        captionPresetDesktopId: captionId,
        fillMode: fillMode,
        trimSilence: _trimSilence,
        start: _secToDuration(cutStart),
        end: _secToDuration(cutEnd),
        hookText: hookText,
        transcript: transcript,
        // Video asli: B-roll memakai waktu sumber (segmen mulai di absStart).
        brollItems: [
          for (final item in htmlItems)
            fillMode
                ? item
                : item.copyWith(
                    startSeconds: item.startSeconds + absStart,
                    endSeconds: item.endSeconds + absStart,
                  ),
        ],
      );
      notifier.enqueueJobs(replace: true);
      if (!mounted) throw const _MakeShortAborted();
      if (!await confirmRenderIfMemoryLow(context)) {
        throw Exception('Render dibatalkan (RAM rendah).');
      }
      if (!mounted) throw const _MakeShortAborted();
      if (!await confirmAv1SubtitleIfNeeded(
        context,
        codecName: info.codecName,
        includeSubtitles: captionId!=kNoSubtitlePresetId,
      )) {
        throw Exception('Render dibatalkan (AV1 + subtitle).');
      }
      _checkAborted();

      final addWatermark = await ref
          .read(purchaseNotifierProvider.notifier)
          .shouldAddBrandingWatermark();
      final queueError = await notifier.processQueue(
        pipeline: pipeline,
        aiOrchestrator: ai,
        addWatermark: addWatermark,
      );
      if (queueError != null) throw Exception(queueError);
      _checkAborted();

      final queue = ref.read(clipFormProvider).queue;
      final job = queue.isEmpty ? null : queue.first;
      if (job == null ||
          job.status != RenderStatus.done ||
          (job.outputPath ?? '').isEmpty) {
        throw Exception(
          (job?.errorMessage ?? '').trim().isNotEmpty
              ? job!.errorMessage!
              : 'Render gagal.',
        );
      }

      var finalPath = job.outputPath!;
      if (packItems.isNotEmpty) {
        _setLabel('Tempel pack visual…');
        try {
          final outInfo = await pipeline.probeLocalFile(File(finalPath));
          final composed = await PackVisualService().applyToVideo(
            source: File(finalPath),
            items: packItems,
            width: outInfo.width > 0 ? outInfo.width : 1080,
            height: outInfo.height > 0 ? outInfo.height : 1920,
          );
          finalPath = composed.path;
        } catch (_) {
          // Pack gagal → tetap pakai hasil render utama.
        }
      }

      if (!mounted) return;
      setState(() {
        _resultPath = finalPath;
        _phase = MakeShortPhase.done;
        _progressLabel = 'Selesai';
      });
      await _cleanup(bedPath: bedPath, htmlAssets: htmlAssets);
      unawaited(_initPlayer());
    } on _MakeShortAborted {
      await _cleanup(bedPath: bedPath, htmlAssets: htmlAssets);
      if (mounted) {
        setState(() {
          _phase = MakeShortPhase.idle;
          _progressLabel = '';
        });
      }
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      await _cleanup(bedPath: bedPath, htmlAssets: htmlAssets);
      if (_cancelled || !mounted) return;
      setState(() {
        _error = msg;
        _phase = MakeShortPhase.error;
        _progressLabel = '';
      });
      unawaited(_initPlayer());
    }
  }

  /// Desktop: preset terpilih, fallback `karaoke-flare`.
  String _effectiveCaptionId() {
    if (_captionExcluded.contains(_captionPresetId) ||
        !kDesktopCaptionPresetIds.contains(_captionPresetId)) {
      return 'karaoke-flare';
    }
    return _captionPresetId;
  }

  /// Transkripsi rentang [startSec]..[endSec] → cue relatif 0..durasi klip.
  Future<TranscriptResult> _transcribe({
    required VideoPipeline pipeline,
    required AiOrchestrator ai,
    required String sourcePath,
    required double startSec,
    required double endSec,
  }) async {
    final form = ref.read(clipFormProvider);
    final useLocal =
        form.localWhisperReady &&
        form.groqApiKey.trim().isEmpty &&
        form.geminiApiKey.trim().isEmpty;
    if(KlippodAi.instance.enabled){
      final subCode = switch (form.subtitleTranslateTarget) {
        SubtitleTranslateTarget.auto => null,
        SubtitleTranslateTarget.english => 'en',
        SubtitleTranslateTarget.indonesian => 'id',
        SubtitleTranslateTarget.chinese => 'zh',
      };
      return (await KlippodAi.instance.analyze(
        File(sourcePath),
        _secToDuration(startSec),
        _secToDuration(endSec-startSec),
        count:0,
        sourceLanguage: form.sourceLanguage == TranscriptSourceLanguage.auto ? null : form.sourceLanguage.name,
        subtitleLanguage: subCode,
        check:_checkAborted,
        progress:(_,label)=>_setLabel(label),
      )).transcript;
    }
    final audio = await pipeline.extractAudioSegment(
      File(sourcePath),
      start: _secToDuration(startSec),
      duration: _secToDuration(math.max(0.2, endSec - startSec)),
      mono16k: true,
      asWavPcm: useLocal,
    );
    try {
      _checkAborted();
      var transcript = await ai.transcribeAudio(
        audioFile: audio,
        groqApiKey: form.groqApiKey,
        geminiApiKey: form.geminiApiKey,
        groqModel:
            form.selectedTranscriptionModel ??
            GroqService.defaultTranscriptionModel,
        sourceLanguage: form.sourceLanguage,
        onProgress: (_, label, provider) {
          _setLabel('Transkripsi suara… ($provider)');
        },
      );
      _checkAborted();
      if (form.subtitleTranslateTarget != SubtitleTranslateTarget.auto) {
        transcript = await ai.translateTranscript(
          source: transcript,
          target: form.subtitleTranslateTarget,
          groqApiKey: form.groqApiKey,
          geminiApiKey: form.geminiApiKey,
        );
      }
      return transcript;
    } finally {
      try {
        if (await audio.exists()) await audio.delete();
      } catch (_) {}
    }
  }

  Future<List<BrollItem>> _prepareHtmlMotion({
    required double durationSec,
    required List<({double start, double end, String text})> segments,
    required List<({double start, double end})> existing,
    required int maxSlots,
  }) async {
    final key = ref.read(clipFormProvider).geminiApiKey.trim();
    if (key.isEmpty || !mounted) return const [];
    try {
      return await prepareHtmlMotionBrollItems(
        context: context,
        geminiKey: key,
        durationSec: durationSec,
        segments: segments,
        existingBrollSlots: existing,
        aspect: 'portrait',
        maxSlots: maxSlots,
        onProgress: _setLabel,
      );
    } catch (e) {
      debugPrint('[make-short] html motion skip $e');
      return const [];
    }
  }

  Future<List<BrollItem>> _preparePacks({
    required double durationSec,
    required List<({double start, double end, String text})> segments,
    required int maxSlots,
  }) async {
    try {
      final slots = planPackVisualSlots(
        durationSec: durationSec,
        segments: segments,
        maxSlots: maxSlots,
      );
      if (slots.isEmpty) return const [];
      return await PackVisualService().prepareItems(
        slots: slots,
        width: 1080,
        height: 1920,
        onProgress: (_, label) => _setLabel(label),
      );
    } catch (e) {
      debugPrint('[make-short] pack visual skip $e');
      return const [];
    }
  }

  /// Desktop: geser pack yang menabrak HTML Motion (gap 0.6s), buang kalau
  /// melewati durasi.
  List<BrollItem> _shiftPacksAwayFromHtml(
    List<BrollItem> packs,
    List<BrollItem> html,
    double dur,
  ) {
    const gap = 0.6;
    final out = <BrollItem>[];
    for (final pk in packs) {
      BrollItem? hit;
      for (final h in html) {
        if (pk.startSeconds < h.endSeconds + gap &&
            pk.endSeconds > h.startSeconds - gap) {
          hit = h;
          break;
        }
      }
      if (hit == null) {
        out.add(pk);
        continue;
      }
      final len = pk.endSeconds - pk.startSeconds;
      final nextStart = hit.endSeconds + gap;
      final nextEnd = nextStart + len;
      if (nextEnd > dur) continue;
      out.add(pk.copyWith(startSeconds: nextStart, endSeconds: nextEnd));
    }
    return out;
  }

  /// Desktop `wipeAudioShortCache`: cache ≤ 1 file setelah generate (hasil
  /// render ada di folder output, bukan di cache).
  Future<void> _cleanup({
    String? bedPath,
    required List<BrollItem> htmlAssets,
  }) async {
    final store = BrollAssetStore();
    for (final item in htmlAssets) {
      try {
        await store.delete(item.localPath);
      } catch (_) {}
    }
    try {
      if (bedPath != null) {
        await ref
            .read(clipFormProvider.notifier)
            .deleteRecentProject(bedPath.toLowerCase());
      }
    } catch (_) {}
    await _service.cleanup();
  }

  Future<void> _confirmCancel() async {
    if (_cancelled) return;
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
    _cancelled = true;
    ref
        .read(clipFormProvider.notifier)
        .cancelOneClickFlow(ref.read(videoPipelineProvider));
    if (mounted) Navigator.of(context).pop();
  }

  // ── Hasil ───────────────────────────────────────────────────────────────

  void _openResult() {
    final path = _resultPath;
    if (path == null) return;
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(path: path, title: 'Make Short'),
      ),
    );
  }

  Future<void> _exportResult() async {
    final path = _resultPath;
    if (path == null) return;
    if (!await ensureProExport(context, ref)) return;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('Menyimpan ke galeri…')),
    );
    try {
      await ref.read(videoPipelineProvider).exportToDownloads(path);
      messenger.showSnackBar(
        const SnackBar(content: Text('Tersimpan di album Klippod.')),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Gagal simpan: $e')));
    }
  }

  Future<void> _shareResult() async {
    final path = _resultPath;
    if (path == null) return;
    if (!await ensureProExport(context, ref)) return;
    await ShareService.shareGeneral(path);
  }

  Future<void> _close() async {
    if (_busy) return;
    await _service.cleanup();
    if (mounted) Navigator.of(context).pop();
  }

  // ── UI ──────────────────────────────────────────────────────────────────

  String _statusText(List<RenderJob> queue) {
    var label = _progressLabel;
    if (_phase == MakeShortPhase.rendering && queue.isNotEmpty) {
      final job = queue.first;
      final pct = (job.progress.clamp(0.0, 1.0) * 100).round();
      final note = (job.errorMessage ?? '').trim();
      label = 'Render final… $pct%${note.isNotEmpty ? ' · $note' : ''}';
    }
    return '${makeShortPhaseLabel(_phase)}${label.isNotEmpty ? ' · $label' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(clipFormProvider.select((s) => s.queue));
    final theme = Theme.of(context);
    final busy = _busy;

    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !busy) return;
        unawaited(_confirmCancel());
      },
      child: Scaffold(
        backgroundColor: AppTheme.background,
        appBar: AppBar(
          title: const Text('Make Short'),
          leading: IconButton(
            icon: Icon(
              busy ? Icons.close_rounded : Icons.arrow_back_rounded,
            ),
            tooltip: busy ? 'Batal' : 'Tutup',
            onPressed: busy ? _confirmCancel : _close,
          ),
        ),
        body: Stack(
          children: [
            const KlippodBackdrop(),
            SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                      children: [
                        Text(
                          'Upload audio atau video · pilih rentang '
                          '(maks ${kAudioShortMaxSec ~/ 60} menit)',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 14),
                        _buildPickCard(theme),
                        if (_player != null && !_isAudioOnly) ...[
                          const SizedBox(height: 12),
                          _buildVideoPreview(),
                        ],
                        if (_sourceDuration != null) ...[
                          const SizedBox(height: 12),
                          _buildRangeCard(theme),
                        ],
                        const SizedBox(height: 12),
                        _buildTrimTile(theme),
                        const SizedBox(height: 16),
                        Text(
                          'Caption style',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        _buildCaptionGrid(theme),
                        const SizedBox(height: 14),
                        Text(
                          '${_isAudioOnly ? 'Audio: full scene dari B-roll + Pack Visual + HTML Motion + subtitle.' : 'Video: seperti clip — B-roll/motion hanya di moment tertentu, footage kamu tetap utama.'} '
                          'Maks rentang ${kAudioShortMaxSec ~/ 60} menit · cache 1 file.',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (_phase != MakeShortPhase.idle ||
                            _progressLabel.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          _buildStatus(theme, queue),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          _buildError(theme),
                        ],
                        if (_resultPath != null &&
                            _phase == MakeShortPhase.done) ...[
                          const SizedBox(height: 14),
                          _buildResult(theme),
                        ],
                      ],
                    ),
                  ),
                  _buildBottomBar(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required Widget child, bool highlighted = false}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: KlippodUi.surfaceDecoration(highlighted: highlighted),
    child: child,
  );

  Widget _buildPickCard(ThemeData theme) {
    final picked = _pickedPath != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _busy ? null : _pickMedia,
        borderRadius: KlippodUi.borderMd,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          decoration: BoxDecoration(
            borderRadius: KlippodUi.borderMd,
            border: Border.all(
              color: AppTheme.accent.withValues(alpha: 0.4),
            ),
            color: Colors.white.withValues(alpha: 0.03),
          ),
          child: Column(
            children: [
              Icon(
                _isAudioOnly && picked
                    ? Icons.mic_rounded
                    : Icons.movie_creation_outlined,
                size: 32,
                color: AppTheme.accentStrong,
              ),
              const SizedBox(height: 8),
              Text(
                _pickedName ?? 'Pilih audio atau video',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text(
                'mp3/wav/m4a · mp4/mov/mkv — bebas panjang',
                style: theme.textTheme.bodySmall,
              ),
              if (picked) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _isAudioOnly ? 'AUDIO → FULL SCENE' : 'VIDEO → STYLE CLIP',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: AppTheme.accentStrong,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.upload_rounded, size: 14),
                  const SizedBox(width: 6),
                  Text('Pilih file', style: theme.textTheme.labelMedium),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVideoPreview() {
    final c = _player!;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 160),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: AspectRatio(
            aspectRatio: c.value.aspectRatio > 0 ? c.value.aspectRatio : 16 / 9,
            child: VideoPlayer(c),
          ),
        ),
      ),
    );
  }

  Widget _buildRangeCard(ThemeData theme) {
    final full = _sourceDuration!;
    final busy = _busy;
    final startMax = math.max(0.0, full - kAudioShortMinClipSec);
    final endMin = kAudioShortMinClipSec;
    final endMax = math.max(endMin, full);
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Durasi file: ${formatAudioShortDur(full)}',
                style: theme.textTheme.bodySmall,
              ),
              Text(
                'Dipilih: ${formatAudioShortDur(_clipSec)}'
                '${_clipSec >= kAudioShortMaxSec - 0.05 ? ' (maks)' : ''}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppTheme.accentStrong,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildRangeTrack(full, busy),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _rangeSlider(
                  theme,
                  label: 'Mulai',
                  value: _rangeStart.clamp(0.0, startMax).toDouble(),
                  min: 0,
                  max: startMax,
                  shown: _rangeStart,
                  onChanged: busy
                      ? null
                      : (v) => _applyRange(v, _rangeEnd),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _rangeSlider(
                  theme,
                  label: 'Akhir',
                  value: _rangeEnd.clamp(endMin, endMax).toDouble(),
                  min: endMin,
                  max: endMax,
                  shown: _rangeEnd,
                  onChanged: busy
                      ? null
                      : (v) => _applyRange(_rangeStart, v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: (busy || _player == null) ? null : _togglePreview,
              icon: Icon(
                _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 18,
              ),
              label: Text(_playing ? 'Pause preview' : 'Preview rentang'),
            ),
          ),
          if (full > kAudioShortMaxSec) ...[
            const SizedBox(height: 8),
            Text(
              'File lebih dari ${kAudioShortMaxSec ~/ 60} menit — tarik handle '
              'untuk pilih bagian (maks ${kAudioShortMaxSec ~/ 60} menit).',
              style: theme.textTheme.bodySmall?.copyWith(
                color: Colors.amberAccent.withValues(alpha: 0.85),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _rangeSlider(
    ThemeData theme, {
    required String label,
    required double value,
    required double min,
    required double max,
    required double shown,
    required ValueChanged<double>? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.bodySmall),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: max > min ? ((max - min) * 10).round().clamp(1, 100000) : null,
          onChanged: max > min ? onChanged : null,
        ),
        Text(
          formatAudioShortDur(shown),
          style: theme.textTheme.bodySmall?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _buildRangeTrack(double full, bool busy) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = math.max(1.0, constraints.maxWidth);
        double secAt(double dx) => (dx / w).clamp(0.0, 1.0) * full;
        void onPointer(double dx) {
          final t = secAt(dx);
          if (_dragMode == _DragMode.start) {
            _applyRange(t, _rangeEnd);
          } else {
            _applyRange(_rangeStart, t);
          }
        }

        void pickMode(double dx) {
          final t = secAt(dx);
          final mid = (_rangeStart + _rangeEnd) / 2;
          _dragMode = t < mid ? _DragMode.start : _DragMode.end;
        }

        final left = _rangeStart / full * w;
        final width = math.max(0.0, _rangeEnd - _rangeStart) / full * w;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: busy
              ? null
              : (d) {
                  pickMode(d.localPosition.dx);
                  onPointer(d.localPosition.dx);
                },
          onHorizontalDragStart: busy
              ? null
              : (d) {
                  pickMode(d.localPosition.dx);
                  onPointer(d.localPosition.dx);
                },
          onHorizontalDragUpdate: busy
              ? null
              : (d) => onPointer(d.localPosition.dx),
          onHorizontalDragEnd: (_) => _dragMode = null,
          child: SizedBox(
            height: 40,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFF1A1A22),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.1),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: left,
                  top: 4,
                  bottom: 4,
                  width: width,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: AppTheme.accentStrong.withValues(alpha: 0.6),
                      ),
                    ),
                  ),
                ),
                _handle(left),
                _handle(left + width),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _handle(double x) => Positioned(
    left: x - 10,
    top: 10,
    child: IgnorePointer(
      child: Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppTheme.accentStrong,
          border: Border.all(color: Colors.black.withValues(alpha: 0.4), width: 2),
        ),
      ),
    ),
  );

  Widget _buildTrimTile(ThemeData theme) {
    return _card(
      child: InkWell(
        onTap: _busy ? null : () => setState(() => _trimSilence = !_trimSilence),
        child: Row(
          children: [
            Checkbox(
              value: _trimSilence,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _trimSilence = v ?? false),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Hapus jeda kosong', style: theme.textTheme.titleSmall),
                  Text(
                    'AI buang bagian diam panjang di render (opsional)',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCaptionGrid(ThemeData theme) {
    final ids = _captionPresets;
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 6,
      crossAxisSpacing: 6,
      childAspectRatio: 3.6,
      children: [
        for (final id in ids)
          InkWell(
            onTap: _busy ? null : () => setState(() => _captionPresetId = id),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: _captionPresetId == id
                    ? AppTheme.accent.withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.04),
                border: Border.all(
                  color: _captionPresetId == id
                      ? AppTheme.accentStrong.withValues(alpha: 0.5)
                      : Colors.white.withValues(alpha: 0.08),
                ),
              ),
              child: Text(
                captionPresetLabel(id),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: _captionPresetId == id
                      ? AppTheme.accentStrong
                      : Colors.white70,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildStatus(ThemeData theme, List<RenderJob> queue) {
    return _card(
      child: Row(
        children: [
          if (_busy) ...[
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(_statusText(queue), style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }

  Widget _buildError(ThemeData theme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: AppTheme.danger.withValues(alpha: 0.1),
        border: Border.all(color: AppTheme.danger.withValues(alpha: 0.3)),
      ),
      child: Text(
        _error!,
        style: theme.textTheme.bodySmall?.copyWith(color: AppTheme.danger),
      ),
    );
  }

  Widget _buildResult(ThemeData theme) {
    return _card(
      highlighted: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: AppTheme.accentStrong,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Short siap',
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _openResult,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Putar'),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _exportResult,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Simpan'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _shareResult,
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: const Text('Bagikan'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    final busy = _busy;
    final canGenerate = _pickedPath != null && _sourceDuration != null && !busy;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: AppTheme.background,
        border: Border(top: BorderSide(color: AppTheme.separator)),
      ),
      child: Row(
        children: [
          TextButton(
            onPressed: busy ? null : _close,
            child: const Text('Tutup'),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton(
              onPressed: canGenerate ? _generate : null,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (busy) ...[
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    busy
                        ? 'Generating…'
                        : 'Generate ${formatAudioShortDur(_clipSec)}',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
