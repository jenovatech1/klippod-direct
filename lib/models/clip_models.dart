import 'package:flutter/material.dart';

import '../utils/text_utils.dart';
import 'clip_scene.dart';
import 'desktop_features.dart';

export 'desktop_features.dart';

const double kSubtitleBoxFrac = 0.10; // tinggi box subtitle (fraksi)
const double kDefaultSubtitleOffset =
    0.9; // pusat area subtitle (0=atas,1=bawah)

double normalizeSubtitleOffset(double raw, {bool convertLegacy = false}) {
  // Opsional: dukung nilai lama (margin bottom 0..0.4).
  if (convertLegacy && raw <= 0.4) {
    raw = 1 - raw - (kSubtitleBoxFrac / 2);
  }
  // Clamp agar box tidak keluar frame pada format pusat 0..1.
  return raw.clamp(kSubtitleBoxFrac / 2, 1 - kSubtitleBoxFrac / 2);
}

enum RenderQuality { lite, standard, high }

enum ClipMode { manual, auto, search }

/// Rentang durasi tiap klip hasil AI (satu-klik / deteksi otomatis).
enum AiClipDurationPreset {
  /// Micro 15–30s (desktop CLIP_LENGTH micro).
  micro,
  thirtyToSixty,
  sixtyToTwoMinutes,
  autoRange,
  twoToThreeMinutes,

  /// Pembahasan sampai poin/payoff selesai (longgar 60–180s).
  fullContext,
}

extension AiClipDurationPresetLabels on AiClipDurationPreset {
  String get label => switch (this) {
    AiClipDurationPreset.micro => '15 dtk – 30 dtk',
    AiClipDurationPreset.thirtyToSixty => '30 dtk – 60 dtk',
    AiClipDurationPreset.sixtyToTwoMinutes => '60 dtk – 2 mnt',
    AiClipDurationPreset.autoRange => 'Auto (30 dtk – 3 mnt)',
    AiClipDurationPreset.twoToThreeMinutes => '2 mnt – 3 mnt',
    AiClipDurationPreset.fullContext => 'Utuh · sampai poin',
  };

  Duration get minDuration => switch (this) {
    AiClipDurationPreset.micro => const Duration(seconds: 15),
    AiClipDurationPreset.thirtyToSixty => const Duration(seconds: 30),
    AiClipDurationPreset.sixtyToTwoMinutes => const Duration(seconds: 60),
    AiClipDurationPreset.autoRange => const Duration(seconds: 30),
    AiClipDurationPreset.twoToThreeMinutes => const Duration(minutes: 2),
    AiClipDurationPreset.fullContext => const Duration(seconds: 60),
  };

  Duration get maxDuration => switch (this) {
    AiClipDurationPreset.micro => const Duration(seconds: 30),
    AiClipDurationPreset.thirtyToSixty => const Duration(seconds: 60),
    AiClipDurationPreset.sixtyToTwoMinutes => const Duration(minutes: 2),
    AiClipDurationPreset.autoRange => const Duration(minutes: 3),
    AiClipDurationPreset.twoToThreeMinutes => const Duration(minutes: 3),
    AiClipDurationPreset.fullContext => const Duration(minutes: 3),
  };

  String get aiPromptHint => switch (this) {
    AiClipDurationPreset.micro =>
      '15-30 detik (WAJIB 15–30 detik per klip, ideal ~22 detik)',
    AiClipDurationPreset.thirtyToSixty => '30-60 detik',
    AiClipDurationPreset.sixtyToTwoMinutes => '60-120 detik',
    AiClipDurationPreset.autoRange =>
      '30-180 detik (variasi durasi, jangan seragam)',
    AiClipDurationPreset.twoToThreeMinutes => '120-180 detik',
    AiClipDurationPreset.fullContext => '60-180 detik MODE UTUH: jangan akhiri sebelum poin/payoff unit pembahasan selesai; boleh lebih panjang demi konteks utuh; tolak cut di tengah argumen',
  };
}

enum RatioOption {
  portrait916,
  square11,
  letterboxLandscape,
  portrait45,
  original,

  /// Rounded Corner — kartu video 90% lebar, sudut membulat, kanvas 9:16.
  rounded,
}

extension RatioOptionLabels on RatioOption {
  String get label => switch (this) {
    RatioOption.portrait916 => '9:16',
    RatioOption.square11 => '1:1',
    RatioOption.letterboxLandscape => '16:9',
    RatioOption.portrait45 => '4:5',
    RatioOption.original => 'Original',
    RatioOption.rounded => 'Rounded',
  };

  /// Rasio yang butuh letterbox (hitam / blur) saat sumber tidak pas.
  bool get needsBackgroundFillChoice =>
      this == RatioOption.square11 ||
      this == RatioOption.portrait45 ||
      this == RatioOption.rounded;

  double get previewAspect => switch (this) {
    RatioOption.portrait916 => 9 / 16,
    RatioOption.square11 => 1,
    RatioOption.letterboxLandscape => 16 / 9,
    RatioOption.portrait45 => 4 / 5,
    RatioOption.original => 9 / 16,
    RatioOption.rounded => 9 / 16,
  };
}

extension RenderQualityLabels on RenderQuality {
  String get label => switch (this) {
    RenderQuality.lite => 'Lite',
    RenderQuality.standard => 'Standard',
    RenderQuality.high => 'Highest',
  };

  String get bitrateLabel => switch (this) {
    RenderQuality.lite => '4 Mbps',
    RenderQuality.standard => '8 Mbps',
    RenderQuality.high => '12 Mbps',
  };
}

enum LayoutMode { standard, gamerSplit, dualSplit, columnSplit }

/// Dual split (atas-bawah) dan Kolom Duet (kiri-kanan) sama-sama butuh Video 2.
bool layoutModeUsesSecondaryVideo(LayoutMode mode) {
  return mode == LayoutMode.dualSplit || mode == LayoutMode.columnSplit;
}

enum ProjectKind { clip, dualSplit, template }

/// Halaman yang dibuka ulang saat user tap proyek dari history.
enum ProjectEntryRoute { detail, oneClick, importedClips }

enum BackgroundFill { black, blur }

enum GroqPromptMode { balanced, viral, deepContext, recap }

enum AiOutputMode { shorts, recap }

enum TranscriptSourceLanguage { auto, id, en, zh, ar, ja, ko }

enum AutoFaceFocusMode { speakerAuto, twoSpeakerLock, activeSpeaker }

enum ClipTitleTemplateId {
  whiteCard,
  highlighter,
  stroke,
  blackCard,
  keywordPop,
  stampSlam,
  ketik,
  glitch,
}

enum ClipCtaStyle { whitePill, boldOutline, accentBar }

String clipCtaStyleLabel(ClipCtaStyle style) => switch (style) {
      ClipCtaStyle.whitePill => 'Putih',
      ClipCtaStyle.boldOutline => 'Outline',
      ClipCtaStyle.accentBar => 'Aksen',
    };

OverlayTextTemplate overlayTemplateForCta(ClipCtaStyle style) => switch (style) {
      ClipCtaStyle.whitePill => OverlayTextTemplate.hookBold,
      ClipCtaStyle.boldOutline => OverlayTextTemplate.cleanMinimal,
      ClipCtaStyle.accentBar => OverlayTextTemplate.lowerThird,
    };

const kClipCtaMaxChars = 60;
const kClipCtaDefaultDuration = Duration(milliseconds: 2500);

enum AutoClipEngine { classic, anythingLite }

enum GroqConnectionState {
  unknown,
  configured,
  syncing,
  synced,
  invalidKey,
  rateLimited,
  failed,
}

/// Status koneksi Gemini — nilai sama dengan [GroqConnectionState].
typedef GeminiConnectionState = GroqConnectionState;

/// Batas rentang audio untuk Groq Whisper (mono 64 kbps ≈ 25 MB free tier).
const kGroqMaxProcessDuration = Duration(minutes: 52);

/// Batas upload file audio Groq (free tier).
const kGroqMaxAudioUploadBytes = 25 * 1024 * 1024;

/// Margin aman di bawah 25 MB (overhead container / VBR).
const kGroqAudioBytesSafetyMargin = 512 * 1024;

/// Estimasi byte/detik audio mono 64 kbps dari FFmpeg (`-b:a 64k`).
const kGroqWhisperMonoBytesPerSecond = 8000;

/// Maks durasi proses untuk video ini: full jika ≤52 mnt, else tetap 52 mnt.
Duration groqProcessDurationCap(Duration videoDuration) {
  if (videoDuration <= Duration.zero) return Duration.zero;
  if (videoDuration <= kGroqMaxProcessDuration) return videoDuration;
  return kGroqMaxProcessDuration;
}

/// Durasi maks span agar estimasi file audio mono ≤ batas upload Groq.
Duration groqMaxSpanForUploadSize() {
  final budget = kGroqMaxAudioUploadBytes - kGroqAudioBytesSafetyMargin;
  final sec = budget / kGroqWhisperMonoBytesPerSecond;
  return Duration(milliseconds: (sec * 1000).floor());
}

int groqEstimatedAudioBytes(Duration span) {
  if (span <= Duration.zero) return 0;
  return (span.inMilliseconds / 1000.0 * kGroqWhisperMonoBytesPerSecond).ceil();
}

