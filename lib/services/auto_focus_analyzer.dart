import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:path_provider/path_provider.dart';

import '../models/auto_focus_result.dart';

class AutoFocusAnalyzer {
  static const double sampleFpsNormal = 4;
  static const double sampleFpsLowRam = 2;
  static const int maxFramesNormal = 240; // turun dari 600 — mitigasi OOM/SIGSEGV
  static const int maxFramesLowRam = 90;
  static const int analysisWidthNormal = 320;
  static const int analysisWidthLowRam = 240;
  static const double multiFrameConsensusMin = 0.55;
  static const double strongSinglePersonMin = 0.80;
  /// Coverage seluruh klip tidak dipakai lagi — multi per-moment ≥5 dtk.
  // ignore: unused_element
  static const double multiCoverageMin = 0.0;
  static const double multiMomentMinSec = 5.0;

  final FaceDetector _detector;
  final bool lowRamMode;

  AutoFocusAnalyzer({FaceDetector? detector, this.lowRamMode = false})
    : _detector =
          detector ??
          FaceDetector(
            options:             FaceDetectorOptions(
              enableContours: false,
              enableLandmarks: false,
              enableClassification: false,
              enableTracking: true,
              performanceMode: FaceDetectorMode.fast,
              minFaceSize: 0.08,
            ),
          );

  double get sampleFps => lowRamMode ? sampleFpsLowRam : sampleFpsNormal;
  int get maxFrames => lowRamMode ? maxFramesLowRam : maxFramesNormal;
  int get analysisWidth =>
      lowRamMode ? analysisWidthLowRam : analysisWidthNormal;

  Future<void> close() => _detector.close();

  Future<AutoFocusResult> analyze({
    required File source,
    required double startSec,
    required double endSec,
    required int sourceWidth,
    required int sourceHeight,
  }) async {
    if (!await source.exists() || endSec <= startSec) {
      return const AutoFocusResult();
    }
    final duration = endSec - startSec;
    final frameCount = math
        .min(maxFrames, math.max(1, (duration * sampleFps).ceil()))
        .toInt();
    final width = analysisWidth;
    final analysisHeight = _even(
      math.max(2, (width * sourceHeight / sourceWidth).round()).toInt(),
    );
    final dir = await _createFrameDir();
    try {
      await _extractFrames(
        source: source,
        startSec: startSec,
        durationSec: duration,
        frameCount: frameCount,
        analysisWidth: width,
        dir: dir,
      );
      final frames = await dir
          .list()
          .where((entity) => entity is File && entity.path.endsWith('.jpg'))
          .cast<File>()
          .toList();
      frames.sort((a, b) => a.path.compareTo(b.path));

      final samples = <_FaceSample>[];
      for (var i = 0; i < frames.length; i++) {
        final faces = await _detectFrame(
          frames[i],
          width,
          analysisHeight,
        );
        samples.add(
          _FaceSample(t: i / sampleFps, faces: _dedupeFaces(faces)),
        );
      }

      final maxRawValidFaces = samples
          .map((sample) => _rawValidFaceCount(sample.faces))
          .fold<int>(0, math.max);
      final single = _buildSinglePersonTrack(
        samples,
        sourceWidth: sourceWidth,
        sourceHeight: sourceHeight,
      );
      // Multi per-moment: semua layout ≥5 dtk, tanpa butuh coverage full-klip
      // atau "bukan strong single" — scene duo pendek di klip solo tetap lolos.
      final multiLayouts = _buildMultiFaceLayouts(samples);
      final intervals = _mergeMultiIntervals(
        multiLayouts
            .map(
              (layout) =>
                  AutoFocusInterval(start: layout.start, end: layout.end),
            )
            .toList(),
      );
      final multiCoverage = _intervalCoverage(intervals, duration);
      final multiLayoutFaceCount = multiLayouts.isEmpty
          ? 0
          : multiLayouts.map((layout) => layout.faces.length).reduce(math.max);
      final faceCount = math.max(
        maxRawValidFaces,
        math.max(multiLayoutFaceCount, _dominantFaceCount(samples)),
      );

      return AutoFocusResult(
        track: _thinTrack(single.track),
        faceCount: faceCount,
        singleFocusScale: single.focusScale,
        multiFaceCoverage: multiCoverage,
        multiFaceIntervals: intervals,
        multiFaceLayouts: multiLayouts,
      );
    } finally {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<Directory> _createFrameDir() async {
    final tmp = await getTemporaryDirectory();
    return Directory(
      '${tmp.path}/klippod_af_${DateTime.now().microsecondsSinceEpoch}',
    )..createSync(recursive: true);
  }

  Future<void> _extractFrames({
    required File source,
    required double startSec,
    required double durationSec,
    required int frameCount,
    required int analysisWidth,
    required Directory dir,
  }) async {
    final pattern = '${dir.path}/frame_%04d.jpg';
    final args = <String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-ss',
      startSec.toStringAsFixed(3),
      '-t',
      durationSec.toStringAsFixed(3),
      '-i',
      source.path,
      '-vf',
      'fps=$sampleFps,scale=$analysisWidth:-2',
      '-frames:v',
      frameCount.toString(),
      '-q:v',
      '4',
      pattern,
    ];
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess()) {
      final logs = (await session.getLogs())
          .map((l) => l.getMessage())
          .join('\n');
      throw Exception('Auto Focus gagal ekstrak frame: $logs');
    }
  }

