import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/broll_models.dart';
import '../models/clip_models.dart';
import '../models/clip_scene.dart';
import 'bgm_segments.dart';
import '../utils/text_utils.dart';

class PrefsSnapshot {
  final String? groqApiKey;
  final GroqConnectionState? groqConnectionState;
  final String? geminiApiKey;
  final GeminiConnectionState? geminiConnectionState;
  final String? openrouterApiKey;
  final String? pexelsApiKey;
  final String? pixabayApiKey;
  final String? sourceYoutubeUrl;
  final String? sourceChannel;
  final GroqPromptMode? groqPromptMode;
  final AutoClipEngine? autoClipEngine;
  final String? selectedTranscriptionModel;
  final String? selectedClipModel;
  final GroqModelCatalog? groqModelCatalog;
  final RatioOption? ratio;
  final SubtitleStyle? subtitleStyle;
  final RenderQuality? renderQuality;
  final bool? includeSubtitles;
  final String? localPath;
  final String? secondaryLocalPath;
  final VideoSourceInfo? sourceInfo;
  final VideoSourceInfo? secondarySourceInfo;
  final ClipMode? mode;
  final int? clipCount;
  final List<ClipSegment>? segments;
  final OverlayConfig? overlay;
  final GamerLayoutConfig? gamerLayout;
  final ClipLayoutTemplate? layoutTemplate;
  final bool? clipTitleCardEnabled;
  final bool? clipTitleFullDuration;
  final AiClipDurationPreset? aiClipDurationPreset;
  final SubtitleTranslateTarget? subtitleTranslateTarget;
  final double? clipTitleCardPosX;
  final double? clipTitleCardPosY;
  final double? clipTitleCardWidth;
  final BgmTrackSettings? bgmTrack;
  final bool? titleIntroTts;
  final bool? emphasisZoom;
  final bool? brollInsert;
  final bool? brollAutoFill;
  final List<BrollItem>? brollItems;
  final double? voiceVolume;
  final AiClipCountPreset? aiClipCountPreset;
  final AiOutputMode? aiOutputMode;
  final TranscriptSourceLanguage? sourceLanguage;
  final bool? trimSilence;
  final bool? stickerInsert;
  final bool? sfxEnabled;
  final bool? packVisualInsert;
  final ClipTitleTemplateId? clipTitleTemplateId;
  final ProjectKind? projectKind;
  final ProjectEntryRoute? projectEntryRoute;
  final DateTime? projectUpdatedAt;
  final List<RecentProject> recentProjects;

  PrefsSnapshot({
    this.groqApiKey,
    this.groqConnectionState,
    this.geminiApiKey,
    this.geminiConnectionState,
    this.openrouterApiKey,
    this.pexelsApiKey,
    this.pixabayApiKey,
    this.sourceYoutubeUrl,
    this.sourceChannel,
    this.groqPromptMode,
    this.autoClipEngine,
    this.selectedTranscriptionModel,
    this.selectedClipModel,
    this.groqModelCatalog,
    this.ratio,
    this.subtitleStyle,
    this.renderQuality,
    this.includeSubtitles,
    this.localPath,
    this.secondaryLocalPath,
    this.sourceInfo,
    this.secondarySourceInfo,
    this.mode,
    this.clipCount,
    this.segments,
    this.overlay,
    this.gamerLayout,
    this.layoutTemplate,
    this.clipTitleCardEnabled,
    this.clipTitleFullDuration,
    this.aiClipDurationPreset,
    this.subtitleTranslateTarget,
    this.clipTitleCardPosX,
    this.clipTitleCardPosY,
    this.clipTitleCardWidth,
    this.bgmTrack,
    this.titleIntroTts,
    this.emphasisZoom,
    this.brollInsert,
    this.brollAutoFill,
    this.brollItems,
    this.voiceVolume,
    this.aiClipCountPreset,
    this.aiOutputMode,
    this.sourceLanguage,
    this.trimSilence,
    this.stickerInsert,
    this.sfxEnabled,
    this.packVisualInsert,
    this.clipTitleTemplateId,
    this.projectKind,
    this.projectEntryRoute,
    this.projectUpdatedAt,
    this.recentProjects = const [],
  });
}

