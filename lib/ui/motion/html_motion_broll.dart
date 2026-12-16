import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../models/broll_models.dart';
import '../../services/broll_asset_store.dart';
import '../../services/html_motion_broll_plan.dart';
import '../../services/html_motion_service.dart';
import 'html_motion_capture.dart';

/// Port `prepareHtmlMotionBrollSlots` (desktop `prepare-html-motion-broll-client.ts`).
/// On-demand: plan moments (hindari B-roll existing) → generate → silent MP4 → persist.
Future<List<BrollItem>> prepareHtmlMotionBrollItems({
  required BuildContext context,
  required String geminiKey,
  required double durationSec,
  required List<({double start, double end, String text})> segments,
  required List<({double start, double end})> existingBrollSlots,
  String aspect = 'portrait',
  int? maxSlots,
  void Function(String label)? onProgress,
}) async {
  final occupied = collectOccupiedWindows(brollSlots: existingBrollSlots);
  final autoMax = suggestHtmlMotionMaxSlots(durationSec, occupied.length);
  final moments = planHtmlMotionBrollMoments(
    durationSec: durationSec,
    segments: segments,
    occupied: occupied,
    maxSlots: maxSlots ?? autoMax,
  );
  if (moments.isEmpty) {
    throw Exception(
      'Tidak ada moment kosong untuk HTML Motion (semua penuh B-roll/pack atau clip terlalu pendek).',
    );
  }

  final service = HtmlMotionService();
  final store = BrollAssetStore();
  final out = <BrollItem>[];
  final stamp = DateTime.now().millisecondsSinceEpoch;
  for (var i = 0; i < moments.length; i++) {
    if (!context.mounted) break;
    final moment = moments[i];
    final dur = (moment.end - moment.start).clamp(4.5, 6.5).toDouble();
    onProgress?.call('HTML Motion ${i + 1}/${moments.length}: generate…');
    final topic =
        'Moment di podcast (~${moment.start.toStringAsFixed(1)}s): "${moment.spoken}". Buat visual motion yang menjelaskan ide ini tanpa narasi suara.';
    HtmlMotionResult generated;
    final startedAt = DateTime.now();
    final waitStatus = Timer.periodic(const Duration(seconds: 1), (_) {
      final seconds = DateTime.now().difference(startedAt).inSeconds;
      onProgress?.call(
        'HTML Motion ${i + 1}/${moments.length}: menunggu AI $seconds detik${seconds >= 60 ? " (respons AI atau percobaan berikutnya)" : ""}',
      );
    });
    try {
      generated = await service.generateBrollHit(
        topic: topic,
        geminiKey: geminiKey,
        aspect: aspect,
        durationSec: dur,
      );
    } catch (e) {
      debugPrint('[html-motion-broll] generate skip $e');
      continue;
    } finally {
      waitStatus.cancel();
    }
    if (!context.mounted) break;
    onProgress?.call('HTML Motion ${i + 1}/${moments.length}: export…');
    final hitDur = math.min(dur, generated.durationSec > 0 ? generated.durationSec : dur);
    try {
      final mp4 = await renderHtmlMotionSilentMp4(
        context: context,
        service: service,
        html: generated.html,
        durationSec: hitDur,
        aspect: aspect,
      );
      onProgress?.call('HTML Motion ${i + 1}/${moments.length}: simpan…');
      final id = 'html-motion-$stamp-$i';
      final stored = await store.importFile(mp4, assetId: id);
      try {
        await mp4.delete();
      } catch (_) {}
      out.add(
        BrollItem(
          id: id,
          mediaType: BrollMediaType.video,
          source: BrollSource.htmlMotion,
          localPath: stored.path,
          startSeconds: moment.start,
          endSeconds: moment.start + hitDur,
          label: generated.title.isNotEmpty ? generated.title : 'Motion ${i + 1}',
          query: moment.spoken.length > 80
              ? moment.spoken.substring(0, 80)
              : moment.spoken,
        ),
      );
    } catch (e) {
      debugPrint('[html-motion-broll] export skip $e');
      continue;
    }
  }

  if (out.isEmpty) {
    throw Exception(
      'Semua generate/export HTML Motion gagal. Coba lagi atau cek API key.',
    );
  }
  return out;
}