  Future<List<AutoFocusFaceBox>> _detectFrame(
    File file,
    int frameW,
    int frameH,
  ) async {
    try {
      final faces = await _detector.processImage(
        InputImage.fromFilePath(file.path),
      );
      return faces
          .map((face) {
            final box = face.boundingBox;
            final cx = ((box.left + box.right) / 2 / frameW)
                .clamp(0.0, 1.0)
                .toDouble();
            final cy = ((box.top + box.bottom) / 2 / frameH)
                .clamp(0.0, 1.0)
                .toDouble();
            final w = (box.width / frameW).clamp(0.0, 1.0).toDouble();
            final h = (box.height / frameH).clamp(0.0, 1.0).toDouble();
            return AutoFocusFaceBox(
              cx: cx,
              cy: cy,
              w: w,
              h: h,
              score: 1.0,
              trackingId: face.trackingId ?? -1,
            );
          })
          .where((face) => face.area >= 0.0008)
          .toList();
    } catch (_) {
      // Native ML Kit kadang throw / crash path — jangan gagalkan seluruh render.
      return const [];
    }
  }

  _TrackBuildResult _buildSinglePersonTrack(
    List<_FaceSample> samples, {
    required int sourceWidth,
    required int sourceHeight,
  }) {
    final coverZoom = _coverZoom(
      srcW: sourceWidth,
      srcH: sourceHeight,
      dstW: 9,
      dstH: 16,
    );
    AutoFocusFaceBox? previousFace;
    final pickedFaces = <AutoFocusFaceBox?>[];
    final visibleFaces = <AutoFocusFaceBox>[];
    for (final sample in samples) {
      final face = _pickMainFace(sample.faces, previousFace);
      pickedFaces.add(face);
      if (face != null) {
        previousFace = face;
        visibleFaces.add(face);
      } else {
        previousFace = null;
      }
    }

    final focusScale = _singleFocusScale(visibleFaces, coverZoom);
    final effectiveZoom = coverZoom * focusScale;
    final halfWindowX = (0.5 / effectiveZoom).clamp(0.1, 0.5);
    final movableHalfRange = math.max(0.001, 0.5 - halfWindowX);
    const maxAbsX = 0.88;
    const maxAbsY = 0.40;
    const holdSeconds = 1.4;

    AutoFocusTrackPoint? previousPoint;
    AutoFocusTrackPoint? lastVisiblePoint;
    final track = <AutoFocusTrackPoint>[];

    for (var i = 0; i < samples.length; i++) {
      final sample = samples[i];
      final face = pickedFaces[i];
      AutoFocusTrackPoint target;
      if (face != null) {
        final rawX = ((face.cx - 0.5) / movableHalfRange)
            .clamp(-maxAbsX, maxAbsX)
            .toDouble();
        final rawY = ((face.cy - 0.45) / 0.35)
            .clamp(-maxAbsY, maxAbsY)
            .toDouble();
        target = AutoFocusTrackPoint(t: sample.t, offsetX: rawX, offsetY: rawY);
        lastVisiblePoint = target;
      } else if (lastVisiblePoint != null &&
          sample.t - lastVisiblePoint.t <= holdSeconds) {
        target = AutoFocusTrackPoint(
          t: sample.t,
          offsetX: lastVisiblePoint.offsetX,
          offsetY: lastVisiblePoint.offsetY,
        );
      } else {
        target = AutoFocusTrackPoint(t: sample.t, offsetX: 0, offsetY: 0);
        previousFace = null;
      }

      final smoothed = previousPoint == null
          ? target
          : _smoothPoint(previousPoint, target);
      track.add(smoothed);
      previousPoint = smoothed;
    }
    return _TrackBuildResult(track: track, focusScale: focusScale);
  }

