import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/utils/tiktok_caption.dart';

Future<void> showTikTokCaptionDialog(
  BuildContext context, {
  required TikTokCaptionInput input,
}) async {
  final text = buildTikTokCaption(input);
  await showDialog<void>(
    context: context,
    builder: (ctx) => _TikTokCaptionDialog(text: text),
  );
}

class _TikTokCaptionDialog extends StatefulWidget {
  final String text;
  const _TikTokCaptionDialog({required this.text});

  @override
  State<_TikTokCaptionDialog> createState() => _TikTokCaptionDialogState();
}

class _TikTokCaptionDialogState extends State<_TikTokCaptionDialog> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Caption TikTok disalin')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surfaceRaised,
      title: const Text('Caption TikTok'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: SelectableText(
            widget.text,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              height: 1.45,
              color: Colors.white.withValues(alpha: 0.92),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        FilledButton.icon(
          onPressed: _copy,
          icon: Icon(_copied ? Icons.check : Icons.copy_rounded),
          label: Text(_copied ? 'Copied' : 'Copy'),
        ),
      ],
    );
  }
}
