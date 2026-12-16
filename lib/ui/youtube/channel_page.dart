import 'package:flutter/material.dart';
import 'direct_insights.dart';
import '../../services/direct_activity.dart';

import 'package:klippod/models/youtube_channel.dart';
import 'package:klippod/services/clip_channel_service.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';

/// Simpan channel YouTube dan pilih video terbaru untuk diunduh → klip.
class YoutubeChannelPage extends StatefulWidget {
  const YoutubeChannelPage({
    super.key,
    this.initialInput,
    required this.onPickVideoUrl,
  });

  final String? initialInput;
  final ValueChanged<String> onPickVideoUrl;

  @override
  State<YoutubeChannelPage> createState() => _YoutubeChannelPageState();
}

class _YoutubeChannelPageState extends State<YoutubeChannelPage> {
  final _service = ClipChannelService();
  final _inputCtrl = TextEditingController();

  List<SavedClipChannel> _channels = [];
  List<ChannelVideoItem> _videos = [];
  Set<String> _taken = {};
  SavedClipChannel? _selected;
  bool _loadingList = true;
  bool _adding = false;
  bool _loadingVideos = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final seed = widget.initialInput?.trim();
    if (seed != null && seed.isNotEmpty) {
      _inputCtrl.text = seed;
    }
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await _loadChannels();
    final seed = widget.initialInput?.trim();
    if (seed == null || seed.isEmpty || !mounted) return;
    await _addChannel();
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _service.dispose();
    super.dispose();
  }

  Future<void> _loadChannels() async {
    setState(() {
      _loadingList = true;
      _error = null;
    });
    try {
      final list = await _service.listSaved();
      _taken = {
        for (final e in await DirectActivity.read())
          if (e['type'] == 'clip') e['id'] as String,
      };
      if (!mounted) return;
      setState(() {
        _channels = list;
        _loadingList = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingList = false;
        _error = '$e';
      });
    }
  }

  Future<void> _addChannel() async {
    final input = _inputCtrl.text.trim();
    if (input.isEmpty || _adding) return;
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      final saved = await _service.addChannel(input);
      if (!mounted) return;
      _inputCtrl.clear();
      await _loadChannels();
      await _pickChannel(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _pickChannel(SavedClipChannel ch) async {
    setState(() {
      _selected = ch;
      _videos = [];
      _loadingVideos = true;
      _error = null;
    });
    try {
      final videos = await _service.listLatestVideos(ch, limit: 12);
      if (!mounted) return;
      setState(() {
        _videos = videos;
        _loadingVideos = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingVideos = false;
        _error = '$e';
      });
    }
  }

  String _fmtDur(int? sec) {
    if (sec == null || sec <= 0) return '';
    final d = Duration(seconds: sec);
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) return '${d.inHours}:$m:$s';
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _selected;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: Text(selected?.title ?? 'Channel YouTube'),
        centerTitle: true,
        leading: selected != null
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => setState(() {
                  _selected = null;
                  _videos = [];
                  _error = null;
                }),
              )
            : null,
      ),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          if (selected != null)
            _buildVideos(theme, selected)
          else
            _buildChannelList(theme),
        ],
      ),
    );
  }

  Widget _buildChannelList(ThemeData theme) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          if (_channels.isNotEmpty) ...[
            Card(
              color: AppTheme.accentSoft,
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(
                  Icons.trending_up_rounded,
                  color: AppTheme.success,
                ),
                title: const Text('Viral Radar'),
                subtitle: Text(
                  'Bandingkan tayangan · ${_channels.length} channel',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final url = await Navigator.of(context).push<String>(
                    MaterialPageRoute(
                      builder: (_) => RadarPage(_channels, taken: _taken),
                    ),
                  );
                  if (mounted && url != null) widget.onPickVideoUrl(url);
                },
              ),
            ),
            const SizedBox(height: 20),
          ],
          Text(
            'Tambah channel',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Tambahkan @handle atau link channel, lalu pilih video.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: Colors.white.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: AppTheme.surfaceRaised,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.separator),
            ),
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    enabled: !_adding,
                    decoration: const InputDecoration(
                      hintText: '@handle atau link channel',
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _addChannel(),
                  ),
                ),
                FilledButton(
                  onPressed: _adding ? null : _addChannel,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    minimumSize: const Size(48, 40),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _adding
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_rounded, size: 20),
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: const Color(0xFFFF8A80),
              ),
            ),
          ],
          const SizedBox(height: 22),
          Text(
            'Tersimpan',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          if (_loadingList)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_channels.isEmpty)
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: KlippodUi.borderMd,
                border: Border.all(color: AppTheme.separator),
              ),
              child: Text(
                'Belum ada channel. Tambah @handle untuk lihat upload terbaru.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: Colors.white54,
                ),
              ),
            )
          else
            ..._channels.map((ch) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: AppTheme.surface,
                  borderRadius: KlippodUi.borderMd,
                  child: InkWell(
                    onTap: () => _pickChannel(ch),
                    borderRadius: KlippodUi.borderMd,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: KlippodUi.borderMd,
                        border: Border.all(color: AppTheme.separator),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 20,
                            backgroundColor: AppTheme.surfaceRaised,
                            backgroundImage: ch.thumbnail != null
                                ? NetworkImage(ch.thumbnail!)
                                : null,
                            child: ch.thumbnail == null
                                ? Text(
                                    ch.title.isNotEmpty
                                        ? ch.title.characters.first
                                        : '?',
                                  )
                                : null,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ch.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall,
                                ),
                                Text(
                                  ch.handle ?? 'YouTube',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: Colors.white54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Hapus',
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                            ),
                            onPressed: () async {
                              await _service.deleteChannel(ch.id);
                              await _loadChannels();
                            },
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: Colors.white38,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildVideos(ThemeData theme, SavedClipChannel ch) {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              ch.handle ?? 'Upload terbaru',
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white54),
            ),
          ),
          if (_loadingVideos)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_videos.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  _error ?? 'Tidak ada video.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Colors.white54,
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                itemCount: _videos.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final v = _videos[i];
                  final dur = _fmtDur(v.durationSec);
                  return Material(
                    color: AppTheme.surface,
                    borderRadius: KlippodUi.borderMd,
                    child: InkWell(
                      borderRadius: KlippodUi.borderMd,
                      onTap: () => widget.onPickVideoUrl(v.url),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          borderRadius: KlippodUi.borderMd,
                          border: Border.all(color: AppTheme.separator),
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 96,
                                height: 54,
                                child: v.thumbnail != null
                                    ? Image.network(
                                        v.thumbnail!,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => Container(
                                          color: AppTheme.surfaceRaised,
                                          child: const Icon(
                                            Icons.play_circle_outline,
                                          ),
                                        ),
                                      )
                                    : Container(
                                        color: AppTheme.surfaceRaised,
                                        child: const Icon(
                                          Icons.play_circle_outline,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    v.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  if (_taken.contains(v.id))
                                    const Text(
                                      'Pernah diklip',
                                      style: TextStyle(
                                        color: AppTheme.success,
                                        fontSize: 12,
                                      ),
                                    ),
                                  if (dur.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      dur,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(color: Colors.white54),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.accentStrong,
                              size: 20,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