/// Batasi span ke cap durasi Groq dan estimasi ukuran upload.
Duration capGroqProcessSpan(Duration span) {
  if (span <= Duration.zero) return Duration.zero;
  var capped = span;
  if (capped > kGroqMaxProcessDuration) capped = kGroqMaxProcessDuration;
  final sizeCap = groqMaxSpanForUploadSize();
  if (capped > sizeCap) capped = sizeCap;
  return capped;
}

String formatGroqDurationLabel(Duration d) {
  if (d <= Duration.zero) return '0 detik';
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  if (h > 0) {
    if (m == 0) return '$h jam';
    return '$h jam $m menit';
  }
  if (m > 0 && s == 0) return '$m menit';
  if (m > 0) return '$m menit $s detik';
  return '$s detik';
}

@immutable
class GroqProcessWindow {
  final Duration start;
  final Duration end;
  final String? trimNotice;

  const GroqProcessWindow({
    required this.start,
    required this.end,
    this.trimNotice,
  });

  Duration get span => end - start;
}

/// Tentukan rentang proses aman untuk Groq sebelum transkripsi.
GroqProcessWindow resolveGroqProcessWindow({
  required Duration videoDuration,
  Duration? processFrom,
  Duration? processTo,
  bool userSetRange = false,
}) {
  if (videoDuration <= Duration.zero) {
    return const GroqProcessWindow(start: Duration.zero, end: Duration.zero);
  }

  late Duration start;
  late Duration end;
  final from = processFrom;
  final to = processTo;
  final hasExplicit = from != null && to != null && to > from;

  if (hasExplicit) {
    start = from;
    end = to;
  } else if (!userSetRange) {
    start = Duration.zero;
    end = groqProcessDurationCap(videoDuration);
  } else {
    start = Duration.zero;
    end = videoDuration;
  }

  if (start.isNegative) start = Duration.zero;
  if (start > videoDuration) start = videoDuration;
  if (end > videoDuration) end = videoDuration;
  if (end <= start) {
    var fallback = start + const Duration(seconds: 30);
    if (fallback > videoDuration) fallback = videoDuration;
    end = fallback;
  }

  final notes = <String>[];
  var span = end - start;

  if (span > kGroqMaxProcessDuration) {
    end = start + kGroqMaxProcessDuration;
    span = kGroqMaxProcessDuration;
    if (!userSetRange && !hasExplicit) {
      notes.add(
        'Rentang otomatis 0–${formatGroqDurationLabel(span)} (batas Groq).',
      );
    } else {
      notes.add(
        'Rentang dipangkas ke ${formatGroqDurationLabel(span)} dari titik awal pilihan Anda.',
      );
    }
  }

  final sizeCap = groqMaxSpanForUploadSize();
  if (span > sizeCap) {
    end = start + sizeCap;
    span = sizeCap;
    notes.add(
      'Dipangkas ke ${formatGroqDurationLabel(span)} agar audio ≤25 MB.',
    );
  }

  return GroqProcessWindow(
    start: start,
    end: end,
    trimNotice: notes.isEmpty ? null : notes.join(' '),
  );
}

/// Bahasa subtitle hasil transkrip (terjemahan via Groq setelah Whisper).
enum SubtitleTranslateTarget {
  auto,
  english,
  indonesian,
  chinese;

  String get label => switch (this) {
    SubtitleTranslateTarget.auto => 'Auto',
    SubtitleTranslateTarget.english => 'English',
    SubtitleTranslateTarget.indonesian => 'Indonesia',
    SubtitleTranslateTarget.chinese => '中文',
  };

  String get translateToLabel => switch (this) {
    SubtitleTranslateTarget.auto => 'Auto (bahasa asli audio)',
    SubtitleTranslateTarget.english => 'English',
    SubtitleTranslateTarget.indonesian => 'Indonesia',
    SubtitleTranslateTarget.chinese => '中文',
  };
}

enum SubtitlePositionPreset { bottomSafe, liftedHook, centerPunch }

enum SubtitleFontKey {
  leagueSpartan,
  anton,
  archivoBlack,
  montserrat,
  montserratItalic,
  arial,
}

enum SubtitleCaseTransform { none, upper, lower, title }

enum SubtitleCaptionStyle {
  basic,
  wordTilt,
  fillFlash,
  karaokeSweep,
  punchWord,
  punchReveal,
  borderPop,
  borderReveal,
  dualTone,
  opusBeat,

  /// Side Glow — left word-reveal stay (desktop serif-halo-stack).
  serifHaloStack,

  /// Typewriter Wipe — char wipe + caret after the latest revealed glyph.
  typewriterWipe,

  /// Ink Underline — white text, teal `\p1` bar under the active word.
  inkUnderline,

  /// Marker Paint — highlighter on the lower part of the glyphs.
  markerPaint,

  /// Hop Bounce — active word jumps up and squashes on landing.
  hopBounce,

  /// Kinetic Mix (desktop `apple-mix`) — layout kinetic campur per frasa.
  appleMix,

  /// Rounded Story (desktop `rounded-story`) — kartu rounded + caption huruf-per-huruf.
  roundedStory,
}

enum OverlayTextTemplate {
  defaultCaption,
  hookBold,
  cleanMinimal,
  quoteCard,
  glowFocus,
  lowerThird,
}

enum OverlayTextAnimation { none, fadeIn, popIn, slideUp }

@immutable
class GroqModelCatalog {
  final List<String> transcriptionModels;
  final List<String> clipModels;
  final bool syncedFromApi;
  final DateTime? lastSyncedAt;
  final String? message;

  const GroqModelCatalog({
    this.transcriptionModels = const [],
    this.clipModels = const [],
    this.syncedFromApi = false,
    this.lastSyncedAt,
    this.message,
  });

  GroqModelCatalog copyWith({
    List<String>? transcriptionModels,
    List<String>? clipModels,
    bool? syncedFromApi,
    Object? lastSyncedAt = _groqCatalogNoChange,
    Object? message = _groqCatalogNoChange,
  }) {
    return GroqModelCatalog(
      transcriptionModels: transcriptionModels ?? this.transcriptionModels,
      clipModels: clipModels ?? this.clipModels,
      syncedFromApi: syncedFromApi ?? this.syncedFromApi,
      lastSyncedAt: identical(lastSyncedAt, _groqCatalogNoChange)
          ? this.lastSyncedAt
          : lastSyncedAt as DateTime?,
      message: identical(message, _groqCatalogNoChange)
          ? this.message
          : message as String?,
    );
  }
}

const Object _groqCatalogNoChange = Object();

@immutable
class VideoSourceInfo {
  final Duration duration;
  final int width;
  final int height;
  final int sizeBytes;
  final String? codecName;

  /// Ada stream audio di container (untuk hindari `-map 0:a?` yang memicu parser argv ffmpeg-kit).
  final bool hasAudio;

  const VideoSourceInfo({
    required this.duration,
    required this.width,
    required this.height,
    required this.sizeBytes,
    this.codecName,
    this.hasAudio = true,
  });

  String get resolution => '${width}x$height';
}

@immutable
class RecentProject {
  final String id;
  final String title;
  final String? localPath;
  final String? secondaryLocalPath;
  final DateTime updatedAt;
  final RatioOption ratio;
  final ProjectKind kind;
  final ProjectEntryRoute entryRoute;

  const RecentProject({
    required this.id,
    required this.title,
    required this.updatedAt,
    required this.ratio,
    this.localPath,
    this.secondaryLocalPath,
    this.kind = ProjectKind.clip,
    this.entryRoute = ProjectEntryRoute.detail,
  });

  RecentProject copyWith({
    String? id,
    String? title,
    String? localPath,
    String? secondaryLocalPath,
    DateTime? updatedAt,
    RatioOption? ratio,
    ProjectKind? kind,
    ProjectEntryRoute? entryRoute,
  }) {
    return RecentProject(
      id: id ?? this.id,
      title: title ?? this.title,
      localPath: localPath ?? this.localPath,
      secondaryLocalPath: secondaryLocalPath ?? this.secondaryLocalPath,
      updatedAt: updatedAt ?? this.updatedAt,
      ratio: ratio ?? this.ratio,
      kind: kind ?? this.kind,
      entryRoute: entryRoute ?? this.entryRoute,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'localPath': localPath,
      'secondaryLocalPath': secondaryLocalPath,
      'updatedAtMs': updatedAt.millisecondsSinceEpoch,
      'ratio': ratio.name,
      'kind': kind.name,
      'entryRoute': entryRoute.name,
    };
  }

  factory RecentProject.fromJson(Map<String, dynamic> json) {
    return RecentProject(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Proyek',
      localPath: json['localPath'] as String?,
      secondaryLocalPath: json['secondaryLocalPath'] as String?,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      ),
      ratio: RatioOption.values.firstWhere(
        (item) => item.name == json['ratio'],
        orElse: () => RatioOption.portrait916,
      ),
      kind: ProjectKind.values.firstWhere(
        (item) => item.name == json['kind'],
        orElse: () => ProjectKind.clip,
      ),
      entryRoute: ProjectEntryRoute.values.firstWhere(
        (item) => item.name == json['entryRoute'],
        orElse: () => ProjectEntryRoute.detail,
      ),
    );
  }
}

