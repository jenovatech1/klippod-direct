import 'dart:io';
import '../../services/direct_activity.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/social_post_service.dart';
import '../../services/social_prefs.dart';
import '../paywall/require_pro.dart';

Future<void> showSocialPostSheet(
  BuildContext context,
  WidgetRef ref, {
  required File video,
  required String initialCaption,
}) async {
  final ok = await ensureProExport(context, ref);
  if (!ok || !context.mounted) return;

  final settings = await SocialPrefs().load();
  final quota = await SocialPostService().fetchQuota(settings);
  if (!context.mounted) return;
  if (!quota.ready) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          quota.error ??
              'Hubungkan Upload-Post/Zernio dulu di Pengaturan.',
        ),
      ),
    );
    return;
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121218),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: _SocialPostSheetBody(
          video: video,
          initialCaption: initialCaption,
          settings: settings,
          quotaLabel: quota.detail,
        ),
      );
    },
  );
}

class _SocialPostSheetBody extends StatefulWidget {
  final File video;
  final String initialCaption;
  final SocialPostSettings settings;
  final String quotaLabel;

  const _SocialPostSheetBody({
    required this.video,
    required this.initialCaption,
    required this.settings,
    required this.quotaLabel,
  });

  @override
  State<_SocialPostSheetBody> createState() => _SocialPostSheetBodyState();
}

class _SocialPostSheetBodyState extends State<_SocialPostSheetBody> {
  late final TextEditingController _caption;
  var _whenNow = true;
  DateTime _scheduleLocal = DateTime.now().add(const Duration(hours: 1));
  var _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _caption = TextEditingController(text: widget.initialCaption);
    final rounded = DateTime(
      _scheduleLocal.year,
      _scheduleLocal.month,
      _scheduleLocal.day,
      _scheduleLocal.hour,
    );
    _scheduleLocal = rounded;
  }

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _pickSchedule() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _scheduleLocal,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_scheduleLocal),
    );
    if (!mounted || time == null) return;
    setState(() {
      _scheduleLocal = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  String _formatScheduled(DateTime value) {
    final local = DateTime(
      value.year,
      value.month,
      value.day,
      value.hour,
      value.minute,
    );
    final offset = local.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final abs = offset.abs();
    final oh = abs.inHours.toString().padLeft(2, '0');
    final om = (abs.inMinutes % 60).toString().padLeft(2, '0');
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$y-$m-${d}T$hh:$mm:00$sign$oh:$om';
  }

  Future<void> _submit() async {
    final caption = _caption.text.trim();
    if (caption.isEmpty) {
      setState(() => _error = 'Isi caption dulu.');
      return;
    }
    String? scheduledFor;
    if (!_whenNow) {
      if (_scheduleLocal.isBefore(
        DateTime.now().add(const Duration(seconds: 30)),
      )) {
        setState(() => _error = 'Pilih jam yang masih di depan.');
        return;
      }
      scheduledFor = _formatScheduled(_scheduleLocal);
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await SocialPostService().postVideo(
        settings: widget.settings,
        video: widget.video,
        caption: caption,
        scheduledFor: scheduledFor,
      );
      if(result.ok)DirectActivity.record(scheduledFor==null?'post':'schedule', title:widget.video.uri.pathSegments.last).ignore();
      if (!mounted) return;
      if (result.ok) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.message)),
        );
      } else {
        setState(() {
          _busy = false;
          _error = result.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Post klip',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              widget.quotaLabel,
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white54),
            ),
            const SizedBox(height: 14),
            Text('Caption', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            TextField(
              controller: _caption,
              minLines: 4,
              maxLines: 8,
              enabled: !_busy,
              decoration: const InputDecoration(
                hintText: 'Caption post…',
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    selected: _whenNow,
                    label: const Text('Post langsung'),
                    onSelected: _busy
                        ? null
                        : (_) => setState(() => _whenNow = true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    selected: !_whenNow,
                    label: const Text('Atur jam'),
                    onSelected: _busy
                        ? null
                        : (_) => setState(() => _whenNow = false),
                  ),
                ),
              ],
            ),
            if (!_whenNow) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _pickSchedule,
                icon: const Icon(Icons.schedule),
                label: Text(
                  '${_scheduleLocal.day.toString().padLeft(2, '0')}/'
                  '${_scheduleLocal.month.toString().padLeft(2, '0')}/'
                  '${_scheduleLocal.year} · '
                  '${_scheduleLocal.hour.toString().padLeft(2, '0')}:'
                  '${_scheduleLocal.minute.toString().padLeft(2, '0')}',
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: const Color(0xFFFF8A80),
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_whenNow ? 'Post sekarang' : 'Jadwalkan'),
            ),
          ],
        ),
      ),
    );
  }
}
