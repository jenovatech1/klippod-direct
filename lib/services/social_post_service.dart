import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'social_prefs.dart';

class SocialQuotaInfo {
  final String label;
  final List<String> platforms;
  final bool ready;
  final String detail;
  final String? error;

  const SocialQuotaInfo({
    required this.label,
    required this.platforms,
    required this.ready,
    required this.detail,
    this.error,
  });
}

class SocialPostResult {
  final bool ok;
  final String message;
  final List<String> platforms;
  final List<String> urls;

  const SocialPostResult({
    required this.ok,
    required this.message,
    this.platforms = const [],
    this.urls = const [],
  });
}

class SocialPostService {
  static const _uploadPostBase = 'https://api.upload-post.com/api';
  static const _zernioBase = 'https://zernio.com/api/v1';

  final http.Client _client;
  SocialPostService({http.Client? client}) : _client = client ?? http.Client();

  Future<SocialQuotaInfo> fetchQuota(SocialPostSettings settings) async {
    if (settings.provider == SocialPostProviderId.uploadPost &&
        settings.uploadPostApiKey.trim().isNotEmpty) {
      return _uploadPostQuota(settings);
    }
    if (settings.provider == SocialPostProviderId.zernio &&
        settings.zernioApiKey.trim().isNotEmpty) {
      return _zernioQuota(settings);
    }
    return const SocialQuotaInfo(
      label: 'Belum aktif',
      platforms: [],
      ready: false,
      detail: 'Pilih Upload-Post atau Zernio + paste API key di Pengaturan.',
      error: 'Provider auto-post belum dipilih.',
    );
  }

  Future<SocialPostResult> postVideo({
    required SocialPostSettings settings,
    required File video,
    required String caption,
    String? scheduledFor,
  }) async {
    if (!await video.exists()) {
      return const SocialPostResult(
        ok: false,
        message: 'File video tidak ditemukan.',
      );
    }
    final quota = await fetchQuota(settings);
    if (!quota.ready) {
      return SocialPostResult(
        ok: false,
        message: quota.error ?? 'Auto-post belum siap.',
      );
    }
    if (settings.provider != SocialPostProviderId.uploadPost) {
      return const SocialPostResult(
        ok: false,
        message:
            'Auto-post video hanya tersedia lewat Upload-Post. '
            'Pilih Upload-Post di Pengaturan.',
      );
    }
    return _postUploadPostVideo(
      settings: settings,
      quota: quota,
      video: video,
      caption: caption,
      scheduledFor: scheduledFor,
    );
  }

  Future<SocialPostResult> postText({
    required SocialPostSettings settings,
    required String title,
    required String text,
    List<File> images = const [],
  }) async {
    if (settings.provider == SocialPostProviderId.zernio && images.isNotEmpty) {
      return const SocialPostResult(
        ok: false,
        message:
            'Auto-post gambar melalui Zernio belum didukung. '
            'Pilih Upload-Post atau bagikan gambar secara manual.',
      );
    }
    final quota = await fetchQuota(settings);
    if (!quota.ready) {
      return SocialPostResult(
        ok: false,
        message: quota.error ?? 'Auto-post belum siap.',
      );
    }
    if (settings.provider == SocialPostProviderId.uploadPost) {
      return _postUploadPost(
        settings: settings,
        quota: quota,
        title: title,
        text: text,
        images: images,
      );
    }
    return _postZernio(
      settings: settings,
      quota: quota,
      title: title,
      text: text,
    );
  }

