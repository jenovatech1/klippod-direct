import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:klippod/services/purchase_service.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';

class PaywallPage extends ConsumerStatefulWidget {
  const PaywallPage({super.key});

  @override
  ConsumerState<PaywallPage> createState() => _PaywallPageState();
}

class _PaywallPageState extends ConsumerState<PaywallPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final notifier = ref.read(purchaseNotifierProvider.notifier);
      notifier.refreshProducts();
      notifier.refreshPastPurchases();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(purchaseNotifierProvider);
    final notifier = ref.read(purchaseNotifierProvider.notifier);
    final monthly = _findProduct(state, kMonthlyProductId);
    final lifetime = _findProduct(state, kLifetimeProductId);
    final showLifetimeStatusOnly = state.lifetimeActive;
    final showMonthlyUpgrade = state.monthlyActive && !state.lifetimeActive;

    return Scaffold(
      appBar: AppBar(title: const Text('Klippod Pro')),
      body: Stack(
        children: [
          const KlippodBackdrop(),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                _PaywallHero(hasEntitlement: state.hasEntitlement),
                const SizedBox(height: 16),
                if (state.loadingProducts &&
                    monthly == null &&
                    lifetime == null) ...[
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Column(
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text('Memuat harga dari Play Store…'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (state.error != null) ...[
                  _InlineError(message: state.error!),
                  const SizedBox(height: 16),
                ],
                if (showLifetimeStatusOnly)
                  _ActivePlanCard(state: state)
                else if (showMonthlyUpgrade) ...[
                  _ActivePlanCard(state: state),
                  const SizedBox(height: 14),
                  _PlanCard(
                    title: 'Upgrade ke Lifetime',
                    badge: 'Rekomendasi',
                    subtitle:
                        'Anda sudah aktif bulanan. Upgrade ini menghapus kebutuhan perpanjang dan menjadikan akses permanen.',
                    priceText: lifetime?.price ?? 'Memuat harga...',
                    highlight: true,
                    active: state.lifetimeActive,
                    busy: state.purchaseInProgressId == kLifetimeProductId,
                    icon: Icons.workspace_premium_outlined,
                    bullets: const [
                      'Sekali bayar untuk akses selamanya',
                      'Semua fitur tetap terbuka tanpa tagihan bulanan',
                      'Cocok kalau workflow Klippod sudah rutin dipakai',
                    ],
                    onPressed: lifetime != null ? () => notifier.buy(lifetime) : null,
                  ),
                ] else ...[
                  _PlanCard(
                    title: 'Bulanan',
                    badge: 'Fleksibel',
                    subtitle:
                        'Untuk creator yang ingin mulai cepat tanpa komitmen besar.',
                    priceText: monthly?.price ?? 'Memuat harga...',
                    highlight: !state.lifetimeActive,
                    active: state.monthlyActive,
                    busy: state.purchaseInProgressId == kMonthlyProductId,
                    icon: Icons.calendar_month_rounded,
                    bullets: const [
                      'Semua fitur editing dan render terbuka',
                      'Cocok untuk kebutuhan rutin bulanan',
                      'Restore otomatis lewat akun Play Store',
                    ],
                    onPressed: monthly != null ? () => notifier.buy(monthly) : null,
                  ),
                  const SizedBox(height: 14),
                  _PlanCard(
                    title: 'Lifetime',
                    badge: 'Best value',
                    subtitle:
                        'Sekali bayar untuk workflow jangka panjang tanpa mikir tagihan lagi.',
                    priceText: lifetime?.price ?? 'Memuat harga...',
                    highlight: true,
                    active: state.lifetimeActive,
                    busy: state.purchaseInProgressId == kLifetimeProductId,
                    icon: Icons.workspace_premium_outlined,
                    bullets: const [
                      'Akses permanen untuk semua fitur saat ini',
                      'Pilihan terbaik untuk editor yang serius',
                      'Tidak perlu perpanjang setiap bulan',
                    ],
                    onPressed: lifetime != null ? () => notifier.buy(lifetime) : null,
                  ),
                ],
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: state.restoring ? null : notifier.restore,
                  icon: const Icon(Icons.restore),
                  label: Text(
                    state.restoring
                        ? 'Memulihkan pembelian...'
                        : 'Pulihkan pembelian',
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: AppTheme.stroke),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.lifetimeActive
                            ? 'Akses lifetime aktif'
                            : state.monthlyActive
                                ? 'Akses bulanan aktif'
                                : 'Kenapa ini worth it?',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        state.lifetimeActive
                            ? 'Anda sudah membuka Klippod Pro dengan paket lifetime. Halaman ini sekarang hanya berfungsi sebagai status akses dan pusat restore.'
                            : state.monthlyActive
                                ? 'Langganan bulanan Anda aktif. Jika ingin berhenti memikirkan perpanjangan, Anda bisa upgrade ke lifetime di halaman ini.'
                                : 'Klippod dirancang untuk workflow cepat: pilih sumber, framing, subtitle, lalu render lokal. Harga diambil langsung dari Google Play, dan restore akan mengikuti akun yang sama.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  ProductDetails? _findProduct(PurchaseState state, String id) {
    try {
      return state.products.firstWhere((p) => p.id == id);
    } catch (_) {
      return null;
    }
  }
}

class _PaywallHero extends StatelessWidget {
  final bool hasEntitlement;

  const _PaywallHero({required this.hasEntitlement});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: KlippodUi.surfaceDecoration(
        highlighted: hasEntitlement,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KlippodTag(
            label: hasEntitlement ? 'Aktif' : 'Klippod Pro',
            accent: true,
          ),
          const SizedBox(height: 14),
          Text(
            'Ekspor tanpa watermark',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'Buka simpan ke galeri, share, dan render penuh. Editor & preview tetap gratis.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final String title;
  final String badge;
  final String subtitle;
  final String priceText;
  final bool highlight;
  final bool active;
  final bool busy;
  final IconData icon;
  final List<String> bullets;
  final VoidCallback? onPressed;

  const _PlanCard({
    required this.title,
    required this.badge,
    required this.subtitle,
    required this.priceText,
    required this.highlight,
    required this.active,
    required this.busy,
    required this.icon,
    required this.bullets,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = highlight ? AppTheme.accent : AppTheme.stroke;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: highlight
            ? AppTheme.accentSoft
            : Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: borderColor),
        boxShadow: highlight
            ? [
                BoxShadow(
                  color: AppTheme.accent.withValues(alpha: 0.12),
                  blurRadius: 28,
                  offset: const Offset(0, 18),
                ),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: AppTheme.accentStrong),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        badge,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppTheme.accentStrong,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(title, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                priceText,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...bullets.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.check_circle_outline,
                      size: 18,
                      color: AppTheme.success,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(item)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: active || busy ? null : onPressed,
              child: active
                  ? const Text('Sudah aktif')
                  : busy
                      ? const Text('Memproses...')
                      : const Text('Pilih paket ini'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivePlanCard extends StatelessWidget {
  final PurchaseState state;

  const _ActivePlanCard({required this.state});

  @override
  Widget build(BuildContext context) {
    final planLabel = state.lifetimeActive
        ? 'Lifetime aktif'
        : state.monthlyActive
            ? 'Langganan aktif'
            : 'Akses aktif';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.accentSoft,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.verified_outlined,
                  color: AppTheme.success,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(planLabel, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(
                      state.lifetimeActive
                          ? 'Anda sudah membuka Klippod Pro dengan paket lifetime. Tidak ada upsell lain yang perlu ditampilkan.'
                          : 'Langganan bulanan sedang aktif. Dari sini Anda masih bisa upgrade ke lifetime jika ingin akses permanen.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: const [
              _BenefitPill(label: 'Editing unlocked'),
              _BenefitPill(label: 'Render unlocked'),
              _BenefitPill(label: 'Restore available'),
            ],
          ),
        ],
      ),
    );
  }
}

class _BenefitPill extends StatelessWidget {
  final String label;

  const _BenefitPill({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  final String message;

  const _InlineError({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.danger.withValues(alpha: 0.3)),
      ),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: AppTheme.danger,
        ),
      ),
    );
  }
}
