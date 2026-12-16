import 'package:flutter/painting.dart';

/// Preset zona aman platform short-form (frame 9:16).
enum SafeZonePlatform { tiktok, reels, shorts }

String safeZonePlatformLabel(SafeZonePlatform p) => switch (p) {
      SafeZonePlatform.tiktok => 'TikTok',
      SafeZonePlatform.reels => 'Reels',
      SafeZonePlatform.shorts => 'Shorts',
    };

/// Fraksi tertutup UI platform (0..1 dari tinggi/lebar frame).
class SafeZoneInsets {
  final double top;
  final double bottom;
  final double right;

  const SafeZoneInsets({
    required this.top,
    required this.bottom,
    required this.right,
  });
}

SafeZoneInsets safeZoneInsetsFor(SafeZonePlatform platform) => switch (platform) {
      SafeZonePlatform.tiktok =>
        const SafeZoneInsets(top: 0.12, bottom: 0.22, right: 0.16),
      SafeZonePlatform.reels =>
        const SafeZoneInsets(top: 0.10, bottom: 0.20, right: 0.14),
      SafeZonePlatform.shorts =>
        const SafeZoneInsets(top: 0.10, bottom: 0.18, right: 0.12),
    };

/// Rect aman (bukan tertutup) dalam koordinat normalisasi 0..1.
Rect safeContentRect(SafeZonePlatform platform) {
  final z = safeZoneInsetsFor(platform);
  return Rect.fromLTRB(0.04, z.top, 1.0 - z.right - 0.02, 1.0 - z.bottom);
}

bool pointInUnsafeZone({
  required double x,
  required double y,
  required SafeZonePlatform platform,
}) {
  final safe = safeContentRect(platform);
  return !safe.contains(Offset(x, y));
}

/// Geser Y ke tengah area aman (untuk subtitle / judul / CTA).
enum SafeAnchor { title, subtitle, cta }

double moveYToSafe({
  required double y,
  required SafeZonePlatform platform,
  required SafeAnchor anchor,
}) {
  final safe = safeContentRect(platform);
  return switch (anchor) {
    SafeAnchor.title => (safe.top + 0.08).clamp(safe.top, safe.bottom),
    SafeAnchor.subtitle => (safe.bottom - 0.06).clamp(safe.top, safe.bottom),
    SafeAnchor.cta => (safe.bottom - 0.10).clamp(safe.top, safe.bottom),
  };
}

double moveTitleYToSafe(double y, SafeZonePlatform p) =>
    moveYToSafe(y: y, platform: p, anchor: SafeAnchor.title);

double moveSubtitleYToSafe(double y, SafeZonePlatform p) =>
    moveYToSafe(y: y, platform: p, anchor: SafeAnchor.subtitle);

double moveCtaYToSafe(double y, SafeZonePlatform p) =>
    moveYToSafe(y: y, platform: p, anchor: SafeAnchor.cta);
