import 'package:klippod/services/klippod_ai.dart';
import '../services/speech_hook.dart';
import 'dart:async';
import '../services/direct_activity.dart';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/broll_models.dart';
import '../models/clip_models.dart';
import '../models/clip_draft.dart';
import '../models/clip_scene.dart';
import '../utils/clip_timeline_map.dart';
import '../utils/gemini_links.dart';
import '../utils/clip_suggest_prompt.dart';
import '../utils/keyword_highlight.dart';
import '../utils/multi_time_ranges.dart';
import '../utils/transcript_merge.dart';
import '../utils/transcript_search.dart';
import '../utils/word_dictionary.dart';
import '../utils/safe_zone.dart';
import '../services/prefs_service.dart';
import '../services/clip_draft_store.dart';
import '../services/ai_orchestrator.dart';
import '../services/gemini_service.dart';
import '../services/groq_service.dart';
import '../services/local_whisper_service.dart';
import '../services/local_hook_heuristics.dart';
import '../services/audio_hook_scanner.dart';
import '../services/preview_proxy_service.dart';
import '../services/process_recovery.dart';
import '../services/video_playback_gate.dart';
import '../services/broll_service.dart';
import '../services/own_ai_clip.dart';
import '../services/project_defaults.dart';
import '../services/recap_pack.dart';
import '../services/silence_trim.dart';
import '../services/sticker_insert.dart';
import '../services/video_pipeline.dart';
import '../services/bgm_segments.dart';
import '../services/clip_virality.dart';
import '../services/clip_title_ground.dart';
import '../services/clip_window_refine.dart';
import '../services/groq_usage.dart';

/// Tahap deteksi satu-klik — tiap tahap punya progress 0..1 sendiri.
enum DetectProgressStage { transcribe, generateClips }

/// Progress untuk alur satu-klik (transkrip → klip → render).
@immutable
class DetectProgressUpdate {
  final DetectProgressStage stage;
  final double progress;
  final String label;

  const DetectProgressUpdate(this.stage, this.progress, this.label);
}

typedef DetectProgressCallback = void Function(DetectProgressUpdate update);
typedef DetectSegmentsCallback = void Function(List<ClipSegment> segments);

@immutable
class ClipFormState {
  final String? localPath;
  final String? secondaryLocalPath;
  final VideoSourceInfo? sourceInfo;
  final VideoSourceInfo? secondarySourceInfo;
  final ClipMode mode;
  final int clipCount;
  final List<ClipSegment> segments;
  final bool speechIntro;
  final bool includeSubtitles;
  final String groqApiKey;
  final GroqConnectionState groqConnectionState;
  final String geminiApiKey;
  final GeminiConnectionState geminiConnectionState;
  final String openrouterApiKey;
  final String pexelsApiKey;
  final String pixabayApiKey;

  /// Model Whisper Base lokal sudah terpasang (opsional, offline).
  final bool localWhisperReady;
  final String? sourceYoutubeUrl;

  /// YouTube channel / author for copied captions (`Sumber: <channel>`).
  final String? sourceChannel;
  final GroqPromptMode groqPromptMode;
  final AiOutputMode aiOutputMode;
  final TranscriptSourceLanguage sourceLanguage;
  final bool trimSilence;
  final bool stickerInsert;
  final bool sfxEnabled;
  final bool packVisualInsert;
  final ClipTitleTemplateId clipTitleTemplateId;
  final AutoClipEngine autoClipEngine;
  final String? selectedTranscriptionModel;
  final String? selectedClipModel;
  final GroqModelCatalog groqModelCatalog;
  final bool syncingGroqModels;
  final RatioOption ratio;
  final SubtitleStyle subtitleStyle;
  final bool autoDetecting;
  final bool rendering;
  final List<RenderJob> queue;
  final bool prefsLoaded;
  final Map<int, TranscriptResult> transcriptCache;
  final OverlayConfig overlay;
  final GamerLayoutConfig gamerLayout;

  /// Template tata letak di Klip utama (hanya layout, bukan subtitle).
  final ClipLayoutTemplate layoutTemplate;
  final bool restoredFromCache;
  final DateTime? lastProjectUpdatedAt;
  final List<RecentProject> recentProjects;
  final RenderQuality renderQuality;
  final SubtitleTranslateTarget subtitleTranslateTarget;
  final bool clipTitleCardEnabled;

  /// Project Defaults `titleDurationMode == full`: title tampil sepanjang clip.
  final bool clipTitleFullDuration;
  /// Adaptive title Y menjauh dari wajah.
  final bool titleFaceAvoid;
  final double clipTitleCardPosX;
  final double clipTitleCardPosY;
  final double clipTitleCardWidth;
  final bool clipCtaEnabled;
  final String clipCtaText;
  final ClipCtaStyle clipCtaStyle;
  final double clipCtaPosX;
  final double clipCtaPosY;
  final double clipCtaWidth;
  final bool hideSubtitlesDuringTitle;
  final SafeZonePlatform safeZonePlatform;
  final List<String> wordDictionary;
  final String openAiCompatibleBaseUrl;
  final String openAiCompatibleApiKey;
  final String openAiCompatibleModel;
  final bool useOpenAiCompatible;
  final ProjectKind projectKind;
  final ProjectEntryRoute projectEntryRoute;
  final AiClipDurationPreset aiClipDurationPreset;
  final BgmTrackSettings? bgmTrack;
  final bool titleIntroTts;
  final bool emphasisZoom;
  final bool brollInsert;
  final bool brollAutoFill;
  final List<BrollItem> brollItems;
  final double voiceVolume;
  final AiClipCountPreset aiClipCountPreset;
  final GroqUsageInfo? lastGroqUsage;

  /// Cache satu-klik: transkrip rentang proses (cue relatif awal rentang).
  final String? autoDetectCacheKey;
  final TranscriptResult? processWindowTranscript;
  final Duration? cachedProcessFrom;
  final Duration? cachedProcessTo;

  /// Mode AI sendiri: tunggu paste JSON setelah transcribe.
  final bool ownAiWaiting;
  final String? ownAiExportText;

  /// Sedang edit 1 short hasil render (`ClipDraft`).
  final bool clipScopedEditing;
  final String? activeDraftId;
  final List<ClipScene> scenes;

  const ClipFormState({
    this.localPath,
    this.secondaryLocalPath,
    this.sourceInfo,
    this.secondarySourceInfo,
    this.mode = ClipMode.manual,
    this.clipCount = 3,
    this.segments = const [],
    this.speechIntro = false,
    this.includeSubtitles = false,
    this.groqApiKey = '',
    this.groqConnectionState = GroqConnectionState.unknown,
    this.geminiApiKey = '',
    this.geminiConnectionState = GroqConnectionState.unknown,
    this.openrouterApiKey = '',
    this.pexelsApiKey = '',
    this.pixabayApiKey = '',
    this.localWhisperReady = false,
    this.sourceYoutubeUrl,
    this.sourceChannel,
    this.groqPromptMode = GroqPromptMode.viral,
    this.aiOutputMode = AiOutputMode.shorts,
    this.sourceLanguage = TranscriptSourceLanguage.auto,
    this.trimSilence = false,
    this.stickerInsert = false,
    this.sfxEnabled = false,
    this.packVisualInsert = false,
    this.clipTitleTemplateId = ClipTitleTemplateId.whiteCard,
    this.autoClipEngine = AutoClipEngine.classic,
    this.selectedTranscriptionModel,
    this.selectedClipModel,
    this.groqModelCatalog = const GroqModelCatalog(),
    this.syncingGroqModels = false,
    this.ratio = RatioOption.portrait916,
    this.subtitleStyle = const SubtitleStyle(
      textColor: Colors.white,
      backgroundColor: Color(0xAA000000),
      verticalOffset: kDefaultSubtitleOffset,
    ),
    this.autoDetecting = false,
    this.rendering = false,
    this.queue = const [],
    this.prefsLoaded = false,
    this.transcriptCache = const <int, TranscriptResult>{},
    this.overlay = const OverlayConfig(),
    this.gamerLayout = const GamerLayoutConfig(),
    this.layoutTemplate = ClipLayoutTemplate.none,
    this.restoredFromCache = false,
    this.lastProjectUpdatedAt,
    this.recentProjects = const [],
    this.renderQuality = RenderQuality.standard,
    this.subtitleTranslateTarget = SubtitleTranslateTarget.auto,
    this.clipTitleCardEnabled = false,
    this.clipTitleFullDuration = false,
    this.titleFaceAvoid = false,
    this.clipTitleCardPosX = 0.50,
    this.clipTitleCardPosY = 0.50,
    this.clipTitleCardWidth = 0.86,
    this.clipCtaEnabled = false,
    this.clipCtaText = '',
    this.clipCtaStyle = ClipCtaStyle.whitePill,
    this.clipCtaPosX = 0.50,
    this.clipCtaPosY = 0.82,
    this.clipCtaWidth = 0.86,
    this.hideSubtitlesDuringTitle = true,
    this.safeZonePlatform = SafeZonePlatform.tiktok,
    this.wordDictionary = const [],
    this.openAiCompatibleBaseUrl = 'https://openrouter.ai/api/v1',
    this.openAiCompatibleApiKey = '',
    this.openAiCompatibleModel = '',
    this.useOpenAiCompatible = false,
    this.projectKind = ProjectKind.clip,
    this.projectEntryRoute = ProjectEntryRoute.detail,
    this.aiClipDurationPreset = AiClipDurationPreset.sixtyToTwoMinutes,
    this.bgmTrack,
    this.titleIntroTts = false,
    this.emphasisZoom = false,
    this.brollInsert = false,
    this.brollAutoFill = false,
    this.brollItems = const [],
    this.voiceVolume = 1.0,
    this.aiClipCountPreset = AiClipCountPreset.auto,
    this.lastGroqUsage,
    this.autoDetectCacheKey,
    this.processWindowTranscript,
    this.cachedProcessFrom,
    this.cachedProcessTo,
    this.ownAiWaiting = false,
    this.ownAiExportText,
    this.clipScopedEditing = false,
    this.activeDraftId,
    this.scenes = const [],
  });

  bool get hasAnyAiKey =>
      KlippodAi.instance.enabled ||
      groqApiKey.trim().isNotEmpty ||
      geminiApiKey.trim().isNotEmpty ||
      openrouterApiKey.trim().isNotEmpty ||
      (useOpenAiCompatible && openAiCompatibleApiKey.trim().isNotEmpty) ||
      localWhisperReady;

  /// Ada minimal satu key stok (Pexels atau Pixabay) untuk B-roll.
  bool get hasStockApiKey =>
      pexelsApiKey.trim().isNotEmpty || pixabayApiKey.trim().isNotEmpty;

  /// Template seperti Podcast Side mengunci style caption.
  bool get captionStyleLocked =>
      layoutTemplate.isVideoPreset || clipLayoutTemplateSpec(layoutTemplate).lockCaptionStyle;

  ClipFormState copyWith({
    Object? localPath = _clipFormNoChange,
    Object? secondaryLocalPath = _clipFormNoChange,
    Object? sourceInfo = _clipFormNoChange,
    Object? secondarySourceInfo = _clipFormNoChange,
    ClipMode? mode,
    int? clipCount,
    List<ClipSegment>? segments,
    bool? speechIntro,
    bool? includeSubtitles,
    String? groqApiKey,
    GroqConnectionState? groqConnectionState,
    String? geminiApiKey,
    GeminiConnectionState? geminiConnectionState,
    String? openrouterApiKey,
    String? pexelsApiKey,
    String? pixabayApiKey,
    bool? localWhisperReady,
    Object? sourceYoutubeUrl = _clipFormNoChange,
    Object? sourceChannel = _clipFormNoChange,
    GroqPromptMode? groqPromptMode,
    AiOutputMode? aiOutputMode,
    TranscriptSourceLanguage? sourceLanguage,
    bool? trimSilence,
    bool? stickerInsert,
    bool? sfxEnabled,
    bool? packVisualInsert,
    ClipTitleTemplateId? clipTitleTemplateId,
    AutoClipEngine? autoClipEngine,
    Object? selectedTranscriptionModel = _clipFormNoChange,
    Object? selectedClipModel = _clipFormNoChange,
    GroqModelCatalog? groqModelCatalog,
    bool? syncingGroqModels,
    RatioOption? ratio,
    SubtitleStyle? subtitleStyle,
    bool? autoDetecting,
    bool? rendering,
    List<RenderJob>? queue,
    bool? prefsLoaded,
    Map<int, TranscriptResult>? transcriptCache,
    OverlayConfig? overlay,
    GamerLayoutConfig? gamerLayout,
    ClipLayoutTemplate? layoutTemplate,
    bool? restoredFromCache,
    Object? lastProjectUpdatedAt = _clipFormNoChange,
    List<RecentProject>? recentProjects,
    RenderQuality? renderQuality,
    SubtitleTranslateTarget? subtitleTranslateTarget,
    bool? clipTitleCardEnabled,
    bool? clipTitleFullDuration,
    bool? titleFaceAvoid,
    double? clipTitleCardPosX,
    double? clipTitleCardPosY,
    double? clipTitleCardWidth,
    bool? clipCtaEnabled,
    String? clipCtaText,
    ClipCtaStyle? clipCtaStyle,
    double? clipCtaPosX,
    double? clipCtaPosY,
    double? clipCtaWidth,
    bool? hideSubtitlesDuringTitle,
    SafeZonePlatform? safeZonePlatform,
    List<String>? wordDictionary,
    String? openAiCompatibleBaseUrl,
    String? openAiCompatibleApiKey,
    String? openAiCompatibleModel,
    bool? useOpenAiCompatible,
    ProjectKind? projectKind,
    ProjectEntryRoute? projectEntryRoute,
    AiClipDurationPreset? aiClipDurationPreset,
    Object? bgmTrack = _clipFormNoChange,
    bool? titleIntroTts,
    bool? emphasisZoom,
    bool? brollInsert,
    bool? brollAutoFill,
    List<BrollItem>? brollItems,
    double? voiceVolume,
    AiClipCountPreset? aiClipCountPreset,
    Object? lastGroqUsage = _clipFormNoChange,
    Object? autoDetectCacheKey = _clipFormNoChange,
    Object? processWindowTranscript = _clipFormNoChange,
    Object? cachedProcessFrom = _clipFormNoChange,
    Object? cachedProcessTo = _clipFormNoChange,
    bool? ownAiWaiting,
    Object? ownAiExportText = _clipFormNoChange,
    bool? clipScopedEditing,
    Object? activeDraftId = _clipFormNoChange,
    List<ClipScene>? scenes,
  }) {
    return ClipFormState(
      localPath: identical(localPath, _clipFormNoChange)
          ? this.localPath
          : localPath as String?,
      secondaryLocalPath: identical(secondaryLocalPath, _clipFormNoChange)
          ? this.secondaryLocalPath
          : secondaryLocalPath as String?,
      sourceInfo: identical(sourceInfo, _clipFormNoChange)
          ? this.sourceInfo
          : sourceInfo as VideoSourceInfo?,
      secondarySourceInfo: identical(secondarySourceInfo, _clipFormNoChange)
          ? this.secondarySourceInfo
          : secondarySourceInfo as VideoSourceInfo?,
      mode: mode ?? this.mode,
      clipCount: clipCount ?? this.clipCount,
      segments: segments ?? this.segments,
      speechIntro: speechIntro ?? this.speechIntro,
      includeSubtitles: includeSubtitles ?? this.includeSubtitles,
      groqApiKey: groqApiKey ?? this.groqApiKey,
      groqConnectionState: groqConnectionState ?? this.groqConnectionState,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
      geminiConnectionState:
          geminiConnectionState ?? this.geminiConnectionState,
      openrouterApiKey: openrouterApiKey ?? this.openrouterApiKey,
      pexelsApiKey: pexelsApiKey ?? this.pexelsApiKey,
      pixabayApiKey: pixabayApiKey ?? this.pixabayApiKey,
      localWhisperReady: localWhisperReady ?? this.localWhisperReady,
      sourceYoutubeUrl: identical(sourceYoutubeUrl, _clipFormNoChange)
          ? this.sourceYoutubeUrl
          : sourceYoutubeUrl as String?,
      sourceChannel: identical(sourceChannel, _clipFormNoChange)
          ? this.sourceChannel
          : sourceChannel as String?,
      groqPromptMode: groqPromptMode ?? this.groqPromptMode,
      aiOutputMode: aiOutputMode ?? this.aiOutputMode,
      sourceLanguage: sourceLanguage ?? this.sourceLanguage,
      trimSilence: trimSilence ?? this.trimSilence,
      stickerInsert: stickerInsert ?? this.stickerInsert,
      sfxEnabled: sfxEnabled ?? this.sfxEnabled,
      packVisualInsert: packVisualInsert ?? this.packVisualInsert,
      clipTitleTemplateId: clipTitleTemplateId ?? this.clipTitleTemplateId,
      autoClipEngine: autoClipEngine ?? this.autoClipEngine,
      selectedTranscriptionModel:
          identical(selectedTranscriptionModel, _clipFormNoChange)
          ? this.selectedTranscriptionModel
          : selectedTranscriptionModel as String?,
      selectedClipModel: identical(selectedClipModel, _clipFormNoChange)
          ? this.selectedClipModel
          : selectedClipModel as String?,
      groqModelCatalog: groqModelCatalog ?? this.groqModelCatalog,
      syncingGroqModels: syncingGroqModels ?? this.syncingGroqModels,
      ratio: ratio ?? this.ratio,
      subtitleStyle: subtitleStyle ?? this.subtitleStyle,
      autoDetecting: autoDetecting ?? this.autoDetecting,
      rendering: rendering ?? this.rendering,
      queue: queue ?? this.queue,
      prefsLoaded: prefsLoaded ?? this.prefsLoaded,
      transcriptCache: transcriptCache ?? this.transcriptCache,
      overlay: overlay ?? this.overlay,
      gamerLayout: gamerLayout ?? this.gamerLayout,
      layoutTemplate: layoutTemplate ?? this.layoutTemplate,
      restoredFromCache: restoredFromCache ?? this.restoredFromCache,
      lastProjectUpdatedAt: identical(lastProjectUpdatedAt, _clipFormNoChange)
          ? this.lastProjectUpdatedAt
          : lastProjectUpdatedAt as DateTime?,
      recentProjects: recentProjects ?? this.recentProjects,
      renderQuality: renderQuality ?? this.renderQuality,
      subtitleTranslateTarget:
          subtitleTranslateTarget ?? this.subtitleTranslateTarget,
      clipTitleCardEnabled: clipTitleCardEnabled ?? this.clipTitleCardEnabled,
      clipTitleFullDuration:
          clipTitleFullDuration ?? this.clipTitleFullDuration,
      titleFaceAvoid: titleFaceAvoid ?? this.titleFaceAvoid,
      clipTitleCardPosX: clipTitleCardPosX ?? this.clipTitleCardPosX,
      clipTitleCardPosY: clipTitleCardPosY ?? this.clipTitleCardPosY,
      clipTitleCardWidth: clipTitleCardWidth ?? this.clipTitleCardWidth,
      clipCtaEnabled: clipCtaEnabled ?? this.clipCtaEnabled,
      clipCtaText: clipCtaText ?? this.clipCtaText,
      clipCtaStyle: clipCtaStyle ?? this.clipCtaStyle,
      clipCtaPosX: clipCtaPosX ?? this.clipCtaPosX,
      clipCtaPosY: clipCtaPosY ?? this.clipCtaPosY,
      clipCtaWidth: clipCtaWidth ?? this.clipCtaWidth,
      hideSubtitlesDuringTitle:
          hideSubtitlesDuringTitle ?? this.hideSubtitlesDuringTitle,
      safeZonePlatform: safeZonePlatform ?? this.safeZonePlatform,
      wordDictionary: wordDictionary ?? this.wordDictionary,
      openAiCompatibleBaseUrl:
          openAiCompatibleBaseUrl ?? this.openAiCompatibleBaseUrl,
      openAiCompatibleApiKey:
          openAiCompatibleApiKey ?? this.openAiCompatibleApiKey,
      openAiCompatibleModel:
          openAiCompatibleModel ?? this.openAiCompatibleModel,
      useOpenAiCompatible: useOpenAiCompatible ?? this.useOpenAiCompatible,
      projectKind: projectKind ?? this.projectKind,
      projectEntryRoute: projectEntryRoute ?? this.projectEntryRoute,
      aiClipDurationPreset: aiClipDurationPreset ?? this.aiClipDurationPreset,
      bgmTrack: identical(bgmTrack, _clipFormNoChange)
          ? this.bgmTrack
          : bgmTrack as BgmTrackSettings?,
      titleIntroTts: titleIntroTts ?? this.titleIntroTts,
      emphasisZoom: emphasisZoom ?? this.emphasisZoom,
      brollInsert: brollInsert ?? this.brollInsert,
      brollAutoFill: brollAutoFill ?? this.brollAutoFill,
      brollItems: brollItems ?? this.brollItems,
      voiceVolume: voiceVolume ?? this.voiceVolume,
      aiClipCountPreset: aiClipCountPreset ?? this.aiClipCountPreset,
      lastGroqUsage: identical(lastGroqUsage, _clipFormNoChange)
          ? this.lastGroqUsage
          : lastGroqUsage as GroqUsageInfo?,
      autoDetectCacheKey: identical(autoDetectCacheKey, _clipFormNoChange)
          ? this.autoDetectCacheKey
          : autoDetectCacheKey as String?,
      processWindowTranscript:
          identical(processWindowTranscript, _clipFormNoChange)
          ? this.processWindowTranscript
          : processWindowTranscript as TranscriptResult?,
      cachedProcessFrom: identical(cachedProcessFrom, _clipFormNoChange)
          ? this.cachedProcessFrom
          : cachedProcessFrom as Duration?,
      cachedProcessTo: identical(cachedProcessTo, _clipFormNoChange)
          ? this.cachedProcessTo
          : cachedProcessTo as Duration?,
      ownAiWaiting: ownAiWaiting ?? this.ownAiWaiting,
      ownAiExportText: identical(ownAiExportText, _clipFormNoChange)
          ? this.ownAiExportText
          : ownAiExportText as String?,
      clipScopedEditing: clipScopedEditing ?? this.clipScopedEditing,
      activeDraftId: identical(activeDraftId, _clipFormNoChange)
          ? this.activeDraftId
          : activeDraftId as String?,
      scenes: scenes ?? this.scenes,
    );
  }
}

const Object _clipFormNoChange = Object();

class _RetainedTimelinePiece {
  final Duration oldStart;
  final Duration oldEnd;
  final Duration newStart;

  const _RetainedTimelinePiece(this.oldStart, this.oldEnd, this.newStart);

  Duration map(Duration oldTime) => newStart + (oldTime - oldStart);
}

class _DetectCancelled implements Exception {
  const _DetectCancelled();
}

String? _videoExportTitle(ClipFormState state) {
  final path = state.localPath;
  if (path != null && path.isNotEmpty) {
    return path.split(RegExp(r'[\\/]')).last;
  }
  return state.sourceYoutubeUrl;
}

class ClipFormNotifier extends StateNotifier<ClipFormState> {
  final PrefsService _prefs;
  final ClipDraftStore _draftStore = ClipDraftStore();
  bool _skipCurrentRender = false;
  bool _detectCancelled = false;
  Completer<void>? _renderAbortCompleter;

  /// Backup project sebelum masuk mode edit 1 short.
  ClipFormState? _preDraftBackup;

  /// Setelah true, `_loadPrefs` tidak boleh menimpa field proyek (broll, dll).
  bool _projectHydrated = false;
  int _persistGeneration = 0;
  late final Future<void> _prefsReady;
  final ProjectDefaultsStore _defaultsStore = ProjectDefaultsStore();

  /// Project Defaults terakhir yang disimpan user (null = belum pernah).
  ProjectDefaults? _cachedDefaults;
  bool _captionsOff = false;

  ClipFormNotifier(this._prefs) : super(const ClipFormState()) {
    _ensureSegments(state.clipCount);
    _prefsReady = _loadPrefs();
    KlippodAi.instance.addListener(_creditChanged);
  }
  void _creditChanged(){if(mounted)state=state.copyWith();}
  @override void dispose(){
    KlippodAi.instance.removeListener(_creditChanged);
    super.dispose();
  }

  String _keepKey(String? saved, String current) {
    if (current.trim().isNotEmpty) return current;
    return saved ?? '';
  }

  Future<void> _loadPrefs() async {
    final saved = await _prefs.load();
    final savedQueue = await _prefs.loadQueue(localPath: saved.localPath);
    final dict = await _prefs.loadWordDictionary();
    final openAi = await _prefs.loadOpenAiCompatible();
    _cachedDefaults = await _defaultsStore.loadSaved();
    _captionsOff = saved.includeSubtitles == false;
    if (!mounted) return;
    state = state.copyWith(
      wordDictionary: dict.isNotEmpty ? dict : state.wordDictionary,
      openAiCompatibleBaseUrl: openAi.baseUrl,
      openAiCompatibleApiKey: openAi.apiKey,
      openAiCompatibleModel: openAi.model,
      useOpenAiCompatible: openAi.enabled,
    );
    // Race: user sudah buka/restore/edit proyek sementara load masih jalan.
    // Jangan timpa brollItems / segments / path yang sudah dihidrasi.
    if (_projectHydrated) {
      state = state.copyWith(
        groqApiKey: _keepKey(saved.groqApiKey, state.groqApiKey),
        groqConnectionState:
            saved.groqConnectionState ?? state.groqConnectionState,
        geminiApiKey: _keepKey(saved.geminiApiKey, state.geminiApiKey),
        geminiConnectionState:
            saved.geminiConnectionState ?? state.geminiConnectionState,
        openrouterApiKey: _keepKey(
          saved.openrouterApiKey,
          state.openrouterApiKey,
        ),
        pexelsApiKey: saved.pexelsApiKey ?? state.pexelsApiKey,
        pixabayApiKey: saved.pixabayApiKey ?? state.pixabayApiKey,
        recentProjects: saved.recentProjects.isNotEmpty
            ? saved.recentProjects
            : state.recentProjects,
        prefsLoaded: true,
      );
      return;
    }
    _projectHydrated = true;
    final restoredSegments = saved.segments;
    final restoredPexelsKey = saved.pexelsApiKey ?? state.pexelsApiKey;
    final restoredPixabayKey = saved.pixabayApiKey ?? state.pixabayApiKey;
    final hasStock =
        restoredPexelsKey.trim().isNotEmpty ||
        restoredPixabayKey.trim().isNotEmpty;
    state = state.copyWith(
      localPath: saved.localPath,
      secondaryLocalPath: saved.secondaryLocalPath,
      sourceInfo: saved.sourceInfo,
      secondarySourceInfo: saved.secondarySourceInfo,
      mode: saved.mode ?? state.mode,
      clipCount: saved.clipCount ?? state.clipCount,
      segments: restoredSegments ?? state.segments,
      groqApiKey: _keepKey(saved.groqApiKey, state.groqApiKey),
      groqConnectionState:
          saved.groqConnectionState ?? state.groqConnectionState,
      geminiApiKey: _keepKey(saved.geminiApiKey, state.geminiApiKey),
      geminiConnectionState:
          saved.geminiConnectionState ?? state.geminiConnectionState,
      openrouterApiKey: _keepKey(
        saved.openrouterApiKey,
        state.openrouterApiKey,
      ),
      pexelsApiKey: restoredPexelsKey,
      pixabayApiKey: restoredPixabayKey,
      sourceYoutubeUrl: saved.sourceYoutubeUrl ?? state.sourceYoutubeUrl,
      sourceChannel: saved.sourceChannel ?? state.sourceChannel,
      groqPromptMode: GroqPromptMode.balanced,
      autoClipEngine: AutoClipEngine.classic,
      selectedTranscriptionModel: GroqService.defaultTranscriptionModel,
      selectedClipModel: GroqService.normalizeClipModelId(
        saved.selectedClipModel ?? GroqService.defaultClipPlanningModel,
      ),
      groqModelCatalog: GroqService.defaultModelCatalog(),
      ratio: saved.ratio ?? state.ratio,
      subtitleStyle: saved.subtitleStyle ?? state.subtitleStyle,
      renderQuality: saved.renderQuality ?? state.renderQuality,
      clipTitleFullDuration:
          saved.clipTitleFullDuration ?? state.clipTitleFullDuration,
      aiClipDurationPreset:
          saved.aiClipDurationPreset ?? state.aiClipDurationPreset,
      subtitleTranslateTarget:
          saved.subtitleTranslateTarget ?? state.subtitleTranslateTarget,
      includeSubtitles: saved.includeSubtitles ?? state.includeSubtitles,
      overlay: saved.overlay ?? state.overlay,
      gamerLayout: saved.gamerLayout ?? state.gamerLayout,
      layoutTemplate: saved.layoutTemplate ?? state.layoutTemplate,
      clipTitleCardEnabled:
          saved.clipTitleCardEnabled ?? state.clipTitleCardEnabled,
      clipTitleCardPosX: saved.clipTitleCardPosX ?? state.clipTitleCardPosX,
      clipTitleCardPosY: saved.clipTitleCardPosY ?? state.clipTitleCardPosY,
      clipTitleCardWidth: saved.clipTitleCardWidth ?? state.clipTitleCardWidth,
      bgmTrack: saved.bgmTrack,
      titleIntroTts: saved.titleIntroTts ?? state.titleIntroTts,
      emphasisZoom: saved.emphasisZoom ?? state.emphasisZoom,
      brollInsert: hasStock ? (saved.brollInsert ?? state.brollInsert) : false,
      brollAutoFill: hasStock
          ? (saved.brollAutoFill ?? saved.brollInsert ?? state.brollAutoFill)
          : false,
      brollItems: saved.brollItems ?? state.brollItems,
      voiceVolume: saved.voiceVolume ?? state.voiceVolume,
      aiOutputMode: saved.aiOutputMode ?? state.aiOutputMode,
      sourceLanguage: saved.sourceLanguage ?? state.sourceLanguage,
      trimSilence: saved.trimSilence ?? state.trimSilence,
      stickerInsert: saved.stickerInsert ?? state.stickerInsert,
      sfxEnabled: saved.sfxEnabled ?? state.sfxEnabled,
      packVisualInsert: saved.packVisualInsert ?? state.packVisualInsert,
      clipTitleTemplateId:
          saved.clipTitleTemplateId ?? state.clipTitleTemplateId,
      projectKind: saved.projectKind ?? state.projectKind,
      projectEntryRoute: saved.projectEntryRoute ?? state.projectEntryRoute,
      queue: savedQueue,
      prefsLoaded: true,
      restoredFromCache: saved.localPath != null,
      lastProjectUpdatedAt: saved.projectUpdatedAt,
      recentProjects: saved.recentProjects,
    );
    state = _sanitizeProjectState(state);
    _ensureSegments(state.clipCount);
    _recoverInterruptedRenders();
    unawaited(refreshLocalWhisperStatus());
    // Tidak ada proyek yang dipulihkan → pakai Project Defaults (kalau ada).
    if (saved.localPath == null && _cachedDefaults != null) {
      _applyDefaultsToState(_cachedDefaults!);
    }
  }

