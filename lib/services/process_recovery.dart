import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A local record of work that was still running when the previous process
/// stopped. The recorded phase is context, not proof of the cause of failure.
class RecoveryNotice {
  final String id;
  final String operation;
  final String phase;
  final String reason;
  final bool autofocus;
  final bool subtitles;
  final int? pid;
  final int? startedAtMillis;
  final int? updatedAtMillis;
  final int? exitTimestampMillis;
  final int? signal;

  const RecoveryNotice({
    required this.id,
    required this.operation,
    required this.phase,
    this.reason = 'unknown',
    this.autofocus = false,
    this.subtitles = false,
    this.pid,
    this.startedAtMillis,
    this.updatedAtMillis,
    this.exitTimestampMillis,
    this.signal,
  });

  factory RecoveryNotice.fromMap(Map<Object?, Object?> map) {
    String label(String key, String fallback) {
      final value = map[key];
      if (value is! String || value.trim().isEmpty) return fallback;
      final clean = value.trim();
      return clean.length > 180 ? clean.substring(0, 180) : clean;
    }

    int? number(String key) {
      final value = map[key];
      return value is num ? value.toInt() : null;
    }

    return RecoveryNotice(
      id: label('id', ''),
      operation: label('operation', 'Memproses klip'),
      phase: label('phase', 'Tahap belum tercatat'),
      reason: label('reason', 'unknown'),
      autofocus: map['autofocus'] == true,
      subtitles: map['subtitles'] == true,
      pid: number('pid'),
      startedAtMillis: number('startedAtMillis'),
      updatedAtMillis: number('updatedAtMillis'),
      exitTimestampMillis: number('exitTimestampMillis'),
      signal: number('signal'),
    );
  }

  /// These exits are deliberate system/user actions, not a crash diagnosis.
  bool get shouldShow => !const {
    'userStopped',
    'updated',
    'selfExit',
    'permissionChanged',
  }.contains(reason);

  String get explanation => switch (reason) {
    'lowMemory' =>
      'Android melaporkan aplikasi dihentikan karena memori perangkat menipis.',
    'nativeCrash' =>
      'Android mencatat gangguan pada komponen pemrosesan aplikasi.',
    'crash' => 'Android mencatat aplikasi berhenti akibat error.',
    'anr' => 'Android mencatat aplikasi tidak merespons.',
    'signal' =>
      'Android mencatat proses aplikasi dihentikan. '
          'Penyebab detailnya belum tersedia.',
    'resourceLimit' =>
      'Android menghentikan aplikasi karena melewati batas sumber daya.',
    'dependencyDied' =>
      'Android melaporkan komponen yang diperlukan aplikasi berhenti.',
    'initializationFailure' =>
      'Android melaporkan proses aplikasi gagal dimulai.',
    _ =>
      'Proses sebelumnya belum selesai. Penyebab aplikasi berhenti '
          'belum dapat dipastikan.',
  };

  String get suggestion => switch (reason) {
    'lowMemory' =>
      'Tutup aplikasi lain atau pilih kualitas Lite sebelum mencoba lagi.',
    'nativeCrash' || 'crash' || 'signal' || 'resourceLimit' =>
      'Coba ulang dengan kualitas Lite. Jika berulang, salin detail ini '
          'untuk membantu pemeriksaan.',
    'anr' =>
      'Coba proses klip yang lebih pendek. Jika berulang, salin detail ini '
          'untuk membantu pemeriksaan.',
    _ =>
      'Coba ulang prosesnya. Jika berulang, salin detail ini '
          'untuk membantu pemeriksaan.',
  };

  String get featureSummary =>
      [if (autofocus) 'Auto fokus', if (subtitles) 'Subtitle'].join(', ');

  /// No source file paths, transcript, API keys or native trace are collected.
  String get diagnosticText => [
    'Proses Klippod sebelumnya terhenti',
    explanation,
    'Proses: $operation',
    'Tahap terakhir: $phase',
    if (featureSummary.isNotEmpty) 'Fitur aktif: $featureSummary',
    'Alasan Android: $reason',
    if (exitTimestampMillis != null)
      'Waktu berhenti: ${DateTime.fromMillisecondsSinceEpoch(exitTimestampMillis!).toLocal().toIso8601String()}',
    if (signal != null) 'Sinyal: $signal',
  ].join('\n');
}

/// A lightweight local journal. Failure to write diagnostics never blocks work.
class ProcessRecovery {
  static ProcessRecovery _instance = ProcessRecovery();
  static ProcessRecovery get instance => _instance;

  @visibleForTesting
  static void resetForTesting([ProcessRecovery? service]) {
    _instance = service ?? ProcessRecovery();
  }

  static const _defaultChannel = MethodChannel(
    'com.jenovatech.klippod/recovery',
  );

