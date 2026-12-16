import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'pexels_service.dart';

export 'pexels_service.dart' show StockProvider, PexelsMediaResult, PexelsMediaType;

/// Satu provider dipakai; provider kedua hanya setelah gagal / hasil kosong.
class StockMediaService {
  final http.Client _client;
  final PexelsService _pexels;
  final Set<StockProvider> _disabled = {};

  StockMediaService({http.Client? client, PexelsService? pexels})
    : _client = client ?? http.Client(),
      _pexels = pexels ?? PexelsService(client: client);

  void resetGate() {
    _disabled.clear();
    _pexels.resetGate();
  }

  static bool hasAnyKey({
    required String pexelsKey,
    required String pixabayKey,
  }) => pexelsKey.trim().isNotEmpty || pixabayKey.trim().isNotEmpty;

  static StockProvider? downloadProvider(String url) {
    try {
      final u = Uri.parse(url);
      if (u.scheme != 'https') return null;
      if (u.userInfo.isNotEmpty) return null;
      if (u.hasPort && u.port != 443) return null;
      if (u.host == 'images.pexels.com' || u.host == 'videos.pexels.com') {
        return StockProvider.pexels;
      }
      if (u.host == 'cdn.pixabay.com' ||
          (u.host == 'pixabay.com' && u.path.startsWith('/get/'))) {
        return StockProvider.pixabay;
      }
    } catch (_) {}
    return null;
  }

  static String refererFor(StockProvider provider) =>
      provider == StockProvider.pixabay
      ? 'https://pixabay.com/'
      : 'https://www.pexels.com/';

