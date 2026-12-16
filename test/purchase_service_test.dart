import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:klippod/services/purchase_service.dart';

class _PurchaseService implements PurchaseService {
  final Future<bool> Function() launch;

  _PurchaseService(this.launch);

  @override
  Future<bool> buy(ProductDetails product) => launch();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final product = ProductDetails(
    id: kLifetimeProductId,
    title: 'Lifetime',
    description: 'Lifetime access',
    price: 'Rp129.000',
    rawPrice: 129000,
    currencyCode: 'IDR',
  );

  test('Direct resolves Pro without a billing connection', () async {
    final notifier = PurchaseNotifier(_PurchaseService(() async => false));
    addTearDown(notifier.dispose);
    notifier.init();
    await notifier.refreshProducts();
    expect(notifier.state.entitlementsResolved, isTrue);
    expect(notifier.state.syncingEntitlements, isFalse);
    expect(await notifier.shouldAddBrandingWatermark(), isFalse);
  });

  test('failed billing launch clears loading and reports an error', () async {
    final notifier = PurchaseNotifier(_PurchaseService(() async => false));
    addTearDown(notifier.dispose);

    await notifier.buy(product);

    expect(notifier.state.purchaseInProgressId, isNull);
    expect(notifier.state.error, contains('Google Play'));
    expect(notifier.state.monthlyActive, isFalse);
    expect(notifier.state.lifetimeActive, isFalse);
  });

  test('successful launch waits for purchase stream confirmation', () async {
    final notifier = PurchaseNotifier(_PurchaseService(() async => true));
    addTearDown(notifier.dispose);

    await notifier.buy(product);

    expect(notifier.state.purchaseInProgressId, product.id);
    expect(notifier.state.error, isNull);
    expect(notifier.state.monthlyActive, isFalse);
    expect(notifier.state.lifetimeActive, isFalse);
  });

  test('billing exception also clears loading', () async {
    final notifier = PurchaseNotifier(
      _PurchaseService(() async => throw StateError('billing disconnected')),
    );
    addTearDown(notifier.dispose);

    await notifier.buy(product);

    expect(notifier.state.purchaseInProgressId, isNull);
    expect(notifier.state.error, contains('Gagal memulai pembelian'));
  });

  test('late launch failure is safe after notifier disposal', () async {
    final launch = Completer<bool>();
    final notifier = PurchaseNotifier(_PurchaseService(() => launch.future));
    final purchase = notifier.buy(product);
    notifier.dispose();

    launch.complete(false);

    await expectLater(purchase, completes);
  });
}
