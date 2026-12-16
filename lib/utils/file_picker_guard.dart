import 'dart:async';

import 'package:file_picker/file_picker.dart';

/// Global lock untuk mencegah `FilePicker.platform.pickFiles()` dipanggil
/// berbarengan (mis. user double-tap tombol pilih video/audio).
///
/// Tanpa guard, plugin bisa melempar:
/// `PlatformException(already_active, File picker is already active, ...)`.
class FilePickerGuard {
  static bool _busy = false;

  /// Jalankan `pickFiles()` yang dibungkus. Kalau sedang ada picker aktif,
  /// fungsi akan mengembalikan `null` (bukan lempar exception).
  static Future<FilePickerResult?> pickFiles(Future<FilePickerResult?> Function() action) async {
    if (_busy) return null;
    _busy = true;
    try {
      return await action();
    } finally {
      _busy = false;
    }
  }
}

