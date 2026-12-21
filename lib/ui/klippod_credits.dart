import 'dart:async';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../services/klippod_ai.dart';

String balanceText(int? s) =>
    s == null ? 'Cek saldo' : '${s ~/ 60} menit ${s % 60} dtk';
String rupiah(int n) => n < 1000
    ? 'Rp$n'
    : 'Rp${n ~/ 1000}.${(n % 1000).toString().padLeft(3, '0')}';

Future<void> offerKlippodAi(BuildContext context, bool Function() ready) async {
  final ai = KlippodAi.instance;
  if (ai.storageUnavailable) return;
  if (ai.connected) {
    if (ai.seconds == null) {
      try {
        await ai.balance();
      } catch (_) {
        if (!ai.expired) return;
      }
    }
    if (ai.connected && (!ai.enabled || (ai.seconds ?? 0) > 0)) return;
  }
  final exhausted = ai.connected;
  try {
    final info = await PackageInfo.fromPlatform();
    final prefs = await SharedPreferences.getInstance();
    final key = exhausted ? 'ai.empty' : 'ai.offer';
    final version = '${info.version}+${info.buildNumber}';
    if ((!ai.expired && prefs.getString(key) == version) ||
        !context.mounted ||
        !ready() ||
        ModalRoute.of(context)?.isCurrent != true ||
        ai.connected != exhausted)
      return;
    final dialog = showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.auto_awesome),
        title: Text(
          exhausted
              ? 'Menit AI habis'
              : ai.expired
              ? 'Masuk lagi ke Klippod AI'
              : 'Klip otomatis tanpa API key',
        ),
        content: Text(
          exhausted
              ? 'Isi ulang atau matikan penggunaan menit untuk memakai AI sendiri.'
              : 'Masuk dengan email dan beli paket menit untuk transkripsi dan pencarian momen. Paket AI dijual terpisah. Kamu tetap bisa memakai API key atau model sendiri.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Nanti'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(exhausted ? 'Atur menit' : 'Masuk dengan email'),
          ),
        ],
      ),
    );
    await prefs.setString(key, version);
    if (await dialog == true && context.mounted && ready()) {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const CreditPage()));
    }
  } catch (_) {
    /* Optional offer must never delay access to the editor. */
  }
}

class CreditTile extends StatelessWidget {
  const CreditTile({super.key});
  @override
  Widget build(BuildContext context) {
    final ai = KlippodAi.instance;
    return ListenableBuilder(
      listenable: ai,
      builder: (context, _) => ListTile(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: .35),
          ),
        ),
        leading: Icon(
          Icons.auto_awesome,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: Text(
          ai.enabled ? 'Klippod AI aktif' : 'Klippod AI',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          ai.storageUnavailable
              ? 'Sesi belum terbaca · ketuk untuk coba lagi'
              : ai.connected
              ? balanceText(ai.seconds)
              : 'Klip otomatis tanpa API key',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          if (ai.storageUnavailable) await ai.restore();
          if (!context.mounted || ai.storageUnavailable) return;
          await Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const CreditPage()));
        },
      ),
    );
  }
}

class CreditPage extends StatefulWidget {
  final KlippodAi? service;
  const CreditPage({super.key, this.service});
  @override
  State<CreditPage> createState() => _CreditState();
}

class _CreditState extends State<CreditPage> {
  late final ai = widget.service ?? KlippodAi.instance;
  final email = TextEditingController(), otp = TextEditingController();
  String? error, intent;
  bool sent = false, busy = false;
  JsonData data = {};
  Timer? poll;
  @override
  void initState() {
    super.initState();
    if (ai.connected) unawaited(run(refresh));
  }

  @override
  void dispose() {
    poll?.cancel();
    email.dispose();
    otp.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } catch (e) {
      error = e is AiProblem
          ? e.toString()
          : 'Gagal memuat. Periksa koneksi dan coba lagi.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    await ai.balance();
    await checkout('status');
  }

  Future<void> checkout(String step, [int? minutes]) async {
    poll?.cancel();
    final result = await ai.request(
      'qris',
      body: {
        'action': step,
        'minutes': minutes,
        'total': data['total'],
        'id': step == 'pay' ? intent : data['id'],
      },
    );
    if (!mounted) return;
    data = result;
    if (data['state'] == 'quote') intent = ai.newId();
    if (['processing', 'pending', 'checking'].contains(data['state'])) {
      poll = Timer(
        const Duration(seconds: 7),
        () => run(() => checkout('status')),
      );
    }
    if (data['state'] == 'paid') await ai.balance();
  }

