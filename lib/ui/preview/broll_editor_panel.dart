import '../creator_page.dart';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../models/broll_models.dart';
import '../../services/pexels_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/file_picker_guard.dart';
import 'pexels_broll_sheet.dart';

class BrollEditorPanel extends StatelessWidget {
  final List<BrollItem> items;
  final double durationMs;
  final String? selectedId;
  final String pexelsApiKey;
  final String pixabayApiKey;
  final ValueChanged<String?>? onSelected;
  final ValueChanged<BrollItem> onChanged;
  final ValueChanged<String> onDeleted;
  final ValueChanged<PlatformFile> onLocalPicked;
  final ValueChanged<PexelsMediaResult> onPexelsPicked;
  final PexelsSearch? pexelsSearch;

  const BrollEditorPanel({
    super.key,
    required this.items,
    required this.durationMs,
    required this.onChanged,
    required this.onDeleted,
    required this.onLocalPicked,
    required this.onPexelsPicked,
    this.selectedId,
    this.pexelsApiKey = '',
    this.pixabayApiKey = '',
    this.onSelected,
    this.pexelsSearch,
  });

  Future<void> _pickLocal() async {
    final result = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.media,
        allowMultiple: false,
        allowCompression: false,
        withData: false,
        withReadStream: true,
      ),
    );
    if (result == null || result.files.isEmpty) return;
    onLocalPicked(result.files.single);
  }

  void _openPexels(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => PexelsBrollSheet(
        apiKey: pexelsApiKey,
        pixabayApiKey: pixabayApiKey,
        search: pexelsSearch,
        onSelected: (result) {
          Navigator.of(sheetContext).pop();
          onPexelsPicked(result);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxDuration = durationMs <= 0 ? 1.0 : durationMs;
    return Material(
      color: AppTheme.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 250),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'B-roll',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Buat gambar AI · FLUX',
                    icon: const Icon(Icons.auto_awesome),
                    onPressed: () async {
                      final f = await askArt(context, broll: true);
                      if (f != null && context.mounted)
                        onLocalPicked(
                          PlatformFile(
                            name: f.uri.pathSegments.last,
                            size: f.lengthSync(),
                            path: f.path,
                          ),
                        );
                    },
                  ),
                  TextButton.icon(
                    onPressed: _pickLocal,
                    icon: const Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 18,
                    ),
                    label: const Text('Lokal'),
                  ),
                  TextButton.icon(
                    onPressed: () => _openPexels(context),
                    icon: const Icon(Icons.travel_explore_rounded, size: 18),
                    label: const Text('Stok'),
                  ),
                ],
              ),
            ),
            const Divider(),
            if (items.isEmpty)
              const Expanded(
                child: Center(
                  child: Text(
                    'Tambah foto atau video untuk B-roll',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                  scrollDirection: Axis.horizontal,
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return _BrollCard(
                      item: item,
                      maxDurationMs: maxDuration,
                      selected: item.id == selectedId,
                      onSelected: () => onSelected?.call(item.id),
                      onChanged: onChanged,
                      onDeleted: () => onDeleted(item.id),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BrollCard extends StatelessWidget {
  static const _minSpanMs = 250.0;

  final BrollItem item;
  final double maxDurationMs;
  final bool selected;
  final VoidCallback onSelected;
  final ValueChanged<BrollItem> onChanged;
  final VoidCallback onDeleted;

  const _BrollCard({
    required this.item,
    required this.maxDurationMs,
    required this.selected,
    required this.onSelected,
    required this.onChanged,
    required this.onDeleted,
  });

  @override
  Widget build(BuildContext context) {
    final latestStart = maxDurationMs > 1 ? maxDurationMs - 1 : 0.0;
    final start = (item.startSeconds * 1000).clamp(0.0, latestStart);
    final end = (item.endSeconds * 1000).clamp(start + 1, maxDurationMs);
    return InkWell(
      onTap: onSelected,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: 210,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: AppTheme.surfaceHigh,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppTheme.accentStrong : AppTheme.separator,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          children: [
            Row(
              children: [
                _Thumbnail(item: item),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.label ??
                            (item.mediaType == BrollMediaType.video
                                ? 'Video'
                                : 'Foto'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (item.query != null)
                        Text(
                          item.query!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 9,
                            color: Colors.white54,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Hapus B-roll',
                  onPressed: onDeleted,
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    size: 19,
                    color: AppTheme.danger,
                  ),
                ),
              ],
            ),
            RangeSlider(
              values: RangeValues(start, end),
              min: 0,
              max: maxDurationMs,
              onChanged: (range) {
                var nextStart = range.start;
                var nextEnd = range.end;
                if (nextEnd - nextStart < _minSpanMs) {
                  if ((nextStart - start).abs() > (nextEnd - end).abs()) {
                    nextStart = (nextEnd - _minSpanMs).clamp(0, nextEnd);
                  } else {
                    nextEnd = (nextStart + _minSpanMs).clamp(
                      nextStart,
                      maxDurationMs,
                    );
                  }
                }
                onChanged(
                  item.copyWith(
                    startSeconds: nextStart / 1000,
                    endSeconds: nextEnd / 1000,
                  ),
                );
              },
            ),
            Row(
              children: [
                Text(_format(start), style: _timeStyle),
                const Spacer(),
                Text(
                  '${((end - start) / 1000).toStringAsFixed(1)} dtk',
                  style: _timeStyle,
                ),
                const Spacer(),
                Text(_format(end), style: _timeStyle),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static const _timeStyle = TextStyle(fontSize: 9, color: Colors.white54);

  static String _format(double ms) {
    final seconds = (ms / 1000).clamp(0, double.infinity);
    final minutes = seconds ~/ 60;
    return '$minutes:${(seconds % 60).toStringAsFixed(1).padLeft(4, '0')}';
  }
}

class _Thumbnail extends StatelessWidget {
  final BrollItem item;

  const _Thumbnail({required this.item});

  @override
  Widget build(BuildContext context) {
    final isPhoto = item.mediaType == BrollMediaType.photo;
    final file = File(item.localPath);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 42,
        height: 42,
        child: ColoredBox(
          color: AppTheme.surfaceRaised,
          child: isPhoto && file.existsSync()
              ? Image.file(
                  file,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => _fallback,
                )
              : _fallback,
        ),
      ),
    );
  }

  Widget get _fallback => Icon(
    item.mediaType == BrollMediaType.video
        ? Icons.videocam_outlined
        : Icons.image_outlined,
    size: 20,
    color: Colors.white54,
  );
}