class PrefsService {
  static const _androidOptions = AndroidOptions(
    encryptedSharedPreferences: true,
  );
  static const _iosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock,
  );

  final _storage = const FlutterSecureStorage();
  Future<void> _projectWrites = Future<void>.value();

  String _projectKey(String path, {bool queue = false}) =>
      '${queue ? 'project_queue' : 'project_snapshot'}_${base64Url.encode(utf8.encode(path))}';

  Future<void> _writeProject(Future<void> Function() write) {
    final next = _projectWrites.then((_) => write());
    _projectWrites = next.catchError((Object error, StackTrace stack) {
      debugPrint('Gagal menyimpan proyek: $error');
    });
    return _projectWrites;
  }

  Future<void> waitForProjectWrites() => _projectWrites;

  Future<void> _preserveLegacyProject() async {
    final legacy = await _storage.read(
      key: 'project_cache',
      aOptions: _androidOptions,
      iOptions: _iosOptions,
    );
    if (legacy == null || legacy.isEmpty) return;
    dynamic decoded;
    try {
      decoded = jsonDecode(legacy);
    } on FormatException {
      // A damaged old cache must not prevent saving a new project.
      return;
    }
    if (decoded is! Map) return;
    final path = decoded['localPath'];
    if (path is! String || path.isEmpty) return;
    final indexed = await _storage.read(
      key: _projectKey(path),
      aOptions: _androidOptions,
      iOptions: _iosOptions,
    );
    if (indexed == null) {
      // Older caches kept these editor preferences globally. Capture them while
      // the legacy cache is still active, before another project changes them.
      const preferenceKeys = [
        'ratio',
        'include_subtitles',
        'sub_position_preset',
        'sub_font_key',
        'sub_font_size',
        'sub_active_text_color',
        'sub_active_bg_color',
        'sub_case_transform',
        'sub_caption_style',
        'sub_offset_ms',
        'sub_text_color',
        'sub_bg_color',
        'sub_offset',
        'sub_offset_mode',
      ];
      final values = await Future.wait(
        preferenceKeys.map(
          (key) => _storage.read(
            key: key,
            aOptions: _androidOptions,
            iOptions: _iosOptions,
          ),
        ),
      );
      final preferences = Map<String, String?>.fromIterables(
        preferenceKeys,
        values,
      );
      final recent = await loadRecentProjects();
      decoded['ratio'] ??=
          recent
              .where((project) => project.localPath == path)
              .firstOrNull
              ?.ratio
              .name ??
          preferences['ratio'];
      decoded['includeSubtitles'] ??= preferences['include_subtitles'] == null
          ? null
          : preferences['include_subtitles'] == 'true';
      if (decoded['subtitleStyle'] == null &&
          preferences['sub_text_color'] != null &&
          preferences['sub_bg_color'] != null) {
        final offset = double.tryParse(preferences['sub_offset'] ?? '');
        final mode = preferences['sub_offset_mode'];
        decoded['subtitleStyle'] = {
          'positionPreset': preferences['sub_position_preset'],
          'fontKey': preferences['sub_font_key'],
          'fontSize': double.tryParse(preferences['sub_font_size'] ?? ''),
          'activeTextColor': int.tryParse(
            preferences['sub_active_text_color'] ?? '',
          ),
          'activeBackgroundColor': int.tryParse(
            preferences['sub_active_bg_color'] ?? '',
          ),
          'textColor': int.tryParse(preferences['sub_text_color'] ?? ''),
          'backgroundColor': int.tryParse(preferences['sub_bg_color'] ?? ''),
          'verticalOffset': offset == null
              ? kDefaultSubtitleOffset
              : normalizeSubtitleOffset(
                  offset,
                  convertLegacy:
                      mode == 'margin' ||
                      (mode != 'center' &&
                          offset <= kSubtitleBoxFrac / 2 + 1e-6),
                ),
          'caseTransform': preferences['sub_case_transform'],
          'captionStyle': preferences['sub_caption_style'],
          'subtitleOffsetMs':
              int.tryParse(preferences['sub_offset_ms'] ?? '') ?? 120,
        };
      }
      await _storage.write(
        key: _projectKey(path),
        value: jsonEncode(decoded),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    }
    final queue = await _storage.read(
      key: _projectKey(path, queue: true),
      aOptions: _androidOptions,
      iOptions: _iosOptions,
    );
    if (queue == null) {
      final legacyQueue = await _storage.read(
        key: 'render_queue',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      if (legacyQueue != null) {
        await _storage.write(
          key: _projectKey(path, queue: true),
          value: legacyQueue,
          aOptions: _androidOptions,
          iOptions: _iosOptions,
        );
      }
    }
  }

  String _processRangeKey(String path) =>
      'process_range_${base64Url.encode(utf8.encode(path))}';

  /// Last AI process-range fractions (0–1) for a video path.
  Future<
      ({
        double start,
        double end,
        List<({double start, double end})> extras,
      })?> loadProcessRange(String path) async {
    if (path.isEmpty) return null;
    try {
      final raw = await _storage.read(
        key: _processRangeKey(path),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final start = (decoded['start'] as num?)?.toDouble();
      final end = (decoded['end'] as num?)?.toDouble();
      if (start == null || end == null) return null;
      if (start < 0 || end > 1 || end <= start) return null;
      final extrasRaw = decoded['extras'];
      final extras = <({double start, double end})>[];
      if (extrasRaw is List) {
        for (final item in extrasRaw) {
          if (item is! Map) continue;
          final ex = (item['start'] as num?)?.toDouble();
          final ey = (item['end'] as num?)?.toDouble();
          if (ex == null || ey == null) continue;
          if (ex < 0 || ey > 1 || ey <= ex) continue;
          extras.add((start: ex, end: ey));
        }
      }
      return (start: start, end: end, extras: extras);
    } catch (e) {
      debugPrint('Gagal baca rentang proses: $e');
      return null;
    }
  }

  Future<void> saveProcessRange(
    String path, {
    required double start,
    required double end,
    List<({double start, double end})> extras = const [],
  }) async {
    if (path.isEmpty) return;
    final s = start.clamp(0.0, 1.0);
    final e = end.clamp(0.0, 1.0);
    if (e <= s) return;
    try {
      await _storage.write(
        key: _processRangeKey(path),
        value: jsonEncode({
          'start': s,
          'end': e,
          if (extras.isNotEmpty)
            'extras': [
              for (final r in extras) {'start': r.start, 'end': r.end},
            ],
        }),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal simpan rentang proses: $e');
    }
  }

  Future<void> saveGroqKey(String key) async {
    try {
      await _storage.write(
        key: 'groq_key',
        value: key,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan Groq key: $e');
    }
  }

  Future<void> saveGeminiKey(String key) async {
    try {
      await _storage.write(
        key: 'gemini_key',
        value: key,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan Gemini key: $e');
    }
  }


  Future<void> saveWordDictionary(List<String> words) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('word_dictionary', words);
    } catch (e) {
      debugPrint('Gagal menyimpan kamus kata: $e');
    }
  }

  Future<List<String>> loadWordDictionary() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList('word_dictionary') ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveOpenAiCompatible({
    required String baseUrl,
    required String apiKey,
    required String model,
    required bool enabled,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('openai_compat_base', baseUrl);
      await prefs.setString('openai_compat_model', model);
      await prefs.setBool('openai_compat_enabled', enabled);
      await _storage.write(
        key: 'openai_compat_key',
        value: apiKey,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan OpenAI-compatible: $e');
    }
  }

  Future<({String baseUrl, String apiKey, String model, bool enabled})>
      loadOpenAiCompatible() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = await _storage.read(
            key: 'openai_compat_key',
            aOptions: _androidOptions,
            iOptions: _iosOptions,
          ) ??
          '';
      return (
        baseUrl: prefs.getString('openai_compat_base') ??
            'https://openrouter.ai/api/v1',
        apiKey: key,
        model: prefs.getString('openai_compat_model') ?? '',
        enabled: prefs.getBool('openai_compat_enabled') ?? false,
      );
    } catch (_) {
      return (
        baseUrl: 'https://openrouter.ai/api/v1',
        apiKey: '',
        model: '',
        enabled: false,
      );
    }
  }

  Future<void> saveOpenrouterKey(String key) async {
    try {
      await _storage.write(
        key: 'openrouter_key',
        value: key,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan OpenRouter key: $e');
    }
  }

  Future<void> savePexelsKey(String key) async {
    try {
      await _storage.write(
        key: 'pexels_key',
        value: key,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan Pexels key: $e');
    }
  }

  Future<void> savePixabayKey(String key) async {
    try {
      await _storage.write(
        key: 'pixabay_key',
        value: key,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan Pixabay key: $e');
    }
  }

  Future<void> saveGeminiConnectionState(GeminiConnectionState state) async {
    try {
      await _storage.write(
        key: 'gemini_connection_state',
        value: state.name,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan status Gemini: $e');
    }
  }

  Future<void> saveGroqPreferences({
    required GroqConnectionState connectionState,
    required GroqPromptMode promptMode,
    required AutoClipEngine autoClipEngine,
    required String? selectedTranscriptionModel,
    required String? selectedClipModel,
    required GroqModelCatalog modelCatalog,
  }) async {
    try {
      await _storage.write(
        key: 'groq_connection_state',
        value: connectionState.name,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'groq_prompt_mode',
        value: promptMode.name,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'auto_clip_engine',
        value: autoClipEngine.name,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'groq_transcription_model',
        value: selectedTranscriptionModel,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'groq_clip_model',
        value: selectedClipModel,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'groq_model_catalog',
        value: jsonEncode({
          'transcriptionModels': modelCatalog.transcriptionModels,
          'clipModels': modelCatalog.clipModels,
          'syncedFromApi': modelCatalog.syncedFromApi,
          'lastSyncedAtMs': modelCatalog.lastSyncedAt?.millisecondsSinceEpoch,
          'message': modelCatalog.message,
        }),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan preferensi Groq: $e');
    }
  }

  Future<void> saveRatio(RatioOption ratio) async {
    try {
      await _storage.write(
        key: 'ratio',
        value: ratio.name,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan ratio: $e');
    }
  }

  Future<void> saveSubtitleStyle(SubtitleStyle style) async {
    final normalizedOffset = normalizeSubtitleOffset(style.verticalOffset);
    try {
      await _storage.write(
        key: 'sub_position_preset',
        value: style.positionPreset.name,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_font_key',
        value: style.fontKey.name,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_font_size',
        value: style.fontSize.toString(),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_active_text_color',
        value: style.activeTextColor.toARGB32().toString(),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_active_bg_color',
        value: style.activeBackgroundColor.toARGB32().toString(),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_case_transform',
        value: style.caseTransform.name,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_caption_style',
        value: style.captionStyle.name,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_offset_ms',
        value: style.subtitleOffsetMs.toString(),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_text_color',
        value: style.textColor.toARGB32().toString(),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_bg_color',
        value: style.backgroundColor.toARGB32().toString(),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_offset_mode',
        value: 'center',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.write(
        key: 'sub_offset',
        value: normalizedOffset.toString(),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan style subtitle: $e');
    }
  }

  Future<void> saveIncludeSubtitles(bool include) async {
    try {
      await _storage.write(
        key: 'include_subtitles',
        value: include.toString(),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan flag subtitle: $e');
    }
  }

  Future<void> saveOverlay(OverlayConfig overlay) async {
    try {
      await _storage.write(
        key: 'global_overlay',
        value: jsonEncode(_overlayToJson(overlay)),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan overlay global: $e');
    }
  }

  Future<void> saveQueue(List<RenderJob> queue, {String? localPath}) {
    final payload = jsonEncode(queue.map((j) => j.toJson()).toList());
    return _writeProject(() async {
      await _preserveLegacyProject();
      if (localPath != null && localPath.isNotEmpty) {
        await _storage.write(
          key: _projectKey(localPath, queue: true),
          value: payload,
          aOptions: _androidOptions,
          iOptions: _iosOptions,
        );
      }
      await _storage.write(
        key: 'render_queue',
        value: payload,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    });
  }

  Future<void> saveProject({
    required String? localPath,
    required String? secondaryLocalPath,
    required VideoSourceInfo? sourceInfo,
    required VideoSourceInfo? secondarySourceInfo,
    required ClipMode mode,
    required int clipCount,
    required List<ClipSegment> segments,
    required OverlayConfig overlay,
    required GamerLayoutConfig gamerLayout,
    required ClipLayoutTemplate layoutTemplate,
    required bool clipTitleCardEnabled,
    required double clipTitleCardPosX,
    required double clipTitleCardPosY,
    required double clipTitleCardWidth,
    required BgmTrackSettings? bgmTrack,
    required bool titleIntroTts,
    required bool emphasisZoom,
    required bool brollInsert,
    required bool brollAutoFill,
    required List<BrollItem> brollItems,
    required double voiceVolume,
    required AiClipCountPreset aiClipCountPreset,
    required ProjectKind projectKind,
    required ProjectEntryRoute projectEntryRoute,
    required RatioOption ratio,
    required String? sourceYoutubeUrl,
    String? sourceChannel,
    required DateTime updatedAt,
    AiOutputMode aiOutputMode = AiOutputMode.shorts,
    TranscriptSourceLanguage sourceLanguage = TranscriptSourceLanguage.auto,
    bool trimSilence = false,
    bool stickerInsert = false,
    bool sfxEnabled = false,
    bool packVisualInsert = false,
    ClipTitleTemplateId clipTitleTemplateId = ClipTitleTemplateId.whiteCard,
    bool includeSubtitles = false,
    SubtitleStyle? subtitleStyle,
    RenderQuality renderQuality = RenderQuality.standard,
    List<RenderJob>? queue,
    bool clipTitleFullDuration = false,
    AiClipDurationPreset aiClipDurationPreset =
        AiClipDurationPreset.sixtyToTwoMinutes,
    SubtitleTranslateTarget subtitleTranslateTarget =
        SubtitleTranslateTarget.auto,
  }) {
    return _writeProject(() async {
      await _preserveLegacyProject();
      await _saveRecentProject(
        localPath: localPath,
        secondaryLocalPath: secondaryLocalPath,
        ratio: ratio,
        updatedAt: updatedAt,
        kind: projectKind,
        entryRoute: projectEntryRoute,
      );
      final payload = {
        'ratio': ratio.name,
        'includeSubtitles': includeSubtitles,
        if (subtitleStyle != null)
          'subtitleStyle': _subtitleStyleToJson(subtitleStyle),
        'renderQuality': renderQuality.name,
        'clipTitleFullDuration': clipTitleFullDuration,
        'aiClipDurationPreset': aiClipDurationPreset.name,
        'subtitleTranslateTarget': subtitleTranslateTarget.name,
        'localPath': localPath,
        'secondaryLocalPath': secondaryLocalPath,
        'sourceInfo': sourceInfo == null
            ? null
            : {
                'durationMs': sourceInfo.duration.inMilliseconds,
                'width': sourceInfo.width,
                'height': sourceInfo.height,
                'sizeBytes': sourceInfo.sizeBytes,
                'codecName': sourceInfo.codecName,
                'hasAudio': sourceInfo.hasAudio,
              },
        'secondarySourceInfo': secondarySourceInfo == null
            ? null
            : {
                'durationMs': secondarySourceInfo.duration.inMilliseconds,
                'width': secondarySourceInfo.width,
                'height': secondarySourceInfo.height,
                'sizeBytes': secondarySourceInfo.sizeBytes,
                'codecName': secondarySourceInfo.codecName,
                'hasAudio': secondarySourceInfo.hasAudio,
              },
        'mode': mode.name,
        'clipCount': clipCount,
        'clipTitleCardEnabled': clipTitleCardEnabled,
        'clipTitleCardPosX': clipTitleCardPosX,
        'clipTitleCardPosY': clipTitleCardPosY,
        'clipTitleCardWidth': clipTitleCardWidth,
        'bgmTrack': bgmTrack?.toJson(),
        'titleIntroTts': titleIntroTts,
        'emphasisZoom': emphasisZoom,
        'brollInsert': brollInsert,
        'brollAutoFill': brollAutoFill,
        'brollItems': brollItems.map((item) => item.toJson()).toList(),
        'voiceVolume': voiceVolume,
        'aiClipCountPreset': aiClipCountPreset.name,
        'projectKind': projectKind.name,
        'projectEntryRoute': projectEntryRoute.name,
        'sourceYoutubeUrl': sourceYoutubeUrl,
        'sourceChannel': sourceChannel,
        'aiOutputMode': aiOutputMode.name,
        'sourceLanguage': sourceLanguage.name,
        'trimSilence': trimSilence,
        'stickerInsert': stickerInsert,
        'sfxEnabled': sfxEnabled,
        'packVisualInsert': packVisualInsert,
        'clipTitleTemplateId': clipTitleTemplateId.name,
        'segments': segments
            .map(
              (segment) => {
                'index': segment.index,
                'startMs': segment.start?.inMilliseconds,
                'endMs': segment.end?.inMilliseconds,
                'secondaryStartMs': segment.secondaryStart?.inMilliseconds,
                'enabled': segment.enabled,
                'caption': segment.caption,
                'hookScore': segment.hookScore,
                'viralityLabel': segment.viralityLabel,
                'viralityReason': segment.viralityReason,
                'keywords': segment.keywords,
                'sourcePath': segment.sourcePath,
                'sceneRanges': segment.sceneRanges
                    .map((s) => s.toJson())
                    .toList(),
              },
            )
            .toList(),
        'overlay': _overlayToJson(overlay),
        'layoutTemplate': layoutTemplate.name,
        'gamerLayout': {
          'mode': gamerLayout.mode.name,
          'backgroundFill': gamerLayout.backgroundFill.name,
          'autoFocusEnabled': gamerLayout.autoFocusEnabled,
          'autoFocusMultiGridEnabled': gamerLayout.autoFocusMultiGridEnabled,
          'faceX': gamerLayout.faceX,
          'faceY': gamerLayout.faceY,
          'faceW': gamerLayout.faceW,
          'faceH': gamerLayout.faceH,
          'faceScale': gamerLayout.faceScale,
          'gameScale': gamerLayout.gameScale,
          'gameOffsetX': gamerLayout.gameOffsetX,
          'gameOffsetY': gamerLayout.gameOffsetY,
          'splitFraction': gamerLayout.splitFraction,
          'autoFocusBiasX': gamerLayout.autoFocusBiasX,
          'autoFaceFocusMode': gamerLayout.autoFaceFocusMode.name,
          'sideShade': gamerLayout.sideShade?.toJson(),
        },
        'updatedAtMs': updatedAt.millisecondsSinceEpoch,
      };
      final encoded = jsonEncode(payload);
      if (localPath != null && localPath.isNotEmpty) {
        await _storage.write(
          key: _projectKey(localPath),
          value: encoded,
          aOptions: _androidOptions,
          iOptions: _iosOptions,
        );
      }
      await _storage.write(
        key: 'project_cache',
        value: encoded,
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      if (queue != null) {
        final queueJson = jsonEncode(queue.map((job) => job.toJson()).toList());
        if (localPath != null && localPath.isNotEmpty) {
          await _storage.write(
            key: _projectKey(localPath, queue: true),
            value: queueJson,
            aOptions: _androidOptions,
            iOptions: _iosOptions,
          );
        }
        await _storage.write(
          key: 'render_queue',
          value: queueJson,
          aOptions: _androidOptions,
          iOptions: _iosOptions,
        );
      }
    });
  }

  Future<void> clearProject() {
    return _writeProject(() async {
      await _preserveLegacyProject();
      await _storage.delete(
        key: 'project_cache',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    });
  }

  Future<void> saveRecentProjects(List<RecentProject> projects) async {
    try {
      final payload = projects.map((project) => project.toJson()).toList();
      await _storage.write(
        key: 'recent_projects',
        value: jsonEncode(payload),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan recent projects: $e');
    }
  }

  Future<void> deleteRecentProject(String id) async {
    await waitForProjectWrites();
    final current = await loadRecentProjects();
    for (final project in current.where((project) => project.id == id)) {
      final path = project.localPath;
      if (path == null) continue;
      await _storage.delete(
        key: _projectKey(path),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      await _storage.delete(
        key: _projectKey(path, queue: true),
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
    }
    final next = current.where((project) => project.id != id).toList();
    await saveRecentProjects(next);
  }

  Future<List<RecentProject>> loadRecentProjects() async {
    try {
      final raw = await _storage.read(
        key: 'recent_projects',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map(
            (item) => RecentProject.fromJson(Map<String, dynamic>.from(item)),
          )
          .where(
            (project) =>
                project.localPath == null ||
                File(project.localPath!).existsSync(),
          )
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    } catch (e) {
      debugPrint('Gagal memuat recent projects: $e');
      return [];
    }
  }

  Future<List<RenderJob>> loadQueue({String? localPath}) async {
    await waitForProjectWrites();
    try {
      var raw = localPath == null
          ? null
          : await _storage.read(
              key: _projectKey(localPath, queue: true),
              aOptions: _androidOptions,
              iOptions: _iosOptions,
            );
      if (raw == null) {
        final legacy = await _storage.read(
          key: 'project_cache',
          aOptions: _androidOptions,
          iOptions: _iosOptions,
        );
        final active = legacy == null ? null : jsonDecode(legacy);
        // The legacy queue belongs only to its accompanying project cache.
        if (active is! Map ||
            active['localPath'] != localPath ||
            localPath == null) {
          return [];
        }
        raw = await _storage.read(
          key: 'render_queue',
          aOptions: _androidOptions,
          iOptions: _iosOptions,
        );
      }
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final jobs = <RenderJob>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final job = RenderJob.fromJson(Map<String, dynamic>.from(item));
        var normalized = job;
        if (normalized.status == RenderStatus.processing) {
          normalized = normalized.copyWith(
            status: RenderStatus.queued,
            progress: 0,
            errorMessage: 'Render dihentikan karena aplikasi ditutup.',
          );
        }
        if (normalized.status == RenderStatus.done &&
            normalized.outputPath != null &&
            !File(normalized.outputPath!).existsSync()) {
          continue;
        }
        jobs.add(normalized);
      }
      return jobs;
    } catch (e) {
      debugPrint('Gagal memuat queue render: $e');
      return [];
    }
  }

  Future<PrefsSnapshot> load({String? projectPath}) async {
    await _writeProject(_preserveLegacyProject);
    try {
      final groqKey = await _storage.read(
        key: 'groq_key',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final geminiKey = await _storage.read(
        key: 'gemini_key',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final openrouterKey = await _storage.read(
        key: 'openrouter_key',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final pexelsKey = await _storage.read(
        key: 'pexels_key',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final pixabayKey = await _storage.read(
        key: 'pixabay_key',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final geminiConnectionStateRaw = await _storage.read(
        key: 'gemini_connection_state',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final ratioRaw = await _storage.read(
        key: 'ratio',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final groqConnectionStateRaw = await _storage.read(
        key: 'groq_connection_state',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final groqPromptModeRaw = await _storage.read(
        key: 'groq_prompt_mode',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final autoClipEngineRaw = await _storage.read(
        key: 'auto_clip_engine',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final selectedTranscriptionModel = await _storage.read(
        key: 'groq_transcription_model',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final selectedClipModel = await _storage.read(
        key: 'groq_clip_model',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final groqModelCatalogRaw = await _storage.read(
        key: 'groq_model_catalog',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final positionPresetRaw = await _storage.read(
        key: 'sub_position_preset',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final fontKeyRaw = await _storage.read(
        key: 'sub_font_key',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final fontSizeRaw = await _storage.read(
        key: 'sub_font_size',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final activeTextColorRaw = await _storage.read(
        key: 'sub_active_text_color',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final activeBgColorRaw = await _storage.read(
        key: 'sub_active_bg_color',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final caseTransformRaw = await _storage.read(
        key: 'sub_case_transform',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final captionStyleRaw = await _storage.read(
        key: 'sub_caption_style',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final subtitleOffsetMsRaw = await _storage.read(
        key: 'sub_offset_ms',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final textColorRaw = await _storage.read(
        key: 'sub_text_color',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final bgColorRaw = await _storage.read(
        key: 'sub_bg_color',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final offsetRaw = await _storage.read(
        key: 'sub_offset',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final offsetMode = await _storage.read(
        key: 'sub_offset_mode',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final includeRaw = await _storage.read(
        key: 'include_subtitles',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      final globalOverlayRaw = await _storage.read(
        key: 'global_overlay',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      var projectRaw = await _storage.read(
        key: 'project_cache',
        aOptions: _androidOptions,
        iOptions: _iosOptions,
      );
      if (projectPath != null) {
        final indexed = await _storage.read(
          key: _projectKey(projectPath),
          aOptions: _androidOptions,
          iOptions: _iosOptions,
        );
        if (indexed != null) {
          projectRaw = indexed;
        } else {
          final legacy = projectRaw == null ? null : jsonDecode(projectRaw);
          if (legacy is! Map || legacy['localPath'] != projectPath) {
            projectRaw = null;
          }
        }
      } else if (projectRaw != null) {
        final active = jsonDecode(projectRaw);
        if (active is Map && active['localPath'] is String) {
          projectRaw =
              await _storage.read(
                key: _projectKey(active['localPath'] as String),
                aOptions: _androidOptions,
                iOptions: _iosOptions,
              ) ??
              projectRaw;
        }
      }
      final recentProjects = await loadRecentProjects();
      final groqCatalogMap =
          groqModelCatalogRaw == null || groqModelCatalogRaw.isEmpty
          ? null
          : jsonDecode(groqModelCatalogRaw) as Map<String, dynamic>;

      final parsedOffset = double.tryParse(offsetRaw ?? '');
      final normalizedOffset = () {
        if (parsedOffset == null) return kDefaultSubtitleOffset;
        if (offsetMode == 'center') {
          return normalizeSubtitleOffset(parsedOffset);
        }
        if (offsetMode == 'margin') {
          return normalizeSubtitleOffset(parsedOffset, convertLegacy: true);
        }
        final looksLegacy = parsedOffset <= (kSubtitleBoxFrac / 2 + 1e-6);
        return normalizeSubtitleOffset(
          parsedOffset,
          convertLegacy: looksLegacy,
        );
      }();

      final projectMap = projectRaw == null || projectRaw.isEmpty
          ? null
          : jsonDecode(projectRaw) as Map<String, dynamic>;
      final localPath = projectMap?['localPath'] as String?;
      final secondaryLocalPath = projectMap?['secondaryLocalPath'] as String?;
      final usablePath = localPath != null && File(localPath).existsSync()
          ? localPath
          : null;
      final usableSecondaryPath =
          secondaryLocalPath != null && File(secondaryLocalPath).existsSync()
          ? secondaryLocalPath
          : null;
      final sourceMap = projectMap?['sourceInfo'] as Map<String, dynamic>?;
      final secondarySourceMap =
          projectMap?['secondarySourceInfo'] as Map<String, dynamic>?;
      final sourceInfo = usablePath == null || sourceMap == null
          ? null
          : VideoSourceInfo(
              duration: Duration(
                milliseconds: (sourceMap['durationMs'] as num?)?.toInt() ?? 0,
              ),
              width: (sourceMap['width'] as num?)?.toInt() ?? 0,
              height: (sourceMap['height'] as num?)?.toInt() ?? 0,
              sizeBytes: (sourceMap['sizeBytes'] as num?)?.toInt() ?? 0,
              codecName: sourceMap['codecName'] as String?,
              hasAudio: (sourceMap['hasAudio'] as bool?) ?? true,
            );
      final secondarySourceInfo =
          usableSecondaryPath == null || secondarySourceMap == null
          ? null
          : VideoSourceInfo(
              duration: Duration(
                milliseconds:
                    (secondarySourceMap['durationMs'] as num?)?.toInt() ?? 0,
              ),
              width: (secondarySourceMap['width'] as num?)?.toInt() ?? 0,
              height: (secondarySourceMap['height'] as num?)?.toInt() ?? 0,
              sizeBytes:
                  (secondarySourceMap['sizeBytes'] as num?)?.toInt() ?? 0,
              codecName: secondarySourceMap['codecName'] as String?,
              hasAudio: (secondarySourceMap['hasAudio'] as bool?) ?? true,
            );
      final segmentsRaw = projectMap?['segments'] as List<dynamic>?;
      final segments = usablePath == null || segmentsRaw == null
          ? null
          : segmentsRaw
                .whereType<Map>()
                .map(
                  (item) => ClipSegment(
                    index: (item['index'] as num?)?.toInt() ?? 0,
                    start: item['startMs'] == null
                        ? null
                        : Duration(
                            milliseconds:
                                (item['startMs'] as num?)?.toInt() ?? 0,
                          ),
                    end: item['endMs'] == null
                        ? null
                        : Duration(
                            milliseconds: (item['endMs'] as num?)?.toInt() ?? 0,
                          ),
                    secondaryStart: item['secondaryStartMs'] == null
                        ? null
                        : Duration(
                            milliseconds:
                                (item['secondaryStartMs'] as num?)?.toInt() ??
                                0,
                          ),
                    enabled: item['enabled'] as bool? ?? true,
                    caption: item['caption'] as String?,
                    hookScore: (item['hookScore'] as num?)?.toDouble(),
                    viralityLabel: item['viralityLabel'] as String?,
                    viralityReason: item['viralityReason'] as String?,
                    keywords: [
                      for (final k
                          in (item['keywords'] as List<dynamic>? ?? const []))
                        if (k.toString().trim().isNotEmpty) k.toString().trim(),
                    ],
                    sourcePath: item['sourcePath'] as String?,
                    sceneRanges: [
                      for (final raw
                          in (item['sceneRanges'] as List<dynamic>? ?? const [])
                              .whereType<Map>())
                        ClipScene.fromJson(Map<String, dynamic>.from(raw)),
                    ],
                  ),
                )
                .toList();
      final overlayMap = projectMap?['overlay'] as Map<String, dynamic>?;
      final globalOverlayMap =
          globalOverlayRaw == null || globalOverlayRaw.isEmpty
          ? null
          : jsonDecode(globalOverlayRaw) as Map<String, dynamic>;
      final projectOverlay = _parseOverlay(overlayMap);
      final globalOverlay = _parseOverlay(globalOverlayMap);
      final layoutMap = projectMap?['gamerLayout'] as Map<String, dynamic>?;
      final gamerLayout = layoutMap == null
          ? null
          : GamerLayoutConfig(
              mode:
                  _parseEnum<LayoutMode>(
                    layoutMap['mode'] as String?,
                    LayoutMode.values,
                  ) ??
                  LayoutMode.standard,
              backgroundFill:
                  _parseEnum<BackgroundFill>(
                    layoutMap['backgroundFill'] as String?,
                    BackgroundFill.values,
                  ) ??
                  BackgroundFill.black,
              autoFocusEnabled: layoutMap['autoFocusEnabled'] as bool? ?? false,
              autoFocusMultiGridEnabled:
                  layoutMap['autoFocusMultiGridEnabled'] as bool? ?? false,
              faceX: (layoutMap['faceX'] as num?)?.toDouble() ?? 0.65,
              faceY: (layoutMap['faceY'] as num?)?.toDouble() ?? 0.65,
              faceW: (layoutMap['faceW'] as num?)?.toDouble() ?? 0.3,
              faceH: (layoutMap['faceH'] as num?)?.toDouble() ?? 0.3,
              faceScale: (layoutMap['faceScale'] as num?)?.toDouble() ?? 1.0,
              gameScale: (layoutMap['gameScale'] as num?)?.toDouble() ?? 1.0,
              gameOffsetX:
                  (layoutMap['gameOffsetX'] as num?)?.toDouble() ?? 0.0,
              gameOffsetY:
                  (layoutMap['gameOffsetY'] as num?)?.toDouble() ?? 0.0,
              splitFraction:
                  (layoutMap['splitFraction'] as num?)?.toDouble() ?? 0.5,
              autoFocusBiasX:
                  (layoutMap['autoFocusBiasX'] as num?)?.toDouble() ?? 0.0,
              autoFaceFocusMode:
                  _parseEnum<AutoFaceFocusMode>(
                    layoutMap['autoFaceFocusMode'] as String?,
                    AutoFaceFocusMode.values,
                  ) ??
                  AutoFaceFocusMode.speakerAuto,
              sideShade: layoutMap['sideShade'] is Map
                  ? SideShadeConfig.fromJson(
                      Map<String, dynamic>.from(layoutMap['sideShade'] as Map),
                    )
                  : null,
            );
      final projectUpdatedAtRaw = (projectMap?['updatedAtMs'] as num?)?.toInt();
      final brollItems = <BrollItem>[];
      final brollRaw = projectMap?['brollItems'];
      if (brollRaw is List) {
        for (final item in brollRaw.whereType<Map>()) {
          try {
            brollItems.add(BrollItem.fromJson(Map<String, dynamic>.from(item)));
          } on ArgumentError {
            // Skip invalid entries while preserving the rest of the project.
          } on FormatException {
            // Skip invalid entries while preserving the rest of the project.
          }
        }
      }
      final legacyBrollInsert = projectMap?['brollInsert'] as bool?;

      return PrefsSnapshot(
        groqApiKey: groqKey,
        groqConnectionState: _parseEnum<GroqConnectionState>(
          groqConnectionStateRaw,
          GroqConnectionState.values,
        ),
        geminiApiKey: geminiKey,
        geminiConnectionState: _parseEnum<GeminiConnectionState>(
          geminiConnectionStateRaw,
          GroqConnectionState.values,
        ),
        openrouterApiKey: openrouterKey,
        pexelsApiKey: pexelsKey,
        pixabayApiKey: pixabayKey,
        sourceYoutubeUrl: projectMap?['sourceYoutubeUrl'] as String?,
        sourceChannel: projectMap?['sourceChannel'] as String? ??
            projectMap?['channelName'] as String?,
        groqPromptMode: _parseEnum<GroqPromptMode>(
          groqPromptModeRaw,
          GroqPromptMode.values,
        ),
        autoClipEngine: _parseEnum<AutoClipEngine>(
          autoClipEngineRaw,
          AutoClipEngine.values,
        ),
        selectedTranscriptionModel: selectedTranscriptionModel,
        selectedClipModel: selectedClipModel,
        groqModelCatalog: groqCatalogMap == null
            ? null
            : GroqModelCatalog(
                transcriptionModels:
                    ((groqCatalogMap['transcriptionModels']
                                as List<dynamic>?) ??
                            [])
                        .map((item) => item.toString())
                        .toList(),
                clipModels:
                    ((groqCatalogMap['clipModels'] as List<dynamic>?) ?? [])
                        .map((item) => item.toString())
                        .toList(),
                syncedFromApi:
                    groqCatalogMap['syncedFromApi'] as bool? ?? false,
                lastSyncedAt: (groqCatalogMap['lastSyncedAtMs'] as num?) == null
                    ? null
                    : DateTime.fromMillisecondsSinceEpoch(
                        (groqCatalogMap['lastSyncedAtMs'] as num).toInt(),
                      ),
                message: groqCatalogMap['message'] as String?,
              ),
        ratio: _parseEnum<RatioOption>(
          projectMap?['ratio'] as String? ?? ratioRaw,
          RatioOption.values,
        ),
        renderQuality: _parseEnum<RenderQuality>(
          projectMap?['renderQuality'] as String?,
          RenderQuality.values,
        ),
        clipTitleFullDuration: projectMap?['clipTitleFullDuration'] as bool?,
        aiClipDurationPreset: _parseEnum<AiClipDurationPreset>(
          projectMap?['aiClipDurationPreset'] as String?,
          AiClipDurationPreset.values,
        ),
        subtitleTranslateTarget: _parseEnum<SubtitleTranslateTarget>(
          projectMap?['subtitleTranslateTarget'] as String?,
          SubtitleTranslateTarget.values,
        ),
        subtitleStyle:
            _parseSubtitleStyle(projectMap?['subtitleStyle']) ??
            ((textColorRaw != null && bgColorRaw != null)
                ? SubtitleStyle(
                    positionPreset:
                        _parseEnum<SubtitlePositionPreset>(
                          positionPresetRaw,
                          SubtitlePositionPreset.values,
                        ) ??
                        SubtitlePositionPreset.bottomSafe,
                    fontKey:
                        _parseEnum<SubtitleFontKey>(
                          fontKeyRaw,
                          SubtitleFontKey.values,
                        ) ??
                        SubtitleFontKey.leagueSpartan,
                    fontSize: SubtitleCaptionLayout.normalizeSavedUiFontSize(
                      double.tryParse(fontSizeRaw ?? ''),
                    ),
                    activeTextColor: activeTextColorRaw == null
                        ? Colors.white
                        : _parseColor(activeTextColorRaw),
                    activeBackgroundColor: activeBgColorRaw == null
                        ? const Color(0xFF72F5FF)
                        : _parseColor(activeBgColorRaw),
                    textColor: _parseColor(textColorRaw),
                    backgroundColor: _parseColor(bgColorRaw),
                    verticalOffset: normalizedOffset,
                    caseTransform:
                        _parseEnum<SubtitleCaseTransform>(
                          caseTransformRaw,
                          SubtitleCaseTransform.values,
                        ) ??
                        SubtitleCaseTransform.none,
                    captionStyle:
                        _parseEnum<SubtitleCaptionStyle>(
                          captionStyleRaw,
                          SubtitleCaptionStyle.values,
                        ) ??
                        SubtitleCaptionStyle.basic,
                    subtitleOffsetMs:
                        int.tryParse(subtitleOffsetMsRaw ?? '') ?? 120,
                  )
                : null),
        includeSubtitles:
            projectMap?['includeSubtitles'] as bool? ??
            (includeRaw == null ? null : includeRaw.toLowerCase() == 'true'),
        localPath: usablePath,
        secondaryLocalPath: usableSecondaryPath,
        sourceInfo: sourceInfo,
        secondarySourceInfo: secondarySourceInfo,
        mode: _parseEnum<ClipMode>(
          projectMap?['mode'] as String?,
          ClipMode.values,
        ),
        clipCount: usablePath == null
            ? null
            : (projectMap?['clipCount'] as num?)?.toInt(),
        segments: segments,
        overlay: usablePath == null
            ? globalOverlay
            : (projectOverlay ?? globalOverlay),
        gamerLayout: usablePath == null ? null : gamerLayout,
        layoutTemplate: usablePath == null
            ? null
            : _parseEnum<ClipLayoutTemplate>(
                    savedLayoutTemplateName(projectMap?['layoutTemplate'] as String?),
                    ClipLayoutTemplate.values,
                  ) ??
                  _inferLayoutTemplate(gamerLayout),
        clipTitleCardEnabled: usablePath == null
            ? null
            : projectMap?['clipTitleCardEnabled'] as bool? ?? false,
        clipTitleCardPosX: usablePath == null
            ? null
            : (projectMap?['clipTitleCardPosX'] as num?)?.toDouble() ?? 0.50,
        clipTitleCardPosY: usablePath == null
            ? null
            : (projectMap?['clipTitleCardPosY'] as num?)?.toDouble() ?? 0.50,
        clipTitleCardWidth: usablePath == null
            ? null
            : (projectMap?['clipTitleCardWidth'] as num?)?.toDouble() ?? 0.86,
        bgmTrack: projectMap?['bgmTrack'] is Map
            ? BgmTrackSettings.fromJson(
                Map<String, dynamic>.from(projectMap!['bgmTrack'] as Map),
              )
            : null,
        titleIntroTts: projectMap?['titleIntroTts'] as bool?,
        emphasisZoom: projectMap?['emphasisZoom'] as bool?,
        brollInsert: legacyBrollInsert,
        brollAutoFill:
            projectMap?['brollAutoFill'] as bool? ?? legacyBrollInsert,
        brollItems: usablePath == null
            ? null
            : List<BrollItem>.unmodifiable(brollItems),
        voiceVolume: (projectMap?['voiceVolume'] as num?)?.toDouble(),
        aiClipCountPreset: _parseEnum<AiClipCountPreset>(
          projectMap?['aiClipCountPreset'] as String?,
          AiClipCountPreset.values,
        ),
        aiOutputMode: _parseEnum<AiOutputMode>(
          projectMap?['aiOutputMode'] as String?,
          AiOutputMode.values,
        ),
        sourceLanguage: _parseEnum<TranscriptSourceLanguage>(
          projectMap?['sourceLanguage'] as String?,
          TranscriptSourceLanguage.values,
        ),
        trimSilence: projectMap?['trimSilence'] as bool?,
        stickerInsert: projectMap?['stickerInsert'] as bool?,
        sfxEnabled: projectMap?['sfxEnabled'] as bool?,
        packVisualInsert: projectMap?['packVisualInsert'] as bool?,
        clipTitleTemplateId: _parseEnum<ClipTitleTemplateId>(
          projectMap?['clipTitleTemplateId'] as String?,
          ClipTitleTemplateId.values,
        ),
        projectKind: usablePath == null
            ? null
            : ProjectKind.values.firstWhere(
                (k) => k.name == projectMap?['projectKind'],
                orElse: () => ProjectKind.clip,
              ),
        projectEntryRoute: usablePath == null
            ? null
            : ProjectEntryRoute.values.firstWhere(
                (k) => k.name == projectMap?['projectEntryRoute'],
                orElse: () => ProjectEntryRoute.detail,
              ),
        projectUpdatedAt: usablePath == null || projectUpdatedAtRaw == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(projectUpdatedAtRaw),
        recentProjects: recentProjects,
      );
    } catch (e) {
      debugPrint('Gagal memuat preferensi: $e');
      return PrefsSnapshot();
    }
  }

  Future<void> _saveRecentProject({
    required String? localPath,
    required String? secondaryLocalPath,
    required RatioOption ratio,
    required DateTime updatedAt,
    required ProjectKind kind,
    ProjectEntryRoute entryRoute = ProjectEntryRoute.detail,
  }) async {
    if (localPath == null || localPath.isEmpty) return;
    final pathFile = File(localPath);
    final title = pathFile.uri.pathSegments.isEmpty
        ? 'Proyek'
        : pathFile.uri.pathSegments.last;
    final recent = await loadRecentProjects();
    final projectId = localPath.toLowerCase();
    final existing = recent.where((item) => item.id == projectId).firstOrNull;
    final resolvedRoute = _stickyProjectEntryRoute(
      incoming: entryRoute,
      existing: existing?.entryRoute,
    );
    final next = [
      RecentProject(
        id: projectId,
        title: existing?.title ?? title,
        localPath: localPath,
        secondaryLocalPath: secondaryLocalPath,
        updatedAt: updatedAt,
        ratio: ratio,
        kind: kind,
        entryRoute: resolvedRoute,
      ),
      ...recent.where((item) => item.id != projectId),
    ].take(12).toList();
    await saveRecentProjects(next);
  }

  Map<String, dynamic> _subtitleStyleToJson(SubtitleStyle style) => {
    'positionPreset': style.positionPreset.name,
    'customFontFamily': style.customFontFamily,
    'fontKey': style.fontKey.name,
    'fontSize': style.fontSize,
    'fontSizeAuto': style.fontSizeAuto,
    'activeTextColor': style.activeTextColor.toARGB32(),
    'activeBackgroundColor': style.activeBackgroundColor.toARGB32(),
    'textColor': style.textColor.toARGB32(),
    'backgroundColor': style.backgroundColor.toARGB32(),
    'verticalOffset': style.verticalOffset,
    'caseTransform': style.caseTransform.name,
    'captionStyle': style.captionStyle.name,
    'subtitleOffsetMs': style.subtitleOffsetMs,
  };

  SubtitleStyle? _parseSubtitleStyle(dynamic raw) {
    if (raw is! Map) return null;
    return SubtitleStyle(
      positionPreset:
          _parseEnum<SubtitlePositionPreset>(
            raw['positionPreset'] as String?,
            SubtitlePositionPreset.values,
          ) ??
          SubtitlePositionPreset.bottomSafe,
      customFontFamily: raw['customFontFamily'] as String?,
      fontKey:
          _parseEnum<SubtitleFontKey>(
            raw['fontKey'] as String?,
            SubtitleFontKey.values,
          ) ??
          SubtitleFontKey.leagueSpartan,
      fontSize: SubtitleCaptionLayout.normalizeSavedUiFontSize(
        (raw['fontSize'] as num?)?.toDouble(),
      ),
      fontSizeAuto: raw['fontSizeAuto'] as bool? ?? true,
      activeTextColor: Color(
        (raw['activeTextColor'] as num?)?.toInt() ?? 0xFFFFFFFF,
      ),
      activeBackgroundColor: Color(
        (raw['activeBackgroundColor'] as num?)?.toInt() ?? 0xFF72F5FF,
      ),
      textColor: Color((raw['textColor'] as num?)?.toInt() ?? 0xFFFFFFFF),
      backgroundColor: Color(
        (raw['backgroundColor'] as num?)?.toInt() ?? 0xAA000000,
      ),
      verticalOffset: normalizeSubtitleOffset(
        (raw['verticalOffset'] as num?)?.toDouble() ?? kDefaultSubtitleOffset,
      ),
      caseTransform:
          _parseEnum<SubtitleCaseTransform>(
            raw['caseTransform'] as String?,
            SubtitleCaseTransform.values,
          ) ??
          SubtitleCaseTransform.none,
      captionStyle:
          _parseEnum<SubtitleCaptionStyle>(
            raw['captionStyle'] as String?,
            SubtitleCaptionStyle.values,
          ) ??
          SubtitleCaptionStyle.basic,
      subtitleOffsetMs: (raw['subtitleOffsetMs'] as num?)?.toInt() ?? 60,
    );
  }

  Map<String, dynamic> _overlayToJson(OverlayConfig overlay) {
    return {
      'enabled': overlay.enabled,
      'imagePath': overlay.imagePath,
      'text': overlay.text,
      'posX': overlay.posX,
      'posY': overlay.posY,
      'width': overlay.width,
      'imageOpacity': overlay.imageOpacity,
      'textOpacity': overlay.textOpacity,
      'textPosX': overlay.textPosX,
      'textPosY': overlay.textPosY,
      'textWidth': overlay.textWidth,
      'textTemplate': overlay.textTemplate.name,
      'textShowFullDuration': overlay.textShowFullDuration,
      'textStartMs': overlay.textStart?.inMilliseconds,
      'textEndMs': overlay.textEnd?.inMilliseconds,
      'logoShowFullDuration': overlay.logoShowFullDuration,
      'logoStartMs': overlay.logoStart?.inMilliseconds,
      'logoEndMs': overlay.logoEnd?.inMilliseconds,
      'pipPath': overlay.pipPath,
      'pipIsVideo': overlay.pipIsVideo,
      'pipPosX': overlay.pipPosX,
      'pipPosY': overlay.pipPosY,
      'pipWidth': overlay.pipWidth,
      'pipHeight': overlay.pipHeight,
      'titleStyle': overlay.titleStyle.name,
    };
  }

  OverlayConfig? _parseOverlay(Map<String, dynamic>? overlayMap) {
    if (overlayMap == null) return null;
    return OverlayConfig(
      enabled: overlayMap['enabled'] as bool? ?? false,
      imagePath: overlayMap['imagePath'] as String?,
      text: overlayMap['text'] as String?,
      posX: (overlayMap['posX'] as num?)?.toDouble() ?? 0.05,
      posY: (overlayMap['posY'] as num?)?.toDouble() ?? 0.05,
      width: (overlayMap['width'] as num?)?.toDouble() ?? 0.25,
      imageOpacity:
          (overlayMap['imageOpacity'] as num?)?.toDouble() ??
          (overlayMap['opacity'] as num?)?.toDouble() ??
          0.8,
      textOpacity:
          (overlayMap['textOpacity'] as num?)?.toDouble() ??
          (overlayMap['opacity'] as num?)?.toDouble() ??
          0.8,
      textPosX: (overlayMap['textPosX'] as num?)?.toDouble(),
      textPosY: (overlayMap['textPosY'] as num?)?.toDouble(),
      textWidth: (overlayMap['textWidth'] as num?)?.toDouble() ?? 0.8,
      textTemplate:
          _parseEnum<OverlayTextTemplate>(
            overlayMap['textTemplate'] as String?,
            OverlayTextTemplate.values,
          ) ??
          OverlayTextTemplate.defaultCaption,
      textShowFullDuration: overlayMap['textShowFullDuration'] as bool? ?? true,
      textStart: overlayMap['textStartMs'] == null
          ? null
          : Duration(
              milliseconds: (overlayMap['textStartMs'] as num?)?.toInt() ?? 0,
            ),
      textEnd: overlayMap['textEndMs'] == null
          ? null
          : Duration(
              milliseconds: (overlayMap['textEndMs'] as num?)?.toInt() ?? 0,
            ),
      logoShowFullDuration: overlayMap['logoShowFullDuration'] as bool? ?? true,
      logoStart: overlayMap['logoStartMs'] == null
          ? null
          : Duration(
              milliseconds: (overlayMap['logoStartMs'] as num?)?.toInt() ?? 0,
            ),
      logoEnd: overlayMap['logoEndMs'] == null
          ? null
          : Duration(
              milliseconds: (overlayMap['logoEndMs'] as num?)?.toInt() ?? 0,
            ),
      pipPath: overlayMap['pipPath'] as String?,
      pipIsVideo: overlayMap['pipIsVideo'] as bool? ?? false,
      pipPosX: (overlayMap['pipPosX'] as num?)?.toDouble() ?? 0.70,
      pipPosY: (overlayMap['pipPosY'] as num?)?.toDouble() ?? 0.72,
      pipWidth: (overlayMap['pipWidth'] as num?)?.toDouble() ?? 0.28,
      pipHeight: (overlayMap['pipHeight'] as num?)?.toDouble() ?? 0.22,
      titleStyle:
          _parseEnum<ClipTitleTemplateId>(
            overlayMap['titleStyle'] as String?,
            ClipTitleTemplateId.values,
          ) ??
          ClipTitleTemplateId.whiteCard,
    );
  }

  T? _parseEnum<T>(String? raw, List<T> values) {
    if (raw == null) return null;
    return values.firstWhere(
      (e) => e.toString().split('.').last == raw,
      orElse: () => values.first,
    );
  }

  /// Sticky routes: sekali oneClick/importedClips, jangan turun ke detail.
  ProjectEntryRoute _stickyProjectEntryRoute({
    required ProjectEntryRoute incoming,
    ProjectEntryRoute? existing,
  }) {
    if (incoming == ProjectEntryRoute.oneClick ||
        existing == ProjectEntryRoute.oneClick) {
      return ProjectEntryRoute.oneClick;
    }
    if (incoming == ProjectEntryRoute.importedClips ||
        existing == ProjectEntryRoute.importedClips) {
      return ProjectEntryRoute.importedClips;
    }
    return incoming;
  }

  /// Infer template dari layout tersimpan (cache lama tanpa field layoutTemplate).
  ClipLayoutTemplate _inferLayoutTemplate(GamerLayoutConfig? layout) {
    if (layout == null) return ClipLayoutTemplate.none;
    if (layout.mode == LayoutMode.gamerSplit) {
      // faceX positif ≈ zoom kiri (konten digeser), negatif ≈ kanan
      return layout.faceX >= 0
          ? ClipLayoutTemplate.gamerLeft
          : ClipLayoutTemplate.gamerRight;
    }
    if (layout.backgroundFill == BackgroundFill.blur) {
      return ClipLayoutTemplate.portraitBlur;
    }
    return ClipLayoutTemplate.none;
  }

  Color _parseColor(String raw) {
    final value = int.tryParse(raw) ?? 0xAA000000;
    return Color(value);
  }
}

final prefsServiceProvider = Provider<PrefsService>((ref) => PrefsService());
