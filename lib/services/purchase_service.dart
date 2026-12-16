import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:klippod/config/product_flavor.dart';

// Ganti dengan product ID yang Anda buat di Play Console.
const kMonthlyProductId = 'sub_monthly_29k';
const kLifetimeProductId = 'lifetime_129k';

@immutable
class PurchaseState {
  final bool available;
  final bool loadingProducts;
  final bool restoring;
  final bool entitlementsResolved;
  final String? error;
  final List<ProductDetails> products;
  final String? purchaseInProgressId;
  final bool monthlyActive;
  final bool lifetimeActive;
  final bool syncingEntitlements;

  const PurchaseState({
    required this.available,
    required this.loadingProducts,
    required this.restoring,
    required this.entitlementsResolved,
    required this.products,
    required this.monthlyActive,
    required this.lifetimeActive,
    required this.syncingEntitlements,
    this.error,
    this.purchaseInProgressId,
  });

  factory PurchaseState.initial() => const PurchaseState(
    available: false,
    loadingProducts: false,
    restoring: false,
    entitlementsResolved: false,
    products: <ProductDetails>[],
    monthlyActive: false,
    lifetimeActive: false,
    syncingEntitlements: true,
    error: null,
    purchaseInProgressId: null,
  );

  PurchaseState copyWith({
    bool? available,
    bool? loadingProducts,
    bool? restoring,
    bool? entitlementsResolved,
    Object? error = _purchaseNoChange,
    List<ProductDetails>? products,
    Object? purchaseInProgressId = _purchaseNoChange,
    bool? monthlyActive,
    bool? lifetimeActive,
    bool? syncingEntitlements,
  }) {
    return PurchaseState(
      available: available ?? this.available,
      loadingProducts: loadingProducts ?? this.loadingProducts,
      restoring: restoring ?? this.restoring,
      entitlementsResolved: entitlementsResolved ?? this.entitlementsResolved,
      products: products ?? this.products,
      monthlyActive: monthlyActive ?? this.monthlyActive,
      lifetimeActive: lifetimeActive ?? this.lifetimeActive,
      syncingEntitlements: syncingEntitlements ?? this.syncingEntitlements,
      error: identical(error, _purchaseNoChange)
          ? this.error
          : error as String?,
      purchaseInProgressId: identical(purchaseInProgressId, _purchaseNoChange)
          ? this.purchaseInProgressId
          : purchaseInProgressId as String?,
    );
  }

  bool get hasEntitlement =>
      ProductFlavor.unlockAllFeatures || monthlyActive || lifetimeActive;
}

const Object _purchaseNoChange = Object();

class PurchaseService {
  InAppPurchase get _iap => InAppPurchase.instance;

  Future<ProductDetailsResponse> queryProducts() {
    return _iap.queryProductDetails({kMonthlyProductId, kLifetimeProductId});
  }

  Future<bool> buy(ProductDetails product) {
    final PurchaseParam param;
    if (product is GooglePlayProductDetails) {
      param = GooglePlayPurchaseParam(
        productDetails: product,
        offerToken: product.offerToken,
      );
    } else {
      param = PurchaseParam(productDetails: product);
    }
    return _iap.buyNonConsumable(purchaseParam: param);
  }

  Future<void> restore() {
    return _iap.restorePurchases();
  }

  Future<QueryPurchaseDetailsResponse?> queryActivePurchases() async {
    if (!Platform.isAndroid) return null;
    final addition = _iap
        .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();
    return addition.queryPastPurchases();
  }

  Future<void> complete(PurchaseDetails purchase) async {
    if (purchase.pendingCompletePurchase) {
      await _iap.completePurchase(purchase);
    }
  }

  Stream<List<PurchaseDetails>> get stream => _iap.purchaseStream;
}

class PurchaseNotifier extends StateNotifier<PurchaseState> {
  final PurchaseService _service;
  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  StreamSubscription<List<PurchaseDetails>>? _sub;

  PurchaseNotifier(this._service) : super(PurchaseState.initial());