  Future<SocialQuotaInfo> _uploadPostQuota(SocialPostSettings settings) async {
    final key = settings.uploadPostApiKey.trim();
    try {
      final meRes = await _client.get(
        Uri.parse('$_uploadPostBase/uploadposts/me'),
        headers: {'Authorization': 'Apikey $key'},
      );
      if (meRes.statusCode < 200 || meRes.statusCode >= 300) {
        throw Exception('Upload-Post me gagal (${meRes.statusCode})');
      }
      final usersRes = await _client.get(
        Uri.parse('$_uploadPostBase/uploadposts/users'),
        headers: {'Authorization': 'Apikey $key'},
      );
      final usersJson = usersRes.statusCode >= 200 && usersRes.statusCode < 300
          ? jsonDecode(usersRes.body) as Map<String, dynamic>
          : const <String, dynamic>{};
      final profiles = (usersJson['profiles'] as List?) ?? const [];
      final wanted = settings.uploadPostProfile.trim();
      Map<String, dynamic>? profile;
      for (final raw in profiles) {
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        if (wanted.isNotEmpty && map['username'] == wanted) {
          profile = map;
          break;
        }
        profile ??= map;
      }
      final accounts = profile?['social_accounts'];
      final platforms = <String>[];
      if (accounts is Map) {
        for (final e in accounts.entries) {
          if (e.value == null) continue;
          platforms.add(e.key.toString().toLowerCase());
        }
      }
      final username = profile?['username']?.toString() ?? '';
      return SocialQuotaInfo(
        label: 'Upload-Post',
        platforms: platforms,
        ready: username.isNotEmpty && platforms.isNotEmpty,
        detail: username.isEmpty
            ? 'Buat/hubungkan profil di dashboard Upload-Post dulu.'
            : 'Profil “$username” · ${platforms.isEmpty ? 'belum connect sosmed' : platforms.join(', ')}',
        error: username.isEmpty
            ? 'Profile belum ada. Isi nama profil di Pengaturan.'
            : platforms.isEmpty
            ? 'Belum ada akun sosmed terhubung.'
            : null,
      );
    } catch (e) {
      return SocialQuotaInfo(
        label: 'Upload-Post',
        platforms: const [],
        ready: false,
        detail: e.toString(),
        error: e.toString(),
      );
    }
  }

  Future<SocialQuotaInfo> _zernioQuota(SocialPostSettings settings) async {
    final key = settings.zernioApiKey.trim();
    try {
      final res = await _client.get(
        Uri.parse('$_zernioBase/accounts'),
        headers: {
          'Authorization': 'Bearer $key',
          'Content-Type': 'application/json',
        },
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Zernio accounts gagal (${res.statusCode})');
      }
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final accounts = (json['accounts'] as List?) ?? const [];
      final platforms = <String>[];
      for (final raw in accounts) {
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        if (map['isActive'] == false) continue;
        final p = map['platform']?.toString().toLowerCase();
        if (p != null && p.isNotEmpty) platforms.add(p);
      }
      return SocialQuotaInfo(
        label: 'Zernio',
        platforms: platforms.toSet().toList(),
        ready: platforms.isNotEmpty,
        detail: '${platforms.length} akun terhubung',
        error: platforms.isEmpty
            ? 'Belum ada akun sosmed terhubung di Zernio.'
            : null,
      );
    } catch (e) {
      return SocialQuotaInfo(
        label: 'Zernio',
        platforms: const [],
        ready: false,
        detail: e.toString(),
        error: e.toString(),
      );
    }
  }

  Future<SocialPostResult> _postUploadPost({
    required SocialPostSettings settings,
    required SocialQuotaInfo quota,
    required String title,
    required String text,
    required List<File> images,
  }) async {
    final key = settings.uploadPostApiKey.trim();
    final usersRes = await _client.get(
      Uri.parse('$_uploadPostBase/uploadposts/users'),
      headers: {'Authorization': 'Apikey $key'},
    );
    final usersJson = usersRes.statusCode >= 200 && usersRes.statusCode < 300
        ? jsonDecode(usersRes.body) as Map<String, dynamic>
        : const <String, dynamic>{};
    final profiles = (usersJson['profiles'] as List?) ?? const [];
    final wanted = settings.uploadPostProfile.trim();
    String username = wanted;
    if (username.isEmpty) {
      for (final raw in profiles) {
        if (raw is Map && raw['username'] is String) {
          username = raw['username'] as String;
          break;
        }
      }
    }
    if (username.isEmpty) {
      return const SocialPostResult(
        ok: false,
        message: 'Isi Upload-Post profile username di Pengaturan.',
      );
    }

    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$_uploadPostBase/upload'),
    );
    req.headers['Authorization'] = 'Apikey $key';
    req.fields['user'] = username;
    req.fields['title'] = title.length > 200 ? title.substring(0, 200) : title;
    req.fields['caption'] = text;
    req.fields['async_upload'] = 'true';
    for (final p in quota.platforms) {
      req.fields.putIfAbsent('platform[]', () => p == 'twitter' ? 'x' : p);
      req.files.add(
        http.MultipartFile.fromString('platform[]', p == 'twitter' ? 'x' : p),
      );
    }
    for (final img in images.take(4)) {
      if (!await img.exists()) continue;
      req.files.add(
        await http.MultipartFile.fromPath(
          'photos[]',
          img.path,
          contentType: MediaType('image', 'jpeg'),
        ),
      );
    }
    if (req.files.where((f) => f.field.startsWith('photo')).isEmpty) {
      req.fields['text'] = text;
    }
    final streamed = await _client.send(req);
    final body = await streamed.stream.bytesToString();
    Map<String, dynamic> data = const {};
    try {
      data = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {}
    if (streamed.statusCode < 200 ||
        streamed.statusCode >= 300 ||
        data['success'] == false) {
      return SocialPostResult(
        ok: false,
        message:
            (data['message'] ??
                    data['error'] ??
                    'Upload-Post gagal (${streamed.statusCode})')
                .toString(),
      );
    }
    final urls = <String>[];
    final results = data['results'];
    if (results is Map) {
      for (final v in results.values) {
        if (v is Map && v['url'] is String) urls.add(v['url'] as String);
      }
    }
    return SocialPostResult(
      ok: true,
      message: data['request_id'] != null
          ? 'Dikirim ke Upload-Post (async).'
          : 'Dikirim ke Upload-Post (${quota.platforms.join(', ')})',
      platforms: quota.platforms,
      urls: urls,
    );
  }

