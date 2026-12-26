import 'package:klippod/ui/klippod_credits.dart';
import 'package:klippod/services/klippod_ai.dart';
import '../moment_deck.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:async';
import '../../services/direct_activity.dart';
import '../settings/settings_page.dart';
import '../../utils/clip_suggest_prompt.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/external_video_import.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/services/youtube_clip_sections.dart';
import 'package:klippod/services/youtube_sources.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/ui/youtube/youtube_preview.dart';
import 'package:klippod/utils/manual_ranges_parser.dart';
import 'package:klippod/utils/api_key_link.dart';
import 'package:klippod/services/own_ai_clip.dart';
import 'package:klippod/widgets/own_ai_clip_panel.dart';

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_16kb/return_code.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';

class _YtQualityOption {
  const _YtQualityOption({
    required this.height,
    required this.video,
    this.audio,
    this.muxed,
  });

  final int height;
  final VideoStreamInfo? video;
  final AudioStreamInfo? audio;
  final MuxedStreamInfo? muxed;

  bool get isMuxed => muxed != null;

  int get approxBytes {
    if (muxed != null) return muxed!.size.totalBytes;
    return (video?.size.totalBytes ?? 0) + (audio?.size.totalBytes ?? 0);
  }
}

class YoutubeImport {
  const YoutubeImport(this.folder, this.payload, this.id, this.ranges);
  final String id;
  final List<ClipSegment> ranges;
  final Directory folder;
  final ExternalImportPayload payload;
}

class YoutubePastePage extends ConsumerStatefulWidget {
  const YoutubePastePage({super.key, required this.url, this.loadMetadata, this.fullOnly = false, this.toolLabel});
  final String? toolLabel;
  final bool fullOnly;
  final Future<Video> Function(String id)? loadMetadata;
  final String url;

  @override
  ConsumerState<YoutubePastePage> createState() => _YoutubePastePageState();
}

class _YoutubePastePageState extends ConsumerState<YoutubePastePage> {
  final _yt = YoutubeExplode();
  final _preview = GlobalKey<YoutubePreviewState>();
  String? _moment;
  final _prompt = TextEditingController();
  List<Moment> _history = [];
  bool _cacheHit = false;
  bool _needsSetup = false;

  String _lastPrompt = '';
  bool _hasProvider(ClipFormState s) => KlippodAi.instance.enabled ||
      s.groqApiKey.trim().isNotEmpty ||
      s.geminiApiKey.trim().isNotEmpty ||
      s.openrouterApiKey.trim().isNotEmpty ||
      (s.useOpenAiCompatible &&
          s.openAiCompatibleApiKey.trim().isNotEmpty &&
          s.openAiCompatibleModel.trim().isNotEmpty);
  Future<void> _playMoment(ClipSegment c) async {
    await _preview.currentState?.pause();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceHigh,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                c.caption ?? 'Preview klip',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
              Text('${_time(c.start!)} – ${_time(c.end!)}'),
              const SizedBox(height: 12),
              YoutubePreview(
                video: _video!,
                sources: _sources,
                start: c.start,
                end: c.end,
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Tutup'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _setup() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const SettingsPage()));
    if (mounted) {
      setState(() {
        _error = null;
        _needsSetup = false;
      });
    }
  }

  final _client = http.Client();
  Future<void> Function()? _resume;
  Directory? _pausedFolder;

  Future<void> _discardPaused() async {
    final dir = _pausedFolder;
    _resume = null;
    _pausedFolder = null;
    if (dir != null) {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } on FileSystemException {
        // The app's temporary cache can be reclaimed by Android.
      }
    }
  }

  final _manualTimes = TextEditingController();
  Video? _video;
  StreamManifest? _hls;
  String? _status, _error;
  String? _unavailableId;
  double? _progress;
  int? _encodingSession;
  List<ClipSegment> _suggestions = [];
  bool _creditMode = KlippodAi.instance.enabled;
  void _modeChanged() {
    if (!mounted || _creditMode == KlippodAi.instance.enabled) return;
    setState(() {
      _creditMode = KlippodAi.instance.enabled;
      _lastPrompt = '\u0000';
    });
  }
  final _selected = <int>{};
  bool _manual = true;
  String? _transcriptKey;
  TranscriptResult? _transcript;
  bool get _busy => _status != null;

  @override
  void initState() {
    super.initState();
    KlippodAi.instance.addListener(_modeChanged);
    _loadVideo();
  }

  @override
  void dispose() {
    final encoding = _encodingSession;
    if (encoding != null) FFmpegKit.cancel(encoding).ignore();
    _yt.close();
    _client.close();
    unawaited(_discardPaused());
    KlippodAi.instance.removeListener(_modeChanged);
    _prompt.dispose();
    _manualTimes.dispose();
    super.dispose();
  }