@immutable
class ClipSegment {
  final int index;
  final Duration? start;
  final Duration? end;
  final Duration? secondaryStart;
  final bool enabled;
  final String? caption;

  /// Skor hook dari AI (0–100), opsional.
  final double? hookScore;
  final String? viralityLabel;
  final String? viralityReason;

  /// Keyword AI untuk emphasis zoom (bukan warna subtitle).
  final List<String> keywords;

  /// File MP4 terpisah (pre-cut dari YT Downloader). Kalau null, pakai video sumber project.
  final String? sourcePath;

  /// Recap: beberapa rentang sumber yang digabung jadi 1 video.
  final List<ClipScene> sceneRanges;

  final bool? ctaEnabled;
  final String? ctaText;
  final ClipCtaStyle? ctaStyle;

  const ClipSegment({
    required this.index,
    this.start,
    this.end,
    this.secondaryStart,
    this.enabled = true,
    this.caption,
    this.hookScore,
    this.viralityLabel,
    this.viralityReason,
    this.keywords = const [],
    this.sourcePath,
    this.sceneRanges = const [],
    this.ctaEnabled,
    this.ctaText,
    this.ctaStyle,
  });

  ClipSegment copyWith({
    int? index,
    Duration? start,
    Duration? end,
    Duration? secondaryStart,
    bool? enabled,
    String? caption,
    double? hookScore,
    Object? viralityLabel = _segmentNoChange,
    Object? viralityReason = _segmentNoChange,
    List<String>? keywords,
    Object? sourcePath = _segmentNoChange,
    List<ClipScene>? sceneRanges,
    Object? ctaEnabled = _segmentNoChange,
    Object? ctaText = _segmentNoChange,
    Object? ctaStyle = _segmentNoChange,
  }) {
    return ClipSegment(
      index: index ?? this.index,
      start: start ?? this.start,
      end: end ?? this.end,
      secondaryStart: secondaryStart ?? this.secondaryStart,
      enabled: enabled ?? this.enabled,
      caption: caption ?? this.caption,
      hookScore: hookScore ?? this.hookScore,
      viralityLabel: identical(viralityLabel, _segmentNoChange)
          ? this.viralityLabel
          : viralityLabel as String?,
      viralityReason: identical(viralityReason, _segmentNoChange)
          ? this.viralityReason
          : viralityReason as String?,
      keywords: keywords ?? this.keywords,
      sourcePath: identical(sourcePath, _segmentNoChange)
          ? this.sourcePath
          : sourcePath as String?,
      sceneRanges: sceneRanges ?? this.sceneRanges,
      ctaEnabled: identical(ctaEnabled, _segmentNoChange)
          ? this.ctaEnabled
          : ctaEnabled as bool?,
      ctaText: identical(ctaText, _segmentNoChange)
          ? this.ctaText
          : ctaText as String?,
      ctaStyle: identical(ctaStyle, _segmentNoChange)
          ? this.ctaStyle
          : ctaStyle as ClipCtaStyle?,
    );
  }
}

const Object _segmentNoChange = Object();

@immutable
class SubtitleStyle {
  final SubtitlePositionPreset positionPreset;
  final String? customFontFamily;
  final SubtitleFontKey fontKey;
  final double fontSize;
  final Color activeTextColor;
  final Color activeBackgroundColor;
  final Color textColor;
  final Color backgroundColor;
  final double verticalOffset;
  final SubtitleCaseTransform caseTransform;
  final SubtitleCaptionStyle captionStyle;
  final int subtitleOffsetMs;

  final bool fontSizeAuto;

  const SubtitleStyle({
    this.positionPreset = SubtitlePositionPreset.bottomSafe,
    this.customFontFamily,
    this.fontKey = SubtitleFontKey.leagueSpartan,
    this.fontSize = SubtitleCaptionLayout.defaultUiFontSize,
    this.activeTextColor = const Color(0xFFFFFFFF),
    this.activeBackgroundColor = const Color(0xFF72F5FF),
    required this.textColor,
    required this.backgroundColor,
    this.verticalOffset = kDefaultSubtitleOffset,
    this.caseTransform = SubtitleCaseTransform.none,
    this.captionStyle = SubtitleCaptionStyle.basic,
    this.subtitleOffsetMs = 60,
    this.fontSizeAuto = true,
  });

  SubtitleStyle copyWith({
    SubtitlePositionPreset? positionPreset,
    Object? customFontFamily = _subtitleNoChange,
    SubtitleFontKey? fontKey,
    double? fontSize,
    Color? activeTextColor,
    Color? activeBackgroundColor,
    Color? textColor,
    Color? backgroundColor,
    double? verticalOffset,
    SubtitleCaseTransform? caseTransform,
    SubtitleCaptionStyle? captionStyle,
    int? subtitleOffsetMs,
    bool? fontSizeAuto,
  }) {
    return SubtitleStyle(
      positionPreset: positionPreset ?? this.positionPreset,
      customFontFamily: identical(customFontFamily, _subtitleNoChange)
          ? this.customFontFamily
          : customFontFamily as String?,
      fontKey: fontKey ?? this.fontKey,
      fontSize: fontSize ?? this.fontSize,
      activeTextColor: activeTextColor ?? this.activeTextColor,
      activeBackgroundColor:
          activeBackgroundColor ?? this.activeBackgroundColor,
      textColor: textColor ?? this.textColor,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      verticalOffset: verticalOffset ?? this.verticalOffset,
      caseTransform: caseTransform ?? this.caseTransform,
      captionStyle: captionStyle ?? this.captionStyle,
      subtitleOffsetMs: subtitleOffsetMs ?? this.subtitleOffsetMs,
      fontSizeAuto: fontSizeAuto ?? this.fontSizeAuto,
    );
  }
}

const Object _subtitleNoChange = Object();

/// Satu kata dari Whisper (timestamp_granularities=word).
@immutable
class SubtitleWordTiming {
  final String word;
  final Duration start;
  final Duration end;

  const SubtitleWordTiming({
    required this.word,
    required this.start,
    required this.end,
  });

  Map<String, dynamic> toJson() => {
    'word': word,
    'startMs': start.inMilliseconds,
    'endMs': end.inMilliseconds,
  };

  factory SubtitleWordTiming.fromJson(Map<String, dynamic> json) {
    return SubtitleWordTiming(
      word: (json['word'] ?? '').toString(),
      start: Duration(milliseconds: (json['startMs'] as num?)?.toInt() ?? 0),
      end: Duration(milliseconds: (json['endMs'] as num?)?.toInt() ?? 0),
    );
  }
}

@immutable
class SubtitleCue {
  final Duration start;
  final Duration end;
  final String text;

  /// Timing per kata dalam rentang [start, end]; dari Groq Whisper word timestamps.
  final List<SubtitleWordTiming>? wordTimings;

  const SubtitleCue({
    required this.start,
    required this.end,
    required this.text,
    this.wordTimings,
  });

  Map<String, dynamic> toJson() => {
    'startMs': start.inMilliseconds,
    'endMs': end.inMilliseconds,
    'text': text,
    if (wordTimings != null)
      'wordTimings': wordTimings!.map((w) => w.toJson()).toList(),
  };

