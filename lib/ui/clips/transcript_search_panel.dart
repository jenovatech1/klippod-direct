import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/ui/clips/clip_segment_row.dart';

/// Mode "Cari kata": cari di transkrip Whisper yang sudah ada (lokal, tanpa AI).
class TranscriptSearchPanel extends StatefulWidget {
  final ClipFormState state;
  final ClipFormNotifier notifier;
  final VoidCallback? onApplied;

  const TranscriptSearchPanel({
    super.key,
    required this.state,
    required this.notifier,
    this.onApplied,
  });

  @override
  State<TranscriptSearchPanel> createState() => _TranscriptSearchPanelState();
}

class _TranscriptSearchPanelState extends State<TranscriptSearchPanel> {
  final _controller = TextEditingController();
  String? _message;
  bool _messageIsError = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _search() {
    FocusScope.of(context).unfocus();
    final err = widget.notifier.applyTranscriptSearch(_controller.text);
    setState(() {
      _message = err ?? 'Momen ditemukan · atur range lalu render.';
      _messageIsError = err != null;
    });
    if (err == null) widget.onApplied?.call();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final notifier = widget.notifier;
    final hasTranscript =
        state.processWindowTranscript != null &&
        state.processWindowTranscript!.cues.isNotEmpty;
    final results = state.mode == ClipMode.search
        ? state.segments.where((s) => s.start != null && s.end != null).toList()
        : const <ClipSegment>[];
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Cari momen dari transkrip Whisper (bukan AI clipping). '
          'Hasil ~1 menit di sekitar kata/kalimat.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: const InputDecoration(
                  labelText: 'Kata / kalimat',
                  hintText: 'Contoh: "karaoke" atau "harga rumah"',
                  isDense: true,
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _search, child: const Text('Cari')),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          hasTranscript
              ? 'Transkrip sudah ada — cari instan.'
              : 'Belum ada transkrip. Jalankan transkripsi (Whisper) dulu '
                    'lewat tab Klip AI / "Buat klip dalam 1 klik".',
          style: theme.textTheme.bodySmall?.copyWith(
            color: hasTranscript ? null : Colors.amberAccent,
          ),
        ),
        if (_message != null) ...[
          const SizedBox(height: 8),
          Text(
            _message!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: _messageIsError ? Colors.redAccent : Colors.tealAccent,
            ),
          ),
        ],
        if (results.isNotEmpty) ...[
          const SizedBox(height: 12),
          ...results.map(
            (seg) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ClipSegmentRow(
                segment: seg,
                showCaption: false,
                showSecondaryStart:
                    layoutModeUsesSecondaryVideo(state.gamerLayout.mode) &&
                    state.secondaryLocalPath != null,
                secondaryRole: state.gamerLayout.mode == LayoutMode.columnSplit
                    ? 'kolom kanan'
                    : 'panel bawah',
                onChanged: (start, end, caption, {secondaryStart}) =>
                    notifier.updateSegment(
                      seg.index,
                      start: start,
                      end: end,
                      secondaryStart: secondaryStart,
                      caption: caption,
                    ),
                onRemove: state.segments.length > 1
                    ? () => notifier.removeSegment(seg.index)
                    : null,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
