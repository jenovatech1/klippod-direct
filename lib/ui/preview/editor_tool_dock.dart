import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

enum EditorTool { trim, broll, subtitles, overlay, audio, canvas, export }

class EditorToolDock extends StatelessWidget {
  final EditorTool? selectedTool;
  final ValueChanged<EditorTool> onSelected;
  final Set<EditorTool> enabledTools;
  final List<EditorTool> tools;

  const EditorToolDock({
    super.key,
    required this.onSelected,
    this.selectedTool,
    this.enabledTools = const {
      EditorTool.trim,
      EditorTool.broll,
      EditorTool.subtitles,
      EditorTool.overlay,
      EditorTool.audio,
      EditorTool.canvas,
      EditorTool.export,
    },
    this.tools = const [
      EditorTool.trim,
      EditorTool.broll,
      EditorTool.subtitles,
      EditorTool.overlay,
      EditorTool.audio,
      EditorTool.canvas,
      EditorTool.export,
    ],
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surface,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 2),
        child: SizedBox(
          height: 58,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            scrollDirection: Axis.horizontal,
            itemCount: tools.length,
            separatorBuilder: (_, __) => const SizedBox(width: 4),
            itemBuilder: (context, index) {
              final tool = tools[index];
              final spec = _spec(tool);
              final selected = selectedTool == tool;
              final enabled = enabledTools.contains(tool);
              return Semantics(
                button: true,
                selected: selected,
                enabled: enabled,
                label: spec.$2,
                child: InkWell(
                  onTap: enabled ? () => onSelected(tool) : null,
                  borderRadius: BorderRadius.circular(10),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 62,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      color: selected
                          ? AppTheme.accentSoft
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected ? AppTheme.accent : Colors.transparent,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          spec.$1,
                          size: 20,
                          color: enabled
                              ? (selected
                                    ? AppTheme.accentStrong
                                    : Colors.white70)
                              : Colors.white24,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          spec.$2,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                            color: enabled ? Colors.white70 : Colors.white24,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  (IconData, String) _spec(EditorTool tool) => switch (tool) {
    EditorTool.trim => (Icons.content_cut_rounded, 'Edit'),
    EditorTool.broll => (Icons.video_library_outlined, 'B-roll'),
    EditorTool.subtitles => (Icons.subtitles_outlined, 'Caption'),
    EditorTool.overlay => (Icons.title_rounded, 'Title'),
    EditorTool.audio => (Icons.music_note_rounded, 'Audio'),
    EditorTool.canvas => (Icons.aspect_ratio_rounded, 'Canvas'),
    EditorTool.export => (Icons.ios_share_rounded, 'Export'),
  };
}
