import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../audio/audio_playback_coordinator.dart';

class AdService {
  AdService._();
  static final instance = AdService._();

  static const androidInterstitial = String.fromEnvironment(
    'ADMOB_INTERSTITIAL_ID',
    defaultValue: 'ca-app-pub-3940256099942544/1033173712',
  );
  static const androidBanner = String.fromEnvironment(
    'ADMOB_BANNER_ID',
    defaultValue: 'ca-app-pub-3940256099942544/6300978111',
  );
  static const removeAdsProductId = 'remove_ads';
  // AdMob account suspension safety switch. Keep every ad format disabled
  // until serving is restored and this is deliberately changed to false.
  // Keep production serving disabled during the suspension, while allowing
  // Google's official test units in debug builds for safe verification.
  static bool get adsTemporarilySuspended => kReleaseMode;

  static const _minimumInterstitialInterval = Duration(seconds: 120);
  static const _maximumInterstitialsPerHour = 10;

  final _random = Random();
  InterstitialAd? _interstitial;
  Timer? _firstInterstitialTimer;
  bool _loading = false;
  bool _showing = false;
  bool _adsEnabled = true;
  bool _firstInterstitialShown = false;
  int _interactions = 0;
  int _nextAt = 5;
  DateTime? _lastInterstitialAt;
  final List<DateTime> _interstitialHistory = <DateTime>[];

  Future<void> initialize() async {
    if (adsTemporarilySuspended) {
      _adsEnabled = false;
      return;
    }
    await MobileAds.instance.initialize();
    _nextAt = _random.nextBool() ? 5 : 6;
    _load();
    _firstInterstitialTimer = Timer(const Duration(minutes: 3), () {
      if (_adsEnabled) _showInterstitial();
    });
  }

  void setAdsEnabled(bool enabled) {
    _adsEnabled = enabled && !adsTemporarilySuspended;
    if (!enabled) {
      _firstInterstitialTimer?.cancel();
      _interstitial?.dispose();
      _interstitial = null;
    }
  }

  void recordInteraction({required bool adsEnabled}) {
    setAdsEnabled(adsEnabled);
    if (!adsEnabled || _showing || !_firstInterstitialShown) return;
    _interactions++;
    if (_interactions < _nextAt) return;
    _interactions = 0;
    _nextAt = _random.nextBool() ? 5 : 6;
    _showInterstitial();
  }

  void _showInterstitial() async {
    if (!_adsEnabled || _showing) return;
    final now = DateTime.now();
    if (_lastInterstitialAt != null &&
        now.difference(_lastInterstitialAt!) < _minimumInterstitialInterval) {
      return;
    }
    _interstitialHistory.removeWhere(
      (shownAt) => now.difference(shownAt) >= const Duration(hours: 1),
    );
    if (_interstitialHistory.length >= _maximumInterstitialsPerHour) return;
    final ad = _interstitial;
    if (ad == null) {
      _load();
      return;
    }
    _interstitial = null;
    _showing = true;
    _firstInterstitialShown = true;
    _lastInterstitialAt = now;
    _interstitialHistory.add(now);
    await AudioPlaybackCoordinator.instance.stopAll();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _showing = false;
        _load();
      },
      onAdFailedToShowFullScreenContent: (ad, _) {
        ad.dispose();
        _showing = false;
        _load();
      },
    );
    ad.show();
  }

  void _load() {
    if (!_adsEnabled || _loading || _interstitial != null) return;
    _loading = true;
    InterstitialAd.load(
      adUnitId: androidInterstitial,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _loading = false;
          if (_adsEnabled) {
            _interstitial = ad;
          } else {
            ad.dispose();
          }
        },
        onAdFailedToLoad: (_) {
          _loading = false;
        },
      ),
    );
  }
}
