import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/broll_models.dart';
import 'broll_asset_store.dart';
import 'stock_media_service.dart';
import 'video_pipeline.dart';

const _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
const _groqUrl = 'https://api.groq.com/openai/v1';
const _geminiBase = 'https://generativelanguage.googleapis.com/v1beta';
const _geminiModels = <String>[
  'gemini-3.5-flash-lite',
  'gemini-3.1-flash-lite',
  'gemini-3.6-flash',
];

/// Satu segmen subtitle klip (detik relatif 0..durasi).
class BrollSeg {
  final double start;
  final double end;
  final String text;
  const BrollSeg(this.start, this.end, this.text);
}

class BrollWindow {
  final double start;
  final double end;
  const BrollWindow(this.start, this.end);
}

class _BrollAsset {
  final BrollWindow window;
  final File file;
  final bool isVideo;
  final double panX;
  final double panY;
  final double zoom;

  const _BrollAsset(
    this.window,
    this.file,
    this.isVideo, {
    this.panX = 0,
    this.panY = 0,
    this.zoom = 1,
  });
}

String _brollCropFilter({
  required int width,
  required int height,
  required double panX,
  required double panY,
  required double zoom,
}) {
  final z = zoom.clamp(0.5, 3.0);
  final px = panX.clamp(-1.0, 1.0).toStringAsFixed(3);
  final py = panY.clamp(-1.0, 1.0).toStringAsFixed(3);
  final sw = math.max(width, (width * z).round());
  final sh = math.max(height, (height * z).round());
  return 'scale=$sw:$sh:force_original_aspect_ratio=increase,'
      "crop=$width:$height:x='(iw-$width)/2*(1+$px)':y='(ih-$height)/2*(1+$py)'";
}

/// Sisip B-Roll stok (Pexels / Pixabay) ke video, dengan glare gold flash.
/// Port persis dari desktop (broll-insert.ts + broll-glare.ts + cut-video overlay chain).
/// Dijalankan sebagai pass FFmpeg terpisah — tidak mengubah pipeline render inti.
class BrollService {
  final VideoPipeline _pipeline;
  final StockMediaService _stock;
  final http.Client _client;

  BrollService({
    required VideoPipeline pipeline,
    StockMediaService? stock,
    http.Client? client,
  }) : _pipeline = pipeline,
       _client = client ?? http.Client(),
       _stock = stock ?? StockMediaService(client: client);

  /// Rich stock search used by the editable B-roll picker (Pexels → Pixabay).
  Future<List<PexelsMediaResult>> searchPexelsMedia({
    required String pexelsKey,
    String pixabayKey = '',
    required String query,
    PexelsMediaType? type,
    int perPage = 12,
  }) {
    return _stock.searchMedia(
      pexelsKey: pexelsKey,
      pixabayKey: pixabayKey,
      query: query,
      type: type,
      perPage: perPage,
    );
  }

  /// Download a selected stock result. Invalid and oversized responses return
  /// null so the editor can keep the project item without breaking rendering.
  Future<File?> downloadPexelsMedia(PexelsMediaResult media) {
    return _download(
      media.downloadUrl,
      minBytes: media.isVideo ? 80000 : 22000,
      ext: media.isVideo ? 'mp4' : 'jpg',
      provider: media.provider,
    );
  }

  /// Download and normalize a selected result for a timeline window.
  ///
  /// Video is always transcoded without audio; photos are decoded and validated.
  Future<File?> preparePexelsMedia({
    required PexelsMediaResult media,
    required double durationSec,
    double sourceOffsetSec = 0,
  }) async {
    final downloaded = await downloadPexelsMedia(media);
    if (downloaded == null) return null;
    return media.isVideo
        ? _normalizeVideo(
            downloaded,
            durationSec: durationSec,
            sourceOffsetSec: sourceOffsetSec,
          )
        : _normalizePhoto(downloaded);
  }

  /// Composite user-edited B-roll items over [source].
  ///
  /// Invalid, missing, or out-of-range items are skipped. If none are usable,
  /// [source] is returned unchanged. This shape remains suitable for the
  /// existing `beforeSubtitleBurn` callback.
  Future<File> applyBrollItems({
    required File source,
    required List<BrollItem> items,
    void Function(double progress, String label)? onProgress,
  }) async {
    if (!await source.exists() || items.isEmpty) return source;

    final info = await _pipeline.useLocalSource(source);
    final totalSec = info.duration.inMilliseconds / 1000.0;
    if (totalSec <= 0) return source;

    final assets = <_BrollAsset>[];
    final sorted = [...items]
      ..sort((a, b) => a.startSeconds.compareTo(b.startSeconds));
    for (var i = 0; i < sorted.length; i++) {
      final item = sorted[i];
      try {
        final path = item.localPath.trim();
        final start = item.startSeconds.clamp(0.0, totalSec).toDouble();
        final end = item.endSeconds.clamp(start, totalSec).toDouble();
        if (path.isEmpty || end - start < 0.05) continue;
        final input = File(path);
        if (!await input.exists() || await input.length() < 1) continue;

        final isVideo = item.mediaType == BrollMediaType.video;
        File prepared = input;
        if (isVideo) {
          final normalized = await _normalizeVideo(
            input,
            durationSec: end - start,
            sourceOffsetSec: item.sourceOffsetSeconds,
          );
          if (normalized == null) continue;
          prepared = normalized;
        } else {
          final normalized = await _normalizePhoto(input);
          if (normalized == null) continue;
          prepared = normalized;
        }
        assets.add(
          _BrollAsset(
            BrollWindow(start, end),
            prepared,
            isVideo,
            panX: item.panX,
            panY: item.panY,
            zoom: item.zoom,
          ),
        );
        onProgress?.call(
          0.05 + 0.35 * ((i + 1) / sorted.length),
          'Menyiapkan B-Roll ${i + 1}/${sorted.length}…',
        );
      } catch (e) {
        debugPrint('Lewati B-roll invalid: $e');
      }
    }
    if (assets.isEmpty) return source;

    onProgress?.call(0.4, 'Menyusun video B-Roll…');
    final output = await _encode(
      source: source,
      assets: assets,
      glare: null,
      width: info.width > 0 ? info.width : 1080,
      height: info.height > 0 ? info.height : 1920,
      hasAudio: info.hasAudio,
      totalDurationSec: totalSec,
      onProgress: (fraction) => onProgress?.call(
        0.4 + fraction * 0.6,
        'Menyusun video B-Roll… ${(fraction * 100).round()}%',
      ),
    );
    onProgress?.call(1, 'Selesai');
    return output;
  }

