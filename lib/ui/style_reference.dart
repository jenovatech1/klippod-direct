import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/portrait.dart';
import '../models/clip_models.dart';
import '../state/clip_form.dart';

typedef StyleGuess = ({double y, int scale, bool pop, int cuts, bool detected});
StyleGuess readStyle(Uint8List frames) {
  const size = 96 * 160 * 3;
  if (frames.length < size) throw const FormatException();
  final bands = List.filled(160, 0), yellow = List.filled(160, 0);
  int cuts = 0;
  for (int f = 0; f + size <= frames.length; f += size) {
    int delta = 0;
    for (int y = 0; y < 160; y++) {
      int changes = 0, accent = 0, lit = 0;
      for (int x = 8; x < 88; x++) {
        final k = f + (y * 96 + x) * 3,
            r = frames[k],
            g = frames[k + 1],
            b = frames[k + 2];
        if (f > 0) delta += (g - frames[k - size + 1]).abs();
        if (r > 190 && g > 160) {
          lit++;
          if (b < 135) accent++;
        }
        if ((g - frames[k - 2]).abs() > 64) changes++;
      }
      if (y >= 16 && y <= 145 && lit >= 6 && lit <= 52 && changes >= 7) {
        bands[y] += changes;
        yellow[y] += accent;
      }
    }
    if (delta > 160 * 80 * 48) cuts++;
  }
  int at = 115, high = 0;
  for (int y = 16; y < 146; y++) {
    final n = bands[y - 1] + bands[y] + bands[y + 1];
    if (n > high) {
      at = y;
      high = n;
    }
  }
  int count = 0, hue = 0;
  for (int j = at - 7; j <= at + 7; j++) {
    if (bands[j] > high * .09) count++;
    hue += yellow[j];
  }
  final ok = high >= frames.length / size * 3;
  return (
    y: ok ? at / 160 : .74,
    scale: ok ? (75 + count * 5).clamp(80, 130) : 100,
    pop: hue > high * .12 || cuts >= 5,
    cuts: cuts,
    detected: ok,
  );
}

class StyleReference extends StatefulWidget {
  final ClipFormNotifier notifier;
  const StyleReference(this.notifier, {super.key});
  @override
  State<StyleReference> createState() => _Reference();
}

class _Reference extends State<StyleReference> {
  bool busy = false, pop = false, ready = false;
  double y = .74, scale = 100;
  String note = 'Pilih video contoh. Analisis 15 detik pertama di perangkat.';
  final name = TextEditingController();
  static const key = 'kp.reference.styles.1';
  List<String> saved = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    if (mounted) setState(() => saved = p.getStringList(key) ?? []);
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    setState(() => busy = true);
    Directory? dir;
    try {
      final path = (await FilePicker.platform.pickFiles(
        type: FileType.video,
      ))?.files.single.path;
      if (path == null || !mounted) return;
      dir = await studioTemp();
      final file = File('${dir.path}/frames.rgb');
      await ff([
        '-i',
        path,
        '-t',
        '15',
        '-an',
        '-vf',
        'fps=3,scale=96:160',
        '-pix_fmt',
        'rgb24',
        '-f',
        'rawvideo',
        file.path,
      ]);
      final r = readStyle(await file.readAsBytes());
      if (!mounted) return;
      setState(() {
        ready = true;
        pop = r.pop;
        y = r.y;
        scale = r.scale.toDouble();
        name.clear();
        note =
            '${r.detected ? "Estimasi posisi teks" : "Teks kurang jelas, atur posisi manual"} · ${r.cuts} perubahan visual besar';
      });
    } catch (_) {
      if (mounted)
        setState(() => note = 'Video belum bisa dibaca. Coba MP4 lain.');
    } finally {
      if (mounted) setState(() => busy = false);
      if (dir != null) await dir.delete(recursive: true);
    }
  }

  Future<void> apply() async {
    final label = name.text.trim();
    if (label.isNotEmpty) {
      final p = await SharedPreferences.getInstance();
      final updated = [
        jsonEncode([label, y, scale, pop]),
        ...saved.where((s) => jsonDecode(s)[0] != label),
      ];
      if (!await p.setStringList(key, updated)) {
        if (mounted) setState(() => note = 'Preset belum tersimpan.');
        return;
      }
    }
    if (!mounted) return;
    final style = subtitlePresetById(
      pop ? 'tiktok-pop' : 'clean-creator',
    ).style;
    widget.notifier.toggleSubtitles(true);
    widget.notifier.setSubtitleStyle(
      style.copyWith(
        verticalOffset: y,
        fontSizeAuto: false,
        fontSize: style.fontSize * scale / 100,
      ),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Gaya dari video')),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        if (saved.isNotEmpty)
          Wrap(
            spacing: 6,
            children: [
              for (final item in saved)
                ActionChip(
                  label: Text(jsonDecode(item)[0]),
                  onPressed: busy
                      ? null
                      : () {
                          final a = jsonDecode(item);
                          setState(() {
                            name.text = a[0];
                            y = a[1];
                            scale = a[2];
                            pop = a[3];
                            ready = true;
                            note = 'Preset pribadi';
                          });
                        },
                ),
            ],
          ),
        OutlinedButton.icon(
          onPressed: busy ? null : pick,
          icon: const Icon(Icons.video_library_outlined),
          label: Text(busy ? 'Menganalisis…' : 'Pilih video referensi'),
        ),
        Text(note, style: const TextStyle(fontSize: 12)),
        if (busy) const LinearProgressIndicator(),
        if (ready) ...[
          const SizedBox(height: 12),
          Center(
            child: Container(
              width: 170,
              height: 285,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xff265961), Color(0xff0b1028)],
                ),
              ),
              alignment: Alignment(0, y * 2 - 1),
              child: Text(
                pop ? 'MOMEN PENTING' : 'Momen penting',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: pop ? Colors.amber : Colors.white,
                  fontSize: 12 * scale / 100,
                ),
              ),
            ),
          ),
          SwitchListTile(
            title: Text(pop ? 'TikTok Pop' : 'Clean Creator'),
            value: pop,
            onChanged: (v) => setState(() => pop = v),
          ),
          Text('Posisi teks · ${(y * 100).round()}%'),
          Slider(
            value: y,
            min: .08,
            max: .92,
            onChanged: (v) => setState(() => y = v),
          ),
          Text('Ukuran · ${scale.round()}%'),
          Slider(
            value: scale,
            min: 70,
            max: 140,
            onChanged: (v) => setState(() => scale = v),
          ),
          TextField(
            controller: name,
            maxLength: 40,
            decoration: const InputDecoration(
              labelText: 'Nama preset untuk disimpan (opsional)',
            ),
          ),
          FilledButton(
            onPressed: busy ? null : apply,
            child: const Text('Terapkan gaya subtitle'),
          ),
        ],
      ],
    ),
  );
}

class ReferenceButton extends StatelessWidget {
  final ClipFormNotifier notifier;
  const ReferenceButton(this.notifier, {super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () => Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => StyleReference(notifier)),
    ),
    icon: const Icon(Icons.auto_awesome_outlined),
    label: const Text('Gaya dari video'),
  );
}
