import 'package:klippod/ui/klippod_credits.dart';
import 'dart:io';
import '../youtube/direct_insights.dart';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/project_thumbnail_service.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/config/product_flavor.dart';
import 'package:klippod/utils/api_key_link.dart';

const communityChatUrl =
    'https://wa.me/6285190890556?text=Halo%2C%20mau%20join%20group%20komunitas%20Klippod';

const _tutorialId = 'hpMB5Is4wDQ';
const _androidTutorialUrl = 'https://www.youtube.com/watch?v=$_tutorialId';

class HomeLandingPage extends StatelessWidget {
  final ClipFormState state;
  final VoidCallback onCreateVideo;
  final VoidCallback onOpenAutomatic;
  final VoidCallback? onOpenPreset;
  final ValueChanged<RecentProject> onOpenProject;
  final ValueChanged<RecentProject> onDeleteProject;
  final VoidCallback onOpenPaywall;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSplit;
  final VoidCallback onOpenDualSplit;
  final VoidCallback onOpenThreadTools;
  final VoidCallback? onOpenChannel;
  final ValueChanged<String> onSubmitYoutube;
  final bool busyPicking;

  const HomeLandingPage({
    super.key,
    required this.state,
    required this.onCreateVideo,
    required this.onOpenAutomatic,
    this.onOpenPreset,
    required this.onOpenProject,
    required this.onDeleteProject,
    required this.onOpenPaywall,
    required this.onOpenSettings,
    required this.onOpenSplit,
    required this.onOpenDualSplit,
    required this.onOpenThreadTools,
    this.onOpenChannel,
    required this.onSubmitYoutube,
    this.busyPicking = false,
  });

