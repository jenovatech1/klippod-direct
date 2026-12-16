import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/clip_models.dart';
import '../../services/project_defaults.dart';
import '../../services/stamp_slam.dart';
import '../../utils/title_card_layout.dart';
import '../../state/clip_form.dart';
import '../../theme/app_theme.dart';
import '../../utils/file_picker_guard.dart';
import '../design/klippod_ui.dart';

/// Port desktop `ProjectDefaultsStudio`: style default untuk proyek clip baru.
class ProjectDefaultsStudioPage extends ConsumerStatefulWidget {
  const ProjectDefaultsStudioPage({super.key});

  @override
  ConsumerState<ProjectDefaultsStudioPage> createState() =>
      _ProjectDefaultsStudioPageState();
}

class _ProjectDefaultsStudioPageState
    extends ConsumerState<ProjectDefaultsStudioPage> {
  ProjectDefaults? _draft;
  bool _saving = false;
  bool _savedFlash = false;
  late final TextEditingController _wmTextController;

  @override
  void initState() {
    super.initState();
    _wmTextController = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    _wmTextController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final d = await ref
        .read(clipFormProvider.notifier)
        .loadProjectDefaultsForStudio();
    if (!mounted) return;
    setState(() {
      _draft = d;
      _wmTextController.text = d.watermark.text;
    });
  }

  void _patch(ProjectDefaults Function(ProjectDefaults d) f) {
    final d = _draft;
    if (d == null) return;
    setState(() {
      _draft = f(d);
      _savedFlash = false;
    });
  }

  void _patchWm(
    ProjectDefaultsWatermark Function(ProjectDefaultsWatermark w) f,
  ) => _patch((d) => d.copyWith(watermark: f(d.watermark)));

  Future<void> _save() async {
    final d = _draft;
    if (d == null || _saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(clipFormProvider.notifier).applyProjectDefaults(d);
      if (!mounted) return;
      setState(() => _savedFlash = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Default proyek tersimpan.')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickLogo() async {
    final result = await FilePickerGuard.pickFiles(
      () => FilePicker.platform.pickFiles(type: FileType.image),
    );
    final src = result?.files.single.path;
    if (src == null) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'project_defaults'));
      await dir.create(recursive: true);
      final dest = p.join(
        dir.path,
        'logo_${DateTime.now().millisecondsSinceEpoch}${p.extension(src)}',
      );
      await File(src).copy(dest);
      _patchWm((w) => w.copyWith(logoPath: dest));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Gagal memuat logo: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _draft;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final hasStock = ref.watch(
      clipFormProvider.select((s) => s.hasStockApiKey),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Default proyek'),
            Text(
              'Dipakai otomatis untuk project clip baru',
              style: TextStyle(fontSize: 11, color: Colors.white54),
            ),
          ],
        ),
        actions: [
          if (_savedFlash)
            const Center(
              child: Padding(
                padding: EdgeInsets.only(right: 8),
                child: Text(
                  'Tersimpan',
                  style: TextStyle(
                    color: AppTheme.accentStrong,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: d == null || _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save'),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          if (d == null)
            const Center(child: CircularProgressIndicator())
          else
            ListView(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 24 + bottomPad + 24),
              children: [
                _buildPreview(d),
                const SizedBox(height: 6),
                const Center(
                  child: Text(
                    'Geser title, caption, atau watermark di preview · posisi = hasil render',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: Colors.white38),
                  ),
                ),
                const SizedBox(height: 16),
                _sectionLabel('Style'),
                _buildLayoutCard(d),
                const SizedBox(height: 12),
                _buildCaptionCard(d),
                const SizedBox(height: 12),
                _buildTitleCard(d),
                const SizedBox(height: 20),
                _sectionLabel('Brand'),
                _buildWatermarkCard(d),
                const SizedBox(height: 20),
                _sectionLabel('AI / Auto'),
                _buildToggles(d, hasStock),
                const SizedBox(height: 20),
                FilledButton.tonalIcon(
                  onPressed: () {
                    ref.read(clipFormProvider.notifier).applyStyleToAllClips();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Style saat ini diterapkan ke semua klip.',
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy_all_rounded),
                  label: const Text('Terapkan ke semua klip'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Simpan default (tombol Save) agar project baru memakai style ini.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Colors.white54,
                      ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  // ── Preview ─────────────────────────────────────────────────────────────

  Widget _buildPreview(ProjectDefaults d) {
    final aspect = d.aspectRatio.previewAspect;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260, maxHeight: 420),
        child: AspectRatio(
          aspectRatio: aspect,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white12),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: LayoutBuilder(
                builder: (context, c) => _previewStack(d, c.biggest),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _previewStack(ProjectDefaults d, Size size) {
    final w = size.width;
    final h = size.height;
    final wm = d.watermark;

    Widget at(double cx, double cy, Widget child) => Positioned(
      left: cx * w,
      top: cy * h,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: child,
      ),
    );

    final titleY = titleOffsetYToPosY(d.titleOffsetY);
    final captionY = subtitleMarginToOffset(d.subtitleMarginRaw);
    final captionFont =
        (h * 0.04 * d.subtitleFontScale / 100 * (w < h ? 1 : 0.8)).clamp(
          8.0,
          40.0,
        );
    final blur = d.bgFill == ProjectDefaultsBgFill.blur;

    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: blur
                  ? const RadialGradient(
                      center: Alignment(-0.2, -0.4),
                      radius: 1.0,
                      colors: [
                        Color(0xFF3A3A48),
                        Color(0xFF121218),
                        Color(0xFF08080C),
                      ],
                      stops: [0, 0.55, 1],
                    )
                  : const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFF1C1C24),
                        Color(0xFF0C0C10),
                        Color(0xFF08080C),
                      ],
                      stops: [0, 0.55, 1],
                    ),
            ),
          ),
        ),
        if (d.aspectRatio == ProjectDefaultsAspect.rounded)
          Positioned(
            left: w * 0.05,
            right: w * 0.05,
            top: h * 0.5 - w * 0.45,
            height: w * 0.9,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(w * 0.05),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF475569), Color(0xFF0F172A)],
                ),
              ),
              child: const Center(
                child: Text(
                  'Area video',
                  style: TextStyle(fontSize: 11, color: Colors.white60),
                ),
              ),
            ),
          ),
        // Caption sample
        if (d.captionPresetId != kNoSubtitlePresetId)
          at(
            0.5,
            captionY,
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (u) => _patch(
                (cur) => cur.copyWith(
                  subtitleMarginRaw: subtitleOffsetToMargin(
                    (subtitleMarginToOffset(cur.subtitleMarginRaw) +
                            u.delta.dy / h)
                        .clamp(0.04, 0.96),
                  ),
                ),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Text(
                  'CONTOH SUBTITLE',
                  style: TextStyle(
                    fontSize: captionFont,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                    shadows: const [Shadow(blurRadius: 4, color: Colors.black)],
                  ),
                ),
              ),
            ),
          ),
        // Title card
        if (d.showClipTitle)
          at(
            0.5,
            titleY,
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (u) => _patch(
                (cur) => cur.copyWith(
                  titleOffsetY: titlePosYToOffsetY(
                    (titleOffsetYToPosY(cur.titleOffsetY) + u.delta.dy / h)
                        .clamp(0.04, 0.96),
                  ),
                ),
              ),
              child: SizedBox(
                width: w * 0.88,
                child: Center(
                  child: _TitleCardSample(
                    id: d.clipTitleStyleId,
                    fontSize: (w * 0.07).clamp(9.0, 22.0),
                  ),
                ),
              ),
            ),
          ),
        // Watermark logo
        if (wm.hasLogo)
          at(
            wm.logoOffset.center01.dx,
            wm.logoOffset.center01.dy,
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (u) => _patchWm((cur) {
                final c = cur.logoOffset.center01;
                return cur.copyWith(
                  logoOffset: WmOffset.fromCenter01(
                    (c.dx + u.delta.dx / w).clamp(0.02, 0.98),
                    (c.dy + u.delta.dy / h).clamp(0.04, 0.96),
                  ),
                );
              }),
              child: Opacity(
                opacity: wm.logoOpacity,
                child: Image.file(
                  File(wm.logoPath!),
                  width: wm.logoScale * w,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.broken_image_outlined,
                    size: wm.logoScale * w,
                    color: Colors.white38,
                  ),
                ),
              ),
            ),
          ),
        // Watermark text
        if (wm.hasText)
          at(
            wm.textOffset.center01.dx,
            wm.textOffset.center01.dy,
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (u) => _patchWm((cur) {
                final c = cur.textOffset.center01;
                return cur.copyWith(
                  textOffset: WmOffset.fromCenter01(
                    (c.dx + u.delta.dx / w).clamp(0.02, 0.98),
                    (c.dy + u.delta.dy / h).clamp(0.04, 0.96),
                  ),
                );
              }),
              child: Opacity(
                opacity: wm.textOpacity,
                child: Text(
                  wm.text,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: h * 0.035 * wm.textScale,
                    fontWeight: FontWeight.w600,
                    color: wmColorFromHex(wm.textColor),
                    shadows: [
                      Shadow(
                        blurRadius: 4,
                        color: wmTextColorIsLight(wm.textColor)
                            ? Colors.black87
                            : Colors.white70,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ── Cards ───────────────────────────────────────────────────────────────

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        letterSpacing: 1,
        color: Colors.white38,
      ),
    ),
  );

  Widget _card(String title, String value, List<Widget> children) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: KlippodUi.surfaceDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  value,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.white54),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _miniLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: Colors.white38,
      ),
    ),
  );

  Widget _segmented<T>({
    required List<T> values,
    required T selected,
    required String Function(T) label,
    required ValueChanged<T> onChanged,
  }) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final v in values)
          ChoiceChip(
            label: Text(label(v), style: const TextStyle(fontSize: 12)),
            selected: v == selected,
            onSelected: (_) => onChanged(v),
          ),
      ],
    );
  }

  Widget _slider({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    ValueChanged<double>? onChanged,
    int? divisions,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
            Text(
              valueLabel,
              style: const TextStyle(fontSize: 12, color: Colors.white54),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildLayoutCard(ProjectDefaults d) {
    final showFill = d.aspectRatio != ProjectDefaultsAspect.original;
    return _card('Clip layout', d.aspectRatio.label, [
      _segmented<ProjectDefaultsAspect>(
        values: kProjectDefaultsAspectOrder,
        selected: d.aspectRatio,
        label: (a) => a.label,
        onChanged: (a) => _patch((cur) => cur.copyWith(aspectRatio: a)),
      ),
      if (showFill) ...[
        const SizedBox(height: 14),
        _miniLabel('Background fill'),
        _segmented<ProjectDefaultsBgFill>(
          values: ProjectDefaultsBgFill.values,
          selected: d.bgFill,
          label: (f) => f == ProjectDefaultsBgFill.black ? 'Black' : 'Blur',
          onChanged: (f) => _patch((cur) => cur.copyWith(bgFill: f)),
        ),
      ],
      if (d.bgFill == ProjectDefaultsBgFill.blur && showFill)
        _slider(
          label: 'Blur background',
          valueLabel: '${d.backgroundBlur}%',
          value: d.backgroundBlur.toDouble(),
          min: 0,
          max: 100,
          onChanged: (v) =>
              _patch((cur) => cur.copyWith(backgroundBlur: v.round())),
        ),
      const SizedBox(height: 14),
      _miniLabel('Render quality'),
      _segmented<ProjectDefaultsRenderQuality>(
        values: ProjectDefaultsRenderQuality.values,
        selected: d.renderQuality,
        label: (q) => q.label,
        onChanged: (q) => _patch((cur) => cur.copyWith(renderQuality: q)),
      ),
    ]);
  }

  Widget _buildCaptionCard(ProjectDefaults d) {
    return _card(
      'Caption',
      '${captionPresetLabel(d.captionPresetId)} · ${d.subtitleFontScale}%',
      [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          childAspectRatio: 2.3,
          children: [
            for (final id in kDesktopCaptionPresetIds)
              _CaptionPresetTile(
                label: captionPresetLabel(id),
                note: captionPresetNote(id),
                active: d.captionPresetId == id,
                onTap: () => _patch((cur) => cur.copyWith(captionPresetId: id)),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Posisi',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
            Text(
              marginPositionLabel(d.subtitleMarginRaw),
              style: const TextStyle(fontSize: 12, color: Colors.white54),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final pr in kSubtitlePositionPresets)
              ChoiceChip(
                label: Text(pr.label, style: const TextStyle(fontSize: 11)),
                selected: (d.subtitleMarginRaw - pr.marginRaw).abs() < 8,
                onSelected: (_) => _patch(
                  (cur) => cur.copyWith(subtitleMarginRaw: pr.marginRaw),
                ),
              ),
          ],
        ),
        Slider(
          value: d.subtitleMarginRaw.toDouble().clamp(
            kSubtitleMarginMin.toDouble(),
            kSubtitleMarginMax.toDouble(),
          ),
          min: kSubtitleMarginMin.toDouble(),
          max: kSubtitleMarginMax.toDouble(),
          onChanged: (v) => _patch(
            (cur) => cur.copyWith(subtitleMarginRaw: clampSubtitleMargin(v)),
          ),
        ),
        _slider(
          label: 'Ukuran font',
          valueLabel: '${d.subtitleFontScale}%',
          value: d.subtitleFontScale.toDouble(),
          min: kSubtitleFontScaleMin.toDouble(),
          max: kSubtitleFontScaleMax.toDouble(),
          onChanged: (v) => _patch(
            (cur) => cur.copyWith(subtitleFontScale: clampSubtitleFontScale(v)),
          ),
        ),
      ],
    );
  }

  Widget _buildTitleCard(ProjectDefaults d) {
    final yLabel = d.titleOffsetY < -0.4
        ? 'Atas'
        : d.titleOffsetY > 0.2
        ? 'Bawah'
        : 'Tengah';
    return _card(
      'Title card',
      d.showClipTitle ? clipTitleIdToDesktop(d.clipTitleStyleId) : 'Off',
      [
        _ToggleRow(
          label: 'Tampilkan title card',
          value: d.showClipTitle,
          onChanged: (v) => _patch((cur) => cur.copyWith(showClipTitle: v)),
        ),
        if (d.showClipTitle) ...[
          const SizedBox(height: 8),
          _segmented<ClipTitleTemplateId>(
            values: kClipTitleTemplateOrder,
            selected: d.clipTitleStyleId,
            label: clipTitleLabel,
            onChanged: (id) =>
                _patch((cur) => cur.copyWith(clipTitleStyleId: id)),
          ),
          const SizedBox(height: 14),
          _miniLabel('Durasi muncul'),
          _segmented<ProjectDefaultsTitleDuration>(
            values: ProjectDefaultsTitleDuration.values,
            selected: d.titleDurationMode,
            label: (m) => m == ProjectDefaultsTitleDuration.intro
                ? 'Intro 5 detik'
                : 'Full clip',
            onChanged: (m) =>
                _patch((cur) => cur.copyWith(titleDurationMode: m)),
          ),
          const SizedBox(height: 8),
          _ToggleRow(
            label: 'Adaptive (hindari wajah)',
            value: d.titleFaceAvoid,
            onChanged: (v) =>
                _patch((cur) => cur.copyWith(titleFaceAvoid: v)),
          ),
          _slider(
            label: 'Posisi vertikal',
            valueLabel: d.titleFaceAvoid ? 'Adaptive' : yLabel,
            value: d.titleOffsetY * 100,
            min: -95,
            max: 95,
            onChanged: d.titleFaceAvoid
                ? null
                : (v) => _patch(
                    (cur) => cur.copyWith(
                      titleOffsetY: (v / 100).clamp(-0.95, 0.95).toDouble(),
                    ),
                  ),
          ),
        ],
      ],
    );
  }

  Widget _buildWatermarkCard(ProjectDefaults d) {
    final wm = d.watermark;
    return _card('Overlay (logo / teks)', wm.isActive ? 'Aktif' : 'Kosong', [
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _pickLogo,
              icon: const Icon(Icons.image_outlined, size: 18),
              label: Text(wm.hasLogo ? 'Ganti logo' : 'Pilih logo'),
            ),
          ),
          if (wm.hasLogo) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => _patchWm((w) => w.copyWith(logoPath: null)),
              child: const Text(
                'Hapus logo',
                style: TextStyle(color: Color(0xFFFDA4AF)),
              ),
            ),
          ],
        ],
      ),
      if (wm.hasLogo) ...[
        _slider(
          label: 'Ukuran logo',
          valueLabel: '${(wm.logoScale * 100).round()}%',
          value: wm.logoScale * 100,
          min: 5,
          max: 60,
          onChanged: (v) => _patchWm((w) => w.copyWith(logoScale: v / 100)),
        ),
        _slider(
          label: 'Opacity logo',
          valueLabel: '${(wm.logoOpacity * 100).round()}%',
          value: wm.logoOpacity * 100,
          min: 10,
          max: 100,
          onChanged: (v) => _patchWm((w) => w.copyWith(logoOpacity: v / 100)),
        ),
      ],
      const SizedBox(height: 10),
      TextField(
        controller: _wmTextController,
        decoration: const InputDecoration(
          labelText: 'Teks watermark',
          hintText: '@channel',
          isDense: true,
        ),
        onChanged: (v) => _patchWm((w) => w.copyWith(text: v)),
      ),
      if (wm.hasText) ...[
        _slider(
          label: 'Ukuran teks',
          valueLabel: '${(wm.textScale * 100).round()}%',
          value: wm.textScale * 100,
          min: 50,
          max: 300,
          onChanged: (v) => _patchWm(
            (w) => w.copyWith(textScale: (v / 100).clamp(0.5, 3.0).toDouble()),
          ),
        ),
        _slider(
          label: 'Opacity teks',
          valueLabel: '${(wm.textOpacity * 100).round()}%',
          value: wm.textOpacity * 100,
          min: 10,
          max: 100,
          onChanged: (v) => _patchWm(
            (w) => w.copyWith(textOpacity: (v / 100).clamp(0.1, 1.0).toDouble()),
          ),
        ),
      ],
      const SizedBox(height: 6),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final c in kWmTextColorPresets)
            GestureDetector(
              onTap: () => _patchWm((w) => w.copyWith(textColor: c)),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: wmColorFromHex(c),
                  shape: BoxShape.circle,
                  border: Border.all(
                    width: 2,
                    color: normalizeWmTextColor(wm.textColor) ==
                            normalizeWmTextColor(c)
                        ? AppTheme.accentStrong
                        : Colors.white24,
                  ),
                ),
              ),
            ),
        ],
      ),
    ]);
  }

  Widget _buildToggles(ProjectDefaults d, bool hasStock) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
      decoration: KlippodUi.surfaceDecoration(),
      child: Column(
        children: [
          _ToggleRow(
            label: 'Auto face focus',
            hint: 'Ikuti wajah speaker di vertical',
            value: d.autoFaceFocus,
            onChanged: (v) => _patch((cur) => cur.copyWith(autoFaceFocus: v)),
          ),
          _ToggleRow(
            label: 'Pakai SFX',
            hint: 'Suara saat scene berganti dan teks muncul',
            value: d.sfxEnabled,
            onChanged: (v) => _patch((cur) => cur.copyWith(sfxEnabled: v)),
          ),
          _ToggleRow(
            label: 'Emphasis zoom',
            hint: 'Zoom ringan di kata penting',
            value: d.emphasisZoom,
            onChanged: (v) => _patch((cur) => cur.copyWith(emphasisZoom: v)),
          ),
          _ToggleRow(
            label: 'Remove pauses',
            hint: 'Hapus jeda diam di render',
            value: d.trimSilence,
            onChanged: (v) => _patch((cur) => cur.copyWith(trimSilence: v)),
          ),
          _ToggleRow(
            label: 'Stock B-roll',
            hint: hasStock
                ? null
                : 'Butuh Pixabay API key di Pengaturan',
            value: d.brollInsert,
            onChanged: (v) => _patch((cur) => cur.copyWith(brollInsert: v)),
          ),
          _ToggleRow(
            label: 'Stickers',
            value: d.stickerInsert,
            onChanged: (v) => _patch((cur) => cur.copyWith(stickerInsert: v)),
          ),
          _ToggleRow(
            label: 'Pack visual',
            value: d.packVisualInsert,
            onChanged: (v) =>
                _patch((cur) => cur.copyWith(packVisualInsert: v)),
          ),
        ],
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  final String label;
  final String? hint;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _ToggleRow({
    required this.label,
    this.hint,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      dense: true,
      title: Text(
        label,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      subtitle: hint == null
          ? null
          : Text(
              hint!,
              style: const TextStyle(fontSize: 11, color: Colors.white38),
            ),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _CaptionPresetTile extends StatelessWidget {
  final String label;
  final String note;
  final bool active;
  final VoidCallback onTap;

  const _CaptionPresetTile({
    required this.label,
    required this.note,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: active ? AppTheme.accentSoft : Colors.white10,
          border: Border.all(
            color: active ? AppTheme.accentStrong : Colors.transparent,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: active ? AppTheme.accentStrong : Colors.white,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              note,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 9, color: Colors.white38),
            ),
          ],
        ),
      ),
    );
  }
}