  /// Backward-friendly alias for callers using the implementation plan name.
  Future<File> applyBrollFromItems({
    required File source,
    required List<BrollItem> items,
    void Function(double progress, String label)? onProgress,
  }) {
    return applyBrollItems(
      source: source,
      items: items,
      onProgress: onProgress,
    );
  }

  Future<File> applyBroll({
    required File source,
    required String pexelsKey,
    String pixabayKey = '',
    String groqKey = '',
    String geminiKey = '',
    List<BrollSeg> segments = const [],
    List<String>? manualQueries,
    void Function(double progress, String label)? onProgress,
    void Function(List<BrollItem> items)? onItemsReady,
  }) async {
    if (!StockMediaService.hasAnyKey(
      pexelsKey: pexelsKey,
      pixabayKey: pixabayKey,
    )) {
      throw Exception(
        'Butuh Pixabay API key. Isi di Pengaturan.',
      );
    }

    onProgress?.call(0.05, 'Menyiapkan video…');
    final info = await _pipeline.useLocalSource(source);
    final durSec = info.duration.inMilliseconds / 1000.0;
    if (durSec < 20) {
      throw Exception('Video terlalu pendek untuk B-Roll (min 20 detik).');
    }
    final width = info.width > 0 ? info.width : 1080;
    final height = info.height > 0 ? info.height : 1920;

    const hasStock = true;
    final maxPhotos = _maxBrollInsertCount(durSec, hasStock);
    final windows = _pickBrollInsertWindows(
      durationSec: durSec,
      segments: segments,
      photoDurSec: 3.5,
      maxPhotos: maxPhotos,
    );
    if (windows.isEmpty) {
      throw Exception('Durasi tidak cukup untuk menyisipkan B-Roll.');
    }

    // Clip >60s + stock: 1 video pendek 3–5s di slot tengah.
    final allowVideo = durSec > 60 && windows.length >= 2;
    final videoDurSec = 3 + math.Random().nextDouble() * 2;
    final videoSlot = allowVideo ? (windows.length - 1) ~/ 2 : -1;
    if (videoSlot >= 0) {
      final w = windows[videoSlot];
      windows[videoSlot] = BrollWindow(
        w.start,
        math.min(durSec - 0.3, w.start + videoDurSec),
      );
    }

    // Query.
    onProgress?.call(0.12, 'B-roll: AI kata kunci…');
    List<String> queries;
    final manual = (manualQueries ?? [])
        .map((q) => _conditionQuery(q, ''))
        .where((q) => q.length >= 2)
        .toList();
    if (manual.isNotEmpty) {
      queries = [
        for (var i = 0; i < windows.length; i++) manual[i % manual.length],
      ];
    } else {
      queries = await _resolveQueriesWithAi(
        windows: windows,
        segments: segments,
        groqKey: groqKey,
        geminiKey: geminiKey,
      );
    }

    onProgress?.call(0.2, 'B-roll: cari media stok…');
    _stock.resetGate();
    final items = await _downloadMedia(
      queries: queries,
      pexelsKey: pexelsKey,
      pixabayKey: pixabayKey,
      max: windows.length,
      allowVideo: allowVideo,
      videoDurSec: videoDurSec,
      onProgress: (label, i) =>
          onProgress?.call(0.2 + 0.4 * ((i + 1) / windows.length), label),
    );
    if (items.isEmpty) {
      throw Exception(
        'Tidak ada media stok yang bisa diunduh. Cek key/topik.',
      );
    }

    final assets = <_BrollAsset>[];
    final persistedItems = <BrollItem>[];
    final assetStore = BrollAssetStore();
    for (final item in items) {
      final window = windows[item.$3];
      assets.add(_BrollAsset(window, item.$1, item.$2));
      try {
        final id = 'auto_${DateTime.now().microsecondsSinceEpoch}_${item.$3}';
        final persisted = await assetStore.persistDownloadedFile(
          item.$1,
          assetId: id,
        );
        persistedItems.add(
          BrollItem(
            id: id,
            mediaType: item.$2 ? BrollMediaType.video : BrollMediaType.photo,
            source: BrollSource.pexels,
            localPath: persisted.path,
            startSeconds: window.start,
            endSeconds: window.end,
            label: item.$4,
            query: item.$4,
          ),
        );
      } catch (e) {
        debugPrint('B-roll auto tetap dirender tapi gagal disimpan: $e');
      }
    }
    onItemsReady?.call(List<BrollItem>.unmodifiable(persistedItems));

    // Glare clip (cache).
    onProgress?.call(0.62, 'B-roll: siapkan glare…');
    File? glare;
    try {
      glare = await _ensureGlareClip();
    } catch (e) {
      debugPrint('Glare gagal, lanjut tanpa glare: $e');
      glare = null;
    }

    onProgress?.call(0.68, 'Menyusun video B-Roll… 0%');
    final out = await _encode(
      source: source,
      assets: assets,
      glare: glare,
      width: width,
      height: height,
      hasAudio: info.hasAudio,
      totalDurationSec: durSec,
      onProgress: (f) => onProgress?.call(
        (0.68 + f * 0.31).clamp(0.0, 0.99),
        'Menyusun video B-Roll… ${(f * 100).round()}%',
      ),
    );
    onProgress?.call(1.0, 'Selesai');
    return out;
  }