  /// Kalau HP kill app di tengah FFmpeg, job bisa stuck `processing` tanpa pesan.
  void _recoverInterruptedRenders() {
    var changed = false;
    final next = state.queue.map((job) {
      if (job.status != RenderStatus.processing) return job;
      changed = true;
      return job.copyWith(
        status: RenderStatus.failed,
        progress: 0,
        errorMessage:
            'Render terhenti karena HP menutup app (biasanya RAM penuh / proses berat). '
            'Ini bukan fitur yang dimatikan: coba lagi setelah menutup aplikasi lain. '
            'Kalau pakai subtitle + backsound, pastikan file musik masih ada.',
      );
    }).toList();
    if (!changed) return;
    state = state.copyWith(queue: next, rendering: false);
    _persistQueue();
  }

  Future<void> refreshLocalWhisperStatus() async {
    try {
      final ready = await LocalWhisperService.isModelInstalled();
      if (!mounted) return;
      if (state.localWhisperReady != ready) {
        state = state.copyWith(localWhisperReady: ready);
      }
    } catch (_) {}
  }

  ClipFormState _sanitizeProjectState(ClipFormState s) {
    var layout = s.gamerLayout;
    if (s.projectKind != ProjectKind.dualSplit &&
        layout.mode == LayoutMode.dualSplit) {
      layout = const GamerLayoutConfig();
    }
    if (s.projectKind == ProjectKind.template &&
        layout.mode != LayoutMode.standard) {
      layout = const GamerLayoutConfig();
    }
    final keepSecondary =
        s.projectKind == ProjectKind.dualSplit ||
        layout.mode == LayoutMode.columnSplit ||
        s.layoutTemplate == ClipLayoutTemplate.duet_column;
    if (!keepSecondary &&
        (s.secondaryLocalPath != null || s.secondarySourceInfo != null)) {
      return s.copyWith(
        gamerLayout: layout,
        secondaryLocalPath: null,
        secondarySourceInfo: null,
      );
    }
    if (layout != s.gamerLayout) {
      return s.copyWith(gamerLayout: layout);
    }
    return s;
  }

  void prepareForNormalClip() {
    _projectHydrated = true;
    ++_persistGeneration;
    state = _freshProjectState().copyWith(
      projectKind: ProjectKind.clip,
      projectEntryRoute: ProjectEntryRoute.detail,
      gamerLayout: const GamerLayoutConfig(),
      layoutTemplate: ClipLayoutTemplate.none,
      secondaryLocalPath: null,
      secondarySourceInfo: null,
      segments: const [],
      clipCount: 0,
      brollItems: const [],
    );
    // Proyek baru → mulai dari Project Defaults (seperti desktop).
    final defaults = _cachedDefaults;
    if (defaults != null) _applyDefaultsToState(defaults);
  }

  void prepareForDualSplitSession() {
    _projectHydrated = true;
    ++_persistGeneration;
    state = _freshProjectState().copyWith(
      projectKind: ProjectKind.dualSplit,
      gamerLayout: const GamerLayoutConfig(mode: LayoutMode.dualSplit),
      localPath: null,
      sourceInfo: null,
      secondaryLocalPath: null,
      secondarySourceInfo: null,
      brollItems: const [],
    );
  }

  void markTemplateProject() {
    state = state.copyWith(
      projectKind: ProjectKind.template,
      gamerLayout: const GamerLayoutConfig(),
      layoutTemplate: ClipLayoutTemplate.none,
      secondaryLocalPath: null,
      secondarySourceInfo: null,
    );
  }

  void setProjectKind(ProjectKind kind) {
    state = state.copyWith(projectKind: kind);
    _persistProject();
  }

  void setProjectEntryRoute(ProjectEntryRoute route) {
    final localPath = state.localPath;
    List<RecentProject> nextRecent = state.recentProjects;
    if (localPath != null && localPath.isNotEmpty) {
      final projectId = localPath.toLowerCase();
      nextRecent = [
        for (final item in state.recentProjects)
          if (item.id == projectId) item.copyWith(entryRoute: route) else item,
      ];
    }
    state = state.copyWith(
      projectEntryRoute: route,
      recentProjects: nextRecent,
    );
    _persistProject();
  }

  ClipFormState _freshProjectState() => ClipFormState(
    groqApiKey: state.groqApiKey,
    groqConnectionState: state.groqConnectionState,
    geminiApiKey: state.geminiApiKey,
    geminiConnectionState: state.geminiConnectionState,
    openrouterApiKey: state.openrouterApiKey,
    pexelsApiKey: state.pexelsApiKey,
    pixabayApiKey: state.pixabayApiKey,
    localWhisperReady: state.localWhisperReady,
    groqPromptMode: state.groqPromptMode,
    autoClipEngine: state.autoClipEngine,
    selectedTranscriptionModel: state.selectedTranscriptionModel,
    selectedClipModel: state.selectedClipModel,
    groqModelCatalog: state.groqModelCatalog,
    prefsLoaded: state.prefsLoaded,
    recentProjects: state.recentProjects,
  );

  /// Restore this source's snapshot, falling back only to its own legacy cache.
  Future<bool> restoreCachedProjectForPath(
    String path,
    VideoSourceInfo info, {
    ProjectEntryRoute? entryRoute,
    ProjectKind? kind,
    RatioOption? fallbackRatio,
  }) async {
    _projectHydrated = true;
    ++_persistGeneration;
    await _prefsReady;
    if (!mounted) return false;
    final saved = await _prefs.load(projectPath: path);
    final savedQueue = await _prefs.loadQueue(localPath: path);
    if (!mounted) return false;
    state = _freshProjectState();
    final defaults = _cachedDefaults;
    if (defaults != null) {
      _applyDefaultsToState(defaults, persistPreferences: false);
    }
    if (saved.localPath != path) {
      state = state.copyWith(
        localPath: path,
        sourceInfo: info,
        projectKind: kind,
        projectEntryRoute: entryRoute,
        ratio: fallbackRatio,
      );
      _ensureSegments(state.clipCount);
      return false;
    }
    _captionsOff=saved.includeSubtitles==false;
    state = state.copyWith(
      localPath: path,
      sourceInfo: info,
      secondaryLocalPath: saved.secondaryLocalPath,
      secondarySourceInfo: saved.secondarySourceInfo,
      mode: saved.mode ?? state.mode,
      clipCount: saved.clipCount ?? state.clipCount,
      segments: saved.segments ?? state.segments,
      overlay: saved.overlay ?? state.overlay,
      gamerLayout: saved.gamerLayout ?? state.gamerLayout,
      layoutTemplate: saved.layoutTemplate ?? state.layoutTemplate,
      clipTitleCardEnabled:
          saved.clipTitleCardEnabled ?? state.clipTitleCardEnabled,
      clipTitleCardPosX: saved.clipTitleCardPosX ?? state.clipTitleCardPosX,
      clipTitleCardPosY: saved.clipTitleCardPosY ?? state.clipTitleCardPosY,
      clipTitleCardWidth: saved.clipTitleCardWidth ?? state.clipTitleCardWidth,
      bgmTrack: saved.bgmTrack,
      titleIntroTts: saved.titleIntroTts ?? state.titleIntroTts,
      emphasisZoom: saved.emphasisZoom ?? state.emphasisZoom,
      brollInsert: saved.brollInsert ?? state.brollInsert,
      brollAutoFill: saved.brollAutoFill ?? state.brollAutoFill,
      brollItems: saved.brollItems ?? state.brollItems,
      voiceVolume: saved.voiceVolume ?? state.voiceVolume,
      projectKind: saved.projectKind ?? state.projectKind,
      projectEntryRoute:
          entryRoute ?? saved.projectEntryRoute ?? state.projectEntryRoute,
      ratio: saved.ratio ?? state.ratio,
      subtitleStyle: saved.subtitleStyle ?? state.subtitleStyle,
      includeSubtitles: saved.includeSubtitles ?? state.includeSubtitles,
      renderQuality: saved.renderQuality ?? state.renderQuality,
      clipTitleFullDuration:
          saved.clipTitleFullDuration ?? state.clipTitleFullDuration,
      aiClipDurationPreset:
          saved.aiClipDurationPreset ?? state.aiClipDurationPreset,
      subtitleTranslateTarget:
          saved.subtitleTranslateTarget ?? state.subtitleTranslateTarget,
      aiClipCountPreset: saved.aiClipCountPreset ?? state.aiClipCountPreset,
      aiOutputMode: saved.aiOutputMode ?? state.aiOutputMode,
      sourceLanguage: saved.sourceLanguage ?? state.sourceLanguage,
      trimSilence: saved.trimSilence ?? state.trimSilence,
      stickerInsert: saved.stickerInsert ?? state.stickerInsert,
      sfxEnabled: saved.sfxEnabled ?? state.sfxEnabled,
      packVisualInsert: saved.packVisualInsert ?? state.packVisualInsert,
      clipTitleTemplateId:
          saved.clipTitleTemplateId ?? state.clipTitleTemplateId,
      sourceYoutubeUrl: saved.sourceYoutubeUrl,
      sourceChannel: saved.sourceChannel,
      queue: savedQueue,
      restoredFromCache: true,
      lastProjectUpdatedAt: saved.projectUpdatedAt,
    );
    state = _sanitizeProjectState(state);
    _ensureSegments(state.clipCount);
    _recoverInterruptedRenders();
    _persistProject();
    return true;
  }

  void setLocalFile(File file, VideoSourceInfo info) {
    _invalidateAutoDetectCache();
    _projectHydrated = true;
    final samePath = state.localPath == file.path;
    state = state.copyWith(
      localPath: file.path,
      sourceInfo: info,
      overlay: state.overlay, // keep overlay as-is
      // Jangan hapus B-roll kalau file sumbernya sama (re-probe / reopen).
      brollItems: samePath ? state.brollItems : const [],
      restoredFromCache: samePath ? state.restoredFromCache : false,
    );
    _persistProject();
  }

  void setSecondaryLocalFile(File file, VideoSourceInfo info) {
    state = state.copyWith(
      secondaryLocalPath: file.path,
      secondarySourceInfo: info,
    );
    _persistProject();
  }

  void clearSecondaryLocalFile() {
    state = state.copyWith(secondaryLocalPath: null, secondarySourceInfo: null);
    _persistProject();
  }

  void setMode(ClipMode mode) {
    // Ganti mode → jangan bawa cache detect / anggap klip manual = hasil AI.
    state = state.copyWith(mode: mode, autoDetectCacheKey: null);
    _persistProject();
  }

  void setClipCount(int count) {
    _ensureSegments(count);
    state = state.copyWith(clipCount: count);
    _persistProject();
  }

  void replaceSegments(List<ClipSegment> segments) {
    final normalized = List<ClipSegment>.generate(
      segments.length,
      (index) => segments[index].copyWith(index: index),
    );
    state = state.copyWith(clipCount: normalized.length, segments: normalized);
    _persistProject();
  }

  void updateSegment(
    int index, {
    Duration? start,
    Duration? end,
    Duration? secondaryStart,
    bool? enabled,
    String? caption,
  }) {
    final updated = List<ClipSegment>.from(state.segments);
    if (index < 0 || index >= updated.length) return;
    var old = updated[index];
    var newStart = start ?? old.start;
    var newEnd = end ?? old.end;
    if (newStart != null && newEnd != null) {
      // Aturan 1: Pastikan durasi tidak negatif
      if (newEnd < newStart) {
        newEnd = newStart;
      }

      // Aturan 2: Durasi minimal 1 detik
      if (newEnd.inMilliseconds <= newStart.inMilliseconds) {
        newEnd = newStart + const Duration(seconds: 1);
      }

      // Aturan 3: Durasi maksimal selaras preset AI (3 menit)
      final maxClip = const Duration(minutes: 3);
      final maxEndFromStart = newStart + maxClip;
      if (newEnd > maxEndFromStart) {
        newEnd = maxEndFromStart;
      }

      // Aturan 4: Jangan melebihi durasi total video
      if (state.sourceInfo != null && newEnd > state.sourceInfo!.duration) {
        newEnd = state.sourceInfo!.duration;
        // Setelah di-cap, pastikan lagi start tidak membuat durasi negatif
        if (newStart > newEnd) {
          newStart = newEnd;
        }
      }
    }
    var newSecondaryStart = secondaryStart ?? old.secondaryStart;
    if (newSecondaryStart != null) {
      if (newSecondaryStart.isNegative) {
        newSecondaryStart = Duration.zero;
      }
      final secondaryDuration = state.secondarySourceInfo?.duration;
      if (secondaryDuration != null && newSecondaryStart > secondaryDuration) {
        newSecondaryStart = secondaryDuration;
      }
    }
    updated[index] = old.copyWith(
      start: newStart,
      end: newEnd,
      secondaryStart: newSecondaryStart,
      enabled: enabled ?? old.enabled,
      caption: caption ?? old.caption,
    );
    state = state.copyWith(segments: updated);
    _persistProject();
  }

  void toggleSubtitles(bool value) {
    _captionsOff = !value;
    state = state.copyWith(includeSubtitles: value);
    _prefs.saveIncludeSubtitles(value);
    _persistProject();
  }

  void applySubtitlePreset(String presetId) {
    if (state.captionStyleLocked) return;
    final preset = subtitlePresetById(presetId).style;
    setSubtitleStyle(
      preset.copyWith(
        verticalOffset: normalizeSubtitleOffset(
          subtitleOffsetForPreset(preset.positionPreset),
        ),
      ),
    );
  }

  void setSubtitlePositionPreset(SubtitlePositionPreset preset) {
    if (state.captionStyleLocked) return;
    setSubtitleStyle(
      state.subtitleStyle.copyWith(
        positionPreset: preset,
        verticalOffset: subtitleOffsetForPreset(preset),
      ),
    );
  }

  void setSubtitleTranslateTarget(SubtitleTranslateTarget target) {
    if (target != state.subtitleTranslateTarget) {
      _invalidateAutoDetectCache();
    }
    state = state.copyWith(subtitleTranslateTarget: target);
  }

  void setClipTitleCardEnabled(bool enabled) {
    state = state.copyWith(
      clipTitleCardEnabled: enabled,
      titleIntroTts: enabled ? state.titleIntroTts : false,
      // Default layout: kotak besar di tengah (bukan atas).
      clipTitleCardPosX: enabled ? 0.50 : state.clipTitleCardPosX,
      clipTitleCardPosY: enabled ? 0.50 : state.clipTitleCardPosY,
      clipTitleCardWidth: enabled
          ? math.max(state.clipTitleCardWidth, 0.86)
          : state.clipTitleCardWidth,
    );
    _persistProject();
  }

  void setAiClipDurationPreset(AiClipDurationPreset preset) {
    if (preset != state.aiClipDurationPreset) {
      _invalidateAutoDetectCache();
    }
    state = state.copyWith(aiClipDurationPreset: preset);
  }

  void _invalidateAutoDetectCache() {
    state = state.copyWith(
      autoDetectCacheKey: null,
      processWindowTranscript: null,
      cachedProcessFrom: null,
      cachedProcessTo: null,
      transcriptCache: const {},
    );
  }

  String _buildAutoDetectCacheKey(
    Duration? processFrom,
    Duration? processTo, {
    List<(Duration, Duration)>? manualRanges,
  }) {
    final path = state.localPath ?? '';
    final multiKey = manualRanges == null || manualRanges.length <= 1
        ? ''
        : '|mr:${manualRanges.map((w) => '${w.$1.inMilliseconds}-${w.$2.inMilliseconds}').join(',')}';
    return '$path|${KlippodAi.instance.enabled}|${processFrom?.inMilliseconds ?? 0}'
        '|${processTo?.inMilliseconds ?? 0}$multiKey'
        '|${state.subtitleTranslateTarget.name}'
        '|${state.aiClipDurationPreset.name}'
        '|${state.groqPromptMode.name}'
        '|${state.aiOutputMode.name}'
        '|${state.sourceLanguage.name}'
        '|${state.autoClipEngine.name}';
  }

  List<ClipSegment> _validAutoSegments(List<ClipSegment> segments) => segments
      .where((s) => s.start != null && s.end != null && s.end! > s.start!)
      .toList();

  Map<int, TranscriptResult> _buildPerSegmentTranscriptCache(
    TranscriptResult windowTranscript,
    List<ClipSegment> segments,
    Duration processFrom,
  ) {
    final out = <int, TranscriptResult>{};
    for (final seg in segments) {
      final cues = _extractCuesFromProcessWindow(
        windowTranscript,
        seg,
        processFrom,
      );
      if (cues.isEmpty) continue;
      out[seg.index] = TranscriptResult(
        text: cues.map((c) => c.text).join(' '),
        cues: cues,
      );
    }
    return out;
  }

  void cancelAutoDetect() {
    _detectCancelled = true;
    if (state.autoDetecting) {
      state = state.copyWith(autoDetecting: false);
    }
  }

  void cancelOneClickFlow(VideoPipeline pipeline) {
    final killFfmpeg = state.autoDetecting || state.rendering;
    cancelAutoDetect();
    if (state.rendering) {
      _markProcessingJobsCancelled();
      _triggerRenderAbort(pipeline);
      state = state.copyWith(rendering: false);
      _persistQueue();
    } else if (killFfmpeg) {
      // Batalkan FFmpeg ekstrak audio biar gak stuck di progress.
      unawaited(pipeline.cancelActiveRender());
    }
  }

  void _markProcessingJobsCancelled() {
    final next = state.queue.map((job) {
      if (job.status == RenderStatus.processing) {
        return job.copyWith(
          status: RenderStatus.failed,
          progress: 0,
          errorMessage: 'Dibatalkan',
        );
      }
      return job;
    }).toList();
    state = state.copyWith(queue: next);
  }

  /// Watermark / logo overlay — tidak diganti oleh title card.
  OverlayConfig overlayForRender(ClipSegment segment) => state.overlay;

  /// Dual split butuh 2 video; kalau cuma 1 sumber, pakai standard supaya FFmpeg tidak nembak `[1:v]`/`[1:a]`.
  /// Layout template di UI adalah sumber kebenaran — jangan sampai desync dengan gamerLayout
  /// (mis. prepareForNormalClip reset layout tapi template masih terpilih di UI).
  GamerLayoutConfig _gamerLayoutForRender(ClipFormState state) {
    var layout = state.gamerLayout;
    final template = state.layoutTemplate;
    // Kalau template masih terpilih tapi mode-nya ke-reset ke standard
    // (mis. akibat prepareForNormalClip lama), pulihkan dari spec.
    // Kalau mode masih sesuai, hormati penyesuaian manual user (pan/zoom).
    if (template != ClipLayoutTemplate.none) {
      final spec = clipLayoutTemplateSpec(template);
      if (spec.layout.mode != LayoutMode.standard &&
          layout.mode == LayoutMode.standard) {
        layout = spec.layout.copyWith(
          autoFocusEnabled: layout.autoFocusEnabled,
          autoFocusMultiGridEnabled: layout.autoFocusMultiGridEnabled,
          v1Volume: layout.v1Volume,
          v2Volume: layout.v2Volume,
        );
      }
      // Podcast Side = standard + sideShade; pulihkan framing/shade jika hilang.
      if (template == ClipLayoutTemplate.podcastSide) {
        final s = spec.layout;
        layout = layout.copyWith(
          faceX: layout.faceX == 0.0 && layout.faceScale <= 1.01
              ? s.faceX
              : layout.faceX,
          faceY: layout.faceY == 0.0 && layout.faceScale <= 1.01
              ? s.faceY
              : layout.faceY,
          faceScale: layout.faceScale <= 1.01 ? s.faceScale : layout.faceScale,
          gameScale: layout.gameScale <= 1.01 ? s.gameScale : layout.gameScale,
          gameOffsetX: layout.gameScale <= 1.01 && layout.gameOffsetX == 0.0
              ? s.gameOffsetX
              : layout.gameOffsetX,
          gameOffsetY: layout.gameScale <= 1.01 && layout.gameOffsetY == 0.0
              ? s.gameOffsetY
              : layout.gameOffsetY,
          autoFocusEnabled: true,
          autoFocusBiasX: s.autoFocusBiasX,
          sideShade: layout.sideShade ?? s.sideShade,
        );
      }
      // Rounded Corner Video = kartu rounded + autofocus (desktop roundedFrame).
      if (template == ClipLayoutTemplate.roundedCornerVideo) {
        layout = layout.copyWith(autoFocusEnabled: true);
      }
    }
    final hasSecondary =
        state.secondaryLocalPath != null &&
        state.secondaryLocalPath!.isNotEmpty &&
        state.secondarySourceInfo != null;
    if (layoutModeUsesSecondaryVideo(layout.mode) && !hasSecondary) {
      return layout.copyWith(mode: LayoutMode.standard);
    }
    return layout;
  }

  /// Title card terpisah (hook bold TikTok-style, ~5s, upper-center).
  OverlayConfig? titleCardOverlayForRender(ClipSegment segment) {
    // Intro TTS sudah menampilkan title card di awal — jangan burn lagi di body.
    if (state.titleIntroTts) return null;
    if (!state.clipTitleCardEnabled) return null;
    final title = segment.caption?.trim();
    if (title == null || title.isEmpty) return null;
    final segStart = segment.start ?? Duration.zero;
    final segEnd = segment.end ?? (segStart + const Duration(seconds: 1));
    final desiredEnd = state.clipTitleFullDuration
        ? segEnd
        : segStart + const Duration(seconds: 5);
    final titleEnd = desiredEnd <= segEnd ? desiredEnd : segEnd;
    return OverlayConfig(
      enabled: true,
      text: title,
      textTemplate: OverlayTextTemplate.hookBold,
      textShowFullDuration: false,
      textStart: segStart,
      textEnd: titleEnd,
      textPosX: state.clipTitleCardPosX,
      textPosY: state.clipTitleCardPosY,
      textWidth: state.clipTitleCardWidth,
      textOpacity: 0.95,
      titleStyle: state.clipTitleTemplateId,
      titleFaceAvoid: state.titleFaceAvoid,
    );
  }

  /// Layout title card untuk intro TTS (selalu mobile hookBold).
  OverlayConfig titleCardOverlayForIntro(ClipSegment segment) {
    final title = segment.caption?.trim() ?? '';
    return OverlayConfig(
      enabled: true,
      text: title,
      textTemplate: OverlayTextTemplate.hookBold,
      textShowFullDuration: true,
      textPosX: state.clipTitleCardPosX,
      textPosY: state.clipTitleCardPosY,
      textWidth: state.clipTitleCardWidth,
      textOpacity: 0.95,
      titleStyle: state.clipTitleTemplateId,
      titleFaceAvoid: state.titleFaceAvoid,
    );
  }


  OverlayConfig? ctaCardOverlayForRender(ClipSegment segment) {
    final enabled = segment.ctaEnabled ?? state.clipCtaEnabled;
    if (!enabled) return null;
    final raw = (segment.ctaText ?? state.clipCtaText).trim();
    if (raw.isEmpty) return null;
    final text = raw.length > kClipCtaMaxChars
        ? raw.substring(0, kClipCtaMaxChars)
        : raw;
    final style = segment.ctaStyle ?? state.clipCtaStyle;
    final segStart = segment.start ?? Duration.zero;
    final segEnd = segment.end ?? (segStart + const Duration(seconds: 1));
    final clipLen = segEnd - segStart;
    if (clipLen <= Duration.zero) return null;
    var ctaDur = kClipCtaDefaultDuration;
    if (clipLen < const Duration(seconds: 4)) {
      ctaDur = Duration(milliseconds: (clipLen.inMilliseconds * 0.4).round());
    }
    if (ctaDur < const Duration(milliseconds: 1200)) {
      ctaDur = const Duration(milliseconds: 1200);
    }
    if (ctaDur > clipLen) ctaDur = clipLen;
    final ctaStart = segEnd - ctaDur;
    return OverlayConfig(
      enabled: true,
      text: text,
      textTemplate: overlayTemplateForCta(style),
      textShowFullDuration: false,
      textStart: ctaStart,
      textEnd: segEnd,
      textPosX: state.clipCtaPosX,
      textPosY: state.clipCtaPosY,
      textWidth: state.clipCtaWidth,
      textOpacity: 0.95,
    );
  }

  void setClipCtaEnabled(bool enabled) {
    state = state.copyWith(clipCtaEnabled: enabled);
    _persistProject();
  }

  void setClipCtaText(String text) {
    final trimmed = text.trim();
    state = state.copyWith(
      clipCtaText: trimmed.length > kClipCtaMaxChars
          ? trimmed.substring(0, kClipCtaMaxChars)
          : trimmed,
    );
    _persistProject();
  }

  void setClipCtaStyle(ClipCtaStyle style) {
    state = state.copyWith(clipCtaStyle: style);
    _persistProject();
  }

  void setHideSubtitlesDuringTitle(bool enabled) {
    state = state.copyWith(hideSubtitlesDuringTitle: enabled);
    _persistProject();
  }

  void setSafeZonePlatform(SafeZonePlatform platform) {
    state = state.copyWith(safeZonePlatform: platform);
  }

  void moveOverlaysToSafeZone() {
    final p = state.safeZonePlatform;
    state = state.copyWith(
      clipTitleCardPosY: moveTitleYToSafe(state.clipTitleCardPosY, p),
      clipCtaPosY: moveCtaYToSafe(state.clipCtaPosY, p),
      subtitleStyle: state.subtitleStyle.copyWith(
        verticalOffset: moveSubtitleYToSafe(
          state.subtitleStyle.verticalOffset,
          p,
        ),
      ),
    );
    _prefs.saveSubtitleStyle(state.subtitleStyle);
    _persistProject();
  }

  bool overlaysInUnsafeZone() {
    final p = state.safeZonePlatform;
    if (state.clipTitleCardEnabled &&
        pointInUnsafeZone(
          x: state.clipTitleCardPosX,
          y: state.clipTitleCardPosY,
          platform: p,
        )) {
      return true;
    }
    if (state.clipCtaEnabled &&
        pointInUnsafeZone(
          x: state.clipCtaPosX,
          y: state.clipCtaPosY,
          platform: p,
        )) {
      return true;
    }
    return pointInUnsafeZone(
      x: 0.5,
      y: state.subtitleStyle.verticalOffset,
      platform: p,
    );
  }

  void setClipCtaLayout({double? posX, double? posY, double? width}) {
    state = state.copyWith(
      clipCtaPosX: posX ?? state.clipCtaPosX,
      clipCtaPosY: posY ?? state.clipCtaPosY,
      clipCtaWidth: width ?? state.clipCtaWidth,
    );
    _persistProject();
  }

  void setWordDictionary(List<String> words) {
    state = state.copyWith(wordDictionary: sanitizeDictionary(words));
    unawaited(_prefs.saveWordDictionary(state.wordDictionary));
  }

  void addWordToDictionary(String word) {
    state = state.copyWith(
      wordDictionary: sanitizeDictionary([...state.wordDictionary, word]),
    );
    unawaited(_prefs.saveWordDictionary(state.wordDictionary));
  }

  void setOpenAiCompatible({
    String? baseUrl,
    String? apiKey,
    String? model,
    bool? enabled,
  }) {
    state = state.copyWith(
      openAiCompatibleBaseUrl: baseUrl ?? state.openAiCompatibleBaseUrl,
      openAiCompatibleApiKey: apiKey ?? state.openAiCompatibleApiKey,
      openAiCompatibleModel: model ?? state.openAiCompatibleModel,
      useOpenAiCompatible: enabled ?? state.useOpenAiCompatible,
    );
    unawaited(
      _prefs.saveOpenAiCompatible(
        baseUrl: state.openAiCompatibleBaseUrl,
        apiKey: state.openAiCompatibleApiKey,
        model: state.openAiCompatibleModel,
        enabled: state.useOpenAiCompatible,
      ),
    );
  }

  int replaceWordInAllClips(String from, String to) {
    final src = normalizeDictWord(from);
    final dst = normalizeDictWord(to);
    if (src.isEmpty) return 0;
    var hits = 0;
    final nextCache = <int, TranscriptResult>{};
    state.transcriptCache.forEach((key, value) {
      final cues = <SubtitleCue>[];
      for (final cue in value.cues) {
        final replaced = replaceWordInText(cue.text, src, dst);
        if (replaced != cue.text) hits++;
        cues.add(
          SubtitleCue(
            start: cue.start,
            end: cue.end,
            text: replaced,
            wordTimings: cue.wordTimings
                ?.map(
                  (w) => SubtitleWordTiming(
                    word: replaceWordInText(w.word, src, dst),
                    start: w.start,
                    end: w.end,
                  ),
                )
                .toList(),
          ),
        );
      }
      nextCache[key] = TranscriptResult(
        text: replaceWordInText(value.text, src, dst),
        cues: cues,
      );
    });
    state = state.copyWith(
      transcriptCache: nextCache,
      segments: [
        for (final s in state.segments)
          s.copyWith(
            caption: s.caption == null
                ? null
                : replaceWordInText(s.caption!, src, dst),
          ),
      ],
    );
    _persistProject();
    return hits;
  }

  Future<void> saveCurrentStyleAsDefaults() async {
    final exported = exportProjectDefaults();
    await _defaultsStore.save(exported);
    _cachedDefaults = exported;
  }

  void setClipTitleCardLayout({double? posX, double? posY, double? width}) {
    state = state.copyWith(
      clipTitleCardPosX: posX ?? state.clipTitleCardPosX,
      clipTitleCardPosY: posY ?? state.clipTitleCardPosY,
      clipTitleCardWidth: width ?? state.clipTitleCardWidth,
    );
    _persistProject();
  }

  void setBgmTrack(BgmTrackSettings track) {
    state = state.copyWith(bgmTrack: track);
    _persistProject();
  }

  void clearBgmTrack() {
    state = state.copyWith(bgmTrack: null);
    _persistProject();
  }

  void setBgmVolume(double volume) {
    final track = state.bgmTrack;
    if (track == null) return;
    state = state.copyWith(
      bgmTrack: track.copyWith(volume: volume.clamp(0.0, 1.2)),
    );
    _persistProject();
  }