  factory SubtitleCue.fromJson(Map<String, dynamic> json) {
    final wordsRaw = json['wordTimings'];
    List<SubtitleWordTiming>? words;
    if (wordsRaw is List) {
      words = wordsRaw
          .whereType<Map>()
          .map((e) => SubtitleWordTiming.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      if (words.isEmpty) words = null;
    }
    return SubtitleCue(
      start: Duration(milliseconds: (json['startMs'] as num?)?.toInt() ?? 0),
      end: Duration(milliseconds: (json['endMs'] as num?)?.toInt() ?? 0),
      text: (json['text'] ?? '').toString(),
      wordTimings: words,
    );
  }

  /// Ganti teks cue; pertahankan rentang waktu. Word timings di-remap kasar.
  SubtitleCue withEditedText(String newText) {
    final trimmed = newText.trim();
    final old = wordTimings;
    if (old == null || old.isEmpty) {
      return SubtitleCue(start: start, end: end, text: trimmed);
    }
    final tokens = trimmed
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (tokens.isEmpty) {
      return SubtitleCue(start: start, end: end, text: trimmed);
    }
    if (tokens.length == old.length) {
      return SubtitleCue(
        start: start,
        end: end,
        text: trimmed,
        wordTimings: [
          for (var i = 0; i < tokens.length; i++)
            SubtitleWordTiming(
              word: tokens[i],
              start: old[i].start,
              end: old[i].end,
            ),
        ],
      );
    }
    final spanMs = (end - start).inMilliseconds.clamp(1, 3600000);
    final per = spanMs / tokens.length;
    return SubtitleCue(
      start: start,
      end: end,
      text: trimmed,
      wordTimings: [
        for (var i = 0; i < tokens.length; i++)
          SubtitleWordTiming(
            word: tokens[i],
            start: start + Duration(milliseconds: (per * i).round()),
            end:
                start +
                Duration(
                  milliseconds: (per * (i + 1)).round().clamp(1, spanMs),
                ),
          ),
      ],
    );
  }

  /// Move this cue while preserving every word's offset inside the cue.
  SubtitleCue movedTo(Duration newStart) {
    final safeStart = newStart.isNegative ? Duration.zero : newStart;
    return movedBy(safeStart - start);
  }

  /// Shift this cue and all word timings by the same amount.
  SubtitleCue movedBy(Duration delta) {
    var targetStart = start + delta;
    if (targetStart.isNegative) targetStart = Duration.zero;
    final appliedDelta = targetStart - start;
    return SubtitleCue(
      start: targetStart,
      end: end + appliedDelta,
      text: text,
      wordTimings: wordTimings
          ?.map(
            (word) => SubtitleWordTiming(
              word: word.word,
              start: word.start + appliedDelta,
              end: word.end + appliedDelta,
            ),
          )
          .toList(growable: false),
    );
  }

  /// Resize the cue and proportionally remap its word timings.
  SubtitleCue resized(Duration newStart, Duration newEnd) {
    var safeStart = newStart.isNegative ? Duration.zero : newStart;
    var safeEnd = newEnd;
    if (safeEnd <= safeStart) {
      safeEnd = safeStart + const Duration(milliseconds: 1);
    }

    final oldSpanMs = (end - start).inMilliseconds;
    final newSpanMs = (safeEnd - safeStart).inMilliseconds;
    final oldWords = wordTimings;
    if (oldWords == null || oldWords.isEmpty || oldSpanMs <= 0) {
      return SubtitleCue(start: safeStart, end: safeEnd, text: text);
    }

    Duration remap(Duration value) {
      final fraction = (value - start).inMicroseconds / (oldSpanMs * 1000.0);
      final offsetUs = (fraction.clamp(0.0, 1.0) * newSpanMs * 1000).round();
      return safeStart + Duration(microseconds: offsetUs);
    }

    final remapped = <SubtitleWordTiming>[];
    for (final word in oldWords) {
      final wordStart = remap(word.start);
      var wordEnd = remap(word.end);
      if (wordEnd <= wordStart) {
        wordEnd = wordStart + const Duration(milliseconds: 1);
        if (wordEnd > safeEnd) continue;
      }
      remapped.add(
        SubtitleWordTiming(word: word.word, start: wordStart, end: wordEnd),
      );
    }
    return SubtitleCue(
      start: safeStart,
      end: safeEnd,
      text: text,
      wordTimings: remapped.isEmpty ? null : remapped,
    );
  }

  /// Split at a timeline position. Words are never divided between cues.
  List<SubtitleCue> splitAt(Duration position) {
    if (position <= start || position >= end) return [this];
    final words = wordTimings;
    if (words != null && words.length > 1) {
      var splitWordIndex = words.indexWhere((word) {
        final midpointUs =
            (word.start.inMicroseconds + word.end.inMicroseconds) ~/ 2;
        return midpointUs >= position.inMicroseconds;
      });
      if (splitWordIndex <= 0) splitWordIndex = 1;
      if (splitWordIndex >= words.length) splitWordIndex = words.length - 1;
      return splitAtWord(splitWordIndex, position: position);
    }

    final tokens = text
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (tokens.length < 2) return [this];
    final fraction =
        (position - start).inMicroseconds / (end - start).inMicroseconds;
    final splitIndex = (tokens.length * fraction).round().clamp(
      1,
      tokens.length - 1,
    );
    return _splitUsingIndex(tokens, splitIndex, position, null);
  }

  /// Split before [wordIndex], optionally at an explicit timeline position.
  List<SubtitleCue> splitAtWord(int wordIndex, {Duration? position}) {
    final words = wordTimings;
    final tokens = text
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    final count = words?.length ?? tokens.length;
    if (count < 2 || wordIndex <= 0 || wordIndex >= count) return [this];

    var boundary = position;
    if (words != null) {
      final leftEnd = words[wordIndex - 1].end.inMicroseconds;
      final rightStart = words[wordIndex].start.inMicroseconds;
      final gapStart = leftEnd < rightStart ? leftEnd : rightStart;
      final gapEnd = leftEnd > rightStart ? leftEnd : rightStart;
      if (boundary == null ||
          boundary.inMicroseconds < gapStart ||
          boundary.inMicroseconds > gapEnd) {
        boundary = Duration(microseconds: (leftEnd + rightStart) ~/ 2);
      }
    }
    boundary ??=
        start +
        Duration(
          microseconds: ((end - start).inMicroseconds * wordIndex / count)
              .round(),
        );
    if (boundary <= start || boundary >= end) {
      boundary =
          start +
          Duration(
            microseconds: ((end - start).inMicroseconds * wordIndex / count)
                .round(),
          );
    }

    final textTokens = tokens.length == count
        ? tokens
        : (words?.map((word) => word.word).toList() ?? tokens);
    return _splitUsingIndex(textTokens, wordIndex, boundary, words);
  }

  List<SubtitleCue> _splitUsingIndex(
    List<String> tokens,
    int index,
    Duration boundary,
    List<SubtitleWordTiming>? words,
  ) {
    final leftWords = words?.sublist(0, index);
    final rightWords = words?.sublist(index);
    return [
      SubtitleCue(
        start: start,
        end: boundary,
        text: tokens.take(index).join(' '),
        wordTimings: leftWords?.isEmpty ?? true ? null : leftWords,
      ),
      SubtitleCue(
        start: boundary,
        end: end,
        text: tokens.skip(index).join(' '),
        wordTimings: rightWords?.isEmpty ?? true ? null : rightWords,
      ),
    ];
  }

  /// Merge two cues, retaining and ordering all available word timings.
  SubtitleCue mergedWith(SubtitleCue other) {
    final mergedStart = start <= other.start ? start : other.start;
    final mergedEnd = end >= other.end ? end : other.end;
    final mergedWords = <SubtitleWordTiming>[
      ...?wordTimings,
      ...?other.wordTimings,
    ]..sort((a, b) => a.start.compareTo(b.start));
    return SubtitleCue(
      start: mergedStart,
      end: mergedEnd,
      text: '$text ${other.text}'.trim(),
      wordTimings: mergedWords.isEmpty ? null : mergedWords,
    );
  }

  /// Sort, clamp, de-overlap, and remove empty/invalid cues.
  static List<SubtitleCue> normalizeList(
    Iterable<SubtitleCue> cues, {
    Duration? maxDuration,
    Duration minimumDuration = const Duration(milliseconds: 100),
  }) {
    final sorted = cues.where((cue) => cue.text.trim().isNotEmpty).toList()
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.end.compareTo(b.end);
      });
    final normalized = <SubtitleCue>[];
    var previousEnd = Duration.zero;
    for (final cue in sorted) {
      var cueStart = cue.start.isNegative ? Duration.zero : cue.start;
      if (cueStart < previousEnd) cueStart = previousEnd;
      var cueEnd = cue.end;
      if (maxDuration != null && cueEnd > maxDuration) cueEnd = maxDuration;
      if (cueEnd - cueStart < minimumDuration) {
        cueEnd = cueStart + minimumDuration;
      }
      if (maxDuration != null && cueEnd > maxDuration) continue;
      final clean = cue.withEditedText(cue.text).resized(cueStart, cueEnd);
      normalized.add(clean);
      previousEnd = clean.end;
    }
    return List<SubtitleCue>.unmodifiable(normalized);
  }

  /// Potong word timestamps ke jendela [windowStart, windowEnd].
  /// Jika [rebaseToZeroFrom] di-set, hasil digeser agar 0 = rebase point
  /// (penting saat cue di-shift ke timeline klip tapi word masih absolut).
  static List<SubtitleWordTiming>? wordTimingsInWindow(
    List<SubtitleWordTiming>? timings,
    Duration windowStart,
    Duration windowEnd, {
    Duration? rebaseToZeroFrom,
  }) {
    if (timings == null || timings.isEmpty) return null;
    final out = <SubtitleWordTiming>[];
    final rebase = rebaseToZeroFrom ?? Duration.zero;
    for (final w in timings) {
      if (w.end <= windowStart || w.start >= windowEnd) continue;
      var ws = w.start < windowStart ? windowStart : w.start;
      var we = w.end > windowEnd ? windowEnd : w.end;
      if (rebase != Duration.zero) {
        ws -= rebase;
        we -= rebase;
      }
      if (ws.isNegative) ws = Duration.zero;
      if (we.isNegative) we = Duration.zero;
      if (we <= ws) continue;
      out.add(SubtitleWordTiming(word: w.word, start: ws, end: we));
    }
    return out.isEmpty ? null : out;
  }

  SubtitleCue withOffset(Duration offset, {String? text}) {
    final moved = movedBy(offset);
    return text == null ? moved : moved.withEditedText(text);
  }
}

List<SubtitleCue> normalizeSubtitleCues(
  Iterable<SubtitleCue> cues, {
  Duration? maxDuration,
  Duration minimumDuration = const Duration(milliseconds: 100),
}) {
  return SubtitleCue.normalizeList(
    cues,
    maxDuration: maxDuration,
    minimumDuration: minimumDuration,
  );
}

@immutable
class TranscriptResult {
  final String text;
  final List<SubtitleCue> cues;

  const TranscriptResult({required this.text, required this.cues});

  /// Format desktop: `[HH:MM:SS.mmm-HH:MM:SS.mmm] text` per baris (untuk clip plan).
  String toTimestampedTranscript() {
    if (cues.isEmpty) return text.trim();
    final buf = StringBuffer();
    for (final cue in cues) {
      final t = cue.text.trim();
      if (t.isEmpty) continue;
      buf.writeln('[${_fmtTs(cue.start)}-${_fmtTs(cue.end)}] $t');
    }
    final stamped = buf.toString().trim();
    return stamped.isEmpty ? text.trim() : stamped;
  }