  void init() {
    if (ProductFlavor.isDirectApk) {
      state = state.copyWith(entitlementsResolved: true, syncingEntitlements: false);
      return;
    }
    unawaited(_bootstrap());
    _sub = _service.stream.listen(
      _onPurchaseUpdate,
      onError: (e) {
        state = state.copyWith(
          error: 'Terjadi error saat transaksi: $e',
          purchaseInProgressId: null,
          syncingEntitlements: false,
          entitlementsResolved: true,
        );
      },
    );
    refreshProducts();
  }

  Future<void> _bootstrap() async {
    await loadLocalEntitlements(markResolved: false);
    await syncEntitlementsFromStore(markResolved: true);
  }

  Future<void> refreshProducts() async {
    if (ProductFlavor.isDirectApk) return;
    state = state.copyWith(loadingProducts: true, error: null);
    final available = await InAppPurchase.instance.isAvailable();
    ProductDetailsResponse? resp;
    String? err;
    if (available) {
      resp = await _service.queryProducts();
      if (resp.error != null) {
        err = resp.error!.message;
      }
      if (resp.notFoundIDs.isNotEmpty) {
        final missing =
            'ProductID tidak ditemukan: ${resp.notFoundIDs.join(', ')}';
        err = err == null ? missing : '$err | $missing';
      }
    } else {
      err = 'Google Play Billing tidak tersedia di perangkat ini.';
    }
    state = state.copyWith(
      available: available,
      loadingProducts: false,
      products: resp?.productDetails ?? [],
      error: err,
    );
  }

  /// Sinkronkan entitlement dari Google Play (sumber kebenaran untuk subscription).
  Future<void> syncEntitlementsFromStore({bool markResolved = true}) async {
    if (ProductFlavor.isDirectApk) return;
    state = state.copyWith(syncingEntitlements: true, error: null);
    try {
      if (Platform.isAndroid) {
        final response = await _service.queryActivePurchases();
        if (response == null) {
          await _service.restore();
          return;
        }
        if (response.error != null) {
          state = state.copyWith(
            error:
                'Gagal memuat status langganan dari Play Store. Coba lagi saat online.',
          );
          return;
        }
        await _applyPurchases(response.pastPurchases);
      } else {
        await _service.restore();
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
    } catch (e) {
      state = state.copyWith(
        error: 'Gagal memuat pembelian dari Play Store: $e',
      );
    } finally {
      if (markResolved || state.hasEntitlement) {
        state = state.copyWith(entitlementsResolved: true);
      }
      state = state.copyWith(syncingEntitlements: false);
    }
  }

  Future<void> refreshPastPurchases({bool markResolved = false}) {
    return syncEntitlementsFromStore(markResolved: markResolved);
  }

  /// Tunggu sync Play Store selesai sebelum keputusan watermark/render.
  Future<void> ensureEntitlementsForRender() async {
    if (ProductFlavor.isDirectApk) return;
    const poll = Duration(milliseconds: 200);
    const maxWait = Duration(seconds: 12);
    final deadline = DateTime.now().add(maxWait);

    while (state.syncingEntitlements && DateTime.now().isBefore(deadline)) {
      await Future.delayed(poll);
    }

    if (!state.entitlementsResolved) {
      await loadLocalEntitlements(markResolved: false);
    }

    final billingAvailable = await InAppPurchase.instance.isAvailable();
    if (!state.entitlementsResolved ||
        (!state.hasEntitlement && billingAvailable)) {
      await syncEntitlementsFromStore(markResolved: true);
    }
  }

  Future<bool> hasEntitlementForRender() async {
    await ensureEntitlementsForRender();
    return state.hasEntitlement;
  }

  Future<bool> shouldAddBrandingWatermark() async {
    return !(await hasEntitlementForRender());
  }

  Future<void> buy(ProductDetails product) async {
    state = state.copyWith(purchaseInProgressId: product.id, error: null);
    try {
      final started = await _service.buy(product);
      if (!started && mounted) {
        state = state.copyWith(
          purchaseInProgressId: null,
          error: 'Google Play belum bisa membuka pembelian. Coba lagi.',
        );
      }
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        purchaseInProgressId: null,
        error: 'Gagal memulai pembelian: $e',
      );
    }
  }

