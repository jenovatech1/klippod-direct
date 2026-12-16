import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/clip_models.dart';
import 'stamp_slam.dart';
import 'title_hook_motion.dart';

/// Port desktop `src/lib/project-defaults.ts`.
///
/// Field & arti sama dengan desktop. Perbedaan platform:
/// - `watermark.logoPath` (path file lokal) menggantikan `logoDataUrl`.
/// - offset watermark tetap -1..1 (pusat); dikonversi ke 0..1 top-left saat apply.
/// - `captionPresetId` memakai id desktop; dipetakan ke preset Android lewat
///   [androidSubtitlePresetId].

enum ProjectDefaultsAspect {
  portrait916('9:16'),
  square11('1:1'),
  landscape169('16:9'),
  portrait45('4:5'),
  original('original'),
  rounded('rounded');

  final String id;
  const ProjectDefaultsAspect(this.id);

  static ProjectDefaultsAspect? tryParse(Object? raw) {
    for (final v in values) {
      if (v.id == raw) return v;
    }
    return null;
  }

  RatioOption get ratio => switch (this) {
    ProjectDefaultsAspect.portrait916 => RatioOption.portrait916,
    ProjectDefaultsAspect.square11 => RatioOption.square11,
    ProjectDefaultsAspect.landscape169 => RatioOption.letterboxLandscape,
    ProjectDefaultsAspect.portrait45 => RatioOption.portrait45,
    ProjectDefaultsAspect.original => RatioOption.original,
    ProjectDefaultsAspect.rounded => RatioOption.rounded,
  };

  static ProjectDefaultsAspect fromRatio(RatioOption r) => switch (r) {
    RatioOption.portrait916 => ProjectDefaultsAspect.portrait916,
    RatioOption.square11 => ProjectDefaultsAspect.square11,
    RatioOption.letterboxLandscape => ProjectDefaultsAspect.landscape169,
    RatioOption.portrait45 => ProjectDefaultsAspect.portrait45,
    RatioOption.original => ProjectDefaultsAspect.original,
    RatioOption.rounded => ProjectDefaultsAspect.rounded,
  };

  String get label => switch (this) {
    ProjectDefaultsAspect.rounded => 'Rounded Corner (9:16)',
    ProjectDefaultsAspect.portrait916 => '9:16 Portrait',
    ProjectDefaultsAspect.square11 => '1:1 Square',
    ProjectDefaultsAspect.portrait45 => '4:5',
    ProjectDefaultsAspect.landscape169 => '16:9 Landscape',
    ProjectDefaultsAspect.original => 'Original size',
  };

  /// Rasio preview (lebar / tinggi), sama dengan desktop `previewAspect`.
  double get previewAspect => switch (this) {
    ProjectDefaultsAspect.landscape169 => 16 / 9,
    ProjectDefaultsAspect.square11 => 1,
    ProjectDefaultsAspect.portrait45 => 4 / 5,
    _ => 9 / 16,
  };
}

/// Urutan tampil sama dengan desktop `ASPECT_OPTIONS`.
const List<ProjectDefaultsAspect> kProjectDefaultsAspectOrder = [
  ProjectDefaultsAspect.rounded,
  ProjectDefaultsAspect.portrait916,
  ProjectDefaultsAspect.square11,
  ProjectDefaultsAspect.portrait45,
  ProjectDefaultsAspect.landscape169,
  ProjectDefaultsAspect.original,
];

enum ProjectDefaultsBgFill { black, blur }

enum ProjectDefaultsTitleDuration { intro, full }

enum ProjectDefaultsRenderQuality {
  lite,
  high,
  highest;

  /// Desktop `high` = "Std" = Android [RenderQuality.standard].
  RenderQuality get quality => switch (this) {
    ProjectDefaultsRenderQuality.lite => RenderQuality.lite,
    ProjectDefaultsRenderQuality.high => RenderQuality.standard,
    ProjectDefaultsRenderQuality.highest => RenderQuality.high,
  };

