import '../models/auto_focus_result.dart';

const kTitleOffsetTopSafe = -0.72;
const kTitleOffsetMidSafe = 0.08;

/// Adaptive title Y: menjauh dari pusat wajah. Fallback top safe.
double adaptiveTitleOffsetY({
  double? faceCenterY,
  List<AutoFocusTrackPoint>? track,
}) {
  var cy = faceCenterY;
  if ((cy == null || !cy.isFinite) && track != null && track.isNotEmpty) {
    final sample = track.take(8).toList();
    final avg =
        sample.map((p) => p.offsetY).fold<double>(0, (a, b) => a + b) /
        sample.length;
    cy = (0.5 - avg * 0.35).clamp(0.0, 1.0);
  }
  if (cy == null || !cy.isFinite) return kTitleOffsetTopSafe;
  return cy < 0.42 ? kTitleOffsetMidSafe : kTitleOffsetTopSafe;
}
