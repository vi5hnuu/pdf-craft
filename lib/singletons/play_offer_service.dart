import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf_craft/models/play_offer.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';

/// Where offers come from. The channel in production; a fake in tests.
abstract class PlayOfferSource {
  Future<List<PlayOffer>> query(Set<String> productIds);
}

class _ChannelOfferSource implements PlayOfferSource {
  static const _channel = MethodChannel('com.vi5hnu.pdf_craft/play_offers');

  @override
  Future<List<PlayOffer>> query(Set<String> productIds) async {
    // Offers are a Play Billing concept; the channel exists only on Android.
    if (defaultTargetPlatform != TargetPlatform.android) return const [];
    final raw = await _channel.invokeListMethod<Map<dynamic, dynamic>>(
        'queryOffers', {'productIds': productIds.toList()});
    return (raw ?? const []).map(PlayOffer.fromMap).whereType<PlayOffer>().toList();
  }
}

/// The running sale, summarised for banners.
class OfferCampaign {
  /// The largest discount across packs, for "up to N% off".
  final int maxPercent;

  /// When the first live offer ends, so a countdown never outlives a pack's discount.
  final DateTime? endsAt;

  /// The Play Console offer tag of the best offer (e.g. "diwali"), when one was set.
  final String? tag;

  const OfferCampaign({required this.maxPercent, this.endsAt, this.tag});
}

/// Discount offers that Play Console runs on the credit packs.
///
/// Play is the source of truth: nothing here is configured in the app or on the server. Offers
/// are read at launch and on resume (throttled), and every getter re-checks the time window so
/// an offer that ends mid-session disappears without another fetch.
class PlayOfferService extends ChangeNotifier {
  static final PlayOfferService _instance =
      PlayOfferService._(_ChannelOfferSource(), DateTime.now);
  factory PlayOfferService() => _instance;

  PlayOfferService._(this._source, this._now);

  @visibleForTesting
  PlayOfferService.forTest(PlayOfferSource source, DateTime Function() clock)
      : _source = source,
        _now = clock;

  final PlayOfferSource _source;
  final DateTime Function() _now;

  static const _minFetchInterval = Duration(minutes: 15);

  List<PlayOffer> _offers = const [];
  DateTime? _lastFetch;

  Future<void> load(Set<String> productIds, {bool force = false}) async {
    final since = _lastFetch;
    if (!force && since != null && _now().difference(since) < _minFetchInterval) return;
    try {
      _offers = await _source.query(productIds);
      _lastFetch = _now();
      notifyListeners();
    } catch (e) {
      // No offers is the safe answer: packs then sell at their normal Play price.
      LoggerSingleton().logger.w('Play offers unavailable: $e');
    }
  }

  /// The best live offer on [productId], or null when it sells at full price.
  PlayOffer? offerFor(String productId) {
    final now = _now();
    PlayOffer? best;
    for (final o in _offers) {
      if (o.productId != productId || !o.isLiveAt(now)) continue;
      if (best == null || o.percentDiscount > best.percentDiscount) best = o;
    }
    return best;
  }

  /// The running sale, or null when no pack is discounted right now.
  OfferCampaign? get campaign {
    final now = _now();
    final live = _offers.where((o) => o.isLiveAt(now)).toList();
    if (live.isEmpty) return null;
    live.sort((a, b) => b.percentDiscount.compareTo(a.percentDiscount));
    final ends = live.map((o) => o.endsAt).whereType<DateTime>().toList()..sort();
    return OfferCampaign(
      maxPercent: live.first.percentDiscount,
      endsAt: ends.isEmpty ? null : ends.first,
      tag: live.first.tags.isEmpty ? null : live.first.tags.first,
    );
  }
}