  static ProjectDefaultsRenderQuality fromQuality(RenderQuality q) =>
      switch (q) {
        RenderQuality.lite => ProjectDefaultsRenderQuality.lite,
        RenderQuality.standard => ProjectDefaultsRenderQuality.high,
        RenderQuality.high => ProjectDefaultsRenderQuality.highest,
      };

  String get label => switch (this) {
    ProjectDefaultsRenderQuality.lite => 'Lite',
    ProjectDefaultsRenderQuality.high => 'Std',
    ProjectDefaultsRenderQuality.highest => 'Highest',
  };
}

// ── Subtitle tuning (desktop subtitle-tuning.ts) ──────────────────────────
const int kSubtitleMarginMin = 10;
const int kSubtitleMarginMax = 260;
const int kSubtitleFontScaleMin = 60;
const int kSubtitleFontScaleMax = 140;
const int kDefaultSubtitleMarginRaw = 50;
const int kDefaultSubtitleFontScale = 100;

int clampSubtitleMargin(num v) =>
    v.round().clamp(kSubtitleMarginMin, kSubtitleMarginMax);

int clampSubtitleFontScale(num v) =>
    v.round().clamp(kSubtitleFontScaleMin, kSubtitleFontScaleMax);

const List<({String id, String label, int marginRaw})>
kSubtitlePositionPresets = [
  (id: 'bottom-safe', label: 'Bawah', marginRaw: 50),
  (id: 'lifted-hook', label: 'Naik sedikit', marginRaw: 92),
  (id: 'center-punch', label: 'Tengah', marginRaw: 145),
  (id: 'high', label: 'Atas', marginRaw: 220),
];

String marginPositionLabel(int marginRaw) {
  final v = clampSubtitleMargin(marginRaw);
  if (v <= 65) return 'Bawah';
  if (v <= 110) return 'Agak naik';
  if (v <= 175) return 'Tengah';
  return 'Atas';
}

const double _kPlayResY = 1920; // 9:16 / original

/// marginRaw desktop (10..260, makin besar makin ke atas) → pusat subtitle
/// Android (0..1 dari atas). Mirror `marginPositionPct` desktop.
double subtitleMarginToOffset(int marginRaw) {
  final margin = clampSubtitleMargin(marginRaw);
  final tNorm =
      (margin - kSubtitleMarginMin) / (kSubtitleMarginMax - kSubtitleMarginMin);
  final boxH = math.max(24.0, math.min(_kPlayResY * 0.1, 72.0));
  final fromBottom = tNorm * (_kPlayResY - boxH);
  final fontApprox = math.min(72.0, _kPlayResY * 0.04);
  final centerFromTop = _kPlayResY - fromBottom - fontApprox * 0.5;
  final pct = math.max(6.0, math.min(94.0, (centerFromTop / _kPlayResY) * 100));
  return normalizeSubtitleOffset(pct / 100);
}

/// Kebalikan [subtitleMarginToOffset] (`verticalOffsetToMarginRaw` desktop).
int subtitleOffsetToMargin(double offset) {
  final y = offset.clamp(0.0, 1.0);
  final fontApprox = math.min(72.0, _kPlayResY * 0.04);
  final boxH = math.max(24.0, math.min(_kPlayResY * 0.1, 72.0));
  final fromBottom = _kPlayResY - y * _kPlayResY - fontApprox * 0.5;
  final tNorm = (fromBottom / (_kPlayResY - boxH)).clamp(0.0, 1.0);
  return clampSubtitleMargin(
    kSubtitleMarginMin + tNorm * (kSubtitleMarginMax - kSubtitleMarginMin),
  );
}

// ── Caption preset mapping (desktop id ↔ Android preset id) ──────────────
const String kNoSubtitlePresetId = 'no-subtitle';

