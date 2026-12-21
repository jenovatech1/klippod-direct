import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/clip_models.dart';
import '../../state/clip_form.dart';
import '../../theme/app_theme.dart';

/// Editor cue subtitle per klip: teks dan timing bisa disesuaikan.
class SubtitleCueEditorPage extends ConsumerStatefulWidget {
  final Future<void> Function()? onRender;
  const SubtitleCueEditorPage({super.key, this.onRender});

  @override
  ConsumerState<SubtitleCueEditorPage> createState() =>
      _SubtitleCueEditorPageState();
}

class _SubtitleCueEditorPageState extends ConsumerState<SubtitleCueEditorPage> {
  late List<TextEditingController> _controllers;
  List<SubtitleCue> _cues = const [];
  int _durationMs = 1000;

  @override
  void initState() {
    super.initState();
    _reloadFromState();
  }

  void _reloadFromState() {
    final state = ref.read(clipFormProvider);
    final cached =
        state.transcriptCache[0] ??
        (state.segments.isNotEmpty
            ? state.transcriptCache[state.segments.first.index]
            : null);
    _cues = cached?.cues ?? const [];
    final segmentDuration = state.scenes.isNotEmpty
        ? state.scenes.fold(Duration.zero, (sum, scene) => sum + scene.duration)
        : state.segments.isNotEmpty
        ? ((state.segments.first.end ?? Duration.zero) -
              (state.segments.first.start ?? Duration.zero))
        : (state.sourceInfo?.duration ?? const Duration(seconds: 1));
    _durationMs = [
      segmentDuration.inMilliseconds,
      for (final cue in _cues) cue.end.inMilliseconds,
      1000,
    ].reduce((a, b) => a > b ? a : b);
    _controllers = [for (final c in _cues) TextEditingController(text: c.text)];
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final ms = (d.inMilliseconds.remainder(1000) ~/ 10).toString().padLeft(
      2,
      '0',
    );
    return '$m:$s.$ms';
  }

  List<SubtitleCue> _materializedCues() {
    return [
      for (var i = 0; i < _cues.length; i++)
        _cues[i].withEditedText(_controllers[i].text),
    ];
  }

  void _replaceCues(List<SubtitleCue> cues) {
    for (final controller in _controllers) {
      controller.dispose();
    }
    _cues = cues;
    _controllers = [
      for (final cue in cues) TextEditingController(text: cue.text),
    ];
  }

  void _saveAll() {
    final notifier = ref.read(clipFormProvider.notifier);
    if (widget.onRender != null) {
      if (_controllers.any((c) => c.text.trim().isEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Teks subtitle tidak boleh kosong.')));
        return;
      }
      notifier.setDraftSubtitleCues(_materializedCues());
      widget.onRender!();
      return;
    }
    final saved = SubtitleCue.normalizeList(
      _materializedCues(),
      maxDuration: Duration(milliseconds: _durationMs),
    );
    notifier.setDraftSubtitleCues(saved);
    setState(() => _replaceCues(saved));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Subtitle disimpan.')));
  }

  void _updateTiming(int index, RangeValues values) {
    final old = _cues[index];
    var start = values.start.round();
    var end = values.end.round();
    if (end - start < 100) {
      end = (start + 100).clamp(100, _durationMs);
      start = (end - 100).clamp(0, _durationMs - 100);
    }
    final updated = _materializedCues();
    updated[index] = old
        .withEditedText(_controllers[index].text)
        .resized(Duration(milliseconds: start), Duration(milliseconds: end));
    setState(() => _cues = updated);
  }

  void _nudgeBoundary(int index, {required bool start, required int deltaMs}) {
    final cues = _materializedCues();
    final cue = cues[index];
    var nextStart = cue.start.inMilliseconds;
    var nextEnd = cue.end.inMilliseconds;
    if (start) {
      nextStart = (nextStart + deltaMs).clamp(0, nextEnd - 100).toInt();
    } else {
      nextEnd = (nextEnd + deltaMs).clamp(nextStart + 100, _durationMs).toInt();
    }
    cues[index] = cue.resized(
      Duration(milliseconds: nextStart),
      Duration(milliseconds: nextEnd),
    );
    setState(() => _cues = cues);
  }

  void _nudgeCue(int index, int deltaMs) {
    final cues = _materializedCues();
    final cue = cues[index];
    final minDelta = -cue.start.inMilliseconds;
    final maxDelta = _durationMs - cue.end.inMilliseconds;
    final safeDelta = deltaMs.clamp(minDelta, maxDelta).toInt();
    cues[index] = cue.movedBy(Duration(milliseconds: safeDelta));
    setState(() => _cues = cues);
  }

  void _splitCue(int index) {
    final cues = _materializedCues();
    final cue = cues[index];
    final controller = _controllers[index];
    final caret = controller.selection.baseOffset;
    int? wordIndex;
    if (caret > 0 && caret < controller.text.length) {
      wordIndex = controller.text
          .substring(0, caret)
          .trim()
          .split(RegExp(r'\s+'))
          .where((word) => word.isNotEmpty)
          .length;
    }
    final split = wordIndex == null
        ? cue.splitAt(cue.start + (cue.end - cue.start) ~/ 2)
        : cue.splitAtWord(wordIndex);
    if (split.length != 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cue perlu minimal dua kata.')),
      );
      return;
    }
    cues
      ..removeAt(index)
      ..insertAll(index, split);
    setState(() => _replaceCues(cues));
  }

