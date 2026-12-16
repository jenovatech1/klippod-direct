import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/preview/preview_editor_overlay.dart';

enum _WatermarkSelection { none, logo, text, titleCard }

/// Editor watermark mobile — preview 9:16, drag logo/teks.
class WatermarkEditorPage extends ConsumerStatefulWidget {
  final VoidCallback onPickLogo;

  const WatermarkEditorPage({super.key, required this.onPickLogo});

  @override
  ConsumerState<WatermarkEditorPage> createState() => _WatermarkEditorPageState();
}

class _WatermarkEditorPageState extends ConsumerState<WatermarkEditorPage> {
  VideoPlayerController? _controller;
  _WatermarkSelection _selection = _WatermarkSelection.none;
  final _textController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final text = ref.read(clipFormProvider).overlay.text ?? '';
    _textController.text = text;
    WidgetsBinding.instance.addPostFrameCallback((_) => _initVideo());
  }

  Future<void> _initVideo() async {
    final path = ref.read(clipFormProvider).localPath;
    if (path == null || !await File(path).exists()) return;
    final c = VideoPlayerController.file(File(path));
    try {
      await c.initialize();
      await c.setLooping(true);
      await c.play();
      if (mounted) setState(() => _controller = c);
    } catch (_) {
      await c.dispose();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal memuat preview watermark. Coba buka ulang.'),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _applyText(String value) {
    final notifier = ref.read(clipFormProvider.notifier);
    notifier.setOverlayEnabled(true);
    notifier.setOverlayText(value);
    if (value.trim().isNotEmpty) {
      notifier.setOverlayTextTemplate(OverlayTextTemplate.defaultCaption);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(clipFormProvider);
    final notifier = ref.read(clipFormProvider.notifier);
    final overlay = state.overlay;
    final hasLogo = overlay.imagePath?.isNotEmpty ?? false;
    final hasText = overlay.text?.trim().isNotEmpty ?? false;
    final showTitleCard = state.clipTitleCardEnabled;
    var titleCardText = 'Judul hook AI';
    for (final s in state.segments) {
      final c = s.caption?.trim();
      if (c != null && c.isNotEmpty) {
        titleCardText = c;
        break;
      }
    }

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Watermark'),
        actions: [
          TextButton(
            onPressed: () {
              notifier.setOverlayEnabled(hasLogo || hasText);
              Navigator.of(context).pop();
            },
            child: const Text('Selesai'),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const aspect = 9 / 16;
                    var boxW = constraints.maxWidth;
                    var boxH = boxW / aspect;
                    if (boxH > constraints.maxHeight) {
                      boxH = constraints.maxHeight;
                      boxW = boxH * aspect;
                    }
                    final box = Size(boxW, boxH);
                    final c = _controller;
                    return ClipRRect(
                      borderRadius: KlippodUi.borderMd,
                      child: SizedBox(
                        width: boxW,
                        height: boxH,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            const ColoredBox(color: Color(0xFF0A0E0C)),
                            if (c != null && c.value.isInitialized)
                              FittedBox(
                                fit: BoxFit.cover,
                                child: SizedBox(
                                  width: c.value.size.width,
                                  height: c.value.size.height,
                                  child: VideoPlayer(c),
                                ),
                              ),
                            PreviewEditorOverlay(
                              boxSize: box,
                              showLogo: hasLogo,
                              logoWidget: hasLogo
                                  ? Image.file(
                                      File(overlay.imagePath!),
                                      fit: BoxFit.contain,
                                    )
                                  : null,
                              logoX: overlay.posX,
                              logoY: overlay.posY,
                              logoWidth: overlay.width,
                              onLogoMove: (d) {
                                notifier.setOverlayPos(
                                  (overlay.posX + d.dx / box.width)
                                      .clamp(0.0, 1.0),
                                  (overlay.posY + d.dy / box.height)
                                      .clamp(0.0, 1.0),
                                );
                              },
                              onLogoResize: (d) {
                                notifier.setOverlayWidth(
                                  (overlay.width + d / box.width).clamp(
                                    0.08,
                                    0.9,
                                  ),
                                );
                              },
                              showText: hasText,
                              textX: overlay.textPosX,
                              textY: overlay.textPosY,
                              textWidth: overlay.textWidth,
                              overlayText: overlay.text ?? '',
                              textTemplate: overlay.textTemplate,
                              imageOpacity: overlay.imageOpacity,
                              textOpacity: overlay.textOpacity,
                              currentPositionMs: 0,
                              textSelected:
                                  _selection == _WatermarkSelection.text,
                              onTextTap: () => setState(
                                () => _selection = _WatermarkSelection.text,
                              ),
                              logoSelected:
                                  _selection == _WatermarkSelection.logo,
                              onLogoTap: () => setState(
                                () => _selection = _WatermarkSelection.logo,
                              ),
                              textShowFullDuration: true,
                              textStart: null,
                              textEnd: null,
                              onTextMove: (d) {
                                notifier.setOverlayTextPos(
                                  (overlay.textPosX + d.dx / box.width)
                                      .clamp(0.0, 1.0),
                                  (overlay.textPosY + d.dy / box.height)
                                      .clamp(0.0, 1.0),
                                );
                              },
                              onTextResize: (d) {
                                notifier.setOverlayTextWidth(
                                  (overlay.textWidth + d / box.width).clamp(
                                    0.2,
                                    1.0,
                                  ),
                                );
                              },
                              showTitleCard: showTitleCard,
                              titleCardText: titleCardText,
                              titleCardX: state.clipTitleCardPosX,
                              titleCardY: state.clipTitleCardPosY,
                              titleCardWidth: state.clipTitleCardWidth,
                              titleStyle: state.clipTitleTemplateId,
                              titleCardSelected:
                                  _selection == _WatermarkSelection.titleCard,
                              onTitleCardTap: () => setState(
                                () => _selection = _WatermarkSelection.titleCard,
                              ),
                              onTitleCardMove: (d) {
                                notifier.setClipTitleCardLayout(
                                  posX: (state.clipTitleCardPosX +
                                          d.dx / box.width)
                                      .clamp(0.0, 1.0),
                                  posY: (state.clipTitleCardPosY +
                                          d.dy / box.height)
                                      .clamp(0.0, 1.0),
                                );
                              },
                              onTitleCardResize: (d) {
                                notifier.setClipTitleCardLayout(
                                  width: (state.clipTitleCardWidth +
                                          d / box.width)
                                      .clamp(0.2, 1.0),
                                );
                              },
                              includeSubtitles: false,
                              subtitleOffset: 0.9,
                              onSubtitleDrag: (_) {},
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              12 + MediaQuery.paddingOf(context).bottom,
            ),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              border: Border(top: BorderSide(color: AppTheme.separator)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  showTitleCard
                      ? 'Geser logo, teks brand, atau kartu judul di preview.'
                      : 'Geser & perbesar logo/teks di kotak preview.',
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in kWatermarkPresets)
                      ChoiceChip(
                        label: Text(preset.label),
                        selected:
                            (overlay.posX - preset.logoX).abs() < 0.03 &&
                            (overlay.posY - preset.logoY).abs() < 0.03,
                        onSelected: (_) => notifier.applyWatermarkPreset(preset),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          notifier.setOverlayEnabled(true);
                          widget.onPickLogo();
                          setState(
                            () => _selection = _WatermarkSelection.logo,
                          );
                        },
                        icon: const Icon(Icons.image_outlined),
                        label: Text(hasLogo ? 'Ganti logo' : 'Upload logo'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => setState(
                          () => _selection = _WatermarkSelection.text,
                        ),
                        icon: const Icon(Icons.title_outlined),
                        label: const Text('Teks'),
                      ),
                    ),
                    if (showTitleCard) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => setState(
                            () => _selection = _WatermarkSelection.titleCard,
                          ),
                          icon: const Icon(Icons.view_agenda_outlined),
                          label: const Text('Judul'),
                        ),
                      ),
                    ],
                  ],
                ),
                if (_selection == _WatermarkSelection.text ||
                    _textController.text.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _textController,
                    decoration: const InputDecoration(
                      hintText: 'Tulis teks brand…',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: _applyText,
                  ),
                ],
                if (hasLogo) ...[
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: notifier.clearOverlayImage,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Hapus logo'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
