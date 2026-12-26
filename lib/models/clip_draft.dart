import 'package:flutter/material.dart';

import 'broll_models.dart';
import 'clip_models.dart';
import 'clip_scene.dart';
import '../services/bgm_segments.dart';
import '../utils/text_utils.dart';

/// Snapshot 1 short yang bisa diedit ulang setelah render.
@immutable
class ClipDraft {
  static const int currentSchemaVersion = 3;

  final String draftId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int schemaVersion;

  final String localPath;
  final String? secondaryLocalPath;
  final int? sourceMtimeMs;
  final int? secondaryMtimeMs;

  final Duration start;
  final Duration end;
  final List<ClipScene> scenes;
  final Duration? secondaryStart;
  final double? hookScore;

  final ClipMode mode;
  final RatioOption ratio;
  final ClipLayoutTemplate layoutTemplate;
  final GamerLayoutConfig gamerLayout;

  final bool includeSubtitles;
  final SubtitleStyle subtitleStyle;
  final List<SubtitleCue> subtitleCues;

  final bool titleCardEnabled;
  final ClipTitleTemplateId titleTemplateId;
  final BgmTrackSettings? bgmTrack;
  final bool titleIntroTts;
  final bool emphasisZoom;
  final bool sfxEnabled;
  final bool brollInsert;
  final bool brollAutoFill;
  final List<BrollItem> brollItems;
  final double voiceVolume;
  final AiClipCountPreset aiClipCountPreset;
  final String titleText;
  final double titleCardPosX;
  final double titleCardPosY;
  final double titleCardWidth;

  final OverlayConfig overlay;
  final RenderQuality renderQuality;
  final bool lastAddWatermark;

  final String? latestOutputPath;
  final String label;

  /// Opsional: cache analisis AF (opaque JSON dari analyzer).
  final Map<String, dynamic>? autoFocusCache;
  final String? autoFocusCacheKey;

  const ClipDraft({
    required this.draftId,
    required this.createdAt,
    required this.updatedAt,
    this.schemaVersion = currentSchemaVersion,
    required this.localPath,
    this.secondaryLocalPath,
    this.sourceMtimeMs,
    this.secondaryMtimeMs,
    required this.start,
    required this.end,
    this.scenes = const [],
    this.secondaryStart,
    this.hookScore,
    this.mode = ClipMode.manual,
    this.ratio = RatioOption.portrait916,
    this.layoutTemplate = ClipLayoutTemplate.none,
    this.gamerLayout = const GamerLayoutConfig(),
    this.includeSubtitles = false,
    required this.subtitleStyle,
    this.subtitleCues = const [],
    this.titleCardEnabled = false,
    this.titleTemplateId = ClipTitleTemplateId.whiteCard,
    this.bgmTrack,
    this.titleIntroTts = false,
    this.emphasisZoom = false,
    this.sfxEnabled = false,
    this.brollInsert = false,
    this.brollAutoFill = false,
    this.brollItems = const [],
    this.voiceVolume = 1.0,
    this.aiClipCountPreset = AiClipCountPreset.auto,
    this.titleText = '',
    this.titleCardPosX = 0.50,
    this.titleCardPosY = 0.50,
    this.titleCardWidth = 0.86,
    this.overlay = const OverlayConfig(),
    this.renderQuality = RenderQuality.standard,
    this.lastAddWatermark = false,
    this.latestOutputPath,
    this.label = '',
    this.autoFocusCache,
    this.autoFocusCacheKey,
  });

  Duration get clipDuration {
    if (scenes.isNotEmpty) {
      return scenes.fold(Duration.zero, (sum, scene) => sum + scene.duration);
    }
    final value = end - start;
    return value.isNegative ? Duration.zero : value;
  }

  ClipSegment asSegment({int index = 0}) {
    return ClipSegment(
      index: index,
      start: start,
      end: end,
      secondaryStart: secondaryStart,
      enabled: true,
      caption: titleText.trim().isEmpty ? null : titleText.trim(),
      hookScore: hookScore,
    );
  }