/// Urutan & id desktop `CLIP_SUBTITLE_STYLE_PRESETS`.
const List<String> kDesktopCaptionPresetIds = [
  'clean-creator',
  'tiktok-pop',
  'tiktok-pop-reveal',
  'karaoke-flare',
  'neon-focus',
  'neon-focus-reveal',
  'opus-story',
  'word-drift',
  'glow-line',
  'serif-halo-stack',
  'blaze',
  'apple-mix',
  'marker-paint',
  'rounded-story',
  'typewriter-wipe',
  'ink-underline',
  kNoSubtitlePresetId,
];

const Map<String, String> _desktopToAndroidPreset = {
  'glow-line': 'halo-glow',
  'serif-halo-stack': 'side-glow',
  'apple-mix': 'kinetic-mix',
};

/// null untuk `no-subtitle`.
String? androidSubtitlePresetId(String desktopId) {
  if (desktopId == kNoSubtitlePresetId) return null;
  return _desktopToAndroidPreset[desktopId] ?? desktopId;
}

String desktopCaptionPresetIdFor(String androidId) {
  for (final e in _desktopToAndroidPreset.entries) {
    if (e.value == androidId) return e.key;
  }
  return androidId;
}

String captionPresetLabel(String desktopId) {
  if (desktopId == kNoSubtitlePresetId) return 'Tanpa subtitle';
  final id = androidSubtitlePresetId(desktopId)!;
  return subtitlePresetById(id).title;
}

String captionPresetNote(String desktopId) {
  if (desktopId == kNoSubtitlePresetId) return 'Tidak ada subtitle';
  final id = androidSubtitlePresetId(desktopId)!;
  return subtitlePresetById(id).note;
}

// ── Title card ────────────────────────────────────────────────────────────
const List<ClipTitleTemplateId> kClipTitleTemplateOrder =
    ClipTitleTemplateId.values;

/// Id desktop (`white-card`, `black-card`, …).
String clipTitleIdToDesktop(ClipTitleTemplateId id) => switch (id) {
  ClipTitleTemplateId.whiteCard => 'white-card',
  ClipTitleTemplateId.highlighter => 'highlighter',
  ClipTitleTemplateId.stroke => 'stroke',
  ClipTitleTemplateId.blackCard => 'black-card',
  ClipTitleTemplateId.keywordPop => 'keyword-pop',
  ClipTitleTemplateId.stampSlam => StampSlam.desktopId,
  ClipTitleTemplateId.ketik => TitleKetik.desktopId,
  ClipTitleTemplateId.glitch => TitleGlitch.desktopId,
};

ClipTitleTemplateId clipTitleIdFromDesktop(Object? raw) => switch (raw) {
  'highlighter' => ClipTitleTemplateId.highlighter,
  'stroke' => ClipTitleTemplateId.stroke,
  'black-card' => ClipTitleTemplateId.blackCard,
  'keyword-pop' => ClipTitleTemplateId.keywordPop,
  'stamp-slam' => ClipTitleTemplateId.stampSlam,
  'ketik' => ClipTitleTemplateId.ketik,
  'glitch' => ClipTitleTemplateId.glitch,
  _ => ClipTitleTemplateId.whiteCard,
};

String clipTitleLabel(ClipTitleTemplateId id) => switch (id) {
  ClipTitleTemplateId.whiteCard => 'White card',
  ClipTitleTemplateId.highlighter => 'Highlighter',
  ClipTitleTemplateId.stroke => 'Stroke',
  ClipTitleTemplateId.blackCard => 'Black card',
  ClipTitleTemplateId.keywordPop => 'Keyword pop',
  ClipTitleTemplateId.stampSlam => 'Stamp Slam',
  ClipTitleTemplateId.ketik => 'Ketik',
  ClipTitleTemplateId.glitch => 'Glitch',
};

/// `layoutTitleCard` desktop: yCenter = 0.5H + offsetY * 0.42H.
double titleOffsetYToPosY(double offsetY) =>
    (0.5 + offsetY * 0.42).clamp(0.04, 0.96);

double titlePosYToOffsetY(double posY) =>
    ((posY - 0.5) / 0.42).clamp(-0.95, 0.95);

