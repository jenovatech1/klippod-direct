import 'package:klippod/services/klippod_ai.dart';
import 'package:klippod/ui/klippod_credits.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:klippod/services/android_app_paths.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/models/thread_models.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/drive_download_service.dart';
import 'package:klippod/services/external_video_import.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/services/process_recovery.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/home/dual_split_setup_page.dart';
import 'package:klippod/ui/home/dual_split_detail_page.dart';
import 'package:klippod/ui/home/imported_clips_batch_page.dart';
import 'package:klippod/ui/home/one_click_process_page.dart';
import 'package:klippod/ui/home/project_detail_page.dart';
import 'package:klippod/ui/home/project_pages.dart';
import 'package:klippod/ui/paywall/paywall_page.dart';
import 'package:klippod/ui/autocut/autocut_page.dart';
import 'package:klippod/ui/split/split_video_page.dart';
import 'package:klippod/ui/thread/thread_tools_page.dart';
import 'package:klippod/ui/thread/video_thread_page.dart';
import 'package:klippod/ui/preview/position_preview_page.dart';
import 'package:klippod/ui/settings/settings_page.dart';
import 'package:klippod/ui/dialogs/process_recovery_dialog.dart';
import 'package:klippod/ui/dialogs/app_update_sheet.dart';
import 'package:klippod/ui/youtube/youtube_paste_page.dart';
import 'package:klippod/ui/youtube/tool_video_source.dart';
import 'package:klippod/ui/youtube/channel_page.dart';
import 'package:klippod/services/app_update_service.dart';
import 'package:klippod/services/direct_activity.dart';
import 'package:klippod/services/clip_channel_service.dart';
import 'package:klippod/config/product_flavor.dart';
import 'package:klippod/utils/drive_link.dart';
import 'package:klippod/utils/file_picker_guard.dart';
import 'package:klippod/utils/device_memory.dart';
import 'package:klippod/utils/thread_text.dart';
import 'package:klippod/widgets/player_page.dart';

final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) PathProviderPlatform.instance = AndroidAppPaths();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('FlutterError: ${details.exceptionAsString()}');
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Uncaught async error: $error\n$stack');
    // Keep process alive for soft Dart failures; show snackbar if possible.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      rootScaffoldMessengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text('Terjadi error: $error'),
          duration: const Duration(seconds: 5),
        ),
      );
    });
    return true; // mark handled — reduces sudden isolate death for Dart errors
  };

  await KlippodAi.instance.restore(refresh:false);
  unawaited(KlippodAi.instance.balance().catchError((_) {}));
  runApp(const ProviderScope(child: KlippodApp()));
}

class KlippodApp extends StatelessWidget {
  const KlippodApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      title: ProductFlavor.appName,
      theme: AppTheme.dark(),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  bool _busyPickingVideo = false;
  bool _awaitingGallery = false;
  bool _preparingDialogShown = false;
  final _preparingStatus = ValueNotifier<_PreparingStatus>(
    const _PreparingStatus('Menyiapkan video…'),
  );

  final _appUpdate = AppUpdateService();
  bool _updateBannerShown = false;
  bool _startupChecksComplete = false;