  static String _fmtTs(Duration d) {
    final totalMs = d.inMilliseconds.clamp(0, 24 * 3600 * 1000);
    final h = totalMs ~/ 3600000;
    final m = (totalMs % 3600000) ~/ 60000;
    final s = (totalMs % 60000) ~/ 1000;
    final ms = totalMs % 1000;
    String p(int n, [int w = 2]) => n.toString().padLeft(w, '0');
    return '${p(h)}:${p(m)}:${p(s)}.${p(ms, 3)}';
  }

  /// Trim head/mid/tail seperti desktop `trimTranscriptForClipPlan`.
  static String trimForClipPlan(String transcript, {int maxChars = 5606}) {
    final text = transcript.trim();
    if (text.length <= maxChars) return text;
    final section = maxChars ~/ 3;
    final midStart = (text.length ~/ 2 - section ~/ 2).clamp(0, text.length);
    final midEnd = (midStart + section).clamp(0, text.length);
    return '${text.substring(0, section)}\n--- BAGIAN TENGAH ---\n'
        '${text.substring(midStart, midEnd)}\n'
        '--- BAGIAN AKHIR ---\n${text.substring(text.length - section)}';
  }
}

@immutable
class OverlayConfig {
  final bool enabled;
  final String? imagePath;
  final String? text;
  final double posX; // 0..1
  final double posY; // 0..1
  final double width; // 0..1, normalized to container width
  final double imageOpacity; // 0..1
  final double textOpacity; // 0..1
  final double textPosX; // 0..1
  final double textPosY; // 0..1
  final double textWidth; // 0..1, normalized to container width
  final OverlayTextTemplate textTemplate;
  final bool textShowFullDuration;
  final Duration? textStart;
  final Duration? textEnd;
  final bool logoShowFullDuration;
  final Duration? logoStart;
  final Duration? logoEnd;
  final String? pipPath;
  final bool pipIsVideo;
  final double pipPosX;
  final double pipPosY;
  final double pipWidth;
  final double pipHeight;
  final ClipTitleTemplateId titleStyle;
  /// Adaptive: geser Y menjauh dari wajah saat face track tersedia.
  final bool titleFaceAvoid;

  const OverlayConfig({
    this.enabled = false,
    this.imagePath,
    this.text,
    this.posX = 0.05,
    this.posY = 0.05,
    this.width = 0.25,
    this.imageOpacity = 0.8,
    this.textOpacity = 0.8,
    double? textPosX,
    double? textPosY,
    this.textWidth = 0.8,
    this.textTemplate = OverlayTextTemplate.defaultCaption,
    this.textShowFullDuration = true,
    this.textStart,
    this.textEnd,
    this.logoShowFullDuration = true,
    this.logoStart,
    this.logoEnd,
    this.pipPath,
    this.pipIsVideo = false,
    this.pipPosX = 0.70,
    this.pipPosY = 0.72,
    this.pipWidth = 0.28,
    this.pipHeight = 0.22,
    this.titleStyle = ClipTitleTemplateId.whiteCard,
    this.titleFaceAvoid = false,
  }) : textPosX = textPosX ?? posX,
       textPosY = textPosY ?? posY;

  OverlayConfig copyWith({
    bool? enabled,
    String? imagePath,
    String? text,
    double? posX,
    double? posY,
    double? width,
    double? imageOpacity,
    double? textOpacity,
    double? textPosX,
    double? textPosY,
    double? textWidth,
    OverlayTextTemplate? textTemplate,
    bool? textShowFullDuration,
    Object? textStart = _overlayNoChange,
    Object? textEnd = _overlayNoChange,
    bool? logoShowFullDuration,
    Object? logoStart = _overlayNoChange,
    Object? logoEnd = _overlayNoChange,
    bool removeImage = false,
    Object? pipPath = _overlayNoChange,
    bool? pipIsVideo,
    double? pipPosX,
    double? pipPosY,
    double? pipWidth,
    double? pipHeight,
    ClipTitleTemplateId? titleStyle,
    bool? titleFaceAvoid,
  }) {
    return OverlayConfig(
      enabled: enabled ?? this.enabled,
      imagePath: removeImage ? null : (imagePath ?? this.imagePath),
      text: text ?? this.text,
      posX: posX ?? this.posX,
      posY: posY ?? this.posY,
      width: width ?? this.width,
      imageOpacity: imageOpacity ?? this.imageOpacity,
      textOpacity: textOpacity ?? this.textOpacity,
      textPosX: textPosX ?? this.textPosX,
      textPosY: textPosY ?? this.textPosY,
      textWidth: textWidth ?? this.textWidth,
      textTemplate: textTemplate ?? this.textTemplate,
      textShowFullDuration: textShowFullDuration ?? this.textShowFullDuration,
      textStart: identical(textStart, _overlayNoChange)
          ? this.textStart
          : textStart as Duration?,
      textEnd: identical(textEnd, _overlayNoChange)
          ? this.textEnd
          : textEnd as Duration?,
      logoShowFullDuration: logoShowFullDuration ?? this.logoShowFullDuration,
      logoStart: identical(logoStart, _overlayNoChange)
          ? this.logoStart
          : logoStart as Duration?,
      logoEnd: identical(logoEnd, _overlayNoChange)
          ? this.logoEnd
          : logoEnd as Duration?,
      pipPath: identical(pipPath, _overlayNoChange)
          ? this.pipPath
          : pipPath as String?,
      pipIsVideo: pipIsVideo ?? this.pipIsVideo,
      pipPosX: pipPosX ?? this.pipPosX,
      pipPosY: pipPosY ?? this.pipPosY,
      pipWidth: pipWidth ?? this.pipWidth,
      pipHeight: pipHeight ?? this.pipHeight,
      titleStyle: titleStyle ?? this.titleStyle,
      titleFaceAvoid: titleFaceAvoid ?? this.titleFaceAvoid,
    );
  }
}

const Object _overlayNoChange = Object();

@immutable
class OverlayTextTemplateSpec {
  final OverlayTextTemplate id;
  final String title;
  final String sample;
  final Color textColor;
  final Color backgroundColor;
  final Color strokeColor;
  final bool uppercase;
  final bool useGlow;
  final bool useSolidBox;
  final OverlayTextAnimation animation;

  const OverlayTextTemplateSpec({
    required this.id,
    required this.title,
    required this.sample,
    required this.textColor,
    required this.backgroundColor,
    required this.strokeColor,
    required this.uppercase,
    required this.useGlow,
    required this.useSolidBox,
    required this.animation,
  });
}

const List<OverlayTextTemplateSpec> kOverlayTextTemplateSpecs = [
  OverlayTextTemplateSpec(
    id: OverlayTextTemplate.defaultCaption,
    title: 'Default',
    sample: 'Simple caption',
    textColor: Colors.white,
    backgroundColor: Color(0xC0000000),
    strokeColor: Colors.black,
    uppercase: false,
    useGlow: false,
    useSolidBox: true,
    animation: OverlayTextAnimation.fadeIn,
  ),
  OverlayTextTemplateSpec(
    id: OverlayTextTemplate.hookBold,
    title: 'Hook Bold',
    sample: 'Have a question?',
    // Title card besar: hitam di atas kotak putih polos.
    textColor: Color(0xFF111111),
    backgroundColor: Color(0xFFFFFFFF),
    strokeColor: Color(0x00000000),
    uppercase: true,
    useGlow: false,
    useSolidBox: true,
    animation: OverlayTextAnimation.popIn,
  ),
  OverlayTextTemplateSpec(
    id: OverlayTextTemplate.cleanMinimal,
    title: 'Clean',
    sample: 'Clean design',
    textColor: Colors.white,
    backgroundColor: Color(0x00000000),
    strokeColor: Colors.black,
    uppercase: true,
    useGlow: false,
    useSolidBox: false,
    animation: OverlayTextAnimation.slideUp,
  ),
  OverlayTextTemplateSpec(
    id: OverlayTextTemplate.quoteCard,
    title: 'Quote Card',
    sample: 'Keep moving forward',
    textColor: Colors.white,
    backgroundColor: Color(0xCC101010),
    strokeColor: Colors.white,
    uppercase: false,
    useGlow: false,
    useSolidBox: true,
    animation: OverlayTextAnimation.fadeIn,
  ),
  OverlayTextTemplateSpec(
    id: OverlayTextTemplate.glowFocus,
    title: 'Glow',
    sample: 'Creative',
    textColor: Colors.white,
    backgroundColor: Color(0x00000000),
    strokeColor: Color(0xFF7CF2C4),
    uppercase: true,
    useGlow: true,
    useSolidBox: false,
    animation: OverlayTextAnimation.fadeIn,
  ),
  OverlayTextTemplateSpec(
    id: OverlayTextTemplate.lowerThird,
    title: 'Lower Third',
    sample: 'Breaking headline',
    textColor: Colors.white,
    backgroundColor: Color(0xFFD62828),
    strokeColor: Colors.white,
    uppercase: true,
    useGlow: false,
    useSolidBox: true,
    animation: OverlayTextAnimation.slideUp,
  ),
];