// ── Watermark ─────────────────────────────────────────────────────────────
const String kDefaultWmTextColor = '#FFFFFF';
const List<String> kWmTextColorPresets = [
  '#ffffff',
  '#111111',
  '#00d4b8',
  '#ffe500',
  '#ff4d6d',
  '#60a5fa',
];

String normalizeWmTextColor(Object? value) {
  final raw = (value ?? '').toString().trim();
  final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(raw);
  return m != null ? '#${m.group(1)!.toUpperCase()}' : kDefaultWmTextColor;
}

Color wmColorFromHex(String hex) {
  final n = int.parse(normalizeWmTextColor(hex).substring(1), radix: 16);
  return Color(0xFF000000 | n);
}

bool wmTextColorIsLight(String hex) {
  final n = int.parse(normalizeWmTextColor(hex).substring(1), radix: 16);
  final r = (n >> 16) & 255;
  final g = (n >> 8) & 255;
  final b = n & 255;
  return 0.299 * r + 0.587 * g + 0.114 * b >= 155;
}

int normalizeBackgroundBlur(Object? v) {
  final n = (v is num) ? v.toDouble() : double.tryParse('$v');
  if (n == null || n.isNaN) return 50;
  return n.round().clamp(0, 100);
}

/// Offset pusat -1..1 (desktop).
@immutable
class WmOffset {
  final double x;
  final double y;
  const WmOffset(this.x, this.y);

  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  static WmOffset fromJson(Object? raw, WmOffset fallback) {
    if (raw is Map) {
      final x = (raw['x'] as num?)?.toDouble();
      final y = (raw['y'] as num?)?.toDouble();
      if (x != null && y != null) {
        return WmOffset(x.clamp(-1.0, 1.0), y.clamp(-1.0, 1.0));
      }
    }
    return fallback;
  }

  /// Pusat 0..1 dari kiri-atas.
  Offset get center01 => Offset((x + 1) / 2, (y + 1) / 2);

  static WmOffset fromCenter01(double cx, double cy) =>
      WmOffset((cx * 2 - 1).clamp(-1.0, 1.0), (cy * 2 - 1).clamp(-1.0, 1.0));
}

@immutable
class ProjectDefaultsWatermark {
  /// Path file logo lokal (desktop: `logoDataUrl`).
  final String? logoPath;
  final double logoScale;
  final double logoOpacity;
  final WmOffset logoOffset;
  final String text;
  final double textScale;
  final double textOpacity;
  final WmOffset textOffset;
  final String textColor;

  const ProjectDefaultsWatermark({
    this.logoPath,
    this.logoScale = 0.18,
    this.logoOpacity = 0.9,
    this.logoOffset = const WmOffset(0.72, -0.72),
    this.text = '',
    this.textScale = 1,
    this.textOpacity = 0.95,
    this.textOffset = const WmOffset(0, 0.76),
    this.textColor = kDefaultWmTextColor,
  });

  bool get hasLogo => logoPath != null && logoPath!.isNotEmpty;
  bool get hasText => text.trim().isNotEmpty;
  bool get isActive => hasLogo || hasText;

  ProjectDefaultsWatermark copyWith({
    Object? logoPath = _noChange,
    double? logoScale,
    double? logoOpacity,
    WmOffset? logoOffset,
    String? text,
    double? textScale,
    double? textOpacity,
    WmOffset? textOffset,
    String? textColor,
  }) {
    return ProjectDefaultsWatermark(
      logoPath: identical(logoPath, _noChange)
          ? this.logoPath
          : logoPath as String?,
      logoScale: logoScale ?? this.logoScale,
      logoOpacity: logoOpacity ?? this.logoOpacity,
      logoOffset: logoOffset ?? this.logoOffset,
      text: text ?? this.text,
      textScale: textScale ?? this.textScale,
      textOpacity: textOpacity ?? this.textOpacity,
      textOffset: textOffset ?? this.textOffset,
      textColor: textColor ?? this.textColor,
    );
  }

