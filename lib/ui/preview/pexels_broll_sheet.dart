import 'package:flutter/material.dart';

import '../../services/stock_media_service.dart';
import '../../theme/app_theme.dart';

typedef PexelsSearch =
    Future<List<PexelsMediaResult>> Function(String query, bool videos);

class PexelsBrollSheet extends StatefulWidget {
  final String apiKey;
  final String pixabayApiKey;
  final ValueChanged<PexelsMediaResult> onSelected;
  final PexelsSearch? search;
  final String initialQuery;
  final bool allowVideos;

  const PexelsBrollSheet({
    super.key,
    required this.apiKey,
    this.pixabayApiKey = '',
    required this.onSelected,
    this.search,
    this.initialQuery = '',
    this.allowVideos = true,
  });

  @override
  State<PexelsBrollSheet> createState() => _PexelsBrollSheetState();
}

class _PexelsBrollSheetState extends State<PexelsBrollSheet> {
  late final TextEditingController _query;
  final StockMediaService _stock = StockMediaService();
  List<PexelsMediaResult> _results = const [];
  bool _loading = false;
  bool _videos = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _query = TextEditingController(text: widget.initialQuery);
    if (widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runSearch());
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final query = _query.text.trim();
    if (query.isEmpty || _loading) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = widget.search != null
          ? await widget.search!(query, _videos)
          : await _stock.searchMedia(
              pexelsKey: widget.apiKey,
              pixabayKey: widget.pixabayApiKey,
              query: query,
              type: _videos ? PexelsMediaType.video : PexelsMediaType.photo,
              perPage: 24,
            );
      if (!mounted) return;
      setState(() {
        _results = results;
        if (results.isEmpty) _error = 'Tidak ada hasil.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.86,
        child: Column(
          children: [
            const SizedBox(height: 8),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _query,
                      autofocus: widget.initialQuery.isEmpty,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _runSearch(),
                      decoration: const InputDecoration(
                        hintText: 'Cari B-roll (Pexels / Pixabay)',
                        prefixIcon: Icon(Icons.search_rounded),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _loading ? null : _runSearch,
                    icon: const Icon(Icons.arrow_forward_rounded),
                  ),
                ],
              ),
            ),
            if (widget.allowVideos)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      icon: Icon(Icons.image_outlined),
                      label: Text('Foto'),
                    ),
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.videocam_outlined),
                      label: Text('Video'),
                    ),
                  ],
                  selected: {_videos},
                  onSelectionChanged: (value) {
                    setState(() => _videos = value.first);
                    if (_query.text.trim().isNotEmpty) _runSearch();
                  },
                  showSelectedIcon: false,
                ),
              ),
            const SizedBox(height: 8),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _error!,
                  style: const TextStyle(color: AppTheme.danger),
                  textAlign: TextAlign.center,
                ),
              ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 6,
                  mainAxisSpacing: 6,
                  childAspectRatio: 0.72,
                ),
                itemCount: _results.length,
                itemBuilder: (context, index) {
                  final result = _results[index];
                  return _ResultTile(
                    result: result,
                    onTap: () => widget.onSelected(result),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultTile extends StatelessWidget {
  final PexelsMediaResult result;
  final VoidCallback onTap;

  const _ResultTile({required this.result, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${result.isVideo ? 'Video' : 'Foto'} oleh ${result.author}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: AppTheme.surfaceRaised,
                child: Image.network(
                  result.previewUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.broken_image_outlined),
                ),
              ),
              Positioned(
                left: 5,
                right: 5,
                bottom: 5,
                child: Text(
                  result.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    shadows: [Shadow(blurRadius: 4, color: Colors.black)],
                  ),
                ),
              ),
              if (result.isVideo)
                const Center(
                  child: CircleAvatar(
                    radius: 15,
                    backgroundColor: Colors.black54,
                    child: Icon(Icons.play_arrow_rounded, size: 20),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
