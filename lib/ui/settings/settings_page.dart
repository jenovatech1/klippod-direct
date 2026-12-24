import 'package:klippod/ui/klippod_credits.dart';
import 'package:klippod/services/klippod_ai.dart';
import 'creator_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:klippod/config/product_flavor.dart';
import 'package:klippod/services/app_update_service.dart';
import 'package:klippod/services/ai_orchestrator.dart';
import 'package:klippod/services/gemini_service.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/services/openrouter_service.dart';
import 'package:klippod/services/openai_compatible_service.dart';
import 'package:klippod/services/social_prefs.dart';
import 'package:klippod/services/video_pipeline.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';
import 'package:klippod/ui/paywall/paywall_page.dart';
import 'package:klippod/ui/settings/project_defaults_studio_page.dart';
import 'package:klippod/ui/widgets/groq_quota_panel.dart';
import 'package:klippod/utils/ai_errors.dart';
import 'package:klippod/utils/api_key_link.dart';
import 'package:klippod/utils/gemini_links.dart';
import 'package:klippod/utils/groq_links.dart';
import 'package:klippod/ui/dialogs/app_update_sheet.dart';
import 'package:url_launcher/url_launcher.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late final TextEditingController _groqKeyController;
  late final TextEditingController _geminiKeyController;
  late final TextEditingController _openrouterKeyController;
  late final TextEditingController _openAiBaseController;
  late final TextEditingController _openAiKeyController;
  late final TextEditingController _openAiModelController;
  late final TextEditingController _dictController;
  late final TextEditingController _pexelsKeyController;
  late final TextEditingController _pixabayKeyController;
  late final TextEditingController _uploadPostKeyController;
  late final TextEditingController _uploadPostProfileController;
  late final TextEditingController _zernioKeyController;
  SocialPostProviderId _socialProvider = SocialPostProviderId.none;
  String? _savingWhich;
  double? _modelProgress;

  @override
  void initState() {
    super.initState();
    final state = ref.read(clipFormProvider);
    _groqKeyController = TextEditingController(text: state.groqApiKey);
    _geminiKeyController = TextEditingController(text: state.geminiApiKey);
    _openrouterKeyController = TextEditingController(
      text: state.openrouterApiKey,
    );
    _openAiBaseController = TextEditingController(
      text: state.openAiCompatibleBaseUrl,
    );
    _openAiKeyController = TextEditingController(
      text: state.openAiCompatibleApiKey,
    );
    _openAiModelController = TextEditingController(
      text: state.openAiCompatibleModel,
    );
    _dictController = TextEditingController(
      text: state.wordDictionary.join(', '),
    );
    _pexelsKeyController = TextEditingController(text: state.pexelsApiKey);
    _pixabayKeyController = TextEditingController(text: state.pixabayApiKey);
    _uploadPostKeyController = TextEditingController();
    _uploadPostProfileController = TextEditingController();
    _zernioKeyController = TextEditingController();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final social = await SocialPrefs().load();
      if (!mounted) return;
      setState(() {
        _socialProvider = social.provider;
        _uploadPostKeyController.text = social.uploadPostApiKey;
        _uploadPostProfileController.text = social.uploadPostProfile;
        _zernioKeyController.text = social.zernioApiKey;
      });
    });
  }

  @override
  void dispose() {
    _groqKeyController.dispose();
    _geminiKeyController.dispose();
    _openrouterKeyController.dispose();
    _openAiBaseController.dispose();
    _openAiKeyController.dispose();
    _openAiModelController.dispose();
    _dictController.dispose();
    _pexelsKeyController.dispose();
    _pixabayKeyController.dispose();
    _uploadPostKeyController.dispose();
    _uploadPostProfileController.dispose();
    _zernioKeyController.dispose();
    super.dispose();
  }

  Future<void> _installModel() async {
    setState(() => _modelProgress = 0);
    final notifier = ref.read(clipFormProvider.notifier);
    try {
      await ref
          .read(aiOrchestratorProvider)
          .localWhisper
          .install(
            onProgress: (progress, _) {
              if (mounted &&
                  (progress * 100).floor() !=
                      ((_modelProgress ?? 0) * 100).floor()) {
                setState(() => _modelProgress = progress);
              }
            },
          );
      await notifier.refreshLocalWhisperStatus();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Unduhan gagal: $error')));
      }
    } finally {
      if (mounted) setState(() => _modelProgress = null);
    }
  }

  Future<void> _saveGroq() async {
    final groqKey = _groqKeyController.text.trim();
    setState(() => _savingWhich = 'groq');
    try {
      if (groqKey.isNotEmpty) {
        await ref.read(groqServiceProvider).verifyApiKey(apiKey: groqKey);
      }
      final notifier = ref.read(clipFormProvider.notifier);
      notifier.setGroqApiKey(groqKey);
      await notifier.refreshAiProviders(
        groqService: ref.read(groqServiceProvider),
        geminiService: ref.read(geminiServiceProvider),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            groqKey.isEmpty ? 'Groq key dihapus.' : 'Groq key tersimpan.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = isAiInvalidKeyError(e)
          ? 'Groq API key tidak valid. Cek lagi key-nya.'
          : 'Groq: $e';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      if (mounted) setState(() => _savingWhich = null);
    }
  }

  Future<void> _saveGemini() async {
    final geminiKey = _geminiKeyController.text.trim();
    setState(() => _savingWhich = 'gemini');
    try {
      if (geminiKey.isNotEmpty) {
        await ref.read(geminiServiceProvider).verifyApiKey(apiKey: geminiKey);
      }
      final notifier = ref.read(clipFormProvider.notifier);
      notifier.setGeminiApiKey(geminiKey);
      await notifier.refreshAiProviders(
        groqService: ref.read(groqServiceProvider),
        geminiService: ref.read(geminiServiceProvider),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            geminiKey.isEmpty ? 'Gemini key dihapus.' : 'Gemini key tersimpan.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = isAiInvalidKeyError(e)
          ? 'Gemini API key tidak valid. Cek lagi key-nya.'
          : 'Gemini: $e';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      if (mounted) setState(() => _savingWhich = null);
    }
  }

  Future<void> _saveOpenrouter() async {
    final openrouterKey = _openrouterKeyController.text.trim();
    setState(() => _savingWhich = 'openrouter');
    try {
      if (openrouterKey.isNotEmpty) {
        await ref
            .read(openRouterServiceProvider)
            .verifyApiKey(apiKey: openrouterKey);
      }
      ref.read(clipFormProvider.notifier).setOpenrouterApiKey(openrouterKey);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            openrouterKey.isEmpty
                ? 'OpenRouter key dihapus.'
                : 'OpenRouter key tersimpan.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('OpenRouter: $e')));
    } finally {
      if (mounted) setState(() => _savingWhich = null);
    }
  }

  Future<void> _savePexels() async {
    final pexelsKey = _pexelsKeyController.text.trim();
    ref.read(clipFormProvider.notifier).setPexelsApiKey(pexelsKey);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          pexelsKey.isEmpty ? 'Pexels key dihapus.' : 'Pexels key tersimpan.',
        ),
      ),
    );
  }

  Future<void> _savePixabay() async {
    final pixabayKey = _pixabayKeyController.text.trim();
    ref.read(clipFormProvider.notifier).setPixabayApiKey(pixabayKey);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          pixabayKey.isEmpty
              ? 'Pixabay key dihapus.'
              : 'Pixabay key tersimpan.',
        ),
      ),
    );
  }

  Future<void> _saveSocial() async {
    final missingUpload =
        _socialProvider == SocialPostProviderId.uploadPost &&
        (_uploadPostKeyController.text.trim().isEmpty ||
            _uploadPostProfileController.text.trim().isEmpty);
    final missingZernio =
        _socialProvider == SocialPostProviderId.zernio &&
        _zernioKeyController.text.trim().isEmpty;
    if (missingUpload || missingZernio) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            missingUpload
                ? 'Isi API key dan profil Upload-Post.'
                : 'Isi API key Zernio.',
          ),
        ),
      );
      return;
    }
    setState(() => _savingWhich = 'social');
    try {
      await SocialPrefs().save(
        SocialPostSettings(
          provider: _socialProvider,
          uploadPostApiKey: _uploadPostKeyController.text.trim(),
          uploadPostProfile: _uploadPostProfileController.text.trim(),
          zernioApiKey: _zernioKeyController.text.trim(),
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Auto-post tersimpan.')));
    } finally {
      if (mounted) setState(() => _savingWhich = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final purchase = ref.watch(purchaseNotifierProvider);
    final state = ref.watch(clipFormProvider);
    final hasGroq = state.groqApiKey.isNotEmpty;
    final hasGemini = state.geminiApiKey.isNotEmpty;

    final bottomPad = MediaQuery.paddingOf(context).bottom;
    Widget page(String id, List<Widget> children) => ListView(
      key: PageStorageKey(id),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + bottomPad),
      children: children,
    );
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Pengaturan'),
          actions:[TextButton.icon(onPressed:()=>Navigator.of(context).push(MaterialPageRoute(builder:(_)=>const CreditPage())),icon:const Icon(Icons.auto_awesome),label:const Text('Klippod AI'))],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Klip & AI'),
              Tab(text: 'Integrasi'),
              Tab(text: 'Aplikasi'),
            ],
          ),
        ),
        body: Stack(
          children: [
            const KlippodBackdrop(),
            TabBarView(
              children: [
                page('clip', [
                  Container(
                    decoration: KlippodUi.surfaceDecoration(),
                    child: ListTile(
                      leading: const Icon(Icons.tune_rounded),
                      title: const Text('Default proyek'),
                      subtitle: const Text(
                        'Layout, subtitle, judul dan overlay',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ProjectDefaultsStudioPage(),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Subtitle otomatis',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    KlippodAi.instance.enabled ? 'Klippod AI aktif · saldo bersama Desktop' : hasGroq || hasGemini || state.localWhisperReady
                        ? 'Siap digunakan'
                        : 'Pilih satu untuk memakai subtitle otomatis. Klip manual bisa tanpa AI.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  _ApiKeyCard(
                    title: 'Groq API key',
                    subtitle: 'Free standar · 30 menit audio/jam, 120 menit/hari per model.',
                    hint: 'gsk_...',
                    controller: _groqKeyController,
                    hasKey: hasGroq,
                    saving: _savingWhich == 'groq',
                    onGetKey: () => openGroqApiKeys(context),
                    onSave: _saveGroq,
                  ),
                  if (state.lastGroqUsage != null) ...[
                    const SizedBox(height: 12),
                    GroqQuotaPanel(usage: state.lastGroqUsage),
                  ],
                  const SizedBox(height: 12),
                  _ApiKeyCard(
                    title: 'Gemini API key',
                    subtitle:
                        'Subtitle, terjemahan dan analisis video YouTube.',
                    hint: 'AQ.… / AIza…',
                    controller: _geminiKeyController,
                    hasKey: hasGemini,
                    saving: _savingWhich == 'gemini',
                    onGetKey: () => openGeminiApiKeys(context),
                    onSave: _saveGemini,
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    leading: const Icon(Icons.offline_bolt_outlined),
                    title: const Text('Whisper di perangkat'),
                    subtitle: Text(
                      state.localWhisperReady
                          ? 'Model terpasang'
                          : _modelProgress == null
                          ? 'Opsional · unduhan 142 MB'
                          : 'Mengunduh ${(_modelProgress! * 100).round()}%',
                    ),
                    trailing: state.localWhisperReady
                        ? const Icon(
                            Icons.check_circle_outline,
                            color: AppTheme.success,
                          )
                        : TextButton(
                            onPressed: _modelProgress == null
                                ? _installModel
                                : null,
                            child: const Text('Unduh'),
                          ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Pencarian momen',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    'Opsional',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  const CreatorSettings(),
                  _ApiKeyCard(
                    title: 'OpenRouter API key',
                    subtitle: 'Opsional · alternatif untuk mencari momen.',
                    hint: 'sk-or-...',
                    controller: _openrouterKeyController,
                    hasKey: state.openrouterApiKey.isNotEmpty,
                    saving: _savingWhich == 'openrouter',
                    onGetKey: () =>
                        openApiKeyLink(context, OpenRouterService.keysUrl),
                    onSave: _saveOpenrouter,
                  ),
                  ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue:
                          state.openrouterApiKey.isEmpty &&
                              OpenRouterService.isOpenRouterClipModel(
                                state.selectedClipModel,
                              )
                          ? GroqService.defaultClipPlanningModel
                          : GroqService.normalizeClipModelId(
                              state.selectedClipModel,
                            ),
                      decoration: const InputDecoration(
                        labelText: 'Model cari hook',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(value:'cf-gemma',child:Text('Gemma 4 · Cloudflare')),for (final id in GroqService.clipModelFallbackChain)
                          DropdownMenuItem(
                            value: id,
                            child: Text(
                              id.contains('/') ? id.split('/').last : id,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        if (state.openrouterApiKey.isNotEmpty)
                          const DropdownMenuItem(
                            value: OpenRouterService.clipModelId,
                            child: Text('OpenRouter (free auto)'),
                          ),
                        const DropdownMenuItem(
                          value: GroqService.ownAiClipModelId,
                          child: Text('AI sendiri (Gemini di YouTube · khusus link YT)'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        ref
                            .read(clipFormProvider.notifier)
                            .setSelectedClipModel(value);
                      },
                    ),
                  ],
                  ExpansionTile(
                    key: const PageStorageKey('endpoint'),
                    title: const Text('Endpoint khusus'),
                    subtitle: const Text('Opsional · model pencari momen'),
                    children: [
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Pakai endpoint custom'),
                        value: state.useOpenAiCompatible,
                        onChanged: (v) => ref
                            .read(clipFormProvider.notifier)
                            .setOpenAiCompatible(enabled: v),
                      ),
                      TextField(
                        key: const PageStorageKey('_openAiBaseController'),
                        controller: _openAiBaseController,
                        decoration: const InputDecoration(
                          labelText: 'Base URL',
                          hintText: 'https://openrouter.ai/api/v1',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        key: const PageStorageKey('_openAiKeyController'),
                        controller: _openAiKeyController,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'API key',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        key: const PageStorageKey('_openAiModelController'),
                        controller: _openAiModelController,
                        decoration: const InputDecoration(
                          labelText: 'Model',
                          hintText: 'openai/gpt-4o-mini',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          FilledButton.tonal(
                            onPressed: () {
                              ref
                                  .read(clipFormProvider.notifier)
                                  .setOpenAiCompatible(
                                    baseUrl: _openAiBaseController.text.trim(),
                                    apiKey: _openAiKeyController.text.trim(),
                                    model: _openAiModelController.text.trim(),
                                    enabled: true,
                                  );
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Endpoint disimpan.'),
                                ),
                              );
                            },
                            child: const Text('Simpan'),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () async {
                              try {
                                final msg =
                                    await const OpenAiCompatibleService()
                                        .testConnection(
                                          baseUrl: _openAiBaseController.text
                                              .trim(),
                                          apiKey: _openAiKeyController.text
                                              .trim(),
                                          model: _openAiModelController.text
                                              .trim(),
                                        );
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(
                                  context,
                                ).showSnackBar(SnackBar(content: Text(msg)));
                              } catch (e) {
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Gagal: $e')),
                                );
                              }
                            },
                            child: const Text('Tes koneksi'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Kamus kata',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Nama / ejaan khusus untuk Whisper & Gemini. Pisahkan dengan koma.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const PageStorageKey('_dictController'),
                    controller: _dictController,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      hintText: 'Jenovatech, Klippod, …',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.tonal(
                      onPressed: () {
                        final words = _dictController.text
                            .split(RegExp('[,\\n]'))
                            .map((e) => e.trim())
                            .where((e) => e.isNotEmpty)
                            .toList();
                        ref
                            .read(clipFormProvider.notifier)
                            .setWordDictionary(words);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Kamus: ${words.length} kata disimpan.',
                            ),
                          ),
                        );
                      },
                      child: const Text('Simpan kamus'),
                    ),
                  ),
                ]),
                page('integrations', [
                  Text(
                    'Media stok',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Opsional untuk B-roll dan gambar thread.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  _ApiKeyCard(
                    title: 'Pixabay API key',
                    subtitle: 'Sumber utama foto dan video stok.',
                    hint: 'Pixabay API key',
                    controller: _pixabayKeyController,
                    hasKey: state.pixabayApiKey.isNotEmpty,
                    onGetKey: () => openApiKeyLink(
                      context,
                      'https://pixabay.com/api/docs/',
                    ),
                    onSave: _savePixabay,
                  ),
                  if (state.pexelsApiKey.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _ApiKeyCard(
                      title: 'Pexels API key',
                      subtitle: 'Cadangan jika Pixabay tidak tersedia. Pendaftaran key baru sedang ditutup.',
                      hint: 'Pexels API key',
                      controller: _pexelsKeyController,
                      hasKey: true,
                      onSave: _savePexels,
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    'Auto-post',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Opsional · pilih layanan untuk mengirim thread.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<SocialPostProviderId>(
                    initialValue: _socialProvider,
                    decoration: const InputDecoration(
                      labelText: 'Provider',
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: SocialPostProviderId.none,
                        child: Text('Tidak aktif'),
                      ),
                      DropdownMenuItem(
                        value: SocialPostProviderId.uploadPost,
                        child: Text('Upload-Post'),
                      ),
                      DropdownMenuItem(
                        value: SocialPostProviderId.zernio,
                        child: Text('Zernio'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _socialProvider = v);
                    },
                  ),
                  if (_socialProvider == SocialPostProviderId.uploadPost) ...[
                    const SizedBox(height: 8),
                    TextField(
                      key: const PageStorageKey('_uploadPostKeyController'),
                      controller: _uploadPostKeyController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'API key · wajib',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const PageStorageKey('_uploadPostProfileController'),
                      controller: _uploadPostProfileController,
                      decoration: const InputDecoration(
                        labelText: 'Profil Upload-Post · wajib',
                        isDense: true,
                      ),
                    ),
                  ],
                  if (_socialProvider == SocialPostProviderId.zernio) ...[
                    const SizedBox(height: 8),
                    TextField(
                      key: const PageStorageKey('_zernioKeyController'),
                      controller: _zernioKeyController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'API key · wajib',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _savingWhich == 'social' ? null : _saveSocial,
                      child: _savingWhich == 'social'
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Simpan'),
                    ),
                  ),
                ]),
                page('app', [
                  if (ProductFlavor.isDirectApk)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: KlippodUi.surfaceDecoration(),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.verified_rounded,
                            color: AppTheme.accentStrong,
                            size: 22,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Pro aktif',
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Lisensi APK Direct — ekspor tanpa watermark.',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          const KlippodTag(label: 'Direct', accent: true),
                        ],
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: KlippodUi.surfaceDecoration(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Klippod Pro',
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                              ),
                              KlippodTag(
                                label: purchase.hasEntitlement
                                    ? 'Aktif'
                                    : 'Gratis',
                                accent: purchase.hasEntitlement,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            purchase.hasEntitlement
                                ? 'Ekspor tanpa watermark.'
                                : 'Upgrade untuk simpan ke galeri tanpa watermark.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const PaywallPage(),
                                ),
                              );
                            },
                            icon: const Icon(Icons.workspace_premium_outlined),
                            label: Text(
                              purchase.hasEntitlement
                                  ? 'Kelola Pro'
                                  : 'Upgrade',
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: KlippodUi.surfaceDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Lainnya',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            try {
                              final svc = AppUpdateService();
                              final info = await svc.check(ignoreSnooze: true);
                              if (!context.mounted) return;
                              if (info == null) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Belum ada pembaruan.'),
                                  ),
                                );
                                return;
                              }
                              await showAppUpdateSheet(
                                context,
                                info: info,
                                service: svc,
                              );
                            } catch (e) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Gagal cek update: $e')),
                              );
                            }
                          },
                          icon: const Icon(Icons.system_update_alt_rounded),
                          label: const Text('Cek update'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final uri = Uri.parse(
                              'https://jenovatech1.github.io/Klippod/privacy_policy.html',
                            );
                            // ignore: deprecated_member_use — keep simple launch
                            try {
                              await launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                              );
                            } catch (_) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Tidak bisa membuka kebijakan privasi.',
                                  ),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.privacy_tip_outlined),
                          label: const Text('Kebijakan privasi'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: state.rendering
                              ? null
                              : () async {
                                  try {
                                    final n = await ref
                                        .read(videoPipelineProvider)
                                        .cleanOutputCache();
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          n > 0
                                              ? 'Cache dibersihkan ($n item). Sumber dan hasil video tetap disimpan.'
                                              : 'Tidak ada cache untuk dibersihkan.',
                                        ),
                                      ),
                                    );
                                  } catch (e) {
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Gagal membersihkan cache: $e',
                                        ),
                                      ),
                                    );
                                  }
                                },
                          icon: const Icon(Icons.cleaning_services_outlined),
                          label: const Text('Bersihkan cache render'),
                        ),
                      ],
                    ),
                  ),
                ]),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ApiKeyCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String hint;
  final TextEditingController controller;
  final bool hasKey;
  final VoidCallback? onGetKey;
  final VoidCallback onSave;
  final bool saving;

  const _ApiKeyCard({
    required this.title,
    required this.subtitle,
    required this.hint,
    required this.controller,
    required this.hasKey,
    this.onGetKey,
    required this.onSave,
    this.saving = false,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: KlippodUi.surfaceDecoration(),
      child: ExpansionTile(
        key: PageStorageKey(title),
        title: Text(title.replaceAll(' API key', '')),
        subtitle: Text(hasKey ? 'Key tersimpan' : 'Belum diisi'),
        leading: Icon(
          hasKey ? Icons.check_circle_outline_rounded : Icons.vpn_key_outlined,
          color: hasKey ? AppTheme.success : null,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          TextField(
            key: PageStorageKey('field-$title'),
            controller: controller,
            obscureText: true,
            decoration: InputDecoration(
              hintText: hint,
              prefixIcon: const Icon(Icons.vpn_key_outlined),
              suffixIcon: hasKey
                  ? const Icon(Icons.check_circle, color: AppTheme.success)
                  : null,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (onGetKey != null) Expanded(
                child: OutlinedButton.icon(
                  onPressed: onGetKey,
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Ambil API key'),
                ),
              ),
              if (onGetKey != null) const SizedBox(width: 8) else const Spacer(),
              FilledButton(
                onPressed: saving ? null : onSave,
                child: saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Simpan'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
