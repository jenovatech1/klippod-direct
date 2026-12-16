/// Identitas produk APK berbayar (bukan listing Play Store).
///
/// Berbeda dari:
/// - KlipPod Play (`com.jenovatech.klippod`)
/// - YT Downloader gratis lama (`com.agung.ytdownloader.yt_downloader`)
class ProductFlavor {
  static const isDirectApk = true;
  static const appName = 'KlipPod Direct';
  static const applicationId = 'com.jenovatech.klippod.direct';

  /// Pembeli APK sudah bayar di luar Play → semua fitur Pro terbuka.
  static const unlockAllFeatures = true;
}
