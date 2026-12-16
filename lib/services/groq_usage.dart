/// Port of desktop `src/lib/groq-usage.ts` + `groq-quota-display.ts`.
library;

import 'package:flutter/foundation.dart';

const int docAudioSecHour = 7200;
const int docAudioSecDay = 28800;

@immutable
class GroqUsageInfo {
  final String? model;
  final int? limitTokens;
  final int? remainingTokens;
  final int? usedTokens;
  final int? limitRequests;
  final int? remainingRequests;
  final double? resetTokensInSeconds;
  final double? resetRequestsInSeconds;
  final double? retryAfterSeconds;
  final int? limitAudioSecondsHour;
  final int? remainingAudioSecondsHour;
  final int? usedAudioSecondsHour;
  final double? resetAudioHourInSeconds;
  final int? limitAudioSecondsDay;
  final int? remainingAudioSecondsDay;
  final int? usedAudioSecondsDay;
  final double? resetAudioDayInSeconds;

  const GroqUsageInfo({
    this.model,
    this.limitTokens,
    this.remainingTokens,
    this.usedTokens,
    this.limitRequests,
    this.remainingRequests,
    this.resetTokensInSeconds,
    this.resetRequestsInSeconds,
    this.retryAfterSeconds,
    this.limitAudioSecondsHour,
    this.remainingAudioSecondsHour,
    this.usedAudioSecondsHour,
    this.resetAudioHourInSeconds,
    this.limitAudioSecondsDay,
    this.remainingAudioSecondsDay,
    this.usedAudioSecondsDay,
    this.resetAudioDayInSeconds,
  });

  bool get hasAny =>
      remainingTokens != null ||
      remainingRequests != null ||
      remainingAudioSecondsHour != null ||
      remainingAudioSecondsDay != null;

  GroqUsageInfo copyWith({
    String? model,
    int? limitTokens,
    int? remainingTokens,
    int? usedTokens,
    int? limitRequests,
    int? remainingRequests,
    double? resetTokensInSeconds,
    double? resetRequestsInSeconds,
    double? retryAfterSeconds,
    int? limitAudioSecondsHour,
    int? remainingAudioSecondsHour,
    int? usedAudioSecondsHour,
    double? resetAudioHourInSeconds,
    int? limitAudioSecondsDay,
    int? remainingAudioSecondsDay,
    int? usedAudioSecondsDay,
    double? resetAudioDayInSeconds,
  }) {
    return GroqUsageInfo(
      model: model ?? this.model,
      limitTokens: limitTokens ?? this.limitTokens,
      remainingTokens: remainingTokens ?? this.remainingTokens,
      usedTokens: usedTokens ?? this.usedTokens,
      limitRequests: limitRequests ?? this.limitRequests,
      remainingRequests: remainingRequests ?? this.remainingRequests,
      resetTokensInSeconds: resetTokensInSeconds ?? this.resetTokensInSeconds,
      resetRequestsInSeconds:
          resetRequestsInSeconds ?? this.resetRequestsInSeconds,
      retryAfterSeconds: retryAfterSeconds ?? this.retryAfterSeconds,
      limitAudioSecondsHour:
          limitAudioSecondsHour ?? this.limitAudioSecondsHour,
      remainingAudioSecondsHour:
          remainingAudioSecondsHour ?? this.remainingAudioSecondsHour,
      usedAudioSecondsHour: usedAudioSecondsHour ?? this.usedAudioSecondsHour,
      resetAudioHourInSeconds:
          resetAudioHourInSeconds ?? this.resetAudioHourInSeconds,
      limitAudioSecondsDay: limitAudioSecondsDay ?? this.limitAudioSecondsDay,
      remainingAudioSecondsDay:
          remainingAudioSecondsDay ?? this.remainingAudioSecondsDay,
      usedAudioSecondsDay: usedAudioSecondsDay ?? this.usedAudioSecondsDay,
      resetAudioDayInSeconds:
          resetAudioDayInSeconds ?? this.resetAudioDayInSeconds,
    );
  }
}