  double _singleFocusScale(List<AutoFocusFaceBox> faces, double coverZoom) {
    if (faces.isEmpty) return 1.0;
    final widths = faces.map((face) => face.w).where((w) => w > 0).toList()
      ..sort();
    if (widths.isEmpty) return 1.0;
    final medianW = widths[widths.length ~/ 2];
    final visibleWindowW = 1.0 / coverZoom;
    final desiredFaceWidthInOutput = 0.32;
    return (desiredFaceWidthInOutput * visibleWindowW / medianW)
        .clamp(1.0, 1.22)
        .toDouble();
  }

  AutoFocusFaceBox? _pickMainFace(
    List<AutoFocusFaceBox> faces,
    AutoFocusFaceBox? previous,
  ) {
    if (faces.isEmpty) return null;
    AutoFocusFaceBox? best;
    var bestScore = double.negativeInfinity;
    for (final face in faces) {
      final continuity = previous == null
          ? 0.0
          : (1.0 - _distance(face.cx, face.cy, previous.cx, previous.cy)).clamp(
              0.0,
              1.0,
            );
      final centerBonus =
          1.0 - _distance(face.cx, face.cy, 0.5, 0.5).clamp(0.0, 1.0);
      final edgePenalty =
          face.cx < 0.08 || face.cx > 0.92 || face.cy < 0.06 || face.cy > 0.94
          ? 0.35
          : 0.0;
      final score =
          face.area * 7.0 +
          face.score * 0.8 +
          continuity * 1.3 +
          centerBonus * 0.35 -
          edgePenalty;
      if (score > bestScore) {
        bestScore = score;
        best = face;
      }
    }
    return best;
  }

  AutoFocusTrackPoint _smoothPoint(
    AutoFocusTrackPoint previous,
    AutoFocusTrackPoint target,
  ) {
    final dx = target.offsetX - previous.offsetX;
    final dy = target.offsetY - previous.offsetY;
    final move = math.sqrt(dx * dx + dy * dy);
    if (move < 0.018) {
      return AutoFocusTrackPoint(
        t: target.t,
        offsetX: previous.offsetX,
        offsetY: previous.offsetY,
      );
    }
    final follow = move >= 0.12
        ? 0.68
        : move >= 0.05
        ? 0.50
        : 0.22;
    return AutoFocusTrackPoint(
      t: target.t,
      offsetX: previous.offsetX + dx * follow,
      offsetY: previous.offsetY + dy * follow,
    );
  }

  List<AutoFocusMultiFaceLayout> _buildMultiFaceLayouts(
    List<_FaceSample> samples,
  ) {
    final raw = <AutoFocusMultiFaceLayout>[];
    for (final sample in samples) {
      final valid = _validMultiFaces(sample.faces);
      if (valid.length < 2 || valid.length > 4) continue;
      raw.add(
        AutoFocusMultiFaceLayout(
          start: sample.t,
          end: sample.t + (1 / sampleFps),
          faces: valid,
        ),
      );
    }
    if (raw.isEmpty) return const [];

    final merged = <AutoFocusMultiFaceLayout>[];
    var currentStart = raw.first.start;
    var currentEnd = raw.first.end;
    final bucket = <AutoFocusMultiFaceLayout>[raw.first];
    for (final layout in raw.skip(1)) {
      if (layout.start - currentEnd < 0.8) {
        currentEnd = layout.end;
        bucket.add(layout);
      } else {
        merged.add(_finalizeMergedLayout(currentStart, currentEnd, bucket));
        currentStart = layout.start;
        currentEnd = layout.end;
        bucket
          ..clear()
          ..add(layout);
      }
    }
    merged.add(_finalizeMergedLayout(currentStart, currentEnd, bucket));

    return merged
        .where(
          (layout) =>
              layout.end - layout.start >= multiMomentMinSec &&
              layout.faces.length >= 2,
        )
        .toList();
  }