  final MethodChannel _channel;
  final Duration _channelTimeout;
  final List<RecoveryOperation> _operations = [];
  Future<void> _writes = Future<void>.value();
  Future<RecoveryNotice?>? _startupNotice;
  bool _noticeDelivered = false;
  int _nextId = 0;

  ProcessRecovery({
    MethodChannel? channel,
    Duration channelTimeout = const Duration(seconds: 3),
  }) : _channel = channel ?? _defaultChannel,
       _channelTimeout = channelTimeout;

  RecoveryOperation? get _current {
    for (final operation in _operations.reversed) {
      if (!operation.background) return operation;
    }
    return _operations.isEmpty ? null : _operations.last;
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _writes.then((_) => action());
    // Native diagnostics are best effort, including on unsupported platforms.
    _writes = next.catchError((Object _) {});
    return _writes;
  }

  Future<void> _invoke(String method, Map<String, Object?> payload) async {
    try {
      await _channel
          .invokeMethod<bool>(method, payload)
          .timeout(_channelTimeout);
    } catch (_) {
      // Do not let a missing plugin, storage failure or system query alter work.
    }
  }

  Future<RecoveryNotice?> _readStartupNotice() async {
    try {
      final raw = await _channel
          .invokeMethod<dynamic>('consumeRecoveryNotice')
          .timeout(_channelTimeout);
      if (raw is! Map || raw['interrupted'] != true) return null;
      final notice = RecoveryNotice.fromMap(Map<Object?, Object?>.from(raw));
      return notice.shouldShow ? notice : null;
    } catch (_) {
      return null;
    }
  }

  Future<RecoveryNotice?> _ensureStartupRead() =>
      _startupNotice ??= _readStartupNotice();

  /// Deliver once per launch, before a new operation can overwrite an old record.
  Future<RecoveryNotice?> consumeNotice() async {
    final notice = await _ensureStartupRead();
    if (_noticeDelivered) return null;
    _noticeDelivered = true;
    return notice;
  }

  Future<RecoveryOperation> begin({
    required String operation,
    required String phase,
    bool autofocus = false,
    bool subtitles = false,
    bool background = false,
  }) async {
    final startedAt = DateTime.now().millisecondsSinceEpoch;
    final scope = RecoveryOperation._(
      this,
      id: '${DateTime.now().microsecondsSinceEpoch}_${++_nextId}',
      operation: operation,
      initialPhase: phase,
      autofocus: autofocus,
      subtitles: subtitles,
      background: background,
      startedAtMillis: startedAt,
    );
    final startupRead = _ensureStartupRead();
    _operations.add(scope);
    final becomesCurrent = identical(_current, scope);
    final payload = scope._beginPayload;
    await _enqueue(() async {
      await startupRead;
      if (becomesCurrent) await _invoke('beginOperation', payload);
    });
    return scope;
  }

  /// Only the most recently active scope receives generic pipeline updates.
  Future<void> setPhase(String phase) =>
      _current?.phase(phase) ?? Future<void>.value();

  Future<void> _setPhase(RecoveryOperation scope, String phase) {
    if (scope._finished || phase.trim().isEmpty) return Future<void>.value();
    scope._phase = phase;
    if (!identical(_current, scope)) return Future<void>.value();
    return _enqueue(
      () => _invoke('updatePhase', {'id': scope.id, 'phase': phase}),
    );
  }

  Future<void> _finish(RecoveryOperation scope) {
    if (scope._finished) return Future<void>.value();
    final wasCurrent = identical(_current, scope);
    scope._finished = true;
    _operations.remove(scope);
    if (!wasCurrent) return Future<void>.value();
    final parent = _current;
    if (parent != null) {
      final payload = parent._beginPayload;
      return _enqueue(() => _invoke('beginOperation', payload));
    }
    return _enqueue(() => _invoke('finishOperation', {'id': scope.id}));
  }
}

/// Call [finish] in finally, including handled errors and user cancellation.
class RecoveryOperation {
  final ProcessRecovery _journal;
  final String id;
  final String operation;
  final bool autofocus;
  final bool subtitles;
  final bool background;
  final int startedAtMillis;
  String _phase;
  bool _finished = false;

  RecoveryOperation._(
    this._journal, {
    required this.id,
    required this.operation,
    required String initialPhase,
    required this.autofocus,
    required this.subtitles,
    required this.background,
    required this.startedAtMillis,
  }) : _phase = initialPhase;

  Map<String, Object?> get _beginPayload => {
    'id': id,
    'operation': operation,
    'phase': _phase,
    'autofocus': autofocus,
    'subtitles': subtitles,
    'startedAtMillis': startedAtMillis,
  };

  Future<void> phase(String value) => _journal._setPhase(this, value);

  Future<void> finish() => _journal._finish(this);
}