  Map<String, dynamic> toJson() => {
    'logoPath': logoPath,
    'logoScale': logoScale,
    'logoOpacity': logoOpacity,
    'logoOffset': logoOffset.toJson(),
    'text': text,
    'textScale': textScale,
    'textOpacity': textOpacity,
    'textOffset': textOffset.toJson(),
    'textColor': normalizeWmTextColor(textColor),
  };

  factory ProjectDefaultsWatermark.fromJson(Object? raw) {
    const base = ProjectDefaultsWatermark();
    if (raw is! Map) return base;
    final logo = raw['logoPath'];
    return ProjectDefaultsWatermark(
      logoPath: logo is String && logo.isNotEmpty ? logo : null,
      logoScale: ((raw['logoScale'] as num?)?.toDouble() ?? base.logoScale)
          .clamp(0.05, 1.0),
      logoOpacity:
          ((raw['logoOpacity'] as num?)?.toDouble() ?? base.logoOpacity).clamp(
            0.0,
            1.0,
          ),
      logoOffset: WmOffset.fromJson(raw['logoOffset'], base.logoOffset),
      text: raw['text'] is String ? raw['text'] as String : base.text,
      textScale: ((raw['textScale'] as num?)?.toDouble() ?? base.textScale)
          .clamp(0.5, 3.0),
      textOpacity:
          ((raw['textOpacity'] as num?)?.toDouble() ?? base.textOpacity).clamp(
            0.1,
            1.0,
          ),
      textOffset: WmOffset.fromJson(raw['textOffset'], base.textOffset),
      textColor: normalizeWmTextColor(raw['textColor']),
    );
  }
}

const Object _noChange = Object();

@immutable
class ProjectDefaults {
  final ProjectDefaultsAspect aspectRatio;
  final ProjectDefaultsBgFill bgFill;
  final int backgroundBlur;
  final String captionPresetId;
  final int subtitleMarginRaw;
  final int subtitleFontScale;
  final bool showClipTitle;
  final ClipTitleTemplateId clipTitleStyleId;

  /// -1 atas … 1 bawah. Default atas ~-0.72.
  final double titleOffsetY;
  /// Adaptive: geser judul menjauh dari wajah saat face track ada.
  final bool titleFaceAvoid;
  final ProjectDefaultsTitleDuration titleDurationMode;
  final bool autoFaceFocus;
  final bool emphasisZoom;
  final bool trimSilence;
  final bool brollInsert;
  final bool stickerInsert;
  final bool sfxEnabled;
  final bool packVisualInsert;
  final ProjectDefaultsRenderQuality renderQuality;
  final ProjectDefaultsWatermark watermark;

  const ProjectDefaults({
    this.aspectRatio = ProjectDefaultsAspect.portrait916,
    this.bgFill = ProjectDefaultsBgFill.black,
    this.backgroundBlur = 50,
    this.captionPresetId = 'karaoke-flare',
    this.subtitleMarginRaw = kDefaultSubtitleMarginRaw,
    this.subtitleFontScale = kDefaultSubtitleFontScale,
    this.showClipTitle = false,
    this.clipTitleStyleId = ClipTitleTemplateId.whiteCard,
    this.titleOffsetY = -0.72,
    this.titleFaceAvoid = false,
    this.titleDurationMode = ProjectDefaultsTitleDuration.intro,
    this.autoFaceFocus = false,
    this.emphasisZoom = false,
    this.trimSilence = false,
    this.brollInsert = false,
    this.stickerInsert = false,
    this.sfxEnabled = false,
    this.packVisualInsert = false,
    this.renderQuality = ProjectDefaultsRenderQuality.high,
    this.watermark = const ProjectDefaultsWatermark(),
  });