  Widget button(String label, Future<void> Function() task) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: FilledButton(
      onPressed: busy ? null : () => run(task),
      child: Text(label),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final state = data['state'];
    final qr = data['qr'];
    return Scaffold(
      appBar: AppBar(title: const Text('Klippod AI')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: ai,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                ai.connected
                    ? balanceText(ai.seconds)
                    : 'Satu saldo untuk dua perangkat',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              if (!ai.connected) ...[
                const Text(
                  'Masuk dengan email pembelian yang sama seperti di Desktop. API key pribadi tetap bisa dipakai tanpa masuk.',
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: email,
                  enabled: !sent && !busy,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email pembelian',
                  ),
                ),
                if (sent) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: otp,
                    maxLength: 6,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    decoration: const InputDecoration(
                      labelText: 'Kode email · berlaku 5 menit',
                    ),
                  ),
                  button('Masuk', () async {
                    await ai.login(email.text.trim(), otp.text.trim());
                    if (!mounted) return;
                    otp.clear();
                    sent = false;
                    await checkout('status');
                  }),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            sent = false;
                            otp.clear();
                          }),
                    child: const Text('Ganti email atau kirim ulang'),
                  ),
                ] else
                  button('Kirim kode', () async {
                    await ai.request(
                      'code',
                      body: {'email': email.text.trim()},
                    );
                    sent = true;
                  }),
              ] else ...[
                if (data['email'] != null) Text(data['email']),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Gunakan menit Klippod AI'),
                  value: ai.enabled,
                  onChanged: busy || ai.running
                      ? null
                      : (v) => run(() => ai.use(v)),
                ),
                const Text(
                  'Untuk transkripsi dan momen otomatis dari YouTube atau galeri. Saldo dipotong sesuai audio yang berhasil ditranskrip. Cari klip lagi hanya membaca transkrip tanpa memotong menit. Matikan untuk memakai API key atau model sendiri.',
                ),
                if (ai.seconds == 0)
                  const Text(
                    'Saldo habis. Isi ulang atau matikan penggunaan menit.',
                  ),
                const Divider(height: 32),
                if (state == 'select') ...[
                  Text(
                    'Isi ulang dengan QRIS',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final p in data['plans'])
                    Card(
                      child: ListTile(
                        title: Text("${p['minutes']} menit"),
                        trailing: Text(rupiah(p['price'])),
                        onTap: busy
                            ? null
                            : () => run(() => checkout('quote', p['minutes'])),
                      ),
                    ),
                ] else if (state == 'quote') ...[
                  Text("${data['minutes']} menit · ${rupiah(data['price'])}"),
                  Text("Biaya QRIS ${rupiah(data['total'] - data['price'])}"),
                  button(
                    'Buat QRIS · ${rupiah(data['total'])}',
                    () => checkout('pay', data['minutes']),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => run(() => checkout('status')),
                    child: const Text('Kembali'),
                  ),
                ] else if (state == 'pending' && qr is String) ...[
                  Text(
                    'Bayar ${rupiah(data['total'])} · hingga ${TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(data['expires'])).format(context)}',
                  ),
                  Center(
                    child: QrImageView(
                      data: qr,
                      size: 254,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const Text(
                    'Pindai atau simpan tangkapan layar untuk dibuka dari galeri aplikasi pembayaran. Saldo diperbarui otomatis.',
                  ),
                ] else if (state == 'paid')
                  const Text('Pembayaran berhasil. Saldo sudah diperbarui.')
                else if (state == 'processing' || state == 'checking')
                  const Text('Menunggu konfirmasi pembayaran…')
                else if (state != null)
                  const Text(
                    'Transaksi berakhir. Periksa saldo sebelum membuat QRIS baru.',
                  ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          if (state == 'paid' ||
                              state == 'expired' ||
                              state == 'failed')
                            data = {};
                          await refresh();
                        }),
                  child: const Text('Periksa saldo dan pembayaran'),
                ),
                TextButton(
                  onPressed: busy || ai.running
                      ? null
                      : () => run(() async {
                          poll?.cancel();
                          data = {};
                          sent = false;
                          await ai.logout();
                        }),
                  child: const Text('Keluar'),
                ),
              ],
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
