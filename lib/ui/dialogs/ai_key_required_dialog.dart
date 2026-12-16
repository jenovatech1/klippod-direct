import 'package:flutter/material.dart';

import 'package:klippod/ui/settings/settings_page.dart';

/// Dialog saat fitur AI dipakai tanpa API key / model lokal.
/// Return `true` jika user memilih ke pengaturan (dan navigasi sudah dijalankan
/// kecuali [onOpenSettings] menangani sendiri).
Future<bool> showAiKeyRequiredDialog(
  BuildContext context, {
  VoidCallback? onOpenSettings,
}) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('AI diperlukan'),
      content: const Text(
        'Fitur AI (hook, subtitle, template) butuh salah satu:\n\n'
        '• API key Groq atau Gemini (gratis, prioritas utama), atau\n'
        '• Model AI lokal Whisper Base (~142MB) di Pengaturan.\n\n'
        'Langganan Klippod Pro hanya untuk ekspor tanpa watermark.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Ke pengaturan'),
        ),
      ],
    ),
  );
  if (go != true) return false;
  if (!context.mounted) return true;
  if (onOpenSettings != null) {
    onOpenSettings();
  } else {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsPage()),
    );
  }
  return true;
}
