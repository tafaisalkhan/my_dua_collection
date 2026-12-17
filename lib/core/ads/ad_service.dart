import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/audio_playback_coordinator.dart';

class AdService {
  AdService._();
  static final instance = AdService._();

  static const _productionInterstitial = String.fromEnvironment(
    'ADMOB_INTERSTITIAL_ID',
  );
  static const _productionBanner = String.fromEnvironment('ADMOB_BANNER_ID');
  static const _productionRewarded = String.fromEnvironment(
    'ADMOB_REWARDED_ID',
  );

  static String get androidInterstitial => _productionInterstitial;
  static String get androidBanner => _productionBanner;
  static String get androidRewarded => _productionRewarded;

  static bool isValidUnitId(String id) {
    final trimmed = id.trim();
    if (!RegExp(r'^ca-app-pub-\d+/\d+$').hasMatch(trimmed)) return false;
    if (kReleaseMode && trimmed.contains('3940256099942544')) return false;
    return true;
  }

  static bool get adsTemporarilySuspended =>
      !isValidUnitId(androidInterstitial) || !isValidUnitId(androidBanner);

  static const int streakRewardDays = 4;
  static const int _minInterstitialCooldownSec = 120;
  static const int _sessionWarmupSec = 60;
  static const int _postRewardedCooldownSec = 90;
  static const int _maxInterstitialsPerHour = 10;
  static const int _maxBackoffAttempts = 6;

  static const _prefAppRated = 'support_app_rated';
  static const _prefCoffeePurchased = 'support_coffee_purchased';
  static const _prefStreakDays = 'open_streak_days';
  static const _prefLastOpenDate = 'last_open_date';
  static const _prefAdFreeUntilUnix = 'ad_free_until_unix';
  static const _prefPendingStreakNotice = 'pending_streak_ad_free_notice';
  static const _prefLastInterstitialUnix = 'ads_last_interstitial_unix';
  static const _prefLastRewardedUnix = 'ads_last_rewarded_unix';
  static const _prefHourlyTimestamps = 'ads_hourly_interstitial_timestamps';

  final ValueNotifier<bool> adFreeNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> rewardedReadyNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> privacyOptionsRequiredNotifier =
      ValueNotifier<bool>(false);

  InterstitialAd? _interstitial;
  RewardedAd? _rewarded;
  Timer? _interstitialRetryTimer;
  Timer? _rewardedRetryTimer;
  SharedPreferences? _prefs;

  final int _sessionStartUnix = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  bool _initialized = false;
  bool _loadingInterstitial = false;
  bool _loadingRewarded = false;
  bool _showing = false;
  bool _adsEnabled = true;
  int _interactions = 0;
  int _interstitialBackoff = 0;
  int _rewardedBackoff = 0;

  int _lastInterstitialUnix = 0;
  int _lastRewardedUnix = 0;
  List<int> _hourlyInterstitialTimestamps = <int>[];
  bool _appRated = false;
  bool _coffeePurchased = false;
  int _streakDays = 0;
  String _lastOpenDate = '';
  int _adFreeUntilUnix = 0;
  bool _pendingStreakNotice = false;

  static int _nowUnix() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static String _dateKey(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  bool get appRated => _appRated;
  bool get coffeePurchased => _coffeePurchased;
  int get streakDays => _streakDays;
  bool get isStreakOrRewardAdFree => _adFreeUntilUnix > _nowUnix();
  bool get isAdFree => !_adsEnabled || isStreakOrRewardAdFree;
  bool get isRewardedReady => rewardedReadyNotifier.value;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    _prefs = await SharedPreferences.getInstance();
    _appRated = _prefs?.getBool(_prefAppRated) ?? false;
    _coffeePurchased = _prefs?.getBool(_prefCoffeePurchased) ?? false;
    _streakDays = _prefs?.getInt(_prefStreakDays) ?? 0;
    _lastOpenDate = _prefs?.getString(_prefLastOpenDate) ?? '';
    _adFreeUntilUnix = _prefs?.getInt(_prefAdFreeUntilUnix) ?? 0;
    _pendingStreakNotice = _prefs?.getBool(_prefPendingStreakNotice) ?? false;
    _lastInterstitialUnix = _prefs?.getInt(_prefLastInterstitialUnix) ?? 0;
    _lastRewardedUnix = _prefs?.getInt(_prefLastRewardedUnix) ?? 0;

    final rawTimes =
        _prefs?.getStringList(_prefHourlyTimestamps) ?? const <String>[];
    final cutoff = _nowUnix() - 3600;
    _hourlyInterstitialTimestamps = rawTimes
        .map((e) => int.tryParse(e) ?? 0)
        .where((ts) => ts >= cutoff)
        .toList();

    await recordAppOpenStreak();
    adFreeNotifier.value = isAdFree;

    if (kIsWeb ||
        (adsTemporarilySuspended && !isValidUnitId(androidRewarded))) {
      _adsEnabled = false;
      adFreeNotifier.value = true;
      return;
    }

    _requestUmpAndStart();
  }

