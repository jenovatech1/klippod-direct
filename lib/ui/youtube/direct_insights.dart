import 'package:flutter/material.dart';
import '../../services/direct_activity.dart';
import '../../services/viral_radar.dart';
import '../../models/youtube_channel.dart';
import '../../theme/app_theme.dart';

class RadarPage extends StatefulWidget {
  const RadarPage(this.channels, {super.key, this.taken = const {}});
  final Set<String> taken;
  final List<SavedClipChannel> channels;
  @override
  State<RadarPage> createState() => _RadarPageState();
}

class _RadarPageState extends State<RadarPage> {
  final service = ViralRadar();
  final hits = <RadarHit>[];
  int checked = 0, failed = 0;
  @override
  void initState() {
    super.initState();
    scan();
  }

  @override
  void dispose() {
    service.close();
    super.dispose();
  }

  Future<void> scan() async {
    setState(() {
      hits.clear();
      checked = failed = 0;
    });
    for (final ch in widget.channels) {
      if (!mounted) return;
      try {
        final items = await service.scan(ch);
        if (!mounted) return;
        if (items.isEmpty) failed++;
        hits.addAll(
          items
              .where(
                (e) =>
                    DateTime.now()
                        .difference(
                          DateTime.fromMillisecondsSinceEpoch(
                            e.video.publishedAt!,
                          ),
                        )
                        .inDays <
                    14,
              )
              .take(4),
        );
        hits.sort((a, b) => b.ratio.compareTo(a.ratio));
      } catch (_) {
        failed++;
      }
      if (mounted) setState(() => checked++);
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = checked < widget.channels.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Viral Radar'),
        actions: [
          IconButton(
            tooltip: 'Perbarui',
            onPressed: busy ? null : scan,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          itemCount: hits.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Unggahan 14 hari terakhir',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Dibandingkan dengan median tayangan per jam video lain di channel yang sama. Buka lagi setelah 30 menit untuk mengukur perubahan.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  if (busy) ...[
                    LinearProgressIndicator(
                      value: checked / widget.channels.length,
                    ),
                    Text(
                      'Memeriksa channel ${checked + 1} dari ${widget.channels.length}…',
                    ),
                  ],
                  if (failed > 0)
                    Text(
                      '$failed channel belum menyediakan data.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (!busy && hits.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 32),
                      child: Text(
                        'Belum ada video terbaru yang bisa dibandingkan.',
                      ),
                    ),
                  const SizedBox(height: 12),
                ],
              );
            }
            final h = hits[i - 1], v = h.video;
            final high = h.ratio >= 1.5;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              color: AppTheme.surface,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => Navigator.pop(context, v.url),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.network(
                              v.thumbnail!,
                              width: 90,
                              height: 56,
                              fit: BoxFit.cover,
                              cacheWidth: 240,
                              errorBuilder: (_, _, _) =>
                                  const Icon(Icons.video_library_outlined),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  v.channel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                Text(
                                  v.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 5,
                        children: [
                          if (widget.taken.contains(v.id))
                            const Text(
                              'Pernah diklip',
                              style: TextStyle(color: Colors.white70),
                            ),
                          if (h.ratio > 0)
                            Text(
                              '${high ? "↗ " : ""}${h.ratio.toStringAsFixed(1)}× median',
                              style: TextStyle(
                                color: high ? AppTheme.success : Colors.white70,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          Text(
                            '${h.measured ? "Terukur" : "Estimasi"} · ${h.perHour.round()} tayangan/jam',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class ClipperDashboard extends StatefulWidget {
  const ClipperDashboard({super.key});
  @override
  State<ClipperDashboard> createState() => _ClipperDashboardState();
}

class _ClipperDashboardState extends State<ClipperDashboard> {
  final events = DirectActivity.read();
  static const labels = {
    'clip': 'Klip YouTube',
    'render': 'Render selesai',
    'post': 'Post diterima',
    'schedule': 'Dijadwalkan',
    'full': 'Video penuh',
  };
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Aktivitas saya')),
    body: SafeArea(
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: events,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snapshot.data!;
          final recent = rows.where(
            (e) =>
                DateTime.now()
                    .difference(DateTime.fromMillisecondsSinceEpoch(e['at']))
                    .inDays <
                30,
          );
          int count(String type) => recent
              .where((e) => e['type'] == type)
              .fold<int>(
                0,
                (n, e) =>
                    n + (type == 'clip' ? (e['ranges'] as List).length : 1),
              );
          final stats = {
            'Klip YouTube': count('clip'),
            'Video sumber': recent
                .map((e) => e['id'])
                .where((id) => id != '')
                .toSet()
                .length,
            'Render selesai': count('render'),
            'Post & jadwal': count('post') + count('schedule'),
          };
          return ListView.builder(
            padding: const EdgeInsets.all(18),
            itemCount: rows.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '30 hari terakhir',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (_, box) => Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final e in stats.entries)
                            Container(
                              width: (box.maxWidth - 10) / 2,
                              padding: const EdgeInsets.all(15),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                color: AppTheme.surface,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${e.value}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall
                                        ?.copyWith(color: AppTheme.success),
                                  ),
                                  Text(e.key),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Dicatat di perangkat ini sejak pembaruan, hingga 1.000 aktivitas. Post dihitung saat diterima layanan.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      rows.isEmpty ? 'Belum ada aktivitas' : 'Riwayat',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                );
              }
              final e = rows[i - 1];
              final date = DateTime.fromMillisecondsSinceEpoch(e['at']);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  e['title'] == '' ? labels[e['type']]! : e['title'],
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${labels[e['type']]}${e['type'] == 'clip' ? ' · ${e['ranges'].length} klip' : ''}  •  ${date.day}/${date.month}  ${date.toString().substring(11, 16)}',
                ),
              );
            },
          );
        },
      ),
    ),
  );
}