OverlayTextTemplateSpec overlayTextTemplateSpec(OverlayTextTemplate id) {
  return kOverlayTextTemplateSpecs.firstWhere(
    (item) => item.id == id,
    orElse: () => kOverlayTextTemplateSpecs.first,
  );
}

@immutable
class GamerLayoutConfig {
  final LayoutMode mode;
  final BackgroundFill backgroundFill;
  final bool autoFocusEnabled;
  final bool autoFocusMultiGridEnabled;
  final double faceX; // 0..1
  final double faceY; // 0..1
  final double faceW; // 0..1
  final double faceH; // 0..1
  final double faceScale;
  final double gameScale;
  final double gameOffsetX;
  final double gameOffsetY;
  final double splitFraction; // 0..1, tinggi area webcam
  final double v1Volume; // 0..1.5, volume video 1 (dual split)
  final double v2Volume; // 0..1.5, volume video 2 (dual split)
  /// Bias pan autofocus (−1…1). Negatif = geser wajah ke kanan frame.
  final double autoFocusBiasX;
  final AutoFaceFocusMode autoFaceFocusMode;

  /// Soft dark gradient di sisi frame (Podcast Side).
  final SideShadeConfig? sideShade;

  const GamerLayoutConfig({
    this.mode = LayoutMode.standard,
    this.backgroundFill = BackgroundFill.black,
    this.autoFocusEnabled = false,
    this.autoFocusMultiGridEnabled = false,
    this.faceX = 0.65,
    this.faceY = 0.65,
    this.faceW = 0.3,
    this.faceH = 0.3,
    this.faceScale = 1.0,
    this.gameScale = 1.0,
    this.gameOffsetX = 0.0,
    this.gameOffsetY = 0.0,
    this.splitFraction = 0.5,
    this.v1Volume = 1.0,
    this.v2Volume = 1.0,
    this.autoFocusBiasX = 0.0,
    this.autoFaceFocusMode = AutoFaceFocusMode.speakerAuto,
    this.sideShade,
  });

  GamerLayoutConfig copyWith({
    LayoutMode? mode,
    BackgroundFill? backgroundFill,
    bool? autoFocusEnabled,
    bool? autoFocusMultiGridEnabled,
    double? faceX,
    double? faceY,
    double? faceW,
    double? faceH,
    double? faceScale,
    double? gameScale,
    double? gameOffsetX,
    double? gameOffsetY,
    double? splitFraction,
    double? v1Volume,
    double? v2Volume,
    double? autoFocusBiasX,
    AutoFaceFocusMode? autoFaceFocusMode,
    Object? sideShade = _gamerNoChange,
  }) {
    return GamerLayoutConfig(
      mode: mode ?? this.mode,
      backgroundFill: backgroundFill ?? this.backgroundFill,
      autoFocusEnabled: autoFocusEnabled ?? this.autoFocusEnabled,
      autoFocusMultiGridEnabled:
          autoFocusMultiGridEnabled ?? this.autoFocusMultiGridEnabled,
      faceX: faceX ?? this.faceX,
      faceY: faceY ?? this.faceY,
      faceW: faceW ?? this.faceW,
      faceH: faceH ?? this.faceH,
      faceScale: faceScale ?? this.faceScale,
      gameScale: gameScale ?? this.gameScale,
      gameOffsetX: gameOffsetX ?? this.gameOffsetX,
      gameOffsetY: gameOffsetY ?? this.gameOffsetY,
      splitFraction: splitFraction ?? this.splitFraction,
      v1Volume: v1Volume ?? this.v1Volume,
      v2Volume: v2Volume ?? this.v2Volume,
      autoFocusBiasX: autoFocusBiasX ?? this.autoFocusBiasX,
      autoFaceFocusMode: autoFaceFocusMode ?? this.autoFaceFocusMode,
      sideShade: identical(sideShade, _gamerNoChange)
          ? this.sideShade
          : sideShade as SideShadeConfig?,
    );
  }
}

const Object _gamerNoChange = Object();

/// Template tata letak video di Klip utama (tanpa subtitle — subtitle dipilih terpisah).
enum ClipLayoutTemplate {
  none,
  portraitClean,
  portraitBlur,
  gamerLeft,
  gamerRight,
  podcastFocus,
  podcastSide,
  cinematic,

  /// Desktop `rounded_corner_video` — kartu rounded + caption Rounded Story terkunci.
  roundedCornerVideo,

  /// Desktop id `duet_column`. Bukan dual split atas-bawah.
  // ignore: constant_identifier_names
  duet_column,
  gridType,solarEcho,cobaltCut,
  midnightStory, raymondCut,
}

extension VideoPresetChoice on ClipLayoutTemplate {
  bool get isVideoPreset =>
      this == ClipLayoutTemplate.midnightStory || this == ClipLayoutTemplate.raymondCut;
}

extension DepthChoice on ClipLayoutTemplate {
 String? get depthAsset=>switch(this){
 ClipLayoutTemplate.gridType=>'grid',
 ClipLayoutTemplate.solarEcho=>'solar',
 ClipLayoutTemplate.cobaltCut=>'cobalt',
 _=>null,
 };
}

@immutable
class ClipLayoutTemplateSpec {
  final ClipLayoutTemplate id;
  final String label;
  final String description;
  final RatioOption ratio;
  final GamerLayoutConfig layout;

  /// Caption preset id yang dipaksa (Podcast Side = Side Glow).
  final String? lockedCaptionStyleId;
  final bool lockCaptionStyle;
  final bool preferAutoFaceFocus;
  final bool preferEmphasisZoom;

  const ClipLayoutTemplateSpec({
    required this.id,
    required this.label,
    required this.description,
    required this.ratio,
    required this.layout,
    this.lockedCaptionStyleId,
    this.lockCaptionStyle = false,
    this.preferAutoFaceFocus = false,
    this.preferEmphasisZoom = false,
  });
}

const kClipLayoutTemplateSpecs = <ClipLayoutTemplateSpec>[
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.none,
    label: 'Tanpa template',
    description: 'Layout default seperti sekarang',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(),
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.portraitClean,
    label: 'Portrait Clean',
    description: 'Background hitam',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(),
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.gridType,
    label: 'Grid Type',
    description: 'Grid dan kata penting mengikuti ucapan',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(),
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.solarEcho,
    label: 'Solar Echo',
    description: 'Cahaya dan angka saat momen penting',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(),
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.cobaltCut,
    label: 'Cobalt Cut',
    description: 'Poster bergerak mengikuti kata kunci',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(),
  ),

  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.portraitBlur,
    label: 'Portrait Blur',
    description: 'Background blur dari video',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(backgroundFill: BackgroundFill.blur),
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.gamerLeft,
    label: 'Gamer · Kiri',
    description: 'Gameplay penuh, facecam zoom kiri bawah',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(
      mode: LayoutMode.gamerSplit,
      splitFraction: 0.4,
      faceX: 0.9,
      faceY: -0.55,
      faceScale: 2.5,
      gameScale: 1.0,
    ),
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.gamerRight,
    label: 'Gamer · Kanan',
    description: 'Gameplay penuh, facecam zoom kanan bawah',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(
      mode: LayoutMode.gamerSplit,
      splitFraction: 0.4,
      faceX: -0.9,
      faceY: -0.55,
      faceScale: 2.5,
      gameScale: 1.0,
    ),
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.podcastFocus,
    label: 'Podcast Focus',
    description: 'Layout standar (subtitle tetap dipilih terpisah)',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(),
    preferEmphasisZoom: true,
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.podcastSide,
    label: 'Podcast Side',
    description: 'Wajah kanan, shadow + Side Glow kiri',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(
      // Desktop podcast_side: face kanan, shade kiri 42%/0.72.
      faceX: 0.38,
      faceY: -0.06,
      faceScale: 2.55,
      // Preview/standard pan pakai game* (tanda + = konten ke kanan).
      gameOffsetX: 0.38,
      gameOffsetY: -0.06,
      gameScale: 2.55,
      autoFocusEnabled: true,
      autoFocusBiasX: -0.42,
      sideShade: SideShadeConfig(
        side: SideShadeSide.left,
        widthFrac: 0.42,
        opacity: 0.72,
      ),
    ),
    lockedCaptionStyleId: 'side-glow',
    lockCaptionStyle: true,
    preferAutoFaceFocus: true,
    preferEmphasisZoom: false,
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.cinematic,
    label: 'Cinematic',
    description: 'Landscape 16:9',
    ratio: RatioOption.letterboxLandscape,
    layout: GamerLayoutConfig(),
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.roundedCornerVideo,
    label: 'Rounded Corner Video',
    description: 'Kotak rounded, autofocus, zoom per frasa dan subtitle editorial berpindah posisi',
    ratio: RatioOption.rounded,
    layout: GamerLayoutConfig(autoFocusEnabled: true),
    lockedCaptionStyleId: 'rounded-story',
    lockCaptionStyle: true,
    preferAutoFaceFocus: true,
  ),
  ClipLayoutTemplateSpec(
    id: ClipLayoutTemplate.duet_column,
    label: 'Kolom Duet',
    description: 'Dua video kiri–kanan setinggi frame, seam tengah, satu subtitle di bawah. Butuh Video 2.',
    ratio: RatioOption.portrait916,
    layout: GamerLayoutConfig(mode: LayoutMode.columnSplit, splitFraction: 0.5),
  ),
];