  Future<void> restore() async {
    state = state.copyWith(restoring: true, error: null);
    try {
      await syncEntitlementsFromStore(markResolved: true);
    } catch (e) {
      state = state.copyWith(error: 'Gagal memulihkan pembelian: $e');
    } finally {
      state = state.copyWith(restoring: false);
    }
  }

  void _onPurchaseUpdate(List<PurchaseDetails> purchases) async {
    var handled = false;
    for (final purchase in purchases) {
      switch (purchase.status) {
        case PurchaseStatus.pending:
          state = state.copyWith(purchaseInProgressId: purchase.productID);
          break;
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          if (_purchaseGrantsEntitlement(purchase)) {
            handled = true;
            if (purchase.productID == kMonthlyProductId) {
              state = state.copyWith(monthlyActive: true);
              await _persistEntitlement('monthly', true);
            } else if (purchase.productID == kLifetimeProductId) {
              state = state.copyWith(lifetimeActive: true);
              await _persistEntitlement('lifetime', true);
            }
            await _service.complete(purchase);
          }
          state = state.copyWith(
            purchaseInProgressId: null,
            error: null,
            entitlementsResolved: true,
            syncingEntitlements: false,
          );
          break;
        case PurchaseStatus.error:
          state = state.copyWith(
            error: purchase.error?.message ?? 'Transaksi gagal.',
            purchaseInProgressId: null,
          );
          break;
        case PurchaseStatus.canceled:
          state = state.copyWith(purchaseInProgressId: null);
          break;
      }
    }
    if (handled) {
      await syncEntitlementsFromStore(markResolved: true);
    }
  }

  Future<void> _applyPurchases(
    List<PurchaseDetails> purchases, {
    bool isRetry = false,
  }) async {
    var monthly = false;
    var lifetime = false;

    for (final purchase in purchases) {
      if (!_purchaseGrantsEntitlement(purchase)) continue;
      if (purchase.pendingCompletePurchase) {
        await _service.complete(purchase);
      }
      if (purchase.productID == kMonthlyProductId) {
        monthly = true;
      } else if (purchase.productID == kLifetimeProductId) {
        lifetime = true;
      }
    }

    if (!monthly &&
        !lifetime &&
        state.hasEntitlement &&
        purchases.isEmpty &&
        !isRetry) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final retry = await _service.queryActivePurchases();
      if (retry?.error == null) {
        await _applyPurchases(retry?.pastPurchases ?? const [], isRetry: true);
      }
      return;
    }

    state = state.copyWith(monthlyActive: monthly, lifetimeActive: lifetime);
    await _persistEntitlement('monthly', monthly);
    await _persistEntitlement('lifetime', lifetime);
  }

  bool _purchaseGrantsEntitlement(PurchaseDetails purchase) {
    if (purchase.status != PurchaseStatus.purchased &&
        purchase.status != PurchaseStatus.restored) {
      return false;
    }
    if (purchase is GooglePlayPurchaseDetails) {
      return purchase.billingClientPurchase.purchaseState ==
          PurchaseStateWrapper.purchased;
    }
    return true;
  }

  Future<void> loadLocalEntitlements({bool markResolved = true}) async {
    try {
      final monthly = await _storage.read(key: 'entitlement_monthly');
      final lifetime = await _storage.read(key: 'entitlement_lifetime');
      state = state.copyWith(
        monthlyActive: monthly == '1',
        lifetimeActive: lifetime == '1',
        entitlementsResolved: markResolved,
      );
    } catch (e) {
      state = state.copyWith(
        error: 'Gagal memuat status pembelian lokal: $e',
        entitlementsResolved: markResolved,
      );
    }
  }

  Future<void> _persistEntitlement(String key, bool value) {
    return _storage.write(key: 'entitlement_$key', value: value ? '1' : '0');
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final purchaseServiceProvider = Provider<PurchaseService>((ref) {
  return PurchaseService();
});

final purchaseNotifierProvider =
    StateNotifierProvider<PurchaseNotifier, PurchaseState>((ref) {
      final notifier = PurchaseNotifier(ref.watch(purchaseServiceProvider));
      notifier.init();
      return notifier;
    });