  AutoFocusMultiFaceLayout _finalizeMergedLayout(
    double start,
    double end,
    List<AutoFocusMultiFaceLayout> bucket,
  ) {
    if (bucket.isEmpty) {
      return AutoFocusMultiFaceLayout(start: start, end: end, faces: const []);
    }
    final faces = _identityAverageFaces(bucket);
    return AutoFocusMultiFaceLayout(start: start, end: end, faces: faces);
  }

  /// Gabung wajah antar-frame pakai trackingId / posisi, buang foto/boneka statis.
  List<AutoFocusFaceBox> _identityAverageFaces(
    List<AutoFocusMultiFaceLayout> bucket,
  ) {
    final tracks = <_FaceIdTrack>[];
    var nextId = 100000;
    for (final layout in bucket) {
      final assigned = <int>{};
      final faces = [...layout.faces]..sort((a, b) => b.area.compareTo(a.area));
      for (final face in faces) {
        _FaceIdTrack? best;
        var bestDist = 0.18;
        for (final track in tracks) {
          if (assigned.contains(track.id)) continue;
          if (face.trackingId >= 0 && face.trackingId == track.id) {
            best = track;
            bestDist = 0;
            break;
          }
          final d = _distance(face.cx, face.cy, track.last.cx, track.last.cy);
          if (d < bestDist) {
            bestDist = d;
            best = track;
          }
        }
        if (best != null) {
          best.boxes.add(face);
          assigned.add(best.id);
        } else {
          final id = face.trackingId >= 0 ? face.trackingId : nextId++;
          tracks.add(_FaceIdTrack(id: id, boxes: [face]));
        }
      }
    }

    final minHits = math.max(3, (bucket.length * 0.45).ceil());
    var live = tracks.where((t) => t.boxes.length >= minHits).toList();
    if (live.length < 2) return const [];

    final motions = live.map((t) => t.motion).toList();
    final maxMotion = motions.reduce(math.max);
    live = live.where((t) {
      // Foto/poster/boneka hampir tidak bergerak; orang ngomong biasanya goyang.
      if (maxMotion >= 0.018 && t.motion < maxMotion * 0.22 && t.motion < 0.012) {
        return false;
      }
      return true;
    }).toList();
    if (live.length < 2) return const [];

    final maxArea = live.map((t) => t.mean.area).reduce(math.max);
    live = live.where((t) => t.mean.area >= maxArea * 0.42).toList();
    if (live.length < 2) return const [];

    live.sort((a, b) {
      final sa = a.boxes.length * a.mean.area;
      final sb = b.boxes.length * b.mean.area;
      return sb.compareTo(sa);
    });
    final picked = live.take(4).map((t) => t.mean).toList();
    if (picked.length < 2 || !_looksLikeHumanGroup(picked)) return const [];
    picked.sort((a, b) => a.cx.compareTo(b.cx));
    return picked;
  }

  // ignore: unused_element
  bool _hasStrongSinglePerson(List<_FaceSample> samples) {
    if (samples.isEmpty) return false;
    var singleFrames = 0;
    for (final sample in samples) {
      if (_validMultiFaces(sample.faces).length >= 2) continue;
      if (_pickMainFace(sample.faces, null) != null) singleFrames++;
    }
    return singleFrames / samples.length >= strongSinglePersonMin;
  }

