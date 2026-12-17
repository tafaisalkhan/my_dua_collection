import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../subscription/domain/cloud_plus_service.dart';
import '../../subscription/presentation/controllers/cloud_plus_controller.dart';
import '../../../core/ads/ad_service.dart';

enum SupportPromptAction { rate, share, coffee, noAds }

const _packageName = 'com.myfavourite.duas';
const _playUrl = 'https://play.google.com/store/apps/details?id=$_packageName';
const _coffeeProductId = 'cofee';

Future<void> showRandomSupportPrompt(
  BuildContext context,
  WidgetRef ref,
) async {
  if (!context.mounted) return;
  if (await AdService.instance.consumeStreakAdFreeNotice()) {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.celebration_rounded, size: 42),
        title: const Text('4-Day Streak Reward!', textAlign: TextAlign.center),
        content: const Text(
          'You opened Favorite Dua 4 days in a row. Enjoy 24 hours of ad-free reading!',
          textAlign: TextAlign.center,
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Awesome!'),
          ),
        ],
      ),
    );
    return;
  }

  final actions = <SupportPromptAction>[
    if (!AdService.instance.appRated) SupportPromptAction.rate,
    if (!AdService.instance.coffeePurchased) SupportPromptAction.coffee,
    if (!ref.read(cloudAdsRemovedProvider) && !AdService.adsTemporarilySuspended)
      SupportPromptAction.noAds,
  ];
  if (!context.mounted || actions.isEmpty) return;
  await showDialog<void>(
    context: context,
    builder: (_) =>
        _SupportPromptDialog(action: actions[Random().nextInt(actions.length)]),
  );
}

class _SupportPromptDialog extends ConsumerStatefulWidget {
  const _SupportPromptDialog({required this.action});
  final SupportPromptAction action;

  @override
  ConsumerState<_SupportPromptDialog> createState() =>
      _SupportPromptDialogState();
}