  Future<SocialPostResult> _postUploadPostVideo({
    required SocialPostSettings settings,
    required SocialQuotaInfo quota,
    required File video,
    required String caption,
    String? scheduledFor,
  }) async {
    final key = settings.uploadPostApiKey.trim();
    final usersRes = await _client.get(
      Uri.parse('$_uploadPostBase/uploadposts/users'),
      headers: {'Authorization': 'Apikey $key'},
    );
    final usersJson = usersRes.statusCode >= 200 && usersRes.statusCode < 300
        ? jsonDecode(usersRes.body) as Map<String, dynamic>
        : const <String, dynamic>{};
    final profiles = (usersJson['profiles'] as List?) ?? const [];
    final wanted = settings.uploadPostProfile.trim();
    String username = wanted;
    if (username.isEmpty) {
      for (final raw in profiles) {
        if (raw is Map && raw['username'] is String) {
          username = raw['username'] as String;
          break;
        }
      }
    }
    if (username.isEmpty) {
      return const SocialPostResult(
        ok: false,
        message: 'Isi Upload-Post profile username di Pengaturan.',
      );
    }

    final title = caption.trim().isEmpty
        ? 'Klippod'
        : (caption.length > 200 ? caption.substring(0, 200) : caption);
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$_uploadPostBase/upload'),
    );
    req.headers['Authorization'] = 'Apikey $key';
    req.fields['user'] = username;
    req.fields['title'] = title;
    req.fields['caption'] = caption;
    req.fields['async_upload'] = 'true';
    if (scheduledFor != null && scheduledFor.trim().isNotEmpty) {
      req.fields['scheduled_date'] = scheduledFor.trim();
    }
    for (final p in quota.platforms) {
      req.files.add(
        http.MultipartFile.fromString('platform[]', p == 'twitter' ? 'x' : p),
      );
    }
    req.files.add(
      await http.MultipartFile.fromPath(
        'video',
        video.path,
        contentType: MediaType('video', 'mp4'),
      ),
    );
    final streamed = await _client.send(req);
    final body = await streamed.stream.bytesToString();
    Map<String, dynamic> data = const {};
    try {
      data = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {}
    if (streamed.statusCode < 200 ||
        streamed.statusCode >= 300 ||
        data['success'] == false) {
      return SocialPostResult(
        ok: false,
        message:
            (data['message'] ??
                    data['error'] ??
                    'Upload-Post video gagal (${streamed.statusCode})')
                .toString(),
      );
    }
    return SocialPostResult(
      ok: true,
      message: data['request_id'] != null
          ? 'Video dikirim ke Upload-Post (async).'
          : 'Video dikirim ke Upload-Post (${quota.platforms.join(', ')})',
      platforms: quota.platforms,
    );
  }

  Future<SocialPostResult> _postZernio({
    required SocialPostSettings settings,
    required SocialQuotaInfo quota,
    required String title,
    required String text,
  }) async {
    final key = settings.zernioApiKey.trim();
    final res = await _client.post(
      Uri.parse('$_zernioBase/posts'),
      headers: {
        'Authorization': 'Bearer $key',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'title': title,
        'text': text,
        'platforms': quota.platforms,
      }),
    );
    Map<String, dynamic> data = const {};
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {}
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return SocialPostResult(
        ok: false,
        message:
            (data['message'] ??
                    data['error'] ??
                    'Zernio gagal (${res.statusCode})')
                .toString(),
      );
    }
    return SocialPostResult(
      ok: true,
      message: 'Dikirim ke Zernio (${quota.platforms.join(', ')})',
      platforms: quota.platforms,
    );
  }
}
