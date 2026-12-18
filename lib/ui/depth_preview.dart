import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../services/portrait.dart';
import '../services/depth_template.dart';

class DepthPreview extends StatefulWidget {
  final String asset;
  final File source;
  final Duration position;
  const DepthPreview({
    super.key,
    required this.asset,
    required this.source,
    required this.position,
  });
  @override
  State<DepthPreview> createState() => _DepthPreview();
}

class _DepthPreview extends State<DepthPreview> {
  late final bg = VideoPlayerController.asset(
    'assets/html_motion/${widget.asset}.mp4',
  );
  Uint8List? person, title;
  bool failed = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    Directory? dir;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 280));
      if (!mounted) return;
      dir = await studioTemp();
      final rgb = File('${dir.path}/frames.rgb'),
          frame = File('${dir.path}/frame.png'),
          cut = File('${dir.path}/cut.png'),
          heading = File('${dir.path}/heading.png');
      await ff([
        '-ss',
        (widget.position.inMilliseconds / 1000).toString(),
        '-i',
        widget.source.path,
        '-vf',
        'scale=360:640:force_original_aspect_ratio=increase,crop=360:640',
        '-frames:v',
        '1',
        frame.path,
      ]);
      if (!mounted) return;
      await ff([
        '-i',
        frame.path,
        '-vf',
        'scale=192:192',
        '-pix_fmt',
        'rgb24',
        '-f',
        'rawvideo',
        rgb.path,
      ]);
      if (!mounted) return;
      await runPortraitMask(rgb, (_) {});
      if (!mounted) return;
      await ff([
        '-i',
        frame.path,
        '-f',
        'rawvideo',
        '-pixel_format',
        'gray',
        '-video_size',
        '192x192',
        '-i',
        '${dir.path}/mask.gray',
        '-filter_complex',
        '[1:v]scale=360:640,format=gray[m];[0:v][m]alphamerge,format=rgba',
        '-frames:v',
        '1',
        cut.path,
      ]);
      person = await cut.readAsBytes();
      if (widget.asset != 'solar') {
        await depthTitle(heading, widget.asset, 'SUARA KITA');
        title = await heading.readAsBytes();
      }
      if (!mounted) return;
      await bg.initialize();
      if (!mounted) return;
      await bg.setVolume(0);
      await bg.setLooping(true);
      await bg.play();
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() {});
      if (dir != null && await dir.exists()) await dir.delete(recursive: true);
    }
  }

  @override
  void dispose() {
    bg.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (failed)
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(12),
          child: Text(
            'Preview latar belum tersedia. Pilih ulang template.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    if (person == null || !bg.value.isInitialized)
      return const Center(child: CircularProgressIndicator());
    return Stack(
      fit: StackFit.expand,
      children: [
        VideoPlayer(bg),
        if (title != null)
          FractionallySizedBox(
            heightFactor: .23,
            alignment: const Alignment(0, -.96),
            child: Image.memory(title!, fit: BoxFit.fill),
          ),
        FractionalTranslation(
          translation: Offset(0, widget.asset == 'solar' ? 0 : .13),
          child: Image.memory(person!, fit: BoxFit.fill),
        ),
        const Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Contoh · 1 frame',
              style: TextStyle(
                fontSize: 10,
                color: Colors.white,
                backgroundColor: Colors.black54,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class DepthBadge extends StatelessWidget {
  final String asset;
  const DepthBadge({super.key, required this.asset});
  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 52,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      gradient: RadialGradient(
        radius: .85,
        colors: switch (asset) {
          'solar' => const [
            Color(0xffffba62),
            Color(0xff942539),
            Color(0xff27141b),
          ],
          'grid' => const [Color(0xff343833), Colors.black],
          _ => const [Color(0xff4b7eff), Color(0xff1226ac)],
        },
      ),
    ),
    child: Icon(
      asset == 'solar'
          ? Icons.radar
          : asset == 'grid'
          ? Icons.text_fields
          : Icons.flare,
      color: asset == 'solar' ? Colors.white : const Color(0xffceff49),
    ),
  );
}
