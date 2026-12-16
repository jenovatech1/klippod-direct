import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/thread_models.dart';
import '../utils/thread_text.dart';
import 'stock_media_service.dart';

const _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
const _groqUrl = 'https://api.groq.com/openai/v1';
const _geminiBase = 'https://generativelanguage.googleapis.com/v1beta';
const _geminiModels = <String>[
  'gemini-3.5-flash-lite',
  'gemini-3.1-flash-lite',
  'gemini-3.6-flash',
];
const _groqChatModel = 'openai/gpt-oss-20b';

/// Layanan generate thread (Link → Thread & Video → Thread) + kumpul gambar.
class ThreadService {
  final http.Client _client;
  final StockMediaService _stock;

  ThreadService({http.Client? client, StockMediaService? stock})
    : _client = client ?? http.Client(),
      _stock = stock ?? StockMediaService(client: client);

  // ── LINK → THREAD ──────────────────────────────────────────────────────────
  Future<ThreadResult> generateFromLink({
    required String url,
    required String groqKey,
    required String geminiKey,
    required String pexelsKey,
    String pixabayKey = '',
    void Function(String stage)? onStage,
  }) async {
    final hasGroq = groqKey.trim().isNotEmpty;
    final hasGemini = geminiKey.trim().isNotEmpty;
    if (!hasGroq && !hasGemini) {
      throw Exception(threadNoKeyMsg);
    }

    onStage?.call('Membaca sumber…');
    _Article article;
    try {
      article = await _fetchArticle(url).timeout(const Duration(seconds: 30));
    } catch (_) {
      throw Exception('Artikel tidak bisa dibaca. Coba tautan publik lain atau gunakan video.');
    }

    onStage?.call('Menulis thread…');
    final prompt = buildLinkArticleThreadPrompt(
      url: article.url,
      title: article.title,
      text: article.text,
    );

    final errors = <Object>[];
    List<ThreadClipItem> threads = [];
    String provider = 'Local';

    // Groq chat
    if (hasGroq && threads.isEmpty) {
      try {
        final txt = await _groqChat(
          groqKey,
          system: 'Balas hanya JSON valid untuk thread X.',
          user: prompt,
        );
        threads = normalizeThreadPayload(parseJsonLoose(txt), limit: 1);
        if (threads.isNotEmpty) provider = 'Groq';
      } catch (e) {
        errors.add(e);
      }
    }
    // Gemini
    if (hasGemini && threads.isEmpty) {
      try {
        final txt = await _gemini(geminiKey, prompt);
        threads = normalizeThreadPayload(parseJsonLoose(txt), limit: 1);
        if (threads.isNotEmpty) provider = 'Gemini';
      } catch (e) {
        errors.add(e);
      }
    }

    if (threads.isEmpty) {
      final summary = summarizeThreadAiFailure(errors);
      if (summary.stop) throw Exception(summary.message);
      // Fallback heuristik lokal dari artikel.
      threads = [_heuristicFromArticle(article)];
      provider = 'Local';
    }

    // Judul default + Sumber.
    final domain = _domainOf(article.url);
    var t = threads.first;
    var title = t.title.trim().isEmpty
        ? (article.title.length > 100
              ? article.title.substring(0, 100)
              : article.title)
        : t.title;
    t = t.copyWith(
      title: title,
      longText: _appendSumber(t.longText, domain),
      shortText: _appendSumber(t.shortText, domain),
    );

    // Kumpul gambar.
    onStage?.call('Cari gambar…');
    final queries = _visualQueries(article);
    final scenes = await _collectImages(
      articleImages: article.imageUrls,
      queries: queries,
      pexelsKey: pexelsKey,
      pixabayKey: pixabayKey,
      max: 12,
    );
    t = t.copyWith(scenes: scenes);

    return ThreadResult(threads: [t], provider: provider);
  }