  // ── Windows (port pickBrollInsertWindows) ─────────────────────────────────
  int _maxBrollInsertCount(double durationSec, bool hasStock) {
    final duration = math.max(0.0, durationSec);
    if (duration < 20) return 0;
    final interval = math.max(duration * 0.1, 5.5);
    final first = duration * 0.1;
    final last = duration * 0.9;
    var n = 0;
    for (var t = first; t <= last + 1e-6; t += interval) {
      n += 1;
    }
    n = math.min(10, math.max(1, n));
    if (!hasStock) return math.min(n, duration < 35 ? 1 : 2);
    return n;
  }

  List<BrollWindow> _pickBrollInsertWindows({
    required double durationSec,
    required List<BrollSeg> segments,
    double photoDurSec = 3.5,
    int maxPhotos = 2,
  }) {
    final duration = math.max(0.0, durationSec);
    final photoDur = math.min(5.0, math.max(2.5, photoDurSec));
    if (duration < 20) return [];
    final maxP = math.min(10, math.max(1, maxPhotos));

    final marginStart = math.min(12.0, duration * 0.1);
    final marginEnd = math.min(8.0, duration * 0.1);
    final earliest = marginStart;
    final latest = math.max(
      earliest + photoDur + 0.5,
      duration - marginEnd - photoDur,
    );
    if (latest <= earliest) return [];

    final segs = segments.where((s) => s.end > s.start).toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    // Kandidat = AWAL kalimat (saat kata mulai diucapkan), bukan akhir, supaya
    // b-roll muncul pas frasa/kata terkait mulai terdengar.
    final segStarts = <double>[];
    final candidates = <double>[];
    for (final s in segs) {
      final t = s.start;
      if (t >= earliest && t <= latest) {
        final r = double.parse(t.toStringAsFixed(2));
        candidates.add(r);
        segStarts.add(r);
      }
    }
    segStarts.sort();
    if (candidates.length < maxP) {
      for (var i = 1; i <= maxP + 1; i++) {
        final t = earliest + (latest - earliest) * i / (maxP + 1);
        candidates.add(double.parse(t.toStringAsFixed(2)));
      }
    }

    final uniq = candidates.toSet().toList()..sort();
    final picked = <double>[];
    final minGap = math.max(duration * 0.1, photoDur + 1.5);
    final targets = [
      for (var i = 0; i < maxP; i++)
        earliest + (latest - earliest) * (i + 1) / (maxP + 1),
    ];

    for (final target in targets) {
      double? best;
      var bestDist = double.infinity;
      for (final c in uniq) {
        if (picked.any((p) => (p - c).abs() < minGap)) continue;
        final d = (c - target).abs();
        if (d < bestDist) {
          bestDist = d;
          best = c;
        }
      }
      if (best == null) {
        if (!picked.any((p) => (p - target).abs() < minGap)) {
          best = double.parse(target.toStringAsFixed(2));
        }
      }
      if (best != null) picked.add(best);
    }

    picked.sort();
    // Snap tiap start ke AWAL kalimat terdekat (≤1.5s) supaya b-roll jatuh tepat
    // di batas frasa (di katanya), lalu jaga tidak overlap antar window.
    final result = <BrollWindow>[];
    var prevEnd = -1.0;
    for (final p in picked.take(maxP)) {
      var start = p;
      double? bestSeg;
      var bestDist = double.infinity;
      for (final ss in segStarts) {
        final d = (ss - start).abs();
        if (d < bestDist) {
          bestDist = d;
          bestSeg = ss;
        }
      }
      if (bestSeg != null && bestDist <= 1.5) start = bestSeg;
      if (start < prevEnd + 0.3) start = prevEnd + 0.3;
      final end = math.min(duration - 0.3, start + photoDur);
      if (end - start >= 2.2) {
        result.add(
          BrollWindow(
            double.parse(start.toStringAsFixed(2)),
            double.parse(end.toStringAsFixed(2)),
          ),
        );
        prevEnd = end;
      }
    }
    return result;
  }

  // ── AI query (port resolveBrollQueriesWithAi) ─────────────────────────────
  String _snippetAround(
    List<BrollSeg> segments,
    BrollWindow w, {
    double pad = 6,
  }) {
    final from = math.max(0.0, w.start - pad);
    final to = w.end + pad;
    final s = segments
        .where((s) => s.end >= from && s.start <= to)
        .map((s) => s.text.trim())
        .where((t) => t.isNotEmpty)
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return s.length > 400 ? s.substring(0, 400) : s;
  }