  /// Jumlah wajah multi yang konsisten (2–4) di ≥55% frame; null jika tidak lolos.
  // ignore: unused_element
  int? _evaluateMultiConsensus(List<_FaceSample> samples) {
    if (samples.isEmpty) return null;
    final counts = <int, int>{};
    for (final sample in samples) {
      final valid = _validMultiFaces(sample.faces);
      if (valid.length < 2 || valid.length > 4) continue;
      counts[valid.length] = (counts[valid.length] ?? 0) + 1;
    }
    if (counts.isEmpty) return null;

    var dominantCount = 2;
    var dominantFrames = 0;
    for (final entry in counts.entries) {
      if (entry.value > dominantFrames) {
        dominantFrames = entry.value;
        dominantCount = entry.key;
      }
    }
    if (dominantFrames / samples.length < multiFrameConsensusMin) {
      return null;
    }
    return dominantCount;
  }

  List<AutoFocusFaceBox> _dedupeFaces(List<AutoFocusFaceBox> faces) {
    if (faces.length < 2) return faces;
    final sorted = [...faces]..sort((a, b) => b.area.compareTo(a.area));
    final kept = <AutoFocusFaceBox>[];
    for (final face in sorted) {
      final duplicate = kept.any(
        (other) =>
            _faceOverlap(face, other) >= 0.35 ||
            _distance(face.cx, face.cy, other.cx, other.cy) < 0.12,
      );
      if (!duplicate) kept.add(face);
    }
    return kept;
  }

  double _faceOverlap(AutoFocusFaceBox a, AutoFocusFaceBox b) {
    final ax0 = a.cx - a.w / 2;
    final ax1 = a.cx + a.w / 2;
    final ay0 = a.cy - a.h / 2;
    final ay1 = a.cy + a.h / 2;
    final bx0 = b.cx - b.w / 2;
    final bx1 = b.cx + b.w / 2;
    final by0 = b.cy - b.h / 2;
    final by1 = b.cy + b.h / 2;
    final ix0 = math.max(ax0, bx0);
    final iy0 = math.max(ay0, by0);
    final ix1 = math.min(ax1, bx1);
    final iy1 = math.min(ay1, by1);
    if (ix1 <= ix0 || iy1 <= iy0) return 0.0;
    final inter = (ix1 - ix0) * (iy1 - iy0);
    final union = a.area + b.area - inter;
    if (union <= 0) return 0.0;
    return (inter / union).clamp(0.0, 1.0).toDouble();
  }

  List<AutoFocusInterval> _mergeMultiIntervals(
    List<AutoFocusInterval> intervals,
  ) {
    if (intervals.isEmpty) return const [];
    final sorted = [...intervals]..sort((a, b) => a.start.compareTo(b.start));
    final merged = <AutoFocusInterval>[];
    var start = sorted.first.start;
    var end = sorted.first.end;
    for (final interval in sorted.skip(1)) {
      if (interval.start - end < 3.0) {
        end = math.max(end, interval.end);
      } else {
        merged.add(AutoFocusInterval(start: start, end: end));
        start = interval.start;
        end = interval.end;
      }
    }
    merged.add(AutoFocusInterval(start: start, end: end));
    return merged
        .where((interval) => interval.duration >= multiMomentMinSec)
        .toList();
  }

  double _intervalCoverage(List<AutoFocusInterval> intervals, double duration) {
    if (duration <= 0 || intervals.isEmpty) return 0.0;
    final covered = intervals.fold<double>(
      0,
      (sum, interval) => sum + math.max(0.0, interval.end - interval.start),
    );
    return (covered / duration).clamp(0.0, 1.0).toDouble();
  }

  List<AutoFocusFaceBox> _validMultiFaces(List<AutoFocusFaceBox> faces) {
    final candidates =
        faces
            .where(
              (face) =>
                  face.area >= 0.012 &&
                  face.w >= 0.09 &&
                  face.h >= 0.10 &&
                  face.score >= 0.45,
            )
            .toList()
          ..sort((a, b) => b.area.compareTo(a.area));
    if (candidates.isEmpty) return const [];
    final largest = candidates.first.area;
    // Desktop pakai ~70% ukuran wajah terbesar — 88% terlalu ketat (wajah jauh/dekat).
    final balanced = candidates
        .where((face) => face.area >= largest * 0.70)
        .toList();
    if (balanced.length < 2 || balanced.length > 4) return const [];
    final ordered = balanced.take(4).toList()
      ..sort((a, b) => a.cx.compareTo(b.cx));
    if (!_looksLikeHumanGroup(ordered)) return const [];
    return ordered;
  }

