import 'package:flutter/material.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/services/clip_virality.dart';

class ClipSegmentRow extends StatefulWidget {
  final ClipSegment segment;
  final void Function(
    Duration? start,
    Duration? end,
    String? caption, {
    Duration? secondaryStart,
  })
  onChanged;
  final VoidCallback? onRemove;
  final bool showCaption;
  final bool showPrimaryTiming;
  final bool showSecondaryStart;

  /// Peran Video 2 di teks bantuan. Dual split tetap "panel bawah".
  final String secondaryRole;

  const ClipSegmentRow({
    super.key,
    required this.segment,
    required this.onChanged,
    this.onRemove,
    this.showCaption = true,
    this.showPrimaryTiming = true,
    this.showSecondaryStart = false,
    this.secondaryRole = 'panel bawah',
  });

  @override
  State<ClipSegmentRow> createState() => _ClipSegmentRowState();
}

class _ClipSegmentRowState extends State<ClipSegmentRow> {
  late final TextEditingController startHourController;
  late final TextEditingController startMinController;
  late final TextEditingController startSecController;
  late final TextEditingController endHourController;
  late final TextEditingController endMinController;
  late final TextEditingController endSecController;
  late final TextEditingController secondaryHourController;
  late final TextEditingController secondaryMinController;
  late final TextEditingController secondarySecController;
  late final TextEditingController captionController;
  bool _endTouched = false;

  @override
  void initState() {
    super.initState();
    startHourController = TextEditingController();
    startMinController = TextEditingController();
    startSecController = TextEditingController();
    endHourController = TextEditingController();
    endMinController = TextEditingController();
    endSecController = TextEditingController();
    secondaryHourController = TextEditingController();
    secondaryMinController = TextEditingController();
    secondarySecController = TextEditingController();
    captionController = TextEditingController(text: widget.segment.caption);
    _syncControllersFromSegment(widget.segment, autoFillEnd: true);
  }