  Future<List<String>> _resolveQueriesWithAi({
    required List<BrollWindow> windows,
    required List<BrollSeg> segments,
    required String groqKey,
    required String geminiKey,
  }) async {
    final scenes = [
      for (var i = 0; i < windows.length; i++)
        (
          index: i + 1,
          start: windows[i].start,
          end: windows[i].end,
          subtitle: _snippetAround(segments, windows[i]).isEmpty
              ? '(empty)'
              : _snippetAround(segments, windows[i]),
        ),
    ];

    final userPrompt =
        'For each scene, infer the TOPIC the speaker is talking about, then write ONE English stock-photo search query (3–6 words) that visually matches that topic.\n'
        'Do NOT search a single literal word. Search the conclusion/meaning.\n'
        'Examples:\n'
        '- Finance slang "saham gorengan" / "crypto gorengan" / "jangan beli gorengan" → "risky stock market chart" (NOT fried food).\n'
        '- Sports talk → "soccer football match stadium" (NOT finance).\n'
        '- Real cooking/food talk → "fried food cooking kitchen".\n'
        '- Translate Indonesian ideas to English search terms (makanan→food, olahraga→sports, investasi→investment).\n'
        '- Match the scene topic only — never force finance/stocks unless the scene is about money/investing.\n'
        '- No person names, no illustration/vector/clipart.\n'
        'Reply JSON only: {"queries":["risky stock market chart","soccer match stadium"]}\n\n'
        '${scenes.map((s) => 'Scene ${s.index} (${s.start.toStringAsFixed(1)}s–${s.end.toStringAsFixed(1)}s):\n${s.subtitle}').join('\n\n')}';

    List<String> finalize(List<String> list) {
      final out = <String>[];
      for (var i = 0; i < list.length; i++) {
        final hint = scenes.isNotEmpty
            ? (i < scenes.length ? scenes[i].subtitle : scenes[0].subtitle)
            : '';
        final q = _conditionQuery(list[i], hint);
        if (q.length >= 2) out.add(q);
      }
      return out.take(windows.length).toList();
    }

    if (groqKey.trim().isNotEmpty) {
      final list2 = await _groqChat(
        groqKey,
        model: 'openai/gpt-oss-20b',
        maxTokens: 500,
        jsonMode: true,
        messages: [
          {
            'role': 'system',
            'content':
                'Reply JSON only. Each query must be an English visual conclusion of the scene topic, not a literal single word.',
          },
          {'role': 'user', 'content': userPrompt},
        ],
      );
      final f2 = finalize(list2);
      if (f2.isNotEmpty) return f2;
    }

    // 3) Gemini.
    if (geminiKey.trim().isNotEmpty) {
      for (final model in _geminiModels) {
        final list = await _geminiJson(geminiKey, model, userPrompt);
        if (list == null) continue; // 404/400 → next model.
        final f = finalize(list);
        if (f.isNotEmpty) return f;
      }
    }

    // 4) Heuristic.
    return _buildIllustrationQueries(windows: windows, segments: segments);
  }

  Future<List<String>> _groqChat(
    String key, {
    required String model,
    required int maxTokens,
    required bool jsonMode,
    required List<Map<String, String>> messages,
  }) async {
    try {
      final body = <String, dynamic>{
        'model': model,
        'temperature': 0.2,
        'max_tokens': maxTokens,
        'messages': messages,
      };
      if (jsonMode) body['response_format'] = {'type': 'json_object'};
      final res = await _client
          .post(
            Uri.parse('$_groqUrl/chat/completions'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $key',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 45));
      if (res.statusCode != 200) return [];
      final content = (jsonDecode(res.body)['choices'] as List?)
          ?.first?['message']?['content'];
      return _parseQueriesJson(content?.toString() ?? '');
    } catch (e) {
      debugPrint('B-roll Groq ($model) gagal: $e');
      return [];
    }
  }

  Future<List<String>?> _geminiJson(
    String key,
    String model,
    String prompt,
  ) async {
    try {
      final res = await _client
          .post(
            Uri.parse(
              '$_geminiBase/models/${Uri.encodeComponent(model)}:generateContent?key=${Uri.encodeComponent(key)}',
            ),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': prompt},
                  ],
                },
              ],
              'generationConfig': {
                'temperature': 0.2,
                'responseMimeType': 'application/json',
              },
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (res.statusCode == 404 || res.statusCode == 400) return null;
      if (res.statusCode != 200) return [];
      final parts =
          (jsonDecode(res.body)['candidates'] as List?)
                  ?.first?['content']?['parts']
              as List?;
      final buf = StringBuffer();
      for (final p in parts ?? []) {
        final t = (p as Map)['text'];
        if (t is String) buf.write(t);
      }
      return _parseQueriesJson(buf.toString());
    } catch (e) {
      debugPrint('B-roll Gemini ($model) gagal: $e');
      return [];
    }
  }

  List<String> _parseQueriesJson(String raw) {
    List<String>? extract(String s) {
      try {
        final map = jsonDecode(s);
        final list = (map['queries'] as List?);
        if (list == null) return null;
        return list
            .map((e) => e.toString().replaceAll(RegExp(r'\s+'), ' ').trim())
            .where((e) => e.length >= 2)
            .take(10)
            .toList();
      } catch (_) {
        return null;
      }
    }

    final direct = extract(raw);
    if (direct != null) return direct;
    final m = RegExp(r'\{[\s\S]*\}').firstMatch(raw);
    if (m != null) {
      final r = extract(m.group(0)!);
      if (r != null) return r;
    }
    return [];
  }

