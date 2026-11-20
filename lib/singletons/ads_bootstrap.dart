import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:pdf_craft/singletons/ad_consent_service.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/singletons/app_open_ad_manager.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';
import 'package:pdf_craft/singletons/pro_service.dart';
import 'package:pdf_craft/singletons/rewarded_ad_manager.dart';
import 'package:pdf_craft/singletons/rewarded_interstitial_ad_manager.dart';

/// Starts the Mobile Ads SDK once consent allows it, then preloads every format.
///
/// Every ad manager checks [ready] before requesting, so nothing is requested before consent
/// has been gathered — Google's requirement, and the reason ads are not started from main().
class AdsBootstrap {
  AdsBootstrap._();

  static final ValueNotifier<bool> _ready = ValueNotifier(false);
  static bool _starting = false;

  /// True once the SDK is initialised and consent permits requests.
  static bool get ready => _ready.value;

  /// For widgets created before ads are ready (the main screen's banner is built at +500ms).
  static ValueListenable<bool> get readyListenable => _ready;

  /// Gathers consent (showing the form if needed) and starts ads. Idempotent; never throws.
  static Future<void> start() async {
    if (ready || _starting) return;
    _starting = true;
    try {
      // A returning user's earlier consent already allows requests; start straight away rather
      // than waiting on the network round trip to Google.
      final previously = await AdConsentService().canRequestAds();
      if (previously) await _initSdk();
      final allowed = await AdConsentService().gather();
      if (allowed && !ready) await _initSdk();
    } finally {
      _starting = false;
    }
  }

  static Future<void> _initSdk() async {
    final status = await MobileAds.instance.initialize();
    _ready.value = true;
    LoggerSingleton().logger.i('Ads ${status.adapterStatuses.keys.join(',')}');
    if (ProService().isPro) return;
    AppOpenAdManager().loadAd();
    RewardedAdManager().loadAd();
    RewardedInterstitialAdManager().loadAd();
    AdsSingleton().dispatch(LoadInterstitialAd());
  }
}
