import 'package:flutter/foundation.dart';

/// Sumber gambar scene sebuah thread.
enum ThreadSceneSource { article, search }

/// Satu gambar/scene terkait thread (frame video atau foto hasil pencarian).
@immutable
class ThreadScene {
  final double timeSec;

  /// Path lokal file gambar (sudah diunduh) bila ada.
  final String? path;

  /// URL sumber (untuk foto hasil pencarian yang belum diunduh).
  final String? url;
  final ThreadSceneSource source;

  const ThreadScene({
    required this.timeSec,
    this.path,
    this.url,
    this.source = ThreadSceneSource.search,
  });

  /// Alamat gambar yang bisa dipakai (path lokal diprioritaskan).
  String? get displaySrc => (path != null && path!.isNotEmpty) ? path : url;
}

/// Satu thread siap post (long + short + scene).
@immutable
class ThreadClipItem {
  final String id;
  final String title;
  final double startSec;
  final double endSec;
  final String longText;
  final String shortText;
  final List<double> sceneSecs;
  final List<ThreadScene> scenes;
  final String? provider;

  const ThreadClipItem({
    required this.id,
    required this.title,
    required this.startSec,
    required this.endSec,
    required this.longText,
    required this.shortText,
    this.sceneSecs = const [],
    this.scenes = const [],
    this.provider,
  });

  ThreadClipItem copyWith({
    String? title,
    double? startSec,
    double? endSec,
    String? longText,
    String? shortText,
    List<double>? sceneSecs,
    List<ThreadScene>? scenes,
    String? provider,
  }) {
    return ThreadClipItem(
      id: id,
      title: title ?? this.title,
      startSec: startSec ?? this.startSec,
      endSec: endSec ?? this.endSec,
      longText: longText ?? this.longText,
      shortText: shortText ?? this.shortText,
      sceneSecs: sceneSecs ?? this.sceneSecs,
      scenes: scenes ?? this.scenes,
      provider: provider ?? this.provider,
    );
  }
}

/// Hasil generate thread (beberapa thread + provider yang dipakai).
@immutable
class ThreadResult {
  final List<ThreadClipItem> threads;
  final String provider;
  final String? notice;
  final String? coverUrl;

  const ThreadResult({
    required this.threads,
    required this.provider,
    this.notice,
    this.coverUrl,
  });
}

/// Spesifikasi satu slide carousel (mengikuti desktop `CarouselSlideSpec`).
class CarouselSlideSpec {
  int index;
  String badge;
  String badgeBg;
  String badgeFg;
  String watermark;
  String headline;
  String highlightPhrase;
  String highlightBg;
  String highlightFg;
  String body;

  /// Gambar background: path lokal atau URL.
  String? imageSrc;
  /// cover = isi penuh; containTop = thumbnail utuh di atas (cover thread).
  String imageFit;
  String headlineAlign;
  bool showSwipeHint;
  String swipeHint;
  String? sourceDomain;
  double imageScale;
  double imagePanX;
  double imagePanY;

  CarouselSlideSpec({
    required this.index,
    required this.badge,
    required this.badgeBg,
    required this.badgeFg,
    required this.watermark,
    required this.headline,
    required this.highlightPhrase,
    required this.highlightBg,
    required this.highlightFg,
    required this.body,
    this.imageSrc,
    this.imageFit = 'cover',
    this.headlineAlign = 'left',
    this.showSwipeHint = true,
    this.swipeHint = 'Geser >>',
    this.sourceDomain,
    this.imageScale = 1,
    this.imagePanX = 0,
    this.imagePanY = 0,
  });

  CarouselSlideSpec clone() => CarouselSlideSpec(
    index: index,
    badge: badge,
    badgeBg: badgeBg,
    badgeFg: badgeFg,
    watermark: watermark,
    headline: headline,
    highlightPhrase: highlightPhrase,
    highlightBg: highlightBg,
    highlightFg: highlightFg,
    body: body,
    imageSrc: imageSrc,
    imageFit: imageFit,
    headlineAlign: headlineAlign,
    showSwipeHint: showSwipeHint,
    swipeHint: swipeHint,
    sourceDomain: sourceDomain,
    imageScale: imageScale,
    imagePanX: imagePanX,
    imagePanY: imagePanY,
  );
}
