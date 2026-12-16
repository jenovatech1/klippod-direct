import 'dart:convert';

import '../models/thread_models.dart';

// ── Pesan error (port dari desktop thread-ai-errors.ts) ──────────────────────
const threadNoKeyMsg =
    'Belum ada API key AI. Buka Pengaturan (⚙) → isi Groq dan/atau Gemini API key, lalu coba lagi.';
const threadBothLimitMsg =
    'Groq dan Gemini kena limit/quota. Tunggu beberapa menit, atau ganti key di Pengaturan (⚙), lalu coba lagi.';
const threadInvalidKeyMsg =
    'API key AI tidak valid atau kedaluwarsa. Perbarui Groq/Gemini di Pengaturan (⚙), lalu coba lagi.';
const threadTimeoutMsg =
    'Proses terlalu lama / terputus. Coba lagi. Jika sering terjadi, cek koneksi atau ganti API key di Pengaturan (⚙).';

final _rateLimitRe = RegExp(
  r'429|rate\s*limit|kena limit|quota|resource_exhausted|too many requests|throttl',
  caseSensitive: false,
);
final _invalidKeyRe = RegExp(
  r'401|403|invalid api key|api key not valid|tidak valid|kedaluwarsa|permission_denied|api_key_invalid',
  caseSensitive: false,
);

bool isThreadRateLimit(Object e) => _rateLimitRe.hasMatch(e.toString());
bool isThreadInvalidKey(Object e) => _invalidKeyRe.hasMatch(e.toString());

/// Ringkas kegagalan AI thread jadi pesan + apakah harus berhenti (bukan fallback).
({String message, bool stop}) summarizeThreadAiFailure(List<Object> errors) {
  final anyRate = errors.any(isThreadRateLimit);
  final anyInvalid = errors.any(isThreadInvalidKey);
  if (anyInvalid) return (message: threadInvalidKeyMsg, stop: true);
  if (anyRate) return (message: threadBothLimitMsg, stop: true);
  return (message: threadTimeoutMsg, stop: false);
}

// ── Parsing longgar JSON dari output model ───────────────────────────────────
dynamic parseJsonLoose(String raw) {
  var s = raw.trim();
  // Buang fence ```json ... ```
  s = s.replaceAll(RegExp(r'```json', caseSensitive: false), '');
  s = s.replaceAll('```', '').trim();
  try {
    return jsonDecode(s);
  } catch (_) {}
  // Cari objek / array pertama.
  final firstBrace = s.indexOf('{');
  final firstBracket = s.indexOf('[');
  int start;
  String close;
  if (firstBracket >= 0 && (firstBrace < 0 || firstBracket < firstBrace)) {
    start = firstBracket;
    close = ']';
  } else {
    start = firstBrace;
    close = '}';
  }
  if (start < 0) return null;
  final end = s.lastIndexOf(close);
  if (end <= start) return null;
  final sub = s.substring(start, end + 1);
  try {
    return jsonDecode(sub);
  } catch (_) {
    return null;
  }
}

