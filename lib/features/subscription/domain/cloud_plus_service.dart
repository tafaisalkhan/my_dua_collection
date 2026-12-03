import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/auth/auth_repository.dart';
import '../../../core/config/cloud_config.dart';

class CloudPlusEntitlement {
  const CloudPlusEntitlement({
    required this.active,
    this.productId,
    this.expiresAt,
  });
  static const inactive = CloudPlusEntitlement(active: false);
  final bool active;
  final String? productId;
  final DateTime? expiresAt;

  factory CloudPlusEntitlement.fromJson(Map<String, dynamic> json) {
    final expiry = DateTime.tryParse(json['expires_at']?.toString() ?? '');
    return CloudPlusEntitlement(
      active:
          json['status'] == 'active' &&
          (expiry == null || expiry.isAfter(DateTime.now().toUtc())),
      productId: json['product_id']?.toString(),
      expiresAt: expiry,
    );
  }
}

class CloudPlusService {
  CloudPlusService({InAppPurchase? billing})
    : billing = billing ?? InAppPurchase.instance;
  static const monthlyProductId = 'cloud_plus_monthly';
  static const yearlyProductId = 'cloud_plus_yearly';
  static const productIds = {monthlyProductId, yearlyProductId};
  static const appId = 'favorite_dua';
  static const vipEmail = 'muhammadfaysal.khan7@gmail.com';
  final InAppPurchase billing;

  SupabaseClient get _client {
    if (!CloudConfig.hasSupabase)
      throw StateError('Cloud services are not configured for this build.');
    return Supabase.instance.client;
  }

  Future<CloudPlusEntitlement> entitlement() async {
    final user = AuthRepository.instance.currentUser;
    if (user == null) return CloudPlusEntitlement.inactive;
    if ((user.email ?? '').trim().toLowerCase() == vipEmail) {
      return const CloudPlusEntitlement(
        active: true,
        productId: 'vip',
      );
    }
    if (CloudConfig.cloudBackupTestBypass) {
      return const CloudPlusEntitlement(
        active: true,
        productId: 'debug_cloud_backup_test',
      );
    }
    final rows = await _client
        .from('user_entitlements')
        .select()
        .eq('user_id', user.id)
        .eq('entitlement_id', 'cloud_plus')
        .limit(1);
    if (rows.isEmpty) return CloudPlusEntitlement.inactive;
    return CloudPlusEntitlement.fromJson(rows.first);
  }

  Future<Map<String, ProductDetails>> loadProducts() async {
    if (!await billing.isAvailable()) return const {};
    final result = await billing.queryProductDetails(productIds);
    if (result.error != null) throw StateError(result.error!.message);
    return {for (final product in result.productDetails) product.id: product};
  }

  Future<bool> buy(ProductDetails product) async {
    if (AuthRepository.instance.currentUser == null)
      throw StateError('Sign in with Google before subscribing.');
    return billing.buyNonConsumable(
      purchaseParam: PurchaseParam(productDetails: product),
    );
  }

  Future<CloudPlusEntitlement> verifyPurchase(PurchaseDetails purchase) async {
    if (AuthRepository.instance.currentUser == null)
      throw StateError('Your Google session has ended.');
    final response = await _client.functions.invoke(
      'verify-play-subscription',
      body: {
        'appId': appId,
        'productId': purchase.productID,
        'purchaseToken': purchase.verificationData.serverVerificationData,
      },
    );
    if (response.status != 200 ||
        response.data is! Map ||
        (response.data as Map)['active'] != true) {
      throw StateError('Google Play did not confirm an active subscription.');
    }
    return entitlement();
  }
}