  // ── Query conditioning (port conditionBrollSearchQuery) ───────────────────
  static const _stop = <String>{
    'yang',
    'dan',
    'atau',
    'untuk',
    'dengan',
    'dari',
    'pada',
    'ini',
    'itu',
    'ada',
    'adalah',
    'sudah',
    'akan',
    'bisa',
    'tentang',
    'karena',
    'jika',
    'jadi',
    'juga',
    'oleh',
    'para',
    'suatu',
    'sebagai',
    'lebih',
    'sangat',
    'tidak',
    'belum',
    'masih',
    'hanya',
    'harus',
    'boleh',
    'kita',
    'kamu',
    'mereka',
    'saya',
    'dia',
    'orang',
    'orangnya',
    'terus',
    'nah',
    'oke',
    'okay',
  };

  static const _topicVisualEn = <String, String>{
    'finance': 'stock market trading chart',
    'sports': 'athletes competing in stadium',
    'food': 'fresh food cooking kitchen',
    'tech': 'technology laptop workspace',
    'health': 'healthy lifestyle wellness',
    'travel': 'travel destination landscape',
    'education': 'students learning classroom',
    'gaming': 'gaming setup RGB desk',
    'music': 'musician performing on stage',
    'general': 'people lifestyle conversation',
  };

  static const _idToEn = <String, String>{
    'makanan': 'food',
    'minuman': 'drink',
    'masak': 'cooking',
    'olahraga': 'sports',
    'sepakbola': 'soccer',
    'bola': 'soccer',
    'basket': 'basketball',
    'saham': 'stocks',
    'investasi': 'investment',
    'crypto': 'cryptocurrency',
    'kripto': 'cryptocurrency',
    'trading': 'trading',
    'uang': 'money',
    'bisnis': 'business',
    'teknologi': 'technology',
    'kesehatan': 'health',
    'wisata': 'travel',
    'liburan': 'vacation',
    'belajar': 'learning',
    'sekolah': 'school',
    'musik': 'music',
    'lagu': 'song',
    'game': 'gaming',
    'rumah': 'house',
    'mobil': 'car',
    'properti': 'real estate',
    'emas': 'gold',
    'grafik': 'chart',
    'pasar': 'market',
    'kerja': 'work',
    'kantor': 'office',
    'meeting': 'meeting',
    'rapat': 'meeting',
    'family': 'family',
    'keluarga': 'family',
    'anak': 'children',
    'wanita': 'woman',
    'pria': 'man',
  };

  String _detectTopic(String text) {
    final t = text.toLowerCase();
    if (RegExp(
      r'\b(saham|crypto|kripto|investasi|invest|trading|trader|pasar\s*modal|bursa|portofolio|portfolio|emiten|ipo|forex|bitcoin|ethereum|dividen|reksadana|obligasi|candlestick|broker|aset|cuanki|cuan)\b',
    ).hasMatch(t)) {
      return 'finance';
    }
    if (RegExp(
      r'\b(olahraga|sport|sepak\s*bola|football|soccer|basket|badminton|tenis|tennis|lari|marathon|gym|fitness|bola|pertandingan|atlet|champion|liga)\b',
    ).hasMatch(t)) {
      return 'sports';
    }
    if (RegExp(
          r'\b(masak|memasak|resep|kuliner|restoran|makanan|minuman|kopi|teh|nasi|ayam|bakso|mie|dessert|chef|dapur)\b',
        ).hasMatch(t) ||
        (RegExp(r'\bgorengan\b').hasMatch(t) &&
            !RegExp(r'\b(saham|crypto|kripto|investasi)\b').hasMatch(t))) {
      return 'food';
    }
    if (RegExp(
      r'\b(teknologi|technology|software|coding|programmer|ai|artificial|gadget|smartphone|laptop|startup\s*tech)\b',
    ).hasMatch(t)) {
      return 'tech';
    }
    if (RegExp(
      r'\b(kesehatan|health|dokter|rumah\s*sakit|obat|olahraga\s*ringan|mental\s*health|yoga)\b',
    ).hasMatch(t)) {
      return 'health';
    }
    if (RegExp(
      r'\b(travel|wisata|liburan|vacation|hotel|pesawat|airport|pantai|beach|gunung|trip)\b',
    ).hasMatch(t)) {
      return 'travel';
    }
    if (RegExp(
      r'\b(belajar|sekolah|kuliah|universitas|edukasi|education|guru|murid|student)\b',
    ).hasMatch(t)) {
      return 'education';
    }
    if (RegExp(
      r'\b(game|gaming|esport|console|mobile\s*legends|valorant|gamer)\b',
    ).hasMatch(t)) {
      return 'gaming';
    }
    if (RegExp(
      r'\b(musik|music|lagu|konser|gitar|piano|podcast\s*musik|band)\b',
    ).hasMatch(t)) {
      return 'music';
    }
    return 'general';
  }

