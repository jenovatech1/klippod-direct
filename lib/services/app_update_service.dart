import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'package:klippod/config/update_config.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.versionCode,
    required this.apkUrl,
    this.notes = '',
    this.availableVersionCode,
  });

  final String version;
  final int versionCode;
  final String apkUrl;
  final String notes;

  /// Kompatibel dengan sheet UI lama (Play).
  final int? availableVersionCode;
}

/// Update via GitHub Releases — channel Direct saja.
/// Tidak menyentuh `jenovatech1/yt-downloader`.
class AppUpdateService {
  static const _channel = MethodChannel('klippod_direct/updater');
  static const _storageSnoozeUntil = 'direct_update_snooze_until_ms';
  static const _storageSnoozeCode = 'direct_update_snooze_code';

  final ValueNotifier<AppUpdateInfo?> available = ValueNotifier(null);
  String currentVersion = '';
  int currentVersionCode = 0;
  bool _checking = false;
  static bool _installing = false;

  Future<AppUpdateInfo?> check({bool ignoreSnooze = false}) async {
    if (_checking) return available.value;
    _checking = true;
    try {
      final info = await PackageInfo.fromPlatform();
      currentVersion = info.version;
      currentVersionCode = int.tryParse(info.buildNumber) ?? 0;

      final client = HttpClient();
      client.userAgent = 'klippod-direct';
      try {
        final request = await client.getUrl(
          Uri.parse(UpdateConfig.latestJsonUrl),
        );
        final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
        if (response.statusCode != 200) return available.value;

        final body = await response.transform(utf8.decoder).join();
        final json = jsonDecode(body) as Map<String, dynamic>;
        final packageName = (json['package'] as String?)?.trim() ?? '';
        // Abaikan payload yang bukan KlipPod Direct (proteksi salah-repo).
        if (packageName.isNotEmpty &&
            packageName != 'com.jenovatech.klippod.direct') {
          available.value = null;
          return null;
        }
        final remoteCode = (json['versionCode'] as num?)?.toInt() ?? 0;
        final remoteVersion = json['version'] as String? ?? '';
        final apkUrl = json['url'] as String? ?? '';
        if (remoteCode <= currentVersionCode || apkUrl.isEmpty) {
          available.value = null;
          return null;
        }

        if (!ignoreSnooze) {
          // Snooze sederhana via shared prefs file di temp — cukup untuk Direct.
          final snoozeFile = await _snoozeFile();
          if (await snoozeFile.exists()) {
            try {
              final raw = jsonDecode(await snoozeFile.readAsString()) as Map;
              final until = (raw['until'] as num?)?.toInt() ?? 0;
              final code = (raw['code'] as num?)?.toInt();
              if (code == remoteCode &&
                  DateTime.now().millisecondsSinceEpoch < until) {
                return null;
              }
            } catch (_) {}
          }
        }

        final update = AppUpdateInfo(
          version: remoteVersion,
          versionCode: remoteCode,
          apkUrl: apkUrl,
          notes: json['notes'] as String? ?? '',
          availableVersionCode: remoteCode,
        );
        available.value = update;
        return update;
      } finally {
        client.close();
      }
    } catch (e) {
      debugPrint('Cek update Direct: $e');
      return available.value;
    } finally {
      _checking = false;
    }
  }

  Future<void> snooze(
    int? versionCode, {
    Duration forDuration = const Duration(days: 3),
  }) async {
    final snoozeFile = await _snoozeFile();
    await snoozeFile.writeAsString(
      jsonEncode({
        'until': DateTime.now().add(forDuration).millisecondsSinceEpoch,
        'code': versionCode,
        'keyUntil': _storageSnoozeUntil,
        'keyCode': _storageSnoozeCode,
      }),
    );
  }

  Future<File> _snoozeFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/direct_update_snooze.json');
  }

  /// Untuk kompatibilitas sheet: unduh lalu siap install.
  Future<String> startFlexible() async {
    await downloadAndInstall(onProgress: (_) {});
    return 'success';
  }

  Future<void> completeFlexible() async {
    // Install sudah dipicu di downloadAndInstall.
  }

  Future<bool> requestInstallPermission() async =>
      await _channel.invokeMethod<bool>('requestInstallPermission') == true;

  Future<void> downloadAndInstall({
    required void Function(double progress) onProgress,
    void Function()? onAllowed,
  }) async {
    if (_installing) throw StateError('Update sedang berjalan.');
    final update = available.value;
    if (update == null) throw StateError('Update tidak tersedia.');
    _installing = true;
    try {
      if (await _channel.invokeMethod<bool>('canInstallUpdates') != true) {
        throw const AppUpdatePermissionException();
      }
      onAllowed?.call();
      final file = await _downloadApk(update, onProgress);
      final status = await _channel.invokeMethod<String>('installApk', {
        'path': file.path,
      });
      if (status == 'need_permission') {
        throw const AppUpdatePermissionException();
      }
      if (status != 'ok') throw PlatformException(code: 'install_failed');
    } finally {
      _installing = false;
    }
  }

  Future<File> _downloadApk(
    AppUpdateInfo update,
    void Function(double progress) onProgress,
  ) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/klippod-direct-update.apk');
    final receipt = File('${file.path}.json');
    final partial = File('${file.path}.part');
    if (await receipt.exists() && await file.exists()) {
      try {
        final saved = jsonDecode(await receipt.readAsString());
        final length = await file.length();
        if (saved is Map &&
            saved['versionCode'] == update.versionCode &&
            saved['url'] == update.apkUrl &&
            length > 0 &&
            saved['bytes'] == length) {
          onProgress(1);
          return file;
        }
      } on FormatException {
        // Ignore an incomplete receipt left by an interrupted write.
      }
    }
    final client = HttpClient()..userAgent = 'klippod-direct';
    try {
      final request = await client.getUrl(Uri.parse(update.apkUrl));
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final total = response.contentLength;
      var received = 0;
      await response
          .timeout(const Duration(seconds: 40))
          .map((chunk) {
            received += chunk.length;
            if (total > 0 && received < total) onProgress(received / total);
            return chunk;
          })
          .pipe(partial.openWrite());
      if (received == 0 ||
          (total >= 0 && received != total) ||
          await partial.length() != received) {
        throw const HttpException('Unduhan tidak lengkap.');
      }
      if (await receipt.exists()) await receipt.delete();
      await partial.rename(file.path);
      await receipt.writeAsString(
        jsonEncode({
          'versionCode': update.versionCode,
          'url': update.apkUrl,
          'bytes': received,
        }),
        flush: true,
      );
      onProgress(1);
      return file;
    } finally {
      client.close(force: true);
      if (await partial.exists()) await partial.delete();
    }
  }
}

class AppUpdatePermissionException implements Exception {
  const AppUpdatePermissionException();
}

/// Alias hasil agar sheet tidak bergantung ke package in_app_update.
class AppUpdateResult {
  static const success = 'success';
}
