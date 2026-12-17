import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../core/ads/ad_service.dart';
import '../../features/subscription/presentation/controllers/cloud_plus_controller.dart';

class AppBannerAd extends ConsumerStatefulWidget {
  const AppBannerAd({super.key});

  @override
  ConsumerState<AppBannerAd> createState() => _AppBannerAdState();
}

class _AppBannerAdState extends ConsumerState<AppBannerAd> {
  BannerAd? _ad;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    if (AdService.adsTemporarilySuspended) return;
    _ad = BannerAd(
      adUnitId: AdService.androidBanner,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) {
          if (mounted) setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, _) {
          ad.dispose();
          _ad = null;
        },
      ),
    )..load();
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cloudRemoved = ref.watch(cloudAdsRemovedProvider);
    return ValueListenableBuilder<bool>(
      valueListenable: AdService.instance.adFreeNotifier,
      builder: (context, isAdFree, _) {
        if (AdService.adsTemporarilySuspended ||
            cloudRemoved ||
            isAdFree ||
            !_loaded ||
            _ad == null) {
          return const SizedBox.shrink();
        }
        return SizedBox(
          width: double.infinity,
          height: _ad!.size.height.toDouble(),
          child: Center(
            child: SizedBox(
              width: _ad!.size.width.toDouble(),
              height: _ad!.size.height.toDouble(),
              child: AdWidget(ad: _ad!),
            ),
          ),
        );
      },
    );
  }
}
