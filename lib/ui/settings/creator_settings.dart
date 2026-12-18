import '../design/klippod_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../../utils/api_key_link.dart';

class CreatorSettings extends StatefulWidget {
  const CreatorSettings({super.key});
  @override
  State<CreatorSettings> createState() => _Settings();
}

class _Settings extends State<CreatorSettings> {
  final account = TextEditingController(), token = TextEditingController();
  static const p = FlutterSecureStorage();
  bool expanded = false, saving = false;
  bool one = false, linked = false, ready = false;
  @override
  void initState() {
    super.initState();
    read();
  }

  Future<void> read() async {
    final id = await p.read(key: 'cfAccount'),
        key = await p.read(key: 'cfToken'),
        mode = await p.read(key: 'transcribeOne');
    if (!mounted) return;
    setState(() {
      ready = true;
      account.text = id ?? '';
      token.text = key ?? '';
      linked = token.text.isNotEmpty;
      one = mode == 'true';
    });
  }

  @override
  void dispose() {
    account.dispose();
    token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ready) return const SizedBox.shrink();
    return Column(
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Gemini Transcribe 1'),
          subtitle: const Text('Waktu per kata · perlu key Gemini'),
          value: one,
          onChanged: (v) async {
            await p.write(key: 'transcribeOne', value: v.toString());
            if (mounted)
              setState(() {
                one = v;
              });
          },
        ),
        DecoratedBox(
          decoration: KlippodUi.surfaceDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                leading: Icon(
                  linked ? Icons.check_circle_outline : Icons.vpn_key_outlined,
                ),
                title: const Text('Cloudflare Workers AI'),
                subtitle: Text(
                  linked
                      ? 'Gemma & FLUX · tersimpan'
                      : 'Gemma & FLUX · belum diatur',
                ),
                trailing: Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                ),
                onTap: () => setState(() => expanded = !expanded),
              ),
              if (expanded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Izin token: Workers AI Read dan Edit',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('cloudflare-account'),
                        maxLines: 1,
                        enabled: !saving,
                        textInputAction: TextInputAction.next,
                        controller: account,
                        decoration: const InputDecoration(
                          labelText: 'Account ID',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('cloudflare-token'),
                        maxLines: 1,
                        enabled: !saving,
                        controller: token,
                        obscureText: true,
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'API Token',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          TextButton(
                            onPressed: () => openApiKeyLink(
                              context,
                              'https://dash.cloudflare.com/profile/api-tokens',
                            ),
                            child: const Text('Buat token'),
                          ),
                          FilledButton(
                            onPressed: saving
                                ? null
                                : () async {
                                    final id = account.text.trim(),
                                        t = token.text.trim();
                                    final messenger = ScaffoldMessenger.of(
                                      context,
                                    );
                                    if ((id.isNotEmpty || t.isNotEmpty) &&
                                        (!RegExp(
                                              r'^[a-fA-F0-9]{32}$',
                                            ).hasMatch(id) ||
                                            t.isEmpty)) {
                                      messenger.showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Isi Account ID 32 karakter dan token, atau kosongkan keduanya.',
                                          ),
                                        ),
                                      );
                                      return;
                                    }
                                    FocusScope.of(context).unfocus();
                                    setState(() => saving = true);
                                    try {
                                      await p.write(
                                        key: 'cfAccount',
                                        value: id,
                                      );
                                      await p.write(key: 'cfToken', value: t);
                                      if (!mounted) return;
                                      setState(() {
                                        linked = t.isNotEmpty;
                                        expanded = false;
                                      });
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            t.isEmpty
                                                ? 'Token dihapus'
                                                : 'Cloudflare tersimpan',
                                          ),
                                        ),
                                      );
                                    } catch (_) {
                                      if (mounted)
                                        messenger.showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Gagal menyimpan pengaturan Cloudflare.',
                                            ),
                                          ),
                                        );
                                    } finally {
                                      if (mounted)
                                        setState(() => saving = false);
                                    }
                                  },
                            child: Text(saving ? 'Menyimpan…' : 'Simpan'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
