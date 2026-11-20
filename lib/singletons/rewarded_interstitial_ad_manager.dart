import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:pdf_craft/singletons/auth_service.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';
import 'package:pdf_craft/singletons/ads_bootstrap.dart';
import 'package:pdf_craft/utils/ad_retry.dart';
import 'package:pdf_craft/utils/ad_units.dart';

/// Manages a single cached Rewarded Interstitial ad, offered when a user runs out
/// of credits.
///
/// The difference from [RewardedAdManager] is who starts it: a rewarded ad is
/// something the user goes looking for, while this one is offered at a natural
/// break. Google's policy for that is explicit — the app must show an
/// introductory screen announcing the reward with a clear, working opt-out and
/// enough time to take it. Apps that skip it get their ads restricted, so
/// [show] is deliberately not callable without having offered that choice
/// first: see `RewardedIntroDialog`, which is the only intended caller.
/// A [ChangeNotifier] for the same reason as [RewardedAdManager]: [isReady] flips on its own
/// when a load finishes, and anything that gates an offer on it has to be told.
class RewardedInterstitialAdManager extends ChangeNotifier {
  static String? get _adUnitId => AdUnits.rewardedInterstitial;

  RewardedInterstitialAd? _cachedAd;
  bool _isLoading = false;
  late final AdRetry _retry = AdRetry(loadAd);

  static final RewardedInterstitialAdManager _instance = RewardedInterstitialAdManager._();
  RewardedInterstitialAdManager._();
  factory RewardedInterstitialAdManager() => _instance;

  // No dispose override: this is a process-lifetime singleton, so nothing ever disposes it —
  // and a dispose that called super would tear down the listener list the singleton exists to
  // keep.

  bool get isReady => _cachedAd != null;

  /// Loads now even if earlier retries gave up; for screens that are about to offer the ad.
  void ensureLoaded() {
    _retry.reset();
    loadAd();
  }

  /// Loads and caches one ad. No-ops while loading or already cached.
  void loadAd() {
    if (!AdsBootstrap.ready || _isLoading || _cachedAd != null) return;
    final adUnitId = _adUnitId;
    if (adUnitId == null) {
      LoggerSingleton().logger.w(
          'Rewarded interstitial disabled: no production ad unit configured.');
      return;
    }
    _isLoading = true;
    RewardedInterstitialAd.load(
      adUnitId: adUnitId,
      request: const AdRequest(keywords: [
        'pdf', 'document', 'compress', 'convert', 'merge', 'scanner'
      ]),
      rewardedInterstitialAdLoadCallback: RewardedInterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _retry.reset();
          _cachedAd = ad;
          notifyListeners();
          _isLoading = false;
        },
        onAdFailedToLoad: (error) {
          _isLoading = false;
          LoggerSingleton().logger.e('Rewarded interstitial failed to load: $error');
          _retry.scheduleRetry();
        },
      ),
    );
  }

  /// Shows the cached ad. Call only after the user has accepted on the intro
  /// screen.
  ///
  /// [onRewardEarned] fires only when the ad was genuinely watched to the
  /// rewarded point; every other outcome goes to [onUnavailable] so the caller
  /// never unlocks anything for a dismissed ad. As with rewarded ads the credit
  /// itself is granted server-side from AdMob's verification callback, keyed by
  /// the account id attached below — the client only learns that a reward is on
  /// its way.
  void show({
    required VoidCallback onRewardEarned,
    required VoidCallback onUnavailable,
  }) {
    final ad = _cachedAd;
    if (ad == null) {
      loadAd();
      onUnavailable();
      return;
    }
    _cachedAd = null;
    notifyListeners();

    final userId = AuthService().user?.id;
    if (userId != null && userId.isNotEmpty) {
      ad.setServerSideOptions(ServerSideVerificationOptions(userId: userId));
    }

    var earned = false;
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        loadAd();
        earned ? onRewardEarned() : onUnavailable();
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        ad.dispose();
        loadAd();
        LoggerSingleton().logger.e('Rewarded interstitial failed to show: $error');
        onUnavailable();
      },
    );
    ad.show(onUserEarnedReward: (ad, reward) => earned = true);
  }
}