  String _time(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  String _defaultManualTimes(Duration duration) {
    const presets = [(0, 15), (30, 50), (65, 85)];
    final lines = [
      for (final (s, e) in presets)
        if (Duration(seconds: e) <= duration)
          '${_time(Duration(seconds: s))} - ${_time(Duration(seconds: e))}',
    ];
    return lines.isEmpty ? '0:00 - ${_time(duration)}' : lines.join('\n');
  }

  void _report(String status, [double? progress]) {
    if (!mounted) throw const HttpException('Dibatalkan.');
    if (_status == status &&
        (progress == null
            ? _progress == null
            : (progress * 100).floor() == ((_progress ?? -1) * 100).floor())) {
      return;
    }
    setState(() {
      _status = status;
      _progress = progress;
    });
  }

  Future<void> _run(String status, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _unavailableId = null;
      _needsSetup = false;
      _status = status;
      _progress = null;
    });
    try {
      await action();
    } on VideoUnavailableException catch (e) {
      _hls = null;
      if (!mounted) return;
      setState(() {
        _unavailableId = VideoId.parseVideoId(widget.url);
        _error = youtubeBlockedMessage(e);
      });
    } catch (e) {
      _hls = null;
      if (mounted) {
        if (e is FormatException && e.message.contains('API key')) {
          _needsSetup = true;
        }
        setState(() => _error = e.toString().contains('429') && e.toString().contains('Groq')
          ? 'Kuota Groq tercapai. Analisis belum lengkap. Coba lagi dengan video yang sama untuk memakai hasil sementara atau pilih AI lain.'
          : youtubeFailureMessage(e));
      }
    } finally {
      if (mounted) setState(() => _status = null);
    }
  }

  Future<void> _loadVideo() => _run('Membaca info video…', () async {
    final id = VideoId.parseVideoId(widget.url);
    if (id == null) {
      throw const FormatException('Tautan video YouTube tidak valid.');
    }
    Future<Video> fetch() =>
        (widget.loadMetadata?.call(id) ?? _yt.videos.get(id))
            .timeout(const Duration(seconds: 30));
    Video video;
    try {
      video = await fetch();
    } on VideoUnavailableException {
      if (!mounted) return;
      _report('YouTube menahan sementara, mencoba lagi…');
      await Future<void>.delayed(const Duration(seconds: 2));
      video = await fetch();
    }
    if (video.isLive || (video.duration?.inMilliseconds ?? 0) == 0) {
      throw const FormatException(
        'Pilih video yang sudah selesai ditayangkan.',
      );
    }
    _history = await DirectActivity.history(video.id.value);
    if (!mounted) return;
    setState(() {
      _video = video;
      if (_manualTimes.text.trim().isEmpty) {
        _manualTimes.text = widget.toolLabel == null
            ? _defaultManualTimes(video.duration!)
            : '0:00 - ${_time(video.duration! > const Duration(minutes: 1) ? const Duration(minutes: 1) : video.duration!)}';
      }
    });
  });

  Future<StreamManifest> _manifest(YoutubeSource source) =>
      youtubeSources(source, (clients) {
        if (!mounted) throw const HttpException('Dibatalkan.');
        return _yt.videos.streamsClient.getManifest(
          _video!.id,
          ytClients: clients,
        );
      });

  Future<StreamManifest> _sources() async =>
      _hls ??= await _manifest(YoutubeSource.sections);

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    if (mb >= 100) return '${mb.round()} MB';
    if (mb >= 10) return '${mb.toStringAsFixed(0)} MB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  List<_YtQualityOption> _buildQualityOptions(StreamManifest manifest) {
    final audioCandidates = manifest.audioOnly.toList()
      ..sort(
        (a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond),
      );
    AudioStreamInfo? bestAudio;
    for (final a in audioCandidates) {
      final codec = a.audioCodec.toLowerCase();
      if (codec.contains('mp4a') || codec.contains('aac')) {
        bestAudio = a;
        break;
      }
    }
    bestAudio ??= audioCandidates.isEmpty ? null : audioCandidates.first;

    final byHeight = <int, VideoStreamInfo>{};
    for (final v in manifest.videoOnly) {
      final h = v.videoResolution.height;
      if (h <= 0 || h > 1080) continue;
      final prev = byHeight[h];
      final vCodec = v.videoCodec.toLowerCase();
      final preferAvc = vCodec.contains('avc') || vCodec.contains('h264');
      if (prev == null) {
        byHeight[h] = v;
        continue;
      }
      final prevCodec = prev.videoCodec.toLowerCase();
      final prevAvc = prevCodec.contains('avc') || prevCodec.contains('h264');
      if (preferAvc && !prevAvc) {
        byHeight[h] = v;
      } else if (preferAvc == prevAvc &&
          v.bitrate.bitsPerSecond > prev.bitrate.bitsPerSecond) {
        byHeight[h] = v;
      }
    }

    final options = <_YtQualityOption>[
      for (final h in byHeight.keys.toList()..sort((a, b) => b.compareTo(a)))
        _YtQualityOption(height: h, video: byHeight[h], audio: bestAudio),
    ];

    if (options.isNotEmpty && bestAudio != null) return options;

    // Fallback muxed (sering cuma 360p).
    final muxedByHeight = <int, MuxedStreamInfo>{};
    for (final m in manifest.muxed) {
      final h = m.videoResolution.height;
      if (h <= 0 || h > 1080) continue;
      final prev = muxedByHeight[h];
      if (prev == null || m.size.totalBytes > prev.size.totalBytes) {
        muxedByHeight[h] = m;
      }
    }
    return [
      for (final h
          in muxedByHeight.keys.toList()..sort((a, b) => b.compareTo(a)))
        _YtQualityOption(height: h, video: null, muxed: muxedByHeight[h]),
    ];
  }

  Future<_YtQualityOption?> _pickResolution(
    List<_YtQualityOption> options,
    String title, {
    bool section = false,
    Duration selectedDuration = Duration.zero,
  }) async {
    if (!mounted || options.isEmpty) return null;
    return showModalBottomSheet<_YtQualityOption>(
      context: context,
      backgroundColor: AppTheme.surfaceHigh,
      isDismissible: true,
      enableDrag: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  section ? 'Kualitas klip' : 'Unduh video penuh',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final opt in options)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            backgroundColor: AppTheme.accentSoft,
                            child: Text(
                              '${opt.height}p',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.accentStrong,
                              ),
                            ),
                          ),
                          title: Text('${opt.height}p'),
                          subtitle: Text(
                            [
                              if (!section &&
                                  _formatBytes(opt.approxBytes).isNotEmpty)
                                _formatBytes(opt.approxBytes),
                              if (section &&
                                  opt.video != null &&
                                  opt.audio != null &&
                                  opt.video!.bitrate.bitsPerSecond > 0)
                                '≈ ${_formatBytes(((opt.video!.bitrate.bitsPerSecond + opt.audio!.bitrate.bitsPerSecond) * selectedDuration.inMilliseconds / 8000).ceil())}',
                              if (section)
                                'Rentang pilihan'
                              else
                                'Seluruh video',
                            ].join(' · '),
                          ),
                          trailing: const Icon(Icons.download_rounded),
                          onTap: () => Navigator.of(ctx).pop(opt),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _downloadStreamToFile(
    YoutubeExplode yt,
    StreamInfo stream,
    File out, {
    required void Function(double progress) onProgress,
  }) async {
    if (await out.exists()) await out.delete();
    final total = stream.size.totalBytes;
    var received = 0;
    final sink = out.openWrite();
    try {
      await sink.addStream(
        yt.videos.streamsClient
            .get(stream)
            .timeout(const Duration(seconds: 40))
            .map((chunk) {
              received += chunk.length;
              onProgress(total > 0 ? (received / total).clamp(0.0, 1.0) : 0);
              return chunk;
            }),
      );
      if (received == 0 || total > 0 && received != total) {
        throw const HttpException('Unduhan terputus. Coba lagi.');
      }
    } finally {
      await sink.close();
    }
  }

  Future<File> _muxVideoAudio({
    required File video,
    required File audio,
    required File output,
  }) async {
    if (await output.exists()) await output.delete();
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-i',
      video.path,
      '-i',
      audio.path,
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c',
      'copy',
      '-shortest',
      '-movflags',
      '+faststart',
      output.path,
    ]);
    final code = await session.getReturnCode();
    if (!ReturnCode.isSuccess(code) ||
        !await output.exists() ||
        await output.length() < 2048) {
      final fail = await session.getFailStackTrace();
      throw Exception('Gagal menggabungkan audio+video. ${fail ?? ''}');
    }
    return output;
  }

  Future<TranscriptResult?> _readCaptions(Video video) async {
    try {
      final captions = _yt.videos.closedCaptions;
      final tracks =
          (await captions
                  .getManifest(video.id, formats: [ClosedCaptionFormat.srv3])
                  .timeout(const Duration(seconds: 15)))
              .tracks;
      final track =
          tracks.where((t) => t.language.code == 'id').firstOrNull ??
          tracks.firstOrNull;
      if (track == null) return null;
      final result = await captions
          .get(track)
          .timeout(const Duration(seconds: 20));
      final cues = [
        for (final c in result.captions)
          if (c.duration > Duration.zero && c.text.trim().isNotEmpty)
            SubtitleCue(
              start: c.offset,
              end: c.offset + c.duration,
              text: c.text,
            ),
      ];
      if (cues.isEmpty) return null;
      return TranscriptResult(
        text: cues.map((c) => c.text).join(' '),
        cues: cues,
      );
    } catch (_) {
      return null;
    }
  }

  Future<TranscriptResult> _analyzeAudio(
    Video video,
    ClipFormState state,
    AiOrchestrator ai, {void Function(List<ClipSegment>)? creditResult}
  ) async {
    final dir = await (await getTemporaryDirectory()).createTemp('yt_speech_');
    try {
      final manifest = await _manifest(YoutubeSource.audio);
      final audio = manifest.audioOnly.toList()
        ..sort(
          (a, b) => a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond),
        );
      final stream =
          audio.where((a) => a.bitrate.bitsPerSecond >= 48000).firstOrNull ??
          audio.firstOrNull;
      if (stream == null) {
        throw const FormatException(
          'Audio terpisah tidak tersedia. Pilih waktu klip secara manual.',
        );
      }
      final source = File(p.join(dir.path, 'source.audio'));
      await _downloadStreamToFile(
        _yt,
        stream,
        source,
        onProgress: (v) => _report('Mengambil audio untuk mencari momen…', v),
      );
      final cues = <SubtitleCue>[];
      final duration = video.duration!;
      if(creditResult!=null){
        final result=await KlippodAi.instance.analyze(source,Duration.zero,duration,videoId:video.id.value,
        progress:(p,label){if(mounted)_report(label,p);},check:(){if(!mounted)throw const HttpException('Dibatalkan.');});
        creditResult(result.clips);
        return result.transcript;
      }
      const step = Duration(minutes: 10);
      for (var offset = Duration.zero; offset < duration; offset += step) {
        final label =
            'Transkripsi bagian ${offset.inMinutes ~/ 10 + 1}/${(duration.inMilliseconds / step.inMilliseconds).ceil()}';
        _report(label);
        final audioFile = File(p.join(dir.path, 'speech.m4a'));
        final session = await FFmpegKit.executeWithArguments([
          '-y',
          '-ss',
          '${offset.inSeconds}',
          '-i',
          source.path,
          '-t',
          '${step.inSeconds}',
          '-vn',
          '-ac',
          '1',
          '-ar',
          '16000',
          '-c:a',
          'aac',
          '-b:a',
          '48k',
          audioFile.path,
        ]);
        if (!ReturnCode.isSuccess(await session.getReturnCode())) {
          throw const FormatException(
            'Audio gagal dibaca. Pilih waktu klip secara manual.',
          );
        }
        if (!mounted) throw const HttpException('Dibatalkan.');
        final part = await ai.transcribeAudio(
          audioFile: audioFile,
          groqApiKey: state.groqApiKey,
          geminiApiKey: state.geminiApiKey,
          sourceLanguage: state.sourceLanguage,
          groqModel:
              state.selectedTranscriptionModel ??
              GroqService.defaultTranscriptionModel,
          onProgress: (progress, phase, provider) {
            if (mounted) _report('$label · $provider · $phase');
          },
        );
        for (final cue in part.cues) {
          cues.add(
            SubtitleCue(
              start: offset + cue.start,
              end: offset + cue.end,
              text: cue.text,
              wordTimings: cue.wordTimings
                  ?.map(
                    (w) => SubtitleWordTiming(
                      word: w.word,
                      start: offset + w.start,
                      end: offset + w.end,
                    ),
                  )
                  .toList(),
            ),
          );
        }
      }
      if (cues.isEmpty) {
        throw const FormatException(
          'Percakapan tidak ditemukan. Pilih waktu klip secara manual.',
        );
      }
      return TranscriptResult(
        text: cues.map((c) => c.text).join(' '),
        cues: cues,
      );
    } finally {
      await dir.delete(recursive: true);
    }
  }

  Future<void> _suggest({
    bool refresh = false,
  }) => _run('Membaca subtitle YouTube…', () async {
    final video = _video!;
    final state = ref.read(clipFormProvider);
    final ai = ref.read(aiOrchestratorProvider);
    final credit=KlippodAi.instance.enabled&&_moment==null;
    final prompt=credit?'':_prompt.text.trim();
    if(credit && video.duration!>const Duration(hours:2))throw const FormatException('Klippod AI mendukung maksimal 2 jam. Pilih video lebih pendek.');
    final prefer = !credit && (_moment?.startsWith('ai:') ?? false)
        ? _moment!.substring(3)
        : null;
    final model =credit?'klippod-ai':
        (prefer == null ? _moment : null) ??
        GroqService.normalizeClipModelId(state.selectedClipModel);
    final agentic = model == 'agentic-yt';
    if (agentic && state.geminiApiKey.isEmpty) {
      _needsSetup = true;
      throw const FormatException(
        'Isi API key Gemini atau pilih pencari momen lain.',
      );
    }
    if (model == 'cf-gemma' &&
        ((await const FlutterSecureStorage().read(key: 'cfToken')) ?? '')
            .isEmpty) {
      _needsSetup = true;
      throw const FormatException(
        'Isi token Cloudflare atau pilih pencari momen lain.',
      );
    }
    final cf = model == 'cf-gemma';
    final one =
        !credit && !agentic &&
        (await const FlutterSecureStorage().read(key: 'transcribeOne')) ==
            'true';
    if (!mounted) return;
    if (one && state.geminiApiKey.isEmpty) {
      _needsSetup = true;
      throw const FormatException(
        'Isi API key Gemini atau nonaktifkan Gemini Transcribe 1.',
      );
    }
    final signature = credit ? 'klippod-moments-v2' : YoutubeAnalysis.key([
      model,
      if (prefer != null) prefer,
      one,
      video.duration!.inMilliseconds,
      prompt,
      state.groqPromptMode.name,
      state.autoClipEngine.name,
      state.aiClipDurationPreset.name,
      state.selectedClipModel,
      state.openAiCompatibleModel,
      state.useOpenAiCompatible,
      state.sourceLanguage.name,
      state.groqApiKey.isNotEmpty,
      state.geminiApiKey.isNotEmpty,
      state.openrouterApiKey.isNotEmpty,
    ]);
    final cacheId =
        '${credit ? "ai." : ""}${video.id.value}.${state.sourceLanguage.name}.${video.duration!.inMilliseconds}' +
        (one
            ? '.one'
            : agentic
            ? '.agentic'
            : '');
    final cached = await YoutubeAnalysis.read(cacheId, signature);
    if (!mounted) return;
    if (_transcriptKey != cacheId) {
      _transcript = null;
      _transcriptKey = cacheId;
    }
    _transcript ??= cached.$1;
    if(credit && refresh){
      final transcript=_transcript;
      if(transcript==null) throw const AiProblem('result_expired');
      _report('Mencari hook dari transkrip tersimpan',null);
      final fresh=await KlippodAi.instance.more(transcript,[
        for(final c in _suggestions) (c.start!,c.end!)
      ],count:5);
      if(!mounted)return;
      if(fresh.isEmpty) throw const FormatException('Tidak ada momen baru. Saldo menit tidak dipotong.');
      setState(()=>_suggestions=[..._suggestions,...fresh]);
      await YoutubeAnalysis.write(cacheId,signature,transcript,_suggestions);
      return;
    }
    if (!refresh && cached.$2.isNotEmpty) {
      _showResults(cached.$2, prompt, true);
      return;
    }
    if(credit){
      List<ClipSegment> clips=[];
      final transcript=await _analyzeAudio(video,state,ai,creditResult:(v)=>clips=v);
      if(!mounted)return;
      _transcript=transcript;
      await YoutubeAnalysis.write(cacheId,signature,transcript,clips);
      if(mounted)_showResults(clips,prompt,false);
      return;
    }
    if (prompt.isNotEmpty && !cf && !_hasProvider(state)) {
      _needsSetup = true;
      throw const FormatException(
        'Tambahkan API key untuk mencari dengan arahan. Tanpa key, kosongkan arahan atau pilih Waktu sendiri.',
      );
    }
    if (!agentic && !one) _transcript ??= await _readCaptions(video);
    if (!mounted) return;
    if (!agentic &&
        _transcript == null &&
        (one ||
            cf ||
            state.geminiApiKey.isEmpty ||
            (prefer != null && prefer != 'gemini'))) {
      if (state.geminiApiKey.isEmpty &&
          state.groqApiKey.isEmpty &&
          !state.localWhisperReady) {
        _needsSetup = true;
        throw const FormatException(
          'Subtitle YouTube tidak tersedia. Pilih waktu sendiri, atau atur Groq, Gemini, atau Whisper di Pengaturan.',
        );
      }
      _transcript = await _analyzeAudio(video, state, ai);
    }
    if (!mounted) return;
    if (_transcript != null && cached.$1 == null) {
      await YoutubeAnalysis.write(cacheId, signature, _transcript, []);
    }
    if (!mounted) return;
    _report('Mencari momen klip…');
    var transcript = _transcript;
    List<ClipSegment>? direct;
    if (transcript == null) {
      try {
        direct = await ai.gemini.suggestHooks(
          special: model,
          customPrompt: prompt,
          transcript: '',
          videoDuration: video.duration!,
          apiKey: state.geminiApiKey,
          promptMode: state.groqPromptMode,
          engine: state.autoClipEngine,
          clipDurationHint: state.aiClipDurationPreset.aiPromptHint,
          youtubeUrl: video.url,
          minClips: 1,
          maxClips: 5,
        );
      } catch (_) {
        if (agentic ||
            (state.groqApiKey.isEmpty && !state.localWhisperReady)) {
          rethrow;
        }
        _report('Gemini gagal membaca video, beralih ke transkrip audio…');
        transcript = _transcript = await _analyzeAudio(video, state, ai);
        if (!mounted) return;
        await YoutubeAnalysis.write(cacheId, signature, transcript, []);
        _report('Mencari momen klip…');
      }
    }
    final hooks = direct ??
        await ai.suggestHooks(
            customPrompt: prompt,
            requirePrompt: prompt.isNotEmpty,
            transcript: transcript!.toTimestampedTranscript(),
            transcriptResult: transcript,
            videoDuration: video.duration!,
            groqApiKey: state.groqApiKey,
            geminiApiKey: state.geminiApiKey,
            openrouterApiKey: state.openrouterApiKey,
            groqModel: model,
            promptMode: state.groqPromptMode,
            engine: state.autoClipEngine,
            clipDurationHint: state.aiClipDurationPreset.aiPromptHint,
            youtubeUrl: video.url,
            minClips: 1,
            maxClips: 5,
            openAiCompatible: state.useOpenAiCompatible
                ? (
                    baseUrl: state.openAiCompatibleBaseUrl,
                    apiKey: state.openAiCompatibleApiKey,
                    model: state.openAiCompatibleModel,
                  )
                : null,
            prefer: prefer,
          );
    final valid = hooks
        .where(
          (s) =>
              s.start != null &&
              s.end != null &&
              s.start! >= Duration.zero &&
              s.end! > s.start! &&
              s.end! <= video.duration!,
        )
        .take(5)
        .toList();
    if (valid.isEmpty) {
      throw const FormatException(
        'Momen belum ditemukan. Pilih waktu sendiri.',
      );
    }
    await YoutubeAnalysis.write(cacheId, signature, transcript, valid);
    if (mounted) _showResults(valid, prompt, false);
  });

  void _showResults(List<ClipSegment> valid, String prompt, bool cached) {
    setState(() {
      _lastPrompt = prompt;
      _cacheHit = cached;
      _suggestions = valid;
      _selected
        ..clear()
        ..addAll(
          Iterable<int>.generate(
            valid.length,
          ).where((i) => !alreadyClipped(_history, valid[i])),
        );
      _manual = false;
    });
  }

  List<ClipSegment> _ranges() {
    if (!_manual) {
      final selection = [
        for (var i = 0; i < _suggestions.length; i++)
          if (_selected.contains(i)) _suggestions[i],
      ];
      if (selection.isEmpty) {
        throw const FormatException('Pilih minimal satu momen.');
      }
      return selection;
    }
    final parsed = parseManualRanges(
      _manualTimes.text,
      videoDuration: _video!.duration,
    );
    if (!parsed.isValid) throw FormatException(parsed.issues.first.message);
    if (widget.toolLabel != null && parsed.segments.length != 1) {
      throw const FormatException('Pilih satu bagian video.');
    }
    return parsed.segments;
  }

  Future<bool> _encodeClip(
    List<String> args,
    Duration duration,
    String label,
  ) async {
    _report(label);
    final completed = Completer<bool>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (finished) async {
        try {
          completed.complete(
            ReturnCode.isSuccess(await finished.getReturnCode()),
          );
        } catch (error, stack) {
          completed.completeError(error, stack);
        }
      },
      null,
      (stats) {
        if (mounted && !completed.isCompleted && _status == label) {
          _report(
            label,
            (stats.getTime() / duration.inMilliseconds).clamp(0.0, 1.0),
          );
        }
      },
    );
    final id = session.getSessionId();
    _encodingSession = id;
    try {
      if (!mounted && id != null) await FFmpegKit.cancel(id);
      return await completed.future;
    } finally {
      _encodingSession = null;
    }
  }

  Future<void> _download({
    required bool full,
  }) => _run('Memuat pilihan kualitas…', () async {
    final video = _video!;
    final ranges = full ? <ClipSegment>[] : _ranges();
    if (widget.toolLabel == null && !full && ranges.any((r) => alreadyClipped(_history, r))) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Rentang pernah diambil'),
          content: const Text(
            'Sebagian besar isi klip ini sudah pernah diambil. Tetap lanjutkan?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Ubah pilihan'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Ambil lagi'),
            ),
          ],
        ),
      );
      if (!mounted || proceed != true) return;
    }
    late final List<_YtQualityOption> options;
    if (full) {
      options = _buildQualityOptions(await _manifest(YoutubeSource.full));
    } else {
      // Potongan kadang ditolak YouTube sesaat (cek per jaringan): coba ulang
      // tetap dengan rentang, tanpa mengunduh video penuh.
      late StreamManifest manifest;
      for (var attempt = 1; ; attempt++) {
        try {
          manifest = await _sources();
          break;
        } on VideoUnplayableException {
          if (attempt >= 3) rethrow;
          _report('YouTube menahan sementara, mencoba lagi $attempt/2…');
          await Future<void>.delayed(const Duration(seconds: 3));
        }
      }
      final heights = <int, _YtQualityOption>{};
      for (final v in manifest.hls.whereType<HlsVideoStreamInfo>()) {
        final h = v.videoResolution.height;
        final a = manifest.hls
            .whereType<HlsAudioStreamInfo>()
            .where((s) => s.tag == v.audioItag)
            .firstOrNull;
        if (a != null && h > 0 && h <= 1080) {
          heights.putIfAbsent(
            h,
            () => _YtQualityOption(height: h, video: v, audio: a),
          );
        }
      }
      options = heights.values.toList()
        ..sort((a, b) => b.height.compareTo(a.height));
    }
    if (options.isEmpty) {
      throw FormatException(
        full
            ? 'Video tidak tersedia untuk diunduh.'
            : 'Potongan tidak tersedia untuk video ini. Anda bisa memilih Unduh video penuh.',
      );
    }
    final quality = await _pickResolution(
      options,
      video.title,
      section: !full,
      selectedDuration: ranges.fold<Duration>(
        Duration.zero,
        (sum, r) => sum + (r.end! - r.start!),
      ),
    );
    if (quality == null || !mounted) return;
    final dir = await (await getTemporaryDirectory()).createTemp('yt_import_');
    final session = full
        ? null
        : YoutubeSectionSession(
            YoutubeClipSections(
              _client,
              dir,
              isCancelled: () => !mounted,
              onRetry: (attempt) => _report(
                'Koneksi terputus · mencoba lagi $attempt/3',
                _progress,
              ),
            ),
            (video: quality.video!.url, audio: quality.audio!.url),
            () async {
              _report('Memperbarui tautan YouTube…');
              final fresh = await _manifest(YoutubeSource.sections);
              final v = fresh.hls
                  .whereType<HlsVideoStreamInfo>()
                  .where(
                    (v) =>
                        v.tag == quality.video!.tag &&
                        v.videoResolution.height == quality.height &&
                        v.audioItag == quality.audio!.tag,
                  )
                  .firstOrNull;
              final a = fresh.hls
                  .whereType<HlsAudioStreamInfo>()
                  .where((a) => a.tag == quality.audio!.tag)
                  .firstOrNull;
              if (v == null || a == null) {
                throw const YoutubeDownloadInterrupted(403);
              }
              _hls = fresh;
              return (video: v.url, audio: a.url);
            },
          );
    await _transfer(dir, quality, ranges, session);
  });

  Future<void> _transfer(
    Directory dir,
    _YtQualityOption quality,
    List<ClipSegment> ranges,
    YoutubeSectionSession? session,
  ) async {
    _resume = null;
    _pausedFolder = null;
    final video = _video!;
    final full = session == null;
    final files = session?.completed ?? <File>[];
    var handedOff = false;
    try {
      if (session == null) {
        final out = File(p.join(dir.path, 'source.mp4'));
        if (quality.muxed != null) {
          await _downloadStreamToFile(
            _yt,
            quality.muxed!,
            out,
            onProgress: (v) => _report('Mengunduh video penuh…', v),
          );
        } else {
          final vf = File(p.join(dir.path, 'video.track')),
              af = File(p.join(dir.path, 'audio.track'));
          await _downloadStreamToFile(
            _yt,
            quality.video!,
            vf,
            onProgress: (v) => _report('Mengunduh video penuh…', v),
          );
          await _downloadStreamToFile(
            _yt,
            quality.audio!,
            af,
            onProgress: (v) => _report('Mengunduh audio…', v),
          );
          _report('Menggabungkan video dan audio…');
          await _muxVideoAudio(video: vf, audio: af, output: out);
        }
        files.add(out);
      } else {
        final downloader = session.downloader;
        for (var i = files.length; i < ranges.length; i++) {
          final clip = ranges[i], out = File(p.join(dir.path, 'clip_$i.mp4'));
          final args = await session.prepare(
            start: clip.start!,
            end: clip.end!,
            output: out,
            progress: (n, total) => _report(
              'Klip ${i + 1}/${ranges.length} · segmen $n/$total${downloader.received > 0 ? ' · ${_formatBytes(downloader.received)}' : ''}',
              n / total,
            ),
          );
          final ok = await _encodeClip(
            args,
            clip.end! - clip.start!,
            'Menyatukan klip ${i + 1}/${ranges.length}…',
          );
          if (!ok || !await out.exists() || await out.length() < 2048) {
            throw const FormatException(
              'Klip gagal diproses. Coba kualitas lebih rendah.',
            );
          }
          files.add(out);
        }
      }
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final cues = _transcript?.cues;
      final payload = ExternalImportPayload(
        kind: full ? 'video' : 'clips',
        file: files.first,
        files: files,
        youtubeUrl: video.url,
        sourceChannel: video.author,
        title: video.title,
        hooksJson: full
            ? null
            : jsonEncode({
                'sourceTitle': video.title,
                'clips': [
                  for (final r in ranges)
                    {
                      'startSec': r.start!.inMilliseconds / 1000,
                      'endSec': r.end!.inMilliseconds / 1000,
                      'title': r.caption,
                      'hookScore': r.hookScore,
                    },
                ],
                if (cues != null)
                  'transcript': {
                    'cues': [
                      for (final c in cues)
                        if (ranges.any(
                          (r) => c.start < r.end! && c.end > r.start!,
                        ))
                          {
                            'text': c.text,
                            'startSec': c.start.inMilliseconds / 1000,
                            'endSec': c.end.inMilliseconds / 1000,
                            if (c.wordTimings != null)
                              'wordTimings': [
                                for (final w in c.wordTimings!)
                                  {
                                    'word': w.word,
                                    'startMs': w.start.inMilliseconds,
                                    'endMs': w.end.inMilliseconds,
                                  },
                              ],
                          },
                    ],
                  },
              }),
      );
      Navigator.of(
        context,
      ).pop(YoutubeImport(dir, payload, video.id.value, ranges));
      handedOff = true;
    } on YoutubeDownloadInterrupted catch (error) {
      if (mounted && session != null) {
        _pausedFolder = dir;
        _resume = () => _run(
          'Melanjutkan unduhan…',
          () => _transfer(dir, quality, ranges, session),
        );
        setState(
          () => _error =
              '$error\nKlip selesai: ${files.length}/${ranges.length} · ${quality.height}p',
        );
      } else {
        rethrow;
      }
    } finally {
      if (!handedOff && _pausedFolder != dir && await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    final configured = ref.watch(clipFormProvider.select(_hasProvider));
    final keys = ref.watch(
      clipFormProvider.select(
        (s) => (
          gemini: s.geminiApiKey.trim().isNotEmpty,
          groq: s.groqApiKey.trim().isNotEmpty,
          openrouter: s.openrouterApiKey.trim().isNotEmpty,
        ),
      ),
    );
    final cf =
        (_moment ??
            ref.watch(clipFormProvider.select((s) => s.selectedClipModel))) ==
        'cf-gemma';
    final hasProvider = configured || cf;
    final managed=KlippodAi.instance.enabled && _moment==null;
    final ownAi = !managed &&
        GroqService.isOwnAiClipModel(
          _moment ?? ref.watch(clipFormProvider.select((s) => s.selectedClipModel)),
        );
    final dirty = (managed?'':_prompt.text.trim()) != _lastPrompt;
    final manual = _manual && video != null
        ? parseManualRanges(_manualTimes.text, videoDuration: video.duration)
        : null;
    final issue =
        _manualTimes.text.trim().isNotEmpty &&
            manual != null &&
            manual.issues.isNotEmpty
        ? manual.issues.first
        : null;
    final count = _manual ? (manual?.segments.length ?? 0) : _selected.length;
    final showResults = !dirty && _suggestions.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: Text(widget.toolLabel ?? 'Klip dari YouTube')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            if (video != null) ...[
              if (!_busy && _resume == null)
                ClipRRect(
                  borderRadius: KlippodUi.borderMd,
                  child: YoutubePreview(
                    key: _preview,
                    video: video,
                    sources: _sources,
                  ),
                ),
              const SizedBox(height: 12),
              Text(video.title, style: Theme.of(context).textTheme.titleMedium),
              Text(
                '${video.author} · ${_time(video.duration!)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (_history.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Sudah diambil · ${_history.length} klip dari video ini',
                    style: const TextStyle(color: AppTheme.success),
                  ),
                ),
              const SizedBox(height: 18),
              if (!_busy && _resume == null && widget.toolLabel != null) ...[
                Text('Ambil satu bagian', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 12),
                TextField(
                  controller: _manualTimes,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Mulai – selesai',
                    hintText: '0:30 - 1:45',
                    helperText: 'Contoh  0:30 - 1:45',
                    errorText: issue?.message ?? (count > 1 ? 'Pilih satu bagian saja.' : null),
                    errorMaxLines: 3,
                    suffixIcon: IconButton(
                      tooltip: 'Preview bagian ini',
                      icon: const Icon(Icons.play_circle_outline_rounded),
                      onPressed: count == 1 && issue == null
                          ? () => _playMoment(manual!.segments.single) : null,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: count == 1 && issue == null ? () => _download(full: false) : null,
                  icon: const Icon(Icons.content_cut_rounded),
                  label: const Text('Gunakan bagian ini'),
                ),
                TextButton(
                  onPressed: () => _download(full: true),
                  child: const Text('Unduh video penuh'),
                ),
              ] else if (!_busy && _resume == null && widget.fullOnly)
                FilledButton(
                  onPressed: () => _download(full: true),
                  child: const Text('Unduh video penuh untuk Preset'),
                )
              else if (!_busy && _resume == null) ...[
                Text(
                  'Pilih bagian video',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Waktu sendiri'),
                      selected: _manual,
                      onSelected: (_) => setState(() {
                        _manual = true;
                        _error = null;
                        _needsSetup = false;
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('Cari momen'),
                      selected: !_manual,
                      onSelected: (_) => setState(() {
                        _manual = false;
                        _error = null;
                        _needsSetup = false;
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_manual)
                  TextField(
                    controller: _manualTimes,
                    minLines: 3,
                    maxLines: 8,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    autocorrect: false,
                    onChanged: (_) => setState(() => _error = null),
                    decoration: InputDecoration(
                      labelText: 'Waktu klip',
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      alignLabelWithHint: true,
                      hintText: '0:00 - 0:15\n0:30 - 0:50\n1:05 - 1:25',
                      helperText:
                          'Satu klip per baris. Tekan Enter untuk menambah klip.',
                      helperMaxLines: 2,
                      errorText: issue == null
                          ? null
                          : 'Baris ${issue.lineNumber}: ${issue.message}',
                      errorMaxLines: 3,
                    ),
                  )
                else ...[
                  DropdownButtonFormField<String>(
                      initialValue: _moment ?? 'default',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Pencari momen',
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'default',
                          child: Text(KlippodAi.instance.enabled ? 'Klippod AI · pakai menit' : 'Default · ikuti pengaturan'),
                        ),
                        if (keys.gemini || _moment == 'ai:gemini')
                          const DropdownMenuItem(
                            value: 'ai:gemini',
                            child: Text('Gemini'),
                          ),
                        if (keys.groq || _moment == 'ai:groq')
                          const DropdownMenuItem(
                            value: 'ai:groq',
                            child: Text('Groq'),
                          ),
                        if (keys.openrouter || _moment == 'ai:openrouter')
                          const DropdownMenuItem(
                            value: 'ai:openrouter',
                            child: Text('OpenRouter'),
                          ),
                        const DropdownMenuItem(
                          value: 'agentic-yt',
                          child: Text('Gemini Agentic · video publik'),
                        ),
                        const DropdownMenuItem(
                          value: 'cf-gemma',
                          child: Text('Gemma 4 · Cloudflare'),
                        ),
                        const DropdownMenuItem(
                          value: GroqService.ownAiClipModelId,
                          child: Text('AI sendiri · Gemini di YouTube'),
                        ),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) => setState(() {
                              _moment = v == 'default' ? null : v;
                              _lastPrompt = '\u0000';
                            }),
                    ),
                  if(managed) const CreditTile(),
                  const SizedBox(height: 12),
                  if(!managed) TextField(
                    controller: _prompt,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: kAiClipInstructionMaxChars,
                    onChanged: (_) => setState(() {
                      _error = null;
                      _needsSetup = false;
                    }),
                    decoration: InputDecoration(
                      labelText: 'Arahan AI · opsional',
                      hintText: 'Misalnya, saat membahas Bitcoin',
                      counterText: '',
                      suffixIcon: _prompt.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Hapus arahan',
                              onPressed: () => setState(() {
                                _prompt.clear();
                                _needsSetup = false;
                                _error = null;
                              }),
                              icon: const Icon(Icons.close),
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (ownAi && !showResults) ...[
                    OwnAiClipPanel(
                      prompt: buildYoutubeAskPrompt(
                        duration: ref.watch(clipFormProvider.select((s) => s.aiClipDurationPreset)),
                        countLabel: ref.watch(clipFormProvider.select((s) => s.aiClipCountPreset)).rangeLabel,
                        extraPrompt: _prompt.text,
                      ),
                      youtubeUrl: video.url,
                      videoDuration: video.duration!,
                      onApply: (paste) {
                        final parsed = parseOwnAiClipPaste(paste, video.duration!);
                        if (!parsed.ok || parsed.clips.isEmpty) {
                          setState(() => _error = parsed.error ?? 'Tidak ada clip valid.');
                          return;
                        }
                        _showResults(parsed.clips.take(10).toList(), _prompt.text.trim(), false);
                      },
                    ),
                  ] else if (!hasProvider && _prompt.text.trim().isNotEmpty) ...[
                    Text(
                      'Arahan perlu API key AI. Kosongkan arahan untuk memakai subtitle yang tersedia.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    OutlinedButton.icon(
                      onPressed: _setup,
                      icon: const Icon(Icons.key),
                      label: const Text('Atur API key'),
                    ),
                  ] else if (!showResults) ...[
                    Text(
                      managed?'Menit sesuai durasi audio. Maksimal 2 jam.':'Tidak perlu mengunduh video penuh. Jika subtitle tidak tersedia, analisis bisa memakai audio.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: () => _suggest(),
                      icon: const Icon(Icons.auto_awesome),
                      label: Text(
                        managed || _prompt.text.trim().isEmpty
                            ? 'Cari otomatis'
                            : 'Cari sesuai arahan',
                      ),
                    ),
                  ] else ...[
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _cacheHit
                              ? 'Analisis tersimpan'
                              : '${_suggestions.length} momen',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        TextButton(
                            onPressed: () => _suggest(refresh: true),
                            child: Text(managed?'Cari klip lagi':'Analisis ulang'),
                          ),
                      ],
                    ),
                    OutlinedButton.icon(icon:const Icon(Icons.swipe_vertical_rounded),label:Text('Tinjau momen · ${_selected.length} dipilih'),onPressed:()async{
                      await _preview.currentState?.pause();
                      if(!mounted)return;
                      final result=await reviewMoments(context,_suggestions,_selected,(j)=>YoutubePreview(video:_video!,sources:_sources,start:_suggestions[j].start,end:_suggestions[j].end),cues:_transcript?.cues??const []);
                      if(mounted && result!=null)setState((){_selected..clear()..addAll(result);});
                    }),
                    for (var i = 0; i < _suggestions.length; i++)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _selected.contains(i),
                        secondary: IconButton(
                          tooltip: 'Putar momen ${i + 1}',
                          icon: const Icon(
                            Icons.play_circle_outline_rounded,
                            color: AppTheme.success,
                            size: 30,
                          ),
                          onPressed: () => _playMoment(_suggestions[i]),
                        ),
                        title: Text(
                          _suggestions[i].caption ?? 'Klip ${i + 1}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${_time(_suggestions[i].start!)} – ${_time(_suggestions[i].end!)}${alreadyClipped(_history, _suggestions[i]) ? ' · Pernah diambil' : ''}',
                        ),
                        onChanged: (checked) => setState(() {
                          if (checked == true) {
                            _selected.add(i);
                          } else {
                            _selected.remove(i);
                          }
                        }),
                      ),
                  ],
                ],
                if (_manual || showResults) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: count == 0 || issue != null
                        ? null
                        : () => _download(full: false),
                    icon: const Icon(Icons.content_cut_rounded),
                    label: Text(
                      _manual && count <= 1
                          ? 'Ambil klip'
                          : 'Ambil $count klip',
                    ),
                  ),
                ],
                TextButton(
                  onPressed: () => _download(full: true),
                  child: const Text('Unduh video penuh'),
                ),
              ],
            ],
            if (_busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 8),
              Text(
                _progress == null
                    ? _status!
                    : '$_status · ${(_progress! * 100).floor()}%',
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              SelectableText(
                _error!,
                style: const TextStyle(color: AppTheme.danger),
              ),
              if (_resume != null && !_busy) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _resume,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Lanjutkan unduhan'),
                ),
                TextButton(
                  onPressed: () {
                    unawaited(_discardPaused());
                    setState(() => _error = null);
                  },
                  child: const Text('Batalkan dan ubah pilihan'),
                ),
                const Text(
                  'Tetap di halaman ini agar bagian yang sudah diunduh tidak hilang.',
                ),
              ],
              if (_needsSetup)
                OutlinedButton(
                  onPressed: _setup,
                  child: const Text('Buka pengaturan AI'),
                ),
              if (_unavailableId != null)
                OutlinedButton.icon(
                  onPressed: () => openApiKeyLink(
                    context,
                    'https://www.youtube.com/watch?v=$_unavailableId',
                  ),
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: const Text('Cek di YouTube'),
                ),
              if (video == null)
                TextButton(
                  onPressed: _loadVideo,
                  child: const Text('Coba lagi'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