  @override
  void didUpdateWidget(covariant ClipSegmentRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.segment.start != widget.segment.start ||
        oldWidget.segment.end != widget.segment.end ||
        oldWidget.segment.secondaryStart != widget.segment.secondaryStart) {
      _endTouched = false;
      _syncControllersFromSegment(widget.segment, autoFillEnd: true);
    }
    if (oldWidget.segment.caption != widget.segment.caption &&
        captionController.text != widget.segment.caption) {
      captionController.text = widget.segment.caption ?? '';
    }
  }

  @override
  void dispose() {
    startHourController.dispose();
    startMinController.dispose();
    startSecController.dispose();
    endHourController.dispose();
    endMinController.dispose();
    endSecController.dispose();
    secondaryHourController.dispose();
    secondaryMinController.dispose();
    secondarySecController.dispose();
    captionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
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
                  'Klip ${widget.segment.index + 1}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppTheme.accentStrong,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (widget.segment.viralityLabel != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: viralityLabelBg(widget.segment.viralityLabel!),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    widget.segment.viralityLabel!,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: viralityLabelColor(widget.segment.viralityLabel!),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              if (widget.onRemove != null)
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: widget.onRemove,
                  tooltip: 'Hapus klip',
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (widget.showPrimaryTiming) ...[
            Text(
              'Tentukan titik mulai dan selesai. Jika kolom selesai belum disentuh, aplikasi akan otomatis memberi durasi awal 10 detik.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            _buildTimeFields(
              context: context,
              label: 'Mulai',
              helper: 'Waktu awal clip',
              hourCtrl: startHourController,
              minCtrl: startMinController,
              secCtrl: startSecController,
              onChanged: (duration) {
                final currentEnd = _parseControllers(
                  endHourController,
                  endMinController,
                  endSecController,
                );
                Duration? nextEnd = currentEnd;
                if (!_endTouched && duration != null) {
                  nextEnd = duration + const Duration(seconds: 10);
                  _setControllers(
                    endHourController,
                    endMinController,
                    endSecController,
                    nextEnd,
                  );
                }
                widget.onChanged(
                  duration,
                  nextEnd,
                  widget.segment.caption,
                  secondaryStart: _parseControllers(
                    secondaryHourController,
                    secondaryMinController,
                    secondarySecController,
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            _buildTimeFields(
              context: context,
              label: 'Selesai',
              helper: 'Waktu akhir clip',
              hourCtrl: endHourController,
              minCtrl: endMinController,
              secCtrl: endSecController,
              onChanged: (duration) {
                _endTouched = true;
                widget.onChanged(
                  _parseControllers(
                    startHourController,
                    startMinController,
                    startSecController,
                  ),
                  duration,
                  widget.segment.caption,
                  secondaryStart: _parseControllers(
                    secondaryHourController,
                    secondaryMinController,
                    secondarySecController,
                  ),
                );
              },
            ),
          ],
          if (widget.showSecondaryStart) ...[
            if (widget.showPrimaryTiming) const SizedBox(height: 12),
            Text(
              'Video 2 mengikuti durasi clip utama. Yang diatur di sini hanya titik mulai untuk ${widget.secondaryRole}.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            _buildTimeFields(
              context: context,
              label: 'Mulai Video 2',
              helper: 'Waktu mulai untuk video ${widget.secondaryRole}',
              hourCtrl: secondaryHourController,
              minCtrl: secondaryMinController,
              secCtrl: secondarySecController,
              onChanged: (duration) {
                widget.onChanged(
                  _parseControllers(
                    startHourController,
                    startMinController,
                    startSecController,
                  ),
                  _parseControllers(
                    endHourController,
                    endMinController,
                    endSecController,
                  ),
                  widget.segment.caption,
                  secondaryStart: duration,
                );
              },
            ),
          ],
          if (widget.showCaption) ...[
            const SizedBox(height: 12),
            TextField(
              controller: captionController,
              decoration: const InputDecoration(
                labelText: 'Caption internal',
                hintText: 'Catatan singkat untuk clip ini',
              ),
              onChanged: (text) => widget.onChanged(
                widget.segment.start,
                widget.segment.end,
                text,
                secondaryStart: widget.segment.secondaryStart,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTimeFields({
    required BuildContext context,
    required String label,
    required String helper,
    required TextEditingController hourCtrl,
    required TextEditingController minCtrl,
    required TextEditingController secCtrl,
    required ValueChanged<Duration?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(helper, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _timeBox(
                  controller: hourCtrl,
                  label: 'Jam',
                  onChanged: (_) =>
                      onChanged(_parseControllers(hourCtrl, minCtrl, secCtrl)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _timeBox(
                  controller: minCtrl,
                  label: 'Menit',
                  onChanged: (_) =>
                      onChanged(_parseControllers(hourCtrl, minCtrl, secCtrl)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _timeBox(
                  controller: secCtrl,
                  label: 'Detik',
                  onChanged: (_) =>
                      onChanged(_parseControllers(hourCtrl, minCtrl, secCtrl)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _timeBox({
    required TextEditingController controller,
    required String label,
    required ValueChanged<String> onChanged,
  }) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      textAlign: TextAlign.center,
      decoration: InputDecoration(labelText: label),
      onChanged: onChanged,
    );
  }

  void _syncControllersFromSegment(
    ClipSegment segment, {
    bool autoFillEnd = false,
  }) {
    _setControllers(
      startHourController,
      startMinController,
      startSecController,
      segment.start,
    );
    _setControllers(
      endHourController,
      endMinController,
      endSecController,
      segment.end,
    );
    _setControllers(
      secondaryHourController,
      secondaryMinController,
      secondarySecController,
      segment.secondaryStart,
    );
    if (autoFillEnd && (segment.end == null || segment.end == Duration.zero)) {
      final start = segment.start ?? Duration.zero;
      final autoEnd = start + const Duration(seconds: 10);
      _setControllers(
        endHourController,
        endMinController,
        endSecController,
        autoEnd,
      );
    }
  }

  void _setControllers(
    TextEditingController hourCtrl,
    TextEditingController minCtrl,
    TextEditingController secCtrl,
    Duration? value,
  ) {
    final totalSec = value?.inSeconds ?? 0;
    final hours = totalSec ~/ 3600;
    final minutes = (totalSec % 3600) ~/ 60;
    final seconds = totalSec % 60;
    hourCtrl.text = hours.toString();
    minCtrl.text = minutes.toString();
    secCtrl.text = seconds.toString().padLeft(2, '0');
  }

  Duration? _parseControllers(
    TextEditingController hourCtrl,
    TextEditingController minCtrl,
    TextEditingController secCtrl,
  ) {
    final h = int.tryParse(hourCtrl.text.trim());
    final m = int.tryParse(minCtrl.text.trim());
    final s = int.tryParse(secCtrl.text.trim());
    if (h == null && m == null && s == null) return null;
    final safeH = (h ?? 0).clamp(0, 1000000);
    final safeM = (m ?? 0).clamp(0, 59);
    final safeS = (s ?? 0).clamp(0, 59);
    return Duration(hours: safeH, minutes: safeM, seconds: safeS);
  }
}
