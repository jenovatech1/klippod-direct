import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

const _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

enum PexelsMediaType { photo, video }

/// Provider stok B-roll — urutan fallback: Pexels → Pixabay.
enum StockProvider { pexels, pixabay }

/// Rich stock search result (Pexels / Pixabay) for the editable B-roll picker.
class PexelsMediaResult {
  final int id;
  final PexelsMediaType type;
  final String downloadUrl;
  final String previewUrl;
  final String pexelsUrl;
  final int width;
  final int height;
  final double durationSec;
  final String author;
  final String authorUrl;
  final StockProvider provider;

  const PexelsMediaResult({
    required this.id,
    required this.type,
    required this.downloadUrl,
    required this.previewUrl,
    required this.pexelsUrl,
    required this.width,
    required this.height,
    this.durationSec = 0,
    this.author = '',
    this.authorUrl = '',
    this.provider = StockProvider.pexels,
  });

  bool get isVideo => type == PexelsMediaType.video;
}

typedef PexelsSearchResult = PexelsMediaResult;

/// Klien Pexels — auth via header `Authorization: <key>` (TANPA Bearer),
/// mengikuti implementasi desktop.
class PexelsService {
  final http.Client _client;
  bool _disabled = false;

  PexelsService({http.Client? client}) : _client = client ?? http.Client();

  /// Reset gate rate-limit (mis. saat mulai job baru).
  void resetGate() => _disabled = false;

  /// Cari foto → daftar URL (large2x/large/original/medium).
  Future<List<String>> searchPhotos(
    String apiKey,
    String query, {
    int perPage = 8,
  }) async => (await searchPhotoResults(
    apiKey,
    query,
    perPage: perPage,
  )).map((item) => item.downloadUrl).toList();

  /// Cari foto beserta metadata atribusi, preview, dan ukuran.
  Future<List<PexelsMediaResult>> searchPhotoResults(
    String apiKey,
    String query, {
    int perPage = 8,
  }) async {
    final key = apiKey.trim();
    final q = query.trim();
    if (key.isEmpty || q.isEmpty || _disabled) return [];
    final url = Uri.parse(
      'https://api.pexels.com/v1/search'
      '?query=${Uri.encodeComponent(q)}&per_page=$perPage&orientation=landscape',
    );
    try {
      final res = await _client
          .get(url, headers: {'Authorization': key, 'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 429 || res.statusCode == 403) {
        _disabled = true;
        return [];
      }
      if (res.statusCode != 200) return [];
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final photos = (data['photos'] as List?) ?? [];
      final out = <PexelsMediaResult>[];
      for (final p in photos) {
        if (p is! Map) continue;
        final src = p['src'] as Map?;
        if (src == null) continue;
        final pick =
            src['large2x'] ?? src['large'] ?? src['original'] ?? src['medium'];
        if (pick is! String || pick.isEmpty) continue;
        final preview = src['medium'] ?? src['large'] ?? pick;
        out.add(
          PexelsMediaResult(
            id: (p['id'] as num?)?.toInt() ?? 0,
            type: PexelsMediaType.photo,
            downloadUrl: pick,
            previewUrl: preview is String ? preview : pick,
            pexelsUrl: p['url']?.toString() ?? '',
            width: (p['width'] as num?)?.toInt() ?? 0,
            height: (p['height'] as num?)?.toInt() ?? 0,
            author: p['photographer']?.toString() ?? '',
            authorUrl: p['photographer_url']?.toString() ?? '',
          ),
        );
      }
      return out;
    } catch (e) {
      debugPrint('Pexels searchPhotos gagal: $e');
      return [];
    }
  }

  /// Cari video → daftar URL file (pilih lebar mendekati 960, landscape).
  Future<List<String>> searchVideos(
    String apiKey,
    String query, {
    int perPage = 6,
  }) async => (await searchVideoResults(
    apiKey,
    query,
    perPage: perPage,
  )).map((item) => item.downloadUrl).toList();

  /// Cari video beserta metadata atribusi, preview, durasi, dan ukuran file.
  Future<List<PexelsMediaResult>> searchVideoResults(
    String apiKey,
    String query, {
    int perPage = 6,
  }) async {
    final key = apiKey.trim();
    final q = query.trim();
    if (key.isEmpty || q.isEmpty || _disabled) return [];
    final url = Uri.parse(
      'https://api.pexels.com/videos/search'
      '?query=${Uri.encodeComponent(q)}&per_page=$perPage&orientation=landscape',
    );
    try {
      final res = await _client
          .get(url, headers: {'Authorization': key, 'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 429 || res.statusCode == 403) {
        _disabled = true;
        return [];
      }
      if (res.statusCode != 200) return [];
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final videos = (data['videos'] as List?) ?? [];
      final out = <PexelsMediaResult>[];
      for (final v in videos) {
        if (v is! Map) continue;
        final vm = v;
        final dur = (vm['duration'] as num?)?.toDouble() ?? 0;
        if (dur > 0 && dur < 2.5) continue;
        final files =
            ((vm['video_files'] as List?) ?? []).cast<Map>().where((f) {
              final w = (f['width'] as num?)?.toInt() ?? 0;
              return f['link'] != null && w >= 640 && w <= 1280;
            }).toList()..sort((a, b) {
              final wa = (a['width'] as num?)?.toInt() ?? 0;
              final wb = (b['width'] as num?)?.toInt() ?? 0;
              return (wa - 960).abs().compareTo((wb - 960).abs());
            });
        Map? pick = files.isNotEmpty ? files.first : null;
        pick ??= ((vm['video_files'] as List?) ?? []).cast<Map>().firstWhere(
          (f) =>
              f['link'] != null && ((f['width'] as num?)?.toInt() ?? 0) >= 480,
          orElse: () => <String, dynamic>{},
        );
        final link = pick['link'];
        if (link is! String || link.isEmpty) continue;
        final pictures = (vm['video_pictures'] as List?) ?? const [];
        String preview = vm['image']?.toString() ?? '';
        if (preview.isEmpty && pictures.isNotEmpty && pictures.first is Map) {
          preview = (pictures.first as Map)['picture']?.toString() ?? '';
        }
        final user = vm['user'] is Map ? vm['user'] as Map : const {};
        out.add(
          PexelsMediaResult(
            id: (vm['id'] as num?)?.toInt() ?? 0,
            type: PexelsMediaType.video,
            downloadUrl: link,
            previewUrl: preview,
            pexelsUrl: vm['url']?.toString() ?? '',
            width: (pick['width'] as num?)?.toInt() ?? 0,
            height: (pick['height'] as num?)?.toInt() ?? 0,
            durationSec: dur,
            author: user['name']?.toString() ?? '',
            authorUrl: user['url']?.toString() ?? '',
          ),
        );
      }
      return out;
    } catch (e) {
      debugPrint('Pexels searchVideos gagal: $e');
      return [];
    }
  }

  /// Unified rich search for picker UIs.
  Future<List<PexelsMediaResult>> searchMedia(
    String apiKey,
    String query, {
    PexelsMediaType? type,
    int perPage = 12,
  }) async {
    if (type == PexelsMediaType.photo) {
      return searchPhotoResults(apiKey, query, perPage: perPage);
    }
    if (type == PexelsMediaType.video) {
      return searchVideoResults(apiKey, query, perPage: perPage);
    }
    final results = await Future.wait([
      searchPhotoResults(apiKey, query, perPage: perPage),
      searchVideoResults(apiKey, query, perPage: perPage),
    ]);
    return [...results[0], ...results[1]];
  }
}

final pexelsServiceProvider = Provider<PexelsService>((ref) => PexelsService());
