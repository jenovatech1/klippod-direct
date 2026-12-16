import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../design/klippod_ui.dart';
import 'link_thread_page.dart';
import 'video_thread_page.dart';

/// Hub fitur konten: Link → Thread, Video → Thread.
class ThreadToolsPage extends StatelessWidget {
  const ThreadToolsPage({super.key});

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Make thread')),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
            children: [
              _ToolCard(
                icon: Icons.link_rounded,
                color: const Color(0xFF78A6FF),
                title: 'Link → Thread',
                subtitle:
                    'Tempel link berita/artikel → AI buat teks thread + foto + carousel.',
                onTap: () => _open(context, const LinkThreadPage()),
              ),
              const SizedBox(height: 12),
              _ToolCard(
                icon: Icons.video_library_rounded,
                color: const Color(0xFF6ED6A1),
                title: 'Video → Thread',
                subtitle:
                    'Video / audio → transkrip → teks thread + cover + carousel.',
                onTap: () => _open(context, const VideoThreadPage()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ToolCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surface,
      borderRadius: KlippodUi.borderMd,
      child: InkWell(
        onTap: onTap,
        borderRadius: KlippodUi.borderMd,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: KlippodUi.borderMd,
            border: Border.all(color: AppTheme.separator),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }
}
