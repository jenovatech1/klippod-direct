import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_edge_tts/flutter_edge_tts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:klippod/services/gemini_service.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/paywall/paywall_page.dart';

/// Bottom sheet: text → System / Edge / Gemini TTS (Pro only).
Future<void> showSystemTtsSheet(BuildContext context) async {
  final container = ProviderScope.containerOf(context);
  final hasPro = await container
      .read(purchaseNotifierProvider.notifier)
      .hasEntitlementForRender();
  if (!context.mounted) return;
  if (!hasPro) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Fitur TTS tersedia untuk pengguna Klippod Pro.'),
      ),
    );
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const PaywallPage()),
    );
    // Setelah balik dari paywall (baru beli), coba buka TTS lagi.
    if (!context.mounted) return;
    final nowPro = container.read(purchaseNotifierProvider).hasEntitlement;
    if (!nowPro) return;
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceHigh,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: const _TtsSheet(),
    ),
  );
}

enum _TtsEngine { system, edge, geminiLite, geminiFlash }

class _TtsSheet extends ConsumerStatefulWidget {
  const _TtsSheet();

  @override
  ConsumerState<_TtsSheet> createState() => _TtsSheetState();
}

class _TtsSheetState extends ConsumerState<_TtsSheet> {
  final _systemTts = FlutterTts();
  final _player = AudioPlayer();
  final _controller = TextEditingController();
  final _focus = FocusNode();

  _TtsEngine _engine = _TtsEngine.edge;
  bool _ready = false;
  bool _speaking = false;
  bool _busy = false;
  String? _error;
  String _status = '';

  String _locale = 'id-ID';
  List<_TtsVoiceOption> _voices = const [];
  String? _voiceName;

  List<EdgeTtsVoice> _edgeVoicesAll = const [];
  StreamSubscription<void>? _playerCompleteSub;
  String? _lastAudioPath;
  bool _saving = false;

  static const _locales = <(String code, String label)>[
    ('id-ID', 'Indonesia'),
    ('en-US', 'English (US)'),
    ('en-GB', 'English (UK)'),
  ];

  static const _preferredEdge = <String, List<String>>{
    'id-ID': ['id-ID-GadisNeural', 'id-ID-ArdiNeural'],
    'en-US': ['en-US-AriaNeural', 'en-US-JennyNeural', 'en-US-GuyNeural'],
    'en-GB': ['en-GB-SoniaNeural', 'en-GB-RyanNeural'],
  };

  bool get _isGemini =>
      _engine == _TtsEngine.geminiLite || _engine == _TtsEngine.geminiFlash;

  String get _geminiModel => _engine == _TtsEngine.geminiFlash
      ? GeminiService.ttsFlash
      : GeminiService.ttsLite;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      await _systemTts.awaitSpeakCompletion(true);
      _systemTts.setStartHandler(() {
        if (mounted && _engine == _TtsEngine.system) {
          setState(() => _speaking = true);
        }
      });
      _systemTts.setCompletionHandler(() {
        if (mounted && _engine == _TtsEngine.system) {
          setState(() => _speaking = false);
        }
      });
      _systemTts.setCancelHandler(() {
        if (mounted && _engine == _TtsEngine.system) {
          setState(() => _speaking = false);
        }
      });
      _systemTts.setErrorHandler((msg) {
        if (!mounted) return;
        setState(() {
          _speaking = false;
          _busy = false;
          _error = 'System TTS error: $msg';
        });
      });