/// Rapikan newline long/short text (port ensureThreadNewlines).
String ensureThreadNewlines(String input, {required bool bullet}) {
  var t = input;
  // Ubah literal "\n" jadi newline asli.
  t = t.replaceAll(r'\n', '\n');
  t = t.replaceAll('\r\n', '\n').trim();
  if (t.isEmpty) return t;

  if (bullet) {
    // Kalau semua dalam satu baris tapi ada penanda bullet, pecah ke baris.
    if (!t.contains('\n')) {
      final byDash = t.split(RegExp(r'\s+(?=[-•]\s)'));
      if (byDash.length > 1) {
        t = byDash.map((e) => e.trim()).join('\n');
      } else {
        // Pecah per kalimat.
        final sentences = t
            .split(RegExp(r'(?<=[.!?])\s+'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (sentences.length > 1) {
          t = sentences.map((e) => e.startsWith('-') ? e : '- $e').join('\n');
        }
      }
    }
    // Normalisasi tiap baris jadi "- ..".
    final lines = t
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .map((e) {
          final stripped = e.replaceFirst(RegExp(r'^[-•]\s*'), '');
          return '- $stripped';
        })
        .toList();
    return lines.join('\n');
  } else {
    // longText: pastikan ada paragraf. Kalau tidak ada blank line, biarkan.
    if (!t.contains('\n\n') && t.length > 400) {
      final sentences = t
          .split(RegExp(r'(?<=[.!?])\s+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (sentences.length >= 4) {
        final buf = <String>[];
        for (var i = 0; i < sentences.length; i += 2) {
          final end = (i + 2 <= sentences.length) ? i + 2 : sentences.length;
          buf.add(sentences.sublist(i, end).join(' '));
        }
        t = buf.join('\n\n');
      }
    }
    return t;
  }
}

double _numFrom(Map m, List<String> keys, {double fallback = 0}) {
  for (final k in keys) {
    final v = m[k];
    if (v is num) return v.toDouble();
    if (v is String) {
      final p = double.tryParse(v);
      if (p != null) return p;
    }
  }
  return fallback;
}

/// Normalisasi payload model → daftar ThreadClipItem (port normalizeThreadPayload).
List<ThreadClipItem> normalizeThreadPayload(
  dynamic payload, {
  double? forceStart,
  double? forceEnd,
  int limit = 8,
}) {
  List<dynamic> items;
  if (payload is List) {
    items = payload;
  } else if (payload is Map) {
    if (payload['threads'] is List) {
      items = payload['threads'] as List;
    } else if (payload['longText'] != null || payload['shortText'] != null) {
      items = [payload];
    } else {
      items = [];
    }
  } else {
    items = [];
  }

  final out = <ThreadClipItem>[];
  for (var i = 0; i < items.length; i++) {
    final raw = items[i];
    if (raw is! Map) continue;
    final m = raw;
    var startSec = forceStart ??
        _numFrom(m, ['startSec', 'start_sec', 'start']);
    var endSec = forceEnd ?? _numFrom(m, ['endSec', 'end_sec', 'end']);
    if (endSec <= startSec) endSec = startSec + 20;

    final longText = ensureThreadNewlines(
      (m['longText'] ?? m['long_text'] ?? '').toString(),
      bullet: false,
    );
    final shortText = ensureThreadNewlines(
      (m['shortText'] ?? m['short_text'] ?? '').toString(),
      bullet: true,
    );
    if (longText.trim().isEmpty && shortText.trim().isEmpty) continue;

    final sceneSecs = <double>[];
    final rawScenes = m['sceneSecs'];
    if (rawScenes is List) {
      for (final s in rawScenes) {
        final v = s is num ? s.toDouble() : double.tryParse(s.toString());
        if (v != null && v >= startSec && v <= endSec) sceneSecs.add(v);
      }
    }
    if (sceneSecs.isEmpty) {
      final span = endSec - startSec;
      sceneSecs.add(startSec + span * 0.35);
      sceneSecs.add(startSec + span * 0.70);
    }
    final trimmedScenes = sceneSecs.take(4).toList();

    var title = (m['title'] ?? m['hook'] ?? '').toString().trim();
    if (title.length > 120) title = title.substring(0, 120);

    out.add(
      ThreadClipItem(
        id: 'thread-${DateTime.now().microsecondsSinceEpoch}-$i',
        title: title,
        startSec: startSec,
        endSec: endSec,
        longText: longText,
        shortText: shortText,
        sceneSecs: trimmedScenes,
      ),
    );
    if (out.length >= limit) break;
  }
  return out;
}

/// Hasil Clip Thread dari yt-downloader (sudah di-generate di sana).
ThreadResult? threadResultFromImport(String raw) {
  try {
    final decoded = jsonDecode(raw);
    final items = normalizeThreadPayload(decoded, limit: 8);
    if (items.isEmpty) return null;
    var provider = 'yt-downloader';
    String? cover;
    if (decoded is Map) {
      if (decoded['provider'] is String) {
        final p = (decoded['provider'] as String).trim();
        if (p.isNotEmpty) provider = p;
      }
      cover = decoded['coverUrl']?.toString().trim();
      if (cover != null && cover.isEmpty) cover = null;
    }
    var threads = items;
    if (cover != null) {
      threads = [
        for (final t in items)
          t.copyWith(
            scenes: [
              ThreadScene(
                timeSec: 0,
                url: cover,
                source: ThreadSceneSource.article,
              ),
              ...t.scenes,
            ],
          ),
      ];
    }
    return ThreadResult(
      threads: threads,
      provider: provider,
      coverUrl: cover,
    );
  } catch (_) {
    return null;
  }
}

// ── Prompt (verbatim dari desktop) ───────────────────────────────────────────
String buildLinkArticleThreadPrompt({
  required String url,
  required String title,
  required String text,
}) {
  return [
    'Kamu editor konten X/Twitter Bahasa Indonesia.',
    'Dari artikel berita di bawah, buat 1 thread siap post:',
    '1) longText — narasi panjang (beberapa paragraf, storytelling). WAJIB pakai \\n\\n antar paragraf (ada enter).',
    '2) shortText — ringkas bullet/poin padat. WAJIB tiap bullet di baris baru (pakai \\n).',
    'Gaya natural, bukan template kaku. Hanya fakta dari artikel — jangan mengarang.',
    'Balas HANYA JSON:',
    '{"threads":[{"title":"...","startSec":0,"endSec":0,"longText":"paragraf1\\n\\nparagraf2","shortText":"- poin1\\n- poin2","sceneSecs":[0]}]}',
    '',
    'URL: $url',
    'Judul: $title',
    'Isi:',
    text.length > 12000 ? text.substring(0, 12000) : text,
  ].join('\n');
}

String buildThreadSystemPrompt() {
  return [
    'Kamu editor konten X/Twitter untuk cuplikan podcast/interview/video panjang.',
    'Mode thread: viral/cerita.',
    'Tugas: dari transkrip, tulis 2 versi teks siap post:',
    '1) longText — sesuai gaya mode di bawah.',
    '2) shortText — versi padat (bullet). WAJIB tiap item di baris baru (pakai \\n).',
    'BAHASA OUTPUT: ikuti bahasa sumber/transkrip (jangan diterjemahkan). title, longText, shortText harus sama bahasa dengan sumber.',
    'GAYA longText: thread X viral, tone santai cocok platform X.',
    'Bukan essay ringkas. Tiap paragraf = 1 tweet (~1–3 kalimat, ideal <260 karakter). WAJIB \\n\\n antar paragraf.',
    'SUDUT PANDANG WAJIB: orang ketiga. Kamu menulis TENTANG tokoh di video untuk dibaca follower — BUKAN seolah kamu = tokoh itu.',
    'Pakai kata ganti orang ketiga / nama tokoh. JANGAN first-person seolah penulis = tokoh. Kalau di sumber tokoh bilang first-person, tulis ulang ke orang ketiga.',
    "Hook contoh BENAR: 'Timothy, content creator finansial, bilang lo bisa… 🧵' — SALAH: menulis seolah kamu = Timothy.",
    "Kalau nama tidak jelas di sumber, pakai peran ('trader muda', 'host podcast') + orang ketiga — jangan mengarang nama.",
    'Urutan ideal (skip bagian yang TIDAK ada di sumber; jangan mengarang):',
    '1) HOOK — siapa orangnya (nama/peran bila ada) + klaim mencolok + sinyal bukti (kalau ada) + 🧵.',
    '2) KONTEKS/ANGKA — breakdown pencapaian, timeline, angka dari sumber.',
    '3) PROSES HARIAN — rutinitas, jam kerja, kebiasaan konkret.',
    '4) TOOLS/METODE — alat, sistem, cara kerja spesifik.',
    '5) CONTOH WIN — kasus konkret (modal, hasil, pola).',
    '6) TAKTIK/MINDSET — prinsip, catatan, motivasi.',
    '7) DISCLAIMER singkat bila klaim berisiko / self-reported.',
    '8) TAKEAWAY — pelajaran yang transferable.',
    'Prioritas ekstrak: identitas tokoh, angka, nama tools, jadwal, cara dia bilang (direwrite ke orang ketiga).',
    "Jangan buka dengan 'Ringkasan video ini…' / 'Dalam podcast ini…'. Langsung ke orang + hook.",
    'WAJIB: hanya pakai fakta yang ADA di transkrip. Jangan mengarang angka, nama, umur, tools, atau klaim baru.',
    'Kalau nama/angka tidak jelas, tulis umum tanpa mengarang.',
    'Untuk setiap hasil, usulkan 1–6 sceneSecs (detik absolut di timeline video).',
    'Balas HANYA JSON valid:',
    '{"threads":[{"title":"...","startSec":0,"endSec":60,"longText":"...","shortText":"...","sceneSecs":[12,40]}]}',
  ].join(' ');
}

String buildThreadUserPrompt({
  required String transcript,
  double? clipStart,
  double? clipEnd,
  int maxThreads = 4,
  String? videoTitle,
  String? channelName,
}) {
  final mt = maxThreads.clamp(1, 8);
  final meta = <String>[];
  if (videoTitle != null && videoTitle.trim().isNotEmpty) {
    meta.add('Judul video: ${videoTitle.trim()}');
  }
  if (channelName != null && channelName.trim().isNotEmpty) {
    meta.add('Nama channel YouTube: ${channelName.trim()}');
  }
  final metaBlock = meta.isEmpty
      ? ''
      : [
          'METADATA SUMBER (petunjuk saja — verifikasi dengan transkrip):',
          ...meta,
          '',
          'Tentukan FORMAT & TOKOH thread:',
          '- Wawancara / podcast / Q&A (host + tamu): tokoh thread = TAMU (bukan host/channel), kecuali clip jelas tentang host.',
          '- Talking head solo: tokoh thread = creator/channel (pakai nama channel jika cocok dengan transkrip).',
          '- Jika transkrip sebut nama/umur/peran, pakai itu. Jangan mengarang.',
          '- Penulis thread ≠ tokoh di video: tulis orang ketiga (dia / nama), JANGAN gue/gw/aku sebagai tokoh.',
        ].join('\n');
  const styleHint =
      'Target: thread mirip profil-tokoh + proses (siapa dia, klaim, rutinitas, tools, contoh, takeaway) — bukan ringkasan generik. '
      'longText: 8–16 paragraf pendek (masing-masing siap jadi 1 tweet), dipisah \\n\\n. '
      'WAJIB orang ketiga tentang tokoh di sumber — jangan first-person seolah penulis = tokoh.';
  if (clipStart != null && clipEnd != null && clipEnd > clipStart) {
    return [
      'Buat TEPAT 1 thread dari cuplikan rentang ${clipStart.toStringAsFixed(1)}–${clipEnd.toStringAsFixed(1)} detik.',
      styleHint,
      if (metaBlock.isNotEmpty) metaBlock,
      'Transkrip:\n$transcript',
    ].join('\n\n');
  }
  final lo = mt < 3 ? mt : 3;
  return [
    'Pilih $lo–$mt momen berbeda yang layak jadi thread X.',
    'Hindari overlap besar antar momen. Prioritaskan tokoh+angka+proses, insight, konflik, atau punchline.',
    styleHint,
    if (metaBlock.isNotEmpty) metaBlock,
    'Transkrip (ada timestamp [HH:MM:SS-HH:MM:SS] bila tersedia):\n$transcript',
  ].join('\n\n');
}