  void setTitleIntroTts(bool enabled) {
    state = state.copyWith(
      titleIntroTts: enabled,
      clipTitleCardEnabled: enabled ? true : state.clipTitleCardEnabled,
      clipTitleCardPosX: enabled ? 0.50 : state.clipTitleCardPosX,
      clipTitleCardPosY: enabled ? 0.50 : state.clipTitleCardPosY,
      clipTitleCardWidth: enabled
          ? math.max(state.clipTitleCardWidth, 0.86)
          : state.clipTitleCardWidth,
    );
    _persistProject();
  }

  void setEmphasisZoom(bool enabled) {
    state = state.copyWith(emphasisZoom: enabled);
    _persistProject();
  }

  void setBrollInsert(bool enabled) {
    state = state.copyWith(brollInsert: enabled, brollAutoFill: enabled);
    _persistProject();
  }

  void setAiOutputMode(AiOutputMode mode) {
    state = state.copyWith(
      aiOutputMode: mode,
      groqPromptMode: mode == AiOutputMode.recap
          ? GroqPromptMode.recap
          : (state.groqPromptMode == GroqPromptMode.recap
                ? GroqPromptMode.viral
                : state.groqPromptMode),
    );
    _persistProject();
  }

  void setSourceLanguage(TranscriptSourceLanguage language) {
    state = state.copyWith(sourceLanguage: language);
    _persistProject();
  }

  void setTrimSilence(bool enabled) {
    state = state.copyWith(trimSilence: enabled);
    _persistProject();
  }

  void setStickerInsert(bool enabled) {
    state = state.copyWith(stickerInsert: enabled);
    _persistProject();
  }

  void setSfxEnabled(bool enabled) {
    state = state.copyWith(sfxEnabled: enabled);
    _persistProject();
  }

  void setPackVisualInsert(bool enabled) {
    state = state.copyWith(packVisualInsert: enabled);
    _persistProject();
  }

  // ── Project Defaults (port desktop applyProjectDefaults) ────────────────

  /// Defaults yang tersimpan, atau seed dari state saat ini kalau belum ada.
  Future<ProjectDefaults> loadProjectDefaultsForStudio() async {
    final saved = await _defaultsStore.loadSaved();
    if (saved != null) {
      _cachedDefaults = saved;
      return saved;
    }
    return exportProjectDefaults();
  }

  /// Ambil nilai efektif dari state saat ini (dipakai seed studio).
  ProjectDefaults exportProjectDefaults() {
    final s = state;
    final base = _cachedDefaults ?? const ProjectDefaults();

    var presetDesktopId = kNoSubtitlePresetId;
    var tuneMargin = kDefaultSubtitleMarginRaw;
    var tuneScale = kDefaultSubtitleFontScale;
    if (s.includeSubtitles) {
      SubtitlePresetSpec? match;
      for (final spec in kSubtitlePresetSpecs) {
        if (spec.style.captionStyle != s.subtitleStyle.captionStyle) continue;
        match ??= spec;
        if (spec.style.activeBackgroundColor ==
            s.subtitleStyle.activeBackgroundColor) {
          match = spec;
          break;
        }
      }
      match ??= kSubtitlePresetSpecs.first;
      presetDesktopId = desktopCaptionPresetIdFor(match.id);
      final native = normalizeSubtitleOffset(
        subtitleOffsetForPreset(match.style.positionPreset),
      );
      if ((s.subtitleStyle.verticalOffset - native).abs() > 0.01) {
        tuneMargin = subtitleOffsetToMargin(s.subtitleStyle.verticalOffset);
      }
      if (match.style.fontSize > 0) {
        tuneScale = clampSubtitleFontScale(
          s.subtitleStyle.fontSize / match.style.fontSize * 100,
        );
      }
    }

    final aspect = ProjectDefaultsAspect.fromRatio(s.ratio);
    return base.copyWith(
      aspectRatio: aspect,
      bgFill: s.gamerLayout.backgroundFill == BackgroundFill.blur
          ? ProjectDefaultsBgFill.blur
          : ProjectDefaultsBgFill.black,
      captionPresetId: presetDesktopId,
      subtitleMarginRaw: tuneMargin,
      subtitleFontScale: tuneScale,
      showClipTitle: s.clipTitleCardEnabled,
      clipTitleStyleId: s.clipTitleTemplateId,
      titleOffsetY: titlePosYToOffsetY(s.clipTitleCardPosY),
      titleFaceAvoid: s.titleFaceAvoid,
      titleDurationMode: s.clipTitleFullDuration
          ? ProjectDefaultsTitleDuration.full
          : ProjectDefaultsTitleDuration.intro,
      autoFaceFocus: s.gamerLayout.autoFocusEnabled,
      emphasisZoom: s.emphasisZoom,
      trimSilence: s.trimSilence,
      brollInsert: s.brollInsert,
      stickerInsert: s.stickerInsert,
      sfxEnabled: s.sfxEnabled,
      packVisualInsert: s.packVisualInsert,
      renderQuality: ProjectDefaultsRenderQuality.fromQuality(s.renderQuality),
      watermark: watermarkFromOverlay(
        s.overlay,
        frameAspect: s.ratio.previewAspect,
        textColor: base.watermark.textColor,
      ).copyWith(textColor: base.watermark.textColor),
    );
  }

  /// Simpan sebagai default untuk proyek baru DAN dorong ke state sekarang
  /// (desktop `saveProjectDefaults` + `applyProjectDefaults`).
  Future<void> applyProjectDefaults(ProjectDefaults defaults) async {
    final d = defaults.normalized();
    await _defaultsStore.save(d);
    _cachedDefaults = d;
    if (!mounted) return;
    _applyDefaultsToState(d, persistProject: true);
  }

  /// Make Short: sesi klip baru + Project Defaults (tanpa menyimpan ulang).
  Future<ProjectDefaults> beginMakeShortSession() async {
    final d = (await _defaultsStore.load()).normalized();
    _cachedDefaults = d;
    prepareForNormalClip();
    state = state.copyWith(
      clipScopedEditing: false,
      scenes: const [],
      queue: const [],
      transcriptCache: const <int, TranscriptResult>{},
    );
    return d;
  }

  /// Make Short: siapkan 1 segmen + transkrip + B-roll lalu terapkan defaults.
  /// Port field `cut-video` di desktop `AudioShortModal.generate`.
  void configureMakeShort({
    required ProjectDefaults defaults,
    required String captionPresetDesktopId,
    required bool fillMode,
    required bool trimSilence,
    required Duration start,
    required Duration end,
    required String hookText,
    required TranscriptResult transcript,
    required List<BrollItem> brollItems,
  }) {
    final d = defaults
        .copyWith(
          aspectRatio: ProjectDefaultsAspect.portrait916,
          captionPresetId: captionPresetDesktopId,
          bgFill: fillMode ? ProjectDefaultsBgFill.black : defaults.bgFill,
          emphasisZoom: fillMode ? false : defaults.emphasisZoom,
          autoFaceFocus: false,
          trimSilence: trimSilence,
        )
        .normalized();
    _applyDefaultsToState(d);
    // Desktop Make Short tidak kirim watermark di cut-video — hanya title overlay.
    final wantFill = fillMode && state.hasStockApiKey;
    state = state.copyWith(
      mode: ClipMode.manual,
      clipCount: 1,
      segments: [
        ClipSegment(index: 0, start: start, end: end, caption: hookText),
      ],
      transcriptCache: {0: transcript},
      brollItems: List<BrollItem>.unmodifiable(brollItems),
      // Audio bed: desktop `brollFillMode: "fill"` — isi gap dengan stock bila ada Pexels.
      brollInsert: wantFill || state.brollInsert,
      brollAutoFill: wantFill || (brollItems.isEmpty && state.brollAutoFill),
      clipScopedEditing: false,
      scenes: const [],
      queue: const [],
      overlay: state.overlay.copyWith(
        enabled: false,
        removeImage: true,
        text: '',
        textShowFullDuration: true,
        textStart: null,
        textEnd: null,
      ),
    );
    unawaited(_prefs.saveOverlay(state.overlay));
    _persistProject();
  }

  void _applyDefaultsToState(
    ProjectDefaults d, {
    bool persistProject = false,
    bool persistPreferences = true,
  }) {
    final ratio = d.aspectRatio.ratio;
    var s = state;

    // Subtitle (preset + tune). Dikunci kalau template mengunci caption.
    var style = s.subtitleStyle;
    var includeSubs = androidSubtitlePresetId(d.captionPresetId) != null;
    _captionsOff = !includeSubs;
    if (!s.captionStyleLocked) {
      final presetId = androidSubtitlePresetId(d.captionPresetId);
      if (presetId == null) {
        includeSubs = false;
      } else {
        final spec = subtitlePresetById(presetId).style;
        final nativeOffset = normalizeSubtitleOffset(
          subtitleOffsetForPreset(spec.positionPreset),
        );
        final offset = d.subtitleMarginRaw == kDefaultSubtitleMarginRaw
            ? nativeOffset
            : subtitleMarginToOffset(d.subtitleMarginRaw);
        SubtitlePositionPreset nearest = SubtitlePositionPreset.bottomSafe;
        var best = double.infinity;
        for (final p in SubtitlePositionPreset.values) {
          final diff = (subtitleOffsetForPreset(p) - offset).abs();
          if (diff < best) {
            best = diff;
            nearest = p;
          }
        }
        style = spec.copyWith(
          positionPreset: nearest,
          verticalOffset: offset,
          fontSize: (spec.fontSize * d.subtitleFontScale / 100)
              .clamp(12.0, 130.0)
              .toDouble(),
        );
        includeSubs = true;
      }
    }

    final autoFocus =
        d.autoFaceFocus ||
        clipLayoutTemplateSpec(s.layoutTemplate).preferAutoFaceFocus;
    final broll = d.brollInsert && s.hasStockApiKey;

    s = s.copyWith(
      ratio: ratio,
      gamerLayout: s.gamerLayout.copyWith(
        backgroundFill: d.bgFill == ProjectDefaultsBgFill.blur
            ? BackgroundFill.blur
            : BackgroundFill.black,
        autoFocusEnabled: autoFocus,
        autoFocusMultiGridEnabled: autoFocus,
      ),
      subtitleStyle: style,
      includeSubtitles: includeSubs,
      clipTitleCardEnabled: d.showClipTitle,
      clipTitleTemplateId: d.clipTitleStyleId,
      clipTitleFullDuration:
          d.titleDurationMode == ProjectDefaultsTitleDuration.full,
      clipTitleCardPosX: 0.50,
      clipTitleCardPosY: titleOffsetYToPosY(d.titleOffsetY),
      titleFaceAvoid: d.titleFaceAvoid,
      clipTitleCardWidth: math.max(s.clipTitleCardWidth, 0.86),
      titleIntroTts: d.showClipTitle ? s.titleIntroTts : false,
      emphasisZoom: d.emphasisZoom,
      trimSilence: d.trimSilence,
      brollInsert: broll,
      brollAutoFill: broll,
      stickerInsert: d.stickerInsert,
      sfxEnabled: d.sfxEnabled,
      packVisualInsert: d.packVisualInsert,
      renderQuality: d.renderQuality.quality,
      overlay: applyWatermarkToOverlay(
        s.overlay,
        d.watermark,
        frameAspect: ratio.previewAspect,
      ),
    );
    state = s;

    if (persistPreferences) {
      unawaited(_prefs.saveRatio(ratio));
      unawaited(_prefs.saveSubtitleStyle(style));
      unawaited(_prefs.saveIncludeSubtitles(includeSubs));
      unawaited(_prefs.saveOverlay(s.overlay));
    }
    if (persistProject) _persistProject();
  }

  void setClipTitleTemplateId(ClipTitleTemplateId id) {
    state = state.copyWith(clipTitleTemplateId: id);
    _persistProject();
  }

  void applyWatermarkPreset(WatermarkPresetSpec preset) {
    final overlay = state.overlay;
    state = state.copyWith(
      overlay: overlay.copyWith(
        enabled: true,
        posX: preset.logoX,
        posY: preset.logoY,
        width: preset.logoW,
        textPosX: preset.textX,
        textPosY: preset.textY,
      ),
    );
    _persistProject();
  }