ClipLayoutTemplateSpec clipLayoutTemplateSpec(ClipLayoutTemplate id) {
  return kClipLayoutTemplateSpecs.firstWhere(
    (e) => e.id == id,
    orElse: () => kClipLayoutTemplateSpecs.first,
  );
}

@immutable
class SubtitlePresetSpec {
  final String id;
  final String title;
  final String note;
  final SubtitleStyle style;

  const SubtitlePresetSpec({
    required this.id,
    required this.title,
    required this.note,
    required this.style,
  });
}

String titleCaseWords(String input) {
  return input.splitMapJoin(
    RegExp(r'\S+'),
    onMatch: (m) {
      final w = m[0]!.toLowerCase();
      return w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}';
    },
    onNonMatch: (s) => s,
  );
}

String applySubtitleCase(String text, SubtitleCaseTransform transform) {
  return switch (transform) {
    SubtitleCaseTransform.none => text,
    SubtitleCaseTransform.upper => text.toUpperCase(),
    SubtitleCaseTransform.lower => text.toLowerCase(),
    SubtitleCaseTransform.title => titleCaseWords(text),
  };
}

double subtitleOffsetForPreset(SubtitlePositionPreset preset) {
  return switch (preset) {
    SubtitlePositionPreset.bottomSafe => normalizeSubtitleOffset(0.90),
    SubtitlePositionPreset.liftedHook => normalizeSubtitleOffset(0.82),
    SubtitlePositionPreset.centerPunch => normalizeSubtitleOffset(0.74),
  };
}

String subtitleFontLabel(SubtitleFontKey key) {
  return switch (key) {
    SubtitleFontKey.leagueSpartan => 'League Spartan',
    SubtitleFontKey.anton => 'Anton',
    SubtitleFontKey.archivoBlack => 'Archivo Black',
    SubtitleFontKey.montserrat => 'Montserrat',
    SubtitleFontKey.montserratItalic => 'Montserrat Italic',
    SubtitleFontKey.arial => 'Arial',
  };
}

String subtitlePositionLabel(SubtitlePositionPreset preset) {
  return switch (preset) {
    SubtitlePositionPreset.bottomSafe => 'Bottom Safe',
    SubtitlePositionPreset.liftedHook => 'Lifted Hook',
    SubtitlePositionPreset.centerPunch => 'Center Punch',
  };
}

String subtitleCaptionStyleLabel(SubtitleCaptionStyle style) {
  return switch (style) {
    SubtitleCaptionStyle.basic => 'Basic',
    SubtitleCaptionStyle.wordTilt => 'Word Tilt',
    SubtitleCaptionStyle.fillFlash => 'Fill Flash',
    SubtitleCaptionStyle.karaokeSweep => 'Karaoke Sweep',
    SubtitleCaptionStyle.punchWord => 'Punch Word',
    SubtitleCaptionStyle.punchReveal => 'Punch Reveal',
    SubtitleCaptionStyle.borderPop => 'Border Pop',
    SubtitleCaptionStyle.borderReveal => 'Border Reveal',
    SubtitleCaptionStyle.dualTone => 'Dual Tone',
    SubtitleCaptionStyle.opusBeat => 'Opus Beat',
    SubtitleCaptionStyle.serifHaloStack => 'Side Glow',
    SubtitleCaptionStyle.typewriterWipe => 'Typewriter Wipe',
    SubtitleCaptionStyle.inkUnderline => 'Ink Underline',
    SubtitleCaptionStyle.markerPaint => 'Marker Paint',
    SubtitleCaptionStyle.hopBounce => 'Hop Bounce',
    SubtitleCaptionStyle.appleMix => 'Kinetic Mix',
    SubtitleCaptionStyle.roundedStory => 'Rounded Story',
  };
}

String groqPromptModeLabel(GroqPromptMode mode) {
  return switch (mode) {
    GroqPromptMode.balanced => 'Balanced',
    GroqPromptMode.viral => 'Viral',
    GroqPromptMode.deepContext => 'Deep Context',
    GroqPromptMode.recap => 'Recap',
  };
}

String transcriptSourceLanguageLabel(TranscriptSourceLanguage lang) {
  return switch (lang) {
    TranscriptSourceLanguage.auto => 'Auto',
    TranscriptSourceLanguage.id => 'Indonesia',
    TranscriptSourceLanguage.en => 'English',
    TranscriptSourceLanguage.zh => '中文',
    TranscriptSourceLanguage.ar => 'Arabic',
    TranscriptSourceLanguage.ja => '日本語',
    TranscriptSourceLanguage.ko => '한국어',
  };
}

String transcriptSourceLanguageCode(TranscriptSourceLanguage lang) {
  return switch (lang) {
    TranscriptSourceLanguage.auto => '',
    TranscriptSourceLanguage.id => 'id',
    TranscriptSourceLanguage.en => 'en',
    TranscriptSourceLanguage.zh => 'zh',
    TranscriptSourceLanguage.ar => 'ar',
    TranscriptSourceLanguage.ja => 'ja',
    TranscriptSourceLanguage.ko => 'ko',
  };
}

String clipTitleTemplateLabel(ClipTitleTemplateId id) {
  return switch (id) {
    ClipTitleTemplateId.whiteCard => 'Putih',
    ClipTitleTemplateId.highlighter => 'Stabilo',
    ClipTitleTemplateId.stroke => 'Outline',
    ClipTitleTemplateId.blackCard => 'Hitam',
    ClipTitleTemplateId.keywordPop => 'Keyword',
    ClipTitleTemplateId.stampSlam => 'Stamp Slam',
    ClipTitleTemplateId.ketik => 'Ketik',
    ClipTitleTemplateId.glitch => 'Glitch',
  };
}

@immutable
class WatermarkPresetSpec {
  final String id;
  final String label;
  final double logoX;
  final double logoY;
  final double logoW;
  final double textX;
  final double textY;

  const WatermarkPresetSpec({
    required this.id,
    required this.label,
    required this.logoX,
    required this.logoY,
    required this.logoW,
    required this.textX,
    required this.textY,
  });
}

const kWatermarkPresets = <WatermarkPresetSpec>[
  WatermarkPresetSpec(
    id: 'brand-corner',
    label: 'Brand Corner',
    logoX: 0.78,
    logoY: 0.06,
    logoW: 0.18,
    textX: 0.50,
    textY: 0.90,
  ),
  WatermarkPresetSpec(
    id: 'creator-stack',
    label: 'Creator Stack',
    logoX: 0.06,
    logoY: 0.06,
    logoW: 0.16,
    textX: 0.18,
    textY: 0.86,
  ),
  WatermarkPresetSpec(
    id: 'clean-footer',
    label: 'Clean Footer',
    logoX: 0.74,
    logoY: 0.86,
    logoW: 0.14,
    textX: 0.50,
    textY: 0.93,
  ),
];

String autoClipEngineLabel(AutoClipEngine engine) {
  return switch (engine) {
    AutoClipEngine.classic => 'Classic',
    AutoClipEngine.anythingLite => 'Anything Lite',
  };
}

