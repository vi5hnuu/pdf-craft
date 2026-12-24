import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:pdf_craft/singletons/ads_bootstrap.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';
import 'package:pdf_craft/singletons/pro_service.dart';
import 'package:pdf_craft/utils/ad_retry.dart';
import 'package:pdf_craft/utils/ad_units.dart';

/// An adaptive banner sized to the available width.
///
/// Adaptive rather than the fixed 320×50 unit it used to be: a full-width creative fills more
/// demand and earns noticeably more per impression. It waits for [AdsBootstrap] (consent and SDK
/// start-up), never shows for Pro, and retries a failed load with backoff.
///
/// [reserveSpace] holds the banner's height while it loads, for the anchored placement where a
/// late-arriving ad would otherwise push the navigation bar up under the user's thumb.
class BannerAdd extends StatefulWidget {
  final bool reserveSpace;
  const BannerAdd({super.key, this.reserveSpace = false});

  @override
  State<BannerAdd> createState() => _BannerAddState();
}

class _BannerAddState extends State<BannerAdd> {
  BannerAd? _bannerAd;
  AdSize? _size;
  bool _loading = false;
  int _width = 0;
  late final AdRetry _retry = AdRetry(_load);

  @override
  void initState() {
    super.initState();
    AdsBootstrap.readyListenable.addListener(_load);
    ProService().addListener(_onEntitlement);
  }

  @override
  void dispose() {
    AdsBootstrap.readyListenable.removeListener(_load);
    ProService().removeListener(_onEntitlement);
    _retry.reset();
    // Every banner owns a native ad object; without this the AdMob instance outlived the widget.
    _bannerAd?.dispose();
    super.dispose();
  }

  void _onEntitlement() {
    if (ProService().isPro && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (ProService().isPro) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth.isFinite
          ? constraints.maxWidth.truncate()
          : MediaQuery.sizeOf(context).width.truncate();
      if (width != _width) {
        _width = width;
        WidgetsBinding.instance.addPostFrameCallback((_) => _load());
      }
      final ad = _bannerAd;
      if (ad == null) {
        final h = _size?.height;
        return widget.reserveSpace && h != null ? SizedBox(height: h.toDouble()) : const SizedBox.shrink();
      }
      return SizedBox(
        width: ad.size.width.toDouble(),
        height: ad.size.height.toDouble(),
        child: AdWidget(ad: ad),
      );
    });
  }

  Future<void> _load() async {
    if (!mounted || ProService().isPro || !AdsBootstrap.ready) return;
    if (_loading || _width <= 0 || _bannerAd != null) return;
    _loading = true;
    final size = await AdSize.getLargeAnchoredAdaptiveBannerAdSize(_width);
    if (!mounted || size == null) {
      _loading = false;
      return;
    }
    setState(() => _size = size);
    await BannerAd(
      size: size,
      adUnitId: AdUnits.banner,
      // Keywords describe this app's audience, so AdMob fills it with relevant demand.
      request: const AdRequest(keywords: [
        'pdf', 'pdf editor', 'document scanner', 'e-sign', 'office',
        'file manager', 'cloud storage', 'printing', 'productivity',
      ]),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          _loading = false;
          if (!mounted) {
            ad.dispose();
            return;
          }
          _retry.reset();
          setState(() => _bannerAd = ad as BannerAd);
        },
        onAdFailedToLoad: (ad, error) {
          _loading = false;
          LoggerSingleton().logger.e('BannerAd failed to load: $error');
          ad.dispose();
          if (mounted) _retry.scheduleRetry();
        },
      ),
    ).load();
  }
}
