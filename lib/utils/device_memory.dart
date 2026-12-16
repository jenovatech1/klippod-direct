import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class DeviceMemoryInfo {
  final double availMb;
  final double totalMb;
  final double thresholdMb;
  final bool lowMemory;

  const DeviceMemoryInfo({
    required this.availMb,
    required this.totalMb,
    required this.thresholdMb,
    required this.lowMemory,
  });

  /// Estimasi longgar: sistem lowMemory, atau sisa < ~450MB, atau < 12% total.
  bool get isTight {
    if (lowMemory) return true;
    if (availMb > 0 && availMb < 450) return true;
    if (totalMb > 0 && (availMb / totalMb) < 0.12) return true;
    return false;
  }

  /// Auto Face Focus (ML Kit) berat — tidak disarankan / dinonaktifkan di RAM ketat.
  bool get autoFocusNotRecommended {
    if (lowMemory) return true;
    if (availMb > 0 && availMb < 600) return true;
    if (totalMb > 0 && totalMb < 3072) return true; // < ~3GB total
    if (totalMb > 0 && (availMb / totalMb) < 0.15) return true;
    return false;
  }

  /// Ambang hampir-kill OS. Lebih ketat dari [isTight]: dipakai untuk
  /// **hentikan render dengan pesan**, bukan matikan fitur.
  bool get isCriticalForRender {
    if (lowMemory) return true;
    if (availMb > 0 && availMb < 180) return true;
    if (availMb > 0 && thresholdMb > 0 && availMb <= thresholdMb + 40) {
      return true;
    }
    return false;
  }

  String get summary {
    final avail = availMb.round();
    final total = totalMb.round();
    if (total > 0) return 'RAM tersedia ~${avail}MB dari ~${total}MB';
    return 'RAM tersedia ~${avail}MB';
  }
}

class DeviceMemory {
  static const _channel = MethodChannel('com.jenovatech.klippod/device');

  static Future<DeviceMemoryInfo?> query() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('getMemoryInfo');
      if (raw is! Map) return null;
      final map = Map<Object?, Object?>.from(raw);
      double read(String key) {
        final v = map[key];
        if (v is num) return v.toDouble();
        return 0;
      }

      return DeviceMemoryInfo(
        availMb: read('availMb'),
        totalMb: read('totalMb'),
        thresholdMb: read('thresholdMb'),
        lowMemory: map['lowMemory'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Lempar Exception ramah kalau RAM sudah di zona LMK (supaya app tidak
  /// tertutup mendadak tanpa penjelasan). Tidak menonaktifkan fitur.
  static Future<void> throwIfCriticalForRender(String phase) async {
    final info = await query();
    if (info == null || !info.isCriticalForRender) return;
    throw Exception(
      'HP kehabisan memori saat $phase (${info.summary}). '
      'Render dihentikan supaya app tidak tertutup mendadak. '
      'Tutup aplikasi lain, lalu coba lagi. Subtitle dan backsound tetap bisa dipakai.',
    );
  }
}

/// Return `true` jika lanjut render boleh. Kalau RAM ketat, tampilkan dialog.
Future<bool> confirmRenderIfMemoryLow(BuildContext context) async {
  final info = await DeviceMemory.query();
  if (info == null || !info.isTight) return true;
  if (!context.mounted) return false;

  final proceed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('RAM perangkat rendah'),
      content: SingleChildScrollView(
        child: Text(
          '${info.summary}.\n\n'
          'Render berat bisa membuat app tertutup mendadak.\n\n'
          'Supaya lebih aman:\n'
          '• Tutup aplikasi lain di HP\n'
          '• Turunkan kualitas (Lite) jika klip panjang\n'
          '• Matikan Auto Focus jika tidak perlu\n\n'
          'Subtitle dan backsound tetap bisa dipakai. '
          'Kamu tetap bisa lanjut render sekarang.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Tetap render'),
        ),
      ],
    ),
  );
  return proceed == true;
}

/// Return `true` jika Auto Focus boleh diaktifkan. Kalau RAM ketat, tampilkan dialog.
Future<bool> confirmAutoFocusIfMemoryLow(BuildContext context) async {
  final info = await DeviceMemory.query();
  if (info == null || !info.autoFocusNotRecommended) return true;
  if (!context.mounted) return false;

  final proceed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Auto Focus tidak disarankan'),
      content: SingleChildScrollView(
        child: Text(
          '${info.summary}.\n\n'
          'Auto Face Focus memakai deteksi wajah (ML Kit) yang berat di '
          'perangkat dengan RAM rendah dan bisa membuat app crash.\n\n'
          'Disarankan matikan Auto Focus. Kamu bisa tetap nyalakan dengan risiko.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Tetap mati'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Nyalakan tetap'),
        ),
      ],
    ),
  );
  return proceed == true;
}

/// Return `true` jika lanjut render boleh. AV1 + subtitle sering gagal di HW decode.
Future<bool> confirmAv1SubtitleIfNeeded(
  BuildContext context, {
  required String? codecName,
  required bool includeSubtitles,
}) async {
  final codec = (codecName ?? '').toLowerCase();
  final isAv1 = codec.contains('av1');
  if (!isAv1 || !includeSubtitles) return true;
  if (!context.mounted) return false;
  final proceed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Video AV1 + subtitle'),
      content: const Text(
        'Video AV1 sering gagal saat subtitle di-burn. '
        'Disarankan re-encode ke H.264, atau matikan subtitle.\n\n'
        'Tetap lanjutkan render?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Lanjut'),
        ),
      ],
    ),
  );
  return proceed == true;
}