  ProjectDefaults copyWith({
    ProjectDefaultsAspect? aspectRatio,
    ProjectDefaultsBgFill? bgFill,
    int? backgroundBlur,
    String? captionPresetId,
    int? subtitleMarginRaw,
    int? subtitleFontScale,
    bool? showClipTitle,
    ClipTitleTemplateId? clipTitleStyleId,
    double? titleOffsetY,
    bool? titleFaceAvoid,
    ProjectDefaultsTitleDuration? titleDurationMode,
    bool? autoFaceFocus,
    bool? emphasisZoom,
    bool? trimSilence,
    bool? brollInsert,
    bool? stickerInsert,
    bool? sfxEnabled,
    bool? packVisualInsert,
    ProjectDefaultsRenderQuality? renderQuality,
    ProjectDefaultsWatermark? watermark,
  }) {
    return ProjectDefaults(
      aspectRatio: aspectRatio ?? this.aspectRatio,
      bgFill: bgFill ?? this.bgFill,
      backgroundBlur: backgroundBlur ?? this.backgroundBlur,
      captionPresetId: captionPresetId ?? this.captionPresetId,
      subtitleMarginRaw: subtitleMarginRaw ?? this.subtitleMarginRaw,
      subtitleFontScale: subtitleFontScale ?? this.subtitleFontScale,
      showClipTitle: showClipTitle ?? this.showClipTitle,
      clipTitleStyleId: clipTitleStyleId ?? this.clipTitleStyleId,
      titleOffsetY: titleOffsetY ?? this.titleOffsetY,
      titleFaceAvoid: titleFaceAvoid ?? this.titleFaceAvoid,
      titleDurationMode: titleDurationMode ?? this.titleDurationMode,
      autoFaceFocus: autoFaceFocus ?? this.autoFaceFocus,
      emphasisZoom: emphasisZoom ?? this.emphasisZoom,
      trimSilence: trimSilence ?? this.trimSilence,
      brollInsert: brollInsert ?? this.brollInsert,
      stickerInsert: stickerInsert ?? this.stickerInsert,
      sfxEnabled: sfxEnabled ?? this.sfxEnabled,
      packVisualInsert: packVisualInsert ?? this.packVisualInsert,
      renderQuality: renderQuality ?? this.renderQuality,
      watermark: watermark ?? this.watermark,
    );
  }

  /// Seperti desktop `saveProjectDefaults`: normalisasi sebelum simpan.
  ProjectDefaults normalized() => copyWith(
    backgroundBlur: normalizeBackgroundBlur(backgroundBlur),
    subtitleMarginRaw: clampSubtitleMargin(subtitleMarginRaw),
    subtitleFontScale: clampSubtitleFontScale(subtitleFontScale),
    titleOffsetY: titleOffsetY.clamp(-0.95, 0.95),
    watermark: watermark.copyWith(
      textColor: normalizeWmTextColor(watermark.textColor),
    ),
  );

  Map<String, dynamic> toJson() => {
    'aspectRatio': aspectRatio.id,
    'bgFill': bgFill.name,
    'backgroundBlur': backgroundBlur,
    'captionPresetId': captionPresetId,
    'subtitleTune': {
      'marginRaw': subtitleMarginRaw,
      'fontScale': subtitleFontScale,
    },
    'showClipTitle': showClipTitle,
    'clipTitleStyleId': clipTitleIdToDesktop(clipTitleStyleId),
    'titleOffsetY': titleOffsetY,
    'titleFaceAvoid': titleFaceAvoid,
    'titleDurationMode': titleDurationMode.name,
    'autoFaceFocus': autoFaceFocus,
    'emphasisZoom': emphasisZoom,
    'trimSilence': trimSilence,
    'brollInsert': brollInsert,
    'stickerInsert': stickerInsert,
    'sfxEnabled': sfxEnabled,
    'packVisualInsert': packVisualInsert,
    'renderQuality': renderQuality.name,
    'watermark': watermark.toJson(),
  };

