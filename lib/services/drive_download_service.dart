import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/drive_link.dart';

class DriveDownloadException implements Exception {
  final String message;
  const DriveDownloadException(this.message);
  @override
  String toString() => message;
}

/// Unduh file video Google Drive (akses "Anyone with the link").
class DriveDownloadService {
  DriveDownloadService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<File> downloadToCache(
    String link, {
    void Function(double progress, String label)? onProgress,
  }) async {
    final id = driveFileId(link);
    if (id == null) {
      throw const DriveDownloadException(
        'Link Google Drive tidak valid. Tempel link file video '
        '(drive.google.com/file/d/… atau open?id=…).',
      );
    }

    onProgress?.call(0.02, 'Menyiapkan unduhan Drive…');
    final dir = await getTemporaryDirectory();
    final out = File(
      p.join(dir.path, 'klippod_drive_${id}_${DateTime.now().millisecondsSinceEpoch}.mp4'),
    );

    final cookies = <String>[];
    String? confirm;

    for (var attempt = 0; attempt < 4; attempt++) {
      final url = driveDirectDownloadUrl(id, confirm: confirm);
      final req = http.Request('GET', Uri.parse(url));
      req.headers['User-Agent'] =
          'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';
      if (cookies.isNotEmpty) {
        req.headers['Cookie'] = cookies.join('; ');
      }
      final streamed = await _client.send(req).timeout(
        const Duration(minutes: 30),
      );
      final setCookie = streamed.headers['set-cookie'];
      if (setCookie != null && setCookie.isNotEmpty) {
        cookies.addAll(
          setCookie.split(',').map((c) => c.split(';').first.trim()),
        );
      }

      final contentType = (streamed.headers['content-type'] ?? '').toLowerCase();
      final isHtml = contentType.contains('text/html');
      if (isHtml || streamed.statusCode == 303 || streamed.statusCode == 302) {
        final body = await streamed.stream.bytesToString();
        if (_looksPrivate(body)) {
          throw const DriveDownloadException(
            'File Drive bersifat privat. Ubah akses ke siapa saja yang punya link.',
          );
        }
        final nextConfirm = _extractConfirmToken(body);
        if (nextConfirm != null && nextConfirm != confirm) {
          confirm = nextConfirm;
          onProgress?.call(0.08, 'Konfirmasi unduhan file besar…');
          continue;
        }
        throw const DriveDownloadException(
          'Gagal unduh dari Drive. Pastikan file video dan akses '
          '"Siapa saja yang punya link".',
        );
      }
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        throw DriveDownloadException(
          'Unduhan Drive gagal (${streamed.statusCode}).',
        );
      }

      final total = streamed.contentLength ?? 0;
      final sink = out.openWrite();
      var received = 0;
      try {
        await for (final chunk in streamed.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            onProgress?.call(
              (received / total).clamp(0.0, 0.99),
              'Mengunduh Drive… ${(received / (1024 * 1024)).toStringAsFixed(1)} MB',
            );
          } else {
            onProgress?.call(
              0.2,
              'Mengunduh Drive… ${(received / (1024 * 1024)).toStringAsFixed(1)} MB',
            );
          }
        }
      } finally {
        await sink.close();
      }

      if (!await out.exists() || await out.length() < 64 * 1024) {
        final peek = await out.exists()
            ? await out.readAsString().catchError((_) => '')
            : '';
        if (_looksPrivate(peek)) {
          await out.delete().catchError((_) => out);
          throw const DriveDownloadException(
            'File Drive bersifat privat. Ubah akses ke siapa saja yang punya link.',
          );
        }
        throw const DriveDownloadException(
          'File unduhan terlalu kecil / bukan video. '
          'Pastikan link mengarah ke file video.',
        );
      }
      onProgress?.call(1, 'Unduhan Drive selesai');
      return out;
    }

    throw const DriveDownloadException(
      'Gagal unduh dari Drive setelah beberapa percobaan.',
    );
  }

  bool _looksPrivate(String html) {
    final lower = html.toLowerCase();
    if (lower.contains('uc-download-link') ||
        lower.contains('confirm=') ||
        lower.contains('download_warning')) {
      return false;
    }
    return lower.contains('sign in') ||
        lower.contains('accounts.google.com') ||
        lower.contains('you need access') ||
        lower.contains('request access') ||
        lower.contains('tidak memiliki akses') ||
        lower.contains('access denied') ||
        lower.contains('permission denied');
  }

  String? _extractConfirmToken(String html) {
    final patterns = [
      RegExp(r'confirm=([0-9A-Za-z_-]+)', caseSensitive: false),
      RegExp(r'name="confirm"\s+value="([^"]+)"', caseSensitive: false),
      RegExp(r'download_warning[^"]*"\s*,\s*"([^"]+)"'),
    ];
    for (final re in patterns) {
      final m = re.firstMatch(html);
      final v = m?.group(1)?.trim();
      if (v != null && v.isNotEmpty && v.toLowerCase() != 't') return v;
      if (v == 't') return 't';
    }
    // Large-file interstitial often uses confirm=t
    if (html.toLowerCase().contains('uc-download-link') ||
        html.toLowerCase().contains('download_warning')) {
      return 't';
    }
    return null;
  }
}