GroqUsageInfo? mergeGroqUsage(GroqUsageInfo? base, GroqUsageInfo? next) {
  if (base == null) return next;
  if (next == null) return base;
  return GroqUsageInfo(
    model: next.model ?? base.model,
    limitTokens: next.limitTokens ?? base.limitTokens,
    remainingTokens: next.remainingTokens ?? base.remainingTokens,
    usedTokens: next.usedTokens ?? base.usedTokens,
    limitRequests: next.limitRequests ?? base.limitRequests,
    remainingRequests: next.remainingRequests ?? base.remainingRequests,
    resetTokensInSeconds: next.resetTokensInSeconds ?? base.resetTokensInSeconds,
    resetRequestsInSeconds:
        next.resetRequestsInSeconds ?? base.resetRequestsInSeconds,
    retryAfterSeconds: next.retryAfterSeconds ?? base.retryAfterSeconds,
    limitAudioSecondsHour:
        next.limitAudioSecondsHour ?? base.limitAudioSecondsHour,
    remainingAudioSecondsHour:
        next.remainingAudioSecondsHour ?? base.remainingAudioSecondsHour,
    usedAudioSecondsHour: next.usedAudioSecondsHour ?? base.usedAudioSecondsHour,
    resetAudioHourInSeconds:
        next.resetAudioHourInSeconds ?? base.resetAudioHourInSeconds,
    limitAudioSecondsDay: next.limitAudioSecondsDay ?? base.limitAudioSecondsDay,
    remainingAudioSecondsDay:
        next.remainingAudioSecondsDay ?? base.remainingAudioSecondsDay,
    usedAudioSecondsDay: next.usedAudioSecondsDay ?? base.usedAudioSecondsDay,
    resetAudioDayInSeconds:
        next.resetAudioDayInSeconds ?? base.resetAudioDayInSeconds,
  );
}

int? _headerInt(Map<String, String> headers, String key) {
  final raw = headers[key] ?? headers[key.toLowerCase()];
  if (raw == null) return null;
  return int.tryParse(raw.trim());
}

double? _parseResetSeconds(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final s = raw.trim().toLowerCase();
  final asNum = double.tryParse(s);
  if (asNum != null) return asNum;
  // e.g. "1m2.5s" / "2s"
  final m = RegExp(r'(?:(\d+(?:\.\d+)?)m)?(?:(\d+(?:\.\d+)?)s)?').firstMatch(s);
  if (m == null) return null;
  final mins = double.tryParse(m.group(1) ?? '') ?? 0;
  final secs = double.tryParse(m.group(2) ?? '') ?? 0;
  final total = mins * 60 + secs;
  return total > 0 ? total : null;
}

/// Parse Groq `x-ratelimit-*` response headers.
GroqUsageInfo? extractGroqUsage(Map<String, String> headers, {String? model}) {
  String? h(String key) => headers[key] ?? headers[key.toLowerCase()];

  final remainingTokens = _headerInt(headers, 'x-ratelimit-remaining-tokens');
  final limitTokens = _headerInt(headers, 'x-ratelimit-limit-tokens');
  final remainingRequests = _headerInt(headers, 'x-ratelimit-remaining-requests');
  final limitRequests = _headerInt(headers, 'x-ratelimit-limit-requests');
  final remainingAudioHour =
      _headerInt(headers, 'x-ratelimit-remaining-audio-seconds') ??
          _headerInt(headers, 'x-ratelimit-remaining-tokens-audio');
  final limitAudioHour =
      _headerInt(headers, 'x-ratelimit-limit-audio-seconds') ??
          _headerInt(headers, 'x-ratelimit-limit-tokens-audio');
  final remainingAudioDay =
      _headerInt(headers, 'x-ratelimit-remaining-audio-seconds-day') ??
          _headerInt(headers, 'x-ratelimit-remaining-tokens-audio-day');
  final limitAudioDay =
      _headerInt(headers, 'x-ratelimit-limit-audio-seconds-day') ??
          _headerInt(headers, 'x-ratelimit-limit-tokens-audio-day');

  final info = GroqUsageInfo(
    model: model,
    limitTokens: limitTokens,
    remainingTokens: remainingTokens,
    usedTokens: (limitTokens != null && remainingTokens != null)
        ? (limitTokens - remainingTokens)
        : null,
    limitRequests: limitRequests,
    remainingRequests: remainingRequests,
    resetTokensInSeconds: _parseResetSeconds(h('x-ratelimit-reset-tokens')),
    resetRequestsInSeconds: _parseResetSeconds(h('x-ratelimit-reset-requests')),
    retryAfterSeconds: _parseResetSeconds(h('retry-after')),
    limitAudioSecondsHour: limitAudioHour,
    remainingAudioSecondsHour: remainingAudioHour,
    usedAudioSecondsHour: (limitAudioHour != null && remainingAudioHour != null)
        ? (limitAudioHour - remainingAudioHour)
        : null,
    resetAudioHourInSeconds: _parseResetSeconds(
      h('x-ratelimit-reset-audio-seconds') ?? h('x-ratelimit-reset-tokens-audio'),
    ),
    limitAudioSecondsDay: limitAudioDay,
    remainingAudioSecondsDay: remainingAudioDay,
    usedAudioSecondsDay: (limitAudioDay != null && remainingAudioDay != null)
        ? (limitAudioDay - remainingAudioDay)
        : null,
    resetAudioDayInSeconds: _parseResetSeconds(
      h('x-ratelimit-reset-audio-seconds-day') ??
          h('x-ratelimit-reset-tokens-audio-day'),
    ),
  );
  return info.hasAny ? info : null;
}

