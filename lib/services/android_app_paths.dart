import 'package:flutter/services.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Resolves paths via the Android engine channel, including on 32-bit devices.
class AndroidAppPaths extends PathProviderPlatform {
  static const _channel = MethodChannel('com.jenovatech.klippod/paths');

  @override
  Future<String?> getTemporaryPath() => getApplicationCachePath();

  @override
  Future<String?> getApplicationCachePath() =>
      _channel.invokeMethod<String>('cache');

  @override
  Future<String?> getApplicationSupportPath() =>
      _channel.invokeMethod<String>('files');

  @override
  Future<String?> getApplicationDocumentsPath() =>
      _channel.invokeMethod<String>('documents');

  @override
  Future<String?> getExternalStoragePath() =>
      _channel.invokeMethod<String>('external');

  @override
  Future<List<String>?> getExternalCachePaths() =>
      _channel.invokeListMethod<String>('externalCaches');

  @override
  Future<List<String>?> getExternalStoragePaths({StorageDirectory? type}) =>
      _channel.invokeListMethod<String>('externalDirs', type?.name);

  @override
  Future<String?> getDownloadsPath() async => (await getExternalStoragePaths(
    type: StorageDirectory.downloads,
  ))?.firstOrNull;
}