  ClipDraft copyWith({
    DateTime? updatedAt,
    String? localPath,
    Object? secondaryLocalPath = _noChange,
    Object? sourceMtimeMs = _noChange,
    Object? secondaryMtimeMs = _noChange,
    Duration? start,
    Duration? end,
    List<ClipScene>? scenes,
    Object? secondaryStart = _noChange,
    Object? hookScore = _noChange,
    ClipMode? mode,
    RatioOption? ratio,
    ClipLayoutTemplate? layoutTemplate,
    GamerLayoutConfig? gamerLayout,
    bool? includeSubtitles,
    SubtitleStyle? subtitleStyle,
    List<SubtitleCue>? subtitleCues,
    bool? titleCardEnabled,
    ClipTitleTemplateId? titleTemplateId,
    Object? bgmTrack = _noChange,
    bool? titleIntroTts,
    bool? emphasisZoom,
    bool? sfxEnabled,
    bool? brollInsert,
    bool? brollAutoFill,
    List<BrollItem>? brollItems,
    double? voiceVolume,
    AiClipCountPreset? aiClipCountPreset,
    String? titleText,
    double? titleCardPosX,
    double? titleCardPosY,
    double? titleCardWidth,
    OverlayConfig? overlay,
    RenderQuality? renderQuality,
    bool? lastAddWatermark,
    Object? latestOutputPath = _noChange,
    String? label,
    Object? autoFocusCache = _noChange,
    Object? autoFocusCacheKey = _noChange,
  }) {
    return ClipDraft(
      draftId: draftId,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      schemaVersion: schemaVersion,
      localPath: localPath ?? this.localPath,
      secondaryLocalPath: identical(secondaryLocalPath, _noChange)
          ? this.secondaryLocalPath
          : secondaryLocalPath as String?,
      sourceMtimeMs: identical(sourceMtimeMs, _noChange)
          ? this.sourceMtimeMs
          : sourceMtimeMs as int?,
      secondaryMtimeMs: identical(secondaryMtimeMs, _noChange)
          ? this.secondaryMtimeMs
          : secondaryMtimeMs as int?,
      start: start ?? this.start,
      end: end ?? this.end,
      scenes: scenes ?? this.scenes,
      secondaryStart: identical(secondaryStart, _noChange)
          ? this.secondaryStart
          : secondaryStart as Duration?,
      hookScore: identical(hookScore, _noChange)
          ? this.hookScore
          : hookScore as double?,
      mode: mode ?? this.mode,
      ratio: ratio ?? this.ratio,
      layoutTemplate: layoutTemplate ?? this.layoutTemplate,
      gamerLayout: gamerLayout ?? this.gamerLayout,
      includeSubtitles: includeSubtitles ?? this.includeSubtitles,
      subtitleStyle: subtitleStyle ?? this.subtitleStyle,
      subtitleCues: subtitleCues ?? this.subtitleCues,
      titleCardEnabled: titleCardEnabled ?? this.titleCardEnabled,
      titleTemplateId: titleTemplateId ?? this.titleTemplateId,
      bgmTrack: identical(bgmTrack, _noChange)
          ? this.bgmTrack
          : bgmTrack as BgmTrackSettings?,
      titleIntroTts: titleIntroTts ?? this.titleIntroTts,
      emphasisZoom: emphasisZoom ?? this.emphasisZoom,
      sfxEnabled: sfxEnabled ?? this.sfxEnabled,
      brollInsert: brollInsert ?? this.brollInsert,
      brollAutoFill: brollAutoFill ?? this.brollAutoFill,
      brollItems: brollItems ?? this.brollItems,
      voiceVolume: voiceVolume ?? this.voiceVolume,
      aiClipCountPreset: aiClipCountPreset ?? this.aiClipCountPreset,
      titleText: titleText ?? this.titleText,
      titleCardPosX: titleCardPosX ?? this.titleCardPosX,
      titleCardPosY: titleCardPosY ?? this.titleCardPosY,
      titleCardWidth: titleCardWidth ?? this.titleCardWidth,
      overlay: overlay ?? this.overlay,
      renderQuality: renderQuality ?? this.renderQuality,
      lastAddWatermark: lastAddWatermark ?? this.lastAddWatermark,
      latestOutputPath: identical(latestOutputPath, _noChange)
          ? this.latestOutputPath
          : latestOutputPath as String?,
      label: label ?? this.label,
      autoFocusCache: identical(autoFocusCache, _noChange)
          ? this.autoFocusCache
          : autoFocusCache as Map<String, dynamic>?,
      autoFocusCacheKey: identical(autoFocusCacheKey, _noChange)
          ? this.autoFocusCacheKey
          : autoFocusCacheKey as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'draftId': draftId,
    'createdAtMs': createdAt.millisecondsSinceEpoch,
    'updatedAtMs': updatedAt.millisecondsSinceEpoch,
    'schemaVersion': schemaVersion,
    'localPath': localPath,
    'secondaryLocalPath': secondaryLocalPath,
    'sourceMtimeMs': sourceMtimeMs,
    'secondaryMtimeMs': secondaryMtimeMs,
    'startMs': start.inMilliseconds,
    'endMs': end.inMilliseconds,
    'scenes': scenes.map((scene) => scene.toJson()).toList(),
    'secondaryStartMs': secondaryStart?.inMilliseconds,
    'hookScore': hookScore,
    'mode': mode.name,
    'ratio': ratio.name,
    'layoutTemplate': layoutTemplate.name,
    'gamerLayout': gamerLayoutToJson(gamerLayout),
    'includeSubtitles': includeSubtitles,
    'subtitleStyle': subtitleStyleToJson(subtitleStyle),
    'subtitleCues': subtitleCues.map((c) => c.toJson()).toList(),
    'titleCardEnabled': titleCardEnabled,
    'titleTemplateId': titleTemplateId.name,
    'bgmTrack': bgmTrack?.toJson(),
    'titleIntroTts': titleIntroTts,
    'emphasisZoom': emphasisZoom,
    'sfxEnabled': sfxEnabled,
    'brollInsert': brollInsert,
    'brollAutoFill': brollAutoFill,
    'brollItems': brollItems.map((item) => item.toJson()).toList(),
    'voiceVolume': voiceVolume,
    'aiClipCountPreset': aiClipCountPreset.name,
    'titleText': titleText,
    'titleCardPosX': titleCardPosX,
    'titleCardPosY': titleCardPosY,
    'titleCardWidth': titleCardWidth,
    'overlay': overlayToJson(overlay),
    'renderQuality': renderQuality.name,
    'lastAddWatermark': lastAddWatermark,
    'latestOutputPath': latestOutputPath,
    'label': label,
    'autoFocusCache': autoFocusCache,
    'autoFocusCacheKey': autoFocusCacheKey,
  };

  factory ClipDraft.fromJson(Map<String, dynamic> json) {
    final storedSchemaVersion = (json['schemaVersion'] as num?)?.toInt() ?? 1;
    final start = Duration(
      milliseconds: (json['startMs'] as num?)?.toInt() ?? 0,
    );
    final end = Duration(milliseconds: (json['endMs'] as num?)?.toInt() ?? 0);
    final scenes = <ClipScene>[];
    final scenesRaw = json['scenes'];
    if (scenesRaw is List) {
      for (final item in scenesRaw.whereType<Map>()) {
        final scene = ClipScene.fromJson(Map<String, dynamic>.from(item));
        if (scene.id.trim().isNotEmpty && scene.sourceEnd > scene.sourceStart) {
          scenes.add(scene);
        }
      }
    }
    if (scenes.isEmpty && end > start) {
      scenes.add(ClipScene(id: 'scene-0', sourceStart: start, sourceEnd: end));
    }
    final cuesRaw = json['subtitleCues'];
    final cues = <SubtitleCue>[];
    if (cuesRaw is List) {
      for (final item in cuesRaw) {
        if (item is Map) {
          cues.add(SubtitleCue.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final brollItems = <BrollItem>[];
    final brollRaw = json['brollItems'];
    if (brollRaw is List) {
      for (final item in brollRaw.whereType<Map>()) {
        try {
          brollItems.add(BrollItem.fromJson(Map<String, dynamic>.from(item)));
        } on ArgumentError {
          // Ignore corrupt legacy entries without losing the whole draft.
        } on FormatException {
          // Ignore corrupt legacy entries without losing the whole draft.
        }
      }
    }
    final legacyBrollInsert = json['brollInsert'] as bool? ?? false;
    return ClipDraft(
      draftId: (json['draftId'] ?? '').toString(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAtMs'] as num?)?.toInt() ?? 0,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      ),
      schemaVersion: storedSchemaVersion > currentSchemaVersion
          ? storedSchemaVersion
          : currentSchemaVersion,
      localPath: (json['localPath'] ?? '').toString(),
      secondaryLocalPath: json['secondaryLocalPath'] as String?,
      sourceMtimeMs: (json['sourceMtimeMs'] as num?)?.toInt(),
      secondaryMtimeMs: (json['secondaryMtimeMs'] as num?)?.toInt(),
      start: start,
      end: end,
      scenes: List.unmodifiable(scenes),
      secondaryStart: json['secondaryStartMs'] == null
          ? null
          : Duration(
              milliseconds: (json['secondaryStartMs'] as num?)?.toInt() ?? 0,
            ),
      hookScore: (json['hookScore'] as num?)?.toDouble(),
      mode:
          _enumByName(ClipMode.values, json['mode'] as String?) ??
          ClipMode.manual,
      ratio:
          _enumByName(RatioOption.values, json['ratio'] as String?) ??
          RatioOption.portrait916,
      layoutTemplate:
          _enumByName(
            ClipLayoutTemplate.values,
            savedLayoutTemplateName(json['layoutTemplate'] as String?),
          ) ??
          ClipLayoutTemplate.none,
      gamerLayout: gamerLayoutFromJson(
        json['gamerLayout'] is Map
            ? Map<String, dynamic>.from(json['gamerLayout'] as Map)
            : null,
      ),
      includeSubtitles: json['includeSubtitles'] as bool? ?? false,
      subtitleStyle: subtitleStyleFromJson(
        json['subtitleStyle'] is Map
            ? Map<String, dynamic>.from(json['subtitleStyle'] as Map)
            : null,
      ),
      subtitleCues: cues,
      titleCardEnabled: json['titleCardEnabled'] as bool? ?? false,
      titleTemplateId:
          _enumByName(
            ClipTitleTemplateId.values,
            json['titleTemplateId'] as String?,
          ) ??
          ClipTitleTemplateId.whiteCard,
      bgmTrack: json['bgmTrack'] is Map
          ? BgmTrackSettings.fromJson(
              Map<String, dynamic>.from(json['bgmTrack'] as Map),
            )
          : null,
      titleIntroTts: json['titleIntroTts'] as bool? ?? false,
      emphasisZoom: json['emphasisZoom'] as bool? ?? false,
      sfxEnabled: json['sfxEnabled'] as bool? ?? false,
      brollInsert: legacyBrollInsert,
      brollAutoFill: json['brollAutoFill'] as bool? ?? legacyBrollInsert,
      brollItems: List.unmodifiable(brollItems),
      voiceVolume: (json['voiceVolume'] as num?)?.toDouble() ?? 1.0,
      aiClipCountPreset:
          _enumByName(
            AiClipCountPreset.values,
            json['aiClipCountPreset'] as String?,
          ) ??
          AiClipCountPreset.auto,
      titleText: (json['titleText'] ?? '').toString(),
      titleCardPosX: (json['titleCardPosX'] as num?)?.toDouble() ?? 0.50,
      titleCardPosY: (json['titleCardPosY'] as num?)?.toDouble() ?? 0.50,
      titleCardWidth: (json['titleCardWidth'] as num?)?.toDouble() ?? 0.86,
      overlay: overlayFromJson(
        json['overlay'] is Map
            ? Map<String, dynamic>.from(json['overlay'] as Map)
            : null,
      ),
      renderQuality:
          _enumByName(RenderQuality.values, json['renderQuality'] as String?) ??
          RenderQuality.standard,
      lastAddWatermark: json['lastAddWatermark'] as bool? ?? false,
      latestOutputPath: json['latestOutputPath'] as String?,
      label: (json['label'] ?? '').toString(),
      autoFocusCache: json['autoFocusCache'] is Map
          ? Map<String, dynamic>.from(json['autoFocusCache'] as Map)
          : null,
      autoFocusCacheKey: json['autoFocusCacheKey'] as String?,
    );
  }
}

const Object _noChange = Object();

@immutable
class ClipDraftIndexEntry {
  final String draftId;
  final String label;
  final DateTime updatedAt;
  final String? outputPath;
  final String localPath;

  const ClipDraftIndexEntry({
    required this.draftId,
    required this.label,
    required this.updatedAt,
    this.outputPath,
    required this.localPath,
  });

  Map<String, dynamic> toJson() => {
    'draftId': draftId,
    'label': label,
    'updatedAtMs': updatedAt.millisecondsSinceEpoch,
    'outputPath': outputPath,
    'localPath': localPath,
  };

  factory ClipDraftIndexEntry.fromJson(Map<String, dynamic> json) {
    return ClipDraftIndexEntry(
      draftId: (json['draftId'] ?? '').toString(),
      label: (json['label'] ?? '').toString(),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      ),
      outputPath: json['outputPath'] as String?,
      localPath: (json['localPath'] ?? '').toString(),
    );
  }

  factory ClipDraftIndexEntry.fromDraft(ClipDraft draft) {
    return ClipDraftIndexEntry(
      draftId: draft.draftId,
      label: draft.label.isNotEmpty ? draft.label : draft.titleText,
      updatedAt: draft.updatedAt,
      outputPath: draft.latestOutputPath,
      localPath: draft.localPath,
    );
  }
}

T? _enumByName<T extends Enum>(List<T> values, String? raw) {
  if (raw == null || raw.isEmpty) return null;
  for (final v in values) {
    if (v.name == raw) return v;
  }
  return null;
}

Map<String, dynamic> gamerLayoutToJson(GamerLayoutConfig layout) => {
  'mode': layout.mode.name,
  'backgroundFill': layout.backgroundFill.name,
  'autoFocusEnabled': layout.autoFocusEnabled,
  'autoFocusMultiGridEnabled': layout.autoFocusMultiGridEnabled,
  'faceX': layout.faceX,
  'faceY': layout.faceY,
  'faceW': layout.faceW,
  'faceH': layout.faceH,
  'faceScale': layout.faceScale,
  'gameScale': layout.gameScale,
  'gameOffsetX': layout.gameOffsetX,
  'gameOffsetY': layout.gameOffsetY,
  'splitFraction': layout.splitFraction,
  'v1Volume': layout.v1Volume,
  'v2Volume': layout.v2Volume,
  'autoFocusBiasX': layout.autoFocusBiasX,
  'autoFaceFocusMode': layout.autoFaceFocusMode.name,
  'sideShade': layout.sideShade?.toJson(),
};

GamerLayoutConfig gamerLayoutFromJson(Map<String, dynamic>? map) {
  if (map == null) return const GamerLayoutConfig();
  return GamerLayoutConfig(
    mode:
        _enumByName(LayoutMode.values, map['mode'] as String?) ??
        LayoutMode.standard,
    backgroundFill:
        _enumByName(BackgroundFill.values, map['backgroundFill'] as String?) ??
        BackgroundFill.black,
    autoFocusEnabled: map['autoFocusEnabled'] as bool? ?? false,
    autoFocusMultiGridEnabled:
        map['autoFocusMultiGridEnabled'] as bool? ?? false,
    faceX: (map['faceX'] as num?)?.toDouble() ?? 0.65,
    faceY: (map['faceY'] as num?)?.toDouble() ?? 0.65,
    faceW: (map['faceW'] as num?)?.toDouble() ?? 0.3,
    faceH: (map['faceH'] as num?)?.toDouble() ?? 0.3,
    faceScale: (map['faceScale'] as num?)?.toDouble() ?? 1.0,
    gameScale: (map['gameScale'] as num?)?.toDouble() ?? 1.0,
    gameOffsetX: (map['gameOffsetX'] as num?)?.toDouble() ?? 0.0,
    gameOffsetY: (map['gameOffsetY'] as num?)?.toDouble() ?? 0.0,
    splitFraction: (map['splitFraction'] as num?)?.toDouble() ?? 0.5,
    v1Volume: (map['v1Volume'] as num?)?.toDouble() ?? 1.0,
    v2Volume: (map['v2Volume'] as num?)?.toDouble() ?? 1.0,
    autoFocusBiasX: (map['autoFocusBiasX'] as num?)?.toDouble() ?? 0.0,
    autoFaceFocusMode:
        _enumByName(
          AutoFaceFocusMode.values,
          map['autoFaceFocusMode'] as String?,
        ) ??
        AutoFaceFocusMode.speakerAuto,
    sideShade: map['sideShade'] is Map
        ? SideShadeConfig.fromJson(
            Map<String, dynamic>.from(map['sideShade'] as Map),
          )
        : null,
  );
}

Map<String, dynamic> overlayToJson(OverlayConfig overlay) => {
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


OverlayConfig overlayFromJson(Map<String, dynamic>? map) {
  if (map == null) return const OverlayConfig();
  return OverlayConfig(
    enabled: map['enabled'] as bool? ?? false,
    imagePath: map['imagePath'] as String?,
    text: map['text'] as String?,
    posX: (map['posX'] as num?)?.toDouble() ?? 0.05,
    posY: (map['posY'] as num?)?.toDouble() ?? 0.05,
    width: (map['width'] as num?)?.toDouble() ?? 0.25,
    imageOpacity: (map['imageOpacity'] as num?)?.toDouble() ?? 0.8,
    textOpacity: (map['textOpacity'] as num?)?.toDouble() ?? 0.8,
    textPosX: (map['textPosX'] as num?)?.toDouble(),
    textPosY: (map['textPosY'] as num?)?.toDouble(),
    textWidth: (map['textWidth'] as num?)?.toDouble() ?? 0.8,
    textTemplate:
        _enumByName(
          OverlayTextTemplate.values,
          map['textTemplate'] as String?,
        ) ??
        OverlayTextTemplate.defaultCaption,
    textShowFullDuration: map['textShowFullDuration'] as bool? ?? true,
    textStart: map['textStartMs'] == null
        ? null
        : Duration(milliseconds: (map['textStartMs'] as num?)?.toInt() ?? 0),
    textEnd: map['textEndMs'] == null
        ? null
        : Duration(milliseconds: (map['textEndMs'] as num?)?.toInt() ?? 0),
    logoShowFullDuration: map['logoShowFullDuration'] as bool? ?? true,
    logoStart: map['logoStartMs'] == null
        ? null
        : Duration(milliseconds: (map['logoStartMs'] as num?)?.toInt() ?? 0),
    logoEnd: map['logoEndMs'] == null
        ? null
        : Duration(milliseconds: (map['logoEndMs'] as num?)?.toInt() ?? 0),
    pipPath: map['pipPath'] as String?,
    pipIsVideo: map['pipIsVideo'] as bool? ?? false,
    pipPosX: (map['pipPosX'] as num?)?.toDouble() ?? 0.70,
    pipPosY: (map['pipPosY'] as num?)?.toDouble() ?? 0.72,
    pipWidth: (map['pipWidth'] as num?)?.toDouble() ?? 0.28,
    pipHeight: (map['pipHeight'] as num?)?.toDouble() ?? 0.22,
    titleStyle:
        _enumByName(
          ClipTitleTemplateId.values,
          map['titleStyle'] as String?,
        ) ??
        ClipTitleTemplateId.whiteCard,
  );
}

Map<String, dynamic> subtitleStyleToJson(SubtitleStyle style) => {
  'positionPreset': style.positionPreset.name,
  'customFontFamily': style.customFontFamily,
  'fontKey': style.fontKey.name,
  'fontSize': style.fontSize,
  'activeTextColor': style.activeTextColor.toARGB32(),
  'activeBackgroundColor': style.activeBackgroundColor.toARGB32(),
  'textColor': style.textColor.toARGB32(),
  'backgroundColor': style.backgroundColor.toARGB32(),
  'verticalOffset': style.verticalOffset,
  'caseTransform': style.caseTransform.name,
  'captionStyle': style.captionStyle.name,
  'subtitleOffsetMs': style.subtitleOffsetMs,
};

SubtitleStyle subtitleStyleFromJson(Map<String, dynamic>? map) {
  if (map == null) {
    return const SubtitleStyle(
      textColor: Colors.white,
      backgroundColor: Color(0xAA000000),
      verticalOffset: kDefaultSubtitleOffset,
    );
  }
  return SubtitleStyle(
    positionPreset:
        _enumByName(
          SubtitlePositionPreset.values,
          map['positionPreset'] as String?,
        ) ??
        SubtitlePositionPreset.bottomSafe,
    customFontFamily: map['customFontFamily'] as String?,
    fontKey:
        _enumByName(SubtitleFontKey.values, map['fontKey'] as String?) ??
        SubtitleFontKey.leagueSpartan,
    fontSize:
        (map['fontSize'] as num?)?.toDouble() ??
        SubtitleCaptionLayout.defaultUiFontSize,
    activeTextColor: Color(
      (map['activeTextColor'] as num?)?.toInt() ?? 0xFFFFFFFF,
    ),
    activeBackgroundColor: Color(
      (map['activeBackgroundColor'] as num?)?.toInt() ?? 0xFF72F5FF,
    ),
    textColor: Color((map['textColor'] as num?)?.toInt() ?? 0xFFFFFFFF),
    backgroundColor: Color(
      (map['backgroundColor'] as num?)?.toInt() ?? 0xAA000000,
    ),
    verticalOffset: normalizeSubtitleOffset(
      (map['verticalOffset'] as num?)?.toDouble() ?? kDefaultSubtitleOffset,
    ),
    caseTransform:
        _enumByName(
          SubtitleCaseTransform.values,
          map['caseTransform'] as String?,
        ) ??
        SubtitleCaseTransform.none,
    captionStyle:
        _enumByName(
          SubtitleCaptionStyle.values,
          map['captionStyle'] as String?,
        ) ??
        SubtitleCaptionStyle.basic,
    subtitleOffsetMs: (map['subtitleOffsetMs'] as num?)?.toInt() ?? 120,
  );
}