  void _mergeWithNext(int index) {
    if (index + 1 >= _cues.length) return;
    final cues = _materializedCues();
    cues[index] = cues[index].mergedWith(cues[index + 1]);
    cues.removeAt(index + 1);
    setState(() => _replaceCues(cues));
  }

  void _removeCue(int index) {
    final updated = _materializedCues()..removeAt(index);
    final controller = _controllers.removeAt(index);
    controller.dispose();
    setState(() => _cues = updated);
  }

  void _addCue() {
    final cues = _materializedCues();
    final ordered = [...cues]..sort((a, b) => a.start.compareTo(b.start));
    var start = 0;
    var foundGap = false;
    for (final cue in ordered) {
      if (cue.start.inMilliseconds - start >= 100) {
        foundGap = true;
        break;
      }
      if (cue.end.inMilliseconds > start) start = cue.end.inMilliseconds;
    }
    foundGap = foundGap || _durationMs - start >= 100;
    if (!foundGap) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak ada ruang untuk cue baru.')),
      );
      return;
    }
    final nextStart = ordered
        .where((cue) => cue.start.inMilliseconds >= start)
        .map((cue) => cue.start.inMilliseconds)
        .fold<int>(_durationMs, (value, item) => item < value ? item : value);
    final end = (start + 1500).clamp(start + 100, nextStart).toInt();
    final next = [
      ...cues,
      SubtitleCue(
        start: Duration(milliseconds: start),
        end: Duration(milliseconds: end),
        text: '',
      ),
    ]..sort((a, b) => a.start.compareTo(b.start));
    setState(() {
      _replaceCues(next);
    });
  }


  Future<void> _replaceInAllClips(int index) async {
    final from = _controllers[index].text.trim();
    if (from.isEmpty) return;
    final toCtrl = TextEditingController(text: from);
    final saveDict = ValueNotifier<bool>(true);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ganti di semua klip'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Ganti "$from" di seluruh subtitle klip.'),
            const SizedBox(height: 12),
            TextField(
              controller: toCtrl,
              decoration: const InputDecoration(
                labelText: 'Teks pengganti',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder<bool>(
              valueListenable: saveDict,
              builder: (_, v, __) => CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: v,
                onChanged: (nv) => saveDict.value = nv ?? true,
                title: const Text('Simpan ke kamus'),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ganti'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final to = toCtrl.text.trim();
    toCtrl.dispose();
    final hits = ref
        .read(clipFormProvider.notifier)
        .replaceWordInAllClips(from, to);
    if (saveDict.value && to.isNotEmpty) {
      ref.read(clipFormProvider.notifier).addWordToDictionary(to);
    }
    _reloadFromState();
    setState(() {});
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Diganti di $hits tempat.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: Text(widget.onRender == null ? 'Edit subtitle' : 'Koreksi typo'),
        actions: [
          if (widget.onRender == null) IconButton(
            tooltip: 'Tambah subtitle',
            onPressed: _addCue,
            icon: const Icon(Icons.add_rounded),
          ),
          TextButton(onPressed: _saveAll, child: Text(widget.onRender == null ? 'Simpan' : 'Render ulang')),
        ],
      ),
      body: _controllers.isEmpty
          ? const Center(child: Text('Belum ada cue subtitle di draft ini.'))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              itemCount: _controllers.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final cue = index < _cues.length ? _cues[index] : null;
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceRaised,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cue == null
                            ? 'Cue ${index + 1}'
                            : '${_fmt(cue.start)} → ${_fmt(cue.end)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppTheme.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (widget.onRender == null) RangeSlider(
                        values: RangeValues(
                          cue?.start.inMilliseconds
                                  .clamp(0, _durationMs)
                                  .toDouble() ??
                              0,
                          cue?.end.inMilliseconds
                                  .clamp(0, _durationMs)
                                  .toDouble() ??
                              100,
                        ),
                        min: 0,
                        max: _durationMs.toDouble(),
                        labels: cue == null
                            ? null
                            : RangeLabels(_fmt(cue.start), _fmt(cue.end)),
                        onChanged: cue == null
                            ? null
                            : (values) => _updateTiming(index, values),
                      ),
                      if (widget.onRender == null) Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          ActionChip(
                            tooltip: 'Mulai -100 ms',
                            label: const Text('Awal −'),
                            onPressed: () => _nudgeBoundary(
                              index,
                              start: true,
                              deltaMs: -100,
                            ),
                          ),
                          ActionChip(
                            tooltip: 'Mulai +100 ms',
                            label: const Text('Awal +'),
                            onPressed: () => _nudgeBoundary(
                              index,
                              start: true,
                              deltaMs: 100,
                            ),
                          ),
                          ActionChip(
                            tooltip: 'Geser -100 ms',
                            label: const Text('← 100 ms'),
                            onPressed: () => _nudgeCue(index, -100),
                          ),
                          ActionChip(
                            tooltip: 'Geser +100 ms',
                            label: const Text('100 ms →'),
                            onPressed: () => _nudgeCue(index, 100),
                          ),
                          ActionChip(
                            tooltip: 'Akhir -100 ms',
                            label: const Text('Akhir −'),
                            onPressed: () => _nudgeBoundary(
                              index,
                              start: false,
                              deltaMs: -100,
                            ),
                          ),
                          ActionChip(
                            tooltip: 'Akhir +100 ms',
                            label: const Text('Akhir +'),
                            onPressed: () => _nudgeBoundary(
                              index,
                              start: false,
                              deltaMs: 100,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _controllers[index],
                              maxLines: 3,
                              minLines: 1,
                              decoration: const InputDecoration(
                                hintText: 'Teks subtitle',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          if (widget.onRender == null) Column(
                            children: [
                              IconButton(
                                tooltip: 'Pisah di posisi kursor',
                                onPressed: () => _splitCue(index),
                                icon: const Icon(Icons.call_split_rounded),
                              ),
                              IconButton(
                                tooltip: 'Gabung dengan cue berikutnya',
                                onPressed: index + 1 >= _cues.length
                                    ? null
                                    : () => _mergeWithNext(index),
                                icon: const Icon(Icons.merge_rounded),
                              ),
                              IconButton(
                                tooltip: 'Ganti di semua klip',
                                onPressed: () => _replaceInAllClips(index),
                                icon: const Icon(Icons.find_replace_rounded),
                              ),
                              IconButton(
                                tooltip: 'Hapus cue',
                                onPressed: () => _removeCue(index),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: AppTheme.danger,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
