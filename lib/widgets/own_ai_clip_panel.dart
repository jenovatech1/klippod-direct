import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:klippod/services/own_ai_clip.dart';
import 'package:klippod/theme/app_theme.dart';

class OwnAiClipPanel extends StatefulWidget {
  const OwnAiClipPanel({
    super.key,
    required this.prompt,
    required this.youtubeUrl,
    required this.onApply,
    this.applying = false,
    this.videoDuration = const Duration(hours: 2),
  });

  final String? prompt;
  final String? youtubeUrl;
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

  bool get _ready => widget.prompt?.trim().isNotEmpty == true;

  Future<void> _copyPrompt() async {
    await Clipboard.setData(ClipboardData(text: widget.prompt!));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _openYoutube() async {
    final url = widget.youtubeUrl;
    if (url == null || url.isEmpty) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = parseOwnAiClipPaste(_pasteCtrl.text, widget.videoDuration);
    final canApply = preview.ok && !widget.applying;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _ready
            ? AppTheme.accentStrong.withValues(alpha: 0.08)
            : AppTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _ready ? AppTheme.accentStrong.withValues(alpha: 0.35) : AppTheme.separator,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Clip dengan AI sendiri (Gemini di YouTube)',
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            '1. Copy prompt  2. Buka video di YouTube, ketuk ikon Gemini (Tanya), tempel prompt  3. Copy jawabannya, paste di bawah.',
            style: theme.textTheme.bodySmall?.copyWith(color: Colors.white54),
          ),
          if (_ready) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.black26,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(
                widget.prompt!,
                style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace', color: Colors.white70),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: _ready ? _copyPrompt : null,
                icon: Icon(_copied ? Icons.check_rounded : Icons.copy_rounded),
                label: Text(_copied ? 'Tersalin' : 'Copy prompt'),
              ),
              OutlinedButton.icon(
                onPressed: (widget.youtubeUrl?.isNotEmpty ?? false) ? _openYoutube : null,
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Buka di YouTube'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _pasteCtrl,
            onChanged: (_) => setState(() {}),
            maxLines: 6,
            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            decoration: const InputDecoration(
              labelText: 'Paste balasan Gemini',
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