      _playerCompleteSub = _player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _speaking = false);
      });

      await _loadEdgeVoices();
      await _applyLocale(_locale);
      if (!mounted) return;
      setState(() {
        _ready = true;
        _error = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _ready = false;
          _error = 'Gagal init TTS: $e';
        });
      }
    }
  }

  Future<void> _loadEdgeVoices() async {
    final probe = FlutterEdgeTts(voice: 'en-US-AriaNeural');
    try {
      _edgeVoicesAll = await probe.getVoices();
    } finally {
      await probe.close();
    }
  }

  Future<void> _applyLocale(String locale) async {
    _locale = locale;
    if (_isGemini) {
      _loadGeminiVoices();
    } else if (_engine == _TtsEngine.system) {
      await _loadSystemVoices(locale);
    } else {
      _loadEdgeLocaleVoices(locale);
    }
  }

  void _loadGeminiVoices() {
    final options = [
      for (final (id, label) in GeminiService.ttsVoices)
        _TtsVoiceOption(name: id, locale: _locale, label: label),
    ];
    final selected = _pickVoice(options, preferredNames: const ['Kore']);
    setState(() {
      _voices = options;
      _voiceName = selected;
      _error = null;
    });
  }

  Future<void> _loadSystemVoices(String locale) async {
    await _systemTts.setLanguage(locale);
    await _systemTts.setSpeechRate(0.48);
    await _systemTts.setVolume(1.0);
    await _systemTts.setPitch(1.0);

    final raw = await _systemTts.getVoices;
    final options = <_TtsVoiceOption>[];
    if (raw is List) {
      final langKey = locale.split('-').first.toLowerCase();
      for (final item in raw) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final name = (map['name'] ?? map['voiceName'] ?? '').toString();
        final localeTag = (map['locale'] ?? map['localeId'] ?? '').toString();
        if (name.isEmpty) continue;
        final matchLocale =
            localeTag.toLowerCase().startsWith(langKey) ||
            localeTag.toLowerCase() == locale.toLowerCase();
        if (!matchLocale && localeTag.isNotEmpty) continue;
        options.add(
          _TtsVoiceOption(
            name: name,
            locale: localeTag.isEmpty ? locale : localeTag,
            label: _shortLabel(name),
          ),
        );
      }
    }
    options.sort((a, b) => a.label.compareTo(b.label));
    final selected = _pickVoice(options, preferredNames: const []);
    if (selected != null) {
      await _systemTts.setVoice({'name': selected, 'locale': locale});
    }
    if (!mounted) return;
    setState(() {
      _voices = options;
      _voiceName = selected;
    });
  }

  void _loadEdgeLocaleVoices(String locale) {
    final filtered = _edgeVoicesAll
        .where((v) => v.locale.toLowerCase() == locale.toLowerCase())
        .toList();
    final options = filtered
        .map(
          (v) => _TtsVoiceOption(
            name: v.shortName,
            locale: v.locale,
            label: _edgeVoiceLabel(v),
          ),
        )
        .toList();
    options.sort((a, b) => a.label.compareTo(b.label));
    final preferred = _preferredEdge[locale] ?? const <String>[];
    final selected = _pickVoice(options, preferredNames: preferred);
    setState(() {
      _voices = options;
      _voiceName = selected;
      if (options.isEmpty) {
        _error =
            'Tidak ada suara Edge untuk $locale. Coba bahasa lain / cek internet.';
      } else {
        _error = null;
      }
    });
  }

  String? _pickVoice(
    List<_TtsVoiceOption> options, {
    required List<String> preferredNames,
  }) {
    if (options.isEmpty) return null;
    for (final pref in preferredNames) {
      if (options.any((v) => v.name == pref)) return pref;
    }
    if (_voiceName != null && options.any((v) => v.name == _voiceName)) {
      return _voiceName;
    }
    return options.first.name;
  }

  String _shortLabel(String name) {
    return name.length > 42 ? '${name.substring(0, 40)}…' : name;
  }

  String _edgeVoiceLabel(EdgeTtsVoice v) {
    final gender = v.gender.isEmpty ? '' : ' · ${v.gender}';
    // FriendlyName panjang; shortName lebih jelas: id-ID-GadisNeural
    final base = v.shortName.replaceFirst('${v.locale}-', '');
    return '$base$gender';
  }

  Future<void> _setEngine(_TtsEngine engine) async {
    if (_engine == engine) return;
    await _stop();
    setState(() {
      _engine = engine;
      _error = null;
      _status = '';
    });
    await _applyLocale(_locale);
  }

  Future<void> _speak() async {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Tulis teks dulu.');
      return;
    }
    if (_voiceName == null) {
      setState(() => _error = 'Pilih tipe suara dulu.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _status = _isGemini
          ? 'Menghasilkan suara Gemini…'
          : _engine == _TtsEngine.edge
          ? 'Mengunduh suara Edge…'
          : 'Menyiapkan audio…';
      _lastAudioPath = null;
    });

    try {
      await _stop();
      if (_engine == _TtsEngine.system) {
        await _speakSystem(text, _voiceName!);
      } else if (_isGemini) {
        await _speakGemini(text, _voiceName!);
      } else {
        await _speakEdge(text, _voiceName!);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _speaking = false;
          _error = 'Gagal generate suara: $e';
          _status = '';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<File> _tempAudioFile(String ext) async {
    final dir = await getTemporaryDirectory();
    return File(
      p.join(
        dir.path,
        'klippod_tts_${DateTime.now().millisecondsSinceEpoch}.$ext',
      ),
    );
  }

  Future<void> _speakSystem(String text, String voice) async {
    await _systemTts.setLanguage(_locale);
    await _systemTts.setVoice({'name': voice, 'locale': _locale});
    // WAV agar bisa di-download (system engine tidak output mp3).
    final out = await _tempAudioFile('wav');
    await _systemTts.synthesizeToFile(text, out.path, true);
    if (!await out.exists() || await out.length() == 0) {
      throw Exception('System TTS gagal membuat file audio.');
    }
    if (!mounted) return;
    setState(() {
      _lastAudioPath = out.path;
      _status = '';
      _speaking = true;
    });
    await _player.play(DeviceFileSource(out.path));
  }

  Future<void> _speakEdge(String text, String voice) async {
    final edge = FlutterEdgeTts(
      voice: voice,
      voiceLocale: _locale,
      outputFormat: EdgeTtsOutputFormat.audio24Khz96KbitrateMonoMp3,
    );
    try {
      final out = await _tempAudioFile('mp3');
      await edge.synthesizeToFile(text, audioFilePath: out.path);
      if (!mounted) return;
      setState(() {
        _lastAudioPath = out.path;
        _status = '';
        _speaking = true;
      });
      await _player.play(DeviceFileSource(out.path));
    } finally {
      await edge.close();
    }
  }

  Future<void> _speakGemini(String text, String voice) async {
    final key = ref.read(clipFormProvider).geminiApiKey.trim();
    if (key.isEmpty) {
      throw Exception('API key Gemini belum diisi di Pengaturan.');
    }
    final file = await ref.read(geminiServiceProvider).synthesizeSpeech(
      text: text,
      apiKey: key,
      model: _geminiModel,
      voiceName: voice,
      onStatus: (label) {
        if (mounted) setState(() => _status = label);
      },
    );
    if (!mounted) return;
    setState(() {
      _lastAudioPath = file.path;
      _status = '';
      _speaking = true;
    });
    await _player.play(DeviceFileSource(file.path));
  }

  bool get _hasAudio {
    final path = _lastAudioPath;
    return path != null && File(path).existsSync();
  }

  String _defaultFileName() {
    final ts = DateTime.now();
    final stamp =
        '${ts.year}${ts.month.toString().padLeft(2, '0')}${ts.day.toString().padLeft(2, '0')}_'
        '${ts.hour.toString().padLeft(2, '0')}${ts.minute.toString().padLeft(2, '0')}';
    final ext = (_lastAudioPath ?? '').toLowerCase().endsWith('.wav')
        ? 'wav'
        : 'mp3';
    return 'klippod_tts_$stamp.$ext';
  }

  Future<void> _downloadAudio() async {
    final path = _lastAudioPath;
    if (path == null || !File(path).existsSync()) {
      setState(() => _error = 'Generate audio dulu sebelum download.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _status = 'Menyimpan…';
    });
    try {
      final bytes = await File(path).readAsBytes();
      final name = _defaultFileName();
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'Simpan audio TTS',
        fileName: name,
        type: FileType.custom,
        allowedExtensions: [name.split('.').last],
        bytes: bytes,
      );
      if (!mounted) return;
      if (saved == null || saved.isEmpty) {
        setState(() => _status = '');
        return;
      }
      setState(() => _status = 'Tersimpan: ${p.basename(saved)}');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Audio disimpan: ${p.basename(saved)}')),
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'Gagal download: $e');
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          if (_status == 'Menyimpan…') _status = '';
        });
      }
    }
  }

  Future<void> _shareAudio() async {
    final path = _lastAudioPath;
    if (path == null || !File(path).existsSync()) {
      setState(() => _error = 'Generate audio dulu sebelum share.');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Menyiapkan audio untuk share…';
      _error = null;
    });
    File? shareFile;
    try {
      // WA sering memotong ujung WAV mentah → convert M4A + pad singkat.
      shareFile = await ref
          .read(videoPipelineProvider)
          .convertAudioToShareableM4a(File(path));
      await Share.shareXFiles(
        [XFile(shareFile.path, mimeType: 'audio/mp4')],
        subject: 'Audio TTS Klippod',
        text: 'Audio dari Klippod TTS',
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'Gagal share: $e');
    } finally {
      try {
        if (shareFile != null && await shareFile.exists()) {
          await shareFile.delete();
        }
      } catch (_) {}
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '';
        });
      }
    }
  }

  Future<void> _stop() async {
    try {
      await _systemTts.stop();
    } catch (_) {}
    try {
      await _player.stop();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _speaking = false;
        _status = '';
      });
    }
  }

  @override
  void dispose() {
    _playerCompleteSub?.cancel();
    _systemTts.stop();
    _player.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final hasGeminiKey =
        ref.watch(clipFormProvider).geminiApiKey.trim().isNotEmpty;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + bottomPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Text to speech',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              hasGeminiKey
                  ? 'Edge/System gratis tanpa key. Opsi Gemini TTS muncul karena API key Gemini sudah terisi.'
                  : 'Gratis, tanpa API key. Edge = suara Microsoft online (lebih natural). '
                      'System = bawaan HP.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Colors.white54,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Engine',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Colors.white70,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Edge (online)'),
                  selected: _engine == _TtsEngine.edge,
                  onSelected: _ready
                      ? (s) {
                          if (s) _setEngine(_TtsEngine.edge);
                        }
                      : null,
                ),
                ChoiceChip(
                  label: const Text('System HP'),
                  selected: _engine == _TtsEngine.system,
                  onSelected: _ready
                      ? (s) {
                          if (s) _setEngine(_TtsEngine.system);
                        }
                      : null,
                ),
                if (hasGeminiKey) ...[
                  ChoiceChip(
                    label: const Text('Gemini 3.8 Flash Lite TTS'),
                    selected: _engine == _TtsEngine.geminiLite,
                    onSelected: _ready
                        ? (s) {
                            if (s) _setEngine(_TtsEngine.geminiLite);
                          }
                        : null,
                  ),
                  ChoiceChip(
                    label: const Text('Gemini 3.8 Flash TTS'),
                    selected: _engine == _TtsEngine.geminiFlash,
                    onSelected: _ready
                        ? (s) {
                            if (s) _setEngine(_TtsEngine.geminiFlash);
                          }
                        : null,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              focusNode: _focus,
              maxLines: 5,
              minLines: 3,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                hintText: 'Tulis teks di sini…',
                filled: true,
                fillColor: Colors.black.withValues(alpha: 0.25),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            if (!_isGemini) ...[
              const SizedBox(height: 12),
              Text(
                'Bahasa suara',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (code, label) in _locales)
                    ChoiceChip(
                      label: Text(label),
                      selected: _locale == code,
                      onSelected: _ready
                          ? (selected) async {
                              if (!selected) return;
                              await _stop();
                              await _applyLocale(code);
                            }
                          : null,
                    ),
                ],
              ),
            ],
            if (_voices.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Tipe suara',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _voices.any((v) => v.name == _voiceName)
                        ? _voiceName
                        : null,
                    isExpanded: true,
                    hint: const Text('Pilih suara'),
                    items: [
                      for (final v in _voices)
                        DropdownMenuItem(
                          value: v.name,
                          child: Text(
                            v.label,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: _ready
                        ? (name) async {
                            if (name == null) return;
                            await _stop();
                            setState(() => _voiceName = name);
                            if (_engine == _TtsEngine.system) {
                              await _systemTts.setVoice({
                                'name': name,
                                'locale': _locale,
                              });
                            }
                          }
                        : null,
                  ),
                ),
              ),
            ],
            if (_status.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _status,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.white60,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.orangeAccent,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (!_ready || _busy || _speaking) ? null : _speak,
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            _speaking
                                ? Icons.volume_up_rounded
                                : Icons.play_arrow_rounded,
                          ),
                    label: Text(_speaking ? 'Memutar…' : 'Generate & play'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: _speaking || _busy ? _stop : null,
                  icon: const Icon(Icons.stop_rounded),
                  tooltip: 'Stop',
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: (_hasAudio && !_busy && !_saving)
                        ? _downloadAudio
                        : null,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_rounded),
                    label: const Text('Download'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: (_hasAudio && !_busy && !_saving)
                        ? _shareAudio
                        : null,
                    icon: const Icon(Icons.share_rounded),
                    label: const Text('Share'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TtsVoiceOption {
  final String name;
  final String locale;
  final String label;

  const _TtsVoiceOption({
    required this.name,
    required this.locale,
    required this.label,
  });
}
