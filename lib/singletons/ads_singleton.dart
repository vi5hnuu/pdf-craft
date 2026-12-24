import 'dart:async';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:pdf_craft/singletons/full_screen_ad_policy.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';
import 'package:pdf_craft/singletons/pro_service.dart';
import 'package:pdf_craft/singletons/ads_bootstrap.dart';
import 'package:pdf_craft/utils/ad_retry.dart';
import 'package:pdf_craft/utils/ad_units.dart';

abstract class AdEvent {}

/// Preload an interstitial ad (call in tool view initState)
class LoadInterstitialAd extends AdEvent {}

/// Show the preloaded ad — call only on successful tool completion
class ShowInterstitialAd extends AdEvent {}

class AdsSingleton {
  final StreamController<AdEvent> _events;
  InterstitialAd? _cachedAd;
  bool _isLoading = false;
  late final AdRetry _retry = AdRetry(_preload);

  static final AdsSingleton _instance = AdsSingleton._();

  AdsSingleton._() : _events = StreamController<AdEvent>() {
    _events.stream.listen((event) {
      if (event is LoadInterstitialAd) _preload();
      if (event is ShowInterstitialAd) _show();
    });
    // The first preload is dispatched by AdsBootstrap, once consent allows requests.
  }

  factory AdsSingleton() => _instance;

  /// Loads an ad and stores it — does NOT show immediately.
  void _preload() {
    if (ProService().isPro) return; // no ads for Pro users
    if (!AdsBootstrap.ready || _isLoading || _cachedAd != null) return;
    _isLoading = true;
    InterstitialAd.load(
      adUnitId: AdUnits.interstitial,
      request: const AdRequest(keywords: [
        'pdf', 'file management', 'ilovepdf', 'document', 'compress',
        'merge', 'split', 'convert', 'scanner'
      ]),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _retry.reset();
          _cachedAd = ad;
          _isLoading = false;
        },
        onAdFailedToLoad: (error) {
          _isLoading = false;
          LoggerSingleton().logger.e('Interstitial failed to load: $error');
          _retry.scheduleRetry();
        },
      ),
    );
  }

  /// Shows the cached ad (if ready), then preloads the next one.
  void _show() {
    // Cooldown, paid-run and Pro rules live in one place so every call site obeys them.
    if (!FullScreenAdPolicy().canShowInterstitial()) return;
    if (_cachedAd == null) {
      _preload(); // try again for next time
      return;
    }
    _cachedAd!.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _cachedAd = null;
        _preload(); // preload next ad after dismiss
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        ad.dispose();
        _cachedAd = null;
        _preload();
      },
    );
    _cachedAd!.show();
    FullScreenAdPolicy().recordShown();
  }

  void dispatch(AdEvent event) => _events.sink.add(event);
}
