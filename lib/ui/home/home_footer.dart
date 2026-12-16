import 'package:flutter/material.dart';
import 'package:klippod/theme/app_theme.dart';

class HomeFooter extends StatelessWidget {
  final VoidCallback onOpenPrivacyPolicy;

  const HomeFooter({super.key, required this.onOpenPrivacyPolicy});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppTheme.stroke),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Privacy & trust', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            'Video diproses lokal di perangkat. Jika subtitle atau hook AI diaktifkan, hanya potongan audio yang dikirim ke Groq untuk transkripsi dan analisis. Konten tidak disimpan di server kami. Pastikan Anda memiliki hak atas materi yang dipakai.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: onOpenPrivacyPolicy,
            icon: const Icon(Icons.privacy_tip_outlined),
            label: const Text('Baca kebijakan privasi'),
          ),
          const SizedBox(height: 18),
          Text(
            'Jenovatech 2025',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
