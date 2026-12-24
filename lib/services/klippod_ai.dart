import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_16kb/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/clip_models.dart';
import 'groq_service.dart';

typedef AiResult = ({TranscriptResult transcript, List<ClipSegment> clips});
typedef JsonData = Map<String, dynamic>;

class AiProblem implements Exception {
  final String code;
  const AiProblem(this.code);
  @override
  String toString() => switch (code) {
    'login_required' => 'Masuk kembali ke Klippod AI.',
    'invalid_or_expired' || 'invalid_code' => 'Kode salah atau kedaluwarsa.',
    'busy_or_insufficient_credit' =>
      'Saldo kurang atau ada proses aktif. Cek saldo di Klippod AI.',
    'balance' =>
      'Menit tidak cukup. Isi ulang, pilih rentang lebih pendek, atau matikan penggunaan menit di Klippod AI untuk memakai AI sendiri.',
    'rate_limit' ||
    'daily_budget' => 'Batas layanan tercapai. Coba lagi nanti.',
    'invalid_email' => 'Periksa alamat email.',
    'qris_price' => 'Total berubah. Periksa harga lagi.',
    'parts_unavailable' || 'result_expired' =>
      'Transkrip AI sudah tidak tersedia. Audio tidak diproses ulang.',
    'id_reused' =>
      'Audio berubah. Pilih rentang lain atau gunakan sumber awal.',
    'pending' => 'Bagian ini masih diproses. Coba lagi sebentar.',
    'transcription_failed_refunded' =>
      'Transkripsi gagal. Kredit bagian ini dikembalikan.',
    'analysis_failed_retry_parts' =>
      'Pencarian momen gagal. Ulangi dengan sumber dan rentang yang sama.',
    'audio' => 'Audio tidak lengkap atau tidak terbaca. Periksa rentang video.',
    'duration' => 'Pilih rentang 15 detik hingga 2 jam untuk pencarian momen.',
    'busy' => 'Tunggu proses Klippod AI selesai.',
    'offline' => 'Koneksi terputus. Coba lagi untuk memeriksa hasil.',
    _ => 'Klippod AI belum bisa memproses permintaan. Coba lagi.',
  };
}