  /// Sama dengan desktop `loadProjectDefaults` (parse + clamp + fallback).
  factory ProjectDefaults.fromJson(Map<String, dynamic> p) {
    const base = ProjectDefaults();
    final tune = p['subtitleTune'];
    final tuneMap = tune is Map ? tune : const {};
    final titleY = (p['titleOffsetY'] as num?)?.toDouble();
    final preset = p['captionPresetId'];
    return ProjectDefaults(
      aspectRatio:
          ProjectDefaultsAspect.tryParse(p['aspectRatio']) ?? base.aspectRatio,
      bgFill: p['bgFill'] == 'blur'
          ? ProjectDefaultsBgFill.blur
          : ProjectDefaultsBgFill.black,
      backgroundBlur: normalizeBackgroundBlur(p['backgroundBlur']),
      captionPresetId: preset is String && kDesktopCaptionPresetIds.contains(preset)
          ? preset
          : base.captionPresetId,
      subtitleMarginRaw: clampSubtitleMargin(
        (tuneMap['marginRaw'] as num?) ?? base.subtitleMarginRaw,
      ),
      subtitleFontScale: clampSubtitleFontScale(
        (tuneMap['fontScale'] as num?) ?? base.subtitleFontScale,
      ),
      showClipTitle: p['showClipTitle'] == true,
      clipTitleStyleId: clipTitleIdFromDesktop(p['clipTitleStyleId']),
      titleOffsetY: titleY == null || titleY.isNaN
          ? base.titleOffsetY
          : titleY.clamp(-0.95, 0.95),
      titleFaceAvoid: p['titleFaceAvoid'] == true,
      titleDurationMode: p['titleDurationMode'] == 'full'
          ? ProjectDefaultsTitleDuration.full
          : ProjectDefaultsTitleDuration.intro,
      autoFaceFocus: p['autoFaceFocus'] == true,
      emphasisZoom: p['emphasisZoom'] == true,
      trimSilence: p['trimSilence'] is bool
          ? p['trimSilence'] as bool
          : base.trimSilence,
      brollInsert: p['brollInsert'] == true,
      stickerInsert: p['stickerInsert'] == true,
      sfxEnabled: p['sfxEnabled'] == true,
      packVisualInsert: p['packVisualInsert'] == true,
      renderQuality: ProjectDefaultsRenderQuality.values.firstWhere(
        (e) => e.name == p['renderQuality'],
        orElse: () => base.renderQuality,
      ),
      watermark: ProjectDefaultsWatermark.fromJson(p['watermark']),
    );
  }
}

/// Konversi watermark desktop (pusat -1..1) → [OverlayConfig] Android
/// (kiri-atas 0..1). [frameAspect] = lebar/tinggi kanvas render.
OverlayConfig applyWatermarkToOverlay(
  OverlayConfig current,
  ProjectDefaultsWatermark wm, {
  required double frameAspect,
}) {
  final aspect = frameAspect <= 0 ? 9 / 16 : frameAspect;

  // Logo: posX/posY = pojok kiri-atas, width = fraksi lebar kanvas.
  final double logoW = wm.logoScale.clamp(0.05, 1.0).toDouble();
  final logoH = logoW / aspect; // asumsi logo persegi
  final logoC = wm.logoOffset.center01;
  final double logoX = (logoC.dx - logoW / 2)
      .clamp(0.0, 1.0 - logoW)
      .toDouble();
  final double logoY = (logoC.dy - logoH / 2)
      .clamp(0.0, math.max(0.0, 1.0 - logoH))
      .toDouble();

  // Teks: textWidth mengatur ukuran font di Android (lebar kanvas * w * 0.08).
  // Desktop: font = 3.5% tinggi * textScale ≈ 0.8 * textScale di skala itu.
  final double textW = (0.8 * wm.textScale).clamp(0.2, 1.0).toDouble();
  final fontFracW = textW * 0.08; // tinggi font / lebar kanvas
  final estTextW = math.min(
    0.95,
    wm.text.trim().length * fontFracW * 0.55,
  ); // fraksi lebar kanvas
  final textC = wm.textOffset.center01;
  final double textX = (textC.dx - estTextW / 2).clamp(0.0, 1.0).toDouble();
  final double textY = (textC.dy - (fontFracW / aspect) * 0.6)
      .clamp(0.0, 1.0)
      .toDouble();

  final hasPip = current.pipPath != null && current.pipPath!.isNotEmpty;
  return current.copyWith(
    enabled: wm.isActive || hasPip,
    imagePath: wm.hasLogo ? wm.logoPath : null,
    removeImage: !wm.hasLogo,
    text: wm.hasText ? wm.text : '',
    posX: logoX,
    posY: logoY,
    width: logoW,
    imageOpacity: wm.logoOpacity.clamp(0.0, 1.0),
    textOpacity: wm.textOpacity.clamp(0.1, 1.0),
    textPosX: textX,
    textPosY: textY,
    textWidth: textW,
  );
}