  /// Cari foto/video: Pixabay dulu, lalu Pexels (kalau ada key).
  Future<List<PexelsMediaResult>> searchMedia({
    required String pexelsKey,
    required String pixabayKey,
    required String query,
    PexelsMediaType? type,
    int perPage = 12,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return [];

    final keys = (
      pexels: pexelsKey.trim(),
      pixabay: pixabayKey.trim(),
    );
    Object? lastError;

    for (final candidate in const [StockProvider.pixabay, StockProvider.pexels]) {
      final key = candidate == StockProvider.pexels
          ? keys.pexels
          : keys.pixabay;
      if (key.isEmpty || _disabled.contains(candidate)) continue;
      try {
        final items = await _searchProvider(
          provider: candidate,
          apiKey: key,
          query: q,
          type: type,
          perPage: perPage,
        );
        if (items.isNotEmpty) return items;
      } catch (e) {
        lastError = e;
        if (e is StockSearchException &&
            (e.status == 400 ||
                e.status == 401 ||
                e.status == 403 ||
                e.status == 429)) {
          _disabled.add(candidate);
        }
      }
    }

    if (lastError != null) {
      debugPrint('Stock search gagal: $lastError');
    }
    return [];
  }

  Future<List<String>> searchPhotos({
    required String pexelsKey,
    required String pixabayKey,
    required String query,
    int perPage = 8,
  }) async => (await searchMedia(
    pexelsKey: pexelsKey,
    pixabayKey: pixabayKey,
    query: query,
    type: PexelsMediaType.photo,
    perPage: perPage,
  )).map((e) => e.downloadUrl).toList();

  Future<List<String>> searchVideos({
    required String pexelsKey,
    required String pixabayKey,
    required String query,
    int perPage = 6,
  }) async => (await searchMedia(
    pexelsKey: pexelsKey,
    pixabayKey: pixabayKey,
    query: query,
    type: PexelsMediaType.video,
    perPage: perPage,
  )).map((e) => e.downloadUrl).toList();

  Future<List<PexelsMediaResult>> _searchProvider({
    required StockProvider provider,
    required String apiKey,
    required String query,
    required PexelsMediaType? type,
    required int perPage,
  }) async {
    if (provider == StockProvider.pexels) {
      return _pexels.searchMedia(
        apiKey,
        query,
        type: type,
        perPage: perPage,
      );
    }

    if (type == PexelsMediaType.photo) {
      return _searchPixabayPhotos(apiKey, query, perPage: perPage);
    }
    if (type == PexelsMediaType.video) {
      return _searchPixabayVideos(apiKey, query, perPage: perPage);
    }
    final both = await Future.wait([
      _searchPixabayPhotos(apiKey, query, perPage: perPage),
      _searchPixabayVideos(apiKey, query, perPage: perPage),
    ]);
    return [...both[0], ...both[1]];
  }

  Future<List<PexelsMediaResult>> _searchPixabayPhotos(
    String apiKey,
    String query, {
    int perPage = 8,
  }) async {
    final limit = perPage.clamp(3, 30);
    final url = Uri.https('pixabay.com', '/api/', {
      'key': apiKey,
      'q': query.length > 100 ? query.substring(0, 100) : query,
      'per_page': '$limit',
      'safesearch': 'true',
      'image_type': 'photo',
      'orientation': 'horizontal',
    });
    final res = await _client
        .get(url, headers: const {'User-Agent': 'KlipPod/1.0'})
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw StockSearchException(StockProvider.pixabay, res.statusCode);
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final hits = (data['hits'] as List?) ?? const [];
    final out = <PexelsMediaResult>[];
    for (final hit in hits) {
      if (hit is! Map) continue;
      final download =
          hit['largeImageURL']?.toString() ?? hit['webformatURL']?.toString();
      final preview =
          hit['webformatURL']?.toString() ??
          hit['previewURL']?.toString() ??
          download;
      if (download == null ||
          download.isEmpty ||
          preview == null ||
          preview.isEmpty) {
        continue;
      }
      if (downloadProvider(download) != StockProvider.pixabay) continue;
      out.add(
        PexelsMediaResult(
          id: (hit['id'] as num?)?.toInt() ?? 0,
          type: PexelsMediaType.photo,
          downloadUrl: download,
          previewUrl: preview,
          pexelsUrl: hit['pageURL']?.toString() ?? 'https://pixabay.com/',
          width: (hit['imageWidth'] as num?)?.toInt() ?? 0,
          height: (hit['imageHeight'] as num?)?.toInt() ?? 0,
          author: hit['user']?.toString() ?? 'Pixabay',
          authorUrl: '',
          provider: StockProvider.pixabay,
        ),
      );
    }
    return out;
  }

  Future<List<PexelsMediaResult>> _searchPixabayVideos(
    String apiKey,
    String query, {
    int perPage = 6,
  }) async {
    final limit = perPage.clamp(3, 30);
    final url = Uri.https('pixabay.com', '/api/videos/', {
      'key': apiKey,
      'q': query.length > 100 ? query.substring(0, 100) : query,
      'per_page': '$limit',
      'safesearch': 'true',
    });
    final res = await _client
        .get(url, headers: const {'User-Agent': 'KlipPod/1.0'})
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw StockSearchException(StockProvider.pixabay, res.statusCode);
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final hits = (data['hits'] as List?) ?? const [];
    final out = <PexelsMediaResult>[];
    for (final hit in hits) {
      if (hit is! Map) continue;
      final dur = (hit['duration'] as num?)?.toDouble() ?? 0;
      if (dur > 0 && dur < 2.5) continue;
      final videos = hit['videos'];
      if (videos is! Map) continue;
      final files = <Map<String, dynamic>>[];
      for (final value in videos.values) {
        if (value is Map) {
          files.add(Map<String, dynamic>.from(value));
        }
      }
      final pick = _pickPixabayVideo(files);
      if (pick == null) continue;
      final download = pick['url']?.toString();
      if (download == null || download.isEmpty) continue;
      if (downloadProvider(download) != StockProvider.pixabay) continue;
      String preview = pick['thumbnail']?.toString() ?? '';
      if (preview.isEmpty) {
        for (final f in files) {
          final thumb = f['thumbnail']?.toString();
          if (thumb != null && thumb.isNotEmpty) {
            preview = thumb;
            break;
          }
        }
      }
      if (preview.isEmpty) continue;
      out.add(
        PexelsMediaResult(
          id: (hit['id'] as num?)?.toInt() ?? 0,
          type: PexelsMediaType.video,
          downloadUrl: download,
          previewUrl: preview,
          pexelsUrl: hit['pageURL']?.toString() ?? 'https://pixabay.com/',
          width: (pick['width'] as num?)?.toInt() ?? 0,
          height: (pick['height'] as num?)?.toInt() ?? 0,
          durationSec: dur,
          author: hit['user']?.toString() ?? 'Pixabay',
          authorUrl: '',
          provider: StockProvider.pixabay,
        ),
      );
    }
    return out;
  }

  Map<String, dynamic>? _pickPixabayVideo(List<Map<String, dynamic>> files) {
    final mp4 = files.where((f) {
      final url = f['url']?.toString();
      if (url == null || url.isEmpty) return false;
      final type = f['file_type']?.toString() ?? '';
      return type.isEmpty || type.toLowerCase().contains('mp4');
    }).toList();
    if (mp4.isEmpty) return null;
    int score(Map<String, dynamic> f) {
      final w = (f['width'] as num?)?.toInt() ?? 0;
      return (w >= 640 && w <= 1920) ? 10000 + w : w;
    }

    mp4.sort((a, b) => score(b).compareTo(score(a)));
    return mp4.first;
  }
}

class StockSearchException implements Exception {
  final StockProvider provider;
  final int status;

  const StockSearchException(this.provider, this.status);

  @override
  String toString() {
    final name = provider == StockProvider.pixabay ? 'Pixabay' : 'Pexels';
    if (status == 401 || status == 403 || status == 400) {
      return '$name: API key tidak valid atau akses ditolak.';
    }
    if (status == 429) {
      return '$name: batas pencarian tercapai; coba lagi nanti.';
    }
    return '$name: pencarian gagal ($status).';
  }
}

final stockMediaServiceProvider = Provider<StockMediaService>(
  (ref) => StockMediaService(),
);
