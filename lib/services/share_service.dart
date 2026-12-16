import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

class ShareService {
  static const _channel = MethodChannel('com.jenovatech.klippod/share');

  static const _tikTokPackages = [
    'com.zhiliaoapp.musically', // global
    'com.ss.android.ugc.trill', // beberapa region
  ];
  static const _instagramPackage = 'com.instagram.android';
  static const _youTubePackage = 'com.google.android.youtube';

  /// Share ke app tertentu via MethodChannel.
  /// Fallback ke system sheet jika app tidak terinstall atau terjadi error.
  static Future<void> _shareViaChannel(String path, String packageName) async {
    try {
      await _channel.invokeMethod<void>('shareToApp', {
        'path': path,
        'packageName': packageName,
      });
    } on PlatformException catch (e) {
      if (e.code == 'APP_NOT_FOUND' || e.code == 'SHARE_ERROR') {
        await _fallback(path);
      } else {
        await _fallback(path);
      }
    } catch (_) {
      await _fallback(path);
    }
  }

  static Future<void> _fallback(String path) async {
    await Share.shareXFiles([XFile(path)], subject: 'Video dari Klippod');
  }

  static Future<void> shareToTikTok(String path) async {
    for (final pkg in _tikTokPackages) {
      bool tried = false;
      try {
        await _channel.invokeMethod<void>('shareToApp', {
          'path': path,
          'packageName': pkg,
        });
        tried = true;
        return;
      } on PlatformException catch (e) {
        tried = true;
        if (e.code == 'APP_NOT_FOUND') continue;
        // error lain → fallback
        await _fallback(path);
        return;
      } catch (_) {
        tried = true;
        await _fallback(path);
        return;
      } finally {
        if (!tried) {} // suppress warning
      }
    }
    // semua package TikTok tidak terinstall
    await _fallback(path);
  }

  static Future<void> shareToInstagram(String path) =>
      _shareViaChannel(path, _instagramPackage);

  static Future<void> shareToYouTube(String path) =>
      _shareViaChannel(path, _youTubePackage);

  static Future<void> shareGeneral(String path) =>
      _fallback(path);
}