  void setPipOverlay({
    String? path,
    bool? isVideo,
    double? posX,
    double? posY,
    double? width,
    double? height,
    bool clear = false,
  }) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(
        enabled: true,
        pipPath: clear ? null : (path ?? state.overlay.pipPath),
        pipIsVideo: isVideo ?? state.overlay.pipIsVideo,
        pipPosX: posX ?? state.overlay.pipPosX,
        pipPosY: posY ?? state.overlay.pipPosY,
        pipWidth: width ?? state.overlay.pipWidth,
        pipHeight: height ?? state.overlay.pipHeight,
      ),
    );
    _persistProject();
  }

  void setAutoFaceFocusMode(AutoFaceFocusMode mode) {
    state = state.copyWith(
      gamerLayout: state.gamerLayout.copyWith(autoFaceFocusMode: mode),
    );
    _persistProject();
  }

  void setBrollAutoFill(bool enabled) {
    state = state.copyWith(brollAutoFill: enabled, brollInsert: enabled);
    _persistProject();
  }

  void addBrollItem(BrollItem item) {
    final withoutSameId = state.brollItems
        .where((existing) => existing.id != item.id)
        .toList();
    final next = [...withoutSameId, item];
    debugPrint(
      'addBrollItem: ${withoutSameId.length} existing → ${next.length} total '
      '(new=${item.id})',
    );
    replaceBrollItems(next);
  }

  void updateBrollItem(BrollItem item) {
    final index = state.brollItems.indexWhere(
      (existing) => existing.id == item.id,
    );
    if (index < 0) return;
    final updated = [...state.brollItems];
    updated[index] = item;
    replaceBrollItems(updated);
  }

  void removeBrollItem(String id) {
    final updated = state.brollItems.where((item) => item.id != id).toList();
    if (updated.length == state.brollItems.length) return;
    replaceBrollItems(updated);
  }

  void replaceBrollItems(List<BrollItem> items) {
    final unique = <String, BrollItem>{};
    for (final item in items) {
      unique[item.id] = item;
    }
    final normalized = unique.values.toList()
      ..sort((a, b) => a.startSeconds.compareTo(b.startSeconds));
    state = state.copyWith(
      brollItems: List<BrollItem>.unmodifiable(normalized),
    );
    _persistProject();
  }

  void setVoiceVolume(double volume) {
    state = state.copyWith(voiceVolume: volume.clamp(0.0, 2.0));
    _persistProject();
  }

  void setAiClipCountPreset(AiClipCountPreset preset) {
    state = state.copyWith(aiClipCountPreset: preset);
    _persistProject();
  }

  void updateOverlay(OverlayConfig overlay) {
    state = state.copyWith(overlay: overlay);
    _persistOverlay();
  }

  void setGroqApiKey(String key) {
    final normalized = key.trim();
    state = state.copyWith(
      groqApiKey: normalized,
      groqConnectionState: normalized.isEmpty
          ? GroqConnectionState.unknown
          : GroqConnectionState.configured,
    );
    _prefs.saveGroqKey(state.groqApiKey);
    _persistGroqPrefs();
  }

  void setGeminiApiKey(String key) {
    final normalized = key.trim();
    state = state.copyWith(
      geminiApiKey: normalized,
      geminiConnectionState: normalized.isEmpty
          ? GroqConnectionState.unknown
          : GroqConnectionState.configured,
    );
    _prefs.saveGeminiKey(state.geminiApiKey);
    unawaited(_prefs.saveGeminiConnectionState(state.geminiConnectionState));
  }

  void setOpenrouterApiKey(String key) {
    final normalized = key.trim();
    state = state.copyWith(openrouterApiKey: normalized);
    _prefs.saveOpenrouterKey(state.openrouterApiKey);
  }

  void setPexelsApiKey(String key) {
    final normalized = key.trim();
    final hasStock =
        normalized.isNotEmpty || state.pixabayApiKey.trim().isNotEmpty;
    state = state.copyWith(
      pexelsApiKey: normalized,
      brollInsert: hasStock ? state.brollInsert : false,
      brollAutoFill: hasStock ? state.brollAutoFill : false,
    );
    _prefs.savePexelsKey(state.pexelsApiKey);
  }

  void setPixabayApiKey(String key) {
    final normalized = key.trim();
    final hasStock =
        state.pexelsApiKey.trim().isNotEmpty || normalized.isNotEmpty;
    state = state.copyWith(
      pixabayApiKey: normalized,
      brollInsert: hasStock ? state.brollInsert : false,
      brollAutoFill: hasStock ? state.brollAutoFill : false,
    );
    _prefs.savePixabayKey(state.pixabayApiKey);
  }

  void setSourceYoutubeUrl(String? url) {
    final normalized = normalizeYoutubeWatchUrl(url);
    state = state.copyWith(sourceYoutubeUrl: normalized);
    _persistProject();
  }

  void setSourceChannel(String? channel) {
    final trimmed = channel?.trim();
    final normalized = (trimmed == null ||
            trimmed.isEmpty ||
            trimmed.toLowerCase() == 'youtube')
        ? null
        : trimmed;
    state = state.copyWith(sourceChannel: normalized);
    _persistProject();
  }

  /// Transcript dari YT Downloader Get Clip — skip Whisper ulang.
  void applyImportedTranscript({
    required TranscriptResult full,
    required Map<int, TranscriptResult> perClip,
  }) {
    state = state.copyWith(
      processWindowTranscript: full,
      transcriptCache: perClip,
      autoDetectCacheKey: 'import_yt_${DateTime.now().millisecondsSinceEpoch}',
    );
    _persistProject();
  }

  void setGroqPromptMode(GroqPromptMode mode) {
    if (mode == GroqPromptMode.recap) {
      state = state.copyWith(
        groqPromptMode: mode,
        aiOutputMode: AiOutputMode.recap,
      );
    } else {
      state = state.copyWith(groqPromptMode: mode);
    }
    _persistGroqPrefs();
  }

  void setAutoClipEngine(AutoClipEngine engine) {
    state = state.copyWith(autoClipEngine: engine);
    _persistGroqPrefs();
  }

  void setSelectedTranscriptionModel(String? model) {
    state = state.copyWith(selectedTranscriptionModel: model);
    _persistGroqPrefs();
  }

  void setSelectedClipModel(String? model) {
    state = state.copyWith(
      selectedClipModel: GroqService.normalizeClipModelId(model),
    );
    _persistGroqPrefs();
  }

  void setBackgroundFill(BackgroundFill fill) {
    state = state.copyWith(
      gamerLayout: state.gamerLayout.copyWith(backgroundFill: fill),
    );
    _persistProject();
  }

  void setAutoFocusEnabled(bool enabled) {
    state = state.copyWith(
      gamerLayout: state.gamerLayout.copyWith(
        autoFocusEnabled: enabled,
        // Multi-person otomatis saat AF on (tanpa centang terpisah).
        autoFocusMultiGridEnabled: enabled,
      ),
    );
    _persistProject();
  }

  void setAutoFocusMultiGridEnabled(bool enabled) {
    // Legacy no-op: multi sudah otomatis bersama Auto Face Focus.
    state = state.copyWith(
      gamerLayout: state.gamerLayout.copyWith(
        autoFocusMultiGridEnabled: state.gamerLayout.autoFocusEnabled
            ? true
            : enabled,
      ),
    );
    _persistProject();
  }

  Future<String?> refreshGroqModels({required GroqService groqService}) async {
    final apiKey = state.groqApiKey.trim();
    if (apiKey.isEmpty) {
      return 'Masukkan API key Groq dulu.';
    }
    state = state.copyWith(
      syncingGroqModels: true,
      groqConnectionState: GroqConnectionState.syncing,
    );
    try {
      await groqService.verifyApiKey(apiKey: apiKey);
      state = state.copyWith(
        syncingGroqModels: false,
        groqConnectionState: GroqConnectionState.configured,
        groqModelCatalog: GroqService.defaultModelCatalog(),
        selectedTranscriptionModel: GroqService.defaultTranscriptionModel,
        selectedClipModel: GroqService.defaultClipPlanningModel,
        groqPromptMode: GroqPromptMode.balanced,
        autoClipEngine: AutoClipEngine.classic,
      );
      _persistGroqPrefs();
      return null;
    } catch (e) {
      final message = e.toString();
      final lower = message.toLowerCase();
      final connectionState = lower.contains('401') || lower.contains('invalid')
          ? GroqConnectionState.invalidKey
          : lower.contains('429') || lower.contains('rate')
          ? GroqConnectionState.rateLimited
          : GroqConnectionState.failed;
      state = state.copyWith(
        syncingGroqModels: false,
        groqConnectionState: connectionState,
      );
      _persistGroqPrefs();
      return message;
    }
  }

  Future<String?> refreshGeminiConnection({
    required GeminiService geminiService,
  }) async {
    final apiKey = state.geminiApiKey.trim();
    if (apiKey.isEmpty) {
      return 'Masukkan API key Gemini dulu.';
    }
    state = state.copyWith(geminiConnectionState: GroqConnectionState.syncing);
    try {
      await geminiService.verifyApiKey(apiKey: apiKey);
      state = state.copyWith(
        geminiConnectionState: GroqConnectionState.configured,
      );
      unawaited(_prefs.saveGeminiConnectionState(state.geminiConnectionState));
      return null;
    } catch (e) {
      final message = e.toString();
      final lower = message.toLowerCase();
      final connectionState = lower.contains('401') || lower.contains('invalid')
          ? GroqConnectionState.invalidKey
          : lower.contains('429') || lower.contains('rate')
          ? GroqConnectionState.rateLimited
          : GroqConnectionState.failed;
      state = state.copyWith(geminiConnectionState: connectionState);
      unawaited(_prefs.saveGeminiConnectionState(state.geminiConnectionState));
      return message;
    }
  }

  Future<void> refreshAiProviders({
    required GroqService groqService,
    required GeminiService geminiService,
  }) async {
    if (state.groqApiKey.trim().isNotEmpty) {
      await refreshGroqModels(groqService: groqService);
    }
    if (state.geminiApiKey.trim().isNotEmpty) {
      await refreshGeminiConnection(geminiService: geminiService);
    }
  }

  void setRatio(RatioOption ratio) {
    // Desktop: ganti aspect → lepaskan roundedTemplate.
    final clearRounded =
        state.layoutTemplate == ClipLayoutTemplate.roundedCornerVideo &&
        ratio != RatioOption.rounded;
    state = state.copyWith(
      ratio: ratio,
      subtitleStyle: clearRounded && state.subtitleStyle.captionStyle == SubtitleCaptionStyle.roundedStory
          ? state.subtitleStyle.copyWith(captionStyle: SubtitleCaptionStyle.basic)
          : state.subtitleStyle,
      layoutTemplate: clearRounded
          ? ClipLayoutTemplate.none
          : state.layoutTemplate,
    );
    if (clearRounded) _prefs.saveSubtitleStyle(state.subtitleStyle);
    _prefs.saveRatio(ratio);
    _persistProject();
  }

  void setRenderQuality(RenderQuality quality) {
    state = state.copyWith(renderQuality: quality);
  }

  /// Terapkan style subtitle/layout/CTA saat ini ke semua klip (persist).
  void applyStyleToAllClips() {
    // Style global sudah hidup di state — pastikan tiap segmen tidak override CTA.
    final segs = [
      for (final s in state.segments)
        s.copyWith(
          ctaEnabled: state.clipCtaEnabled ? true : s.ctaEnabled,
          ctaText: state.clipCtaText.isNotEmpty ? state.clipCtaText : s.ctaText,
          ctaStyle: state.clipCtaStyle,
        ),
    ];
    state = state.copyWith(segments: segs);
    _prefs.saveSubtitleStyle(state.subtitleStyle);
    _persistProject();
  }

  void setSpeechIntro(bool value) => state = state.copyWith(speechIntro:value);
  void setSubtitleStyle(SubtitleStyle style) {
    var normalized = style.copyWith(
      verticalOffset: normalizeSubtitleOffset(style.verticalOffset),
    );
    if (state.captionStyleLocked) {
      final lockedId = clipLayoutTemplateSpec(state.layoutTemplate)
          .lockedCaptionStyleId;
      final locked = subtitlePresetById(lockedId).style;
      // Style visual dikunci. Offset Y boleh digeser kecuali Rounded Story
      // (posisinya editorial kiri/kanan/bawah di kartu, bukan margin bawah).
      final allowOffsetDrag =
          locked.captionStyle != SubtitleCaptionStyle.roundedStory;
      normalized = locked.copyWith(
        verticalOffset: allowOffsetDrag
            ? normalized.verticalOffset
            : locked.verticalOffset,
        subtitleOffsetMs: normalized.subtitleOffsetMs,
      );
    }
    state = state.copyWith(subtitleStyle: normalized);
    _prefs.saveSubtitleStyle(normalized);
    _persistProject();
  }

  void selectVideoPreset(ClipLayoutTemplate preset) {
    if (!preset.isVideoPreset) return;
    _captionsOff = false;
    state = state.copyWith(
      layoutTemplate: preset,
      mode: state.mode == ClipMode.search ? ClipMode.manual : state.mode,
      gamerLayout: GamerLayoutConfig(
        faceX: 0, faceY: 0,
        autoFocusEnabled: !state.layoutTemplate.isVideoPreset || state.gamerLayout.autoFocusEnabled,
        autoFocusMultiGridEnabled: false,
      ),
      ratio: RatioOption.portrait916,
      includeSubtitles: true,
      subtitleStyle: const SubtitleStyle(
        textColor: Color(0xFFFFFFFF), backgroundColor: Color(0x00000000),
        subtitleOffsetMs: 0,
      ),
      subtitleTranslateTarget: SubtitleTranslateTarget.auto,
      emphasisZoom: false, speechIntro: false, titleIntroTts: false,
      clipTitleCardEnabled: false, clipCtaEnabled: false,
      brollInsert: false, brollAutoFill: false,
    );
    _persistProject();
  }

  void setLayoutTemplate(ClipLayoutTemplate template) {
    final spec = clipLayoutTemplateSpec(template);
    final current = state.gamerLayout;
    final column = spec.layout.mode == LayoutMode.columnSplit;
    // Preserve autofocus & dual volumes; watermark/logo tetap di OverlayConfig.
    // Kolom Duet tidak pakai autofocus (dua panel penuh, bukan crop wajah).
    final layout = spec.layout.copyWith(
      autoFocusEnabled: column
          ? false
          : (spec.preferAutoFaceFocus ? true : current.autoFocusEnabled),
      autoFocusMultiGridEnabled: column
          ? false
          : current.autoFocusMultiGridEnabled,
      v1Volume: current.v1Volume,
      v2Volume: current.v2Volume,
      autoFocusBiasX: spec.layout.autoFocusBiasX,
      sideShade: spec.layout.sideShade,
    );
    final lockedPreset =
        spec.lockCaptionStyle && spec.lockedCaptionStyleId != null
        ? subtitlePresetById(spec.lockedCaptionStyleId!).style
        : null;
    state = state.copyWith(
      layoutTemplate: template,
      gamerLayout: layout,
      ratio: spec.ratio,
      // Hanya timpa style saat template mengunci caption.
      subtitleStyle: lockedPreset ?? state.subtitleStyle,
      includeSubtitles: lockedPreset!=null && !_captionsOff ? true : state.includeSubtitles,
      emphasisZoom:
          layout.mode == LayoutMode.gamerSplit ||
              layout.mode == LayoutMode.columnSplit
          ? false
          : (spec.preferEmphasisZoom
                ? true
                : (template == ClipLayoutTemplate.podcastSide ||
                          template == ClipLayoutTemplate.roundedCornerVideo
                      ? false
                      : state.emphasisZoom)),
    );
    _prefs.saveRatio(spec.ratio);
    _persistProject();
  }

  void setLayoutMode(LayoutMode mode) {
    final prevMode = state.gamerLayout.mode;
    var newLayout = state.gamerLayout.copyWith(mode: mode);
    if (mode != LayoutMode.standard && prevMode == LayoutMode.standard) {
      newLayout = newLayout.copyWith(
        faceX: 0.0,
        faceY: 0.0,
        faceScale: 1.0,
        gameOffsetX: 0.0,
        gameOffsetY: 0.0,
        gameScale: 1.0,
      );
    }
    // Ganti mode manual = lepas dari preset template supaya render tidak
    // memaksa layout template kembali.
    final template = mode == state.gamerLayout.mode
        ? state.layoutTemplate
        : ClipLayoutTemplate.none;
    state = state.copyWith(gamerLayout: newLayout, layoutTemplate: template);
    _persistProject();
  }

  void setAudioVolumes(double v1, double v2) {
    state = state.copyWith(
      gamerLayout: state.gamerLayout.copyWith(
        v1Volume: v1.clamp(0.0, 1.5),
        v2Volume: v2.clamp(0.0, 1.5),
      ),
    );
    _persistProject();
  }

  void setGamerFaceRect({
    double? x,
    double? y,
    double? w,
    double? h,
    double? faceScale,
    double? gameScale,
    double? gameOffsetX,
    double? gameOffsetY,
    double? splitFraction,
  }) {
    state = state.copyWith(
      gamerLayout: state.gamerLayout.copyWith(
        faceX: (x ?? state.gamerLayout.faceX).clamp(-5.0, 5.0),
        faceY: (y ?? state.gamerLayout.faceY).clamp(-5.0, 5.0),
        faceW: (w ?? state.gamerLayout.faceW).clamp(0.05, 1.0),
        faceH: (h ?? state.gamerLayout.faceH).clamp(0.05, 1.0),
        faceScale: (faceScale ?? state.gamerLayout.faceScale).clamp(0.3, 6.0),
        gameScale: (gameScale ?? state.gamerLayout.gameScale).clamp(0.3, 6.0),
        gameOffsetX: (gameOffsetX ?? state.gamerLayout.gameOffsetX).clamp(
          -1.0,
          1.0,
        ),
        gameOffsetY: (gameOffsetY ?? state.gamerLayout.gameOffsetY).clamp(
          -1.0,
          1.0,
        ),
        splitFraction: (splitFraction ?? state.gamerLayout.splitFraction).clamp(
          0.2,
          0.8,
        ),
      ),
    );
    _persistProject();
  }

  void setOverlayEnabled(bool enabled) {
    state = state.copyWith(overlay: state.overlay.copyWith(enabled: enabled));
    _persistOverlay();
  }

  void setOverlayImage(String? path) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(imagePath: path, enabled: true),
    );
    _persistOverlay();
  }

  void clearOverlayImage() {
    state = state.copyWith(overlay: state.overlay.copyWith(removeImage: true));
    _persistOverlay();
  }

  void setOverlayText(String text) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(text: text, enabled: true),
    );
    _persistOverlay();
  }

  void setOverlayTextTemplate(OverlayTextTemplate template) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(textTemplate: template, enabled: true),
    );
    _persistOverlay();
  }

  void setOverlayTextTiming({
    bool? showFullDuration,
    Duration? start,
    Duration? end,
  }) {
    final nextShowFull = showFullDuration ?? state.overlay.textShowFullDuration;
    Duration? nextStart = start ?? state.overlay.textStart;
    Duration? nextEnd = end ?? state.overlay.textEnd;
    if (nextShowFull) {
      nextStart = null;
      nextEnd = null;
    } else {
      nextStart ??= Duration.zero;
      final sourceDuration =
          state.sourceInfo?.duration ?? const Duration(seconds: 1);
      nextEnd ??= sourceDuration;
      if (nextEnd < nextStart) {
        nextEnd = nextStart;
      }
      if (nextEnd > sourceDuration) {
        nextEnd = sourceDuration;
      }
      if (nextStart > sourceDuration) {
        nextStart = sourceDuration;
      }
    }
    state = state.copyWith(
      overlay: state.overlay.copyWith(
        textShowFullDuration: nextShowFull,
        textStart: nextStart,
        textEnd: nextEnd,
      ),
    );
    _persistOverlay();
  }

  void setOverlayLogoTiming({
    bool? showFullDuration,
    Duration? start,
    Duration? end,
  }) {
    final nextShowFull = showFullDuration ?? state.overlay.logoShowFullDuration;
    Duration? nextStart = start ?? state.overlay.logoStart;
    Duration? nextEnd = end ?? state.overlay.logoEnd;
    if (nextShowFull) {
      nextStart = null;
      nextEnd = null;
    } else {
      nextStart ??= Duration.zero;
      final sourceDuration =
          state.sourceInfo?.duration ?? const Duration(seconds: 1);
      nextEnd ??= sourceDuration;
      if (nextEnd < nextStart) {
        nextEnd = nextStart;
      }
      if (nextEnd > sourceDuration) {
        nextEnd = sourceDuration;
      }
      if (nextStart > sourceDuration) {
        nextStart = sourceDuration;
      }
    }
    state = state.copyWith(
      overlay: state.overlay.copyWith(
        logoShowFullDuration: nextShowFull,
        logoStart: nextStart,
        logoEnd: nextEnd,
      ),
    );
    _persistOverlay();
  }

  void setOverlayTextPos(double x, double y) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(
        textPosX: x.clamp(0.0, 1.0),
        textPosY: y.clamp(0.0, 1.0),
      ),
    );
    _persistOverlay();
  }

  void setOverlayPos(double x, double y) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(
        posX: x.clamp(0.0, 1.0),
        posY: y.clamp(0.0, 1.0),
      ),
    );
    _persistOverlay();
  }

  void setOverlayWidth(double width) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(width: width.clamp(0.05, 1.0)),
    );
    _persistOverlay();
  }

  void setOverlayImageOpacity(double opacity) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(imageOpacity: opacity.clamp(0.0, 1.0)),
    );
    _persistOverlay();
  }

  void setOverlayTextOpacity(double opacity) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(textOpacity: opacity.clamp(0.0, 1.0)),
    );
    _persistOverlay();
  }

  void setOverlayTextWidth(double width) {
    state = state.copyWith(
      overlay: state.overlay.copyWith(textWidth: width.clamp(0.05, 1.0)),
    );
    _persistOverlay();
  }

  Future<String?> detectAutoClips({
    required AiOrchestrator aiOrchestrator,
    required VideoPipeline pipeline,
    Duration? processFrom,
    Duration? processTo,
    List<(Duration, Duration)>? extraProcessRanges,
    bool userSetProcessRange = false,
    void Function(String message)? onProcessWindowAdjusted,
    DetectProgressCallback? onProgress,
    DetectSegmentsCallback? onSegments,
    bool forceRefresh = false,
    String? clipInstruction,
  }) async {
    if (!state.hasAnyAiKey || state.localPath == null) {
      return 'Pilih video & siapkan AI di Pengaturan '
          '(API key Groq/Gemini, atau model lokal Whisper).';
    }
    _detectCancelled = false;
    pipeline.resetCancelFlag();
    // AI detect selalu mulai bersih — jangan pakai segment manual tersisa.
    state = state.copyWith(
      autoDetecting: true,
      segments: const [],
      clipCount: 0,
      autoDetectCacheKey: forceRefresh ? null : state.autoDetectCacheKey,
    );
    try {
      final videoDur = state.sourceInfo?.duration ?? const Duration(minutes: 2);
      final resolvedForTimeout = resolveGroqProcessWindow(
        videoDuration: videoDur,
        processFrom: processFrom,
        processTo: processTo,
        userSetRange: userSetProcessRange,
      );
      final overallSec = (180 + resolvedForTimeout.span.inSeconds * 3).clamp(
        300,
        1200,
      );
      return await _runDetectFlow(
        aiOrchestrator,
        pipeline,
        processFrom: processFrom,
        processTo: processTo,
        extraProcessRanges: extraProcessRanges,
        userSetProcessRange: userSetProcessRange,
        onProcessWindowAdjusted: onProcessWindowAdjusted,
        onProgress: onProgress,
        onSegments: onSegments,
        forceRefresh: forceRefresh,
        clipInstruction: clipInstruction,
      ).timeout(
        Duration(seconds: overallSec),
        onTimeout: () => throw TimeoutException(
          'Deteksi timeout. Coba rentang lebih pendek.',
        ),
      );
    } on _DetectCancelled {
      state = state.copyWith(autoDetecting: false);
      return 'Dibatalkan.';
    } on TimeoutException catch (e) {
      state = state.copyWith(autoDetecting: false);
      return 'Deteksi gagal: $e';
    } catch (e) {
      state = state.copyWith(autoDetecting: false);
      if (_detectCancelled) return 'Dibatalkan.';
      return 'Deteksi gagal: $e';
    }
  }

  /// Cari momen baru tanpa hapus klip lama / tanpa re-transcribe.
  Future<String?> detectMoreClips({
    required AiOrchestrator aiOrchestrator,
    required VideoPipeline pipeline,
    DetectProgressCallback? onProgress,
    DetectSegmentsCallback? onSegments,
    String? clipInstruction,
  }) async {
    if (!state.hasAnyAiKey || state.localPath == null) {
      return 'Pilih video & siapkan AI di Pengaturan '
          '(API key Groq/Gemini, atau model lokal Whisper).';
    }
    final existing = List<ClipSegment>.from(state.segments);
    if (existing.isEmpty) {
      return detectAutoClips(
        aiOrchestrator: aiOrchestrator,
        pipeline: pipeline,
        onProgress: onProgress,
        onSegments: onSegments,
        clipInstruction: clipInstruction,
      );
    }
    final transcript = state.processWindowTranscript;
    if (transcript == null || transcript.cues.isEmpty) {
      return 'Belum ada transkrip. Jalankan deteksi AI dulu.';
    }

    _detectCancelled = false;
    pipeline.resetCancelFlag();
    state = state.copyWith(autoDetecting: true);
    final instruction = (clipInstruction ?? '').trim();
    final hasInstruction = instruction.isNotEmpty;

    void reportGenerate(double p, String label) => onProgress?.call(
      DetectProgressUpdate(
        DetectProgressStage.generateClips,
        p.clamp(0.0, 1.0),
        label,
      ),
    );

    try {
      reportGenerate(
        0.1,
        hasInstruction
            ? 'Mencari momen sesuai instruksi…'
            : 'Mencari momen baru…',
      );
      final timeOffset = state.cachedProcessFrom ?? Duration.zero;
      final windowEnd =
          state.cachedProcessTo ??
          state.sourceInfo?.duration ??
          Duration.zero;
      final windowLen = windowEnd > timeOffset
          ? windowEnd - timeOffset
          : (state.sourceInfo?.duration ?? const Duration(minutes: 10));
      final videoLen = state.sourceInfo?.duration;

      final excludeRanges = <(Duration, Duration)>[
        for (final seg in existing)
          if (seg.start != null && seg.end != null && seg.end! > seg.start!)
            (seg.start! - timeOffset, seg.end! - timeOffset),
      ];

      final stamped = transcript.toTimestampedTranscript();
      List<ClipSegment> hooks;
      try {
        if (KlippodAi.instance.enabled && hasInstruction) {
          state = state.copyWith(autoDetecting: false);
          return 'Kosongkan arahan untuk mencari hook baru atau pilih AI pribadi.';
        }
        hooks = KlippodAi.instance.enabled
            ? await KlippodAi.instance.more(transcript,excludeRanges)
            : await aiOrchestrator.suggestHooks(
          transcript: stamped,
          transcriptResult: transcript,
          videoDuration: windowLen,
          groqApiKey: state.groqApiKey,
          geminiApiKey: state.geminiApiKey,
          openrouterApiKey: state.openrouterApiKey,
          groqModel: GroqService.normalizeClipModelId(state.selectedClipModel),
          promptMode: state.aiOutputMode == AiOutputMode.recap
              ? GroqPromptMode.recap
              : state.groqPromptMode,
          engine: state.autoClipEngine,
          clipDurationHint: '30-180 detik (maks 3 menit), momen BARU saja',
          youtubeUrl: state.sourceYoutubeUrl,
          minClips: 3,
          maxClips: 5,
          excludeRanges: excludeRanges,
          customPrompt: hasInstruction ? instruction : null,
            openAiCompatible: state.useOpenAiCompatible &&
                    state.openAiCompatibleApiKey.trim().isNotEmpty
                ? (
                    baseUrl: state.openAiCompatibleBaseUrl,
                    apiKey: state.openAiCompatibleApiKey,
                    model: state.openAiCompatibleModel,
                  )
                : null,
        );
      } catch (e) {
        state = state.copyWith(autoDetecting: false);
        return 'Gagal cari klip lagi: $e';
      }
      _throwIfDetectCancelled();

      reportGenerate(0.55, 'Menyaring overlap…');
      final maxClip = const Duration(minutes: 3);
      final filtered = <ClipSegment>[];
      for (final hook in hooks) {
        var start = (hook.start ?? Duration.zero) + timeOffset;
        var end = (hook.end ?? start + const Duration(seconds: 45)) + timeOffset;
        if (videoLen != null) {
          if (start.isNegative) start = Duration.zero;
          if (end > videoLen) end = videoLen;
        }
        if (end <= start) continue;
        if (end - start > maxClip) end = start + maxClip;
        final overlapsOld = existing.any((old) {
          if (old.start == null || old.end == null) return false;
          return overlapsMoreThan(start, end, old.start!, old.end!);
        });
        if (overlapsOld) continue;
        final overlapsNew = filtered.any((n) {
          if (n.start == null || n.end == null) return false;
          return overlapsMoreThan(start, end, n.start!, n.end!);
        });
        if (overlapsNew) continue;
        filtered.add(
          enrichSegmentVirality(
            hook.copyWith(
              start: start,
              end: end,
              enabled: true,
            ),
            incomplete: false,
          ),
        );
        if (filtered.length >= 5) break;
      }

      if (filtered.isEmpty) {
        state = state.copyWith(autoDetecting: false, segments: existing);
        return KlippodAi.instance.enabled
            ? 'Tidak ada momen baru. Saldo tidak dipotong.'
            : 'Tidak ada momen baru';
      }

      final merged = <ClipSegment>[
        ...existing,
        ...filtered,
      ];
      final renumbered = [
        for (var i = 0; i < merged.length; i++) merged[i].copyWith(index: i),
      ];
      state = state.copyWith(
        autoDetecting: false,
        segments: renumbered,
        clipCount: renumbered.length,
        mode: ClipMode.auto,
      );
      onSegments?.call(List<ClipSegment>.unmodifiable(renumbered));
      reportGenerate(1.0, '+${filtered.length} klip baru');
      _persistProject();
      return null;
    } on _DetectCancelled {
      state = state.copyWith(autoDetecting: false, segments: existing);
      return 'Dibatalkan.';
    } catch (e) {
      state = state.copyWith(autoDetecting: false, segments: existing);
      return 'Gagal cari klip lagi: $e';
    }
  }

  Future<String?> applyOwnAiPaste(String paste) async {
    final transcript = state.processWindowTranscript;
    final timeOffset = state.cachedProcessFrom ?? Duration.zero;
    final windowEnd =
        state.cachedProcessTo ?? state.sourceInfo?.duration ?? Duration.zero;
    if (transcript == null) {
      return 'Transkrip belum ada. Jalankan transcribe dulu.';
    }
    final windowLen = windowEnd > timeOffset
        ? windowEnd - timeOffset
        : (state.sourceInfo?.duration ?? const Duration(minutes: 10));
    final parsed = parseOwnAiClipPaste(paste, windowLen);
    if (!parsed.ok) return parsed.error;

    var hooks = parsed.clips
        .map(
          (h) => h.copyWith(
            start: (h.start ?? Duration.zero) + timeOffset,
            end: (h.end ?? Duration.zero) + timeOffset,
          ),
        )
        .toList();
    if (hooks.isEmpty) return 'Tidak ada clip valid.';

    final clipPreset = state.aiClipDurationPreset;
    hooks = groundClipTitles(
      extendClipsToPayoff(hooks, transcript, preset: clipPreset),
      transcript,
    );
    hooks = hooks.take(10).toList();

    final videoLen = state.sourceInfo?.duration;
    Duration clampToVideo(Duration value) {
      if (videoLen == null) return value;
      if (value.isNegative) return Duration.zero;
      if (value > videoLen) return videoLen;
      return value;
    }

    final segments = hooks.asMap().entries.map((entry) {
      var safeStart = entry.value.start ?? timeOffset;
      var safeEnd = entry.value.end ?? safeStart + clipPreset.minDuration;
      safeStart = clampToVideo(safeStart);
      safeEnd = clampToVideo(safeEnd);
      if (safeEnd <= safeStart) {
        safeEnd = safeStart + const Duration(seconds: 1);
      }
      if (safeEnd > windowEnd) safeEnd = windowEnd;
      return enrichSegmentVirality(
        entry.value.copyWith(
          index: entry.key,
          start: safeStart,
          end: safeEnd,
          enabled: true,
        ),
        incomplete: false,
      );
    }).toList();

    state = state.copyWith(
      segments: segments,
      clipCount: segments.length,
      mode: ClipMode.auto,
      ownAiWaiting: false,
      ownAiExportText: null,
      autoDetecting: false,
    );
    return null;
  }

  /// Cari kata/kalimat di transkrip yang sudah ada (lokal, tanpa AI) → jadi segmen klip.
  /// Return pesan error / info, atau null kalau hits diterapkan.
  String? applyTranscriptSearch(String query) {
    final q = query.trim();
    if (q.isEmpty) return 'Ketik kata atau kalimat yang mau dicari.';
    if (state.localPath == null) return 'Belum ada video sumber.';
    final transcript = state.processWindowTranscript;
    if (transcript == null || transcript.cues.isEmpty) {
      return 'Belum ada transkrip. Jalankan transkripsi (Whisper) dulu lewat '
          'tab Klip AI / "Buat klip dalam 1 klik", lalu cari lagi.';
    }
    final timeOffset = state.cachedProcessFrom ?? Duration.zero;
    final videoLen = state.sourceInfo?.duration;
    double? durationSec;
    if (videoLen != null && videoLen > timeOffset) {
      durationSec = (videoLen - timeOffset).inMicroseconds / 1000000.0;
    }

    final hits = searchTranscriptClips(
      transcript.cues,
      q,
      windowSec: 60,
      maxResults: 20,
      durationSec: durationSec,
    );
    if (hits.isEmpty) {
      return 'Tidak ketemu untuk “$q”. Coba kata lain.';
    }

    final segments = <ClipSegment>[
      for (var i = 0; i < hits.length; i++)
        ClipSegment(
          index: i,
          start: hits[i].startDuration + timeOffset,
          end: hits[i].endDuration + timeOffset,
          enabled: true,
          caption: hits[i].hookText,
          hookScore: hits[i].score.toDouble(),
          viralityReason: hits[i].viralityReason,
        ),
    ];

    state = state.copyWith(
      segments: segments,
      clipCount: segments.length,
      mode: ClipMode.search,
      transcriptCache: _buildPerSegmentTranscriptCache(
        transcript,
        segments,
        timeOffset,
      ),
      autoDetecting: false,
    );
    _persistProject();
    return null;
  }

  void _throwIfDetectCancelled() {
    if (_detectCancelled) throw const _DetectCancelled();
  }

  /// Ekstrak audio mono untuk ASR.
  /// [forLocalWhisper]: WAV PCM (hindari m4a→wav bolak-balik).
  Future<(File, Duration, String?)> _extractGroqSafeAudio({
    required VideoPipeline pipeline,
    required File source,
    required Duration start,
    required Duration initialSpan,
    bool forLocalWhisper = false,
    void Function(double fraction, String label)? onProgress,
    bool Function()? isCancelled,
  }) async {
    var span = capGroqProcessSpan(initialSpan);
    if (span <= Duration.zero) {
      throw Exception('Rentang proses terlalu pendek untuk transkripsi.');
    }

    final limit = forLocalWhisper
        ? 200 *
              1024 *
              1024 // WAV 16k mono ~ panjang; longgar untuk lokal
        : (kGroqMaxAudioUploadBytes - kGroqAudioBytesSafetyMargin);
    String? trimNotice;
    final initialCapped = span < initialSpan;
    if (initialCapped) {
      trimNotice = forLocalWhisper
          ? 'Rentang dipangkas ke ${formatGroqDurationLabel(span)} '
                '(batas proses audio).'
          : 'Rentang dipangkas otomatis ke ${formatGroqDurationLabel(span)} agar audio ≤25 MB.';
    }

    for (var attempt = 0; attempt < 6; attempt++) {
      if (isCancelled?.call() == true) {
        throw const _DetectCancelled();
      }
      final audio = await pipeline.extractAudioSegment(
        source,
        start: start,
        duration: span,
        mono16k: true,
        asWavPcm: forLocalWhisper,
        isCancelled: isCancelled,
        onProgress: (f) {
          final pct = (f * 100).round().clamp(0, 100);
          final label = attempt == 0
              ? 'Mengekstrak audio… $pct%'
              : 'Mengekstrak ulang (${attempt + 1})… $pct%';
          onProgress?.call(f.clamp(0.0, 1.0), label);
        },
      );
      final bytes = await audio.length();
      if (bytes <= limit) {
        if (attempt > 0) {
          trimNotice = forLocalWhisper
              ? 'Rentang dipangkas ke ${formatGroqDurationLabel(span)} karena file audio terlalu besar.'
              : 'Rentang dipangkas otomatis ke ${formatGroqDurationLabel(span)} agar audio ≤25 MB.';
        }
        onProgress?.call(1, 'Ekstrak audio selesai');
        return (audio, span, trimNotice);
      }
      await audio.delete();

      final ratio = (limit / bytes) * 0.9;
      final newMs = (span.inMilliseconds * ratio).round().clamp(
        30 * 1000,
        span.inMilliseconds - 1000,
      );
      if (newMs >= span.inMilliseconds) break;
      span = Duration(milliseconds: newMs);
      onProgress?.call(0, 'Audio terlalu besar — menyesuaikan rentang…');
    }

    throw Exception(
      forLocalWhisper
          ? 'Audio terlalu besar untuk model lokal. Perpendek rentang proses.'
          : 'Audio masih terlalu besar untuk Groq (>${(kGroqMaxAudioUploadBytes / (1024 * 1024)).toStringAsFixed(0)} MB). '
                'Coba rentang proses lebih pendek.',
    );
  }

  Future<String?> _runDetectManualMultiRanges(
    AiOrchestrator aiOrchestrator,
    VideoPipeline pipeline, {
    required List<(Duration, Duration)> ranges,
    required File file,
    required Duration duration,
    required String cacheKey,
    required Duration timeOffset,
    void Function(String message)? onProcessWindowAdjusted,
    DetectProgressCallback? onProgress,
    DetectSegmentsCallback? onSegments,
    required String? clipInstruction,
    required void Function(double p, String label) reportTranscribe,
    required void Function(double p, String label) reportGenerate,
  }) async {
    final instruction = (clipInstruction ?? '').trim();
    final hasInstruction = instruction.isNotEmpty;
    final clipPreset = state.aiClipDurationPreset;
    final presetMin = clipPreset.minDuration;
    final presetMax = clipPreset.maxDuration;
    final total = ranges.length;
    final allCues = <SubtitleCue>[];
    final textParts = <String>[];
    final picked = <ClipSegment>[];

    Duration clampToVideo(Duration value) {
      if (duration == Duration.zero) return value;
      if (value.isNegative) return Duration.zero;
      if (value > duration) return duration;
      return value;
    }

    for (var i = 0; i < total; i++) {
      _throwIfDetectCancelled();
      final wStart = ranges[i].$1;
      final wEnd = ranges[i].$2;
      var wSpan = wEnd - wStart;
      if (wSpan <= Duration.zero) continue;
      final partLabel = 'Rentang ${i + 1}/$total · ';

      Future<(File, Duration, String?)> extractOnce() =>
          _extractGroqSafeAudio(
            pipeline: pipeline,
            source: file,
            start: wStart,
            initialSpan: wSpan,
            forLocalWhisper: false,
            isCancelled: () => _detectCancelled,
            onProgress: (f, label) {
              final base = 0.02 + (i / total) * 0.82;
              final slice = 0.82 / total;
              reportTranscribe(
                base + f.clamp(0.0, 1.0) * slice * 0.35,
                '$partLabel$label',
              );
            },
          );

      reportTranscribe(
        0.02 + (i / total) * 0.82,
        '${partLabel}Menyiapkan ekstrak audio…',
      );
      var extracted = await extractOnce();
      var audioForAsr = extracted.$1;
      wSpan = extracted.$2;
      if (extracted.$3 != null) {
        onProcessWindowAdjusted?.call('$partLabel${extracted.$3}');
      }
      _throwIfDetectCancelled();

      final cloudHint = state.groqApiKey.trim().isNotEmpty
          ? 'Groq'
          : (state.geminiApiKey.trim().isNotEmpty ? 'Gemini' : 'AI');
      final transcribeTimeout = Duration(
        seconds: (120 + wSpan.inSeconds * 2).clamp(120, 900),
      );
      reportTranscribe(
        0.02 + ((i + 0.35) / total) * 0.82,
        '${partLabel}Mentranskripsi · $cloudHint…',
      );

      TranscriptResult partResult;
      try {
        partResult = await aiOrchestrator.transcribeAudio(
          audioFile: audioForAsr,
          groqApiKey: state.groqApiKey,
          geminiApiKey: state.geminiApiKey,
          groqModel: GroqService.defaultTranscriptionModel,
          requestTimeout: transcribeTimeout,
          sourceLanguage: state.sourceLanguage,
          promptHint: buildTranscriptionDictionaryPrompt(state.wordDictionary),
          onProgress: (p, label, provider) {
            final shown = provider.trim().isEmpty ? label : '$label · $provider';
            final base = 0.02 + ((i + 0.35) / total) * 0.82;
            final slice = 0.82 / total;
            reportTranscribe(base + p.clamp(0.0, 1.0) * slice * 0.55, '$partLabel$shown');
          },
          onFallbackToLocal: (msg) {
            onProcessWindowAdjusted?.call('$partLabel$msg');
          },
        );
      } finally {
        if (await audioForAsr.exists()) await audioForAsr.delete();
      }
      _throwIfDetectCancelled();

      for (final cue in partResult.cues) {
        allCues.add(
          SubtitleCue(
            start: wStart + cue.start,
            end: wStart + cue.end,
            text: cue.text,
            wordTimings: cue.wordTimings
                ?.map(
                  (w) => SubtitleWordTiming(
                    word: w.word,
                    start: wStart + w.start,
                    end: wStart + w.end,
                  ),
                )
                .toList(),
          ),
        );
      }
      if (partResult.text.trim().isNotEmpty) {
        textParts.add(partResult.text.trim());
      }

      reportTranscribe(
        0.02 + ((i + 0.7) / total) * 0.82,
        '${partLabel}Mencari klip terbaik…',
      );

      final rangeHint =
          'WAJIB: kembalikan tepat 1 klip terbaik yang SELURUHNYA berada di rentang '
          '${formatTimeRangeClock(wStart)}–${formatTimeRangeClock(wEnd)} (maks 3 menit).';
      final customPrompt = [
        if (hasInstruction) instruction,
        rangeHint,
      ].join('\n');

      final stamped = partResult.toTimestampedTranscript();
      List<ClipSegment> hooks;
      try {
        hooks = await aiOrchestrator
            .suggestHooks(
              transcript: stamped,
              transcriptResult: partResult,
              videoDuration: wSpan,
              groqApiKey: state.groqApiKey,
              geminiApiKey: state.geminiApiKey,
              openrouterApiKey: state.openrouterApiKey,
              groqModel: GroqService.normalizeClipModelId(state.selectedClipModel),
              promptMode: state.aiOutputMode == AiOutputMode.recap
                  ? GroqPromptMode.recap
                  : state.groqPromptMode,
              engine: state.autoClipEngine,
              clipDurationHint: clipPreset.aiPromptHint,
              youtubeUrl: state.sourceYoutubeUrl,
              minClips: 1,
              maxClips: 1,
              customPrompt: customPrompt,
              openAiCompatible: state.useOpenAiCompatible &&
                      state.openAiCompatibleApiKey.trim().isNotEmpty
                  ? (
                      baseUrl: state.openAiCompatibleBaseUrl,
                      apiKey: state.openAiCompatibleApiKey,
                      model: state.openAiCompatibleModel,
                    )
                  : null,
            )
            .timeout(
              const Duration(seconds: 300),
              onTimeout: () =>
                  throw Exception('AI lama merespons (>300s). Coba lagi.'),
            );
      } catch (_) {
        hooks = const [];
      }

      if (hooks.isEmpty) {
        hooks = suggestHooksHeuristic(
          transcript: partResult,
          videoDuration: wSpan,
          clipDurationHint: clipPreset.aiPromptHint,
          maxClips: 1,
        );
      }

      if (hooks.isEmpty) continue;
      var hook = hooks.first;
      hook = groundClipTitles(
        extendClipsToPayoff([hook], partResult, preset: clipPreset),
        partResult,
      ).first;

      var safeStart = (hook.start ?? Duration.zero) + wStart;
      var safeEnd = (hook.end ?? safeStart + presetMin) + wStart;
      safeStart = clampToVideo(safeStart);
      safeEnd = clampToVideo(safeEnd);
      if (safeStart < wStart) safeStart = wStart;
      if (safeEnd > wEnd) safeEnd = wEnd;
      if (safeEnd <= safeStart) {
        safeEnd = safeStart + const Duration(seconds: kMinRangeSec);
        if (safeEnd > wEnd) safeEnd = wEnd;
      }
      final maxEnd = safeStart + presetMax;
      if (safeEnd > maxEnd) safeEnd = maxEnd;
      if (safeEnd > wEnd) safeEnd = wEnd;

      final relForCheck = ClipSegment(
        index: i,
        start: safeStart - wStart,
        end: safeEnd - wStart,
        caption: hook.caption,
      );
      picked.add(
        enrichSegmentVirality(
          hook.copyWith(
            index: i,
            start: safeStart,
            end: safeEnd,
            enabled: true,
          ),
          incomplete: clipWindowLooksIncomplete(relForCheck, partResult),
        ),
      );

      reportGenerate(
        0.1 + ((i + 1) / total) * 0.85,
        '${partLabel}Klip siap',
      );
    }

    reportTranscribe(1.0, 'Transkripsi selesai');

    if (picked.isEmpty) {
      state = state.copyWith(autoDetecting: false);
      return 'AI tidak menemukan hook di rentang yang dipilih.';
    }

    allCues.sort((a, b) => a.start.compareTo(b.start));
    var transcript = TranscriptResult(
      text: textParts.join('\n'),
      cues: allCues,
    );

    if (state.subtitleTranslateTarget != SubtitleTranslateTarget.auto) {
      reportTranscribe(0.88, 'Menerjemahkan subtitle…');
      transcript = await aiOrchestrator.translateTranscript(
        source: transcript,
        target: state.subtitleTranslateTarget,
        groqApiKey: state.groqApiKey,
        geminiApiKey: state.geminiApiKey,
        onBatchProgress: (done, total, provider) {
          final p = 0.88 + (0.12 * done / total);
          reportTranscribe(p, 'Terjemahan $done/$total ($provider)…');
        },
      );
    }

    final windowEnd = ranges.last.$2;
    state = state.copyWith(
      autoDetectCacheKey: cacheKey,
      processWindowTranscript: transcript,
      cachedProcessFrom: timeOffset,
      cachedProcessTo: windowEnd,
    );

    final reindexed = [
      for (var j = 0; j < picked.length; j++) picked[j].copyWith(index: j),
    ];
    onSegments?.call(List<ClipSegment>.unmodifiable(reindexed));
    state = state.copyWith(
      autoDetecting: false,
      segments: reindexed,
      clipCount: reindexed.length,
      mode: ClipMode.auto,
      autoDetectCacheKey: cacheKey,
      processWindowTranscript: transcript,
      cachedProcessFrom: timeOffset,
      cachedProcessTo: windowEnd,
      transcriptCache: _buildPerSegmentTranscriptCache(transcript, reindexed, timeOffset),
    );
    _persistProject();
    reportGenerate(1.0, '${reindexed.length} klip multi-rentang siap');
    return null;
  }

  Future<String?> _runDetectFlow(
    AiOrchestrator aiOrchestrator,
    VideoPipeline pipeline, {
    Duration? processFrom,
    Duration? processTo,
    List<(Duration, Duration)>? extraProcessRanges,
    bool userSetProcessRange = false,
    void Function(String message)? onProcessWindowAdjusted,
    DetectProgressCallback? onProgress,
    DetectSegmentsCallback? onSegments,
    bool forceRefresh = false,
    String? clipInstruction,
  }) async {
    final instruction = (clipInstruction ?? '').trim();
    final hasInstruction = instruction.isNotEmpty;
    final generateLabel = hasInstruction
        ? 'Mencari momen sesuai instruksi…'
        : 'Mencari hook AI…';

    void reportTranscribe(double p, String label) => onProgress?.call(
      DetectProgressUpdate(
        DetectProgressStage.transcribe,
        p.clamp(0.0, 1.0),
        label,
      ),
    );

    void reportGenerate(double p, String label) => onProgress?.call(
      DetectProgressUpdate(
        DetectProgressStage.generateClips,
        p.clamp(0.0, 1.0),
        label,
      ),
    );

    var displayedTranscribe = 0.01;
    void bumpTranscribe(double p, String label) {
      // Selalu update label; progress hanya maju (jangan mundur).
      if (p > displayedTranscribe) {
        displayedTranscribe = p;
      }
      reportTranscribe(displayedTranscribe, label);
    }

    bumpTranscribe(
      0.01,
      hasInstruction ? 'Mentranskrip audio…' : 'Menyiapkan…',
    );

    final file = File(state.localPath!);
    VideoSourceInfo info;
    info = await pipeline.useLocalSource(file);
    final duration = info.duration;

    // Tentukan rentang yang mau diproses. Video >52 mnt tanpa short-range
    // paksa → multi-window (claim tetap ≤52 mnt per bagian AI).
    final from = processFrom;
    final to = processTo;
    final extraRanges = extraProcessRanges ?? const <(Duration, Duration)>[];
    final hasExplicit = from != null && to != null && to > from;
    final explicitSpan = hasExplicit ? to - from : Duration.zero;
    final useSingleWindow =
        extraRanges.isEmpty &&
        (!hasExplicit ||
            (userSetProcessRange && explicitSpan <= kGroqMaxProcessDuration));

    late final Duration audioStart;
    late Duration audioDuration;
    late Duration windowEnd;
    late final List<(Duration start, Duration end)> processWindows;
    var manualMultiRangeMode = false;

    if (extraRanges.isNotEmpty && hasExplicit) {
      final check = validateAiRanges([(from, to), ...extraRanges], duration);
      if (check is AiRangesInvalid) {
        state = state.copyWith(autoDetecting: false);
        return check.error;
      }
      final valid = check as AiRangesValid;
      processWindows = valid.ranges;
      manualMultiRangeMode = valid.ranges.length > 1;
      audioStart = valid.ranges.first.$1;
      windowEnd = valid.ranges.last.$2;
      audioDuration = valid.totalSpan;
      if (manualMultiRangeMode) {
        onProcessWindowAdjusted?.call(
          'Multi-rentang: 1 klip AI per rentang (${valid.ranges.length} rentang).',
        );
      }
    } else if (useSingleWindow &&
        (userSetProcessRange ||
            duration <= kGroqMaxProcessDuration ||
            hasExplicit)) {
      final resolvedWindow = resolveGroqProcessWindow(
        videoDuration: duration,
        processFrom: processFrom,
        processTo: processTo,
        userSetRange: userSetProcessRange,
      );
      if (resolvedWindow.trimNotice != null) {
        onProcessWindowAdjusted?.call(resolvedWindow.trimNotice!);
      }
      audioStart = resolvedWindow.start;
      audioDuration = resolvedWindow.span;
      windowEnd = resolvedWindow.end;
      processWindows = [(audioStart, windowEnd)];
    } else {
      final rangeStart = hasExplicit ? from : Duration.zero;
      var rangeEnd = hasExplicit ? to : duration;
      if (rangeEnd > duration) rangeEnd = duration;
      if (rangeStart.isNegative || rangeEnd <= rangeStart) {
        final resolvedWindow = resolveGroqProcessWindow(
          videoDuration: duration,
          processFrom: processFrom,
          processTo: processTo,
          userSetRange: userSetProcessRange,
        );
        audioStart = resolvedWindow.start;
        audioDuration = resolvedWindow.span;
        windowEnd = resolvedWindow.end;
        processWindows = [(audioStart, windowEnd)];
      } else {
        processWindows = splitProcessWindows(
          rangeStart: rangeStart,
          rangeEnd: rangeEnd,
          maxSpan: kGroqMaxProcessDuration,
          overlap: const Duration(seconds: 10),
        );
        audioStart = processWindows.first.$1;
        windowEnd = processWindows.last.$2;
        audioDuration = windowEnd - audioStart;
        if (processWindows.length > 1) {
          onProcessWindowAdjusted?.call(
            'Video panjang — transkrip ${processWindows.length} bagian '
            '(maks ${formatGroqDurationLabel(kGroqMaxProcessDuration)} per bagian).',
          );
        } else {
          final resolvedWindow = resolveGroqProcessWindow(
            videoDuration: duration,
            processFrom: processFrom,
            processTo: processTo,
            userSetRange: userSetProcessRange,
          );
          if (resolvedWindow.trimNotice != null) {
            onProcessWindowAdjusted?.call(resolvedWindow.trimNotice!);
          }
        }
      }
    }
    final timeOffset = audioStart;
    final cacheKey = _buildAutoDetectCacheKey(
      audioStart,
      windowEnd,
      manualRanges: manualMultiRangeMode ? processWindows : null,
    );
    final cacheHit = !forceRefresh && state.autoDetectCacheKey == cacheKey;

    if (cacheHit) {
      final savedSegs = _validAutoSegments(state.segments);
      if (savedSegs.isNotEmpty) {
        reportTranscribe(1.0, 'Pakai transkripsi & klip tersimpan');
        reportGenerate(1.0, '${savedSegs.length} klip tersimpan');
        onSegments?.call(List<ClipSegment>.unmodifiable(savedSegs));
        state = state.copyWith(
          autoDetecting: false,
          clipCount: savedSegs.length,
          mode: ClipMode.auto,
        );
        _persistProject();
        return null;
      }
    }

    final credit=KlippodAi.instance.enabled;
    if(credit&&(manualMultiRangeMode||hasInstruction||state.subtitleTranslateTarget!=SubtitleTranslateTarget.auto)){
      state=state.copyWith(autoDetecting:false);
      return 'Klippod AI memakai satu rentang, bahasa asli dan pencarian otomatis. Untuk arahan khusus, multi-rentang atau terjemahan, matikan menit AI dan pakai API key pribadi.';
    }
    if (manualMultiRangeMode) {
      if (state.aiOutputMode == AiOutputMode.recap) {
        state = state.copyWith(autoDetecting: false);
        return 'Mode recap belum mendukung multi-rentang.';
      }
      final usingLocalOnly =
          state.localWhisperReady &&
          state.groqApiKey.trim().isEmpty &&
          state.geminiApiKey.trim().isEmpty;
      if (usingLocalOnly) {
        state = state.copyWith(autoDetecting: false);
        return 'Multi-rentang membutuhkan API Groq atau Gemini.';
      }
      return _runDetectManualMultiRanges(
        aiOrchestrator,
        pipeline,
        ranges: processWindows,
        file: file,
        duration: duration,
        cacheKey: cacheKey,
        timeOffset: timeOffset,
        onProcessWindowAdjusted: onProcessWindowAdjusted,
        onProgress: onProgress,
        onSegments: onSegments,
        clipInstruction: clipInstruction,
        reportTranscribe: reportTranscribe,
        reportGenerate: reportGenerate,
      );
    }

    late TranscriptResult transcript;
    var skipTranscribe = false;

    List<ClipSegment>? creditClips;
    if(credit){
      final result=await KlippodAi.instance.analyze(file,audioStart,audioDuration,
        count:clipCountBounds(state.aiClipCountPreset).max,check:_throwIfDetectCancelled,
        progress:(p,label)=>reportTranscribe(p,label));
      _throwIfDetectCancelled();
      transcript=result.transcript;
      creditClips=result.clips;
      skipTranscribe=true;
      state=state.copyWith(autoDetectCacheKey:cacheKey,processWindowTranscript:transcript,cachedProcessFrom:audioStart,cachedProcessTo:windowEnd);
    }else if (cacheHit && state.processWindowTranscript != null) {
      transcript = state.processWindowTranscript!;
      skipTranscribe = true;
      reportTranscribe(1.0, 'Pakai transkripsi tersimpan');
      _throwIfDetectCancelled();
    }

    if (!skipTranscribe) {
      _throwIfDetectCancelled();

      final usingLocalOnly =
          state.localWhisperReady &&
          state.groqApiKey.trim().isEmpty &&
          state.geminiApiKey.trim().isEmpty;

      // Lokal: scan volume/jeda → transcript HANYA kandidat pendek → skor teks.
      // Bukan full-video Whisper (lambat), tapi hook tetap ada analisa isi.
      if (usingLocalOnly) {
        _throwIfDetectCancelled();

        final clipPreset = state.aiClipDurationPreset;
        bumpTranscribe(0.15, 'Menganalisis volume & jeda…');
        final scanner = AudioHookScanner();
        final scan = await scanner.scan(
          sourcePath: file.path,
          windowStart: audioStart,
          windowEnd: audioStart + audioDuration,
          minClip: clipPreset.minDuration,
          maxClip: clipPreset.maxDuration,
          maxCandidates: 4,
        );
        _throwIfDetectCancelled();

        final notable = scan.events
            .where((e) => e.kind == 'silence_start' || e.kind == 'silence_end')
            .take(6)
            .toList();
        for (var i = 0; i < notable.length; i++) {
          bumpTranscribe(0.18 + (i + 1) * 0.03, notable[i].label);
        }

        final candidates = scan.candidates;
        if (candidates.isEmpty) {
          throw Exception(
            'Tidak menemukan titik hook dari audio. Coba video yang ada omongan.',
          );
        }
        bumpTranscribe(
          0.40,
          'Kandidat ${candidates.length} titik — transkripsi + analisa teks…',
        );

        final allCues = <SubtitleCue>[];
        final textParts = <String>[];
        final audioFallback = <ClipSegment>[];

        for (var i = 0; i < candidates.length; i++) {
          _throwIfDetectCancelled();
          final c = candidates[i];
          final relStart = c.start - audioStart;
          final span = c.span;
          final base = 0.42 + (i / candidates.length) * 0.48;
          final spanProg = 0.48 / candidates.length;
          bumpTranscribe(
            base,
            'Transkripsi ${i + 1}/${candidates.length} · ${c.reason}',
          );

          File? piece;
          try {
            piece = await pipeline.extractAudioSegment(
              file,
              start: c.start,
              duration: span,
              mono16k: true,
              asWavPcm: true,
              isCancelled: () => _detectCancelled,
              onProgress: (f) {
                final pct = (f * 100).round().clamp(0, 100);
                bumpTranscribe(
                  base + f * spanProg * 0.15,
                  'Mengekstrak potongan ${i + 1}/${candidates.length}… $pct%',
                );
              },
            );
            final pieceResult = await aiOrchestrator
                .transcribeAudio(
                  audioFile: piece,
                  groqApiKey: '',
                  geminiApiKey: '',
                  groqModel: GroqService.defaultTranscriptionModel,
                  requestTimeout: Duration(
                    seconds: (60 + span.inSeconds * 3).clamp(60, 240),
                  ),
                  onProgress: (p, label, provider) {
                    final frac = p.clamp(0.0, 1.0);
                    bumpTranscribe(
                      base + frac * spanProg * 0.95,
                      '$label · $provider (${i + 1}/${candidates.length})',
                    );
                  },
                )
                .timeout(
                  Duration(seconds: (90 + span.inSeconds * 4).clamp(90, 300)),
                  onTimeout: () => throw TimeoutException(
                    'Transkripsi potongan ${i + 1} timeout',
                  ),
                );
            for (final cue in pieceResult.cues) {
              allCues.add(
                SubtitleCue(
                  start: relStart + cue.start,
                  end: relStart + cue.end,
                  text: cue.text,
                ),
              );
            }
            final caption = pieceResult.text.trim().isNotEmpty
                ? pieceResult.text.trim()
                : c.reason;
            textParts.add(caption);
            audioFallback.add(
              ClipSegment(
                index: i,
                start: relStart,
                end: relStart + span,
                enabled: true,
                caption: caption.length > 48
                    ? '${caption.substring(0, 46)}…'
                    : caption,
              ),
            );
          } catch (e) {
            debugPrint('Lokal candidate $i gagal: $e');
            audioFallback.add(
              ClipSegment(
                index: i,
                start: relStart,
                end: relStart + span,
                enabled: true,
                caption: c.reason,
              ),
            );
          } finally {
            if (piece != null && await piece.exists()) {
              await piece.delete();
            }
          }
        }

        transcript = TranscriptResult(
          text: textParts.join('\n'),
          cues: allCues,
        );
        reportTranscribe(0.92, 'Analisa teks hook…');

        final windowLen = audioDuration;
        var hookSegs = suggestHooksHeuristic(
          transcript: transcript,
          videoDuration: windowLen,
          clipDurationHint: clipPreset.aiPromptHint,
          maxClips: 8,
        );
        // Kalau skor teks kosong, pakai kandidat audio + caption transcript.
        if (hookSegs.isEmpty) {
          hookSegs = audioFallback;
        }
        reportTranscribe(1.0, 'Transkripsi & analisa selesai');

        state = state.copyWith(
          autoDetectCacheKey: cacheKey,
          processWindowTranscript: transcript,
          cachedProcessFrom: timeOffset,
          cachedProcessTo: windowEnd,
        );

        var limitedHooks = hookSegs.take(10).toList();
        if (limitedHooks.isEmpty) {
          state = state.copyWith(autoDetecting: false);
          return 'Tidak menemukan hook dari audio + teks.';
        }
        limitedHooks = groundClipTitles(
          extendClipsToPayoff(limitedHooks, transcript, preset: clipPreset),
          transcript,
        );

        reportGenerate(0.52, 'Menyusun ${limitedHooks.length} klip…');
        final videoLen = duration == Duration.zero ? null : duration;
        Duration clampToVideo(Duration value) {
          if (videoLen == null) return value;
          if (value.isNegative) return Duration.zero;
          if (value > videoLen) return videoLen;
          return value;
        }

        final sanitized = limitedHooks.asMap().entries.map((entry) {
          final seg = entry.value;
          var safeStart = (seg.start ?? Duration.zero) + timeOffset;
          var safeEnd =
              (seg.end ?? safeStart + clipPreset.minDuration) + timeOffset;
          safeStart = clampToVideo(safeStart);
          safeEnd = clampToVideo(safeEnd);
          if (safeEnd <= safeStart) {
            safeEnd = safeStart + const Duration(seconds: 1);
          }
          if (safeEnd > windowEnd) safeEnd = windowEnd;
          if (safeStart < timeOffset) safeStart = timeOffset;
          final maxEnd = safeStart + clipPreset.maxDuration;
          if (safeEnd > maxEnd) safeEnd = maxEnd;
          final relForCheck = ClipSegment(
            index: entry.key,
            start: safeStart - timeOffset,
            end: safeEnd - timeOffset,
            caption: seg.caption,
          );
          return enrichSegmentVirality(
            seg.copyWith(index: entry.key, start: safeStart, end: safeEnd),
            incomplete: clipWindowLooksIncomplete(relForCheck, transcript),
          );
        }).toList();

        onSegments?.call(List<ClipSegment>.unmodifiable(sanitized));
        state = state.copyWith(
          autoDetecting: false,
          segments: sanitized,
          clipCount: sanitized.length,
          mode: ClipMode.auto,
          autoDetectCacheKey: cacheKey,
          processWindowTranscript: transcript,
          cachedProcessFrom: timeOffset,
          cachedProcessTo: windowEnd,
        );
        _persistProject();
        reportGenerate(1.0, '${sanitized.length} klip siap');
        return null;
      }

      final cloudHint = state.groqApiKey.trim().isNotEmpty
          ? 'Groq'
          : (state.geminiApiKey.trim().isNotEmpty ? 'Gemini' : 'AI');
      final windows = state.groqApiKey.trim().isNotEmpty
          ? splitProcessWindows(rangeStart:audioStart, rangeEnd:windowEnd,maxSpan:const Duration(minutes:10),overlap:Duration.zero)
          : processWindows.isEmpty
          ? <(Duration, Duration)>[(audioStart, windowEnd)]
          : processWindows;
      final windowCueSets = <TranscriptWindowCues>[];
      final textParts = <String>[];
      var effectiveEnd = audioStart;

      for (var wi = 0; wi < windows.length; wi++) {
        _throwIfDetectCancelled();
        final wStart = windows[wi].$1;
        final wEnd = windows[wi].$2;
        var wSpan = wEnd - wStart;
        if (wSpan <= Duration.zero) continue;
        final partLabel = windows.length == 1
            ? ''
            : 'Bagian ${wi + 1} dari ${windows.length} · ';
        bumpTranscribe(
          0.02 + (wi / windows.length) * 0.82,
          '${partLabel}Menyiapkan ekstrak audio…',
        );

        Future<(File, Duration, String?)> extractOnce() =>
            _extractGroqSafeAudio(
              pipeline: pipeline,
              source: file,
              start: wStart,
              initialSpan: wSpan,
              forLocalWhisper: false,
              isCancelled: () => _detectCancelled,
              onProgress: (f, label) {
                final base = 0.02 + (wi / windows.length) * 0.82;
                final slice = 0.82 / windows.length;
                bumpTranscribe(base + f.clamp(0.0, 1.0) * slice * 0.35, '$partLabel$label');
              },
            );

        var extracted = await extractOnce();
        var audioForAsr = extracted.$1;
        wSpan = extracted.$2;
        if (extracted.$3 != null) {
          onProcessWindowAdjusted?.call('$partLabel${extracted.$3}');
        }
        _throwIfDetectCancelled();

        Future<TranscriptResult> transcribeOnce(File audio, Duration span) async {
          final asrBytes = await audio.length();
          final asrSec = span.inSeconds;
          final transcribeTimeout = Duration(
            seconds: (120 + asrSec * 2 + asrBytes ~/ 80000).clamp(120, 900),
          );
          bumpTranscribe(
            0.02 + ((wi + 0.4) / windows.length) * 0.82,
            hasInstruction
                ? '${partLabel}Mentranskrip audio…'
                : '${partLabel}Mengunggah & mentranskripsi · $cloudHint…',
          );
          return aiOrchestrator.transcribeAudio(
            audioFile: audio,
            groqApiKey: state.groqApiKey,
            geminiApiKey: state.geminiApiKey,
            groqModel: GroqService.defaultTranscriptionModel,
            requestTimeout: transcribeTimeout,
            sourceLanguage: state.sourceLanguage,
            promptHint: buildTranscriptionDictionaryPrompt(state.wordDictionary),
            onProgress: (p, label, provider) {
              final shown = provider.trim().isEmpty
                  ? label
                  : '$label · $provider';
              final base = 0.02 + ((wi + 0.4) / windows.length) * 0.82;
              final slice = 0.82 / windows.length;
              bumpTranscribe(base + p.clamp(0.0, 1.0) * slice * 0.55, '$partLabel$shown');
            },
            onFallbackToLocal: (msg) {
              onProcessWindowAdjusted?.call('$partLabel$msg');
            },
          );
        }

        TranscriptResult partResult;
        try {
          try {
            partResult = await transcribeOnce(audioForAsr, wSpan);
          } catch (e) {
            if (e.toString().contains('429')) {
              throw Exception('Kuota AI habis pada bagian ${wi+1}/${windows.length}. Analisis belum lengkap. Coba lagi dengan rentang yang sama untuk memakai hasil sementara atau pilih AI lain.');
            }
            // Retry satu bagian yang gagal (ekstrak ulang + transcribe).
            debugPrint('Transkrip $partLabel gagal, retry: $e');
            bumpTranscribe(
              0.02 + (wi / windows.length) * 0.82,
              '${partLabel}Gagal — mencoba ulang…',
            );
            if (await audioForAsr.exists()) await audioForAsr.delete();
            extracted = await extractOnce();
            audioForAsr = extracted.$1;
            wSpan = extracted.$2;
            partResult = await transcribeOnce(audioForAsr, wSpan);
          }
        } finally {
          if (await audioForAsr.exists()) await audioForAsr.delete();
        }
        _throwIfDetectCancelled();

        final cueOffset = wStart - audioStart;
        final windowCues = <SubtitleCue>[];
        for (final cue in partResult.cues) {
          windowCues.add(
            SubtitleCue(
              start: cueOffset + cue.start,
              end: cueOffset + cue.end,
              text: cue.text,
              wordTimings: cue.wordTimings
                  ?.map(
                    (w) => SubtitleWordTiming(
                      word: w.word,
                      start: cueOffset + w.start,
                      end: cueOffset + w.end,
                    ),
                  )
                  .toList(),
            ),
          );
        }
        windowCueSets.add((
          start: cueOffset,
          end: cueOffset + wSpan,
          cues: windowCues,
        ));
        if (partResult.text.trim().isNotEmpty) {
          textParts.add(partResult.text.trim());
        }
        effectiveEnd = wStart + wSpan;
        bumpTranscribe(
          0.02 + ((wi + 1) / windows.length) * 0.82,
          windows.length == 1
              ? 'Transkripsi selesai'
              : 'Bagian ${wi + 1} dari ${windows.length} selesai',
        );
      }

      final allCues = mergeWindowCues(windowCueSets);
      if (allCues.isEmpty && textParts.isEmpty) {
        throw Exception('Transkripsi kosong di semua bagian.');
      }
      transcript = TranscriptResult(
        text: windowCueSets.length > 1 && allCues.isNotEmpty
            ? allCues.map((c) => c.text.trim()).join(' ')
            : textParts.join('\n'),
        cues: allCues,
      );
      audioDuration = effectiveEnd - audioStart;
      windowEnd = effectiveEnd;

      reportTranscribe(0.86, 'Transkripsi selesai');
      if (state.subtitleTranslateTarget != SubtitleTranslateTarget.auto) {
        reportTranscribe(0.88, 'Menerjemahkan subtitle…');
        transcript = await aiOrchestrator.translateTranscript(
          source: transcript,
          target: state.subtitleTranslateTarget,
          groqApiKey: state.groqApiKey,
          geminiApiKey: state.geminiApiKey,
          onBatchProgress: (done, total, provider) {
            final p = 0.88 + (0.12 * done / total);
            reportTranscribe(p, 'Terjemahan $done/$total ($provider)…');
          },
        );
        reportTranscribe(1.0, 'Terjemahan selesai');
      } else {
        reportTranscribe(1.0, 'Transkripsi selesai');
      }
      _throwIfDetectCancelled();

      state = state.copyWith(
        autoDetectCacheKey: cacheKey,
        processWindowTranscript: transcript,
        cachedProcessFrom: timeOffset,
        cachedProcessTo: windowEnd,
      );
    }

    final clipPreset = state.aiClipDurationPreset;
    final presetMin = clipPreset.minDuration;
    final presetMax = clipPreset.maxDuration;
    final windowLen = windowEnd > timeOffset
        ? windowEnd - timeOffset
        : audioDuration;
    final videoLen = duration == Duration.zero ? null : duration;

    // Kalau rentang proses lebih pendek dari min preset, longgarkan supaya tetap ada hasil.
    var minLen = presetMin;
    var maxLen = presetMax;
    if (windowLen > Duration.zero && windowLen < presetMin) {
      final relaxedMinSec = (windowLen.inSeconds * 0.55).round().clamp(
        12,
        windowLen.inSeconds,
      );
      minLen = Duration(seconds: relaxedMinSec);
      maxLen = windowLen;
    } else if (windowLen > Duration.zero && windowLen < presetMax) {
      maxLen = windowLen;
    }

    Duration desiredClipLen(int idx) {
      final minS = minLen.inSeconds;
      final maxS = maxLen.inSeconds;
      if (maxS <= minS) return minLen;
      final span = maxS - minS;
      // Deterministik (biar tidak berubah-ubah setiap run), tapi tetap bervariasi.
      final jitter =
          ((idx + 1) * 37 + (cacheKey.hashCode.abs() % 97)) % (span + 1);
      return Duration(seconds: minS + jitter);
    }

    reportGenerate(0.08, generateLabel);

    if (!credit && GroqService.isOwnAiClipModel(state.selectedClipModel)) {
      final windowLen = windowEnd > timeOffset
          ? windowEnd - timeOffset
          : (duration == Duration.zero
                ? const Duration(minutes: 10)
                : duration);
      final exportText = buildOwnAiExportFile(
        transcript: transcript.toTimestampedTranscript(),
        clipCountRange: state.aiClipCountPreset.rangeLabel,
        videoTitle: _videoExportTitle(state),
        durationSeconds: windowLen.inSeconds,
        durationHint: clipPreset.aiPromptHint,
      );
      state = state.copyWith(
        autoDetecting: false,
        ownAiWaiting: true,
        ownAiExportText: exportText,
      );
      return null;
    }

    final stamped = transcript.toTimestampedTranscript();
    // Jangan trim di sini — Groq shard full transcript (desktop clip-plan).
    var hooksCreepVal = 0.08;
    final hooksCreep = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (hooksCreepVal < 0.45) {
        hooksCreepVal += 0.02;
        reportGenerate(hooksCreepVal, generateLabel);
      }
    });
    List<ClipSegment> hooks;
    try {
      hooks = creditClips ?? await aiOrchestrator
          .suggestHooks(
            transcript: stamped,
            transcriptResult: transcript,
            videoDuration: windowLen == Duration.zero ? duration : windowLen,
            groqApiKey: state.groqApiKey,
            geminiApiKey: state.geminiApiKey,
            openrouterApiKey: state.openrouterApiKey,
            groqModel: GroqService.normalizeClipModelId(
              state.selectedClipModel,
            ),
            promptMode: state.aiOutputMode == AiOutputMode.recap
                ? GroqPromptMode.recap
                : state.groqPromptMode,
            engine: state.autoClipEngine,
            clipDurationHint: state.aiOutputMode == AiOutputMode.recap
                ? '15-40 detik (highlight pendek untuk recap)'
                : clipPreset.aiPromptHint,
            youtubeUrl: state.sourceYoutubeUrl,
            minClips: clipCountBounds(state.aiClipCountPreset).min,
            maxClips: clipCountBounds(state.aiClipCountPreset).max,
            customPrompt: hasInstruction ? instruction : null,
            openAiCompatible: state.useOpenAiCompatible &&
                    state.openAiCompatibleApiKey.trim().isNotEmpty
                ? (
                    baseUrl: state.openAiCompatibleBaseUrl,
                    apiKey: state.openAiCompatibleApiKey,
                    model: state.openAiCompatibleModel,
                  )
                : null,
          )
          .timeout(
            const Duration(seconds: 300),
            onTimeout: () =>
                throw Exception('AI lama merespons (>300s). Coba lagi.'),
          );
    } finally {
      hooksCreep.cancel();
    }
    _throwIfDetectCancelled();

    var limitedHooks = hooks.take(10).toList();
    if (limitedHooks.isEmpty) {
      // Fallback lokal (penting saat rentang proses pendek / AI kosong).
      reportGenerate(0.48, 'Hook AI kosong — coba deteksi lokal…');
      final hintForLocal = windowLen > Duration.zero && windowLen < presetMin
          ? '${minLen.inSeconds}-${maxLen.inSeconds} detik'
          : clipPreset.aiPromptHint;
      limitedHooks = suggestHooksHeuristic(
        transcript: transcript,
        videoDuration: windowLen == Duration.zero ? duration : windowLen,
        clipDurationHint: hintForLocal,
      ).take(10).toList();
    }
    if (limitedHooks.isEmpty) {
      state = state.copyWith(autoDetecting: false);
      if (windowLen > Duration.zero && windowLen < presetMin) {
        return 'Rentang proses (${windowLen.inSeconds}s) lebih pendek dari '
            'durasi klip minimum (${presetMin.inSeconds}s). '
            'Perlebar rentang proses atau pilih preset durasi lebih pendek.';
      }
      return 'AI tidak menemukan hook yang cocok.';
    }
    limitedHooks = groundClipTitles(
      extendClipsToPayoff(limitedHooks, transcript, preset: clipPreset),
      transcript,
    );

    // Multi-window AI: tepat 1 klip terbaik per rentang proses.
    if (processWindows.length > 1 && state.aiOutputMode != AiOutputMode.recap) {
      final picked = <ClipSegment>[];
      for (final win in processWindows) {
        final wStart = win.$1 - timeOffset; // relative to process origin
        final wEnd = win.$2 - timeOffset;
        ClipSegment? best;
        var bestScore = -1.0;
        for (final h in limitedHooks) {
          final hs = h.start ?? Duration.zero;
          final he = h.end ?? hs;
          final mid = hs + (he - hs) ~/ 2;
          if (mid < wStart || mid > wEnd) continue;
          final score = (h.hookScore ?? 0).toDouble();
          if (best == null || score > bestScore) {
            best = h;
            bestScore = score;
          }
        }
        if (best != null) picked.add(best);
      }
      if (picked.isNotEmpty) {
        limitedHooks = [
          for (var i = 0; i < picked.length; i++)
            picked[i].copyWith(index: i),
        ];
        reportGenerate(
          0.5,
          'Multi-rentang: ${limitedHooks.length} klip (1 per bagian)',
        );
      }
    }

    if (state.aiOutputMode == AiOutputMode.recap) {
      reportGenerate(0.55, 'Menyusun highlight recap…');
      final shifted = [
        for (final seg in limitedHooks)
          seg.copyWith(
            start: (seg.start ?? Duration.zero) + timeOffset,
            end: (seg.end ?? Duration.zero) + timeOffset,
          ),
      ];
      final target = recapTargetFromClipLength(
        clipPreset.minDuration,
        clipPreset.maxDuration,
      );
      final packed = packRecapClip(
        shifted,
        minSec: target.min,
        maxSec: target.max,
        idealSec: target.ideal,
      );
      if (packed == null || packed.scenes.isEmpty) {
        state = state.copyWith(autoDetecting: false);
        return 'Tidak cukup highlight untuk recap. Coba durasi klip lebih pendek.';
      }
      final recapSeg = ClipSegment(
        index: 0,
        start: packed.scenes.first.sourceStart,
        end: packed.scenes.last.sourceEnd,
        enabled: true,
        caption: packed.hookText,
        hookScore: packed.score,
        sceneRanges: packed.scenes,
      );
      state = state.copyWith(
        autoDetecting: false,
        clipCount: 1,
        segments: [recapSeg],
        mode: ClipMode.auto,
        autoDetectCacheKey: cacheKey,
        processWindowTranscript: transcript,
        cachedProcessFrom: timeOffset,
        cachedProcessTo: windowEnd,
        transcriptCache: _buildPerSegmentTranscriptCache(transcript, [
          recapSeg,
        ], timeOffset),
      );
      onSegments?.call([recapSeg]);
      reportGenerate(1.0, '1 recap siap');
      _persistProject();
      return null;
    }

    reportGenerate(0.52, 'Menyusun ${limitedHooks.length} klip…');

    Duration spreadStart(int idx, int total, Duration spreadWindow) {
      if (total == 0 || spreadWindow == Duration.zero) return Duration.zero;
      final slot = spreadWindow.inSeconds / (total + 1);
      final base = slot * (idx + 1);
      final jitter = (idx * 11) % 15;
      final startSec = (base - (slot / 3) + jitter).clamp(
        0,
        spreadWindow.inSeconds.toDouble(),
      );
      return Duration(seconds: startSec.round());
    }

    Duration clampToVideo(Duration value) {
      if (videoLen == null) return value;
      if (value.isNegative) return Duration.zero;
      if (value > videoLen) return videoLen;
      return value;
    }

    final sanitized = limitedHooks.asMap().entries.map((entry) {
      final seg = entry.value;
      var safeStart = (seg.start ?? Duration.zero) + timeOffset;
      var safeEnd =
          (seg.end ?? safeStart + desiredClipLen(entry.key)) + timeOffset;

      // Hanya anggap missing jika null / end invalid — start=0 valid (awal rentang).
      final missingStart = seg.start == null;
      final missingEnd =
          seg.end == null ||
          (seg.end != null && seg.end! <= (seg.start ?? Duration.zero));
      if ((missingStart || missingEnd) && windowLen > Duration.zero) {
        final rel = spreadStart(entry.key, limitedHooks.length, windowLen);
        safeStart = timeOffset + rel;
        safeEnd = safeStart + desiredClipLen(entry.key);
      }

      safeStart = clampToVideo(safeStart);
      safeEnd = clampToVideo(safeEnd);

      if (safeEnd <= safeStart) {
        safeEnd = safeStart + const Duration(seconds: 1);
      }
      if (safeEnd > windowEnd) {
        safeEnd = windowEnd;
      }
      if (safeStart < timeOffset) {
        safeStart = timeOffset;
      }

      final maxEnd = safeStart + maxLen;
      if (safeEnd > maxEnd) {
        safeEnd = maxEnd;
      }

      var len = safeEnd - safeStart;
      if (len < minLen) {
        // Terlalu pendek → isi dengan durasi bervariasi (bukan selalu min).
        final target = desiredClipLen(entry.key);
        final desiredEnd = safeStart + target;
        if (desiredEnd <= windowEnd &&
            (videoLen == null || desiredEnd <= videoLen)) {
          safeEnd = desiredEnd;
        } else if (videoLen != null && safeStart + minLen > videoLen) {
          safeStart = videoLen - minLen;
          if (safeStart < timeOffset) safeStart = timeOffset;
          if (safeStart.isNegative) safeStart = Duration.zero;
          safeEnd = videoLen;
        } else if (safeStart + minLen > windowEnd) {
          safeEnd = windowEnd;
          safeStart = windowEnd - minLen;
          if (safeStart < timeOffset) safeStart = timeOffset;
        } else {
          final stretchTo = safeStart + target;
          if (stretchTo <= windowEnd &&
              (videoLen == null || stretchTo <= videoLen)) {
            safeEnd = stretchTo;
          } else {
            safeEnd = safeStart + minLen;
            if (safeEnd > windowEnd) safeEnd = windowEnd;
          }
        }
      } else if (len.inSeconds <= minLen.inSeconds + 1 && maxLen > minLen) {
        // AI sering bikin semua tepat di min (60s). Variasikan dalam range.
        final target = desiredClipLen(entry.key);
        if (target > len) {
          final desiredEnd = safeStart + target;
          if (desiredEnd <= windowEnd &&
              (videoLen == null || desiredEnd <= videoLen)) {
            safeEnd = desiredEnd;
          } else {
            final roomEnd = windowEnd;
            final capped = videoLen != null && videoLen < roomEnd
                ? videoLen
                : roomEnd;
            final maxAllowed = safeStart + maxLen;
            safeEnd = capped < maxAllowed ? capped : maxAllowed;
            if (safeEnd <= safeStart + minLen) {
              safeEnd = safeStart + minLen;
              if (safeEnd > windowEnd) safeEnd = windowEnd;
            }
          }
        }
      }

      if (safeEnd > windowEnd) safeEnd = windowEnd;
      if (safeEnd <= safeStart) {
        safeEnd = safeStart + minLen;
        if (safeEnd > windowEnd) safeEnd = windowEnd;
      }

      final relForCheck = ClipSegment(
        index: entry.key,
        start: safeStart - timeOffset,
        end: safeEnd - timeOffset,
        caption: seg.caption,
      );
      return enrichSegmentVirality(
        seg.copyWith(
          index: entry.key,
          start: safeStart,
          end: safeEnd,
          secondaryStart: seg.secondaryStart ?? safeStart,
        ),
        incomplete: clipWindowLooksIncomplete(relForCheck, transcript),
      );
    }).toList();

    final deduped = <ClipSegment>[];
    final usedStarts = <int>{};
    final total = sanitized.length;
    var built = 0;
    for (final seg in sanitized) {
      var start = seg.start ?? Duration.zero;
      var end = seg.end ?? (start + const Duration(seconds: 1));
      while (usedStarts.contains(start.inSeconds)) {
        start += const Duration(seconds: 5);
        end += const Duration(seconds: 5);
        if (videoLen != null && end > videoLen) {
          end = videoLen;
        }
      }
      usedStarts.add(start.inSeconds);
      deduped.add(
        seg.copyWith(
          start: start,
          end: end,
          secondaryStart: seg.secondaryStart ?? start,
        ),
      );
      built++;
      final p = 0.52 + (0.48 * built / total);
      reportGenerate(p, 'Klip $built / $total');
      onSegments?.call(List<ClipSegment>.unmodifiable(deduped));
    }

    reportGenerate(1.0, '${deduped.length} klip siap');

    final perClipCache = _buildPerSegmentTranscriptCache(
      transcript,
      deduped,
      timeOffset,
    );

    state = state.copyWith(
      autoDetecting: false,
      clipCount: deduped.length,
      segments: deduped,
      mode: ClipMode.auto,
      autoDetectCacheKey: cacheKey,
      processWindowTranscript: transcript,
      cachedProcessFrom: timeOffset,
      cachedProcessTo: windowEnd,
      transcriptCache: perClipCache,
    );
    _persistProject();
    return null;
  }

  String _formatRangeClock(ClipSegment seg) {
    String fmt(Duration? d) {
      if (d == null) return '--:--';
      final m = d.inMinutes;
      final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
      return '$m:$s';
    }

    return '${fmt(seg.start)}–${fmt(seg.end)}';
  }

  String _jobLabelForSegment(ClipSegment seg) {
    final title = seg.caption?.trim();
    final range = _formatRangeClock(seg);
    final score = seg.hookScore;
    final scorePart = score != null ? ' · ${score.round()}' : '';
    if (title != null && title.isNotEmpty) {
      return '$title · $range$scorePart';
    }
    return 'Klip ${seg.index + 1} · $range$scorePart';
  }

  void enqueueJobs({bool selectedOnly = false, bool replace = false}) {
    final ordered = [...state.segments]
      ..sort((a, b) {
        final scoreCmp = (b.hookScore ?? -1).compareTo(a.hookScore ?? -1);
        if (scoreCmp != 0) return scoreCmp;
        return a.index.compareTo(b.index);
      });
    final jobs = <RenderJob>[];
    for (final seg in ordered) {
      if (!seg.enabled && selectedOnly) continue;
      jobs.add(
        RenderJob(
          id: '${DateTime.now().millisecondsSinceEpoch}-${seg.index}',
          label: _jobLabelForSegment(seg),
          segmentIndex: seg.index,
        ),
      );
    }
    state = state.copyWith(queue: replace ? jobs : [...state.queue, ...jobs]);
    _persistQueue();
  }

  void skipToNextRenderClip(VideoPipeline pipeline) {
    _triggerRenderAbort(pipeline);
  }

  void _triggerRenderAbort(VideoPipeline? pipeline) {
    _skipCurrentRender = true;
    final c = _renderAbortCompleter;
    if (c != null && !c.isCompleted) {
      c.complete();
    }
    pipeline?.cancelActiveRender();
  }

  Future<T> _withRenderAbort<T>(Future<T> future) {
    final c = _renderAbortCompleter;
    if (c == null) return future;
    return Future.any<T>([
      future,
      c.future.then<T>((_) => throw Exception('Render dibatalkan.')),
    ]);
  }

  void retryJob(String id) {
    final updated = state.queue.map((job) {
      if (job.id == id) {
        return job.copyWith(
          status: RenderStatus.queued,
          progress: 0,
          errorMessage: null,
        );
      }
      return job;
    }).toList();
    state = state.copyWith(queue: updated);
    _persistQueue();
  }

  void removeJob(String id, {VideoPipeline? pipeline}) {
    final current = List<RenderJob>.from(state.queue);
    final idx = current.indexWhere((j) => j.id == id);
    if (idx == -1) return;
    final target = current[idx];
    current.removeAt(idx);
    final stopProcessing = target.status == RenderStatus.processing;
    if (stopProcessing) {
      _triggerRenderAbort(pipeline);
    }
    state = state.copyWith(
      queue: current,
      rendering: current.isEmpty ? false : state.rendering,
    );
    _persistQueue();
  }

  bool _renderJobAborted(String jobId) {
    if (!state.rendering) return true;
    return !state.queue.any((job) => job.id == jobId);
  }

  void updateJob(
    String id,
    RenderStatus status,
    double progress, {
    String? error,
    String? outputPath,
    String? previewPath,
    String? debugInfo,
    Object? draftId = _clipFormNoChange,
    bool persist = true,
  }) {
    if (!state.queue.any((job) => job.id == id)) return;
    final next = state.queue.map((job) {
      if (job.id == id) {
        return job.copyWith(
          status: status,
          progress: progress,
          errorMessage: error == null
              ? job.errorMessage
              : error.isEmpty
              ? null
              : _humanizeError(error),
          outputPath: outputPath ?? job.outputPath,
          previewPath: previewPath ?? job.previewPath,
          debugInfo: debugInfo ?? job.debugInfo,
          draftId: identical(draftId, _clipFormNoChange)
              ? job.draftId
              : draftId,
        );
      }
      return job;
    }).toList();
    state = state.copyWith(queue: next);
    if (persist) {
      _persistQueue();
    }
  }

  /// Mengembalikan pesan error jika antrian tidak bisa dijalankan; null jika OK.
  Future<String?> processQueue({
    required VideoPipeline pipeline,
    required AiOrchestrator aiOrchestrator,
    bool addWatermark = false,
  }) async {
    final hasClipFiles = state.segments.any(
      (s) => (s.sourcePath ?? '').isNotEmpty,
    );
    if ((state.localPath == null || state.localPath!.isEmpty) &&
        !hasClipFiles) {
      return 'Pilih file video dulu.';
    }
    if (state.rendering) {
      return 'Render sedang berjalan.';
    }
    final sourceFile = File(
      (state.localPath != null && state.localPath!.isNotEmpty)
          ? state.localPath!
          : state.segments
                .firstWhere((s) => (s.sourcePath ?? '').isNotEmpty)
                .sourcePath!,
    );
    if (!await sourceFile.exists() && !hasClipFiles) {
      return 'File video sumber tidak ditemukan. Pilih ulang video.';
    }
    if (!state.queue.any((job) => job.status == RenderStatus.queued)) {
      return null;
    }
    final recovery = await ProcessRecovery.instance.begin(
      operation: 'Memproses antrean klip',
      phase: 'Menyiapkan antrean render',
      autofocus: state.gamerLayout.autoFocusEnabled,
      subtitles: state.includeSubtitles,
    );
    try {
      return await _processQueueTracked(
        pipeline: pipeline,
        aiOrchestrator: aiOrchestrator,
        addWatermark: addWatermark,
        sourceFile: sourceFile,
        recovery: recovery,
      );
    } finally {
      await recovery.finish();
    }
  }

  Future<String?> _processQueueTracked({
    required VideoPipeline pipeline,
    required AiOrchestrator aiOrchestrator,
    required bool addWatermark,
    required File sourceFile,
    required RecoveryOperation recovery,
  }) async {
    // Lepas semua player lebih dulu — ExoPlayer + FFmpeg bersamaan sering OOM.
    try {
      await VideoPlaybackGate.instance.releaseAll();
    } catch (e) {
      debugPrint('VideoPlaybackGate.releaseAll: $e');
    }
    _skipCurrentRender = false;
    state = state.copyWith(rendering: true);
    VideoSourceInfo? info;
    try {
      await recovery.phase('Membaca metadata video');
      info = await pipeline.useLocalSource(sourceFile);
    } catch (_) {
      info = null;
    }
    final videoDuration = info?.duration;
    final enabledSegs =
        state.segments.where((segment) => segment.enabled).toList()
          ..sort((a, b) => (b.hookScore ?? 0).compareTo(a.hookScore ?? 0));
    final bgmSlices = state.bgmTrack == null
        ? const <BgmClipSlice>[]
        : assignBgmSlicesForClips(state.bgmTrack!, [
            for (final segment in enabledSegs)
              math.max(
                0.2,
                ((segment.end ??
                                ((segment.start ?? Duration.zero) +
                                    const Duration(seconds: 1))) -
                            (segment.start ?? Duration.zero))
                        .inMilliseconds /
                    1000.0,
              ),
          ]);
    final bgmSlicesBySegment = <int, BgmClipSlice>{
      for (var i = 0; i < enabledSegs.length && i < bgmSlices.length; i++)
        enabledSegs[i].index: bgmSlices[i],
    };

    while (state.rendering) {
      final queuedJobs = state.queue
          .where((job) => job.status == RenderStatus.queued)
          .toList();
      if (queuedJobs.isEmpty) break;
      final job = queuedJobs.first;
      debugPrint('Job ${job.id}: mulai');
      _renderAbortCompleter = Completer<void>();
      updateJob(job.id, RenderStatus.processing, 0.01, persist: true);
      try {
        await recovery.phase('Menyiapkan klip dalam antrean');
        final segment = state.segments.firstWhere(
          (s) => s.index == job.segmentIndex,
        );
        final jobSourcePath =
            (segment.sourcePath != null && segment.sourcePath!.isNotEmpty)
            ? segment.sourcePath!
            : sourceFile.path;
        var jobSource = File(jobSourcePath);
        if (!await jobSource.exists()) {
          updateJob(
            job.id,
            RenderStatus.failed,
            0,
            error: 'File klip tidak ditemukan',
          );
          continue;
        }
        VideoSourceInfo? jobInfo = info;
        if (jobSourcePath != sourceFile.path) {
          try {
            jobInfo = await pipeline.useLocalSource(jobSource);
            final fixed = pipeline.activeSource;
            if (fixed != null && fixed.path != jobSource.path) {
              jobSource = fixed;
              state = state.copyWith(
                segments: [
                  for (final s in state.segments)
                    if (s.index == segment.index)
                      s.copyWith(sourcePath: fixed.path)
                    else
                      s,
                ],
              );
            }
          } catch (_) {
            jobInfo = null;
          }
        }
        final clamped = _clampSegment(
          segment,
          jobInfo?.duration ?? videoDuration,
        );
        if (clamped == null) {
          updateJob(
            job.id,
            RenderStatus.failed,
            0,
            error: 'Start di luar durasi video',
          );
          continue;
        }
        if (_renderJobAborted(job.id)) continue;
        List<SubtitleCue>? subtitleLines;
        String? subtitleError;
        if (state.includeSubtitles) {
          await recovery.phase('Menyiapkan subtitle klip');
          updateJob(
            job.id,
            RenderStatus.processing,
            0.03,
            error: 'Menyiapkan subtitle…',
            persist: false,
          );
          final prepared = await _withRenderAbort(
            _prepareSubtitleCues(clamped, pipeline, aiOrchestrator, job.id),
          );
          subtitleLines = prepared.$1;
          subtitleError = prepared.$2;
        } else {
          updateJob(
            job.id,
            RenderStatus.processing,
            0.05,
            error: 'Memulai render…',
            persist: false,
          );
        }
        if (_renderJobAborted(job.id)) continue;

        // Prefetch subtitle job berikutnya HANYA jika tidak butuh FFmpeg extract
        // (cache / process-window). Hindari bentrok FFmpegKit dengan encode.
        Future<(List<SubtitleCue>?, String?)>? prefetchSubtitle;
        ClipSegment? prefetchClamped;
        String? prefetchJobId;
        if (state.includeSubtitles) {
          final remaining = state.queue
              .where((j) => j.status == RenderStatus.queued && j.id != job.id)
              .toList();
          if (remaining.isNotEmpty) {
            final nextJob = remaining.first;
            ClipSegment? nextSeg;
            for (final s in state.segments) {
              if (s.index == nextJob.segmentIndex) {
                nextSeg = s;
                break;
              }
            }
            final nextClamped = nextSeg == null
                ? null
                : _clampSegment(nextSeg, videoDuration);
            final canPrefetchWithoutFfmpeg =
                nextClamped != null &&
                (state.transcriptCache.containsKey(nextClamped.index) ||
                    (state.processWindowTranscript != null &&
                        state.cachedProcessFrom != null &&
                        !(!KlippodAi.instance.enabled && state.localWhisperReady &&
                            state.groqApiKey.trim().isEmpty &&
                            state.geminiApiKey.trim().isEmpty)));
            if (canPrefetchWithoutFfmpeg) {
              prefetchClamped = nextClamped;
              prefetchJobId = nextJob.id;
              debugPrint(
                'Job ${job.id}: prefetch subtitle (cache) untuk job ${nextJob.id}',
              );
              prefetchSubtitle = _prepareSubtitleCues(
                nextClamped,
                pipeline,
                aiOrchestrator,
                nextJob.id,
              );
            }
          }
        }

        final renderLayout = _gamerLayoutForRender(state);
        final renderTemplate = state.layoutTemplate;
        debugPrint(
          'Job ${job.id}: siap render (subtitle ${subtitleLines?.isNotEmpty == true}, '
          'layout=${renderLayout.mode.name}, '
          'template=${renderTemplate.name}, '
          'secondary=${state.secondaryLocalPath != null})',
        );
        // B-Roll manual/auto di-composite sebelum subtitle dibakar supaya
        // caption tetap tampil di lapisan paling atas.
        Future<File> Function(File video)? brollHook;
        final segmentStartSeconds =
            (clamped.start ?? Duration.zero).inMilliseconds / 1000.0;
        final segmentEndSeconds =
            (clamped.end ??
                    jobInfo?.duration ??
                    state.sourceInfo?.duration ??
                    const Duration(minutes: 3))
                .inMilliseconds /
            1000.0;
        final rawManualBrollItems = state.clipScopedEditing
            ? state.brollItems
            : state.brollItems
                  .where(
                    (item) =>
                        item.endSeconds > segmentStartSeconds &&
                        item.startSeconds < segmentEndSeconds,
                  )
                  .map(
                    (item) => item.copyWith(
                      startSeconds: math.max(
                        0,
                        item.startSeconds - segmentStartSeconds,
                      ),
                      endSeconds: math.min(
                        segmentEndSeconds - segmentStartSeconds,
                        item.endSeconds - segmentStartSeconds,
                      ),
                      sourceOffsetSeconds:
                          item.sourceOffsetSeconds +
                          math.max(0, segmentStartSeconds - item.startSeconds),
                    ),
                  )
                  .toList();
        final manualBrollItems = await _filterExistingBrollItems(
          rawManualBrollItems,
        );
        var renderedBrollItems = List<BrollItem>.from(manualBrollItems);
        if (manualBrollItems.isNotEmpty && !_renderJobAborted(job.id)) {
          brollHook = (File video) async {
            if (_renderJobAborted(job.id)) return video;
            try {
              return await BrollService(pipeline: pipeline).applyBrollFromItems(
                source: video,
                items: manualBrollItems,
                onProgress: (p, label) {
                  updateJob(
                    job.id,
                    RenderStatus.processing,
                    (0.55 + 0.30 * p).clamp(0.0, 0.99),
                    error: 'B-Roll: $label',
                    persist: false,
                  );
                },
              );
            } catch (e) {
              debugPrint('Job ${job.id}: B-Roll gagal, pakai klip asli: $e');
              return video;
            }
          };
        } else if ((state.brollAutoFill || state.brollInsert) &&
            state.hasStockApiKey &&
            !_renderJobAborted(job.id)) {
          final brollSegs = (subtitleLines ?? const <SubtitleCue>[])
              .map(
                (c) => BrollSeg(
                  c.start.inMilliseconds / 1000.0,
                  c.end.inMilliseconds / 1000.0,
                  c.text.trim(),
                ),
              )
              .where((s) => s.text.isNotEmpty)
              .toList();
          brollHook = (File video) async {
            if (_renderJobAborted(job.id)) return video;
            try {
              return await BrollService(pipeline: pipeline).applyBroll(
                source: video,
                pexelsKey: state.pexelsApiKey,
                pixabayKey: state.pixabayApiKey,
                groqKey: state.groqApiKey,
                geminiKey: state.geminiApiKey,
                segments: brollSegs,
                onItemsReady: (items) {
                  renderedBrollItems = List<BrollItem>.from(items);
                },
                onProgress: (p, label) {
                  updateJob(
                    job.id,
                    RenderStatus.processing,
                    (0.55 + 0.30 * p).clamp(0.0, 0.99),
                    error: 'B-Roll: $label',
                    persist: false,
                  );
                },
              );
            } catch (e) {
              debugPrint('Job ${job.id}: B-Roll gagal, pakai klip asli: $e');
              return video;
            }
          };
        }

        var sourceForRender = jobSource;
        var infoForRender = jobInfo;
        var segmentForRender = clamped;
        var subtitleForRender = subtitleLines;
        List<ClipScene>? scenesForDraft;
        final recapScenes = clamped.sceneRanges
            .where((s) => s.sourceEnd > s.sourceStart)
            .toList();
        final secondaryLayout = layoutModeUsesSecondaryVideo(renderLayout.mode);
        final useMultiScene =
            state.clipScopedEditing &&
            state.scenes.length > 1 &&
            !secondaryLayout;
        final bodyStart = clamped.start ?? Duration.zero;
        final bodyEnd = clamped.end ?? jobInfo?.duration ?? Duration.zero;
        final introCue = state.speechIntro && !state.clipScopedEditing && subtitleForRender!=null &&
            !secondaryLayout && !useMultiScene && recapScenes.isEmpty &&
            bodyEnd-bodyStart<=const Duration(seconds:175) && jobInfo?.hasAudio==true
            ? speechHook(subtitleForRender,bodyEnd-bodyStart) : null;
        if(introCue!=null) {
          subtitleForRender=hookTimeline(subtitleForRender!,introCue);
        }
        final composeScenes = introCue!=null ? hookScenes(bodyStart,bodyEnd,introCue) : recapScenes.length > 1
            ? recapScenes
            : (useMultiScene ? state.scenes : const <ClipScene>[]);
        if (composeScenes.length > 1 && !secondaryLayout) {
          updateJob(
            job.id,
            RenderStatus.processing,
            0.04,
            error: recapScenes.length > 1
                ? 'Menyusun recap…'
                : 'Menyusun scene…',
            persist: false,
          );
          if (subtitleForRender != null && recapScenes.length > 1) {
            final absCues = [
              for (final c in subtitleForRender)
                SubtitleCue(
                  start: c.start + (clamped.start ?? Duration.zero),
                  end: c.end + (clamped.start ?? Duration.zero),
                  text: c.text,
                  wordTimings: c.wordTimings
                      ?.map(
                        (w) => SubtitleWordTiming(
                          word: w.word,
                          start: w.start + (clamped.start ?? Duration.zero),
                          end: w.end + (clamped.start ?? Duration.zero),
                        ),
                      )
                      .toList(),
                ),
            ];
            subtitleForRender = remapCuesByIntervals(
              absCues,
              intervalsFromScenes(composeScenes),
            );
          }
          await recovery.phase('Menyusun scene video');
          sourceForRender = await pipeline.composeSceneSequence(
            source: jobSource,
            scenes: composeScenes,
            seekWindow: introCue!=null,
          );
          scenesForDraft = composeScenes;
          infoForRender = await pipeline.probeLocalFile(sourceForRender);
          final sceneDuration = composeScenes.fold(
            Duration.zero,
            (sum, scene) => sum + scene.duration,
          );
          segmentForRender = ClipSegment(
            index: clamped.index,
            start: Duration.zero,
            end: sceneDuration,
            enabled: clamped.enabled,
            caption: clamped.caption,
            keywords: clamped.keywords,
            hookScore: clamped.hookScore,
            viralityLabel: clamped.viralityLabel,
            viralityReason: clamped.viralityReason,
          );
        }

        if (state.trimSilence &&
            subtitleForRender != null &&
            subtitleForRender.isNotEmpty &&
            !secondaryLayout) {
          final durSec =
              ((segmentForRender.end ?? Duration.zero) -
                      (segmentForRender.start ?? Duration.zero))
                  .inMilliseconds /
              1000.0;
          final keep = buildSilenceKeepIntervals(
            cues: subtitleForRender,
            durationSec: durSec,
          );
          if (keep != null && keep.isNotEmpty) {
            scenesForDraft = scenesForDraft == null
                ? scenesFromIntervals(
                    keep,
                    sourceOffset: segmentForRender.start ?? Duration.zero,
                  )
                : trimScenesByIntervals(scenesForDraft, keep);
            updateJob(
              job.id,
              RenderStatus.processing,
              0.05,
              error: 'Hapus jeda…',
              persist: false,
            );
            subtitleForRender = remapCuesByIntervals(subtitleForRender, keep);
            await recovery.phase('Menghapus jeda video');
            sourceForRender = await pipeline.composeSceneSequence(
              source: sourceForRender,
              scenes: scenesFromIntervals(
                keep,
                sourceOffset: segmentForRender.start ?? Duration.zero,
              ),
            );
            infoForRender = await pipeline.probeLocalFile(sourceForRender);
            final packed = keep.fold<double>(0, (a, iv) => a + iv.duration);
            segmentForRender = segmentForRender.copyWith(
              start: Duration.zero,
              end: Duration(milliseconds: (packed * 1000).round()),
            );
          }
        }

        if (state.stickerInsert) {
          final inner = brollHook;
          brollHook = (File video) async {
            var out = inner != null ? await inner(video) : video;
            final segs = (subtitleForRender ?? const <SubtitleCue>[])
                .map(
                  (c) => (
                    start: c.start.inMilliseconds / 1000.0,
                    end: c.end.inMilliseconds / 1000.0,
                    text: c.text.trim(),
                  ),
                )
                .where((s) => s.text.isNotEmpty)
                .toList();
            final clipDur =
                (segmentForRender.end ?? Duration.zero).inMilliseconds / 1000.0;
            if (state.stickerInsert &&
                !_renderJobAborted(job.id) &&
                clipDur >= 4) {
              try {
                final hits = planStickers(durationSec: clipDur, segments: segs);
                if (hits.isNotEmpty) {
                  updateJob(
                    job.id,
                    RenderStatus.processing,
                    0.62,
                    error: 'Sticker: 0/${hits.length} diunduh…',
                    persist: false,
                  );
                  out = await StickerService().applyStickers(
                    source: out,
                    stickers: hits,
                    width: infoForRender?.width ?? 1080,
                    height: infoForRender?.height ?? 1920,
                    onProgress: (p, label) {
                      updateJob(
                        job.id,
                        RenderStatus.processing,
                        0.62 + (0.08 * p).clamp(0, 0.08),
                        error: label,
                        persist: false,
                      );
                    },
                  );
                }
              } catch (e) {
                debugPrint('Job ${job.id}: sticker gagal: $e');
              }
            }
            return out;
          };
        }

        final renderSw = Stopwatch()..start();
        await recovery.phase('Merender klip video');
        final (outputFile, renderNote) = await _withRenderAbort(
          pipeline.renderClip(
            depthAsset: renderTemplate.depthAsset,
            preset: renderTemplate.isVideoPreset ? renderTemplate : null,
            source: sourceForRender,
            secondarySource: state.secondaryLocalPath == null
                ? null
                : File(state.secondaryLocalPath!),
            sourceInfo: infoForRender,
            secondarySourceInfo: state.secondarySourceInfo,
            segment: segmentForRender,
            ratio: state.ratio,
            quality: state.renderQuality,
            subtitles:
                state.includeSubtitles &&
                subtitleForRender != null &&
                subtitleForRender.isNotEmpty,
            subtitleStyle: state.subtitleStyle,
            subtitleCues: subtitleForRender,
            overlay: overlayForRender(segmentForRender),
            titleCardOverlay: titleCardOverlayForRender(segmentForRender),
            titleIntroCardOverlay: state.titleIntroTts
                ? titleCardOverlayForIntro(segmentForRender)
                : null,
            ctaCardOverlay: ctaCardOverlayForRender(segmentForRender),
            hideSubtitlesDuringTitle: state.hideSubtitlesDuringTitle,
            gamerLayout: renderLayout,
            titleIntroTts: state.titleIntroTts,
            titleIntroText: (clamped.caption ?? '').trim(),
            bgm: bgmSlicesBySegment[clamped.index],
            emphasisZoom: state.emphasisZoom,
            emphasisKeywords: clamped.keywords.isEmpty
                ? null
                : clamped.keywords,
            voiceVolume: state.voiceVolume,
            synthesizeTitleAudio: state.geminiApiKey.trim().isEmpty
                ? null
                : (text) {
                    final english =
                        RegExp(
                          r'\b(the|and|with|for|from|not|this|that|what|why|how|you|your|is|are|was)\b',
                          caseSensitive: false,
                        ).allMatches(text.toLowerCase()).length >
                        RegExp(
                          r'\b(yang|dan|dengan|untuk|dari|tidak|bisa|sudah|karena|kalau|jadi|ini|itu|ada)\b',
                          caseSensitive: false,
                        ).allMatches(text.toLowerCase()).length;
                    return aiOrchestrator.gemini.synthesizeSpeech(
                      text: text,
                      apiKey: state.geminiApiKey,
                      model: GeminiService.ttsLite,
                      voiceName: english ? 'Puck' : 'Kore',
                    );
                  },
            addWatermark: addWatermark,
            beforeSubtitleBurn: brollHook,
            sfxEnabled: state.sfxEnabled,
            insertWindows: () => [
              for (final item in renderedBrollItems)
                (start: item.startSeconds, end: item.endSeconds),
            ],
            onProgress: (p, phase) {
              updateJob(
                job.id,
                RenderStatus.processing,
                p,
                error: phase,
                persist: false,
              );
              if (p <= 0.07) {
                debugPrint('Job ${job.id}: mulai render');
              }
            },
          ),
        );
        renderSw.stop();
        debugPrint(
          'Job ${job.id}: render wall ${renderSw.elapsedMilliseconds}ms',
        );
        if (_renderJobAborted(job.id)) {
          // Biarkan prefetch selesai di background / ignore.
          final pending = prefetchSubtitle;
          if (pending != null) {
            unawaited(pending.then((_) {}, onError: (_) {}));
          }
          if (state.queue.any((j) => j.id == job.id)) {
            updateJob(
              job.id,
              RenderStatus.failed,
              0,
              error: 'Dibatalkan',
              persist: false,
            );
          }
          continue;
        }
        debugPrint('Job ${job.id}: selesai, lanjut antrian berikutnya');

        var finalOutput = outputFile;
        final pipPath = state.overlay.pipPath;
        if (pipPath != null && pipPath.isNotEmpty) {
          try {
            updateJob(
              job.id,
              RenderStatus.processing,
              0.96,
              error: 'PIP overlay…',
              persist: false,
            );
            finalOutput = await pipeline.applyPipOverlay(
              source: finalOutput,
              overlay: state.overlay,
            );
          } catch (e) {
            debugPrint('Job ${job.id}: PIP gagal: $e');
          }
        }

        await recovery.phase('Menyimpan hasil render');
        final draftId = await _saveDraftAfterRender(
          job: job,
          clamped: clamped,
          subtitleLines: subtitleForRender,
          renderedScenes: scenesForDraft,
          sourcePath: jobSource.path,
          outputPath: finalOutput.path,
          addWatermark: addWatermark,
          brollItems: renderedBrollItems,
        );
        // CapCut-style: export selesai dulu; preview proxy async (tidak ubah MP4 final).
        updateJob(
          job.id,
          RenderStatus.done,
          1.0,
          outputPath: finalOutput.path,
          draftId: draftId,
          error: () {
            final notes = <String>[
              if (subtitleError != null && subtitleError.isNotEmpty)
                subtitleError,
              if (renderNote.trim().isNotEmpty) renderNote.trim(),
            ];
            return notes.isEmpty ? '' : notes.join('\n');
          }(),
        );
        unawaited(DirectActivity.record('render',title:clamped.caption??''));
        final doneJobId = job.id;
        final doneOutput = finalOutput;
        unawaited(() async {
          final previewRecovery = await ProcessRecovery.instance.begin(
            operation: 'Menyiapkan preview hasil',
            phase: 'Membuat preview video',
            background: true,
          );
          try {
            debugPrint('Job $doneJobId: menyiapkan preview ringan (async)');
            final preview = await const PreviewProxyService().prepare(
              doneOutput,
            );
            if (!preview.isFrameSequence) {
              updateJob(
                doneJobId,
                RenderStatus.done,
                1.0,
                outputPath: doneOutput.path,
                previewPath: preview.file.path,
                persist: false,
              );
            }
          } catch (e) {
            debugPrint('Job $doneJobId: preview ringan gagal disiapkan: $e');
          } finally {
            await previewRecovery.finish();
          }
        }());

        // Prefetch result masuk cache lewat _prepareSubtitleCues; await agar
        // job berikutnya langsung cache-hit tanpa race.
        if (prefetchSubtitle != null && prefetchJobId != null) {
          try {
            await prefetchSubtitle.timeout(const Duration(seconds: 180));
            // Abaikan hasil jika job target sudah tidak ada di queue.
            if (!state.queue.any((j) => j.id == prefetchJobId)) {
              debugPrint(
                'Job $prefetchJobId: prefetch diabaikan (job sudah hilang)',
              );
            } else {
              debugPrint(
                'Job $prefetchJobId: prefetch subtitle selesai '
                '(clamped=${prefetchClamped?.index})',
              );
            }
          } catch (e) {
            debugPrint('Prefetch subtitle gagal (abaikan): $e');
          }
        }
        continue;
      } catch (e) {
        final skipped = _skipCurrentRender;
        if (skipped) _skipCurrentRender = false;
        final msg = e.toString();
        final cancelled =
            skipped || msg.contains('Dibatalkan') || msg.contains('dibatalkan');
        // Selalu tutup status terminal — jangan biarkan job stuck di processing.
        if (_renderJobAborted(job.id) || cancelled) {
          if (state.queue.any((j) => j.id == job.id)) {
            updateJob(
              job.id,
              RenderStatus.failed,
              0,
              error: 'Dibatalkan',
              persist: false,
            );
          }
          continue;
        }
        final friendly = _friendlyRenderError(msg);
        updateJob(job.id, RenderStatus.failed, 0, error: friendly);
        debugPrint('Job ${job.id} gagal: $msg');
      } finally {
        _renderAbortCompleter = null;
      }
    }
    _skipCurrentRender = false;
    state = state.copyWith(rendering: false);
    _persistQueue();
    return null;
  }

  String _friendlyRenderError(String raw) {
    final s = raw.toLowerCase();
    if (s.contains('kehabisan memori') ||
        s.contains('out of memory') ||
        s.contains('oom') ||
        s.contains('enomem') ||
        s.contains('cannot allocate')) {
      return 'Memori HP tidak cukup saat render. '
          'App dihentikan dengan pesan ini (bukan crash diam-diam). '
          'Tutup aplikasi lain, lalu coba lagi. Subtitle dan backsound tetap bisa dipakai.';
    }
    if (s.contains('macet') || s.contains('tidak ada progres')) {
      return 'Render macet (mesin video tidak maju). '
          'Coba kualitas lebih rendah atau klip lebih pendek, lalu render lagi.';
    }
    if (s.contains('signal') ||
        s.contains('sigsegv') ||
        s.contains('native crash')) {
      return 'Proses video gagal di mesin render. '
          'Coba video lain / re-encode, atau matikan Auto Focus.';
    }
    if (s.contains('title tts intro') ||
        s.contains('intro suara') ||
        s.contains('edge tts') ||
        s.contains('tts intro')) {
      return 'Gagal membuat Title + TTS intro. '
          'Coba matikan Title+TTS intro, atau cek koneksi untuk Edge/Gemini TTS.';
    }
    if (s.contains('backsound') ||
        (s.contains('bgm') && (s.contains('gagal') || s.contains('mix')))) {
      return 'Gagal mencampur backsound. '
          'Pilih ulang file musik (jangan dari cache sementara), lalu render lagi.';
    }
    if (s.contains('subtitle pass') ||
        (s.contains('membakar subtitle') && s.contains('gagal'))) {
      return 'Gagal membakar subtitle ke video. '
          'Coba style caption Basic, atau render ulang. Video tanpa subtitle tidak dihapus otomatis.';
    }
    // Jangan map tip generik "non-AV1" → pesan AV1. Hanya kalau error decode AV1 nyata.
    final tipOnlyAv1 = s.contains('non-av1') || s.contains('tips:');
    if (!tipOnlyAv1 &&
        (s.contains('av1') || s.contains('libaom')) &&
        (s.contains('decode') ||
            s.contains('decoder') ||
            s.contains('subtitle') ||
            s.contains('hwaccel'))) {
      return 'Video AV1 sering gagal dengan subtitle. '
          'Coba re-encode ke H.264, atau matikan subtitle.';
    }
    if (s.contains('no such file') || s.contains('enoent')) {
      return 'File video tidak ditemukan. Pilih ulang sumbernya.';
    }
    if (s.contains('permission') || s.contains('eacces')) {
      return 'Izin penyimpanan ditolak. Izinkan akses di pengaturan HP.';
    }
    if (s.contains('timeout') || s.contains('timed out')) {
      return 'Proses terlalu lama. Coba klip lebih pendek atau kualitas lebih rendah.';
    }
    // Potong Exception: / Error: prefix supaya tidak teknis.
    var cleaned = raw
        .replaceFirst(RegExp(r'^Exception:\s*', caseSensitive: false), '')
        .replaceFirst(RegExp(r'^Error:\s*', caseSensitive: false), '')
        .trim();
    // Buang tip generik biar tidak menyesatkan.
    cleaned = cleaned
        .replaceAll(
          RegExp(r'\n?Tips:.*$', caseSensitive: false, multiLine: true),
          '',
        )
        .trim();
    if (cleaned.length > 180) {
      cleaned = '${cleaned.substring(0, 177)}…';
    }
    return cleaned.isEmpty ? 'Render gagal. Coba lagi.' : cleaned;
  }

  void clearQueue({VideoPipeline? pipeline}) {
    if (state.rendering) {
      _triggerRenderAbort(pipeline);
    }
    state = state.copyWith(queue: [], rendering: false);
    _persistQueue();
  }

  Future<void> startNewProject() async {
    ++_persistGeneration;
    _projectHydrated = true;
    state = _freshProjectState();
    final defaults = _cachedDefaults;
    if (defaults != null) _applyDefaultsToState(defaults);
    state = state.copyWith(
      clipCount: 1,
      segments: const [
        ClipSegment(
          index: 0,
          start: Duration.zero,
          end: Duration(seconds: 10),
          secondaryStart: Duration.zero,
        ),
      ],
      queue: const [],
      restoredFromCache: false,
      lastProjectUpdatedAt: null,
    );
    await _prefs.clearProject();
    await _prefs.saveQueue(const []);
  }

  void acknowledgeRestoredProject() {
    if (!state.restoredFromCache) return;
    state = state.copyWith(restoredFromCache: false);
  }

  Future<void> deleteRecentProject(String id) async {
    final next = state.recentProjects
        .where((project) => project.id != id)
        .toList();
    final activeProjectId = state.localPath?.toLowerCase();
    final removingActive = activeProjectId == id;
    state = state.copyWith(
      recentProjects: next,
      localPath: removingActive ? null : state.localPath,
      secondaryLocalPath: removingActive ? null : state.secondaryLocalPath,
      sourceInfo: removingActive ? null : state.sourceInfo,
      secondarySourceInfo: removingActive ? null : state.secondarySourceInfo,
      queue: removingActive ? const [] : state.queue,
      lastProjectUpdatedAt: removingActive ? null : state.lastProjectUpdatedAt,
      restoredFromCache: removingActive ? false : state.restoredFromCache,
    );
    if (removingActive) {
      await _prefs.clearProject();
      await _prefs.saveQueue(const []);
    }
    await _prefs.deleteRecentProject(id);
  }

  void _ensureSegments(int desired) {
    final current = List<ClipSegment>.from(state.segments);
    if (current.length < desired) {
      final startIndex = current.length;
      for (var i = startIndex; i < desired; i++) {
        current.add(ClipSegment(index: i));
      }
    } else if (current.length > desired) {
      current.removeRange(desired, current.length);
    }
    state = state.copyWith(segments: current);
  }

  void removeSegment(int index) {
    final updated = List<ClipSegment>.from(state.segments);
    if (index < 0 || index >= updated.length) return;
    updated.removeAt(index);
    final reindexed = List<ClipSegment>.generate(
      updated.length,
      (i) => updated[i].copyWith(index: i),
    );
    state = state.copyWith(segments: reindexed, clipCount: reindexed.length);
    _persistProject();
  }

  ClipSegment? _clampSegment(ClipSegment seg, Duration? videoDuration) {
    if (videoDuration == null) return seg;
    final maxMs = videoDuration.inMilliseconds;
    var startMs = (seg.start ?? Duration.zero).inMilliseconds;
    var endMs =
        (seg.end ?? Duration(milliseconds: startMs + 1000)).inMilliseconds;
    // Toleransi probe/VFR: start sedikit lewat durasi → snap ke akhir video.
    if (startMs >= maxMs) {
      if (startMs <= maxMs + 250 && maxMs > 1000) {
        startMs = maxMs - 1000;
        endMs = maxMs;
      } else {
        return null;
      }
    }
    if (endMs <= startMs) {
      endMs = math.min(startMs + 1000, maxMs);
    }
    final cappedEndMs = endMs > maxMs ? maxMs : endMs;
    // Cap panjang klip sama seperti updateSegment.
    final maxLenMs = const Duration(minutes: 3).inMilliseconds;
    final limitedEnd = math.min(cappedEndMs, startMs + maxLenMs);
    return seg.copyWith(
      start: Duration(milliseconds: startMs),
      end: Duration(milliseconds: limitedEnd),
      secondaryStart: _clampSecondaryStart(seg.secondaryStart ?? seg.start),
    );
  }

  Duration? _clampSecondaryStart(Duration? raw) {
    if (raw == null) return null;
    if (raw.isNegative) return Duration.zero;
    final secondaryDuration = state.secondarySourceInfo?.duration;
    if (secondaryDuration == null) return raw;
    return raw > secondaryDuration ? secondaryDuration : raw;
  }

  Future<(List<SubtitleCue>?, String?)> _prepareSubtitleCues(
    ClipSegment seg,
    VideoPipeline pipeline,
    AiOrchestrator aiOrchestrator,
    String jobId,
  ) async {
    if (!state.includeSubtitles) return (null, null);
    if (_renderJobAborted(jobId)) return (null, null);

    List<SubtitleCue>? cues;
    String? errorMessage;

    // Sama seperti branch main: cache per-klip dari one-click detect dulu.
    final cached = state.transcriptCache[seg.index];
    if (cached != null) {
      cues = _extractCuesForClip(cached, seg);
      if (cues.isEmpty && cached.cues.isNotEmpty) {
        cues = _normalizeSubtitleCuesToClip(cached.cues, seg);
      } else if (cues.isNotEmpty) {
        cues = _ensureClipRelativeCues(cues, seg);
      }
    }

    if ((cues == null || cues.isEmpty) &&
        state.processWindowTranscript != null &&
        state.cachedProcessFrom != null &&
        // Hasil Whisper lokal di jendela panjang sering drift — jangan dipakai
        // untuk burn subtitle kalau mode lokal-only; transcribe ulang per klip.
        !(!KlippodAi.instance.enabled && state.localWhisperReady &&
            state.groqApiKey.trim().isEmpty &&
            state.geminiApiKey.trim().isEmpty)) {
      cues = _extractCuesFromProcessWindow(
        state.processWindowTranscript!,
        seg,
        state.cachedProcessFrom!,
      );
    }

    if ((cues == null || cues.isEmpty) &&
        state.hasAnyAiKey &&
        state.localPath != null) {
      try {
        final clipDuration =
            ((seg.end ?? Duration.zero) - (seg.start ?? Duration.zero)).abs();
        if (_renderJobAborted(jobId)) return (null, null);
        final managed = KlippodAi.instance.enabled;
        final start = seg.start ?? Duration.zero;
        if (managed && state.processWindowTranscript != null &&
            state.cachedProcessFrom != null && start >= state.cachedProcessFrom! &&
            state.cachedProcessTo != null && start + clipDuration <= state.cachedProcessTo!) {
          // Silence within a paid transcript must not trigger another Whisper job.
          return (null, null);
        }
        if (managed && state.subtitleTranslateTarget != SubtitleTranslateTarget.auto) {
          return (null, 'Untuk terjemahan, matikan menit Klippod AI dan pilih AI pribadi.');
        }
        final useLocal =
            state.localWhisperReady &&
            state.groqApiKey.trim().isEmpty &&
            state.geminiApiKey.trim().isEmpty;
        final audio = managed ? null : await pipeline.extractAudioSegment(
          File(state.localPath!),
          start: seg.start ?? Duration.zero,
          duration: clipDuration == Duration.zero
              ? const Duration(minutes: 2)
              : clipDuration,
          mono16k: true,
          asWavPcm: useLocal,
        );
        if (_renderJobAborted(jobId)) return (null, null);
        TranscriptResult transcript;
        try {
          transcript = audio == null
            ? (await KlippodAi.instance.analyze(File(state.localPath!),start,clipDuration,count:0)).transcript
            : await aiOrchestrator.transcribeAudio(
            audioFile: audio,
            groqApiKey: state.groqApiKey,
            geminiApiKey: state.geminiApiKey,
            groqModel: GroqService.defaultTranscriptionModel,
            sourceLanguage: state.sourceLanguage,
          );
        } finally {
          if (audio != null && await audio.exists()) {
            await audio.delete();
          }
        }
        if (state.subtitleTranslateTarget != SubtitleTranslateTarget.auto) {
          transcript = await aiOrchestrator.translateTranscript(
            source: transcript,
            target: state.subtitleTranslateTarget,
            groqApiKey: state.groqApiKey,
            geminiApiKey: state.geminiApiKey,
          );
        }
        state = state.copyWith(
          transcriptCache: {...state.transcriptCache, seg.index: transcript},
        );
        cues = _extractCuesForClip(transcript, seg);
      } catch (e) {
        errorMessage = e.toString();
      }
    }

    if (KlippodAi.instance.enabled && errorMessage != null) return (null,errorMessage);
    if ((cues == null || cues.isEmpty) &&
        seg.caption != null &&
        seg.caption!.trim().isNotEmpty) {
      final clipLen =
          (seg.end != null && seg.start != null && seg.end! > seg.start!)
          ? (seg.end! - seg.start!)
          : const Duration(seconds: 1);
      cues = [
        SubtitleCue(start: Duration.zero, end: clipLen, text: seg.caption!),
      ];
    }

    if (cues != null && cues.isNotEmpty) {
      cues = _ensureClipRelativeCues(cues, seg);
      final offset = Duration(
        milliseconds: state.subtitleStyle.subtitleOffsetMs,
      );
      cues = cues.map((cue) {
        final shifted = cue.withOffset(
          offset,
          text: applySubtitleCase(cue.text, state.subtitleStyle.caseTransform),
        );
        final clampedEnd = shifted.end <= shifted.start
            ? shifted.start + const Duration(milliseconds: 50)
            : shifted.end;
        return SubtitleCue(
          start: shifted.start,
          end: clampedEnd,
          text: shifted.text,
          wordTimings: SubtitleCue.wordTimingsInWindow(
            shifted.wordTimings,
            shifted.start,
            shifted.end,
          ),
        );
      }).toList();
    }

    final finalCues = (cues == null || cues.isEmpty) ? null : cues;
    return (finalCues, errorMessage);
  }

  List<SubtitleCue> _ensureClipRelativeCues(
    List<SubtitleCue> cues,
    ClipSegment seg,
  ) {
    if (cues.isEmpty) return cues;
    final clipLen =
        (seg.end != null && seg.start != null && seg.end! > seg.start!)
        ? (seg.end! - seg.start!)
        : const Duration(seconds: 1);
    final maxEnd = cues.map((c) => c.end).reduce((a, b) => a > b ? a : b);
    if (maxEnd <= clipLen + const Duration(seconds: 2)) return cues;
    return _normalizeSubtitleCuesToClip(cues, seg);
  }

  /// Geser timestamp absolut ke 0..durasi klip (kalau cache masih pakai waktu video penuh).
  List<SubtitleCue> _normalizeSubtitleCuesToClip(
    List<SubtitleCue> cues,
    ClipSegment seg,
  ) {
    if (cues.isEmpty) return const [];
    final segStart = seg.start ?? Duration.zero;
    final clipLen =
        (seg.end != null && seg.start != null && seg.end! > seg.start!)
        ? (seg.end! - seg.start!)
        : const Duration(seconds: 1);
    final minStart = cues.map((c) => c.start).reduce((a, b) => a < b ? a : b);
    // Jangan pakai maxStart ≈ clipLen sebagai sinyal absolut — cue relatif 0..durasi
    // sering berakhir dekat clipLen dan akan salah dikurangi segStart.
    final looksAbsolute = segStart > Duration.zero && minStart >= segStart;
    final out = <SubtitleCue>[];
    for (final c in cues) {
      final text = c.text.trim();
      if (text.isEmpty) continue;
      if (looksAbsolute) {
        // Geser cue + word timings bersama-sama, lalu clamp ke durasi klip.
        final shifted = c.withOffset(-segStart, text: text);
        var st = shifted.start;
        var en = shifted.end;
        if (st < Duration.zero) st = Duration.zero;
        if (en > clipLen) en = clipLen;
        if (en <= st) continue;
        out.add(
          SubtitleCue(
            start: st,
            end: en,
            text: text,
            wordTimings: SubtitleCue.wordTimingsInWindow(
              shifted.wordTimings,
              st,
              en,
            ),
          ),
        );
      } else {
        var st = c.start;
        var en = c.end;
        if (st < Duration.zero) st = Duration.zero;
        if (en > clipLen) en = clipLen;
        if (en <= st) continue;
        out.add(
          SubtitleCue(
            start: st,
            end: en,
            text: text,
            wordTimings: SubtitleCue.wordTimingsInWindow(c.wordTimings, st, en),
          ),
        );
      }
    }
    return out;
  }

  List<SubtitleCue> _extractCuesFromProcessWindow(
    TranscriptResult transcript,
    ClipSegment seg,
    Duration processFrom,
  ) {
    final segStart = seg.start ?? Duration.zero;
    final segEnd = seg.end ?? (segStart + const Duration(seconds: 1));
    final winStart = segStart - processFrom;
    final winEnd = segEnd - processFrom;
    if (winEnd <= winStart) return const [];

    final adjusted = <SubtitleCue>[];
    for (final c in transcript.cues) {
      final st = c.start;
      final en = c.end;
      if (en <= st) continue;
      if (en <= winStart || st >= winEnd) continue;
      final clampedStart = st < winStart ? winStart : st;
      final clampedEnd = en > winEnd ? winEnd : en;
      final text = c.text.trim();
      if (text.isEmpty) continue;
      adjusted.add(
        SubtitleCue(
          start: clampedStart - winStart,
          end: clampedEnd - winStart,
          text: text,
          // Word masih di timeline process-window → potong lalu rebase ke 0 klip.
          wordTimings: SubtitleCue.wordTimingsInWindow(
            c.wordTimings,
            clampedStart,
            clampedEnd,
            rebaseToZeroFrom: winStart,
          ),
        ),
      );
    }
    return adjusted;
  }

  List<SubtitleCue> _extractCuesForClip(
    TranscriptResult transcript,
    ClipSegment seg,
  ) {
    final clipStart = Duration.zero;
    final clipEnd =
        (seg.end != null && seg.start != null && seg.end! > seg.start!)
        ? (seg.end! - seg.start!)
        : (seg.end ?? const Duration(seconds: 1));
    final adjusted = <SubtitleCue>[];

    for (final c in transcript.cues) {
      final st = c.start;
      final en = c.end;
      if (en <= st) continue;
      if (en <= clipStart || st >= clipEnd) continue; // outside clip
      final clampedStart = st < clipStart ? clipStart : st;
      final clampedEnd = en > clipEnd ? clipEnd : en;
      final text = c.text.trim();
      if (text.isEmpty) continue;
      // offset ke awal klip
      adjusted.add(
        SubtitleCue(
          start: clampedStart - clipStart,
          end: clampedEnd - clipStart,
          text: text,
          wordTimings: SubtitleCue.wordTimingsInWindow(
            c.wordTimings,
            clampedStart,
            clampedEnd,
          ),
        ),
      );
    }

    // jika tidak ada segmen tapi ada teks, fallback pakai teks penuh
    if (adjusted.isEmpty && transcript.text.isNotEmpty) {
      adjusted.add(
        SubtitleCue(
          start: Duration.zero,
          end: clipEnd - clipStart,
          text: transcript.text,
        ),
      );
    }
    return adjusted;
  }

  void _persistQueue() {
    unawaited(_prefs.saveQueue(state.queue, localPath: state.localPath));
  }

  void _persistGroqPrefs() {
    unawaited(
      _prefs.saveGroqPreferences(
        connectionState: state.groqConnectionState,
        promptMode: state.groqPromptMode,
        autoClipEngine: state.autoClipEngine,
        selectedTranscriptionModel: state.selectedTranscriptionModel,
        selectedClipModel: state.selectedClipModel,
        modelCatalog: state.groqModelCatalog,
      ),
    );
  }

  void _persistOverlay() {
    unawaited(_prefs.saveOverlay(state.overlay));
    _persistProject();
  }

  Future<String?> _saveDraftAfterRender({
    required RenderJob job,
    required ClipSegment clamped,
    required List<SubtitleCue>? subtitleLines,
    required String outputPath,
    required bool addWatermark,
    required List<BrollItem> brollItems,
    List<ClipScene>? renderedScenes,
    String? sourcePath,
  }) async {
    final draftId = job.draftId ?? 'draft-${job.id}';
    final now = DateTime.now();
    final actualSourcePath = sourcePath ?? state.localPath!;
    int? mtime;
    int? secondaryMtime;
    try {
      mtime = (await File(
        actualSourcePath,
      ).lastModified()).millisecondsSinceEpoch;
    } catch (_) {}
    final secondary = state.secondaryLocalPath;
    if (secondary != null && secondary.isNotEmpty) {
      try {
        secondaryMtime = (await File(
          secondary,
        ).lastModified()).millisecondsSinceEpoch;
      } catch (_) {}
    }
    final existing = await _draftStore.load(draftId);
    final cues =
        subtitleLines ??
        state.transcriptCache[clamped.index]?.cues ??
        const <SubtitleCue>[];
    final title = (clamped.caption ?? '').trim();
    final draft = ClipDraft(
      draftId: draftId,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
      localPath: actualSourcePath,
      secondaryLocalPath: state.secondaryLocalPath,
      sourceMtimeMs: mtime,
      secondaryMtimeMs: secondaryMtime,
      start:
          renderedScenes?.firstOrNull?.sourceStart ??
          clamped.start ??
          Duration.zero,
      end:
          renderedScenes?.lastOrNull?.sourceEnd ??
          clamped.end ??
          ((clamped.start ?? Duration.zero) + const Duration(seconds: 1)),
      scenes:
          renderedScenes ??
          (state.clipScopedEditing && state.scenes.isNotEmpty
              ? state.scenes
              : [
                  ClipScene(
                    id: 'scene-0',
                    sourceStart: clamped.start ?? Duration.zero,
                    sourceEnd:
                        clamped.end ??
                        ((clamped.start ?? Duration.zero) +
                            const Duration(seconds: 1)),
                  ),
                ]),
      secondaryStart: clamped.secondaryStart,
      hookScore: clamped.hookScore,
      mode: state.mode,
      ratio: state.ratio,
      layoutTemplate: state.layoutTemplate,
      gamerLayout: state.gamerLayout,
      includeSubtitles: state.includeSubtitles,
      subtitleStyle: state.subtitleStyle,
      subtitleCues: cues,
      titleCardEnabled: state.clipTitleCardEnabled,
      titleTemplateId: state.clipTitleTemplateId,
      titleText: title,
      titleCardPosX: state.clipTitleCardPosX,
      titleCardPosY: state.clipTitleCardPosY,
      titleCardWidth: state.clipTitleCardWidth,
      bgmTrack: state.bgmTrack,
      titleIntroTts: state.titleIntroTts,
      emphasisZoom: state.emphasisZoom,
      sfxEnabled: state.sfxEnabled,
      voiceVolume: state.voiceVolume,
      brollInsert: state.brollInsert,
      brollAutoFill: state.brollAutoFill,
      brollItems: List<BrollItem>.unmodifiable(brollItems),
      overlay: state.overlay,
      renderQuality: state.renderQuality,
      lastAddWatermark: addWatermark,
      latestOutputPath: outputPath,
      label: job.label,
      autoFocusCache: existing?.autoFocusCache,
      autoFocusCacheKey:
          existing?.autoFocusCacheKey ??
          _autoFocusCacheKeyFor(
            actualSourcePath,
            clamped.start ?? Duration.zero,
            clamped.end ?? Duration.zero,
          ),
    );
    try {
      await _draftStore.save(draft);
      if (state.activeDraftId == draftId) {
        // Tetap sync cache cues di mode edit.
        state = state.copyWith(
          transcriptCache: {
            ...state.transcriptCache,
            0: TranscriptResult(
              text: cues.map((c) => c.text).join(' '),
              cues: cues,
            ),
          },
        );
      }
      return draftId;
    } catch (e) {
      debugPrint('_saveDraftAfterRender: $e');
      return draftId;
    }
  }

  String _autoFocusCacheKeyFor(String path, Duration start, Duration end) {
    return '$path|${start.inMilliseconds}|${end.inMilliseconds}|af1';
  }

  /// Buka snapshot 1 short untuk diedit (backup project aktif).
  Future<String?> applyClipDraft(
    ClipDraft draft, {
    VideoPipeline? pipeline,
  }) async {
    final source = File(draft.localPath);
    if (!await source.exists()) {
      return 'File video sumber tidak ditemukan. Pilih ulang video.';
    }
    if (draft.secondaryLocalPath != null &&
        draft.secondaryLocalPath!.isNotEmpty) {
      if (!await File(draft.secondaryLocalPath!).exists()) {
        return 'File video sekunder tidak ditemukan.';
      }
    }
    if (!state.clipScopedEditing) {
      _preDraftBackup = state;
    }
    VideoSourceInfo? info;
    VideoSourceInfo? secondaryInfo;
    try {
      if (pipeline != null) {
        info = await pipeline.useLocalSource(source);
        if (draft.secondaryLocalPath != null &&
            draft.secondaryLocalPath!.isNotEmpty) {
          secondaryInfo = await pipeline.probeLocalFile(
            File(draft.secondaryLocalPath!),
          );
        }
      }
    } catch (e) {
      debugPrint('applyClipDraft probe: $e');
    }
    final scenes = draft.scenes.isNotEmpty
        ? draft.scenes
        : [
            ClipScene(
              id: 'scene-0',
              sourceStart: draft.start,
              sourceEnd: draft.end,
            ),
          ];
    _projectHydrated = true;
    var fallbackSourceDuration = draft.end;
    for (final scene in scenes) {
      if (scene.sourceEnd > fallbackSourceDuration) {
        fallbackSourceDuration = scene.sourceEnd;
      }
    }
    if (fallbackSourceDuration <= Duration.zero) {
      fallbackSourceDuration = const Duration(seconds: 1);
    }
    info ??= VideoSourceInfo(
      duration: fallbackSourceDuration,
      width: 1080,
      height: 1920,
      sizeBytes: await source.length(),
    );
    final segment = draft.asSegment(index: 0);
    final segDur = draft.clipDuration > Duration.zero
        ? draft.clipDuration
        : const Duration(seconds: 1);
    final cues = <SubtitleCue>[
      for (final c in draft.subtitleCues)
        if (c.end > Duration.zero && c.start < segDur)
          SubtitleCue(
            start: c.start.isNegative ? Duration.zero : c.start,
            end: c.end > segDur ? segDur : c.end,
            text: c.text,
            wordTimings: c.wordTimings,
          ),
    ].where((c) => c.end > c.start).toList();
    _captionsOff=!draft.includeSubtitles;
    state = state.copyWith(
      localPath: draft.localPath,
      secondaryLocalPath: draft.secondaryLocalPath,
      sourceInfo: info,
      secondarySourceInfo: secondaryInfo,
      mode: draft.mode,
      clipCount: 1,
      segments: [segment],
      includeSubtitles: draft.includeSubtitles,
      ratio: draft.ratio,
      subtitleStyle: draft.subtitleStyle,
      transcriptCache: {
        0: TranscriptResult(
          text: cues.map((c) => c.text).join(' '),
          cues: cues,
        ),
      },
      overlay: draft.overlay,
      gamerLayout: draft.gamerLayout,
      layoutTemplate: draft.layoutTemplate,
      renderQuality: draft.renderQuality,
      clipTitleCardEnabled: draft.titleCardEnabled,
      clipTitleTemplateId: draft.titleTemplateId,
      clipTitleCardPosX: draft.titleCardPosX,
      clipTitleCardPosY: draft.titleCardPosY,
      clipTitleCardWidth: draft.titleCardWidth,
      bgmTrack: draft.bgmTrack,
      titleIntroTts: draft.titleIntroTts,
      emphasisZoom: draft.emphasisZoom,
      sfxEnabled: draft.sfxEnabled,
      voiceVolume: draft.voiceVolume,
      brollInsert: draft.brollInsert,
      brollAutoFill: draft.brollAutoFill,
      brollItems: List<BrollItem>.unmodifiable(draft.brollItems),
      processWindowTranscript: null,
      cachedProcessFrom: null,
      cachedProcessTo: null,
      autoDetectCacheKey: null,
      queue: const [],
      clipScopedEditing: true,
      activeDraftId: draft.draftId,
      scenes: List<ClipScene>.unmodifiable(scenes),
    );
    return null;
  }

  Future<void> exitClipDraftEdit() async {
    final backup = _preDraftBackup;
    _preDraftBackup = null;
    // Ambil hasil re-export terbaru (kalau ada) untuk sinkron ke queue utama,
    // supaya "Preview hasil" memutar hasil edit baru, bukan yang lama.
    final activeId = state.activeDraftId;
    RenderJob? reexported;
    for (final j in state.queue.reversed) {
      if (j.status == RenderStatus.done &&
          j.outputPath != null &&
          j.outputPath!.isNotEmpty &&
          (activeId == null || j.draftId == activeId)) {
        reexported = j;
        break;
      }
    }
    if (backup != null) {
      var restoredQueue = backup.queue;
      if (reexported != null && activeId != null) {
        restoredQueue = backup.queue.map((job) {
          if (job.draftId == activeId) {
            return RenderJob(
              id: job.id,
              label: job.label,
              segmentIndex: job.segmentIndex,
              status: RenderStatus.done,
              progress: 1.0,
              errorMessage: null,
              outputPath: reexported!.outputPath,
              previewPath: reexported.previewPath,
              debugInfo: job.debugInfo,
              draftId: job.draftId,
            );
          }
          return job;
        }).toList();
      }
      state = backup.copyWith(
        queue: restoredQueue,
        clipScopedEditing: false,
        activeDraftId: null,
        rendering: false,
      );
      _persistQueue();
    } else {
      state = state.copyWith(clipScopedEditing: false, activeDraftId: null);
    }
  }

  Future<void> syncActiveDraftFromState() async {
    final id = state.activeDraftId;
    if (id == null || !state.clipScopedEditing) return;
    final generation = ++_persistGeneration;
    final snapshot = state;
    final existing = await _draftStore.load(id);
    if (existing == null) return;
    if (generation != _persistGeneration) return;
    final seg = snapshot.segments.isNotEmpty
        ? snapshot.segments.first
        : existing.asSegment();
    final cues =
        snapshot.transcriptCache[0]?.cues ??
        snapshot.transcriptCache[seg.index]?.cues ??
        existing.subtitleCues;
    final updated = existing.copyWith(
      updatedAt: DateTime.now(),
      localPath: snapshot.localPath ?? existing.localPath,
      secondaryLocalPath: snapshot.secondaryLocalPath,
      start: seg.start ?? existing.start,
      end: seg.end ?? existing.end,
      scenes: snapshot.scenes.isEmpty ? existing.scenes : snapshot.scenes,
      secondaryStart: seg.secondaryStart,
      hookScore: seg.hookScore,
      mode: snapshot.mode,
      ratio: snapshot.ratio,
      layoutTemplate: snapshot.layoutTemplate,
      gamerLayout: snapshot.gamerLayout,
      includeSubtitles: snapshot.includeSubtitles,
      subtitleStyle: snapshot.subtitleStyle,
      subtitleCues: cues,
      titleCardEnabled: snapshot.clipTitleCardEnabled,
      titleTemplateId: snapshot.clipTitleTemplateId,
      titleText: (seg.caption ?? existing.titleText).trim(),
      titleCardPosX: snapshot.clipTitleCardPosX,
      titleCardPosY: snapshot.clipTitleCardPosY,
      titleCardWidth: snapshot.clipTitleCardWidth,
      bgmTrack: snapshot.bgmTrack,
      titleIntroTts: snapshot.titleIntroTts,
      emphasisZoom: snapshot.emphasisZoom,
      sfxEnabled: snapshot.sfxEnabled,
      voiceVolume: snapshot.voiceVolume,
      brollInsert: snapshot.brollInsert,
      brollAutoFill: snapshot.brollAutoFill,
      brollItems: snapshot.brollItems,
      overlay: snapshot.overlay,
      renderQuality: snapshot.renderQuality,
      label: existing.label,
    );
    if (generation != _persistGeneration) return;
    await _draftStore.save(updated);
  }

  Future<ClipDraft?> loadClipDraft(String draftId) => _draftStore.load(draftId);

  void setTitleCardText(String text) {
    if (state.segments.isEmpty) return;
    final trimmed = text.trim();
    final updated = List<ClipSegment>.from(state.segments);
    final old = updated[0];
    updated[0] = ClipSegment(
      index: old.index,
      start: old.start,
      end: old.end,
      secondaryStart: old.secondaryStart,
      enabled: old.enabled,
      caption: trimmed.isEmpty ? null : trimmed,
      hookScore: old.hookScore,
    );
    state = state.copyWith(
      segments: state.clipScopedEditing ? [updated[0]] : updated,
    );
    _persistProject();
  }

  bool splitSceneAtOutputPlayhead(Duration outputPlayhead) {
    if (!state.clipScopedEditing || state.scenes.isEmpty) return false;
    final timeline = ClipTimelineMap(state.scenes);
    final entry = timeline.entryAtOutput(outputPlayhead);
    if (entry == null ||
        outputPlayhead <= entry.outputStart ||
        outputPlayhead >= entry.outputEnd) {
      return false;
    }
    final sourceTime = timeline.sourceTimeAt(outputPlayhead);
    if (sourceTime == null ||
        sourceTime <= entry.scene.sourceStart ||
        sourceTime >= entry.scene.sourceEnd) {
      return false;
    }
    final index = state.scenes.indexOf(entry.scene);
    final token = DateTime.now().microsecondsSinceEpoch;
    final next = [...state.scenes];
    next.replaceRange(index, index + 1, [
      entry.scene.copyWith(sourceEnd: sourceTime),
      ClipScene(
        id: '${entry.scene.id}-split-$token',
        sourceStart: sourceTime,
        sourceEnd: entry.scene.sourceEnd,
      ),
    ]);
    state = state.copyWith(scenes: List.unmodifiable(next));
    _persistProject();
    return true;
  }

  bool splitClipSceneAt(Duration outputPlayhead) =>
      splitSceneAtOutputPlayhead(outputPlayhead);

  bool addSceneSourceRange(Duration sourceStart, Duration sourceEnd) {
    if (!state.clipScopedEditing) return false;
    var start = sourceStart;
    var end = sourceEnd;
    final sourceDuration = state.sourceInfo?.duration;
    if (start.isNegative) start = Duration.zero;
    if (sourceDuration != null && end > sourceDuration) end = sourceDuration;
    if (end <= start || end - start < const Duration(milliseconds: 250)) {
      return false;
    }
    final next = [
      ...state.scenes,
      ClipScene(
        id: 'scene-${DateTime.now().microsecondsSinceEpoch}',
        sourceStart: start,
        sourceEnd: end,
      ),
    ];
    _setSceneEditState(next, _currentDraftCues(), state.brollItems);
    return true;
  }

  bool resizeSceneSourceRange(
    String sceneId, {
    required Duration sourceStart,
    required Duration sourceEnd,
  }) {
    if (!state.clipScopedEditing || state.scenes.isEmpty) return false;
    final index = state.scenes.indexWhere((scene) => scene.id == sceneId);
    if (index < 0) return false;
    var start = sourceStart;
    var end = sourceEnd;
    final sourceDuration = state.sourceInfo?.duration;
    if (start.isNegative) start = Duration.zero;
    if (sourceDuration != null && end > sourceDuration) end = sourceDuration;
    if (end <= start) return false;

    final oldMap = ClipTimelineMap(state.scenes);
    final entry = oldMap.entries[index];
    final oldScene = entry.scene;
    final nextScene = oldScene.copyWith(sourceStart: start, sourceEnd: end);
    if (nextScene == oldScene) return false;

    final overlapStart = start > oldScene.sourceStart
        ? start
        : oldScene.sourceStart;
    final overlapEnd = end < oldScene.sourceEnd ? end : oldScene.sourceEnd;
    final pieces = <_RetainedTimelinePiece>[];
    if (entry.outputStart > Duration.zero) {
      pieces.add(
        _RetainedTimelinePiece(Duration.zero, entry.outputStart, Duration.zero),
      );
    }
    if (overlapEnd > overlapStart) {
      pieces.add(
        _RetainedTimelinePiece(
          entry.outputStart + (overlapStart - oldScene.sourceStart),
          entry.outputStart + (overlapEnd - oldScene.sourceStart),
          entry.outputStart + (overlapStart - start),
        ),
      );
    }
    if (entry.outputEnd < oldMap.outputDuration) {
      pieces.add(
        _RetainedTimelinePiece(
          entry.outputEnd,
          oldMap.outputDuration,
          entry.outputStart + nextScene.duration,
        ),
      );
    }
    final next = [...state.scenes];
    next[index] = nextScene;
    _applySceneTimelineChange(next, pieces);
    return true;
  }

  bool resizeClipSceneSourceRange(
    String sceneId, {
    required Duration sourceStart,
    required Duration sourceEnd,
  }) => resizeSceneSourceRange(
    sceneId,
    sourceStart: sourceStart,
    sourceEnd: sourceEnd,
  );

  bool reorderScene(Object sceneOrIndex, int newIndex) {
    final oldIndex = sceneOrIndex is int
        ? sceneOrIndex
        : state.scenes.indexWhere((scene) => scene.id == sceneOrIndex);
    if (!state.clipScopedEditing ||
        oldIndex < 0 ||
        oldIndex >= state.scenes.length ||
        newIndex < 0 ||
        newIndex >= state.scenes.length ||
        oldIndex == newIndex) {
      return false;
    }
    final next = [...state.scenes];
    final scene = next.removeAt(oldIndex);
    next.insert(newIndex, scene);
    // Subtitle and B-roll are output-timeline annotations: reorder does not
    // move their timestamps.
    state = state.copyWith(scenes: List.unmodifiable(next));
    _persistProject();
    return true;
  }

  bool reorderClipScene(int oldIndex, int newIndex) =>
      reorderScene(oldIndex, newIndex);

  bool reorderClipSceneById(String sceneId, int newIndex) =>
      reorderScene(sceneId, newIndex);

  bool deleteScene(String sceneId) {
    if (!state.clipScopedEditing || state.scenes.length <= 1) return false;
    final oldMap = ClipTimelineMap(state.scenes);
    final index = state.scenes.indexWhere((scene) => scene.id == sceneId);
    if (index < 0) return false;
    final entry = oldMap.entries[index];
    final pieces = <_RetainedTimelinePiece>[];
    if (entry.outputStart > Duration.zero) {
      pieces.add(
        _RetainedTimelinePiece(Duration.zero, entry.outputStart, Duration.zero),
      );
    }
    if (entry.outputEnd < oldMap.outputDuration) {
      pieces.add(
        _RetainedTimelinePiece(
          entry.outputEnd,
          oldMap.outputDuration,
          entry.outputStart,
        ),
      );
    }
    final next = [...state.scenes]..removeAt(index);
    _applySceneTimelineChange(next, pieces);
    return true;
  }

  bool deleteClipScene(String sceneId) => deleteScene(sceneId);

  bool resetToOneScene() {
    if (!state.clipScopedEditing || state.scenes.isEmpty) return false;
    final segment = state.segments.isNotEmpty ? state.segments.first : null;
    final first = state.scenes.first;
    final start = segment?.start ?? first.sourceStart;
    final end = segment?.end ?? state.scenes.last.sourceEnd;
    if (end <= start) return false;
    final scene = ClipScene(id: first.id, sourceStart: start, sourceEnd: end);
    final duration = scene.duration;
    final cues = _currentDraftCues()
        .where((cue) => cue.start < duration && cue.end > Duration.zero)
        .map(
          (cue) => SubtitleCue(
            start: cue.start.isNegative ? Duration.zero : cue.start,
            end: cue.end > duration ? duration : cue.end,
            text: cue.text,
            wordTimings: SubtitleCue.wordTimingsInWindow(
              cue.wordTimings,
              Duration.zero,
              duration,
            ),
          ),
        )
        .where((cue) => cue.end > cue.start)
        .toList();
    final broll = state.brollItems
        .where((item) => item.endSeconds > 0)
        .map((item) => item.clampToDuration(duration.inMilliseconds / 1000))
        .where((item) => item.endSeconds > item.startSeconds)
        .toList();
    _setSceneEditState([scene], cues, broll);
    return true;
  }

  bool resetClipScenes() => resetToOneScene();

  void _applySceneTimelineChange(
    List<ClipScene> scenes,
    List<_RetainedTimelinePiece> pieces,
  ) {
    final cues = _rebaseCues(_currentDraftCues(), pieces);
    final broll = _rebaseBroll(state.brollItems, pieces);
    _setSceneEditState(scenes, cues, broll);
  }

  List<SubtitleCue> _currentDraftCues() {
    if (state.transcriptCache[0] case final cached?) return cached.cues;
    if (state.segments.isNotEmpty) {
      return state.transcriptCache[state.segments.first.index]?.cues ??
          const [];
    }
    return const [];
  }

  void _setSceneEditState(
    List<ClipScene> scenes,
    List<SubtitleCue> cues,
    List<BrollItem> broll,
  ) {
    final text = cues.map((cue) => cue.text).join(' ');
    final transcript = TranscriptResult(text: text, cues: cues);
    var segments = state.segments;
    if (segments.isNotEmpty && scenes.isNotEmpty) {
      var envelopeStart = scenes.first.sourceStart;
      var envelopeEnd = scenes.first.sourceEnd;
      for (final scene in scenes.skip(1)) {
        if (scene.sourceStart < envelopeStart) {
          envelopeStart = scene.sourceStart;
        }
        if (scene.sourceEnd > envelopeEnd) envelopeEnd = scene.sourceEnd;
      }
      segments = [
        segments.first.copyWith(start: envelopeStart, end: envelopeEnd),
      ];
    }
    state = state.copyWith(
      scenes: List.unmodifiable(scenes),
      segments: segments,
      brollItems: List.unmodifiable(broll),
      transcriptCache: {
        ...state.transcriptCache,
        0: transcript,
        if (state.segments.isNotEmpty) state.segments.first.index: transcript,
      },
    );
    _persistProject();
  }

  List<SubtitleCue> _rebaseCues(
    List<SubtitleCue> cues,
    List<_RetainedTimelinePiece> pieces,
  ) {
    final result = <SubtitleCue>[];
    for (final cue in cues) {
      for (final piece in pieces) {
        final start = cue.start > piece.oldStart ? cue.start : piece.oldStart;
        final end = cue.end < piece.oldEnd ? cue.end : piece.oldEnd;
        if (end <= start) continue;
        final mappedStart = piece.map(start);
        final mappedEnd = piece.map(end);
        final words = <SubtitleWordTiming>[];
        for (final word in cue.wordTimings ?? const <SubtitleWordTiming>[]) {
          final wordStart = word.start > start ? word.start : start;
          final wordEnd = word.end < end ? word.end : end;
          if (wordEnd <= wordStart) continue;
          words.add(
            SubtitleWordTiming(
              word: word.word,
              start: piece.map(wordStart),
              end: piece.map(wordEnd),
            ),
          );
        }
        result.add(
          SubtitleCue(
            start: mappedStart,
            end: mappedEnd,
            text: cue.text,
            wordTimings: words.isEmpty ? null : words,
          ),
        );
      }
    }
    result.sort((a, b) => a.start.compareTo(b.start));
    return result;
  }

  Future<List<BrollItem>> _filterExistingBrollItems(
    List<BrollItem> items,
  ) async {
    final valid = <BrollItem>[];
    for (final item in items) {
      final path = item.localPath.trim();
      if (path.isEmpty) continue;
      final file = File(path);
      if (await file.exists() && await file.length() > 0) {
        valid.add(item);
      }
    }
    return valid;
  }

  List<BrollItem> _rebaseBroll(
    List<BrollItem> items,
    List<_RetainedTimelinePiece> pieces,
  ) {
    final result = <BrollItem>[];
    for (final item in items) {
      final oldStart = Duration(
        microseconds: (item.startSeconds * Duration.microsecondsPerSecond)
            .round(),
      );
      final oldEnd = Duration(
        microseconds: (item.endSeconds * Duration.microsecondsPerSecond)
            .round(),
      );
      var part = 0;
      for (final piece in pieces) {
        final start = oldStart > piece.oldStart ? oldStart : piece.oldStart;
        final end = oldEnd < piece.oldEnd ? oldEnd : piece.oldEnd;
        if (end <= start) continue;
        final mappedStart = piece.map(start);
        final mappedEnd = piece.map(end);
        final startSeconds =
            mappedStart.inMicroseconds / Duration.microsecondsPerSecond;
        final endSeconds =
            mappedEnd.inMicroseconds / Duration.microsecondsPerSecond;
        if (endSeconds - startSeconds < BrollItem.minimumDurationSeconds) {
          continue;
        }
        result.add(
          item.copyWith(
            id: part == 0 ? item.id : '${item.id}-part-$part',
            startSeconds: startSeconds,
            endSeconds: endSeconds,
            sourceOffsetSeconds:
                item.sourceOffsetSeconds +
                (start - oldStart).inMicroseconds /
                    Duration.microsecondsPerSecond,
          ),
        );
        part++;
      }
    }
    result.sort((a, b) => a.startSeconds.compareTo(b.startSeconds));
    return result;
  }

  /// Crop window short (absolute di timeline sumber). Cue di-shift ikut.
  void trimClipScopedWindow(Duration newStart, Duration newEnd) {
    if (!state.clipScopedEditing || state.segments.isEmpty) return;
    final sourceDur = state.sourceInfo?.duration ?? const Duration(minutes: 10);
    var start = newStart;
    var end = newEnd;
    if (start.isNegative) start = Duration.zero;
    if (end > sourceDur) end = sourceDur;
    if (end <= start) {
      end = start + const Duration(seconds: 1);
      if (end > sourceDur) {
        end = sourceDur;
        start = end - const Duration(seconds: 1);
        if (start.isNegative) start = Duration.zero;
      }
    }
    final old = state.segments.first;
    final oldStart = old.start ?? Duration.zero;
    final cached = state.transcriptCache[0] ?? state.transcriptCache[old.index];
    final absCues = <SubtitleCue>[];
    for (final c in cached?.cues ?? const <SubtitleCue>[]) {
      absCues.add(
        SubtitleCue(
          start: c.start + oldStart,
          end: c.end + oldStart,
          text: c.text,
          wordTimings: c.wordTimings
              ?.map(
                (w) => SubtitleWordTiming(
                  word: w.word,
                  start: w.start + oldStart,
                  end: w.end + oldStart,
                ),
              )
              .toList(),
        ),
      );
    }
    final relCues = <SubtitleCue>[];
    for (final c in absCues) {
      if (c.end <= start || c.start >= end) continue;
      var s = c.start - start;
      var e = c.end - start;
      if (s.isNegative) s = Duration.zero;
      final maxEnd = end - start;
      if (e > maxEnd) e = maxEnd;
      if (e <= s) continue;
      List<SubtitleWordTiming>? words;
      if (c.wordTimings != null) {
        words = SubtitleCue.wordTimingsInWindow(
          c.wordTimings,
          start,
          end,
          rebaseToZeroFrom: start,
        );
      }
      relCues.add(
        SubtitleCue(start: s, end: e, text: c.text, wordTimings: words),
      );
    }
    final nextSeg = ClipSegment(
      index: 0,
      start: start,
      end: end,
      secondaryStart: old.secondaryStart,
      enabled: true,
      caption: old.caption,
      hookScore: old.hookScore,
    );
    final shiftSeconds = (start - oldStart).inMilliseconds / 1000.0;
    final nextDurationSeconds = (end - start).inMilliseconds / 1000.0;
    final rebasedBroll = <BrollItem>[];
    for (final item in state.brollItems) {
      final shiftedStart = item.startSeconds - shiftSeconds;
      final shiftedEnd = item.endSeconds - shiftSeconds;
      if (shiftedEnd <= 0 || shiftedStart >= nextDurationSeconds) continue;
      final clippedStart = shiftedStart.clamp(0.0, nextDurationSeconds);
      final clippedEnd = shiftedEnd.clamp(0.0, nextDurationSeconds);
      if (clippedEnd - clippedStart < BrollItem.minimumDurationSeconds) {
        continue;
      }
      rebasedBroll.add(
        item.copyWith(
          startSeconds: clippedStart,
          endSeconds: clippedEnd,
          sourceOffsetSeconds:
              item.sourceOffsetSeconds + math.max(0.0, -shiftedStart),
        ),
      );
    }
    state = state.copyWith(
      segments: [nextSeg],
      scenes: [
        ClipScene(
          id: state.scenes.isEmpty ? 'scene-0' : state.scenes.first.id,
          sourceStart: start,
          sourceEnd: end,
        ),
      ],
      brollItems: List<BrollItem>.unmodifiable(rebasedBroll),
      transcriptCache: {
        0: TranscriptResult(
          text: relCues.map((c) => c.text).join(' '),
          cues: relCues,
        ),
      },
    );
    _persistProject();
  }

  void setDraftSubtitleCues(List<SubtitleCue> cues) {
    final normalized = SubtitleCue.normalizeList(cues);
    final text = normalized.map((c) => c.text).join(' ');
    state = state.copyWith(
      transcriptCache: {
        ...state.transcriptCache,
        0: TranscriptResult(text: text, cues: normalized),
        if (state.segments.isNotEmpty)
          state.segments.first.index: TranscriptResult(
            text: text,
            cues: normalized,
          ),
      },
    );
    _persistProject();
  }

  TranscriptResult? _draftSubtitleTranscript() {
    return state.transcriptCache[0] ??
        (state.segments.isNotEmpty
            ? state.transcriptCache[state.segments.first.index]
            : null);
  }

  void updateDraftSubtitleCueText(int cueIndex, String text) {
    final cached = _draftSubtitleTranscript();
    if (cached == null || cueIndex < 0 || cueIndex >= cached.cues.length) {
      return;
    }
    final next = [...cached.cues];
    next[cueIndex] = next[cueIndex].withEditedText(text);
    setDraftSubtitleCues(next);
  }

  void updateDraftSubtitleCueTiming(
    int cueIndex,
    Duration start,
    Duration end,
  ) {
    final cached = _draftSubtitleTranscript();
    if (cached == null || cueIndex < 0 || cueIndex >= cached.cues.length) {
      return;
    }
    final next = [...cached.cues];
    next[cueIndex] = next[cueIndex].resized(start, end);
    setDraftSubtitleCues(next);
  }

  void moveDraftSubtitleCue(int cueIndex, Duration delta) {
    final cached = _draftSubtitleTranscript();
    if (cached == null || cueIndex < 0 || cueIndex >= cached.cues.length) {
      return;
    }
    final next = [...cached.cues];
    next[cueIndex] = next[cueIndex].movedBy(delta);
    setDraftSubtitleCues(next);
  }

  void splitDraftSubtitleCue(
    int cueIndex, {
    Duration? position,
    int? wordIndex,
  }) {
    final cached = _draftSubtitleTranscript();
    if (cached == null || cueIndex < 0 || cueIndex >= cached.cues.length) {
      return;
    }
    final cue = cached.cues[cueIndex];
    final split = wordIndex == null
        ? cue.splitAt(position ?? cue.start + (cue.end - cue.start) ~/ 2)
        : cue.splitAtWord(wordIndex, position: position);
    if (split.length != 2) return;
    final next = [...cached.cues]
      ..removeAt(cueIndex)
      ..insertAll(cueIndex, split);
    setDraftSubtitleCues(next);
  }

  void mergeDraftSubtitleCueWithNext(int cueIndex) {
    final cached = _draftSubtitleTranscript();
    if (cached == null || cueIndex < 0 || cueIndex + 1 >= cached.cues.length) {
      return;
    }
    final next = [...cached.cues];
    next[cueIndex] = next[cueIndex].mergedWith(next[cueIndex + 1]);
    next.removeAt(cueIndex + 1);
    setDraftSubtitleCues(next);
  }

  /// Antrikan ulang 1 short dari draft aktif (re-export).
  void enqueueActiveDraftReexport({bool replace = true}) {
    if (state.segments.isEmpty) return;
    final seg = state.segments.first;
    final draftId = state.activeDraftId;
    final job = RenderJob(
      id: 'reexport-${DateTime.now().millisecondsSinceEpoch}',
      label: _jobLabelForSegment(seg),
      segmentIndex: seg.index,
      draftId: draftId,
    );
    state = state.copyWith(queue: replace ? [job] : [...state.queue, job]);
    _persistQueue();
  }

  void _persistProject() {
    if (state.clipScopedEditing) {
      unawaited(syncActiveDraftFromState());
      return;
    }
    final updatedAt = DateTime.now();
    if (state.lastProjectUpdatedAt != updatedAt) {
      state = state.copyWith(lastProjectUpdatedAt: updatedAt);
    }
    final generation = ++_persistGeneration;
    final snapshot = state;
    unawaited(() async {
      await _prefs.saveProject(
        localPath: snapshot.localPath,
        secondaryLocalPath: snapshot.secondaryLocalPath,
        sourceInfo: snapshot.sourceInfo,
        secondarySourceInfo: snapshot.secondarySourceInfo,
        mode: snapshot.mode,
        clipCount: snapshot.clipCount,
        segments: snapshot.segments,
        overlay: snapshot.overlay,
        gamerLayout: snapshot.gamerLayout,
        layoutTemplate: snapshot.layoutTemplate,
        clipTitleCardEnabled: snapshot.clipTitleCardEnabled,
        clipTitleCardPosX: snapshot.clipTitleCardPosX,
        clipTitleCardPosY: snapshot.clipTitleCardPosY,
        clipTitleCardWidth: snapshot.clipTitleCardWidth,
        bgmTrack: snapshot.bgmTrack,
        titleIntroTts: snapshot.titleIntroTts,
        emphasisZoom: snapshot.emphasisZoom,
        brollInsert: snapshot.brollInsert,
        brollAutoFill: snapshot.brollAutoFill,
        brollItems: snapshot.brollItems,
        voiceVolume: snapshot.voiceVolume,
        aiClipCountPreset: snapshot.aiClipCountPreset,
        projectKind: snapshot.projectKind,
        projectEntryRoute: snapshot.projectEntryRoute,
        ratio: snapshot.ratio,
        sourceYoutubeUrl: snapshot.sourceYoutubeUrl,
        sourceChannel: snapshot.sourceChannel,
        updatedAt: updatedAt,
        aiOutputMode: snapshot.aiOutputMode,
        sourceLanguage: snapshot.sourceLanguage,
        trimSilence: snapshot.trimSilence,
        stickerInsert: snapshot.stickerInsert,
        sfxEnabled: snapshot.sfxEnabled,
        packVisualInsert: snapshot.packVisualInsert,
        clipTitleTemplateId: snapshot.clipTitleTemplateId,
        includeSubtitles: snapshot.includeSubtitles,
        subtitleStyle: snapshot.subtitleStyle,
        renderQuality: snapshot.renderQuality,
        queue: snapshot.queue,
        clipTitleFullDuration: snapshot.clipTitleFullDuration,
        aiClipDurationPreset: snapshot.aiClipDurationPreset,
        subtitleTranslateTarget: snapshot.subtitleTranslateTarget,
      );
      if (generation != _persistGeneration) return;
      final nextRecent = await _prefs.loadRecentProjects();
      if (generation == _persistGeneration && mounted) {
        state = state.copyWith(recentProjects: nextRecent);
      }
    }());
  }

  String _humanizeError(String raw) {
    final compact = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    final lower = compact.toLowerCase();
    if (lower.contains('render dibatalkan')) {
      return 'Render dibatalkan.';
    }
    // Untuk semua error FFmpeg: tampilkan pesan singkat + baris pertama detail
    // supaya debugging tidak perlu buka logcat.
    if (lower.contains('error parsing filterchain')) {
      final detail = _extractErrorDetail(compact);
      return 'Render gagal: filter video tidak bisa di-parse.\n$detail';
    }
    if (lower.contains('render (transcode) gagal') ||
        lower.contains('render (copy) gagal')) {
      final detail = _extractErrorDetail(compact);
      return 'Render gagal.\n$detail';
    }
    if (compact.length > 1200) {
      return '${compact.substring(0, 1200)}...';
    }
    return compact;
  }

  String _extractErrorDetail(String compact) {
    // Ambil baris setelah "ERROR LINES:" atau "FILTER DEBUG:" untuk konteks ringkas
    final errorLinesIdx = compact.indexOf('ERROR LINES:');
    if (errorLinesIdx != -1) {
      final detail = compact.substring(errorLinesIdx + 12).trim();
      return detail.length > 600 ? '${detail.substring(0, 600)}...' : detail;
    }
    final filterIdx = compact.indexOf('FILTER DEBUG:');
    if (filterIdx != -1) {
      return compact.substring(filterIdx).trim().split(' ').take(40).join(' ');
    }
    return compact.split(' ').take(60).join(' ');
  }
}

final clipFormProvider = StateNotifierProvider<ClipFormNotifier, ClipFormState>(
  (ref) => ClipFormNotifier(ref.read(prefsServiceProvider)),
);
