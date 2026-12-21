import 'package:klippod/ui/klippod_credits.dart';
import 'package:flutter/material.dart';

import 'package:klippod/ui/settings/settings_page.dart';

/// Dialog saat fitur AI dipakai tanpa API key / model lokal.
/// Return `true` jika user memilih ke pengaturan (dan navigasi sudah dijalankan
/// kecuali [onOpenSettings] menangani sendiri).
Future<bool> showAiKeyRequiredDialog(
  BuildContext context, {
  VoidCallback? onOpenSettings,
}) async {
  final go = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('AI diperlukan'),
      content: const Text(
        'Gunakan menit Klippod AI untuk transkripsi dan klip otomatis. Atau pilih API key pribadi atau model lokal di Pengaturan.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Batal'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop('settings'),
          child: const Text('Ke pengaturan'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop('credits'),
          child: const Text('Klippod AI'),
        ),
      ],
    ),
  );
  if (go == null) return false;
  if (go == 'credits' && context.mounted) {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const CreditPage()));
    return true;
  }
  if (!context.mounted) return true;
  if (onOpenSettings != null) {
    onOpenSettings();
  } else {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const SettingsPage()));
  }
  return true;
}
