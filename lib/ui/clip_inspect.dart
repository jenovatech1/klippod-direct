import 'package:flutter/material.dart';
import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_16kb/ffprobe_kit.dart';
import 'package:ffmpeg_kit_16kb/return_code.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import '../services/portrait.dart';
import '../services/clip_draft_store.dart';
import '../models/clip_models.dart';

Set<String> campaignTags(String s) =>
    RegExp(r'(?:^|\s)[#@][\p{L}\p{N}_.]+', unicode: true)
        .allMatches(s.toLowerCase())
        .map((m) => m[0]!.trim().replaceFirst(RegExp(r'\.$'), ''))
        .toSet();
int campaignSeconds(String text) {
  final m = RegExp(
    r'(?:min(?:imal|imum)?\.?|setidaknya|at least)\s*:?\s*(\d{1,5})\s*(detik|s\b|sec|menit|min)',
  ).firstMatch(text.toLowerCase());
  return m == null ? 0 : int.parse(m[1]!) * (m[2]!.startsWith('m') ? 60 : 1);
}

class ClipInspect extends StatefulWidget {
  final RenderJob job;
  const ClipInspect(this.job, {super.key});
  @override
  State<ClipInspect> createState() => _Inspect();
}

class _Inspect extends State<ClipInspect> {
  double duration = 0;
  String brief = '', caption = '', stage = 'Membaca video…';
  List<String> report = [];
  String get file => widget.job.outputPath!;
  @override
  void initState() {
    super.initState();
    probe();
  }

  Future<void> probe() async {
    try {
      final session = await FFprobeKit.getMediaInformation(file);
      duration =
          double.tryParse(session.getMediaInformation()?.getDuration() ?? '') ??
          0;
    } catch (_) {
      duration = 0;
    }
    if (mounted) setState(() => stage = '');
  }

  Future<void> check() async {
    setState(() {
      stage = 'Memeriksa audio dan gambar…';
      report = [];
    });
    try {
      final s = await FFmpegKit.executeWithArguments([
        '-hide_banner',
        '-nostats',
        '-i',
        file,
        '-t',
        '180',
        '-vf',
        'fps=5,scale=180:-2,blackdetect=d=0.6:pix_th=0.10,freezedetect=n=-50dB:d=2',
        '-af',
        'volumedetect',
        '-f',
        'null',
        '-',
      ]);
      if (!mounted) return;
      if (!ReturnCode.isSuccess(await s.getReturnCode()))
        throw const FormatException();
      final logs = (await s.getLogs()).map((e) => e.getMessage()).join('\n');
      String? find(String key) =>
          RegExp(key + r'\s*(-?[\d.]+)').firstMatch(logs)?[1];
      final level = double.tryParse(find('mean_volume:') ?? '');
      final black = find('black_start:'), freeze = find('freeze_start:');
      report = [
        level == null
            ? 'Audio belum terukur'
            : '${level < -30 ? "⚠ Audio pelan" : "Volume rata-rata"} · $level dB',
        black == null
            ? 'Tidak terdeteksi layar hitam ≥0,6 dtk'
            : '⚠ Layar hitam · $black dtk',
        freeze == null
            ? 'Tidak terdeteksi gambar diam ≥2 dtk'
            : '⚠ Gambar diam · $freeze dtk',
      ];
      final id = widget.job.draftId;
      if (id != null) {
        final draft = await ClipDraftStore().load(id);
        if (draft != null && draft.subtitleCues.isNotEmpty) {
          if (draft.subtitleStyle.verticalOffset > .87 ||
              draft.subtitleStyle.verticalOffset < .1)
            report.add(
              '⚠ Posisi subtitle dekat tepi. Periksa area tombol sosial.',
            );
          final last = draft.subtitleCues.last.text.trim();
          if (RegExp(
            r'\b(dan|atau|yang|karena|kalau|but|and|because)[,.]?$',
            caseSensitive: false,
          ).hasMatch(last))
            report.add('⚠ Cek akhir kalimat · $last');
        }
      }
      if (!mounted || duration <= 0) return;
      setState(() => stage = 'Memeriksa 3 sampel wajah…');
      final dir = await studioTemp();
      final detector = FaceDetector(options: FaceDetectorOptions());
      try {
        int seen = 0;
        bool edge = false;
        for (final t in [.14, .5, .86]) {
          if (!mounted) return;
          final path = '${dir.path}/face.jpg';
          await ff([
            '-ss',
            (duration * t).toString(),
            '-i',
            file,
            '-frames:v',
            '1',
            '-vf',
            'scale=360:360:force_original_aspect_ratio=decrease,pad=360:360:(ow-iw)/2:(oh-ih)/2',
            path,
          ]);
          for (final face in await detector.processImage(
            InputImage.fromFilePath(path),
          )) {
            seen++;
            final r = face.boundingBox;
            if (r.left < 5 || r.right > 355 || r.top < 5 || r.bottom > 355)
              edge = true;
          }
        }
        report.add(
          seen == 0
              ? 'Wajah belum terdeteksi. Cek manual.'
              : edge
              ? '⚠ Wajah dekat tepi gambar'
              : 'Wajah terdeteksi jauh dari tepi pada sampel',
        );
      } catch (_) {
        report.add('Wajah belum bisa diperiksa.');
      } finally {
        await detector.close();
        await dir.delete(recursive: true);
      }
    } catch (_) {
      report.add(
        'Pemeriksaan belum lengkap. Coba lagi atau cek video secara manual.',
      );
    } finally {
      if (mounted) setState(() => stage = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final min = campaignSeconds(brief),
        tags = campaignTags(brief),
        actual = campaignTags(caption);
    return Scaffold(
      appBar: AppBar(title: const Text('Cek sebelum posting')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(
            widget.job.label,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            duration > 0
                ? '${duration.toStringAsFixed(1)} detik'
                : 'Durasi belum terukur',
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: stage.isEmpty ? check : null,
            icon: const Icon(Icons.fact_check_outlined),
            label: Text(stage.isEmpty ? 'Cek kualitas di perangkat' : stage),
          ),
          if (stage.isNotEmpty) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          for (final row in report)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(row),
            ),
          const Text(
            'Sampel video hingga 3 menit. Pastikan kembali wajah, teks dan konteks.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const Divider(height: 38),
          Text(
            'Syarat campaign',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            maxLines: 3,
            onChanged: (v) => setState(() => brief = v),
            decoration: const InputDecoration(
              labelText: 'Syarat wajib',
              hintText: 'Minimal 30 detik #brand @akun',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            maxLines: 3,
            onChanged: (v) => setState(() => caption = v),
            decoration: const InputDecoration(
              labelText: 'Caption yang akan diposting',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (min > 0)
            Text(
              '${duration <= 0
                  ? "Belum terukur"
                  : duration >= min
                  ? "✓"
                  : "⚠"} Minimal $min detik',
            ),
          for (final tag in tags)
            Text('${actual.contains(tag) ? "✓" : "⚠ Belum ada"} $tag'),
          const Text(
            'Cek manual · tenggat, watermark, izin sumber dan syarat lainnya.',
          ),
        ],
      ),
    );
  }
}