  bool _looksLikeHumanGroup(List<AutoFocusFaceBox> faces) {
    if (faces.length < 2 || faces.length > 4) return false;
    final minX = faces.map((face) => face.cx).reduce(math.min);
    final maxX = faces.map((face) => face.cx).reduce(math.max);
    final minY = faces.map((face) => face.cy).reduce(math.min);
    final maxY = faces.map((face) => face.cy).reduce(math.max);
    final xSpread = maxX - minX;
    final ySpread = maxY - minY;
    if (xSpread < 0.16) return false;
    if (faces.length == 2 && ySpread > 0.24) return false;
    if (faces.length > 2 && ySpread > 0.34) return false;
    return true;
  }

  int _rawValidFaceCount(List<AutoFocusFaceBox> faces) {
    return faces
        .where(
          (face) =>
              face.area >= 0.012 &&
              face.w >= 0.09 &&
              face.h >= 0.10 &&
              face.score >= 0.45,
        )
        .length;
  }

  int _dominantFaceCount(List<_FaceSample> samples) {
    final counts = <int, int>{};
    for (final sample in samples) {
      final count = _validMultiFaces(sample.faces).length;
      counts[count] = (counts[count] ?? 0) + 1;
    }
    if (counts.isEmpty) return 0;
    return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  List<AutoFocusTrackPoint> _thinTrack(List<AutoFocusTrackPoint> track) {
    if (track.length <= 2) return track;
    final out = <AutoFocusTrackPoint>[track.first];
    for (final point in track.skip(1).take(track.length - 2)) {
      final prev = out.last;
      final moved =
          (point.offsetX - prev.offsetX).abs() +
          (point.offsetY - prev.offsetY).abs();
      if (moved >= 0.012) {
        out.add(point);
      }
    }
    out.add(track.last);
    return out;
  }

  double _coverZoom({
    required int srcW,
    required int srcH,
    required int dstW,
    required int dstH,
  }) {
    final srcAspect = srcW / srcH;
    final dstAspect = dstW / dstH;
    return srcAspect > dstAspect
        ? srcAspect / dstAspect
        : dstAspect / srcAspect;
  }

  double _distance(double ax, double ay, double bx, double by) {
    final dx = ax - bx;
    final dy = ay - by;
    return math.sqrt(dx * dx + dy * dy);
  }

  int _even(int value) => value.isEven ? value : value + 1;
}

class _FaceSample {
  final double t;
  final List<AutoFocusFaceBox> faces;

  const _FaceSample({required this.t, required this.faces});
}

class _FaceIdTrack {
  final int id;
  final List<AutoFocusFaceBox> boxes;

  _FaceIdTrack({required this.id, required this.boxes});

  AutoFocusFaceBox get last => boxes.last;

  AutoFocusFaceBox get mean {
    var cx = 0.0, cy = 0.0, w = 0.0, h = 0.0;
    for (final b in boxes) {
      cx += b.cx;
      cy += b.cy;
      w += b.w;
      h += b.h;
    }
    final n = boxes.length.toDouble();
    return AutoFocusFaceBox(
      cx: cx / n,
      cy: cy / n,
      w: w / n,
      h: h / n,
      score: 1.0,
      trackingId: id,
    );
  }

  double get motion {
    if (boxes.length < 2) return 0.0;
    final mx = boxes.map((b) => b.cx).reduce((a, b) => a + b) / boxes.length;
    final my = boxes.map((b) => b.cy).reduce((a, b) => a + b) / boxes.length;
    var acc = 0.0;
    for (final b in boxes) {
      final dx = b.cx - mx;
      final dy = b.cy - my;
      acc += dx * dx + dy * dy;
    }
    return math.sqrt(acc / boxes.length);
  }
}

class _TrackBuildResult {
  final List<AutoFocusTrackPoint> track;
  final double focusScale;

  const _TrackBuildResult({required this.track, required this.focusScale});
}
