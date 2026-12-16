import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:klippod/theme/app_theme.dart';

/// Komponen UI bersama — clean, Apple / Opus / Jupiter-inspired.
class KlippodUi {
  KlippodUi._();

  static const double radiusSm = 12;
  static const double radiusMd = 16;
  static const double radiusLg = 22;

  static BorderRadius get borderSm => BorderRadius.circular(radiusSm);
  static BorderRadius get borderMd => BorderRadius.circular(radiusMd);
  static BorderRadius get borderLg => BorderRadius.circular(radiusLg);

  static BoxDecoration surfaceDecoration({
    Color? color,
    bool highlighted = false,
  }) {
    return BoxDecoration(
      color: color ?? AppTheme.surface,
      borderRadius: borderMd,
      border: Border.all(
        color: highlighted
            ? AppTheme.accent.withValues(alpha: 0.45)
            : AppTheme.separator,
      ),
    );
  }
}

class KlippodBackdrop extends StatelessWidget {
  const KlippodBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        children: [
          Positioned(
            top: -120,
            right: -60,
            child: _orb(AppTheme.accent, 0.14, 280),
          ),
          Positioned(
            left: -80,
            bottom: 80,
            child: _orb(const Color(0xFF0D5C40), 0.12, 220),
          ),
        ],
      ),
    );
  }

  Widget _orb(Color color, double alpha, double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withValues(alpha: alpha),
            Colors.transparent,
          ],
        ),
      ),
    );
  }
}

class KlippodSectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;

  const KlippodSectionHeader({super.key, required this.title, this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}

/// CTA utama ala Opus — tombol putih lebar.
class KlippodOpusCta extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool loading;

  const KlippodOpusCta({
    super.key,
    required this.label,
    required this.onPressed,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: Colors.white,
        borderRadius: KlippodUi.borderMd,
        child: InkWell(
          onTap: loading ? null : onPressed,
          borderRadius: KlippodUi.borderMd,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: loading
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.black54,
                      ),
                    )
                  : Text(
                      label,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: Colors.black,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hero home — minimal: input link + upload, tanpa copy AI-slop.
class KlippodHomeHero extends StatefulWidget {
  final VoidCallback onUpload;
  final ValueChanged<String>? onSubmitYoutube;
  final VoidCallback? onOpenChannel;
  final bool loading;

  const KlippodHomeHero({
    super.key,
    required this.onUpload,
    this.onSubmitYoutube,
    this.onOpenChannel,
    this.loading = false,
  });

  @override
  State<KlippodHomeHero> createState() => _KlippodHomeHeroState();
}

class _KlippodHomeHeroState extends State<KlippodHomeHero> {
  final _urlController = TextEditingController();

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (!mounted || widget.loading) return;
    if (text == null || text.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Salin link YouTube dulu.')));
      return;
    }
    _urlController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _submitYoutube() {
    final url = _urlController.text.trim();
    final onSubmit = widget.onSubmitYoutube;
    if (onSubmit == null || url.isEmpty || widget.loading) return;
    onSubmit(url);
  }

  @override
  Widget build(BuildContext context) {
    final hasYt = widget.onSubmitYoutube != null;
    final loading = widget.loading;

    if (!hasYt) {
      return KlippodOpusCta(
        label: 'Upload',
        loading: loading,
        onPressed: loading ? null : widget.onUpload,
      );
    }
    Widget source(IconData icon, String label, VoidCallback callback) {
      return Expanded(
        child: TextButton(
          onPressed: loading ? null : callback,
          style: TextButton.styleFrom(
            backgroundColor: AppTheme.surface,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 54),
            shape: RoundedRectangleBorder(
              borderRadius: KlippodUi.borderMd,
              side: const BorderSide(color: AppTheme.surfaceRaised),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: AppTheme.accentStrong),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
      child: Column(
        children: [
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: KlippodUi.borderLg,
              gradient: const LinearGradient(
                begin: Alignment.bottomLeft,
                end: Alignment.topRight,
                colors: [
                  AppTheme.surface,
                  Color(0xff102b21),
                  Color(0xff15543d),
                ],
              ),
              border: Border.all(
                color: AppTheme.accentStrong.withValues(alpha: .25),
              ),
            ),
            child: Stack(
              children: [
                const Positioned(
                  right: 0,
                  top: 0,
                  child: CustomPaint(
                    size: Size(126, 96),
                    painter: _FilmStrip(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 84),
                        child: Text(
                          'Buat klip',
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.9,
                                fontSize: 26,
                              ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Dari video YouTube',
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                      const SizedBox(height: 18),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _urlController,
                        builder: (_, value, child) {
                          final empty = value.text.trim().isEmpty;
                          return Column(
                            children: [
                              TextField(
                                controller: _urlController,
                                enabled: !loading,
                                keyboardType: TextInputType.url,
                                textInputAction: TextInputAction.go,
                                autocorrect: false,
                                onSubmitted: (_) => _submitYoutube(),
                                decoration: InputDecoration(
                                  hintText: 'Link YouTube',
                                  hintStyle: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 15,
                                  ),
                                  fillColor: AppTheme.background.withValues(
                                    alpha: .80,
                                  ),
                                  filled: true,
                                  prefixIcon: const Icon(
                                    Icons.link_rounded,
                                    color: Colors.white60,
                                  ),
                                  suffixIcon: value.text.isEmpty
                                      ? null
                                      : IconButton(
                                          icon: const Icon(
                                            Icons.close_rounded,
                                            size: 20,
                                          ),
                                          tooltip: 'Hapus tautan',
                                          onPressed: loading
                                              ? null
                                              : _urlController.clear,
                                        ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: loading
                                    ? null
                                    : empty
                                    ? _pasteClipboard
                                    : _submitYoutube,
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppTheme.accentStrong,
                                  foregroundColor: AppTheme.background,
                                  minimumSize: const Size.fromHeight(50),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: KlippodUi.borderSm,
                                  ),
                                ),
                                icon: Icon(
                                  empty
                                      ? Icons.content_paste_rounded
                                      : Icons.arrow_forward_rounded,
                                  size: 19,
                                ),
                                label: Text(
                                  empty ? 'Tempel tautan' : 'Buka tautan',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              source(
                Icons.video_library_outlined,
                'Dari galeri',
                widget.onUpload,
              ),
              if (widget.onOpenChannel != null) ...[
                const SizedBox(width: 10),
                source(
                  Icons.subscriptions_outlined,
                  'Channel saya',
                  widget.onOpenChannel!,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _FilmStrip extends CustomPainter {
  const _FilmStrip();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width - 49, 38);
    canvas.rotate(-.32);
    final paint = Paint();
    const bounds = Rect.fromLTRB(-75, -31, 74, 31);
    paint.shader = const LinearGradient(
      colors: [Color(0x0022B07A), AppTheme.accentStrong, Color(0x8022B07A)],
    ).createShader(bounds);
    canvas.drawRect(bounds, paint);
    paint.shader = null;
    paint.color = const Color(0xff104331);
    for (int i = -6; i <= 6; i++) {
      for (final y in [-25.5, 25.5]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(i * 10.0, y), width: 6, height: 5),
            const Radius.circular(1),
          ),
          paint,
        );
      }
    }
    for (int i = -1; i <= 1; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(i * 57.0, 0), width: 53, height: 42),
          const Radius.circular(5),
        ),
        paint,
      );
    }
    paint.color = AppTheme.success;
    canvas.drawPath(
      Path()
        ..moveTo(-6, -10)
        ..lineTo(11, 0)
        ..lineTo(-6, 10)
        ..close(),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FilmStrip oldDelegate) => false;
}

/// Zona upload di home — alias ke hero (kompat).
class KlippodUploadZone extends StatelessWidget {
  final VoidCallback onUpload;
  final bool loading;

  const KlippodUploadZone({
    super.key,
    required this.onUpload,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    return KlippodHomeHero(onUpload: onUpload, loading: loading);
  }
}

/// Pintasan alat di beranda.
class KlippodQuickTool extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const KlippodQuickTool({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: KlippodUi.borderMd,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: KlippodUi.borderMd,
                ),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Kartu aksi utama — satu tujuan jelas.
class KlippodHeroButton extends StatelessWidget {
  final String label;
  final String? subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final bool loading;

  const KlippodHeroButton({
    super.key,
    required this.label,
    this.subtitle,
    required this.icon,
    required this.onTap,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: KlippodUi.borderMd,
      child: InkWell(
        onTap: loading ? null : onTap,
        borderRadius: KlippodUi.borderMd,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.06),
                  borderRadius: KlippodUi.borderSm,
                ),
                child: loading
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.black54,
                        ),
                      )
                    : Icon(icon, color: Colors.black87, size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: Colors.black,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: Colors.black54),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_rounded,
                color: Colors.black.withValues(alpha: 0.35),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tile ala Settings/iOS — icon, judul, satu baris deskripsi, chevron.
class KlippodToolTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color? iconColor;

  const KlippodToolTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surface,
      borderRadius: KlippodUi.borderMd,
      child: InkWell(
        onTap: onTap,
        borderRadius: KlippodUi.borderMd,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: (iconColor ?? AppTheme.accent).withValues(alpha: 0.14),
                  borderRadius: KlippodUi.borderSm,
                ),
                child: Icon(
                  icon,
                  size: 22,
                  color: iconColor ?? AppTheme.accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: Colors.white.withValues(alpha: 0.28),
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class KlippodTag extends StatelessWidget {
  final String label;
  final bool accent;

  const KlippodTag({super.key, required this.label, this.accent = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: accent
            ? AppTheme.accentSoft
            : Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: accent ? AppTheme.accent : Colors.white70,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class KlippodEditorDock extends StatelessWidget {
  final List<KlippodDockItem> leading;
  final KlippodDockPrimary? primary;
  final List<KlippodDockItem> trailing;

  const KlippodEditorDock({
    super.key,
    required this.leading,
    this.primary,
    this.trailing = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border(top: BorderSide(color: AppTheme.separator)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < leading.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(child: leading[i]),
          ],
          if (primary != null) ...[
            const SizedBox(width: 6),
            primary!,
            const SizedBox(width: 6),
          ],
          for (var i = 0; i < trailing.length; i++) ...[
            const SizedBox(width: 4),
            Expanded(child: trailing[i]),
          ],
        ],
      ),
    );
  }
}

/// Tombol utama di tengah dock — satu tap ke render/ekspor.
class KlippodDockPrimary extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const KlippodDockPrimary({
    super.key,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 88,
      child: Material(
        color: AppTheme.accentStrong,
        borderRadius: KlippodUi.borderMd,
        child: InkWell(
          onTap: onTap,
          borderRadius: KlippodUi.borderMd,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 26,
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class KlippodDockItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const KlippodDockItem({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: KlippodUi.borderSm,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: Colors.white.withValues(alpha: 0.88)),
              const SizedBox(height: 4),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