const List<SubtitlePresetSpec> kSubtitlePresetSpecs = [
  SubtitlePresetSpec(
    id: 'clean-creator',
    title: 'Clean Creator',
    note: 'Minimal, clean, edukatif',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.leagueSpartan,
      fontSize: 52,
      textColor: Colors.white,
      backgroundColor: Color(0xFF111111),
      activeTextColor: Colors.white,
      activeBackgroundColor: Color(0xFF111111),
      captionStyle: SubtitleCaptionStyle.basic,
      caseTransform: SubtitleCaseTransform.none,
      verticalOffset: 0.90,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'tiktok-pop',
    title: 'TikTok Pop',
    note: 'Punch word cepat dan agresif',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.anton,
      fontSize: 54,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Color(0xFFFFD84D),
      activeBackgroundColor: Color(0xFFFFD84D),
      captionStyle: SubtitleCaptionStyle.punchWord,
      caseTransform: SubtitleCaseTransform.upper,
      verticalOffset: 0.90,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'tiktok-pop-reveal',
    title: 'TikTok Reveal',
    note: 'Kata aktif muncul satu per satu',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.anton,
      fontSize: 54,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Color(0xFFFFD84D),
      activeBackgroundColor: Color(0xFFFFD84D),
      captionStyle: SubtitleCaptionStyle.punchReveal,
      caseTransform: SubtitleCaseTransform.upper,
      verticalOffset: 0.90,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'karaoke-flare',
    title: 'Karaoke Flare',
    note: 'Highlight berjalan ala short-form',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.archivoBlack,
      fontSize: 56,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Color(0xFF72F5FF),
      activeBackgroundColor: Color(0xFF72F5FF),
      captionStyle: SubtitleCaptionStyle.karaokeSweep,
      caseTransform: SubtitleCaseTransform.upper,
      verticalOffset: 0.90,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'neon-focus',
    title: 'Neon Focus',
    note: 'Keyword boxed highlight',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.liftedHook,
      fontKey: SubtitleFontKey.archivoBlack,
      fontSize: 54,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Color(0xFF111111),
      activeBackgroundColor: Color(0xFF9CFF57),
      captionStyle: SubtitleCaptionStyle.borderPop,
      caseTransform: SubtitleCaseTransform.upper,
      verticalOffset: 0.82,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'neon-focus-reveal',
    title: 'Neon Reveal',
    note: 'Border box muncul bertahap',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.liftedHook,
      fontKey: SubtitleFontKey.archivoBlack,
      fontSize: 54,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Color(0xFF111111),
      activeBackgroundColor: Color(0xFF9CFF57),
      captionStyle: SubtitleCaptionStyle.borderReveal,
      caseTransform: SubtitleCaseTransform.upper,
      verticalOffset: 0.82,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'opus-story',
    title: 'Opus Story',
    note: 'Story-led dan premium',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.liftedHook,
      fontKey: SubtitleFontKey.leagueSpartan,
      fontSize: 56,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Colors.white,
      activeBackgroundColor: Color(0xFFFF4FD8),
      captionStyle: SubtitleCaptionStyle.opusBeat,
      caseTransform: SubtitleCaseTransform.title,
      verticalOffset: 0.82,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'word-drift',
    title: 'Word Drift',
    note: 'Kata miring bergeser lembut',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.archivoBlack,
      fontSize: 52,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Color(0xFF111111),
      activeBackgroundColor: Color(0xFFFFE566),
      captionStyle: SubtitleCaptionStyle.wordTilt,
      caseTransform: SubtitleCaseTransform.upper,
      verticalOffset: 0.88,
      subtitleOffsetMs: 60,
    ),
  ),
  SubtitlePresetSpec(
    id: 'halo-glow',
    title: 'Halo Glow',
    note: '1 baris, soft glow putih',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.liftedHook,
      fontKey: SubtitleFontKey.montserrat,
      fontSize: 54,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Colors.white,
      activeBackgroundColor: Colors.white,
      captionStyle: SubtitleCaptionStyle.dualTone,
      caseTransform: SubtitleCaseTransform.upper,
      verticalOffset: 0.82,
      subtitleOffsetMs: 60,
    ),
  ),
  SubtitlePresetSpec(
    id: 'blaze',
    title: 'Blaze',
    note: 'Fill flash agresif',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.anton,
      fontSize: 56,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Color(0xFFFF5A3D),
      activeBackgroundColor: Color(0xFFFF5A3D),
      captionStyle: SubtitleCaptionStyle.fillFlash,
      caseTransform: SubtitleCaseTransform.upper,
      verticalOffset: 0.90,
      subtitleOffsetMs: 60,
    ),
  ),
  SubtitlePresetSpec(
    id: 'side-glow',
    title: 'Side Glow',
    note: 'Subtitle kiri reveal stay (Podcast Side)',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.centerPunch,
      fontKey: SubtitleFontKey.montserratItalic,
      fontSize: 68,
      textColor: Colors.white,
      backgroundColor: Color(0x00000000),
      activeTextColor: Colors.white,
      activeBackgroundColor: Color(0x00000000),
      captionStyle: SubtitleCaptionStyle.serifHaloStack,
      caseTransform: SubtitleCaseTransform.lower,
      verticalOffset: 0.48,
      subtitleOffsetMs: 60,
    ),
  ),
  SubtitlePresetSpec(
    id: 'typewriter-wipe',
    title: 'Typewriter Wipe',
    note: 'Karakter muncul, caret mengikuti',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.montserrat,
      fontSize: 52,
      textColor: Colors.white,
      backgroundColor: Color(0xFF101010),
      activeTextColor: Colors.white,
      activeBackgroundColor: Color(0xFF101010),
      captionStyle: SubtitleCaptionStyle.typewriterWipe,
      caseTransform: SubtitleCaseTransform.none,
      verticalOffset: 0.90,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'ink-underline',
    title: 'Ink Underline',
    note: 'Garis teal tumbuh di bawah kata aktif',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.montserrat,
      fontSize: 52,
      textColor: Colors.white,
      backgroundColor: Color(0x00000000),
      activeTextColor: Colors.white,
      activeBackgroundColor: Color(0xFF2EE0C6),
      captionStyle: SubtitleCaptionStyle.inkUnderline,
      caseTransform: SubtitleCaseTransform.none,
      verticalOffset: 0.90,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'marker-paint',
    title: 'Marker Paint',
    note: 'Highlighter di bagian bawah huruf',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.montserrat,
      fontSize: 52,
      textColor: Colors.white,
      backgroundColor: Color(0x00000000),
      activeTextColor: Colors.white,
      activeBackgroundColor: Color(0xFFFFE566),
      captionStyle: SubtitleCaptionStyle.markerPaint,
      caseTransform: SubtitleCaseTransform.none,
      verticalOffset: 0.90,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'hop-bounce',
    title: 'Hop Bounce',
    note: 'Kata aktif melompat, landing squash',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.bottomSafe,
      fontKey: SubtitleFontKey.anton,
      fontSize: 54,
      textColor: Colors.white,
      backgroundColor: Color(0x00000000),
      activeTextColor: Colors.white,
      activeBackgroundColor: Color(0x00000000),
      captionStyle: SubtitleCaptionStyle.hopBounce,
      caseTransform: SubtitleCaseTransform.upper,
      verticalOffset: 0.90,
      subtitleOffsetMs: 120,
    ),
  ),
  SubtitlePresetSpec(
    id: 'kinetic-mix',
    title: 'Kinetic Mix',
    note: 'Layout kinetic campur per frasa (grid di beat tengah)',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.centerPunch,
      fontKey: SubtitleFontKey.montserrat,
      fontSize: 52,
      textColor: Colors.white,
      backgroundColor: Color(0x00000000),
      activeTextColor: Colors.white,
      activeBackgroundColor: Color(0x00000000),
      captionStyle: SubtitleCaptionStyle.appleMix,
      caseTransform: SubtitleCaseTransform.none,
      verticalOffset: 0.66,
      subtitleOffsetMs: 0,
    ),
  ),
  SubtitlePresetSpec(
    id: 'rounded-story',
    title: 'Rounded Story',
    note: 'Kartu rounded + zoom kamera, huruf muncul satu-satu',
    style: SubtitleStyle(
      positionPreset: SubtitlePositionPreset.centerPunch,
      fontKey: SubtitleFontKey.montserrat,
      fontSize: 52,
      textColor: Colors.white,
      backgroundColor: Color(0x00000000),
      activeTextColor: Colors.white,
      activeBackgroundColor: Color(0x00000000),
      captionStyle: SubtitleCaptionStyle.roundedStory,
      caseTransform: SubtitleCaseTransform.none,
      // Desktop template `rounded_corner_video`: 0.81 / 120ms.
      verticalOffset: 0.81,
      subtitleOffsetMs: 120,
    ),
  ),
];

SubtitlePresetSpec subtitlePresetById(String? id) {
  return kSubtitlePresetSpecs.firstWhere(
    (item) => item.id == id,
    orElse: () => kSubtitlePresetSpecs.first,
  );
}

enum RenderStatus { queued, processing, done, failed }

@immutable
class RenderJob {
  final String id;
  final String label;
  final int segmentIndex;
  final RenderStatus status;
  final double progress;
  final String? errorMessage;
  final String? outputPath;
  final String? previewPath;
  final String? debugInfo;

  /// Snapshot editable short setelah render (`ClipDraft.draftId`).
  final String? draftId;

  const RenderJob({
    required this.id,
    required this.label,
    required this.segmentIndex,
    this.status = RenderStatus.queued,
    this.progress = 0,
    this.errorMessage,
    this.outputPath,
    this.previewPath,
    this.debugInfo,
    this.draftId,
  });

  RenderJob copyWith({
    RenderStatus? status,
    double? progress,
    String? errorMessage,
    String? outputPath,
    String? previewPath,
    String? debugInfo,
    Object? draftId = _renderJobNoChange,
  }) {
    return RenderJob(
      id: id,
      label: label,
      segmentIndex: segmentIndex,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      errorMessage: errorMessage ?? this.errorMessage,
      outputPath: outputPath ?? this.outputPath,
      previewPath: previewPath ?? this.previewPath,
      debugInfo: debugInfo ?? this.debugInfo,
      draftId: identical(draftId, _renderJobNoChange)
          ? this.draftId
          : draftId as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'label': label,
      'segmentIndex': segmentIndex,
      'status': status.name,
      'progress': progress,
      'errorMessage': errorMessage,
      'outputPath': outputPath,
      'previewPath': previewPath,
      'debugInfo': debugInfo,
      'draftId': draftId,
    };
  }

  factory RenderJob.fromJson(Map<String, dynamic> json) {
    RenderStatus parseStatus(String? raw) {
      return RenderStatus.values.firstWhere(
        (s) => s.name == raw,
        orElse: () => RenderStatus.queued,
      );
    }

    return RenderJob(
      id: (json['id'] ?? '') as String? ?? '',
      label: (json['label'] ?? '') as String? ?? '',
      segmentIndex: (json['segmentIndex'] as num?)?.toInt() ?? 0,
      status: parseStatus(json['status'] as String?),
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      errorMessage: json['errorMessage'] as String?,
      outputPath: json['outputPath'] as String?,
      previewPath: json['previewPath'] as String?,
      debugInfo: json['debugInfo'] as String?,
      draftId: json['draftId'] as String?,
    );
  }
}

const Object _renderJobNoChange = Object();