  @override
  Widget build(BuildContext context) {
    final projects = state.recentProjects;

    return AbsorbPointer(
      absorbing: busyPicking,
      child: CustomScrollView(
        physics: busyPicking
            ? const NeverScrollableScrollPhysics()
            : const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
        slivers: [
          SliverToBoxAdapter(child: _HomeTopBar(onSettings: onOpenSettings)),
          SliverToBoxAdapter(
            child: KlippodHomeHero(
              onUpload: onCreateVideo,
              onSubmitYoutube: ProductFlavor.isDirectApk
                  ? onSubmitYoutube
                  : null,
              onOpenChannel: ProductFlavor.isDirectApk ? onOpenChannel : null,
              loading: busyPicking,
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: KlippodQuickTool(
                      icon: Icons.content_cut_rounded,
                      label: 'Split',
                      color: const Color(0xFFE8A838),
                      onTap: onOpenSplit,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: KlippodQuickTool(
                      icon: Icons.videocam_rounded,
                      label: 'Cam',
                      color: AppTheme.accentStrong,
                      onTap: onOpenDualSplit,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: KlippodQuickTool(
                      icon: Icons.auto_awesome,
                      label: 'Template',
                      color: const Color(0xFF78A6FF),
                      onTap: onOpenAutomatic,
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (onOpenPreset != null) ...[
                    Expanded(
                      child: KlippodQuickTool(
                        icon: Icons.movie_filter_rounded,
                        label: 'Preset',
                        color: const Color(0xFFFF8AA9),
                        onTap: onOpenPreset!,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: KlippodQuickTool(
                      icon: Icons.forum_rounded,
                      label: 'Thread',
                      color: const Color(0xFFB388FF),
                      onTap: onOpenThreadTools,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child:Padding(padding:EdgeInsets.fromLTRB(20,14,20,0),child:CreditTile())),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: const TutorialCommunityRow(),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Proyek saya',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (projects.isNotEmpty)
                    Text(
                      '${projects.length}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ),
          if (projects.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: const _EmptyProjectState(),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final project = projects[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _ProjectCard(
                      project: project,
                      isActive:
                          state.localPath != null &&
                          project.localPath == state.localPath,
                      onTap: () => onOpenProject(project),
                      onDelete: () => onDeleteProject(project),
                    ),
                  );
                }, childCount: projects.length),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

class _HomeTopBar extends StatelessWidget {
  final VoidCallback onSettings;

  const _HomeTopBar({required this.onSettings});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Klippod',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.8,
                      ),
                    ),
                    if (ProductFlavor.isDirectApk) ...[
                      const SizedBox(width: 8),
                      const KlippodTag(label: 'Direct', accent: true),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (ProductFlavor.isDirectApk)
            IconButton(
              tooltip: 'Aktivitas saya',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ClipperDashboard()),
              ),
              icon: const Icon(Icons.bar_chart_rounded),
            ),
          IconButton(
            tooltip: 'Pengaturan',
            onPressed: onSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
    );
  }
}

class HomeScaffoldShell extends StatelessWidget {
  final Widget body;

  const HomeScaffoldShell({super.key, required this.body});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      body: Stack(
        children: [
          const KlippodBackdrop(),
          SafeArea(child: body),
        ],
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  final RecentProject project;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _ProjectCard({
    required this.project,
    required this.isActive,
    required this.onTap,
    required this.onDelete,
  });

  String _kindLabel(ProjectKind kind) => switch (kind) {
    ProjectKind.template => 'Template',
    ProjectKind.dualSplit => 'Dual split',
    ProjectKind.clip => 'Klip',
  };

  @override
  Widget build(BuildContext context) {
    final ratioText = project.ratio.label;
    final kindText = _kindLabel(project.kind);

    return Material(
      color: AppTheme.surface,
      borderRadius: KlippodUi.borderMd,
      child: InkWell(
        onTap: onTap,
        onLongPress: onDelete,
        borderRadius: KlippodUi.borderMd,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: KlippodUi.borderMd,
            border: Border.all(
              color: isActive
                  ? AppTheme.accent.withValues(alpha: 0.5)
                  : AppTheme.separator,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(15),
                ),
                child: SizedBox(
                  width: 104,
                  height: 68,
                  child: _ProjectThumbnail(
                    key: ValueKey(project.localPath ?? project.id),
                    project: project,
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        p.basename(project.title),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.titleSmall?.copyWith(fontSize: 14),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$kindText · $ratioText',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_horiz, size: 20),
                onSelected: (value) {
                  if (value == 'delete') onDelete();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'delete', child: Text('Hapus proyek')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyProjectState extends StatelessWidget {
  const _EmptyProjectState();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          SizedBox(
            width: 88,
            height: 66,
            child: Stack(
              alignment: Alignment.center,
              children: [
                for (final angle in [-.25, .25, 0.0])
                  Transform.rotate(
                    angle: angle,
                    alignment: const Alignment(0, 2.5),
                    child: Container(
                      width: 58,
                      height: 44,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: angle == 0
                            ? AppTheme.surfaceRaised
                            : AppTheme.surface,
                        border: Border.all(color: AppTheme.separator),
                      ),
                      child: angle == 0
                          ? const Icon(
                              Icons.play_arrow_rounded,
                              size: 30,
                              color: AppTheme.accentStrong,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Belum ada proyek',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 5),
          Text(
            'Klip yang kamu buat akan muncul di sini.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _ProjectThumbnail extends StatefulWidget {
  final RecentProject project;

  const _ProjectThumbnail({super.key, required this.project});

  @override
  State<_ProjectThumbnail> createState() => _ProjectThumbnailState();
}

class _ProjectThumbnailState extends State<_ProjectThumbnail> {
  String? _thumbPath;
  String? _loadedVideoPath;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ProjectThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.project.localPath != widget.project.localPath) {
      _load();
    }
  }

  Future<void> _load() async {
    final path = widget.project.localPath;
    if (path == null || path.isEmpty) {
      if (mounted) {
        setState(() {
          _thumbPath = null;
          _loadedVideoPath = null;
          _loading = false;
        });
      }
      return;
    }
    if (path == _loadedVideoPath && _thumbPath != null) return;
    if (mounted) setState(() => _loading = true);
    final thumb = await ProjectThumbnailService.instance.getThumbnailPath(path);
    if (!mounted || widget.project.localPath != path) return;
    setState(() {
      _thumbPath = thumb;
      _loadedVideoPath = path;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final path = _thumbPath;
    if (path == null || !File(path).existsSync()) {
      return ColoredBox(
        color: AppTheme.surfaceRaised,
        child: _loading
            ? const Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : Icon(
                Icons.videocam_outlined,
                color: Colors.white.withValues(alpha: 0.2),
              ),
      );
    }
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => ColoredBox(
        color: AppTheme.surfaceRaised,
        child: Icon(
          Icons.videocam_outlined,
          color: Colors.white.withValues(alpha: 0.2),
        ),
      ),
    );
  }
}

class TutorialCommunityRow extends StatelessWidget {
  const TutorialCommunityRow({super.key});
  @override
  Widget build(BuildContext context) {
    final border = RoundedRectangleBorder(
      borderRadius: KlippodUi.borderMd,
      side: BorderSide(color: AppTheme.accentStrong.withValues(alpha: .32)),
    );
    return LayoutBuilder(
      builder: (context, c) {
        final narrow = c.maxWidth < 350;
        final width = narrow ? 64.0 : 88.0;
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 10,
                child: Material(
                  color: AppTheme.accentSoft,
                  shape: border,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => openApiKeyLink(context, _androidTutorialUrl),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.asset(
                              'assets/tutorial/$_tutorialId.jpg',
                              width: width,
                              height: width * 9 / 16,
                              fit: BoxFit.cover,
                              excludeFromSemantics: true,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.play_circle_fill_rounded,
                                size: 36,
                                color: AppTheme.accentStrong,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Panduan Klippod',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Text(
                                  'Tonton di YouTube',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          if (!narrow)
                            const Icon(
                              Icons.open_in_new_rounded,
                              size: 16,
                              color: AppTheme.success,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: Material(
                  shape: border,
                  color: const Color(0xff123b30),
                  clipBehavior: Clip.antiAlias,
                  child: Tooltip(
                    message: 'Gabung komunitas Klippod di WhatsApp',
                    child: InkWell(
                      onTap: () => openApiKeyLink(context, communityChatUrl),
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Stack(
                            alignment: Alignment.center,
                            children: [
                              Icon(
                                Icons.chat_bubble_outline_rounded,
                                color: Color(0xff57ed96),
                                size: 27,
                              ),
                              Padding(
                                padding: EdgeInsets.only(bottom: 3),
                                child: Icon(
                                  Icons.phone_rounded,
                                  size: 14,
                                  color: Color(0xff57ed96),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 3),
                          FittedBox(
                            child: Text(
                              'Grup WA',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Color(0xff93f7bc),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