@immutable
class GroqQuotaLine {
  final String label;
  final String value;
  const GroqQuotaLine({required this.label, required this.value});
}

String _fmtDuration(num totalSec) {
  final s = totalSec.round().clamp(0, 1 << 30);
  if (s < 60) return '$s detik';
  final m = s ~/ 60;
  final r = s % 60;
  if (m < 60) return r > 0 ? '$m menit $r detik' : '$m menit';
  final h = m ~/ 60;
  final rm = m % 60;
  return rm > 0 ? '$h jam $rm menit' : '$h jam';
}

String _fmtAudioMinutes(num sec) {
  final m = (sec / 60).round();
  if (m < 90) return '$m menit';
  final h = m ~/ 60;
  final rm = m % 60;
  return rm > 0 ? '$h jam $rm menit' : '$h jam';
}

int _estimateRuns(num remainingSec, num jobSec) {
  final job = jobSec < 1 ? 1 : jobSec;
  final left = remainingSec < 0 ? 0 : remainingSec;
  return (left / job).floor().clamp(0, 1 << 30);
}

List<GroqQuotaLine> buildGroqQuotaLines(
  GroqUsageInfo? usage, {
  required int audioSecondsThisJob,
  required String phase, // whisper | chat
}) {
  final lines = <GroqQuotaLine>[];
  final jobSec = audioSecondsThisJob < 1 ? 1 : audioSecondsThisJob;

  if (phase == 'whisper') {
    lines.add(GroqQuotaLine(
      label: 'Sesi ini',
      value: '~${_fmtAudioMinutes(jobSec)} audio (1× transkrip)',
    ));

    final remH = usage?.remainingAudioSecondsHour;
    if (remH != null) {
      final limit = usage?.limitAudioSecondsHour;
      final used = usage?.usedAudioSecondsHour;
      final cap = limit ?? (used != null ? used + remH : null);
      final capLabel = cap != null
          ? '${_fmtAudioMinutes(remH)} / ${_fmtAudioMinutes(cap)}'
          : _fmtAudioMinutes(remH);
      lines.add(GroqQuotaLine(
        label: 'Audio per jam',
        value:
            '$capLabel tersisa · ~${_estimateRuns(remH, jobSec)}× seperti sesi ini',
      ));
      final resetH = usage?.resetAudioHourInSeconds;
      if (resetH != null) {
        lines.add(GroqQuotaLine(label: 'Reset per jam', value: _fmtDuration(resetH)));
      }
    } else {
      lines.add(GroqQuotaLine(
        label: 'Audio per jam (docs)',
        value:
            '~${_estimateRuns(docAudioSecHour, jobSec)}× transkrip ${_fmtAudioMinutes(jobSec)} · reset ~60 menit',
      ));
    }

    final remD = usage?.remainingAudioSecondsDay;
    if (remD != null) {
      final limit = usage?.limitAudioSecondsDay;
      final used = usage?.usedAudioSecondsDay;
      final cap = limit ?? (used != null ? used + remD : null);
      final capLabel = cap != null
          ? '${_fmtAudioMinutes(remD)} / ${_fmtAudioMinutes(cap)}'
          : _fmtAudioMinutes(remD);
      lines.add(GroqQuotaLine(
        label: 'Audio per hari',
        value:
            '$capLabel tersisa · ~${_estimateRuns(remD, jobSec)}× seperti sesi ini',
      ));
      final resetD = usage?.resetAudioDayInSeconds;
      if (resetD != null) {
        lines.add(GroqQuotaLine(label: 'Reset harian', value: _fmtDuration(resetD)));
      }
    } else {
      lines.add(GroqQuotaLine(
        label: 'Audio per hari (docs)',
        value:
            '~${_estimateRuns(docAudioSecDay, jobSec)}× transkrip ${_fmtAudioMinutes(jobSec)} · reset ~24 jam',
      ));
    }
  }

  if (phase == 'chat') {
    final remT = usage?.remainingTokens;
    final limT = usage?.limitTokens;
    if (remT != null && limT != null) {
      lines.add(GroqQuotaLine(
        label: 'Token per menit',
        value: '${remT.toString()} / ${limT.toString()} tersisa',
      ));
      final resetT = usage?.resetTokensInSeconds;
      if (resetT != null) {
        lines.add(GroqQuotaLine(label: 'Reset token', value: _fmtDuration(resetT)));
      }
    }
  }

  final remR = usage?.remainingRequests;
  final limR = usage?.limitRequests;
  if (remR != null && limR != null) {
    lines.add(GroqQuotaLine(
      label: 'Request API / hari',
      value: '${remR.toString()} / ${limR.toString()} tersisa',
    ));
    final resetR = usage?.resetRequestsInSeconds;
    if (resetR != null) {
      lines.add(GroqQuotaLine(label: 'Reset request harian', value: _fmtDuration(resetR)));
    }
  }

  return lines;
}
