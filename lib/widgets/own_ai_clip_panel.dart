import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:klippod/services/own_ai_clip.dart';
import 'package:klippod/theme/app_theme.dart';

class OwnAiClipPanel extends StatefulWidget {
  const OwnAiClipPanel({
    super.key,
    required this.exportText,
    required this.exportFileName,
    required this.onApply,
    this.applying = false,
    this.videoDuration = const Duration(hours: 2),
  });

  final String? exportText;
  final String exportFileName;
  final ValueChanged<String> onApply;
  final bool applying;
  final Duration videoDuration;

  @override
  State<OwnAiClipPanel> createState() => _OwnAiClipPanelState();
}

class _OwnAiClipPanelState extends State<OwnAiClipPanel> {
  final _pasteCtrl = TextEditingController();
  bool _copied = false;

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  bool get _exportReady => widget.exportText?.trim().isNotEmpty == true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = parseOwnAiClipPaste(_pasteCtrl.text, widget.videoDuration);
    final canApply = preview.ok && !widget.applying;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _exportReady
            ? AppTheme.accentStrong.withValues(alpha: 0.08)
            : AppTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _exportReady ? AppTheme.accentStrong.withValues(alpha: 0.35) : AppTheme.separator,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Clip dengan AI sendiri',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _exportReady
                      ? AppTheme.accentStrong.withValues(alpha: 0.15)
                      : AppTheme.surfaceRaised,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _exportReady ? 'Transkrip siap' : 'Menunggu transcribe',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: _exportReady ? AppTheme.accentStrong : Colors.white54,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'KlipPod transcribe. ChatGPT / Claude / Gemini kamu pilih momen.',
            style: theme.textTheme.bodySmall?.copyWith(color: Colors.white54),
          ),
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            onPressed: _exportReady
                ? () async {
                    await Clipboard.setData(
                      ClipboardData(text: widget.exportText!),
                    );
                    setState(() => _copied = true);
                    Future<void>.delayed(const Duration(milliseconds: 1500), () {
                      if (mounted) setState(() => _copied = false);
                    });
                  }
                : null,
            icon: Icon(_copied ? Icons.check_rounded : Icons.copy_rounded),
            label: Text(_copied ? 'Tersalin' : 'Copy ke chat'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _pasteCtrl,
            onChanged: (_) => setState(() {}),
            maxLines: 6,
            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            decoration: const InputDecoration(
              labelText: 'Paste balasan AI',
              border: OutlineInputBorder(),
            ),
          ),
          if (_pasteCtrl.text.trim().isNotEmpty && preview.ok)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '${preview.clips.length} clip terdeteksi',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppTheme.accentStrong,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (_pasteCtrl.text.trim().isNotEmpty && !preview.ok)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                preview.error ?? '',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
              ),
            ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: canApply ? () => widget.onApply(_pasteCtrl.text) : null,
              child: Text(widget.applying ? 'Memakai hasil AI...' : 'Pakai hasil AI'),
            ),
          ),
        ],
      ),
    );
  }
}
