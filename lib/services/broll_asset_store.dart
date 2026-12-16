import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Owns durable copies of imported and downloaded B-roll media.
class BrollAssetStore {
  static const String directoryName = 'broll_assets';

  Future<Directory> assetsDirectory() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory(p.join(support.path, directoryName));
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<File> importFile(File source, {required String assetId}) async {
    if (!await source.exists()) {
      throw ArgumentError.value(source.path, 'source', 'file does not exist');
    }
    final extension = p.extension(source.path);
    final destination = await _destination(assetId, extension);
    if (p.equals(source.absolute.path, destination.absolute.path)) {
      return destination;
    }
    return _atomicCopy(source, destination);
  }

  Future<File> persistDownloadedFile(File source, {required String assetId}) =>
      importFile(source, assetId: assetId);

  Future<File> persistDownloadedBytes(
    Uint8List bytes, {
    required String assetId,
    required String extension,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError.value(bytes, 'bytes', 'must not be empty');
    }
    final destination = await _destination(assetId, extension);
    final temporary = File('${destination.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    if (await destination.exists()) await destination.delete();
    return temporary.rename(destination.path);
  }

  Future<void> delete(String localPath) async {
    final directory = await assetsDirectory();
    final file = File(localPath);
    if (!p.isWithin(directory.path, file.absolute.path)) return;
    if (await file.exists()) await file.delete();
  }

  Future<File> _destination(String assetId, String extension) async {
    final safeId = assetId.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (safeId.isEmpty) {
      throw ArgumentError.value(assetId, 'assetId', 'must not be empty');
    }
    var safeExtension = extension.trim().toLowerCase();
    if (safeExtension.isNotEmpty && !safeExtension.startsWith('.')) {
      safeExtension = '.$safeExtension';
    }
    if (!RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(safeExtension)) {
      safeExtension = '';
    }
    final directory = await assetsDirectory();
    return File(p.join(directory.path, '$safeId$safeExtension'));
  }

  Future<File> _atomicCopy(File source, File destination) async {
    final temporary = File('${destination.path}.tmp');
    if (await temporary.exists()) await temporary.delete();
    await source.copy(temporary.path);
    if (await destination.exists()) await destination.delete();
    return temporary.rename(destination.path);
  }
}
