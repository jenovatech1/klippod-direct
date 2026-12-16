import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/purchase_service.dart';
import 'paywall_page.dart';

Future<bool> ensureProExport(BuildContext context, WidgetRef ref) async {
  final ok = await ref
      .read(purchaseNotifierProvider.notifier)
      .hasEntitlementForRender();
  if (ok) return true;
  if (!context.mounted) return false;
  await Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const PaywallPage()));
  if (!context.mounted) return false;
  return ref.read(purchaseNotifierProvider).hasEntitlement;
}
