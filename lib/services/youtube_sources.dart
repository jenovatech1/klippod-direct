import 'dart:async';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

// Request a client profile that offers segmented VOD as well as audio-only
// tracks. Some iOS responses only contain direct formats that reject HEAD.
const _vodClient = YoutubeApiClient({
  'context': {
    'client': {
      'clientName': 'VISIONOS',
      'clientVersion': '1.02',
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice17,1',
      'userAgent':
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
      'osName': 'visionOS',
      'osVersion': '26.5.23O471',
      'hl': 'en',
    },
  },
}, 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false');

enum YoutubeSource { sections, audio, full }

bool _supports(StreamManifest manifest, YoutubeSource source) {
  switch (source) {
    case YoutubeSource.audio:
      return manifest.audioOnly.isNotEmpty;
    case YoutubeSource.full:
      return manifest.muxed.isNotEmpty ||
          (manifest.audioOnly.isNotEmpty && manifest.videoOnly.isNotEmpty);
    case YoutubeSource.sections:
      final tags = manifest.hls
          .whereType<HlsAudioStreamInfo>()
          .map((a) => a.tag)
          .toSet();
      return manifest.hls.whereType<HlsVideoStreamInfo>().any(
        (v) =>
            v.videoResolution.height > 0 &&
            v.videoResolution.height <= 1080 &&
            tags.contains(v.audioItag),
      );
  }
}

Future<StreamManifest> youtubeSources(
  YoutubeSource source,
  Future<StreamManifest> Function(List<YoutubeApiClient>? clients) load,
) async {
  final sections = source == YoutubeSource.sections;
  try {
    final first = await load([_vodClient]).timeout(const Duration(seconds: 16));
    if (_supports(first, source)) return first;
  } on RequestLimitExceededException {
    rethrow;
  } catch (_) {
    // Keep the previous client as a fallback for unsupported profiles
    // (termasuk crash parser library pada manifest video bekas live).
  }
  // Penolakan "unplayable" sering sementara (cek bot per IP): jeda lalu
  // coba profil klien lain sebelum menyerah.
  final attempts = <List<YoutubeApiClient>?>[
    sections ? [YoutubeApiClient.ios] : null,
    sections
        ? [YoutubeApiClient.ios]
        : [YoutubeApiClient.androidVr, YoutubeApiClient.tv],
  ];
  for (var i = 0; ; i++) {
    try {
      return await load(attempts[i]).timeout(const Duration(seconds: 20));
    } on VideoUnplayableException {
      if (i == attempts.length - 1) rethrow;
      await Future<void>.delayed(const Duration(seconds: 2));
    } on TimeoutException {
      throw const FormatException('YouTube terlalu lama merespons. Coba lagi.');
    } on YoutubeExplodeException catch (e) {
      if (!e.toString().contains('403')) rethrow;
      throw const FormatException(
        'YouTube menolak akses ke media (403). Coba lagi atau pilih video dari galeri.',
      );
    } on Error catch (e) {
      if (i < attempts.length - 1) continue;
      throw FormatException(
        sections
            ? 'Potongan video ini belum bisa dibaca (sering terjadi pada video bekas live). '
                  'Pakai "Unduh video penuh" lalu potong di editor.\nDetail: $e'
            : 'Format video dari YouTube belum didukung untuk video ini.\nDetail: $e',
      );
    }
  }
}