class _SupportPromptDialogState extends ConsumerState<_SupportPromptDialog> {
  final _billing = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _subscription;
  ProductDetails? _coffee;
  bool _working = false;
  bool _checking = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    if (widget.action == SupportPromptAction.coffee) {
      _checking = true;
      _subscription = _billing.purchaseStream.listen(
        _onPurchases,
        onError: (_) => _setMessage('Google Play checkout is unavailable.'),
      );
      unawaited(_loadCoffee());
    }
  }

  Future<void> _loadCoffee() async {
    try {
      if (!await _billing.isAvailable()) {
        _setMessage('Coffee support is unavailable on this installation.');
        return;
      }
      final response = await _billing.queryProductDetails({_coffeeProductId});
      if (!mounted) return;
      final products = response.productDetails
          .where((item) => item.id == _coffeeProductId)
          .toList();
      setState(() {
        _checking = false;
        _coffee = products.isEmpty ? null : products.first;
        _message = _coffee == null
            ? 'Coffee support is not active on Google Play yet.'
            : null;
      });
    } catch (_) {
      _setMessage('Coffee support is unavailable right now.');
    }
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (purchase.productID != _coffeeProductId) continue;
      if (purchase.pendingCompletePurchase &&
          (purchase.status == PurchaseStatus.purchased ||
              purchase.status == PurchaseStatus.restored)) {
        await _billing.completePurchase(purchase);
      }
      if (!mounted) return;
      if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        await AdService.instance.markCoffeePurchased();
        setState(() {
          _working = false;
          _message = 'Thank you for supporting Favorite Dua!';
        });
      } else if (purchase.status == PurchaseStatus.error ||
          purchase.status == PurchaseStatus.canceled) {
        _setMessage(purchase.error?.message ?? 'Payment was not completed.');
      }
    }
  }

  void _setMessage(String message) {
    if (!mounted) return;
    setState(() {
      _checking = false;
      _working = false;
      _message = message;
    });
  }

  Future<void> _act() async {
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      switch (widget.action) {
        case SupportPromptAction.rate:
          await AdService.instance.markAppRated();
          final market = Uri.parse('market://details?id=$_packageName');
          if (!await launchUrl(market, mode: LaunchMode.externalApplication)) {
            await launchUrl(
              Uri.parse(_playUrl),
              mode: LaunchMode.externalApplication,
            );
          }
          if (mounted) Navigator.pop(context);
        case SupportPromptAction.share:
          await SharePlus.instance.share(
            ShareParams(
              text:
                  'Save and organize your favorite Duas with Favorite Dua:\n$_playUrl',
            ),
          );
          if (mounted) Navigator.pop(context);
        case SupportPromptAction.coffee:
          final product = _coffee;
          if (product == null) {
            _setMessage('Coffee support is unavailable right now.');
            return;
          }
          final started = await _billing.buyConsumable(
            purchaseParam: PurchaseParam(productDetails: product),
          );
          if (!started) _setMessage('Google Play could not open checkout.');
        case SupportPromptAction.noAds:
          await ref
              .read(cloudPlusProvider.notifier)
              .buy(CloudPlusService.monthlyProductId);
          if (mounted) setState(() => _working = false);
      }
    } catch (_) {
      _setMessage('Could not complete that action. Please try again.');
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cloudPlus = ref.watch(cloudPlusProvider);
    final action = widget.action;
    final icon = switch (action) {
      SupportPromptAction.rate => Icons.star_rounded,
      SupportPromptAction.share => Icons.ios_share_rounded,
      SupportPromptAction.coffee => Icons.coffee_rounded,
      SupportPromptAction.noAds => Icons.hide_source_rounded,
    };
    final title = switch (action) {
      SupportPromptAction.rate => 'Enjoying Favorite Dua?',
      SupportPromptAction.share => 'Share something meaningful.',
      SupportPromptAction.coffee => 'A little coffee. A lot of support.',
      SupportPromptAction.noAds => 'Keep your Dua space peaceful.',
    };
    final description = switch (action) {
      SupportPromptAction.rate =>
        'Leave an honest Google Play review. Your feedback helps Favorite Dua improve.',
      SupportPromptAction.share =>
        'Invite family and friends to save, organize, and revisit their favorite Duas.',
      SupportPromptAction.coffee =>
        'Support continued development with an optional one-time coffee purchase.',
      SupportPromptAction.noAds =>
        'Cloud Plus removes ads and adds private automatic cloud backup.',
    };
    final price = action == SupportPromptAction.coffee
        ? _coffee?.price ?? r'$1.99'
        : cloudPlus.products[CloudPlusService.monthlyProductId]?.price ??
              r'$0.99';
    final label = switch (action) {
      SupportPromptAction.rate => 'Rate on Google Play',
      SupportPromptAction.share => 'Share Favorite Dua',
      SupportPromptAction.coffee => 'Buy a coffee · $price',
      SupportPromptAction.noAds => 'Cloud Plus · $price/month',
    };
    final unavailable = action == SupportPromptAction.coffee && _coffee == null;
    final busy =
        _working ||
        _checking ||
        (action == SupportPromptAction.noAds && cloudPlus.loading);
    final statusMessage =
        _message ??
        (action == SupportPromptAction.noAds ? cloudPlus.message : null);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: colors.primary.withValues(alpha: .22)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Icon(
                      icon,
                      color: colors.onPrimaryContainer,
                      size: 29,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                'SUPPORT FAVORITE DUA',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontFamily: 'serif',
                  fontWeight: FontWeight.w700,
                  height: 1.18,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                description,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.55,
                ),
              ),
              if (statusMessage != null) ...[
                const SizedBox(height: 14),
                Text(
                  statusMessage,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                    height: 1.4,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: busy || unavailable ? null : _act,
                  icon: busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(icon, size: 19),
                  label: Text(busy ? 'Please wait…' : label),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Maybe later'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
