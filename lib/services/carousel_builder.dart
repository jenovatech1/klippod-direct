import 'dart:math' as math;

import '../models/thread_models.dart';

/// Bangun slide carousel dari long/short text (port desktop `buildCarouselSlides`).
List<CarouselSlideSpec> buildCarouselSlides({
  required String longText,
  required String shortText,
  required List<String> imageSrcs,
  int maxSlides = 5,
}) {
  final maxN = maxSlides.clamp(2, 6);
  final sourceDomain = _extractSourceDomain(longText, shortText);
  final chunks = _chunkForSlides(longText, shortText, maxN);
  final images = imageSrcs.where((e) => e.isNotEmpty).toList();

  final slides = <CarouselSlideSpec>[];
  for (var i = 0; i < chunks.length; i++) {
    final c = chunks[i];
    final isFocus = i == 0;
    slides.add(CarouselSlideSpec(
      index: i,
      badge: isFocus ? 'FOCUS' : 'NEWS UPDATE',
      badgeBg: isFocus ? '#111111' : '#e11d2e',
      badgeFg: isFocus ? '#f5d547' : '#ffffff',
      watermark: 'klippod',
      headline: c.$1,
      highlightPhrase: pickHighlightPhrase(c.$1),
      highlightBg: '#5ec8d8',
      highlightFg: '#0a0a0a',
      body: c.$2,
      imageSrc: images.isEmpty ? null : images[i % images.length],
      showSwipeHint: i < chunks.length - 1,
      swipeHint: 'Geser >>',
      sourceDomain: i == chunks.length - 1 ? sourceDomain : null,
    ));
  }
  return slides;
}

String _clean(String s) => s
    .replaceAll('\r\n', '\n')
    .replaceAll(RegExp(r'^Sumber:\s*.+$', multiLine: true), '')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

String? _extractSourceDomain(String longText, String shortText) {
  final m = RegExp(r'Sumber:\s*([^\s\n]+)', caseSensitive: false)
      .firstMatch('$longText\n$shortText');
  final v = m?.group(1)?.trim();
  return (v == null || v.isEmpty) ? null : v;
}

List<String> _splitParagraphs(String text) => _clean(text)
    .split(RegExp(r'\n{2,}'))
    .map((p) => p.trim())
    .where((p) => p.length > 12)
    .toList();

List<String> _splitSentences(String text) => text
    .split(RegExp(r'(?<=[.!?…])\s+'))
    .map((s) => s.trim())
    .where((s) => s.length > 8)
    .toList();

/// Judul besar = punchy (Simple), teks kecil = narasi panjang (Panjang).
/// Return list of (headline, body).
List<(String, String)> _chunkForSlides(
  String longText,
  String shortText,
  int maxSlides,
) {
  final paras = _splitParagraphs(longText);
  final bullets = _clean(shortText)
      .split(RegExp(r'\n+'))
      .map((l) => l.replaceFirst(RegExp(r'^[-•*]\s*'), '').trim())
      .where((l) => l.length > 8)
      .toList();

  final shortHeadlines = bullets.isNotEmpty
      ? bullets
      : _splitSentences(_clean(longText))
          .map((s) => s.length > 90 ? s.substring(0, 90) : s)
          .where((s) => s.isNotEmpty)
          .toList();

  List<String> longBodies;
  if (paras.isNotEmpty) {
    longBodies = paras;
  } else {
    final sentences = _splitSentences(_clean(longText));
    if (sentences.isNotEmpty) {
      final groups = <String>[];
      for (var i = 0; i < sentences.length; i += 2) {
        groups.add(sentences.sublist(i, math.min(i + 2, sentences.length)).join(' '));
      }
      longBodies = groups;
    } else {
      longBodies = [_clean(longText)];
    }
  }

  final n = math.min(
    maxSlides,
    math.max(math.max(shortHeadlines.length, longBodies.length), 1),
  );

  String slice(String s, int max) => s.length > max ? s.substring(0, max) : s;

  final out = <(String, String)>[];
  for (var i = 0; i < n; i++) {
    final headline = slice(
      shortHeadlines.isEmpty
          ? 'Update'
          : (i < shortHeadlines.length ? shortHeadlines[i] : shortHeadlines[0]),
      100,
    );
    var body = slice(
      longBodies.isEmpty
          ? ''
          : (i < longBodies.length ? longBodies[i] : longBodies[0]),
      280,
    );
    if (body.isNotEmpty &&
        headline.isNotEmpty &&
        body.toLowerCase().startsWith(
              headline.toLowerCase().substring(0, math.min(40, headline.length)),
            )) {
      final next = i + 1 < longBodies.length ? longBodies[i + 1] : '';
      final stripped = body.length > headline.length
          ? body.substring(headline.length).trim()
          : '';
      body = slice(next.isNotEmpty ? next : (stripped.isNotEmpty ? stripped : body), 280);
    }
    out.add((headline, body));
  }
  return out.take(maxSlides).toList();
}

