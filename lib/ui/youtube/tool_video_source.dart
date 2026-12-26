import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../services/direct_activity.dart';
import '../../services/video_pipeline.dart';
import '../../theme/app_theme.dart';
import '../../utils/file_picker_guard.dart';
import 'youtube_paste_page.dart';

typedef ToolVideo = ({File file, String? url, String? channel});

String? toolYoutubeUrl(String input) {
  final raw = input.trim();
  final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
  if (uri == null || !['http', 'https'].contains(uri.scheme)) return null;
  final host = uri.host.toLowerCase();
  final paths = uri.pathSegments;
  String? id;
  if (host == 'youtu.be' || host == 'www.youtu.be') {
    id = paths.firstOrNull;
  } else if (host == 'youtube.com' || host.endsWith('.youtube.com')) {
    if (uri.path == '/watch') id = uri.queryParameters['v'];
    if (paths.length >= 2 &&
        ['shorts', 'live', 'embed'].contains(paths.first)) {
      id = paths[1];
    }
  }
  if (id == null || !RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id)) return null;
  return 'https://www.youtube.com/watch?v=$id';
}

// Move completed downloads out of temporary storage before handing them to editors.
Future<List<File>> keepYoutubeFiles(YoutubeImport result) async {
  Directory? destination;
  try {
    final support = await getApplicationSupportDirectory();
    final sources = await Directory(
      p.join(support.path, 'sources'),
    ).create(recursive: true);
    destination = await sources.createTemp('yt_');
    final files = <File>[];
    for (final file in result.payload.files) {
      final target = p.join(destination.path, p.basename(file.path));
      try {
        files.add(await file.rename(target));
      } on FileSystemException {
        files.add(await file.copy(target));
      }
    }
    return files;
  } catch (_) {
    if (destination != null && await destination.exists()) {
      await destination.delete(recursive: true);
    }
    rethrow;
  } finally {
    try {
      await result.folder.delete(recursive: true);
    } on FileSystemException catch (error) {
      debugPrint('Pembersihan cache YouTube: $error');
    }
  }
}

Future<ToolVideo?> pickToolVideo(
  BuildContext context,
  VideoPipeline pipeline,
  String label,
) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppTheme.surfaceHigh,
    builder: (_) => _SourceSheet(label),
  );
  if (choice == null || !context.mounted) return null;
  if (choice.isEmpty) {
    final result = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.video,
        allowCompression: false,
        withReadStream: true,
        withData: false,
      ),
    );
    if (result == null || result.files.isEmpty) return null;
    final file = await pipeline.cachePickedFile(result.files.single);
    return (file: file, url: null, channel: null);
  }
  final result = await Navigator.of(context).push<YoutubeImport>(
    MaterialPageRoute(
      builder: (_) => YoutubePastePage(url: choice, toolLabel: label),
    ),
  );
  if (result == null) return null;
  final files = await keepYoutubeFiles(result);
  final payload = result.payload;
  await DirectActivity.record(
    result.ranges.isEmpty ? 'full' : 'clip',
    title: payload.title ?? '',
    id: result.id,
    ranges: result.ranges,
  );
  return (
    file: files.single,
    url: payload.youtubeUrl,
    channel: payload.sourceChannel,
  );
}

class _SourceSheet extends StatefulWidget {
  const _SourceSheet(this.label);
  final String label;
  @override
  State<_SourceSheet> createState() => _SourceSheetState();
}

class _SourceSheetState extends State<_SourceSheet> {
  final url = TextEditingController();
  String? error;
  bool youtube = false;
  @override
  void dispose() {
    url.dispose();
    super.dispose();
  }

  void submit() {
    final value = toolYoutubeUrl(url.text);
    if (value == null) {
      setState(() => error = 'Masukkan tautan satu video YouTube.');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 4),
            Text('Pilih sumber video', style: theme.textTheme.titleLarge),
            const SizedBox(height: 14),
            ListTile(
              leading: Icon(
                Icons.photo_library_outlined,
                color: theme.colorScheme.primary,
              ),
              title: const Text('Galeri'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pop(context, ''),
            ),
            ListTile(
              leading: const Icon(
                Icons.smart_display_rounded,
                color: Color(0xffff6969),
              ),
              title: const Text('YouTube'),
              trailing: Icon(youtube ? Icons.expand_less : Icons.expand_more),
              onTap: () => setState(() => youtube = !youtube),
            ),
            if (youtube) ...[
              const SizedBox(height: 8),
              TextField(
                controller: url,
                autofocus: true,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                autocorrect: false,
                onSubmitted: (_) => submit(),
                onChanged: (_) {
                  if (error != null) setState(() => error = null);
                },
                decoration: InputDecoration(
                  hintText: 'Tempel link YouTube',
                  errorText: error,
                  suffixIcon: IconButton(
                    tooltip: 'Tempel',
                    icon: const Icon(Icons.content_paste_rounded),
                    onPressed: () async {
                      final text = (await Clipboard.getData(
                        'text/plain',
                      ))?.text?.trim();
                      if (!mounted) return;
                      setState(() {
                        if (text == null || text.isEmpty) {
                          error = 'Belum ada tautan yang disalin.';
                          return;
                        }
                        url.text = text;
                        error = null;
                      });
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: submit, child: const Text('Lihat video')),
            ],
          ],
        ),
      ),
    );
  }
}
