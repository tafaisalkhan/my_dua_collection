import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import '../../../../core/auth/auth_providers.dart';
import '../../domain/cloud_plus_service.dart';

class CloudPlusState {
  const CloudPlusState({
    this.entitlement = CloudPlusEntitlement.inactive,
    this.products = const {},
    this.loading = true,
    this.message,
  });
  final CloudPlusEntitlement entitlement;
  final Map<String, ProductDetails> products;
  final bool loading;
  final String? message;
  CloudPlusState copyWith({
    CloudPlusEntitlement? entitlement,
    Map<String, ProductDetails>? products,
    bool? loading,
    String? message,
    bool clearMessage = false,
  }) => CloudPlusState(
    entitlement: entitlement ?? this.entitlement,
    products: products ?? this.products,
    loading: loading ?? this.loading,
    message: clearMessage ? null : message ?? this.message,
  );
}

class CloudPlusController extends Notifier<CloudPlusState> {
  StreamSubscription<List<PurchaseDetails>>? _subscription;
  CloudPlusService get _service => ref.read(cloudPlusServiceProvider);
  @override
  CloudPlusState build() {
    ref.watch(authUserProvider);
    _subscription = _service.billing.purchaseStream.listen(
      _handlePurchases,
      onError: (Object e) => state = state.copyWith(
        loading: false,
        message: 'Google Play error: $e',
      ),
    );
    ref.onDispose(() => _subscription?.cancel());
    unawaited(Future<void>.microtask(refresh));
    return const CloudPlusState();
  }

  Future<void> refresh() async {
    state = state.copyWith(loading: true, clearMessage: true);
    try {
      final values = await Future.wait([
        _service.entitlement(),
        _service.loadProducts(),
      ]);
      state = state.copyWith(
        entitlement: values[0] as CloudPlusEntitlement,
        products: values[1] as Map<String, ProductDetails>,
        loading: false,
      );
    } catch (e) {
      state = state.copyWith(loading: false, message: '$e');
    }
  }

  Future<void> buy(String id) async {
    final product = state.products[id];
    if (product == null) {
      state = state.copyWith(
        message: 'This subscription is not available from Google Play yet.',
      );
      return;
    }
    state = state.copyWith(loading: true, clearMessage: true);
    try {
      if (!await _service.buy(product))
        state = state.copyWith(
          loading: false,
          message: 'Google Play could not start the purchase.',
        );
    } catch (e) {
      state = state.copyWith(loading: false, message: '$e');
    }
  }

  Future<void> restore() async {
    state = state.copyWith(loading: true, clearMessage: true);
    try {
      await _service.billing.restorePurchases();
    } catch (e) {
      state = state.copyWith(loading: false, message: '$e');
    }
  }

  Future<void> _handlePurchases(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (!CloudPlusService.productIds.contains(purchase.productID)) continue;
      try {
        if (purchase.status == PurchaseStatus.purchased ||
            purchase.status == PurchaseStatus.restored) {
          state = state.copyWith(
            entitlement: await _service.verifyPurchase(purchase),
            loading: false,
            message: 'Subscription active. Cloud backup and no ads enabled.',
          );
        } else if (purchase.status == PurchaseStatus.error) {
          state = state.copyWith(
            loading: false,
            message: purchase.error?.message ?? 'Purchase failed.',
          );
        } else if (purchase.status == PurchaseStatus.canceled) {
          state = state.copyWith(loading: false, message: 'Purchase canceled.');
        }
      } finally {
        if (purchase.pendingCompletePurchase)
          await _service.billing.completePurchase(purchase);
      }
    }
  }
}

final cloudPlusServiceProvider = Provider<CloudPlusService>(
  (ref) => CloudPlusService(),
);
final cloudPlusProvider = NotifierProvider<CloudPlusController, CloudPlusState>(
  CloudPlusController.new,
);
final cloudAdsRemovedProvider = Provider<bool>(
  (ref) => ref.watch(cloudPlusProvider).entitlement.active,
);
