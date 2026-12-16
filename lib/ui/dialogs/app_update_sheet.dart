import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:klippod/services/app_update_service.dart';
import 'package:klippod/theme/app_theme.dart';

enum _UpdatePhase { prompt, checking, permission, downloading, ready, error }

Future<void> showAppUpdateSheet(
  BuildContext context, {
  required AppUpdateInfo info,
  required AppUpdateService service,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => _AppUpdateSheet(info: info, service: service),
  );
}

class _AppUpdateSheet extends StatefulWidget {
  const _AppUpdateSheet({required this.info, required this.service});

  final AppUpdateInfo info;
  final AppUpdateService service;

  @override
  State<_AppUpdateSheet> createState() => _AppUpdateSheetState();
}

class _AppUpdateSheetState extends State<_AppUpdateSheet> {
  _UpdatePhase _phase = _UpdatePhase.prompt;
  String? _error;
  double _progress = 0;

  Future<void> _snooze() async {
    await widget.service.snooze(widget.info.availableVersionCode);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _startUpdate({bool requestPermission = false}) async {
    if (_phase == _UpdatePhase.checking || _phase == _UpdatePhase.downloading) {
      return;
    }
    setState(() {
      _phase = _UpdatePhase.checking;
      _error = null;
      _progress = 0;
    });
    try {
      if (requestPermission) {
        final allowed = await widget.service.requestInstallPermission();
        if (!mounted) return;
        if (!allowed) throw const AppUpdatePermissionException();
      }
      widget.service.available.value = widget.info;
      await widget.service.downloadAndInstall(
        onAllowed: () {
          if (mounted) setState(() => _phase = _UpdatePhase.downloading);
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p.clamp(0.0, 1.0));
        },
      );
      if (mounted) setState(() => _phase = _UpdatePhase.ready);
    } on AppUpdatePermissionException {
      if (mounted) setState(() => _phase = _UpdatePhase.permission);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _error = switch (e) {
          PlatformException(code: 'settings_unavailable') =>
            'Buka Pengaturan Android, cari “Instal aplikasi tidak dikenal”, lalu pilih KlipPod Direct.',
          PlatformException(code: 'install_failed') =>
            'Pemasang Android tidak bisa dibuka. Coba pasang lagi.',
          PlatformException() =>
            'Izin pemasangan tidak dapat diperiksa. Coba lagi.',
          StateError() => e.message,
          _ => 'Gagal mengunduh update. Periksa koneksi dan ruang penyimpanan.',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final version = widget.info.version;
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, 12 + bottom),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppTheme.surfaceHigh,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                switch (_phase) {
                  _UpdatePhase.ready => 'Update siap dipasang',
                  _UpdatePhase.checking => 'Memeriksa izin…',
                  _UpdatePhase.permission => 'Izinkan pemasangan',
                  _UpdatePhase.downloading => 'Mengunduh update…',
                  _UpdatePhase.error => 'Update tertunda',
                  _UpdatePhase.prompt => 'Update tersedia',
                },
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                'KlipPod Direct v$version',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              if (_phase == _UpdatePhase.prompt) ...[
                Text(
                  'Versi baru siap diunduh.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
                if (widget.info.notes.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    widget.info.notes,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => unawaited(_startUpdate()),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.accentStrong,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: const Text('Update sekarang'),
                ),
                TextButton(
                  onPressed: () => unawaited(_snooze()),
                  child: const Text('Nanti saja'),
                ),
              ] else if (_phase == _UpdatePhase.checking) ...[
                const LinearProgressIndicator(),
              ] else if (_phase == _UpdatePhase.permission) ...[
                const Text(
                  'Aktifkan “Izinkan dari sumber ini” untuk KlipPod Direct di pengaturan Android. Kembali ke sini dan update akan dilanjutkan otomatis.',
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: () =>
                      unawaited(_startUpdate(requestPermission: true)),
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('Buka pengaturan'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Batal'),
                ),
              ] else if (_phase == _UpdatePhase.downloading) ...[
                LinearProgressIndicator(
                  value: _progress > 0 ? _progress : null,
                  minHeight: 7,
                  color: AppTheme.accentStrong,
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                ),
                const SizedBox(height: 10),
                Text(
                  _progress > 0
                      ? '${(_progress * 100).round()}%'
                      : 'Menyiapkan unduhan…',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ] else if (_phase == _UpdatePhase.ready) ...[
                Text(
                  'Installer sudah dibuka. Selesaikan pemasangan di sistem Android.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => unawaited(_startUpdate()),
                  child: const Text('Pasang lagi'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Tutup'),
                ),
              ] else ...[
                Text(
                  _error ?? 'Gagal',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => unawaited(_startUpdate()),
                  child: const Text('Coba lagi'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