  // ── VIDEO → THREAD ──────────────────────────────────────────────────────────
  Future<ThreadResult> generateFromTranscript({
    required String transcript,
    String? videoPath,
    double? clipStart,
    double? clipEnd,
    required String groqKey,
    required String geminiKey,
    required String pexelsKey,
    String pixabayKey = '',
    bool preferGemini = false,
    void Function(String stage)? onStage,
  }) async {
    final hasGroq = groqKey.trim().isNotEmpty;
    final hasGemini = geminiKey.trim().isNotEmpty;
    if (!hasGroq && !hasGemini) {
      throw Exception(threadNoKeyMsg);
    }
    if (transcript.trim().isEmpty) {
      throw Exception('Transkrip kosong.');
    }

    onStage?.call('Menulis thread…');
    final maxThreads = clipStart != null ? 1 : 5;
    final system = buildThreadSystemPrompt();
    final user = buildThreadUserPrompt(
      transcript: _trimTranscript(transcript),
      clipStart: clipStart,
      clipEnd: clipEnd,
      maxThreads: maxThreads,
    );

    final errors = <Object>[];
    List<ThreadClipItem> threads = [];
    String provider = 'Local';

    Future<void> tryGroq() async {
      final txt = await _groqChat(groqKey, system: system, user: user);
      final r = normalizeThreadPayload(
        parseJsonLoose(txt),
        forceStart: clipStart,
        forceEnd: clipEnd,
        limit: maxThreads,
      );
      if (r.isNotEmpty) {
        threads = r;
        provider = 'Groq';
      }
    }

    Future<void> tryGemini() async {
      final txt = await _gemini(geminiKey, '$system\n\n$user');
      final r = normalizeThreadPayload(
        parseJsonLoose(txt),
        forceStart: clipStart,
        forceEnd: clipEnd,
        limit: maxThreads,
      );
      if (r.isNotEmpty) {
        threads = r;
        provider = 'Gemini';
      }
    }

    final order = preferGemini
        ? [if (hasGemini) tryGemini, if (hasGroq) tryGroq]
        : [if (hasGroq) tryGroq, if (hasGemini) tryGemini];
    for (final step in order) {
      if (threads.isNotEmpty) break;
      try {
        await step();
      } catch (e) {
        errors.add(e);
      }
    }

    if (threads.isEmpty) {
      final summary = summarizeThreadAiFailure(errors);
      if (summary.stop) throw Exception(summary.message);
      throw Exception(errors.isEmpty
          ? 'Gagal generate thread.'
          : errors.first.toString());
    }

    // Scene: frame video + foto stok (Pixabay → Pexels).
    onStage?.call('Ambil gambar scene…');
    final result = <ThreadClipItem>[];
    for (final th in threads) {
      final scenes = <ThreadScene>[];
      if (videoPath != null && File(videoPath).existsSync()) {
        for (final sec in th.sceneSecs.take(4)) {
          final f = await _extractFrame(videoPath, sec);
          if (f != null) {
            scenes.add(ThreadScene(
              timeSec: sec,
              path: f.path,
              source: ThreadSceneSource.article,
            ));
          }
        }
      }
      // Foto stok berdasarkan judul+isi.
      if (StockMediaService.hasAnyKey(
        pexelsKey: pexelsKey,
        pixabayKey: pixabayKey,
      )) {
        final q = _keywordsFrom('${th.title} ${th.shortText}');
        final urls = await _stock.searchPhotos(
          pexelsKey: pexelsKey,
          pixabayKey: pixabayKey,
          query: q,
          perPage: 3,
        );
        for (final u in urls.take(3)) {
          final f = await _downloadImage(u);
          if (f != null) {
            scenes.add(ThreadScene(
              timeSec: 0,
              path: f.path,
              url: u,
              source: ThreadSceneSource.search,
            ));
          }
        }
      }
      result.add(th.copyWith(scenes: scenes));
    }

    String? cover;
    if (result.isNotEmpty) {
      for (final s in result.first.scenes) {
        if (s.source == ThreadSceneSource.article && s.displaySrc != null) {
          cover = s.displaySrc;
          break;
        }
      }
      cover ??= result.first.scenes.isEmpty
          ? null
          : result.first.scenes.first.displaySrc;
    }

    return ThreadResult(threads: result, provider: provider, coverUrl: cover);
  }