class KlippodAi extends ChangeNotifier {
  static final instance = KlippodAi();
  final http.Client client;
  final FlutterSecureStorage storage;
  KlippodAi({http.Client? client, this.storage = const FlutterSecureStorage()})
    : client = client ?? http.Client();
  String? _token;
  bool get connected => _token != null;
  bool enabled = false;
  bool running = false;
  int? seconds;
  static const _session = 'klippod.ai.session.v1', _mode = 'klippod.ai.enabled';
  String newId() {
    final r = Random.secure();
    return List.generate(
      18,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  bool storageUnavailable = false;
  bool expired = false;
  final _cache = <String, ({int until, AiResult result})>{};
  String _reference(TranscriptResult transcript) => sha256
      .convert(utf8.encode('$_token|${transcript.toTimestampedTranscript()}'))
      .toString();

  List<ClipSegment> _clips(JsonData data) {
    final clips = <ClipSegment>[];
    for (final c in data['clips']) {
      clips.add(
        ClipSegment(
          index: clips.length,
          start: time(c['start']),
          end: time(c['end']),
          caption: c['title'],
          viralityReason: c['hook'],
          hookScore: (c['score'] as num?)?.toDouble(),
        ),
      );
    }
    return clips;
  }

  Future<List<ClipSegment>> _more(
    String previous,
    int count,
    List<(Duration, Duration)> ranges,
  ) async {
    final response = await request(
      'moments',
      id: newId(),
      body: {
        'previous': previous,
        'count': count.clamp(1, 10),
        'exclude': [
          for (final r in ranges)
            if (r.$2 > Duration.zero && r.$2 > r.$1)
              [max(0, r.$1.inMilliseconds) / 1000, r.$2.inMilliseconds / 1000],
        ],
      },
    );
    return _clips(response);
  }

  Future<List<ClipSegment>> more(
    TranscriptResult transcript,
    List<(Duration, Duration)> ranges, {
    int? count,
  }) async {
    if (!enabled) throw const AiProblem('login_required');
    if (running) throw const AiProblem('busy');
    running = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final ref = _reference(transcript);
      for (final key in prefs.getKeys().where(
        (k) => k.startsWith('ai.resume.v2.'),
      )) {
        final memo = jsonDecode(prefs.getString(key)!) as JsonData;
        if (memo['reference'] == ref && memo['moments'] is String) {
          return await _more(
            memo['moments'],
            count ?? memo['requested'] ?? 5,
            ranges,
          );
        }
      }
      throw const AiProblem('result_expired');
    } finally {
      running = false;
      notifyListeners();
    }
  }

  Future<void> restore({bool refresh = true}) async {
    try {
      final saved = await storage.read(key: _session);
      final useMinutes = saved != null && await storage.read(key: _mode) == '1';
      _token = saved;
      enabled = useMinutes;
      storageUnavailable = false;
    } catch (_) {
      storageUnavailable = true;
    }
    notifyListeners();
    if (connected && refresh) await balance().catchError((_) {});
  }

  Future<void> use(bool value) async {
    if (running) throw const AiProblem('busy');
    await storage.write(key: _mode, value: value ? '1' : '0');
    enabled = value && connected;
    notifyListeners();
  }

  Future<void> login(String email, String code) async {
    final data = await request('login', body: {'email': email, 'code': code});
    final token = data['token'] as String;
    await storage.write(key: _session, value: token);
    expired = false;
    _cache.clear();
    _refresh = null;
    _token = token;
    await use(false);
    await balance();
  }

  Future<void> logout() async {
    if (running) throw const AiProblem('busy');
    try {
      await request('logout');
    } finally {
      await _clear();
    }
  }

  Future<void> _clear() async {
    _cache.clear();
    _token = null;
    enabled = false;
    seconds = null;
    notifyListeners();
    await storage.delete(key: _session);
    await storage.delete(key: _mode);
  }

  Future<void>? _refresh;
  Future<void> balance() =>
      _refresh ??= _loadBalance().whenComplete(() => _refresh = null);

  Future<void> _loadBalance() async {
    final before = _token;
    if (before == null) return;
    final result = await request('balance');
    if (before != _token) return;
    seconds = (result['seconds'] as num).toInt();
    notifyListeners();
  }

  Future<JsonData> request(
    String route, {
    JsonData? body,
    Uint8List? audio,
    String? id,
    Map<String, String>? extraHeaders,
  }) async {
    final auth = route != 'login' && route != 'code';
    final token = _token;
    if (auth && token == null) throw const AiProblem('login_required');
    final headers = {
      'Content-Type': audio == null
          ? 'application/json'
          : 'application/octet-stream',
      if (auth) 'Authorization': 'Bearer $token',
      if (id != null) 'Idempotency-Key': id,
      if (extraHeaders != null) ...extraHeaders,
    };
    final url = Uri.https('klippod-ai.klippod-ai.workers.dev', '/$route');
    for (int i = 0; ; i++) {
      try {
        final response =
            await (route == 'balance'
                    ? client.get(url, headers: headers)
                    : client.post(
                        url,
                        headers: headers,
                        body: audio ?? jsonEncode(body ?? {}),
                      ))
                .timeout(Duration(seconds: id == null ? 25 : 150));
        final data = jsonDecode(utf8.decode(response.bodyBytes)) as JsonData;
        if (response.statusCode == 401 &&
            data['error'] == 'login_required' &&
            auth &&
            _token == token) {
          expired = true;
          await _clear();
          throw const AiProblem('login_required');
        }
        if (response.statusCode != 200)
          throw AiProblem(data['error']?.toString() ?? 'error');
        return data;
      } on AiProblem {
        rethrow;
      } catch (_) {
        if (id == null || i > 0) throw const AiProblem('offline');
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
  }

  Future<Directory> temporaryFolder() async =>
      (await getTemporaryDirectory()).createTemp('klippod_ai_');
  Future<Uint8List> readAudio(
    File source,
    File pcm,
    int startMs,
    int spanMs,
  ) async {
    final run = await FFmpegKit.executeWithArguments([
      '-y',
      '-ss',
      '${(startMs) / 1000}',
      '-i',
      source.path,
      '-t',
      '${spanMs / 1000}',
      '-vn',
      '-ac',
      '1',
      '-ar',
      '16000',
      '-f',
      's16le',
      pcm.path,
    ]);
    if (!ReturnCode.isSuccess(await run.getReturnCode()))
      throw const AiProblem('audio');
    return pcm.readAsBytes();
  }

  static List<int> chunks(int ms, {int maxChunkMs = 300000}) {
    if (ms < 1000 || ms > 7200000) throw const AiProblem('duration');
    final result = <int>[];
    while (ms > maxChunkMs) {
      final take = ms < maxChunkMs + 1000 ? maxChunkMs - 1000 : maxChunkMs;
      result.add(take);
      ms -= take;
    }
    return [...result, ms];
  }

  static Duration time(num s) => Duration(milliseconds: (s * 1000).round());
  Future<AiResult> analyze(
    File source,
    Duration start,
    Duration span, {
    String? videoId,
    int count = 5,
    String? sourceLanguage,
    String? subtitleLanguage,
    void Function(double, String)? progress,
    void Function()? check,
  }) async {
    if (!enabled) throw const AiProblem('login_required');
    if (running) throw const AiProblem('busy');
    if (count > 0 && span.inSeconds < 15) throw const AiProblem('duration');
    final srcLang = (sourceLanguage != null && sourceLanguage != 'auto') ? sourceLanguage : '';
    final subLang = (subtitleLanguage != null && subtitleLanguage != 'source' && subtitleLanguage != 'auto') ? subtitleLanguage : '';
    final sizes = chunks(span.inMilliseconds, maxChunkMs: subLang.isNotEmpty ? 250000 : 300000);
    running = true;
    notifyListeners();
    Directory? dir;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stat = await source.stat();
      String digest(String value) =>
          sha256.convert(utf8.encode(value)).toString();
      final identity =
          '$_token|${videoId ?? [source.path, stat.size, stat.modified]}|$start|$span|$srcLang|$subLang';
      final key = 'ai.resume.v2.' + digest(identity);
      final now = DateTime.now().millisecondsSinceEpoch;
      _cache.removeWhere((_, v) => v.until <= now);
      count = count.clamp(0, 10);
      final cached = _cache[key]?.result;
      if (cached != null && (count == 0 || cached.clips.isNotEmpty)) {
        final prior = jsonDecode(prefs.getString(key)!) as JsonData;
        if (count > 0 && count != prior['requested']) {
          progress?.call(1, 'Mencari hook dari transkrip tersimpan');
          return (
            transcript: cached.transcript,
            clips: await _more(prior['moments'], count, []),
          );
        }
        progress?.call(1, 'Analisis tersimpan · 0 menit');
        return (
          transcript: cached.transcript,
          clips: cached.clips.take(count).toList(),
        );
      }
      for (final k in prefs.getKeys().where(
        (k) => k.startsWith('ai.resume.'),
      )) {
        if (now - (jsonDecode(prefs.getString(k)!)['at'] as int) > 82800000)
          await prefs.remove(k);
      }
      // Carry previously paid parts across the upgrade, preserving their analysis fingerprint.
      if (!prefs.containsKey(key)) {
        for (final n in {count, 5, ...List.generate(11, (i) => i)}) {
          final legacy = prefs.getString('ai.resume.' + digest('$identity|$n'));
          if (legacy == null) continue;
          final record = jsonDecode(legacy) as JsonData;
          if (record.containsKey('moments')) record['requested'] = n;
          if (!await prefs.setString(key, jsonEncode(record)))
            throw const AiProblem('offline');
          break;
        }
      }
      final memo = prefs.containsKey(key)
          ? jsonDecode(prefs.getString(key)!) as JsonData
          : <String, dynamic>{'at': now, 'done': 0};
      Future<void> save() async {
        if (!await prefs.setString(key, jsonEncode(memo)))
          throw const AiProblem('offline');
      }

      await balance();
      final requiredSec = sizes
          .skip(memo['done'] as int)
          .fold<int>(0, (a, b) {
            final base = (b / 1000).ceil();
            return a + (subLang.isNotEmpty ? (base * 1.2).ceil().clamp(1, 300) : base);
          });
      if (seconds! < requiredSec && !memo.containsKey('id${memo['done']}'))
        throw const AiProblem('balance');
      dir = await temporaryFolder();
      final pcm = File('${dir.path}/part.pcm');
      final ids = <String>[], words = <SubtitleWordTiming>[];
      final texts = <String>[];
      final txHeaders = <String, String>{
        if (srcLang.isNotEmpty) 'X-Source-Language': srcLang,
        if (subLang.isNotEmpty) 'X-Subtitle-Language': subLang,
      };
      int offset = 0;
      Future<JsonData> job(
        String slot,
        String route, {
        Uint8List? audio,
        JsonData? body,
      }) async {
        final id = memo[slot] ??= newId();
        await save();
        try {
          return await request(
            route,
            id: id,
            body: body,
            audio: audio,
            extraHeaders: route == 'transcribe' && txHeaders.isNotEmpty ? txHeaders : null,
          );
        } on AiProblem catch (e) {
          if ([
            'failed',
            'transcription_failed_refunded',
            'analysis_failed_retry_parts',
            'daily_budget',
          ].contains(e.code)) {
            memo.remove(slot);
            await save();
          }
          rethrow;
        }
      }

      for (int i = 0; i < sizes.length; i++) {
        check?.call();
        progress?.call(
          i / sizes.length,
          'Klippod AI · audio ${i + 1}/${sizes.length}',
        );
        final bytes = await readAudio(
          source,
          pcm,
          start.inMilliseconds + offset,
          sizes[i],
        );
        if (bytes.length < 32000 ||
            bytes.length > 9600000 ||
            bytes.length < sizes[i] * 32 - 16000)
          throw const AiProblem('audio');
        check?.call();
        final part = await job('id$i', 'transcribe', audio: bytes);
        ids.add(memo['id$i'] as String);
        memo['done'] = max(i + 1, memo['done'] as int);
        await save();
        texts.add(part['text'] as String);
        for (final w in part['words'] as List) {
          words.add(
            SubtitleWordTiming(
              word: w['word'],
              start: time(w['start']) + Duration(milliseconds: offset),
              end: time(w['end']) + Duration(milliseconds: offset),
            ),
          );
        }
        offset += sizes[i];
      }
      final clips = <ClipSegment>[];
      if (count > 0) {
        check?.call();
        progress?.call(1, 'Klippod AI · mencari momen dari seluruh rentang');
        memo['requested'] ??= count;
        final data = await job(
          'moments',
          'moments',
          body: {'parts': ids, 'count': memo['requested']},
        );
        clips.addAll(
          count == memo['requested']
              ? _clips(data)
              : await _more(memo['moments'], count, []),
        );
      }
      final result = (
        transcript: TranscriptResult(
          text: texts.join(' '),
          cues: GroqService.cuesFromWordTimings(words),
        ),
        clips: clips,
      );
      if (count > 0) {
        memo['reference'] = _reference(result.transcript);
        await save();
      }
      if (_cache.length >= 3) _cache.remove(_cache.keys.first);
      if (count == 0 || count == memo['requested'])
        _cache[key] = (until: (memo['at'] as int) + 82800000, result: result);
      return (transcript: result.transcript, clips: clips.take(count).toList());
    } finally {
      running = false;
      notifyListeners();
      try {
        await dir?.delete(recursive: true);
      } catch (_) {}
      unawaited(balance().catchError((_) {}));
    }
  }
}