class _TitleCardSample extends StatelessWidget {
  final ClipTitleTemplateId id;
  final double fontSize;

  const _TitleCardSample({required this.id, required this.fontSize});

  @override
  Widget build(BuildContext context) {
    const text = 'AUTO HEADLINE';
    TextStyle style(Color c, {List<Shadow>? shadows}) => TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w900,
      color: c,
      shadows: shadows,
    );
    Widget box(Color bg, Widget child) => Container(
      padding: EdgeInsets.symmetric(
        horizontal: fontSize * 0.7,
        vertical: fontSize * 0.4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(fontSize * 0.3),
      ),
      child: child,
    );
    return switch (id) {
      ClipTitleTemplateId.whiteCard => box(
        Colors.white,
        Text(text, style: style(const Color(0xFF111111))),
      ),
      ClipTitleTemplateId.blackCard => box(
        const Color(0xFF111111),
        Text(text, style: style(Colors.white)),
      ),
      ClipTitleTemplateId.highlighter => box(
        const Color(0xFFFFE500),
        Text(text, style: style(const Color(0xFF111111))),
      ),
      ClipTitleTemplateId.keywordPop => box(
        const Color(0xFF00D4B8),
        Text(text, style: style(const Color(0xFF041512))),
      ),
      ClipTitleTemplateId.stampSlam => Transform.rotate(
        angle: -3 * math.pi / 180,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: fontSize * 0.7,
            vertical: fontSize * 0.4,
          ),
          decoration: BoxDecoration(
            color: const Color(StampSlam.paper),
            borderRadius: BorderRadius.circular(fontSize * 0.22),
            border: Border.all(
              color: const Color(StampSlam.ink),
              width: (fontSize * 0.12).clamp(1.0, 3.0),
            ),
          ),
          child: Text(
            text,
            style: style(const Color(StampSlam.ink)).copyWith(
              fontFamily: TitleCardLayout.fontFamily,
            ),
          ),
        ),
      ),
      ClipTitleTemplateId.ketik => Text(
        '$text▌',
        style: style(
          Colors.white,
          shadows: const [
            Shadow(blurRadius: 2, color: Colors.black),
            Shadow(offset: Offset(1, 1), color: Colors.black),
          ],
        ),
      ),
      ClipTitleTemplateId.glitch => Stack(
        alignment: Alignment.center,
        children: [
          Transform.translate(
            offset: const Offset(2, 0),
            child: Text(
              text,
              style: style(const Color(0xFFFF3B5C)).copyWith(
                color: const Color(0xFFFF3B5C).withValues(alpha: 0.55),
              ),
            ),
          ),
          Transform.translate(
            offset: const Offset(-2, 1),
            child: Text(
              text,
              style: style(const Color(0xFF3BFFF0)).copyWith(
                color: const Color(0xFF3BFFF0).withValues(alpha: 0.45),
              ),
            ),
          ),
          Text(
            text,
            style: style(
              const Color(0xFFE8FFF8),
              shadows: const [
                Shadow(blurRadius: 2, color: Colors.black),
                Shadow(offset: Offset(1, 1), color: Colors.black),
              ],
            ),
          ),
        ],
      ),
      ClipTitleTemplateId.stroke => Text(
        text,
        style: style(
          Colors.white,
          shadows: const [
            Shadow(blurRadius: 3, color: Colors.black),
            Shadow(offset: Offset(1, 1), color: Colors.black),
            Shadow(offset: Offset(-1, -1), color: Colors.black),
          ],
        ),
      ),
    };
  }
}
