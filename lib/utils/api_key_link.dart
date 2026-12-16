import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> openApiKeyLink(BuildContext context, String url) async {
  try {
    if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication))
      return;
  } on Exception {
    // The plugin channel can be unavailable on an Android engine.
  }
  if (!context.mounted) return;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      const device = MethodChannel('com.jenovatech.klippod/device');
      if (await device.invokeMethod<bool>('openWebLink', url) == true) return;
    } on Exception {
      // The link remains accessible through the dialog below.
    }
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Browser tidak bisa dibuka'),
      content: SelectableText(url),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Tutup'),
        ),
        TextButton(
          onPressed: () async {
            try {
              await Clipboard.setData(ClipboardData(text: url));
            } on PlatformException {
              if (dialog.mounted)
                ScaffoldMessenger.of(dialog).showSnackBar(
                  const SnackBar(
                    content: Text('Tekan lama tautan untuk menyalin.'),
                  ),
                );
              return;
            }
            if (dialog.mounted) Navigator.pop(dialog);
            if (context.mounted)
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('Tautan disalin.')));
          },
          child: const Text('Salin tautan'),
        ),
      ],
    ),
  );
}