/// Ambil frasa yang cocok di-highlight (angka, kutipan, 2–4 kata terakhir).
String pickHighlightPhrase(String headline) {
  final h = headline.trim();
  if (h.isEmpty) return '';
  final num = RegExp(
    r'(?:Rp\.?\s*)?\d[\d.,]*\s*(?:juta|miliar|ribu|%|orang|unit)?',
    caseSensitive: false,
  ).firstMatch(h);
  if (num != null && num.group(0)!.trim().length >= 2) return num.group(0)!.trim();

  final quote = RegExp(r'[“"]([^”"]{8,60})[”"]').firstMatch(h);
  if (quote != null) return quote.group(1)!.trim();

  final words = h.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.length >= 5) {
    final take = math.min(4, math.max(2, (words.length / 3).floor()));
    final chunk = words.sublist(words.length - take).join(' ');
    if (chunk.length >= 6 && chunk.length < h.length * 0.7) return chunk;
  } else if (words.length >= 3) {
    return words.sublist(words.length - 2).join(' ');
  }
  return '';
}

/// Satu gambar cover untuk thread panjang (port desktop `buildThreadCoverSlide`).
CarouselSlideSpec buildThreadCoverSlide({
  required String longText,
  String shortText = '',
  String? title,
  String? imageSrc,
  String watermark = '',
}) {
  final bullets = _clean(shortText)
      .split(RegExp(r'\n+'))
      .map((l) => l.replaceFirst(RegExp(r'^[-•*]\s*'), '').trim())
      .where((l) => l.length > 8)
      .toList();
  final firstPara = _splitParagraphs(longText).isNotEmpty
      ? _splitParagraphs(longText).first
      : _clean(longText);
  final sentences = _splitSentences(firstPara);
  final fromTitle = (title ?? '').trim();
  final fromBullets = bullets.isNotEmpty ? bullets.first : '';
  final fromSentences = sentences.take(2).join(' ');
  var headline = fromTitle.length >= 24
      ? fromTitle
      : (fromBullets.isNotEmpty
            ? fromBullets
            : (fromSentences.isNotEmpty ? fromSentences : fromTitle));
  if (headline.isEmpty) headline = 'Thread';
  headline = headline.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (headline.length > 200) headline = headline.substring(0, 200);
  return CarouselSlideSpec(
    index: 0,
    badge: '',
    badgeBg: '#111111',
    badgeFg: '#ffffff',
    watermark: watermark.trim(),
    headline: headline,
    highlightPhrase: pickHighlightPhrase(headline),
    highlightBg: '#39ff14',
    highlightFg: '#0a0a0a',
    body: '',
    imageSrc: imageSrc,
    imageFit: 'containTop',
    headlineAlign: 'center',
    showSwipeHint: false,
    swipeHint: '',
  );
}
