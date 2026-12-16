import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/process_recovery.dart';

Future<void> showProcessRecoveryDialog(
  BuildContext context,
  RecoveryNotice notice,
) async {
  if (!context.mounted || !notice.shouldShow) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Proses sebelumnya terhenti'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(notice.explanation),
            const SizedBox(height: 16),
            Text('Proses: ${notice.operation}'),
            const SizedBox(height: 6),
            Text('Tahap terakhir: ${notice.phase}'),
            if (notice.featureSummary.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Fitur aktif: ${notice.featureSummary}'),
            ],
            const SizedBox(height: 16),
            Text(notice.suggestion),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            try {
              await Clipboard.setData(
                ClipboardData(text: notice.diagnosticText),
              );
              if (!dialogContext.mounted) return;
              ScaffoldMessenger.maybeOf(dialogContext)?.showSnackBar(
                const SnackBar(content: Text('Detail gangguan disalin.')),
              );
            } catch (_) {
              if (!dialogContext.mounted) return;
              ScaffoldMessenger.maybeOf(dialogContext)?.showSnackBar(
                const SnackBar(content: Text('Detail belum bisa disalin.')),
              );
            }
          },
          child: const Text('Salin detail'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Mengerti'),
        ),
      ],
    ),
  );
}
