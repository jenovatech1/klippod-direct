import 'package:flutter/material.dart';

import '../../models/clip_models.dart';
import '../../theme/app_theme.dart';
import '../subtitle/opus_caption_preset_tile.dart';

/// Subtitle editor (mirip desktop): grid semua template + tanpa subtitle.
class EditorSubtitlePanel extends StatefulWidget {
  final bool include;
  final SubtitleStyle style;
  final bool styleLocked;
  final List<SubtitleCue> cues;
  final int? selectedIndex;
  final Future<void> Function() onWithoutSubtitle;
  final Future<void> Function(String id) onPresetSelected;
  final ValueChanged<int> onCueSelected;
  final void Function(int index, String text) onCueTextChanged;

  const EditorSubtitlePanel({
    super.key,
    required this.include,
    required this.style,
    required this.cues,
    required this.onWithoutSubtitle,
    required this.onPresetSelected,
    required this.onCueSelected,
    required this.onCueTextChanged,
    this.styleLocked = false,
    this.selectedIndex,
  });

  @override
  State<EditorSubtitlePanel> createState() => _EditorSubtitlePanelState();
}

class _EditorSubtitlePanelState extends State<EditorSubtitlePanel> {
  final _controllers = <TextEditingController>[];
  var _cueCount = 0;

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant EditorSubtitlePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncControllers();
  }

  @override
  void initState() {
    super.initState();
    _syncControllers();
  }

  void _syncControllers() {
    if (widget.cues.length == _cueCount) {
      for (var i = 0; i < widget.cues.length; i++) {
        final next = widget.cues[i].text;
        if (_controllers[i].text != next) {
          _controllers[i].text = next;
        }
      }
      return;
    }
    for (final c in _controllers) {
      c.dispose();
    }
    _controllers
      ..clear()
      ..addAll([
        for (final cue in widget.cues) TextEditingController(text: cue.text),
      ]);
    _cueCount = widget.cues.length;
  }

  bool _presetSelected(SubtitlePresetSpec preset) {
    if (!widget.include) return false;
    return widget.style.captionStyle == preset.style.captionStyle &&
        widget.style.fontKey == preset.style.fontKey &&
        widget.style.caseTransform == preset.style.caseTransform &&
        widget.style.positionPreset == preset.style.positionPreset;
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final itemCount = kSubtitlePresetSpecs.length + 1;

    final cueList = <Widget>[
      if (widget.include && widget.cues.isNotEmpty) ...[
        Text(
          'Edit teks caption (${widget.cues.length})',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        Text(
          'Ubah kata di sini. Geser posisi di preview.',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: Colors.white54),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < widget.cues.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _CueEditorTile(
            index: i,
            cue: widget.cues[i],
            controller: _controllers[i],
            selected: widget.selectedIndex == i,
            onFocus: () => widget.onCueSelected(i),
            onChanged: (text) => widget.onCueTextChanged(i, text),
            fmt: _fmt,
          ),
        ],
        const SizedBox(height: 16),
      ] else if (widget.include)
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            'Belum ada caption di klip ini. Generate subtitle dulu di detail klip, lalu buka edit lagi.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ),
    ];

    final styleGrid = Opacity(
      opacity: widget.styleLocked ? 0.45 : 1,
      child: IgnorePointer(
        ignoring: widget.styleLocked,
        child: GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 1.35,
          ),
          itemCount: itemCount,
          itemBuilder: (context, index) {
            if (index == kSubtitlePresetSpecs.length) {
              return OpusCaptionPresetTile(
                compact: true,
                title: 'Tanpa subtitle',
                selected: !widget.include,
                onTap: widget.onWithoutSubtitle,
                previewChild: Center(
                  child: Text(
                    '—',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: Colors.white38,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              );
            }
            final preset = kSubtitlePresetSpecs[index];
            return OpusCaptionPresetTile(
              compact: true,
              title: preset.title,
              note: preset.note,
              selected: _presetSelected(preset),
              onTap: () => widget.onPresetSelected(preset.id),
              previewChild: OpusCaptionPresetPreview(
                title: preset.title,
                style: preset.style,
              ),
            );
          },
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.styleLocked)
          SwitchListTile(title:const Text('Tampilkan subtitle'),value:widget.include,onChanged:(v)=>v ? widget.onPresetSelected('side-glow') : widget.onWithoutSubtitle()),
        if (widget.styleLocked)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Template ini mengunci style caption. Ganti layout dulu kalau mau pilih subtitle lain.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: Colors.white54),
            ),
          ),
        // Cue list dulu biar edit teks gampang ketemu.
        ...cueList,
        if (widget.cues.isNotEmpty)
          ExpansionTile(
            initiallyExpanded: false,
            tilePadding: EdgeInsets.zero,
            title: Text(
              'Ganti style caption',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            children: [styleGrid],
          )
        else ...[
          Text(
            'Style caption',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          styleGrid,
        ],
      ],
    );
  }
}

class _CueEditorTile extends StatelessWidget {
  final int index;
  final SubtitleCue cue;
  final TextEditingController controller;
  final bool selected;
  final VoidCallback onFocus;
  final ValueChanged<String> onChanged;
  final String Function(Duration) fmt;

  const _CueEditorTile({
    required this.index,
    required this.cue,
    required this.controller,
    required this.selected,
    required this.onFocus,
    required this.onChanged,
    required this.fmt,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: selected
            ? AppTheme.accent.withValues(alpha: 0.12)
            : Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected ? AppTheme.accent : Colors.white24,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${index + 1}. ${fmt(cue.start)} → ${fmt(cue.end)}',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: selected ? AppTheme.accent : Colors.white70,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            onTap: onFocus,
            onChanged: onChanged,
            decoration: const InputDecoration(
              hintText: 'Edit teks subtitle…',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            minLines: 1,
            maxLines: 3,
          ),
        ],
      ),
    );
  }
}