/// Kebalikan [applyWatermarkToOverlay] — untuk seed studio dari state saat ini.
ProjectDefaultsWatermark watermarkFromOverlay(
  OverlayConfig o, {
  required double frameAspect,
  String textColor = kDefaultWmTextColor,
}) {
  final aspect = frameAspect <= 0 ? 9 / 16 : frameAspect;
  final logoW = o.width.clamp(0.05, 1.0).toDouble();
  final logoCx = (o.posX + logoW / 2).clamp(0.0, 1.0).toDouble();
  final logoCy = (o.posY + (logoW / aspect) / 2).clamp(0.0, 1.0).toDouble();

  final text = (o.text ?? '').trim();
  final textW = o.textWidth.clamp(0.2, 1.0).toDouble();
  final fontFracW = textW * 0.08;
  final estTextW = math.min(0.95, text.length * fontFracW * 0.55);
  final textCx = (o.textPosX + estTextW / 2).clamp(0.0, 1.0).toDouble();
  final textCy = (o.textPosY + (fontFracW / aspect) * 0.6)
      .clamp(0.0, 1.0)
      .toDouble();

  const base = ProjectDefaultsWatermark();
  final hasLogo = o.imagePath != null && o.imagePath!.isNotEmpty;
  return ProjectDefaultsWatermark(
    logoPath: hasLogo ? o.imagePath : null,
    logoScale: logoW,
    logoOpacity: o.imageOpacity.clamp(0.0, 1.0).toDouble(),
    logoOffset: hasLogo
        ? WmOffset.fromCenter01(logoCx, logoCy)
        : base.logoOffset,
    text: text,
    textScale: (textW / 0.8).clamp(0.5, 3.0).toDouble(),
    textOpacity: o.textOpacity.clamp(0.1, 1.0).toDouble(),
    textOffset: text.isNotEmpty
        ? WmOffset.fromCenter01(textCx, textCy)
        : base.textOffset,
    textColor: normalizeWmTextColor(textColor),
  );
}

/// Simpan/ambil defaults (key `klippod_project_defaults`).
class ProjectDefaultsStore {
  static const storageKey = 'klippod_project_defaults';
  static const _storage = FlutterSecureStorage();
  static const _androidOptions = AndroidOptions(
    encryptedSharedPreferences: true,
  );

  /// null kalau user belum pernah menyimpan.
  Future<ProjectDefaults?> loadSaved() async {
    try {
      final raw = await _storage.read(
        key: storageKey,
        aOptions: _androidOptions,
      );
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return ProjectDefaults.fromJson(Map<String, dynamic>.from(decoded));
    } catch (e) {
      debugPrint('Gagal membaca project defaults: $e');
      return null;
    }
  }

  Future<ProjectDefaults> load() async =>
      await loadSaved() ?? const ProjectDefaults();

  Future<void> save(ProjectDefaults defaults) async {
    try {
      await _storage.write(
        key: storageKey,
        value: jsonEncode(defaults.normalized().toJson()),
        aOptions: _androidOptions,
      );
    } catch (e) {
      debugPrint('Gagal menyimpan project defaults: $e');
    }
  }
}

final projectDefaultsStoreProvider = Provider<ProjectDefaultsStore>(
  (ref) => ProjectDefaultsStore(),
);
