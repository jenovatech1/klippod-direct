import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/clips/clip_segment_row.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/utils/manual_ranges_parser.dart';

class ManualClipsSection extends StatefulWidget {
  final ClipFormState state;
  final ClipFormNotifier notifier;
  final TextEditingController? input;

  const ManualClipsSection({
    super.key,
    required this.state,
    required this.notifier,
    this.input,
  });

  @override
  State<ManualClipsSection> createState() => ManualClipsSectionState();
}

class ManualClipsSectionState extends State<ManualClipsSection> {
  static String sampleRangesFor(Duration? duration) {
    final dur = duration ?? Duration.zero;
    if (dur <= Duration.zero || dur.inSeconds >= 240) {
      return '0:01:00 - 0:02:00\n0:02:00 - 0:03:00\n0:03:00 - 0:04:00';
    }
    // Video pendek: sample yang muat di durasi.
    final end1 = Duration(seconds: math.min(30, dur.inSeconds));
    final start2 = Duration(seconds: math.min(end1.inSeconds, dur.inSeconds));
    final end2 = Duration(
      seconds: math.min(start2.inSeconds + 20, dur.inSeconds),
    );
    if (end2 <= start2) {
      return '0:00:00 - ${_fmtSample(end1)}';
    }
    return '0:00:00 - ${_fmtSample(end1)}\n'
        '${_fmtSample(start2)} - ${_fmtSample(end2)}';
  }

  static String _fmtSample(Duration value) {
    final h = value.inHours;
    final m = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  late final TextEditingController _controller;
  List<ManualRangeParseIssue> _issues = const [];

  @override
  void initState() {
    super.initState();
    final initialText = formatSegmentsForInput(widget.state.segments);
    _controller = widget.input ?? TextEditingController(
      text: initialText.isEmpty
          ? sampleRangesFor(widget.state.sourceInfo?.duration)
          : initialText,
    );
  }

  @override
  void didUpdateWidget(covariant ManualClipsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.input != null) return;
    final nextText = formatSegmentsForInput(widget.state.segments);
    // Jangan timpa sample/user text dengan "" saat segments masih kosong.
    if (nextText.isEmpty) return;
    if (nextText != _controller.text) {
      _controller.text = nextText;
    }
  }

  @override
  void dispose() {
    if (widget.input == null) _controller.dispose();
    super.dispose();
  }

  /// Parse teks range → segment. Return false jika ada error validasi.
  bool applyFromInput({bool showSnack = false}) {
    final result = parseManualRanges(
      _controller.text,
      videoDuration: widget.state.sourceInfo?.duration,
    );
    setState(() => _issues = result.issues);
    if (!result.isValid) return false;
    widget.notifier.replaceSegments(result.segments);
    FocusScope.of(context).unfocus();
    if (showSnack) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${result.segments.length} clip siap dipakai.')),
      );
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final duration = widget.state.sourceInfo?.duration;
    final ready = widget.input == null
        ? widget.state.segments.where((segment) => segment.start != null && segment.end != null).length
        : parseManualRanges(_controller.text, videoDuration: duration).segments.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: KlippodUi.surfaceDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Masukkan range clip sekali jalan',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$ready siap',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.accentStrong,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Satu baris untuk satu clip. Format yang disarankan: `1:24:30 - 1:24:55`.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (duration != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Durasi video: ${_formatDuration(duration)}. Spasi, tanda `-`, dan format `m:s` atau `h:m:s` tetap diterima.',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: Colors.white70),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _controller,
                keyboardType: TextInputType.multiline,
                maxLines: 8,
                minLines: 6,
                decoration: InputDecoration(
                  hintText: sampleRangesFor(duration),
                  alignLabelWithHint: true,
                  filled: true,
                  fillColor: Colors.black.withValues(alpha: 0.18),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                onChanged: (_) {
                  if (widget.input != null || _issues.isNotEmpty) {
                    setState(() => _issues = const []);
                  }
                },
              ),
            ],
          ),
        ),
        if (_issues.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.danger.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: AppTheme.danger.withValues(alpha: 0.28),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _issues
                  .map(
                    (issue) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'Baris ${issue.lineNumber}: ${issue.message}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: AppTheme.danger),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
        if (layoutModeUsesSecondaryVideo(widget.state.gamerLayout.mode) &&
            widget.state.secondaryLocalPath != null &&
            widget.state.segments.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Sinkronisasi Video 2 per clip',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Text(
            widget.state.gamerLayout.mode == LayoutMode.columnSplit
                ? 'Untuk Kolom Duet, tiap clip bisa mulai dari timestamp video kanan yang berbeda. Durasi kolom kanan mengikuti clip utama.'
                : 'Untuk dual split, tiap clip bisa mulai dari timestamp video 2 yang berbeda. Durasi panel bawah akan mengikuti durasi clip utama.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Column(
            children: widget.state.segments
                .map(
                  (segment) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ClipSegmentRow(
                      segment: segment,
                      showCaption: false,
                      showPrimaryTiming: false,
                      showSecondaryStart: true,
                      secondaryRole:
                          widget.state.gamerLayout.mode ==
                              LayoutMode.columnSplit
                          ? 'kolom kanan'
                          : 'panel bawah',
                      onChanged: (start, end, caption, {secondaryStart}) {
                        widget.notifier.updateSegment(
                          segment.index,
                          secondaryStart: secondaryStart,
                        );
                      },
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ],
    );
  }

  String _formatDuration(Duration value) {
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }
}
