/// Port of desktop `src/lib/clip-virality.ts`.
library;

import 'package:flutter/material.dart';

import '../models/clip_models.dart';

typedef ViralityLabel = String;

const String kViralHot = 'Viral Hot';
const String kHookKuat = 'Hook Kuat';
const String kRetentionTinggi = 'Retention Tinggi';
const String kShareable = 'Shareable';
const String kKomentarMagnet = 'Komentar Magnet';
const String kSolid = 'Solid';
const String kPerluEdit = 'Perlu Edit';

@immutable
class ClipViralityScores {
  final int hookScore;
  final int retentionScore;
  final int shareScore;
  final int commentScore;
  final String viralityLabel;
  final String viralityReason;
  final int score;

  const ClipViralityScores({
    required this.hookScore,
    required this.retentionScore,
    required this.shareScore,
    required this.commentScore,
    required this.viralityLabel,
    required this.viralityReason,
    required this.score,
  });
}

int _clampScore(num n) => mathMinMax(n.round(), 1, 100);

int mathMinMax(int n, int lo, int hi) {
  if (n < lo) return lo;
  if (n > hi) return hi;
  return n;
}

String pickViralityLabel(int hook, int retention, int share, int comment) {
  final composite = hook * 0.35 + retention * 0.3 + share * 0.2 + comment * 0.15;
  if (composite >= 88 && hook >= 85) return kViralHot;
  if (hook >= 82) return kHookKuat;
  if (retention >= 82) return kRetentionTinggi;
  if (share >= 80) return kShareable;
  if (comment >= 78) return kKomentarMagnet;
  if (composite >= 62) return kSolid;
  return kPerluEdit;
}

String buildViralityReason(
  String label,
  int hook,
  int retention,
  int share,
  int comment,
) {
  final parts = <String>[];
  if (hook >= 80) parts.add('pembuka kuat');
  if (retention >= 78) parts.add('payoff utuh');
  if (share >= 75) parts.add('mudah dibagikan');
  if (comment >= 72) parts.add('memicu diskusi');
  if (parts.isEmpty) {
    return label == kPerluEdit
        ? 'Hook atau konteks masih lemah — pertimbangkan edit manual.'
        : 'Skor seimbang; cocok untuk short-form dengan sedikit polesan.';
  }
  return '$label: ${parts.join(', ')}.';
}

int compositeViralityScore(int hook, int retention, int share, int comment) {
  return _clampScore(hook * 0.35 + retention * 0.3 + share * 0.2 + comment * 0.15);
}

ClipViralityScores enrichClipVirality({
  double? score,
  double? hookScore,
  double? retentionScore,
  double? shareScore,
  double? commentScore,
  String? viralityLabel,
  String? viralityReason,
  bool incomplete = false,
}) {
  final base = _clampScore(score ?? 50);
  var hook = _clampScore(hookScore ?? base);
  var retention = _clampScore(retentionScore ?? mathMinMax(base - 4, 40, 100));
  var share = _clampScore(shareScore ?? mathMinMax(base - 8, 35, 100));
  final comment = _clampScore(commentScore ?? mathMinMax(base - 10, 30, 100));

  if (incomplete) {
    retention = _clampScore(retention > 58 ? 58 : retention);
    share = _clampScore(share - 8 < 40 ? 40 : share - 8);
    if (hook > 90) hook = 84;
  }

  final label = incomplete
      ? pickViralityLabel(hook, retention, share, comment)
      : ((viralityLabel != null && viralityLabel.trim().isNotEmpty)
            ? viralityLabel.trim()
            : pickViralityLabel(hook, retention, share, comment));
  final reason = incomplete
      ? 'Pembahasan mungkin belum selesai di akhir clip — pertimbangkan preset Utuh atau panjangkan manual.'
      : ((viralityReason != null && viralityReason.trim().isNotEmpty)
            ? viralityReason.trim().substring(0, viralityReason.trim().length.clamp(0, 220))
            : buildViralityReason(label, hook, retention, share, comment));
  return ClipViralityScores(
    hookScore: hook,
    retentionScore: retention,
    shareScore: share,
    commentScore: comment,
    viralityLabel: label,
    viralityReason: reason,
    score: compositeViralityScore(hook, retention, share, comment),
  );
}

ClipSegment enrichSegmentVirality(
  ClipSegment seg, {
  bool incomplete = false,
}) {
  final enriched = enrichClipVirality(
    score: seg.hookScore,
    incomplete: incomplete,
  );
  return seg.copyWith(
    hookScore: enriched.score.toDouble(),
    viralityLabel: enriched.viralityLabel,
    viralityReason: enriched.viralityReason,
  );
}

Color viralityLabelColor(String label) {
  switch (label) {
    case kViralHot:
      return const Color(0xFF00D4B8);
    case kHookKuat:
    case kRetentionTinggi:
      return const Color(0xFFFBBF24);
    case kShareable:
    case kKomentarMagnet:
      return const Color(0xFFC4B5FD);
    case kSolid:
      return const Color(0xFF9CA0B0);
    default:
      return const Color(0xFFFB7185);
  }
}

Color viralityLabelBg(String label) {
  switch (label) {
    case kViralHot:
      return const Color(0x2E00D4B8);
    case kHookKuat:
    case kRetentionTinggi:
      return const Color(0x24FBBF24);
    case kShareable:
    case kKomentarMagnet:
      return const Color(0x24A78BFA);
    case kSolid:
      return const Color(0x14FFFFFF);
    default:
      return const Color(0x1FF43F5E);
  }
}
