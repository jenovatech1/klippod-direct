import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';

/// Setup dua video untuk layout portrait: atas = konten utama, bawah = kamera/reaksi.
class DualSplitSetupPage extends ConsumerWidget {
  final Future<void> Function() onPickPrimary;
  final Future<void> Function() onPickSecondary;
  final VoidCallback onContinue;

  const DualSplitSetupPage({
    super.key,
    required this.onPickPrimary,
    required this.onPickSecondary,
    required this.onContinue,
  });

  String _basename(String? path) {
    if (path == null || path.isEmpty) return '';
    return File(path).uri.pathSegments.last;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(clipFormProvider);
    final notifier = ref.read(clipFormProvider.notifier);
    final primaryPath = state.localPath;
    final secondaryPath = state.secondaryLocalPath;
    final ready = primaryPath != null && secondaryPath != null;
    final split = state.gamerLayout.splitFraction.clamp(0.25, 0.75);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dual split'),
        centerTitle: true,
      ),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Text(
                  'Gabungkan 2 video jadi satu klip vertikal (9:16). '
                  'Cocok untuk gameplay + facecam, atau konten + reaksi. '
                  'Rasio panel & volume bisa diatur di Preview setelah lanjut.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Center(
                  child: SizedBox(
                    width: 160,
                    child: AspectRatio(
                      aspectRatio: 9 / 16,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF0A1218),
                          borderRadius: KlippodUi.borderMd,
                          border: Border.all(color: AppTheme.separator),
                        ),
                        child: Column(
                          children: [
                            Expanded(
                              flex: (split * 100).round().clamp(25, 75),
                              child: _PreviewZone(
                                label: 'ATAS',
                                filled: primaryPath != null,
                                accent: AppTheme.accentStrong,
                              ),
                            ),
                            Container(height: 2, color: AppTheme.accent),
                            Expanded(
                              flex: ((1 - split) * 100).round().clamp(25, 75),
                              child: _PreviewZone(
                                label: 'BAWAH',
                                filled: secondaryPath != null,
                                accent: const Color(0xFF78A6FF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    'Hasil render: panel atas + bawah dalam satu video',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Colors.white38,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                _VideoSlotCard(
                  step: '1',
                  title: 'Video atas',
                  subtitle: 'Gameplay, tutorial, atau konten utama',
                  fileName: _basename(primaryPath),
                  onPick: onPickPrimary,
                ),
                const SizedBox(height: 10),
                _VideoSlotCard(
                  step: '2',
                  title: 'Video bawah',
                  subtitle: 'Facecam, reaksi, atau kamera kedua',
                  fileName: _basename(secondaryPath),
                  onPick: onPickSecondary,
                  onClear: secondaryPath == null
                      ? null
                      : notifier.clearSecondaryLocalFile,
                  accent: const Color(0xFF78A6FF),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: ready ? onContinue : null,
                  child: const Text('Lanjut ke editor'),
                ),
                if (!ready)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      primaryPath == null && secondaryPath == null
                          ? 'Upload kedua video untuk melanjutkan.'
                          : primaryPath == null
                          ? 'Video atas belum dipilih.'
                          : 'Video bawah belum dipilih.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewZone extends StatelessWidget {
  final String label;
  final bool filled;
  final Color accent;

  const _PreviewZone({
    required this.label,
    required this.filled,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: filled ? accent.withValues(alpha: 0.12) : Colors.white10,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            filled ? Icons.check_circle_outline : Icons.videocam_outlined,
            size: 22,
            color: filled ? accent : Colors.white30,
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
              color: filled ? accent : Colors.white38,
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoSlotCard extends StatelessWidget {
  final String step;
  final String title;
  final String subtitle;
  final String fileName;
  final VoidCallback onPick;
  final VoidCallback? onClear;
  final Color accent;

  const _VideoSlotCard({
    required this.step,
    required this.title,
    required this.subtitle,
    required this.fileName,
    required this.onPick,
    this.onClear,
    this.accent = AppTheme.accentStrong,
  });

  @override
  Widget build(BuildContext context) {
    final hasFile = fileName.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: KlippodUi.surfaceDecoration(
        highlighted: hasFile,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: accent.withValues(alpha: 0.2),
                child: Text(
                  step,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (hasFile) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: KlippodUi.borderSm,
              ),
              child: Row(
                children: [
                  Icon(Icons.movie_outlined, size: 18, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onPick,
                  icon: Icon(hasFile ? Icons.swap_horiz : Icons.upload_outlined),
                  label: Text(hasFile ? 'Ganti video' : 'Pilih video'),
                ),
              ),
              if (hasFile && onClear != null) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: onClear,
                  child: const Icon(Icons.close, size: 20),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