  Future<bool> recordAppOpenStreak() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    final today = _dateKey(DateTime.now());
    if (_lastOpenDate == today) {
      adFreeNotifier.value = isAdFree;
      return false;
    }

    final yesterday = _dateKey(DateTime.now().subtract(const Duration(days: 1)));
    _streakDays = (_lastOpenDate == yesterday) ? _streakDays + 1 : 1;
    _lastOpenDate = today;

    if (_streakDays >= streakRewardDays) {
      final now = _nowUnix();
      _adFreeUntilUnix = max(_adFreeUntilUnix, now) + 86400;
      _streakDays = 0;
      _pendingStreakNotice = true;
      await prefs.setInt(_prefAdFreeUntilUnix, _adFreeUntilUnix);
      await prefs.setBool(_prefPendingStreakNotice, true);
    }

    await prefs.setString(_prefLastOpenDate, _lastOpenDate);
    await prefs.setInt(_prefStreakDays, _streakDays);
    adFreeNotifier.value = isAdFree;
    return true;
  }

  Future<bool> consumeStreakAdFreeNotice() async {
    if (!_pendingStreakNotice) return false;
    _pendingStreakNotice = false;
    await _prefs?.setBool(_prefPendingStreakNotice, false);
    return true;
  }

  Future<void> markAppRated() async {
    if (_appRated) return;
    _appRated = true;
    await _prefs?.setBool(_prefAppRated, true);
  }

  Future<void> markCoffeePurchased() async {
    if (_coffeePurchased) return;
    _coffeePurchased = true;
    await _prefs?.setBool(_prefCoffeePurchased, true);
  }

  void _requestUmpAndStart() {
    final params = ConsentRequestParameters();
    ConsentInformation.instance.requestConsentInfoUpdate(
      params,
      () async {
        await _syncPrivacyOptions();
        ConsentForm.loadAndShowConsentFormIfRequired((_) async {
          await _syncPrivacyOptions();
          if (await ConsentInformation.instance.canRequestAds()) {
            await _startMobileAds();
          }
        });
      },
      (_) async {
        await _syncPrivacyOptions();
        if (await ConsentInformation.instance.canRequestAds()) {
          await _startMobileAds();
        }
      },
    );
  }

  Future<void> _syncPrivacyOptions() async {
    try {
      final status =
          await ConsentInformation.instance.getPrivacyOptionsRequirementStatus();
      privacyOptionsRequiredNotifier.value =
          status == PrivacyOptionsRequirementStatus.required;
    } catch (_) {}
  }

  void showPrivacyOptionsForm() {
    if (kIsWeb) return;
    ConsentForm.showPrivacyOptionsForm((_) {
      unawaited(_syncPrivacyOptions());
    });
  }

  Future<void> _startMobileAds() async {
    await MobileAds.instance.initialize();
    if (!isAdFree && !adsTemporarilySuspended) {
      _loadInterstitial();
    }
    _loadRewarded();
  }

  void setAdsEnabled(bool enabled) {
    _adsEnabled = enabled && !adsTemporarilySuspended;
    adFreeNotifier.value = isAdFree;
    if (!_adsEnabled) {
      _interstitialRetryTimer?.cancel();
      _interstitial?.dispose();
      _interstitial = null;
    }
  }

  void recordInteraction({required bool adsEnabled}) {
    setAdsEnabled(adsEnabled);
    if (isAdFree || _showing) return;
    _interactions++;
    if (_interactions < 3) return;
    _interactions = 0;
    _showInterstitial();
  }

  Future<void> _savePacing() async {
    await _prefs?.setInt(_prefLastInterstitialUnix, _lastInterstitialUnix);
    await _prefs?.setStringList(
      _prefHourlyTimestamps,
      _hourlyInterstitialTimestamps.map((e) => e.toString()).toList(),
    );
  }

  void _showInterstitial() async {
    if (isAdFree || _showing) return;
    final now = _nowUnix();
    if (now - _sessionStartUnix < _sessionWarmupSec) return;
    if (_lastInterstitialUnix > 0 &&
        now - _lastInterstitialUnix < _minInterstitialCooldownSec) {
      return;
    }
    if (_lastRewardedUnix > 0 &&
        now - _lastRewardedUnix < _postRewardedCooldownSec) {
      return;
    }
    final cutoff = now - 3600;
    _hourlyInterstitialTimestamps =
        _hourlyInterstitialTimestamps.where((ts) => ts >= cutoff).toList();
    if (_hourlyInterstitialTimestamps.length >= _maxInterstitialsPerHour) {
      return;
    }
    final ad = _interstitial;
    if (ad == null) {
      _loadInterstitial();
      return;
    }
    _interstitial = null;
    _showing = true;
    _lastInterstitialUnix = now;
    _hourlyInterstitialTimestamps.add(now);
    unawaited(_savePacing());
    await AudioPlaybackCoordinator.instance.stopAll();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _showing = false;
        _loadInterstitial();
      },
      onAdFailedToShowFullScreenContent: (ad, _) {
        ad.dispose();
        _showing = false;
        _scheduleInterstitialRetry();
      },
    );
    ad.show();
  }

  void _scheduleInterstitialRetry() {
    if (_interstitialBackoff >= _maxBackoffAttempts || isAdFree) return;
    _interstitialBackoff++;
    final exp = min(_interstitialBackoff - 1, 5);
    final delaySec = min(64, 1 << (exp + 1));
    _interstitialRetryTimer?.cancel();
    _interstitialRetryTimer = Timer(Duration(seconds: delaySec), () {
      _loadInterstitial();
    });
  }

  void _loadInterstitial() {
    if (isAdFree || _loadingInterstitial || _interstitial != null) return;
    if (!isValidUnitId(androidInterstitial)) return;
    _loadingInterstitial = true;
    InterstitialAd.load(
      adUnitId: androidInterstitial,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _loadingInterstitial = false;
          _interstitialBackoff = 0;
          if (!isAdFree) {
            _interstitial = ad;
          } else {
            ad.dispose();
          }
        },
        onAdFailedToLoad: (_) {
          _loadingInterstitial = false;
          _scheduleInterstitialRetry();
        },
      ),
    );
  }

  void _scheduleRewardedRetry() {
    if (_rewardedBackoff >= _maxBackoffAttempts) return;
    _rewardedBackoff++;
    final exp = min(_rewardedBackoff - 1, 5);
    final delaySec = min(64, 1 << (exp + 1));
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = Timer(Duration(seconds: delaySec), () {
      _loadRewarded();
    });
  }

  void _loadRewarded() {
    if (kIsWeb || _loadingRewarded || _rewarded != null) return;
    if (!isValidUnitId(androidRewarded)) return;
    _loadingRewarded = true;
    RewardedAd.load(
      adUnitId: androidRewarded,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          _loadingRewarded = false;
          _rewardedBackoff = 0;
          _rewarded = ad;
          rewardedReadyNotifier.value = true;
        },
        onAdFailedToLoad: (_) {
          _loadingRewarded = false;
          _rewarded = null;
          rewardedReadyNotifier.value = false;
          _scheduleRewardedRetry();
        },
      ),
    );
  }

  Future<void> _grant24HoursAdFree() async {
    final now = _nowUnix();
    _adFreeUntilUnix = max(_adFreeUntilUnix, now) + 86400;
    _lastRewardedUnix = now;
    _interstitial?.dispose();
    _interstitial = null;
    adFreeNotifier.value = isAdFree;
    await _prefs?.setInt(_prefAdFreeUntilUnix, _adFreeUntilUnix);
    await _prefs?.setInt(_prefLastRewardedUnix, _lastRewardedUnix);
  }

  Future<void> showRewardedAdFor24hAdFree(BuildContext context) async {
    final ad = _rewarded;
    if (kIsWeb || ad == null) {
      _loadRewarded();
      return;
    }
    _rewarded = null;
    rewardedReadyNotifier.value = false;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await AudioPlaybackCoordinator.instance.stopAll();

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (shownAd) {
        shownAd.dispose();
        _loadRewarded();
      },
      onAdFailedToShowFullScreenContent: (failedAd, _) {
        failedAd.dispose();
        _scheduleRewardedRetry();
      },
    );

    await ad.show(
      onUserEarnedReward: (shownAd, reward) async {
        await _grant24HoursAdFree();
        messenger?.showSnackBar(
          const SnackBar(
            content: Text('24 hours of ad-free reading unlocked!'),
          ),
        );
      },
    );
  }
}
