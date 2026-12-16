import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/clip_draft.dart';

/// Persistensi `ClipDraft` ke folder app documents + index ringkas.
class ClipDraftStore {
  static const _indexFileName = 'index.json';
  static const _dirName = 'clip_drafts';

  Future<Directory> _draftsDir() async {
    final root = await getApplicationDocumentsDirectory();
    final dir = Directory('${root.path}${Platform.pathSeparator}$_dirName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _draftFile(String draftId) async {
    final dir = await _draftsDir();
    final safe = draftId.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    return File('${dir.path}${Platform.pathSeparator}$safe.json');
  }

  Future<File> _indexFile() async {
    final dir = await _draftsDir();
    return File('${dir.path}${Platform.pathSeparator}$_indexFileName');
  }

  Future<void> save(ClipDraft draft) async {
    final file = await _draftFile(draft.draftId);
    await file.writeAsString(jsonEncode(draft.toJson()));
    await _upsertIndex(ClipDraftIndexEntry.fromDraft(draft));
  }

  Future<ClipDraft?> load(String draftId) async {
    try {
      final file = await _draftFile(draftId);
      if (!await file.exists()) return null;
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return null;
      return ClipDraft.fromJson(Map<String, dynamic>.from(raw));
    } catch (e) {
      debugPrint('ClipDraftStore.load($draftId): $e');
      return null;
    }
  }

  Future<void> delete(String draftId) async {
    try {
      final file = await _draftFile(draftId);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('ClipDraftStore.delete file: $e');
    }
    final index = await loadIndex();
    final next = index.where((e) => e.draftId != draftId).toList();
    await _writeIndex(next);
  }

  Future<List<ClipDraftIndexEntry>> loadIndex() async {
    try {
      final file = await _indexFile();
      if (!await file.exists()) return const [];
      final raw = jsonDecode(await file.readAsString());
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => ClipDraftIndexEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (e) {
      debugPrint('ClipDraftStore.loadIndex: $e');
      return const [];
    }
  }

  Future<void> _upsertIndex(ClipDraftIndexEntry entry) async {
    final current = await loadIndex();
    final next = [
      entry,
      ...current.where((e) => e.draftId != entry.draftId),
    ].take(40).toList();
    await _writeIndex(next);
  }

  Future<void> _writeIndex(List<ClipDraftIndexEntry> entries) async {
    try {
      final file = await _indexFile();
      await file.writeAsString(
        jsonEncode(entries.map((e) => e.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('ClipDraftStore._writeIndex: $e');
    }
  }
}