  // ── AI callers ───────────────────────────────────────────────────────────
  Future<String> _groqChat(
    String key, {
    required String system,
    required String user,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$_groqUrl/chat/completions'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $key',
          },
          body: jsonEncode({
            'model': _groqChatModel,
            'temperature': 0.35,
            'max_tokens': 4096,
            'response_format': {'type': 'json_object'},
            'messages': [
              {'role': 'system', 'content': system},
              {'role': 'user', 'content': user},
            ],
          }),
        )
        .timeout(const Duration(seconds: 45));
    if (res.statusCode != 200) {
      throw Exception('Groq gagal (${res.statusCode}): ${_snip(res.body)}');
    }
    return _openAiContent(res.body);
  }

  Future<String> _gemini(String key, String prompt) async {
    Object? lastErr;
    for (final model in _geminiModels) {
      try {
        final res = await _client
            .post(
              Uri.parse(
                '$_geminiBase/models/$model:generateContent?key=${Uri.encodeComponent(key)}',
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
                  'temperature': 0.35,
                  'responseMimeType': 'application/json',
                },
              }),
            )
            .timeout(const Duration(seconds: 45));
        if (res.statusCode == 404 || res.statusCode == 400) {
          lastErr = Exception('Gemini $model (${res.statusCode})');
          continue;
        }
        if (res.statusCode != 200) {
          throw Exception('Gemini gagal (${res.statusCode}): ${_snip(res.body)}');
        }
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final cands = json['candidates'] as List?;
        final parts =
            (cands?.first as Map?)?['content']?['parts'] as List? ?? [];
        final buf = StringBuffer();
        for (final p in parts) {
          final t = (p as Map)['text'];
          if (t is String) buf.write(t);
        }
        return buf.toString();
      } catch (e) {
        lastErr = e;
      }
    }
    throw Exception(lastErr?.toString() ?? 'Gemini gagal.');
  }

  String _openAiContent(String body) {
    final json = jsonDecode(body) as Map<String, dynamic>;
    final choices = json['choices'] as List?;
    final content =
        (choices?.first as Map?)?['message']?['content']?.toString() ?? '';
    return content;
  }

  String _snip(String s) => s.length > 240 ? s.substring(0, 240) : s;

  // ── Article fetch / extract ─────────────────────────────────────────────
  Future<_Article> _fetchArticle(String url) async {
    if (!RegExp(r'^https?://').hasMatch(url)) {
      throw Exception('URL harus diawali http:// atau https://');
    }
    final res = await _client.get(
      Uri.parse(url),
      headers: {
        'User-Agent': _userAgent,
        'Accept': 'text/html,application/xhtml+xml',
        'Accept-Language': 'id-ID,id;q=0.9,en;q=0.8',
      },
    ).timeout(const Duration(seconds: 25));
    if (res.statusCode != 200) {
      throw Exception('Gagal membuka halaman (${res.statusCode})');
    }
    final html = res.body;
    final title = _meta(html, 'og:title') ??
        _meta(html, 'twitter:title') ??
        _tagText(html, 'title') ??
        'Artikel';
    final description = _meta(html, 'og:description') ??
        _meta(html, 'twitter:description') ??
        _meta(html, 'description') ??
        '';

    var bodyHtml = _between(html, '<article', '</article>') ??
        _between(html, '<main', '</main>') ??
        html;
    var text = _stripTags(bodyHtml);
    if (text.length < 200 && description.isNotEmpty) {
      text = '$title\n\n$description\n\n$text';
    }
    if (text.length > 14000) text = text.substring(0, 14000);
    if (text.trim().length < 80) {
      throw Exception('Konten artikel terlalu sedikit / terblokir. Coba link lain.');
    }

    final images = <String>[];
    final og = _meta(html, 'og:image');
    if (og != null && og.startsWith('http')) images.add(og);
    for (final m in RegExp(
      r'''<img[^>]+src=["']([^"']+)["']''',
      caseSensitive: false,
    ).allMatches(bodyHtml)) {
      final src = m.group(1);
      if (src != null && src.startsWith('http') && _acceptableImage(src)) {
        images.add(src);
      }
      if (images.length >= 8) break;
    }

    return _Article(
      url: url,
      title: _decode(title).trim(),
      description: _decode(description).trim(),
      text: _decode(text),
      imageUrls: images.toSet().toList(),
    );
  }

  String? _meta(String html, String prop) {
    final re = RegExp(
      '<meta[^>]+(?:property|name)=["\']${RegExp.escape(prop)}["\'][^>]+content=["\']([^"\']*)["\']',
      caseSensitive: false,
    );
    final m = re.firstMatch(html);
    if (m != null) return m.group(1);
    final re2 = RegExp(
      '<meta[^>]+content=["\']([^"\']*)["\'][^>]+(?:property|name)=["\']${RegExp.escape(prop)}["\']',
      caseSensitive: false,
    );
    return re2.firstMatch(html)?.group(1);
  }

  String? _tagText(String html, String tag) {
    final m = RegExp('<$tag[^>]*>(.*?)</$tag>', caseSensitive: false, dotAll: true)
        .firstMatch(html);
    return m?.group(1);
  }

  String? _between(String html, String startTag, String endTag) {
    final s = html.toLowerCase().indexOf(startTag.toLowerCase());
    if (s < 0) return null;
    final e = html.toLowerCase().indexOf(endTag.toLowerCase(), s);
    if (e < 0) return null;
    return html.substring(s, e + endTag.length);
  }

  String _stripTags(String html) {
    var s = html.replaceAll(
      RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false),
      ' ',
    );
    s = s.replaceAll(RegExp(r'<[^>]+>'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ');
    return s.trim();
  }

  String _decode(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#039;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ');

  bool _acceptableImage(String url) {
    final u = url.toLowerCase();
    if (u.endsWith('.svg')) return false;
    if (u.contains('logo') || u.contains('icon') || u.contains('avatar')) {
      return false;
    }
    if (u.contains('sprite') || u.contains('placeholder')) return false;
    return true;
  }

  String _domainOf(String url) {
    try {
      final h = Uri.parse(url).host;
      return h.startsWith('www.') ? h.substring(4) : h;
    } catch (_) {
      return '';
    }
  }

  String _appendSumber(String text, String domain) {
    if (domain.isEmpty) return text;
    if (text.contains('Sumber:')) return text;
    return '$text\n\nSumber: $domain';
  }

  List<String> _visualQueries(_Article a) {
    final words = a.title
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length > 3)
        .toList();
    final base = words.take(5).join(' ');
    final out = <String>[];
    if (base.trim().isNotEmpty) out.add('foto $base');
    if (words.length >= 2) out.add(words.take(3).join(' '));
    return out.isEmpty ? ['foto berita indonesia'] : out;
  }

  String _keywordsFrom(String text) {
    final words = text
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length > 4)
        .take(4)
        .toList();
    return words.isEmpty ? 'lifestyle background' : words.join(' ');
  }

  ThreadClipItem _heuristicFromArticle(_Article a) {
    final paras = a.text
        .split(RegExp(r'(?<=[.!?])\s+'))
        .where((p) => p.trim().length > 40)
        .toList();
    final longBuf = StringBuffer();
    for (final p in paras) {
      if (longBuf.length > 2500) break;
      longBuf.writeln(p.trim());
      longBuf.writeln();
    }
    final bullets = paras.take(5).map((p) {
      final s = p.trim();
      return '- ${s.length > 120 ? s.substring(0, 120) : s}';
    }).join('\n');
    return ThreadClipItem(
      id: 'thread-${DateTime.now().microsecondsSinceEpoch}-0',
      title: a.title.length > 100 ? a.title.substring(0, 100) : a.title,
      startSec: 0,
      endSec: 0,
      longText: longBuf.toString().trim(),
      shortText: bullets,
      provider: 'Local',
    );
  }

  // ── Images ────────────────────────────────────────────────────────────────
  Future<List<ThreadScene>> _collectImages({
    required List<String> articleImages,
    required List<String> queries,
    required String pexelsKey,
    String pixabayKey = '',
    int max = 12,
  }) async {
    final scenes = <ThreadScene>[];
    // Foto artikel dulu (maks 6).
    for (final u in articleImages.take(6)) {
      final f = await _downloadImage(u);
      if (f != null) {
        scenes.add(ThreadScene(
          timeSec: 0,
          path: f.path,
          url: u,
          source: ThreadSceneSource.article,
        ));
      }
      if (scenes.length >= max) return scenes;
    }
    // Foto stok dari query (Pixabay → Pexels).
    if (StockMediaService.hasAnyKey(
      pexelsKey: pexelsKey,
      pixabayKey: pixabayKey,
    )) {
      for (final q in queries) {
        final urls = await _stock.searchPhotos(
          pexelsKey: pexelsKey,
          pixabayKey: pixabayKey,
          query: q,
          perPage: 4,
        );
        for (final u in urls) {
          final f = await _downloadImage(u);
          if (f != null) {
            scenes.add(ThreadScene(
              timeSec: 0,
              path: f.path,
              url: u,
              source: ThreadSceneSource.search,
            ));
          }
          if (scenes.length >= max) return scenes;
        }
      }
    }
    return scenes;
  }

  Future<File?> _downloadImage(String url) async {
    try {
      final provider =
          StockMediaService.downloadProvider(url) ?? StockProvider.pexels;
      final res = await _client
          .get(
            Uri.parse(url),
            headers: {
              'User-Agent': _userAgent,
              'Referer': StockMediaService.refererFor(provider),
            },
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;
      if (res.bodyBytes.length < 4096) return null;
      final dir = await _scenesDir();
      final f = File(
        '${dir.path}/img_${DateTime.now().microsecondsSinceEpoch}_${_imgCounter++}.jpg',
      );
      await f.writeAsBytes(res.bodyBytes, flush: true);
      return f;
    } catch (e) {
      debugPrint('Download image gagal: $e');
      return null;
    }
  }

  int _imgCounter = 0;

  Future<File?> _extractFrame(String videoPath, double sec) async {
    try {
      final dir = await _scenesDir();
      final out = File(
        '${dir.path}/frame_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-ss',
        sec.toStringAsFixed(3),
        '-i',
        videoPath,
        '-frames:v',
        '1',
        '-q:v',
        '2',
        out.path,
      ]);
      final rc = await session.getReturnCode();
      if (rc != null && rc.isValueSuccess() && await out.exists()) {
        if (await out.length() > 500) return out;
      }
      return null;
    } catch (e) {
      debugPrint('Extract frame gagal: $e');
      return null;
    }
  }

  Future<Directory> _scenesDir() async {
    final tmp = await getTemporaryDirectory();
    final d = Directory('${tmp.path}/klippod_thread_scenes');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  String _trimTranscript(String t) {
    if (t.length <= 48000) return t;
    final third = 16000;
    final head = t.substring(0, third);
    final mid = t.substring(t.length ~/ 2 - third ~/ 2, t.length ~/ 2 + third ~/ 2);
    final tail = t.substring(t.length - third);
    return '$head\n--- BAGIAN TENGAH ---\n$mid\n--- BAGIAN AKHIR ---\n$tail';
  }
}

class _Article {
  final String url;
  final String title;
  final String description;
  final String text;
  final List<String> imageUrls;

  _Article({
    required this.url,
    required this.title,
    required this.description,
    required this.text,
    required this.imageUrls,
  });
}

final threadServiceProvider = Provider<ThreadService>(
  (ref) => ThreadService(stock: ref.read(stockMediaServiceProvider)),
);