  void _setPreparing(String label, [double? progress]) {
    _preparingStatus.value = _PreparingStatus(label, progress);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_runStartupChecks());
    });
  }

  Future<void> _runStartupChecks() async {
    final notice = await ProcessRecovery.instance.consumeNotice();
    if (!mounted) return;
    if (notice != null) {
      await showProcessRecoveryDialog(context, notice);
    }
    if (!mounted) return;
    _startupChecksComplete = true;
    getTemporaryDirectory().then((dir)=>cleanYoutubeTemp(dir,DateTime.now())).ignore();
    unawaited(_startExternalImportListener());
    if (Platform.isAndroid && ProductFlavor.isDirectApk && notice == null) {
      await offerKlippodAi(context, () => mounted && !_busyPickingVideo && !_preparingDialogShown);
    }
    if (mounted) unawaited(_checkAppUpdate());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _preparingStatus.dispose();
    ExternalVideoImport.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingGallery && mounted) {
      unawaited(_ensurePreparingUi());
    }
    if (state == AppLifecycleState.resumed &&
        _startupChecksComplete &&
        !_awaitingGallery &&
        !_busyPickingVideo) {
      unawaited(_checkAppUpdate());
    }
  }

  Future<void> _checkAppUpdate({bool force = false}) async {
    if (!Platform.isAndroid || !mounted) return;
    if (_busyPickingVideo || _preparingDialogShown) return;
    final info = await _appUpdate.check(ignoreSnooze: force);
    if (info == null || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (_updateBannerShown && !force) return;
    _updateBannerShown = true;
    await showAppUpdateSheet(context, info: info, service: _appUpdate);
  }

  Future<void> _ensurePreparingUi() async {
    if (!mounted) return;
    if (!_busyPickingVideo) {
      setState(() => _busyPickingVideo = true);
    }
    if (_preparingDialogShown) return;
    _preparingDialogShown = true;
    _setPreparing('Menyiapkan video…');
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => _PreparingVideoDialog(status: _preparingStatus),
    );
    await WidgetsBinding.instance.endOfFrame;
  }

  void _hidePreparingUi() {
    if (_preparingDialogShown && mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    _preparingDialogShown = false;
    if (mounted && _busyPickingVideo) {
      setState(() => _busyPickingVideo = false);
    } else {
      _busyPickingVideo = false;
    }
  }

  Future<void> _startExternalImportListener() async {
    await ExternalVideoImport.start(
      onImport: (payload) {
        if (payload.kind == 'clips') {
          return _importExternalClips(payload);
        }
        if (payload.kind == 'thread') {
          return _importExternalThread(payload);
        }
        return _importExternalVideo(payload.file!);
      },
      onError: (message) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Import video gagal: $message')));
      },
    );
  }

  Future<void> _importExternalThread(ExternalImportPayload payload) async {
    if (!mounted) return;
    ThreadResult? imported;
    final raw = payload.hooksJson;
    if (raw != null && raw.isNotEmpty) {
      imported = threadResultFromImport(raw);
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VideoThreadPage(
          initialAudio: payload.file,
          initialTranscript: payload.transcript,
          initialResult: imported,
          sourceTitle: payload.title,
        ),
      ),
    );
  }

  Future<void> _importExternalClips(ExternalImportPayload payload, {bool fromYoutube = false}) async {
    if (!mounted) return;
    final notifier = ref.read(clipFormProvider.notifier);
    final pipeline = ref.read(videoPipelineProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final files = fromYoutube ? payload.files : payload.files.take(6).toList();
      if (files.isEmpty) return;

      final hookMeta = <Map<String, dynamic>>[];
      Map<String, dynamic>? rootMeta;
      final rawJson = payload.hooksJson;
      if (rawJson != null && rawJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawJson);
          if (decoded is Map) {
            rootMeta = Map<String, dynamic>.from(decoded);
            if (decoded['clips'] is List) {
              for (final item in decoded['clips'] as List) {
                if (item is Map) {
                  hookMeta.add(Map<String, dynamic>.from(item));
                }
              }
            }
          } else if (decoded is List) {
            for (final item in decoded) {
              if (item is Map) {
                hookMeta.add(Map<String, dynamic>.from(item));
              }
            }
          }
        } catch (_) {}
      }

      final importedOk = await _runBusyVideoFlow(() async {
        final segments = <ClipSegment>[];
        for (var i = 0; i < files.length; i++) {
          final file = files[i];
          final info = await pipeline.useLocalSource(file);
          final resolved = pipeline.activeSource ?? file;
          final meta = i < hookMeta.length ? hookMeta[i] : null;
          final dur = info.duration.inMilliseconds > 0
              ? info.duration
              : Duration(
                  milliseconds:
                      ((((meta?['endSec'] as num?)?.toDouble() ?? 30) -
                                  ((meta?['startSec'] as num?)?.toDouble() ??
                                      0)) *
                              1000)
                          .round()
                          .clamp(1000, 180000),
                );
          final score = (meta?['hookScore'] as num?)?.toDouble();
          final startSec = (meta?['startSec'] as num?)?.toDouble();
          final endSec = (meta?['endSec'] as num?)?.toDouble();
          segments.add(
            ClipSegment(
              index: i,
              start: Duration.zero,
              end: dur,
              enabled: true,
              caption: meta?['title']?.toString() ?? 'Klip ${i + 1}',
              hookScore: score,
              viralityReason: startSec != null && endSec != null
                  ? 'YouTube ${startSec.toStringAsFixed(0)}s–${endSec.toStringAsFixed(0)}s'
                  : null,
              sourcePath: resolved.path,
            ),
          );
        }
        final firstResolved = File(
          segments.first.sourcePath ?? files.first.path,
        );
        final firstInfo = await pipeline.useLocalSource(firstResolved);
        notifier.prepareForNormalClip();
        notifier.setLocalFile(firstResolved, firstInfo);
        notifier.setMode(ClipMode.manual);
        notifier.setProjectKind(ProjectKind.clip);
        notifier.replaceSegments(segments);
        notifier.setProjectEntryRoute(ProjectEntryRoute.importedClips);
        final yt = payload.youtubeUrl;
        if (yt != null && yt.isNotEmpty) {
          notifier.setSourceYoutubeUrl(yt);
        }
        final channel =
            payload.sourceChannel ??
            rootMeta?['sourceChannel']?.toString() ??
            rootMeta?['channelName']?.toString();
        if (channel != null && channel.trim().isNotEmpty) {
          notifier.setSourceChannel(channel);
        }

        final imported = _transcriptFromImportMeta(rootMeta, hookMeta);
        if (imported != null) {
          notifier.applyImportedTranscript(
            full: imported.$1,
            perClip: imported.$2,
          );
        }
      });
      if (!mounted || !importedOk) return;
      final hasTranscript = rootMeta?['transcript'] != null;
      final batchTitle = rootMeta?['sourceTitle']?.toString();
      await _openImportedClipsBatchPage(sourceTitle: batchTitle);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            hasTranscript
                ? 'Transkrip tersedia. Tampilan subtitle mengikuti pilihan klip.'
                : 'Klip diimpor. Untuk subtitle, jalankan transkrip di Klippod.',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Gagal membuka klip impor: $e')),
      );
    }
  }

  /// Parse transcript dari hooksJson YT Downloader → full + per-klip (rebased ke 0).
  (TranscriptResult, Map<int, TranscriptResult>)? _transcriptFromImportMeta(
    Map<String, dynamic>? root,
    List<Map<String, dynamic>> hooks,
  ) {
    if (root == null) return null;
    final raw = root['transcript'];
    if (raw is! Map) return null;
    final cuesRaw = raw['cues'];
    final cues = <SubtitleCue>[];
    if (cuesRaw is List) {
      for (final item in cuesRaw) {
        if (item is! Map) continue;
        final startSec = (item['startSec'] as num?)?.toDouble();
        final endSec = (item['endSec'] as num?)?.toDouble();
        final text = (item['text'] ?? '').toString().trim();
        if (startSec == null || endSec == null || text.isEmpty) continue;
        final start = Duration(milliseconds: (startSec * 1000).round());
        var end = Duration(milliseconds: (endSec * 1000).round());
        if (end <= start) {
          end = start + const Duration(milliseconds: 200);
        }
        final words = <SubtitleWordTiming>[];
        final wordsRaw = item['wordTimings'];
        if (wordsRaw is List) {
          for (final rawWord in wordsRaw) {
            if (rawWord is! Map) continue;
            final word = (rawWord['word'] ?? rawWord['text'] ?? '')
                .toString()
                .trim();
            final wordStartSec =
                (rawWord['startSec'] as num?)?.toDouble() ??
                (rawWord['start'] as num?)?.toDouble();
            final wordEndSec =
                (rawWord['endSec'] as num?)?.toDouble() ??
                (rawWord['end'] as num?)?.toDouble();
            final wordStartMs = (rawWord['startMs'] as num?)?.toInt();
            final wordEndMs = (rawWord['endMs'] as num?)?.toInt();
            if (word.isEmpty ||
                (wordStartSec == null && wordStartMs == null) ||
                (wordEndSec == null && wordEndMs == null)) {
              continue;
            }
            final ws = wordStartMs != null
                ? Duration(milliseconds: wordStartMs)
                : Duration(milliseconds: (wordStartSec! * 1000).round());
            final we = wordEndMs != null
                ? Duration(milliseconds: wordEndMs)
                : Duration(milliseconds: (wordEndSec! * 1000).round());
            if (we <= ws) continue;
            words.add(SubtitleWordTiming(word: word, start: ws, end: we));
          }
        }
        cues.add(
          SubtitleCue(
            start: start,
            end: end,
            text: text,
            wordTimings: words.isEmpty ? null : words,
          ),
        );
      }
    }
    final text = (raw['text'] ?? '').toString().trim();
    if (cues.isEmpty && text.isEmpty) return null;
    final full = TranscriptResult(
      text: text.isNotEmpty ? text : cues.map((c) => c.text).join(' ').trim(),
      cues: cues,
    );

    final perClip = <int, TranscriptResult>{};
    for (var i = 0; i < hooks.length; i++) {
      final startSec = (hooks[i]['startSec'] as num?)?.toDouble() ?? 0;
      final endSec = (hooks[i]['endSec'] as num?)?.toDouble() ?? startSec + 30;
      final winStart = Duration(milliseconds: (startSec * 1000).round());
      final winEnd = Duration(milliseconds: (endSec * 1000).round());
      final clipped = <SubtitleCue>[];
      for (final c in cues) {
        if (c.end <= winStart || c.start >= winEnd) continue;
        var s = c.start < winStart ? winStart : c.start;
        var e = c.end > winEnd ? winEnd : c.end;
        s -= winStart;
        e -= winStart;
        if (s.isNegative) s = Duration.zero;
        if (e.isNegative) e = Duration.zero;
        if (e <= s) continue;
        final clippedWords = SubtitleCue.wordTimingsInWindow(
          c.wordTimings,
          winStart,
          winEnd,
          rebaseToZeroFrom: winStart,
        );
        clipped.add(
          SubtitleCue(
            start: s,
            end: e,
            text: clippedWords == null
                ? c.text
                : clippedWords.map((w) => w.word).join(' ').trim(),
            wordTimings: clippedWords,
          ),
        );
      }
      if (clipped.isEmpty) continue;
      perClip[i] = TranscriptResult(
        text: clipped.map((c) => c.text).join(' ').trim(),
        cues: clipped,
      );
    }
    if (perClip.isEmpty && cues.isEmpty) return null;
    return (full, perClip);
  }

  /// Dipanggil dari deep link / share / "Open with" (FileProvider content URI).
  Future<void> _importExternalVideo(File file) async {
    if (!mounted) return;
    final notifier = ref.read(clipFormProvider.notifier);
    final pipeline = ref.read(videoPipelineProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      notifier.prepareForNormalClip();
      await _runBusyVideoFlow(() async {
        final info = await pipeline.useLocalSource(file);
        final isAv1 = (info.codecName ?? '').toLowerCase().contains('av1');
        if (isAv1 && mounted) {
          messenger.showSnackBar(
            const SnackBar(
              content: Text(
                'Video AV1 terdeteksi. Fitur subtitle mungkin tidak berfungsi optimal. Disarankan gunakan video H.264/MP4.',
              ),
              duration: Duration(seconds: 5),
            ),
          );
        }
        notifier.setLocalFile(file, info);
      });
      if (!mounted) return;
      await _openProjectDetail();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Gagal membuka video impor: $e')),
      );
    }
  }

  Future<bool> _pickVideo(
    ClipFormNotifier notifier, {
    bool openEditorAfterPick = false,
    bool asSecondary = false,
  }) async {
    final messenger = ScaffoldMessenger.of(context);

    if (ref.read(clipFormProvider).projectKind == ProjectKind.dualSplit) {
      final pipeline = ref.read(videoPipelineProvider);
      try {
        final source = await pickToolVideo(context, pipeline,
            asSecondary ? 'Cam · Video bawah' : 'Cam · Video atas');
        if (source == null || !mounted) return false;
        await _ensurePreparingUi();
        final ok = await _finishLocalVideo(
          notifier: notifier, pipeline: pipeline, messenger: messenger,
          cached: source.file, asSecondary: asSecondary,
        );
        if (ok && !asSecondary) {
          notifier.setSourceYoutubeUrl(source.url);
          notifier.setSourceChannel(source.channel);
        }
        if (ok && mounted && openEditorAfterPick) await _openEditor();
        return ok;
      } catch (e) {
        _hidePreparingUi();
        if (mounted) messenger.showSnackBar(SnackBar(content: Text('Gagal membuka video: $e')));
        return false;
      }
    }

    // System picker (SAF / photo picker) — no READ_MEDIA_* runtime permission.
    // Dialog dulu, baru gallery — pas user balik dari picker loading sudah ada
    // (file_picker sering copy file dulu baru return, 1–3 detik layar kosong).
    await _ensurePreparingUi();
    _setPreparing('Buka galeri, pilih videonya…');
    _awaitingGallery = true;
    FilePickerResult? result;
    try {
      result = await FilePickerGuard.pickFiles(
        () => FilePicker.platform.pickFiles(
          type: FileType.video,
          allowCompression: false,
          withReadStream: false,
          withData: false,
          onFileLoading: (status) {
            if (status == FilePickerStatus.picking) {
              unawaited(_ensurePreparingUi());
              _setPreparing('Mengambil video dari galeri…');
            }
          },
        ),
      );
    } finally {
      _awaitingGallery = false;
    }
    if (result == null || result.files.isEmpty) {
      _hidePreparingUi();
      return false;
    }

    final pipeline = ref.read(videoPipelineProvider);
    try {
      await _ensurePreparingUi();
      _setPreparing('Menyalin video ke Klippod…');
      final cached = await pipeline.cachePickedFile(
        result.files.single,
        onProgress: (p, label) => _setPreparing(label, p),
      );
      return _finishLocalVideo(
        notifier: notifier,
        pipeline: pipeline,
        messenger: messenger,
        cached: cached,
        openEditorAfterPick: openEditorAfterPick,
        asSecondary: asSecondary,
      );
    } catch (e) {
      _hidePreparingUi();
      if (!mounted) return false;
      messenger.showSnackBar(SnackBar(content: Text('Gagal membuka file: $e')));
      return false;
    }
  }

  Future<bool> _finishLocalVideo({
    required ClipFormNotifier notifier,
    required VideoPipeline pipeline,
    required ScaffoldMessengerState messenger,
    required File cached,
    bool openEditorAfterPick = false,
    bool asSecondary = false,
  }) async {
    try {
      _setPreparing('Membaca info video…');
      final info = await pipeline.useLocalSource(cached);
      final isAv1 = (info.codecName ?? '').toLowerCase().contains('av1');
      if (isAv1 && mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'Video AV1 terdeteksi. Fitur subtitle mungkin tidak berfungsi optimal. Disarankan gunakan video H.264/MP4.',
            ),
            duration: Duration(seconds: 5),
          ),
        );
      }
      if (asSecondary) {
        notifier.setSecondaryLocalFile(cached, info);
      } else {
        notifier.setLocalFile(cached, info);
      }
      _hidePreparingUi();
      if (mounted && openEditorAfterPick) {
        await _openEditor();
      }
      return true;
    } catch (e) {
      _hidePreparingUi();
      if (!mounted) return false;
      messenger.showSnackBar(SnackBar(content: Text('Gagal membuka file: $e')));
      return false;
    }
  }

  Future<bool> _pasteDriveLink(
    ClipFormNotifier notifier, {
    bool asSecondary = false,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final controller = TextEditingController();
    final link = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tempel link Google Drive'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'https://drive.google.com/file/d/…',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.url,
              maxLines: 3,
            ),
            const SizedBox(height: 12),
            Text(
              'File harus video, bukan YouTube. Ubah akses ke '
              '"Siapa saja yang punya link" (Anyone with the link).',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Unduh'),
          ),
        ],
      ),
    );
    if (link == null || link.isEmpty || !mounted) return false;
    if (!looksLikeDriveUrl(link) || driveFileId(link) == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Link Drive tidak valid. Tempel link file '
            '(file/d/ID atau open?id=ID), bukan folder/YouTube.',
          ),
        ),
      );
      return false;
    }

    await _ensurePreparingUi();
    _setPreparing('Mengunduh dari Google Drive…');
    final pipeline = ref.read(videoPipelineProvider);
    try {
      final downloaded = await DriveDownloadService().downloadToCache(
        link,
        onProgress: (p, label) => _setPreparing(label, p),
      );
      _setPreparing('Menyalin video ke Klippod…');
      final cached = await pipeline.cacheLocalFile(
        downloaded,
        onProgress: (p, label) => _setPreparing(label, p),
      );
      try {
        if (await downloaded.exists()) await downloaded.delete();
      } catch (_) {}
      return _finishLocalVideo(
        notifier: notifier,
        pipeline: pipeline,
        messenger: messenger,
        cached: cached,
        asSecondary: asSecondary,
      );
    } catch (e) {
      _hidePreparingUi();
      if (!mounted) return false;
      messenger.showSnackBar(SnackBar(content: Text('$e')));
      return false;
    }
  }

  Future<void> _pickOverlayImage() async {
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(clipFormProvider.notifier);
    final pipeline = ref.read(videoPipelineProvider);
    final result = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(
        type: FileType.image,
        allowCompression: false,
        withReadStream: true,
        withData: false,
      ),
    );
    if (result == null || result.files.isEmpty) return;
    try {
      final cached = await pipeline.cacheOverlayImage(result.files.single);
      notifier.setOverlayImage(cached.path);
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Gagal memuat gambar: $e')),
      );
    }
  }

  Future<void> _openAutocut() async {
    if (!mounted) return;
    ref.read(clipFormProvider.notifier).markTemplateProject();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AutocutPage(pipeline: ref.read(videoPipelineProvider)),
      ),
    );
  }

  Future<void> _openSettingsPage() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const SettingsPage()));
  }

  Future<void> _openYoutubePaste(String url, {bool preset = false}) async {
    final result = await Navigator.of(context).push<YoutubeImport>(
      MaterialPageRoute(builder: (_) => YoutubePastePage(url: url, fullOnly: preset)),
    );
    if (result == null) return;
    final payload = result.payload;
    final List<File> cached;
    try {
      cached = await keepYoutubeFiles(result);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal menyimpan klip: $error')));
      }
      return;
    }
    if (!mounted) return;
    await DirectActivity.record(payload.kind=='clips'?'clip':'full',title:payload.title??'',id:result.id,ranges:result.ranges);
    if(!mounted)return;
    if (payload.kind == 'clips') {
      await _importExternalClips(ExternalImportPayload(
        kind: 'clips',
        files: cached,
        sourceChannel: payload.sourceChannel,
        youtubeUrl: payload.youtubeUrl,
        hooksJson: payload.hooksJson,
      ), fromYoutube: true);
      return;
    }
    final notifier = ref.read(clipFormProvider.notifier);
    final pipeline = ref.read(videoPipelineProvider);
    final messenger = ScaffoldMessenger.of(context);
    await _ensurePreparingUi();
    notifier.prepareForNormalClip();
    final ok = await _finishLocalVideo(
      notifier: notifier,
      pipeline: pipeline,
      messenger: messenger,
      cached: cached.single,
    );
    if (!ok || !mounted) return;
    notifier.setSourceYoutubeUrl(payload.youtubeUrl);
    notifier.setSourceChannel(payload.sourceChannel);
    if (preset) notifier.selectVideoPreset(ClipLayoutTemplate.midnightStory);
    await _openProjectDetail();
  }

  Future<void> _submitYoutubeFromHome(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    if (ClipChannelService.looksLikeChannelInput(trimmed)) {
      await _openYoutubeChannel(initialInput: trimmed);
      return;
    }
    await _openYoutubePaste(trimmed);
  }

  Future<void> _openYoutubeChannel({String? initialInput}) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => YoutubeChannelPage(
          initialInput: initialInput,
          onPickVideoUrl: (videoUrl) {
            Navigator.of(context).pop();
            unawaited(
              _openYoutubePaste(videoUrl),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openSplitVideo() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            SplitVideoPage(pipeline: ref.read(videoPipelineProvider)),
      ),
    );
  }

  Future<void> _openThreadTools() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const ThreadToolsPage()));
  }

  Future<void> _openPaywall() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const PaywallPage()));
  }

  Future<void> _startDualSplitProject() async {
    final notifier = ref.read(clipFormProvider.notifier);
    notifier.prepareForDualSplitSession();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => DualSplitSetupPage(
          onPickPrimary: () => _pickVideo(notifier),
          onPickSecondary: () => _pickVideo(notifier, asSecondary: true),
          onContinue: () {
            Navigator.of(ctx).pushReplacement(
              MaterialPageRoute(builder: (_) => _dualSplitDetailPage()),
            );
          },
        ),
      ),
    );
  }

  Widget _dualSplitDetailPage() {
    final notifier = ref.read(clipFormProvider.notifier);
    return DualSplitDetailPage(
      pipeline: ref.read(videoPipelineProvider),
      onPickVideo: () => _pickVideo(notifier),
      onPickSecondaryVideo: () => _pickVideo(notifier, asSecondary: true),
      onOpenSettings: _openSettingsPage,
      onPickOverlayImage: _pickOverlayImage,
      onGenerateQueue: _generateQueueAndRender,
      onOpenRenderResults: () {
        unawaited(_openOneClickResultsPage());
      },
    );
  }

  Widget _projectDetailPage() {
    final notifier = ref.read(clipFormProvider.notifier);
    return ProjectDetailPage(
      pipeline: ref.read(videoPipelineProvider),
      onPickVideo: () => _pickVideo(notifier),
      onPasteDriveLink: () {
        unawaited(_pasteDriveLink(notifier));
      },
      onPickSecondaryVideo: () => _pickVideo(notifier, asSecondary: true),
      onOpenSettings: _openSettingsPage,
      onOpenEditor: _openEditor,
      onPickOverlayImage: _pickOverlayImage,
      onGenerateQueue: _generateQueueAndRender,
      onOpenRenderResults: () {
        unawaited(_openOneClickResultsPage());
      },
    );
  }

  bool _shouldOpenOneClickResults(RecentProject project, ClipFormState live) {
    if (project.entryRoute == ProjectEntryRoute.oneClick) return true;
    if (live.projectEntryRoute == ProjectEntryRoute.oneClick) return true;
    if (live.mode != ClipMode.auto) return false;
    final autoClips = live.segments
        .where((s) => s.enabled && s.start != null && s.end != null)
        .length;
    if (autoClips == 0) return false;
    if (live.queue.isNotEmpty) return true;
    return autoClips >= 2;
  }

  bool _shouldOpenImportedClips(RecentProject project, ClipFormState live) {
    if (project.entryRoute == ProjectEntryRoute.importedClips) return true;
    if (live.projectEntryRoute == ProjectEntryRoute.importedClips) return true;
    // Proyek lama: Get Clip menyimpan tiap file di ClipSegment.sourcePath.
    return live.segments.any((s) => (s.sourcePath ?? '').trim().isNotEmpty);
  }

  Future<void> _openImportedClipsBatchPage({String? sourceTitle}) async {
    final notifier = ref.read(clipFormProvider.notifier);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ImportedClipsBatchPage(
          pipeline: ref.read(videoPipelineProvider),
          sourceTitle: sourceTitle,
          onOpenSettings: _openSettingsPage,
          onPickOverlayImage: _pickOverlayImage,
          onPickVideo: () => _pickVideo(notifier),
          onPickSecondaryVideo: () => _pickVideo(notifier, asSecondary: true),
          onGenerateQueue: _generateQueueAndRender,
        ),
      ),
    );
  }

  Future<void> _startPreset() async {
    var url = '';
    final input = await showModalBottomSheet<String>(
      context: context, isScrollControlled: true, showDragHandle: true,
      builder: (ctx) => SafeArea(child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Preset', style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: () => Navigator.pop(ctx, ''),
            icon: const Icon(Icons.video_library_outlined), label: const Text('Pilih video dari perangkat')),
          const SizedBox(height: 16),
          Builder(builder: (context) {
            void submit() {
              if (url.trim().isNotEmpty) Navigator.pop(ctx, url.trim());
            }
            return TextField(keyboardType: TextInputType.url, onChanged: (v) => url = v,
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(labelText: 'Atau tempel tautan YouTube',
                suffixIcon: IconButton(onPressed: submit, icon: const Icon(Icons.arrow_forward))));
          }),
        ])),
      )),
    );
    if (!mounted || input == null) return;
    if (input.isEmpty) {
      await _startVideoProject(preset: true);
    } else {
      await _openYoutubePaste(input, preset: true);
    }
  }

  Future<void> _startVideoProject({LayoutMode? layoutPreset, bool preset = false}) async {
    if (_busyPickingVideo) return;
    final notifier = ref.read(clipFormProvider.notifier);
    notifier.prepareForNormalClip();
    if (layoutPreset != null) {
      notifier.setLayoutMode(layoutPreset);
    }
    final picked = await _pickVideo(notifier);
    if (!mounted || !picked) return;
    if (preset) notifier.selectVideoPreset(ClipLayoutTemplate.midnightStory);
    await _openProjectDetail();
  }

  Future<void> _openProjectDetail() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => _projectDetailPage()));
    if (mounted) setState(() {});
  }

  Future<void> _openOneClickResultsPage() async {
    final pipeline = ref.read(videoPipelineProvider);
    final notifier = ref.read(clipFormProvider.notifier);
    final state = ref.read(clipFormProvider);
    final duration = state.sourceInfo?.duration ?? Duration.zero;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OneClickProcessPage(
          pipeline: pipeline,
          processFrom: Duration.zero,
          processTo: duration,
          resumeAtDone: true,
          onOpenSettings: _openSettingsPage,
          onPickOverlayImage: _pickOverlayImage,
          onPickVideo: () async => _pickVideo(notifier),
          onPickSecondaryVideo: () async =>
              _pickVideo(notifier, asSecondary: true),
          onGenerateQueue: _generateQueueAndRender,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openAdvancedProjectDetail() async {
    final notifier = ref.read(clipFormProvider.notifier);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (pageContext) => ProjectDetailPage(
          pipeline: ref.read(videoPipelineProvider),
          onPickVideo: () => _pickVideo(notifier),
          onPickSecondaryVideo: () => _pickVideo(notifier, asSecondary: true),
          onOpenSettings: _openSettingsPage,
          onOpenEditor: () => Navigator.of(pageContext).pop(),
          onPickOverlayImage: _pickOverlayImage,
          onGenerateQueue: _generateQueueAndRender,
          onOpenRenderResults: () {
            unawaited(_openOneClickResultsPage());
          },
        ),
      ),
    );
  }

  Future<void> _openEditor() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PositionPreviewPage(
          pipeline: ref.read(videoPipelineProvider),
          onPickOverlayImage: _pickOverlayImage,
          onPickVideo: () => _pickVideo(ref.read(clipFormProvider.notifier)),
          onPickSecondaryVideo: () => _pickVideo(
            ref.read(clipFormProvider.notifier),
            asSecondary: true,
          ),
          onOpenSettings: _openSettingsPage,
          onOpenAdvanced: _openAdvancedProjectDetail,
          onGenerateQueue: _generateQueueAndRender,
          onPlayJob: _openPlayer,
        ),
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  bool _enqueueWithValidation(
    BuildContext context,
    ClipFormState state,
    ClipFormNotifier notifier, {
    bool selectedOnly = false,
  }) {
    if (state.localPath == null &&
        !state.segments.any((s) => (s.sourcePath ?? '').isNotEmpty)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Pilih file video dulu.')));
      return false;
    }
    notifier.enqueueJobs(selectedOnly: selectedOnly);
    return true;
  }

  Future<void> _generateQueueAndRender() async {
    final state = ref.read(clipFormProvider);
    final notifier = ref.read(clipFormProvider.notifier);
    final pipeline = ref.read(videoPipelineProvider);
    final ai = ref.read(aiOrchestratorProvider);
    final messenger = ScaffoldMessenger.of(context);

    final ok = _enqueueWithValidation(context, state, notifier);
    if (!ok) return;
    if (!await confirmRenderIfMemoryLow(context)) return;
    if (!mounted) return;
    if (!await confirmAv1SubtitleIfNeeded(
      context,
      codecName: state.sourceInfo?.codecName,
      includeSubtitles: state.includeSubtitles,
    )) {
      return;
    }

    final addWatermark = await ref
        .read(purchaseNotifierProvider.notifier)
        .shouldAddBrandingWatermark();
    final queueError = await notifier.processQueue(
      pipeline: pipeline,
      aiOrchestrator: ai,
      addWatermark: addWatermark,
    );
    if (queueError != null) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(queueError)));
      return;
    }
    final latest = ref.read(clipFormProvider);
    final hasFailed = latest.queue.any(
      (job) => job.status == RenderStatus.failed,
    );
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          hasFailed
              ? 'Render selesai, ada klip gagal. Cek detail di antrian.'
              : 'Render selesai.',
        ),
      ),
    );
  }

  void _openPlayer(RenderJob job) {
    final path = job.outputPath;
    if (path == null) return;
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(path: path, title: job.label),
      ),
    );
  }

  Future<bool> _runBusyVideoFlow(Future<void> Function() action) async {
    if (!mounted) return false;
    await _ensurePreparingUi();
    try {
      await action();
      return true;
    } catch (e, st) {
      debugPrint('Import/prepare video gagal: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal memuat video: $e'),
            duration: const Duration(seconds: 5),
          ),
        );
      }
      return false;
    } finally {
      _hidePreparingUi();
    }
  }

  Future<void> _openRecentProject(RecentProject project) async {
    final path = project.localPath;
    if (path == null || path.isEmpty) return;
    final file = File(path);
    if (!await file.exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('File proyek sudah tidak tersedia.')),
      );
      return;
    }
    final notifier = ref.read(clipFormProvider.notifier);
    final pipeline = ref.read(videoPipelineProvider);
    try {
      await _runBusyVideoFlow(() async {
        final info = await pipeline.useLocalSource(file);
        final restored = await notifier.restoreCachedProjectForPath(
          path,
          info,
          entryRoute: project.entryRoute,
          kind: project.kind,
          fallbackRatio: project.ratio,
        );
        if (!restored) {
          if (project.kind == ProjectKind.dualSplit) {
            notifier.setLayoutMode(LayoutMode.dualSplit);
            final secPath = project.secondaryLocalPath;
            if (secPath != null && await File(secPath).exists()) {
              final secInfo = await pipeline.probeLocalFile(File(secPath));
              notifier.setSecondaryLocalFile(File(secPath), secInfo);
            }
          }
          notifier.setLocalFile(file, info);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Edit lama proyek ini belum tersimpan terpisah. Video dibuka dengan pengaturan awal.',
                ),
              ),
            );
          }
        }
      });
      if (!mounted) return;
      final live = ref.read(clipFormProvider);
      if (project.kind == ProjectKind.clip &&
          _shouldOpenImportedClips(project, live)) {
        notifier.setProjectEntryRoute(ProjectEntryRoute.importedClips);
      } else if (project.kind == ProjectKind.clip &&
          _shouldOpenOneClickResults(project, live)) {
        notifier.setProjectEntryRoute(ProjectEntryRoute.oneClick);
      }
      switch (project.kind) {
        case ProjectKind.template:
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  AutocutPage(pipeline: pipeline, initialVideoPath: path),
            ),
          );
          break;
        case ProjectKind.dualSplit:
          if (project.secondaryLocalPath != null &&
              await File(project.secondaryLocalPath!).exists()) {
            if (!mounted) return;
            await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => _dualSplitDetailPage()),
            );
          } else {
            if (!mounted) return;
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (ctx) => DualSplitSetupPage(
                  onPickPrimary: () => _pickVideo(notifier),
                  onPickSecondary: () =>
                      _pickVideo(notifier, asSecondary: true),
                  onContinue: () {
                    Navigator.of(ctx).pushReplacement(
                      MaterialPageRoute(builder: (_) => _dualSplitDetailPage()),
                    );
                  },
                ),
              ),
            );
          }
          break;
        case ProjectKind.clip:
          if (_shouldOpenImportedClips(project, live)) {
            await _openImportedClipsBatchPage();
          } else {
            // Selalu buka detail video; hasil render diakses lewat tombol di detail.
            await _openProjectDetail();
          }
          break;
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Gagal membuka proyek: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(clipFormProvider);

    return HomeScaffoldShell(
      body: HomeLandingPage(
        state: state,
        busyPicking: _busyPickingVideo,
        onOpenPreset: ProductFlavor.isDirectApk ? _startPreset : null,
        onCreateVideo: _busyPickingVideo ? () {} : _startVideoProject,
        onOpenAutomatic: _busyPickingVideo ? () {} : _openAutocut,
        onOpenDualSplit: _busyPickingVideo ? () {} : _startDualSplitProject,
        onOpenSettings: _busyPickingVideo ? () {} : _openSettingsPage,
        onOpenProject: _busyPickingVideo ? (_) {} : _openRecentProject,
        onDeleteProject: _busyPickingVideo
            ? (_) async {}
            : (project) async {
                final messenger = ScaffoldMessenger.of(context);
                final confirmed = await showModalBottomSheet<bool>(
                  context: context,
                  backgroundColor: AppTheme.surfaceHigh,
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                  ),
                  builder: (sheetContext) {
                    return SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Hapus proyek ini?',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              project.title,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                onPressed: () =>
                                    Navigator.of(sheetContext).pop(true),
                                child: const Text('Hapus dari daftar'),
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton(
                                onPressed: () =>
                                    Navigator.of(sheetContext).pop(false),
                                child: const Text('Batal'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
                if (confirmed != true || !mounted) return;
                await ref
                    .read(clipFormProvider.notifier)
                    .deleteRecentProject(project.id);
                ref
                    .read(videoPipelineProvider)
                    .deleteProjectSource(project.localPath); // fire-and-forget
                if (!mounted) return;
                messenger.showSnackBar(
                  const SnackBar(content: Text('Proyek dihapus dari daftar.')),
                );
              },
        onOpenPaywall: _busyPickingVideo ? () {} : _openPaywall,
        onOpenSplit: _busyPickingVideo ? () {} : _openSplitVideo,
        onOpenThreadTools: _busyPickingVideo ? () {} : _openThreadTools,
        onOpenChannel: ProductFlavor.isDirectApk && !_busyPickingVideo
            ? () {
                unawaited(_openYoutubeChannel());
              }
            : null,
        onSubmitYoutube: _busyPickingVideo
            ? (_) {}
            : (url) {
                unawaited(_submitYoutubeFromHome(url));
              },
      ),
    );
  }
}

class _PreparingStatus {
  final String label;
  final double? progress;
  const _PreparingStatus(this.label, [this.progress]);
}

class _PreparingVideoDialog extends StatefulWidget {
  final ValueNotifier<_PreparingStatus> status;

  const _PreparingVideoDialog({required this.status});

  @override
  State<_PreparingVideoDialog> createState() => _PreparingVideoDialogState();
}

class _PreparingVideoDialogState extends State<_PreparingVideoDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: AppTheme.surfaceHigh,
            border: Border.all(color: AppTheme.separator),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 76,
                height: 76,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    RotationTransition(
                      turns: _spin,
                      child: SizedBox(
                        width: 76,
                        height: 76,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: AppTheme.accent.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    RotationTransition(
                      turns: Tween(begin: 1.0, end: 0.0).animate(_spin),
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.accentStrong.withValues(alpha: 0.35),
                        ),
                      ),
                    ),
                    const Icon(
                      Icons.movie_creation_outlined,
                      color: AppTheme.accentStrong,
                      size: 28,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              ValueListenableBuilder<_PreparingStatus>(
                valueListenable: widget.status,
                builder: (context, status, _) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        status.label,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 10),
                      if (status.progress != null) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: status.progress!.clamp(0.05, 1.0),
                            minHeight: 6,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      Text(
                        'Video besar (beberapa ratus MB) bisa butuh waktu. '
                        'Jangan tutup app.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