  bool _looksEnglish(String q) {
    final words = q
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.length < 2) return false;
    final ascii = words
        .where((w) => RegExp(r"^[a-zA-Z0-9'-]+$").hasMatch(w))
        .length;
    return ascii / words.length >= 0.7;
  }

  String _stripNoise(String q) {
    var s = q
        .replaceAll(
          RegExp(r'\b(flat\s+)?illustration\b', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b(vector|clipart|cartoon|pngtree|watermark)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return s.length > 80 ? s.substring(0, 80) : s;
  }

  String _conditionQuery(String raw, String subtitleHint) {
    final hint = '$raw $subtitleHint';
    final topic = _detectTopic(hint);
    var q = raw.replaceAll(RegExp(r'\s+'), ' ').trim();

    if (topic == 'finance') {
      q = q
          .replaceAll(
            RegExp(
              r'\b(saham|crypto|kripto)\s+gorengan\b',
              caseSensitive: false,
            ),
            'risky volatile stocks',
          )
          .replaceAll(
            RegExp(r'\bgorengan\b', caseSensitive: false),
            'risky penny stocks',
          )
          .replaceAll(
            RegExp(
              r'\b(fried food|street food|fritter)\b',
              caseSensitive: false,
            ),
            'risky stocks chart',
          );
    }

    if (_looksEnglish(q)) {
      final cleaned = _stripNoise(q);
      return cleaned.length >= 3 ? cleaned : _topicVisualEn[topic]!;
    }

    final tokens = q
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
        .split(RegExp(r'\s+'))
        .map((t) => t.trim())
        .where((t) => t.length >= 2 && !_stop.contains(t.toLowerCase()))
        .toList();

    final mapped = <String>[];
    for (final t in tokens) {
      final low = t.toLowerCase();
      if (topic == 'finance' && (low == 'gorengan' || low == 'goreng')) {
        if (!mapped.contains('stocks')) {
          mapped.addAll(['risky', 'stocks']);
        }
        continue;
      }
      if (topic == 'finance' &&
          RegExp(
            r'^(makanan|nasi|ayam|bakso|mie|kopi|teh)$',
            caseSensitive: false,
          ).hasMatch(low)) {
        continue;
      }
      final en = _idToEn[low];
      if (en != null) {
        for (final p in en.split(' ')) {
          if (!mapped.any((x) => x.toLowerCase() == p.toLowerCase())) {
            mapped.add(p);
          }
        }
      } else if (RegExp(r'^[a-zA-Z]+$').hasMatch(t)) {
        if (!mapped.any((x) => x.toLowerCase() == low)) mapped.add(t);
      }
      if (mapped.length >= 5) break;
    }

    final joined = _stripNoise(mapped.join(' '));
    if (joined.isEmpty || joined.split(RegExp(r'\s+')).length < 2) {
      return _topicVisualEn[topic]!;
    }
    if (topic != 'general' && topic != 'finance' && mapped.length <= 1) {
      return _topicVisualEn[topic]!;
    }
    return joined;
  }

  List<String> _conceptWords(String text, {int max = 5}) {
    final words = text
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
        .split(RegExp(r'\s+'))
        .map((w) => w.trim())
        .where(
          (w) =>
              w.length >= 4 &&
              !_stop.contains(w.toLowerCase()) &&
              !RegExp(r'^\d+$').hasMatch(w),
        )
        .toList();
    final out = <String>[];
    for (final w in words) {
      if (out.any((x) => x.toLowerCase() == w.toLowerCase())) continue;
      out.add(w);
      if (out.length >= max) break;
    }
    return out;
  }

  List<String> _buildIllustrationQueries({
    required List<BrollWindow> windows,
    required List<BrollSeg> segments,
  }) {
    final queries = <String>[];
    for (final w in windows) {
      final around = _snippetAround(segments, w);
      final topic = _detectTopic(around);
      final concepts = _conceptWords(around, max: 5);
      final fromConcepts = _conditionQuery(concepts.join(' '), around);
      final topicDefault = _topicVisualEn[topic]!;
      final useTopic =
          topic != 'general' &&
          (fromConcepts == _topicVisualEn['general'] ||
              fromConcepts.split(RegExp(r'\s+')).length < 2 ||
              (topic == 'finance' &&
                  RegExp(
                    r'food|cook|kitchen|fried',
                    caseSensitive: false,
                  ).hasMatch(fromConcepts)));
      queries.add(
        useTopic
            ? topicDefault
            : (fromConcepts.isEmpty ? topicDefault : fromConcepts),
      );
    }
    return queries.isNotEmpty ? queries : [_topicVisualEn['general']!];
  }

  // ── Media download (port downloadBrollMedia, Pexels → Pixabay) ─────────────
  Future<List<(File, bool, int, String)>> _downloadMedia({
    required List<String> queries,
    required String pexelsKey,
    required String pixabayKey,
    required int max,
    required bool allowVideo,
    required double videoDurSec,
    void Function(String label, int i)? onProgress,
  }) async {
    final out = <(File, bool, int, String)>[];
    final videoSlot = allowVideo && max >= 2 ? (max - 1) ~/ 2 : -1;
    var usedVideo = false;
    final usedUrls = <String>{}; // hindari foto yang sama muncul berulang.

    for (var i = 0; i < max; i++) {
      final query = i < queries.length
          ? queries[i]
          : (queries.isNotEmpty ? queries.last : 'investasi');
      (File, bool)? got;

      if (!usedVideo && i == videoSlot) {
        onProgress?.call('B-roll: unduh video stok (${i + 1}/$max)…', i);
        final results = await _stock.searchMedia(
          pexelsKey: pexelsKey,
          pixabayKey: pixabayKey,
          query: query,
          type: PexelsMediaType.video,
          perPage: 6,
        );
        for (final media in results.take(6)) {
          final raw = await _download(
            media.downloadUrl,
            minBytes: 80000,
            ext: 'mp4',
            provider: media.provider,
          );
          if (raw == null) continue;
          final muted = await _muteTrim(raw, videoDurSec);
          if (muted != null) {
            got = (muted, true);
            usedVideo = true;
            break;
          }
        }
      }

      if (got == null) {
        onProgress?.call('B-roll: unduh foto stok (${i + 1}/$max)…', i);
        final results = await _stock.searchMedia(
          pexelsKey: pexelsKey,
          pixabayKey: pixabayKey,
          query: query,
          type: PexelsMediaType.photo,
          perPage: 15,
        );
        for (final media in results) {
          final u = media.downloadUrl;
          if (usedUrls.contains(u)) continue;
          final f = await _download(
            u,
            minBytes: 22000,
            ext: 'jpg',
            provider: media.provider,
          );
          if (f != null) {
            usedUrls.add(u);
            got = (f, false);
            break;
          }
        }
      }

      if (got != null) out.add((got.$1, got.$2, i, query));
    }
    return out;
  }

  Future<File?> _muteTrim(File input, double dur) async {
    return _normalizeVideo(input, durationSec: dur);
  }

  Future<File?> _normalizeVideo(
    File input, {
    required double durationSec,
    double sourceOffsetSec = 0,
  }) async {
    try {
      final dir = await getTemporaryDirectory();
      final out = File(
        '${dir.path}/broll_vid_${DateTime.now().microsecondsSinceEpoch}.mp4',
      );
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-ss',
        math.max(0, sourceOffsetSec).toStringAsFixed(3),
        '-i',
        input.path,
        '-t',
        math.max(0.05, durationSec).toStringAsFixed(3),
        '-an',
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '23',
        '-pix_fmt',
        'yuv420p',
        '-movflags',
        '+faststart',
        out.path,
      ]);
      final rc = await session.getReturnCode();
      if (rc != null && rc.isValueSuccess() && await out.exists()) return out;
      return null;
    } catch (e) {
      debugPrint('Normalisasi video B-Roll gagal: $e');
      return null;
    }
  }

  Future<File?> _normalizePhoto(File input) async {
    try {
      final dir = await getTemporaryDirectory();
      final out = File(
        '${dir.path}/broll_img_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i',
        input.path,
        '-frames:v',
        '1',
        '-q:v',
        '2',
        out.path,
      ]);
      final rc = await session.getReturnCode();
      if (rc != null &&
          rc.isValueSuccess() &&
          await out.exists() &&
          await out.length() > 0) {
        return out;
      }
      return null;
    } catch (e) {
      debugPrint('Normalisasi foto B-Roll gagal: $e');
      return null;
    }
  }

  Future<File?> _download(
    String url, {
    required int minBytes,
    required String ext,
    StockProvider? provider,
  }) async {
    try {
      final resolved =
          provider ??
          StockMediaService.downloadProvider(url) ??
          StockProvider.pexels;
      final res = await _client
          .get(
            Uri.parse(url),
            headers: {
              'User-Agent': _userAgent,
              'Referer': StockMediaService.refererFor(resolved),
            },
          )
          .timeout(const Duration(seconds: 45));
      if (res.statusCode != 200 || res.bodyBytes.length < minBytes) return null;
      if (res.bodyBytes.length > 18000000) return null;
      final dir = await getTemporaryDirectory();
      final f = File(
        '${dir.path}/broll_${DateTime.now().microsecondsSinceEpoch}.$ext',
      );
      await f.writeAsBytes(res.bodyBytes, flush: true);
      return f;
    } catch (e) {
      debugPrint('Download B-Roll gagal: $e');
      return null;
    }
  }

  // ── Glare clip (port broll-glare.ts) ──────────────────────────────────────
  Future<File> _ensureGlareClip() async {
    final dir = await getTemporaryDirectory();
    final out = File('${dir.path}/broll-glare-ii-gold-v4.mp4');
    if (await out.exists()) {
      final st = await out.stat();
      if (st.size > 8000) return out;
    }
    const env = r'if(lt(N\,5)\,N/5\,if(lt(N\,9)\,1\,max(0\,1-(N-9)/8)))';
    const fall =
        r'exp(-pow(hypot((X-410)/(90+220*min(1\,N/6))\,(Y-480)/(220+420*min(1\,N/6)))\,2))';
    const core =
        r'exp(-pow(hypot((X-430)/(50+80*min(1\,N/6))\,(Y-480)/(180+300*min(1\,N/6)))\,2))';
    final vf =
        'format=gbrp,'
        'geq='
        "r='min(255\\,(255*$fall+255*$core)*$env)':"
        "g='min(255\\,(200*$fall+245*$core)*$env)':"
        "b='min(255\\,(8*$fall+35*$core)*$env)',"
        'gblur=sigma=28,format=yuv420p';

    final session = await FFmpegKit.executeWithArguments([
      '-hide_banner',
      '-loglevel',
      'error',
      '-y',
      '-f',
      'lavfi',
      '-i',
      'color=c=black:s=540x960:d=0.55:r=30',
      '-vf',
      vf,
      '-an',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-crf',
      '18',
      '-pix_fmt',
      'yuv420p',
      out.path,
    ]);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess() || !await out.exists()) {
      throw Exception('glare gen gagal');
    }
    return out;
  }

  // ── Encode overlays (port appendBrollOverlayChains) ───────────────────────
  int _toEven(int n) => math.max(2, (n ~/ 2) * 2);

  Future<File> _encode({
    required File source,
    required List<_BrollAsset> assets,
    required File? glare,
    required int width,
    required int height,
    required bool hasAudio,
    double totalDurationSec = 0,
    void Function(double fraction)? onProgress,
  }) async {
    final dir = await getTemporaryDirectory();
    final output = File(
      '${dir.path}/klippod_broll_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );
    final w = _toEven(width);
    final h = _toEven(height);
    const glareDur = 0.55;
    const fadeIn = 0.4;
    const fps = 30;

    final args = <String>['-y', '-i', source.path];
    for (final a in assets) {
      args.addAll(['-i', a.file.path]); // TANPA -loop (seperti desktop).
    }
    final glareIdx = glare != null ? 1 + assets.length : -1;
    if (glare != null) args.addAll(['-i', glare.path]);

    final chains = <String>[];
    var mapLabel = '0:v';

    for (var i = 0; i < assets.length; i++) {
      final p = assets[i];
      final dur = math.max(2.2, p.window.end - p.window.start);
      final inIdx = 1 + i;
      final br = 'br$i';
      final mixed = 'brm$i';
      final startS = p.window.start.toStringAsFixed(3);
      final crop = _brollCropFilter(
        width: w,
        height: h,
        panX: p.panX,
        panY: p.panY,
        zoom: p.zoom,
      );
      if (p.isVideo) {
        chains.add(
          '[$inIdx:v]$crop,format=rgba,'
          'trim=duration=${dur.toStringAsFixed(2)},setpts=PTS-STARTPTS,'
          'fade=t=in:st=0:d=${fadeIn.toStringAsFixed(2)}:alpha=1,'
          'setpts=PTS-STARTPTS+$startS/TB[$br]',
        );
      } else {
        final frames = math.max(2, (dur * fps).round());
        final zoomIn = i % 2 == 0;
        final zExpr = zoomIn
            ? 'min(1.12\\,1+0.12*on/$frames)'
            : 'max(1\\,1.12-0.12*on/$frames)';
        chains.add(
          '[$inIdx:v]$crop,'
          "zoompan=z='$zExpr':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=$frames:s=${w}x$h:fps=$fps,"
          'format=rgba,fade=t=in:st=0:d=${fadeIn.toStringAsFixed(2)}:alpha=1,'
          'setpts=PTS-STARTPTS+$startS/TB[$br]',
        );
      }
      final endS = p.window.end.toStringAsFixed(3);
      chains.add(
        "[$mapLabel][$br]overlay=0:0:format=auto:enable='between(t,$startS,$endS)'[$mixed]",
      );
      mapLabel = mixed;
    }

    if (glareIdx >= 0 && assets.isNotEmpty) {
      final n = assets.length;
      final gLabels = [for (var i = 0; i < n; i++) 'bg$i'];
      if (n == 1) {
        chains.add(
          '[$glareIdx:v]scale=$w:$h:flags=fast_bilinear,format=yuv420p[${gLabels[0]}]',
        );
      } else {
        chains.add(
          '[$glareIdx:v]scale=$w:$h:flags=fast_bilinear,format=yuv420p,split=$n'
          '${gLabels.map((l) => '[$l]').join()}',
        );
      }
      for (var i = 0; i < n; i++) {
        final p = assets[i];
        final t0 = p.window.start;
        final t1 = p.window.start + glareDur;
        final shifted = 'bgs$i';
        final blended = 'brgl$i';
        chains.add(
          '[${gLabels[i]}]setpts=PTS+${t0.toStringAsFixed(3)}/TB[$shifted]',
        );
        chains.add(
          "[$mapLabel][$shifted]blend=all_mode=screen:enable='between(t\\,${t0.toStringAsFixed(3)}\\,${t1.toStringAsFixed(3)})'[$blended]",
        );
        mapLabel = blended;
      }
    }

    args.addAll(['-filter_complex', chains.join(';'), '-map', '[$mapLabel]']);
    if (hasAudio) {
      args.addAll(['-map', '0:a', '-c:a', 'copy']);
    } else {
      args.add('-an');
    }
    args.addAll([
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      '-movflags',
      '+faststart',
      output.path,
    ]);

    debugPrint('FFmpeg B-Roll: ${args.join(' ')}');
    final totalMs = totalDurationSec * 1000;
    final completer = Completer<File>();
    await FFmpegKit.executeWithArgumentsAsync(
      args,
      (session) async {
        final rc = await session.getReturnCode();
        if (rc == null || !rc.isValueSuccess()) {
          final logs = (await session.getAllLogsAsString()) ?? '';
          final tail = logs.length > 700
              ? logs.substring(logs.length - 700)
              : logs;
          completer.completeError(Exception('B-Roll gagal: $tail'));
        } else {
          completer.complete(output);
        }
      },
      null,
      (stats) {
        if (onProgress != null && totalMs > 0) {
          final f = (stats.getTime() / totalMs).clamp(0.0, 1.0);
          onProgress(f);
        }
      },
    );
    return completer.future;
  }
}

final brollServiceProvider = Provider<BrollService>(
  (ref) => BrollService(
    pipeline: ref.read(videoPipelineProvider),
    stock: ref.read(stockMediaServiceProvider),
  ),
);
